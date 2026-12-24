import Foundation

/// What one request of the request box asks, as it was when it was sent.
struct StudioChangeAsk {
    var request: String
    /// The person's answer to the assistant's question, when this request answers one.
    var clarification: String?
    var destination: StudioScreen?
    /// The element as the turn records it.
    var element: String
    var route: String
    var newImages: [Data]
}

/// One request while it is answered: its turn and what the attempts so far learned.
private struct StudioChangeRun {
    let ask: StudioChangeAsk
    let revision: StudioRevision
    let snapshot: StudioWorkingSnapshot
    var operation: StudioOperation
    var selection: StudioSelectionContext?
    var sentImages: [String] = []
    var pageImage: String?
    var retryProblem: String?
    var refusedContext: [String]?
    var trialFailure: String?
    var contextRetried = false
    var restored = false
}

/// How an attempt of a request ended.
private enum StudioAttemptEnd {
    /// The assistant is asked again, with what was learned.
    case again
    /// The edits are in the files and are to be verified.
    case written
    /// The turn is complete as it is and is to be recorded.
    case record
    /// Nothing more: cancelled, closed or already recorded.
    case stop
}

private extension StudioOperation {
    mutating func fail(_ reason: String) {
        status = .failed
        answer = reason
    }

    mutating func askClarification(_ plan: StudioEditPlan) {
        kind = plan.kind == .context ? .context : .edit
        scope = plan.scope
        scopeNote = plan.scopeNote
        summary = plan.summary
        status = .clarification
        question = plan.question
        options = plan.options
    }
}

extension StudioChangeFlow {
    /// Runs a request: up to three asks of the assistant, then the verification of what it wrote.
    func answer(_ ask: StudioChangeAsk, replacing pending: StudioOperation?, selection: StudioSelectionContext?) async {
        let (revision, snapshot) = await StudioRevisionProbe.compute(root: session.root, editorBuffers: session.editorBuffers())
        var run = StudioChangeRun(ask: ask, revision: revision, snapshot: snapshot,
                                  operation: turnOperation(ask, replacing: pending, revision: revision), selection: selection)
        guard await attachImages(&run) else { return session.historyStore.append(run.operation) }
        // Without a selection the assistant sees the page as it is.
        run.pageImage = run.selection == nil ? await pagePicture() : nil
        attempts: for number in 1...3 {
            switch await attempt(number, &run) {
            case .again: continue
            case .written: break attempts
            case .record: return session.historyStore.append(run.operation)
            case .stop: return
            }
        }
        await finish(&run)
    }

    private func turnOperation(_ ask: StudioChangeAsk, replacing pending: StudioOperation?, revision: StudioRevision) -> StudioOperation {
        var operation = pending ?? StudioOperation(id: session.historyStore.newOperationID(), kind: .edit, request: ask.request, status: .applied)
        operation.destinationScreen = ask.destination
        operation.status = .applied
        operation.question = nil
        operation.options = []
        operation.selection = ask.element
        operation.scenarioId = session.scenario.id
        operation.baseRevision = revision
        return operation
    }

    /// The images of the request: those of the turn being answered, then the ones just attached, saved now. False when they
    /// could not be saved, and the turn says so.
    private func attachImages(_ run: inout StudioChangeRun) async -> Bool {
        var attached = run.operation.attachedImages
        if !run.ask.newImages.isEmpty {
            do {
                attached += try await Self.saveAttachments(run.ask.newImages, root: session.root)
            } catch {
                run.operation.fail("The attached images could not be saved, so the request was not sent: \(error.localizedDescription)")
                return false
            }
            run.operation.attachments = attached
            session.pendingTurn?.attachments = attached
        }
        // Only files that are there are sent: an image of an earlier turn may have been deleted since.
        let root = session.root
        run.sentImages = attached.filter { StudioStore.isAttachmentPath($0) && FileManager.default.fileExists(atPath: root.appendingPathComponent($0).path) }
        return true
    }

    private func attempt(_ number: Int, _ run: inout StudioChangeRun) async -> StudioAttemptEnd {
        session.busyDetail = number == 1 ? "The assistant is reading the project"
            : run.refusedContext != nil ? "The assistant is correcting its context change" : "The assistant is correcting its edits"
        let plan: StudioEditPlan
        do {
            guard let answered = try await requestPlan(run) else {
                run.operation.fail("The assistant's answer was not a set of edits.")
                return .record
            }
            plan = answered
        } catch is CancellationError {
            return .stop
        } catch {
            run.operation.fail(error.localizedDescription)
            return .record
        }
        if let end = holdBack(plan, &run) { return end }
        switch plan.kind {
        case .answer:
            await recordAnswer(plan, &run)
            return .record
        case .context:
            return await changeContext(plan, &run)
        case .code:
            return await writeCode(plan, attempt: number, &run)
        }
    }

    /// The assistant's call for the request as it stands: its prompt, images and schema.
    private func editCall(_ run: StudioChangeRun) -> CLICompletion.Request {
        let selection = run.selection
        // The history includes a clarification being answered: its turn says what the assistant asked.
        let request = StudioEditRequest(text: run.ask.request, selection: selection, scenario: session.scenario,
                                        revision: run.revision, history: session.conversation,
                                        clarification: run.ask.clarification, retryProblem: run.retryProblem, route: run.ask.route,
                                        pageImage: run.pageImage, spec: session.spec, refusedContext: run.refusedContext,
                                        reached: session.servedRules, attachments: run.sentImages,
                                        supabaseAuth: session.simulator.authMock != nil && !session.hasRealSupabase,
                                        supabaseAuthReal: session.hasRealSupabase)
        var call = CLICompletion.Request(project: session.root,
                                         prompt: StudioPrompts.editPrompt(request, redactor: session.redactor),
                                         systemPrompt: StudioPrompts.editSystem, jsonSchema: StudioPrompts.editSchema,
                                         readableFolder: session.root)
        let shownImage = run.refusedContext != nil ? (run.pageImage ?? selection?.imagePath) : (selection?.imagePath ?? run.pageImage)
        call.images = shownImage.map { [URL(fileURLWithPath: $0)] } ?? []
        call.images += run.sentImages.map { session.root.appendingPathComponent($0) }
        call.timeout = 900
        call.effort = "medium"
        call.label = "ui-studio:edit"
        return call
    }

    /// nil: the answer was not a set of edits.
    private func requestPlan(_ run: StudioChangeRun) async throws -> StudioEditPlan? {
        let session = self.session
        // One ask of the request box; what the loop around it does with the answer (a trial on the live page, edits written to
        // the project) cannot run inside a validator.
        let asking = AIOperation<CLICompletion.Request, StudioEditPlan?>(
            name: "ui-studio:edit",
            parse: { StudioPrompts.editPlan(from: $0.structured) },
            onResult: { [weak session] result in session?.recordUsage(result.inputTokens, result.outputTokens, result.costUSD ?? 0) })
        let (answered, _) = try await asking.execute(editCall(run), onActivity: { activity in
            // task: a hop onto the main actor from the assistant's callback; it never suspends and holds the session itself
            Task { @MainActor in session.progress(activity) }
        })
        return answered
    }

    /// The end of an attempt whose plan is not to be carried out: a question back, or a refused kind. nil: carry it out.
    private func holdBack(_ plan: StudioEditPlan, _ run: inout StudioChangeRun) -> StudioAttemptEnd? {
        if plan.needsClarification && run.ask.clarification == nil {
            run.operation.askClarification(plan)
            return .record
        }
        guard let reason = refusal(of: plan, run) else { return nil }
        run.operation.kind = .context
        run.operation.fail(reason)
        return .record
    }

    /// Why a plan that is not a context change cannot be taken, when the request needed one.
    private func refusal(of plan: StudioEditPlan, _ run: StudioChangeRun) -> String? {
        guard plan.kind != .context else { return nil }
        if let failure = run.trialFailure {
            let reason = "The requested page was not reached, so the new scenario was not saved: " + failure
            let explanation = plan.answer.isEmpty ? plan.summary : plan.answer
            return explanation.isEmpty ? reason : reason + "\n\n" + explanation
        }
        return run.ask.destination != nil ? "The selected screen was not opened: the assistant did not propose a scenario change." : nil
    }

    private func recordAnswer(_ plan: StudioEditPlan, _ run: inout StudioChangeRun) async {
        run.operation.kind = .question
        run.operation.status = .answered
        run.operation.answer = plan.answer.isEmpty ? plan.summary : plan.answer
        let after = await StudioRevisionProbe.compute(root: session.root, editorBuffers: session.editorBuffers()).0
        run.operation.finalRevision = after
        let same = after.id == run.revision.id
        run.operation.checks = [StudioCheck(name: "Project files unchanged", passed: same,
                                            detail: same ? "" : "The working tree changed while the request ran; the assistant itself had read-only access.")]
    }

    private func changeContext(_ plan: StudioEditPlan, _ run: inout StudioChangeRun) async -> StudioAttemptEnd {
        var context = plan.context ?? StudioContextPlan(structured: nil)
        if let destination = run.ask.destination {
            context.expectedPath = destination.expectedPath ?? ""
            context.expectedSelector = destination.selector
        }
        guard await prepareRequests(of: context) else { return .stop }
        var problems = StudioContextValidator.problems(context, current: session.scenario, spec: session.spec)
        // Giving up on data the application can change is asked about once, and never blocks a second answer.
        if !run.contextRetried {
            problems += StudioContextValidator.givenUpProblems(context, current: session.scenario, spec: session.spec)
        }
        guard problems.isEmpty else { return refuseContext(context, plan: plan, problems: problems, &run) }
        if !context.expectedPath.isEmpty || !context.expectedSelector.isEmpty,
           let failure = await tryContext(context, request: run.operation.request) {
            guard !Task.isCancelled, !session.closed else { return .stop }
            return trialFailed(failure, context: context, plan: plan, &run)
        }
        await applyContext(context, operation: run.operation, summary: plan.summary, snapshot: run.snapshot, selection: run.selection)
        return .stop
    }

    /// A scenario may name a request that has no rule yet (the page failed before it asked): the rule is prepared once, not
    /// refused. False when the session was cancelled or closed.
    private func prepareRequests(of context: StudioContextPlan) async -> Bool {
        for request in StudioContextValidator.unservedRequests(context.overrides, spec: session.spec).prefix(3) {
            guard !Task.isCancelled, !session.closed else { return false }
            _ = await session.requestPath.prepareNamedRequest(method: request.method, path: request.path)
        }
        return true
    }

    private func refuseContext(_ context: StudioContextPlan, plan: StudioEditPlan, problems: [String],
                               _ run: inout StudioChangeRun) -> StudioAttemptEnd {
        guard run.contextRetried else {
            run.contextRetried = true
            run.refusedContext = problems
            run.retryProblem = nil
            return .again
        }
        let reason = "The context change was refused, so the scenario did not change: "
            + problems.prefix(5).joined(separator: " ") + (problems.count > 5 ? " (and \(problems.count - 5) more)" : "")
        failContext(context, summary: plan.summary, reason: reason, &run)
        return .record
    }

    /// The first failed trial is shown to the assistant for one correction.
    private func trialFailed(_ failure: (problem: String, image: String?), context: StudioContextPlan, plan: StudioEditPlan,
                             _ run: inout StudioChangeRun) -> StudioAttemptEnd {
        guard run.trialFailure == nil else {
            failContext(context, summary: plan.summary,
                        reason: "The requested page was not reached, so the new scenario was not saved: " + failure.problem, &run)
            return .record
        }
        let attemptedSteps = context.steps.map { step in
            step.action.rawValue + (step.selector.map { " " + $0 } ?? "")
                + (step.action == .navigate ? (step.text.map { " " + $0 } ?? "") : "")
        }.joined(separator: "; ")
        let attempted = "The attempted starting route was \(context.route.isEmpty ? session.scenario.route : context.route); steps: \(attemptedSteps)."
        run.trialFailure = failure.problem
        run.refusedContext = [failure.problem, session.redactor.redact(text: attempted)]
        if let image = failure.image { run.pageImage = image }
        run.retryProblem = nil
        return .again
    }

    private func failContext(_ context: StudioContextPlan, summary: String, reason: String, _ run: inout StudioChangeRun) {
        run.operation.kind = .context
        run.operation.summary = summary
        run.operation.fail(reason)
        run.operation.context = StudioContextChange(previousScenarioId: session.scenario.id, previousScenarioName: session.scenario.name,
                                                    unsupported: context.unsupported)
    }

    private func writeCode(_ plan: StudioEditPlan, attempt: Int, _ run: inout StudioChangeRun) async -> StudioAttemptEnd {
        run.operation.scope = plan.scope
        run.operation.scopeNote = plan.scopeNote
        run.operation.summary = plan.summary
        run.operation.changeKind = plan.changeKind
        run.operation.changeReason = plan.changeReason.isEmpty ? nil : plan.changeReason
        if plan.edits.isEmpty {
            run.operation.status = .answered
            run.operation.answer = plan.scope == .recordData
                ? "The text comes from the simulated data of one record, not from the source code. " + plan.summary
                : (plan.summary.isEmpty ? "The assistant proposed no change." : plan.summary)
            return .record
        }
        if !run.restored { await restoreBaseline(&run) }
        do {
            let unsaved = Set(session.editorBuffers().keys)
            let changes = try await StudioChanges.plan(plan.edits, snapshot: run.snapshot, unsavedNow: unsaved)
            let root = session.root
            try await Task.detached { try StudioChanges.write(changes, root: root) }.value
            run.operation.files = changes
            run.retryProblem = nil
            return .written
        } catch StudioChangeError.conflict(let paths) {
            run.operation.status = .conflict
            run.operation.conflict = StudioChangeError.conflict(paths).localizedDescription
            return .record
        } catch let error as StudioChangeError where attempt == 1 {
            run.retryProblem = error.localizedDescription
            run.refusedContext = nil
            return .again
        } catch {
            run.operation.fail(error.localizedDescription)
            return .record
        }
    }

    /// The scenario's baseline and its picture before anything is written.
    private func restoreBaseline(_ run: inout StudioChangeRun) async {
        run.restored = true
        session.busyDetail = "Restoring the scenario"
        _ = await session.restore()
        if let previous = run.selection, session.selection == nil {
            await session.elementPicker.revalidateSelection(previous, afterEdit: false)
            if let current = session.selection { run.selection = current }
        }
        run.operation.beforeCapture = await session.captureStore.capture(label: "Before: " + String(run.ask.request.prefix(60)))?.id
    }

    /// Records the patch of what was written, verifies it in the rebuilt application and tracks it.
    private func finish(_ run: inout StudioChangeRun) async {
        guard !run.operation.files.isEmpty else {
            run.operation.fail(run.retryProblem ?? "No edit could be applied.")
            return session.historyStore.append(run.operation)
        }
        run.operation.patch = await StudioChanges.unifiedDiff(run.operation.files)
        session.historyStore.append(run.operation)
        await verify(&run.operation, previous: run.selection, label: "After: " + String(run.ask.request.prefix(60)))
        await session.trackChange(&run.operation)
        session.historyStore.replace(run.operation)
    }
}
