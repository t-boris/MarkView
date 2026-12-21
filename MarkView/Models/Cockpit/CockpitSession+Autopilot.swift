import Foundation
import MarkViewCore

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
            guard let self else { return }
            guard var reason = await self.decide(run, key: key, stepID: stepID) else {
                if self.decidingRuns[run.id] == key { self.decidingRuns[run.id] = nil }
                return
            }
            guard !Task.isCancelled, self.decidingRuns[run.id] == key else { return }
            if reason.isEmpty {
                // Carried out. The run is past the stop once its record says so (`observe`, which also ends this wait); one still at
                // the stop now did not go on: a start refused, a change not applied.
                try? await Task.sleep(nanoseconds: UInt64(CockpitAutopilot.settling * 1_000_000_000))
                guard !Task.isCancelled, self.decidingRuns[run.id] == key else { return }
                guard let latest = await self.currentRecord(run), CockpitAutopilot.pauseKey(latest) == key else {
                    self.decidingRuns[run.id] = nil
                    return
                }
                reason = "Its decision was carried out, but the run did not go on" + ((self.startBlocker ?? self.error).map { ": \($0)" } ?? ".")
            }
            let why = reason
            self.decidingRuns[run.id] = nil
            AppLog.app.notice("Cockpit autopilot could not decide a stop: \(why, privacy: .public)")
            guard let latest = await self.currentRecord(run), CockpitAutopilot.pauseKey(latest) == key else { return }
            _ = await self.change(latest) { $0.undecided = CockpitConversation.Undecided(pause: key, reason: why) }
            let handoff = latest.effectivePauseHandoff
            let step = handoff.stepNumber.map { "Step \($0) — \(handoff.stepTitle)" } ?? handoff.stepTitle
            self.tell(CockpitNotice(kind: .paused, title: "A Cockpit run waits for you", body: String("\(step): the supervisor could not decide. \(why)".prefix(200)),
                                    key: key + "/undecided"), runID: run.id)
        }, for: Self.decideTask(run.id))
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
        let mustPark = CockpitAutopilot.decisions(on: stepID, in: run.conversation) >= CockpitAutopilot.decisionsPerStep
        var current = run
        var refusal: String?
        for _ in 0..<CockpitAutopilot.attempts {
            guard !Task.isCancelled else { return nil }
            let request = CockpitAutopilot.request(run: current, mustPark: mustPark, refusal: refusal)
            let prompt = CockpitConversation.prompt(run: current, conversation: current.conversation ?? CockpitConversation(), request: request)
            let answer: CockpitConversation.Answer
            do {
                answer = try await supervisorAnswer(prompt: prompt, systemPrompt: CockpitAutopilot.systemPrompt, controls: current.liveControls,
                                                    operation: "cockpit-supervisor-decision")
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
            let reply = CockpitConversation.Message(at: Date(), author: .supervisor, text: answer.text, proposal: proposal,
                                                    decidedForOwner: true, stepID: stepID)
            let waiting = CockpitAutopilot.parking(CockpitConversation.waiting(answer.waiting, run: current, earlier: current.conversation?.waiting ?? []),
                                                   run: current, stepID: stepID, mustPark: mustPark)
            let saved = await change(current) { conversation in
                conversation.answer(nil, with: reply, decided: answer.decided, open: answer.open, waiting: waiting)
                conversation.undecided = nil
            }
            // Only a decision that was kept, at a stop the owner did not take over meanwhile, is carried out.
            guard !Task.isCancelled else { return nil }
            guard let saved, saved.conversation?.messages.contains(where: { $0.id == reply.id }) == true else { return "Its decision could not be saved." }
            guard CockpitAutopilot.pauseKey(saved) == key else { return nil }
            answeringRuns.remove(run.id)
            return carryOut(outcome, reply: reply.id, run: saved) ?? ""
        }
        return refusal ?? "It gave no usable answer."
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
