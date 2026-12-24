import Foundation

/// Fix data (REQ-017): the assistant's corrections of the simulated records a page error came from, and their Undo.
extension StudioRepair {
    /// Repairs the simulated data a page error came from (REQ-017). The person's click; the same repair runs by itself at open and
    /// after later errors (REQ-020, DEC-013). The assistant reads the error, what the page was answered with, the records and the
    /// code (read-only) and either corrects existing records or says that data did not cause the error. MarkView checks every
    /// correction on a copy; nothing is saved unless all of them pass.
    func fixData(_ key: String? = nil) {
        guard let error = fixableErrors.first(where: { key == nil || $0.key == key }) ?? key.flatMap({ fixError(for: $0) }) else {
            session.notice = "The page reports no error that data could have caused."
            return
        }
        repairProblem(StudioProblem.Item(kind: .dataError, key: error.key, text: error.key))
    }

    func performDataFix(_ error: StudioDataFix.PageError) async -> StudioFixResult {
        let generation = session.simulator.generation, scenarioID = session.scenario.id
        session.sessionLog.add(.notice, "Fix data: asking the assistant about \"\(String(error.key.prefix(160)))\"")
        let fixing = dataFixOperation(for: error, generation: generation, scenarioID: scenarioID)
        session.busyDetail = "The assistant is reading the error and the code"
        let answer: DataFixAnswer
        do {
            answer = try await fixing.execute([], onActivity: { [session] activity in
                // task: a hop onto the main actor from the assistant's callback; it never suspends and holds the session itself
                Task { @MainActor in session.progress(activity) }
            }).output
        } catch {
            return unanswered(error)
        }
        switch answer {
        case .notData(let plan):
            let where_ = plan.codePointer.isEmpty ? "" : " Look at \(plan.codePointer)."
            session.notice = "Fix data: data did not cause this error. \(plan.summary)\(where_) Nothing was changed."
            return .notData(plan.summary + where_)
        case .corrected(let outcome):
            return await commitDataFix(outcome, error: error)
        }
    }

    /// Why no usable answer came, said to the person; nothing was changed.
    private func unanswered(_ error: Error) -> StudioFixResult {
        switch error {
        case is CancellationError:
            return .cancelled
        case is DataFixUnreadable:
            session.notice = "Fix data: the assistant's answer was not a set of corrections. Nothing was changed."
            return .failed("The answer was not a set of corrections.")
        case is DataFixDropped:
            session.notice = "Fix data was dropped: the scenario was reset while the assistant worked. Nothing was changed."
            return .dropped
        case let refused as DataFixRefused:
            for problem in refused.problems.prefix(10) { session.sessionLog.add(.notice, problem: true, "Fix data refused a correction: " + problem) }
            session.notice = "Fix data: the assistant's corrections were refused (\(refused.problems.first ?? "no correction")). Nothing was changed."
            return .refused("The corrections were refused.")
        default:
            session.notice = "Fix data failed: \(error.localizedDescription) Nothing was changed."
            return .failed(error.localizedDescription)
        }
    }

    private func dataFixRequest(for error: StudioDataFix.PageError, retryProblems: [String]) -> CLICompletion.Request {
        var call = CLICompletion.Request(project: session.root,
                                         prompt: StudioDataFix.prompt(.init(error: error, route: session.route, served: session.servedAnswers,
                                                                            spec: session.spec, records: session.scenario.data ?? session.spec.seed,
                                                                            scenario: session.scenario, redactor: session.redactor,
                                                                            hashes: session.secretHashes), retryProblems: retryProblems),
                                         systemPrompt: StudioDataFix.system, jsonSchema: StudioDataFix.schema, readableFolder: session.root)
        call.timeout = StudioDataFix.timeout
        call.effort = "medium"
        call.label = "ui-studio:fix-data"
        return call
    }

    /// Asked twice at most: the second time with what MarkView refused in the first answer. `generation` and `scenarioID` name
    /// the page the error is from.
    private func dataFixOperation(for error: StudioDataFix.PageError, generation: Int,
                                  scenarioID: String) -> AIOperation<[String], DataFixAnswer> {
        AIOperation<[String], DataFixAnswer>(
            name: "ui-studio:fix-data",
            maxRepairAttempts: 1,
            buildRequest: { self.dataFixRequest(for: error, retryProblems: $0) },
            parse: { [weak self] _, result, _ in
                guard let self else { throw CancellationError() }
                guard let plan = StudioDataFix.plan(from: result.structured) else { throw DataFixUnreadable() }
                // The page the assistant looked at is gone (a Reset, another scenario): its corrections would be for other data.
                guard !self.session.closed, self.session.simulator.generation == generation, self.session.scenario.id == scenarioID else { throw DataFixDropped() }
                if plan.kind == .notData { return .notData(plan) }
                let outcome = StudioDataFix.apply(plan.changes, spec: self.session.spec, scenarioData: self.session.scenario.data,
                                                  redactor: self.session.redactor)
                let problems = plan.unreadable + outcome.problems
                guard problems.isEmpty, outcome.ok else { throw DataFixRefused(problems: problems) }
                return .corrected(outcome)
            },
            onResult: { [weak self] result in self?.session.recordUsage(result.inputTokens, result.outputTokens, result.costUSD ?? 0) })
            .repairing { context in
                self.session.busyDetail = "The assistant is correcting its answer"
                return self.dataFixRequest(for: error, retryProblems: (context.error as? DataFixRefused)?.problems ?? [])
            }
    }

    /// Saves checked corrections and reloads the page on them: the scenario's own records first (a failure there changes
    /// nothing), then the environment's seed, then a restore, which is a new page generation.
    func commitDataFix(_ outcome: StudioDataFix.Outcome, error: StudioDataFix.PageError?, undoing: Bool = false,
                       automatic: Bool = false) async -> StudioFixResult {
        session.busyDetail = "Saving the corrected data"
        let changedScenario = correctedScenario(outcome)
        if let changedScenario, !changedScenario.id.hasPrefix("builtin-") {
            do {
                try await save(changedScenario)
            } catch {
                session.notice = "Fix data: the scenario could not be saved (\(error.localizedDescription)). Nothing was changed."
                return .failed("The scenario could not be saved.")
            }
        }
        replaceSeed(with: outcome)
        if let changedScenario {
            session.switchScenario(to: changedScenario, keepingRecordedSteps: true)
        }
        session.notice = nil
        session.notice = undoing ? "Undone: the records have their earlier values again." : StudioDataFix.summary(outcome.applied)
        for reason in StudioDataFix.reasons(outcome.applied) where !undoing { session.sessionLog.add(.notice, reason) }
        await reloadCorrectedPage(expectingGone: error)
        guard !undoing else { return .fixed(nil) }
        return .fixed(StudioRepairUndo(summary: StudioDataFix.summary(outcome.applied), scenarioID: session.scenario.id, applied: outcome.applied,
                                       automatic: automatic))
    }

    /// The scenario with its corrected records; nil when no correction is in the scenario's own data.
    private func correctedScenario(_ outcome: StudioDataFix.Outcome) -> StudioScenario? {
        guard outcome.applied.contains(where: \.inScenario), let data = outcome.scenarioData else { return nil }
        var next = session.scenario
        next.data = data
        next.updated = Date()
        next.revision += 1
        return next
    }

    private func save(_ scenario: StudioScenario) async throws {
        let root = session.root
        session.savedScenarios = try await Task.detached { () throws -> [StudioScenario] in
            try StudioStore.saveScenario(scenario, root: root)
            return StudioStore.loadScenarios(root)
        }.value
    }

    private func replaceSeed(with outcome: StudioDataFix.Outcome) {
        var environment = session.simulator.spec
        // Only the entities that were corrected: the map's refill or a preparation may have changed others while the scenario was saved.
        let seeded = Set(outcome.applied.filter(\.inSeed).map(\.entity))
        if !seeded.isEmpty {
            for name in seeded { environment.seed[name] = outcome.seed[name] }
            environment.updated = Date()
        }
        session.replaceEnvironment(environment)
    }

    private func reloadCorrectedPage(expectingGone error: StudioDataFix.PageError?) async {
        session.busyDetail = "Reloading the page on the corrected data"
        let problem = await session.restore()
        if let problem { session.sessionLog.add(.notice, problem: true, "After Fix data the page was not restored completely: " + problem) }
        if let error, fixableErrors.contains(where: { $0.key == error.key }) {
            session.sessionLog.add(.notice, problem: true, "The page still reports \"\(String(error.key.prefix(160)))\" on the corrected data. Fix data can run again.")
        }
    }

    // MARK: - Undo

    /// Writes the records of the last fix back as they were, and reloads the page on them.
    func undoRepair() {
        guard let undo = repairUndo, session.busy == nil else { return }
        repairUndo = nil
        if !undo.errorKey.isEmpty {
            // The person rejected this fix: Studio does not make it again by itself (a click still may).
            repairLedger.record(StudioRepairLedger.identity(kind: .dataError, scenario: undo.scenarioID, key: undo.errorKey), outcome: .refused,
                                automatic: false)
        }
        session.runWork("Undoing the fix") { session in
            let own = session.scenario.id == undo.scenarioID ? session.scenario.data : nil
            let reverted = StudioDataFix.revert(undo.applied, spec: session.spec, seed: session.spec.seed, scenarioData: own)
            let swapped = undo.applied.map { change -> StudioDataFix.Applied in
                var back = change
                back.old = change.new
                back.new = change.old
                return back
            }
            let outcome = StudioDataFix.Outcome(seed: reverted.seed, scenarioData: reverted.scenarioData, applied: swapped, problems: [])
            _ = await self.commitDataFix(outcome, error: nil, undoing: true)
        }
    }
}

/// What the assistant's answer to a data error came to.
private enum DataFixAnswer {
    case notData(StudioDataFix.Plan)
    case corrected(StudioDataFix.Outcome)
}

/// The answer was not a set of corrections; asking again does not change what the assistant meant.
private struct DataFixUnreadable: Error, AIUnrepairable {}

/// The page the answer was about is gone.
private struct DataFixDropped: Error, AIUnrepairable {}

/// MarkView refused the corrections; the problems go back to the assistant once.
private struct DataFixRefused: Error {
    let problems: [String]
}
