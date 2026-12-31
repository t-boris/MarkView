import Foundation
import MarkViewCore

/// The stop of a run the supervisor is deciding.
private struct AutopilotStop {
    let key: String
    let stepID: UUID
    let mustPark: Bool
}

/// The supervisor's accepted answer about a stop.
private struct AutopilotDecision {
    let answer: CockpitConversation.Answer
    let proposal: CockpitConversation.Proposal?
    let outcome: CockpitAutopilot.Outcome
}

/// The supervisor decides a stop in the owner's place, and MarkView carries out its answer (cockpit-runs-to-the-end-the-supervisor-decides,
/// `CockpitAutopilot`). The decision is a message of the run's conversation; the owner reads it afterwards, and is told only when the
/// supervisor could not decide, or when its decision did not get the run past the stop.
extension CockpitSession {
    /// Whether the supervisor takes the stop of `record`, this window's run: it decides it now (started here when it was not decided
    /// yet), or will once a change under way settles (a revision waiting for the step boundary is withdrawn or applied on the next poll;
    /// the owner's own message is answered). Nobody is told about a stop the supervisor takes.
    @discardableResult
    func decideIfWaiting(_ record: CockpitRun) -> Bool {
        guard CockpitAutopilot.decides(record), let key = CockpitAutopilot.pauseKey(record) else { return false }
        if decidedPauses.contains(key) { return decidingRuns[record.id] == key }
        if record.pendingRevision != nil || answeringRuns.contains(record.id) { return true }
        guard !startingExecution, !revisingExecution else { return false }
        decideForOwner(record)
        return decidingRuns[record.id] == key
    }

    /// Asks the supervisor to decide the stop of `run` in the owner's place, and carries out its answer: the checked change of the
    /// remaining plan, the approval of the write action final verification asked for, or a retry of the step with the decisions. The run
    /// stays in `decidingRuns` until it is past the stop (`observe` ends it there). When no answer can be carried out after
    /// `CockpitAutopilot.attempts` asks, or the run is still at the stop `CockpitAutopilot.settling` after its decision was carried out,
    /// the run waits for the owner with the reason, and the owner is told. `byOwner`: the owner pressed "Let the supervisor decide".
    func decideForOwner(_ run: CockpitRun, byOwner: Bool = false) {
        guard decidingRuns[run.id] == nil, !answeringRuns.contains(run.id), let key = CockpitAutopilot.pauseKey(run),
              let stepID = CockpitAutopilot.stoppedStep(run) else { return }
        decidedPauses.insert(key)
        answeringRuns.insert(run.id)
        decidingRuns[run.id] = key
        if byOwner { error = nil }
        tasks.store(Task { [weak self] in
            await self?.seeThrough(run, key: key, stepID: stepID)
        }, for: Self.decideTask(run.id))
    }

    /// Decides the stop `key` of `run` and waits for the run to go on; leaves it to the owner when that did not happen.
    private func seeThrough(_ run: CockpitRun, key: String, stepID: UUID) async {
        guard var reason = await decide(run, key: key, stepID: stepID) else {
            if decidingRuns[run.id] == key { decidingRuns[run.id] = nil }
            return
        }
        guard !Task.isCancelled, decidingRuns[run.id] == key else { return }
        if reason.isEmpty {
            guard let stayed = await reasonTheRunStayed(run, key: key) else { return }
            reason = stayed
        }
        decidingRuns[run.id] = nil
        await leaveToOwner(run, key: key, why: reason)
    }

    /// Carried out. The run is past the stop once its record says so (`observe`, which also ends this wait); one still at the stop
    /// `CockpitAutopilot.settling` later did not go on (a start refused, a change not applied): why, or nil when it went on.
    private func reasonTheRunStayed(_ run: CockpitRun, key: String) async -> String? {
        try? await Task.sleep(nanoseconds: UInt64(CockpitAutopilot.settling * 1_000_000_000))
        guard !Task.isCancelled, decidingRuns[run.id] == key else { return nil }
        guard let latest = await currentRecord(run), CockpitAutopilot.pauseKey(latest) == key else {
            decidingRuns[run.id] = nil
            return nil
        }
        return "Its decision was carried out, but the run did not go on" + ((startBlocker ?? error).map { ": \($0)" } ?? ".")
    }

    /// Records why the stop could not be decided and tells the owner, when the run is still at it.
    private func leaveToOwner(_ run: CockpitRun, key: String, why: String) async {
        AppLog.app.notice("Cockpit autopilot could not decide a stop: \(why, privacy: .public)")
        guard let latest = await currentRecord(run), CockpitAutopilot.pauseKey(latest) == key else { return }
        _ = await change(latest) { $0.undecided = CockpitConversation.Undecided(pause: key, reason: why) }
        let handoff = latest.effectivePauseHandoff
        let step = handoff.stepNumber.map { "Step \($0) — \(handoff.stepTitle)" } ?? handoff.stepTitle
        tell(CockpitNotice(kind: .paused, title: "A Cockpit run waits for you", body: String("\(step): the supervisor could not decide. \(why)".prefix(200)),
                           key: key + "/undecided"), runID: run.id)
    }

    /// The run `id` is past the stop the supervisor decided: the decision, and its wait for the run to go on, end.
    func endDeciding(_ id: UUID) {
        decidingRuns[id] = nil
        tasks.cancel(key: Self.decideTask(id))
    }

    /// The owner decides the stop themselves: the supervisor's decision is cancelled, and the run waits for them.
    func decideMyself(_ run: CockpitRun) {
        guard let key = decidingRuns[run.id] else { return }
        endDeciding(run.id)
        tasks.store(Task { [weak self] in
            _ = await self?.change(run) { $0.undecided = CockpitConversation.Undecided(pause: key, reason: "You decide this stop yourself.", byOwner: true) }
        }, for: "supervisor-decide-myself:" + run.id.uuidString)
    }

    private static func decideTask(_ id: UUID) -> String { "supervisor-decide:" + id.uuidString }

    /// Asks and carries out the answer. Returns why the stop could not be decided, "" when its decision was carried out, nil when the
    /// owner took the stop over or the run moved on meanwhile (then their choice stands).
    private func decide(_ run: CockpitRun, key: String, stepID: UUID) async -> String? {
        defer { answeringRuns.remove(run.id) }
        if CockpitAutopilot.endsWithoutAsking(run) {
            return await leaveLastStep(run, stop: AutopilotStop(key: key, stepID: stepID, mustPark: true))
        }
        let mustPark = CockpitAutopilot.mustPark(run)
        var current = run
        var refusal: String?
        for _ in 0..<CockpitAutopilot.attempts {
            guard !Task.isCancelled else { return nil }
            let request = CockpitAutopilot.request(run: current, mustPark: mustPark, refusal: refusal)
            let prompt = CockpitConversation.prompt(run: current, conversation: current.conversation ?? CockpitConversation(), request: request)
            let answer: CockpitConversation.Answer
            do {
                answer = try await supervisorAnswer(prompt: prompt, systemPrompt: CockpitAutopilot.systemPrompt, controls: current.liveControls,
                                                    operation: .cockpitSupervisorDecision,
                                                    for: .cockpit(run: run.id.uuidString, step: stepID.uuidString))
            } catch {
                guard !Task.isCancelled else { return nil }
                refusal = "It gave no usable answer (\(error.localizedDescription))."
                continue
            }
            guard !Task.isCancelled, let latest = await currentRecord(run), CockpitAutopilot.pauseKey(latest) == key else { return nil }
            current = latest
            let proposal = answer.draft.flatMap { CockpitConversation.proposal($0, for: current) }.map { checked($0, run: current) }
            let outcome = CockpitAutopilot.outcome(of: answer, proposal: proposal, run: current, mustPark: mustPark)
            if case .refused(let reason) = outcome {
                AppLog.app.notice("Cockpit autopilot refused an answer: \(reason, privacy: .public)")
                refusal = reason
                continue
            }
            let decision = AutopilotDecision(answer: answer, proposal: proposal, outcome: outcome)
            return await keepAndCarryOut(decision, run: current, stop: AutopilotStop(key: key, stepID: stepID, mustPark: mustPark))
        }
        return refusal ?? "It gave no usable answer."
    }

    /// Leaves the last step of `run` to the owner without asking: it is listed in what waits for them, and the run ends as finished.
    /// The same answers as `decide`.
    private func leaveLastStep(_ run: CockpitRun, stop: AutopilotStop) async -> String? {
        let saved = await change(run) { conversation in
            conversation.waiting = CockpitAutopilot.parking(conversation.waiting ?? [], run: run, stepID: stop.stepID, mustPark: true)
            conversation.undecided = nil
        }
        guard !Task.isCancelled else { return nil }
        guard let saved, saved.conversation?.waiting?.contains(where: { $0.step?.id == stop.stepID }) == true else {
            return "What the last step still needs could not be saved."
        }
        guard CockpitAutopilot.pauseKey(saved) == stop.key else { return nil }
        answeringRuns.remove(run.id)
        return await finishLeavingLastStep(saved) ?? ""
    }

    /// Ends `run` at its failed last step: this window's own run in its workflow, whose end the record follows; a run nothing runs any
    /// more in its saved record. Returns why it could not be ended, nil when it is done or under way.
    private func finishLeavingLastStep(_ run: CockpitRun) async -> String? {
        if let execution = runs(run) {
            do { try await execution.control("finish") } catch { return "The run could not be ended at its last step: \(error.localizedDescription)" }
            return nil
        }
        let root = root
        let ended = await Task.detached { () -> CockpitRun? in
            guard var saved = try? CockpitRunStore.load(run.id, root: root), saved.finishLeavingLastStep() else { return nil }
            do { try CockpitRunStore.save(saved, root: root) } catch { return nil }
            return saved
        }.value
        guard let ended else { return "The run could not be ended at its last step." }
        showSaved(ended)
        if let notice = CockpitNotice.transition(from: run, to: ended) { tell(notice, runID: run.id) }
        return nil
    }

    /// Keeps the supervisor's decision in the run's conversation and carries it out. The same answers as `decide`.
    private func keepAndCarryOut(_ decision: AutopilotDecision, run: CockpitRun, stop: AutopilotStop) async -> String? {
        let answer = decision.answer
        // A decision that ends the run keeps no proposal: there is no remaining plan to show a change of.
        let reply = CockpitConversation.Message(at: Date(), author: .supervisor, text: answer.text,
                                                proposal: decision.outcome == .finish ? nil : decision.proposal,
                                                decidedForOwner: true, stepID: stop.stepID)
        let waiting = CockpitAutopilot.parking(CockpitConversation.waiting(answer.waiting, run: run, earlier: run.conversation?.waiting ?? []),
                                               run: run, stepID: stop.stepID, mustPark: stop.mustPark, finishes: decision.outcome == .finish)
        let saved = await change(run) { conversation in
            conversation.answer(nil, with: reply, decided: answer.decided, open: answer.open, waiting: waiting)
            conversation.undecided = nil
        }
        // Only a decision that was kept, at a stop the owner did not take over meanwhile, is carried out.
        guard !Task.isCancelled else { return nil }
        guard let saved, saved.conversation?.messages.contains(where: { $0.id == reply.id }) == true else { return "Its decision could not be saved." }
        guard CockpitAutopilot.pauseKey(saved) == stop.key else { return nil }
        answeringRuns.remove(run.id)
        if decision.outcome == .finish { return await finishLeavingLastStep(saved) ?? "" }
        return carryOut(decision.outcome, reply: reply.id, run: saved) ?? ""
    }

    /// Carries out the decision `reply` on `run`; returns why it could not be, nil when it is under way.
    private func carryOut(_ outcome: CockpitAutopilot.Outcome, reply: UUID, run: CockpitRun) -> String? {
        if outcome == .revise { return acceptProposal(reply, run: run) }
        if let write = run.pendingWriteApproval, write.approved == nil {
            // Final verification asked to approve a write action: an answer that changes nothing approves it (CockpitAutopilot.request).
            approvePendingWriteAndResume(run)
            return nil
        }
        // Retries the stopped step with the decisions, the way the pause card's own action does for this kind of run.
        let actions = run.effectivePauseHandoff.recommendedActions
        if run.plan.feature != nil, !actions.contains(.retryStep), actions.contains(.continueFromEvidence) {
            continueManagedWithDecisions(run)
        } else {
            retryWithDecisions(run)
        }
        return nil
    }

    /// `run`'s record as it is now: this window's execution's, or the saved one.
    private func currentRecord(_ run: CockpitRun) async -> CockpitRun? {
        if let execution = runs(run) { return execution.record }
        let root = root
        return await Task.detached { try? CockpitRunStore.load(run.id, root: root) }.value
    }
}
