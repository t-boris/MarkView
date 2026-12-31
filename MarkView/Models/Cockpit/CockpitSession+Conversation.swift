import Foundation
import MarkViewCore

/// A proposal that passed the checks, with what going on with it needs.
private struct AcceptedProposal {
    let messageID: UUID
    let from: Int
    let plan: CockpitPlan
    let approval: CockpitApproval
    let productionConfirmed: Bool
    let live: Bool
}

/// The person's conversation with the supervisor of a run, paused or running, and where it leads: a retry that carries the decisions,
/// or an accepted change of the remaining plan (talk-to-the-supervisor-of-a-paused-cockpit). While the run runs, a change covers the steps
/// after the running one and applies at the next step boundary, and the decisions reach the next steps as the person's notes
/// (cockpit-runs-to-the-end-the-supervisor-decides, REQ-004). The conversation is kept in the run record wherever that lives: through the
/// execution when this window runs the run, in its saved file when nothing runs it (after a restart).
extension CockpitSession {
    /// Sends the person's message to the run's supervisor and saves its answer. Returns why the message was not sent (it looks like a
    /// secret); nothing of such a message is kept.
    @discardableResult
    func talkToSupervisor(_ text: String, run: CockpitRun) -> String? {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, !answeringRuns.contains(run.id) else { return nil }
        if let finding = CockpitConversation.secretFinding(in: trimmed) { return CockpitConversation.notSent(finding) }
        let message = CockpitConversation.Message(at: Date(), author: .person, text: trimmed)
        ask(run, about: message.id) { $0.add(message) }
        return nil
    }

    /// Asks the supervisor again about the person's message it gave no answer to.
    func askSupervisorAgain(_ run: CockpitRun) {
        guard let message = run.conversation?.awaitingAnswer, !answeringRuns.contains(run.id) else { return }
        ask(run, about: message.id) { _ in }
    }

    /// The person rejects the proposal of the supervisor's answer `messageID`: the plan stays as it is.
    func rejectProposal(_ messageID: UUID, run: CockpitRun) {
        let now = Date()
        tasks.store(Task { [weak self] in
            _ = await self?.change(run) { $0.decide(messageID, accepted: false, at: now) }
        }, for: "supervisor-reject:" + run.id.uuidString)
    }

    /// The person accepts the proposal of the supervisor's answer `messageID`, or MarkView does for the supervisor's decision in their
    /// place. After the checks of a revision (`revisionApproval`), the run goes on from the proposal's first step with the revised plan
    /// and the decisions: this window's own run is revised in its workflow (a running one at the next step boundary); a run nothing runs
    /// any more continues in a new one that keeps its passed steps and their evidence. The proposal counts as accepted once the revision
    /// is applied or the run continues. Returns why it was not accepted, nil when it is under way.
    @discardableResult
    func acceptProposal(_ messageID: UUID, run: CockpitRun) -> String? {
        // The run as it is now: a running run may have moved on since the proposal was made.
        let execution = runs(run)
        let latest = execution?.record ?? run
        guard let proposal = latest.conversation?.proposal(of: messageID), proposal.outcome == .open, proposal.refusal == nil else {
            return "The proposal can no longer be accepted."
        }
        guard !isChanging(run) else { return "Another change is under way." }
        let live = execution != nil
        let plan: CockpitPlan
        let approval: CockpitApproval
        switch acceptable(proposal, run: latest, live: live) {
        case .failure(let refusal): error = refusal.message; return error
        case .success(let checked): (plan, approval) = checked
        }
        error = nil
        let accepted = AcceptedProposal(messageID: messageID, from: proposal.from, plan: plan, approval: approval,
                                        productionConfirmed: latest.approval?.productionConfirmed ?? false, live: live)
        tasks.store(Task { [weak self] in
            await self?.carryOut(accepted, run: latest)
        }, for: "supervisor-accept:" + run.id.uuidString)
        return nil
    }

    /// Goes on with the accepted proposal: the revision in this window's workflow, or a new run that continues `run`.
    private func carryOut(_ proposal: AcceptedProposal, run: CockpitRun) async {
        let responses = (run.conversation ?? CockpitConversation()).decisionNotes(at: Date())
        let now = Date()
        let accepted: () -> Void = { [weak self] in
            self?.tasks.store(Task { [weak self] in
                _ = await self?.change(run) { $0.decide(proposal.messageID, accepted: true, at: now) }
            }, for: "supervisor-accepted:" + run.id.uuidString)
        }
        // The decisions reach the steps first, so that the first step of the revised plan has them.
        guard let saved = await change(run, responses: responses, { conversation in
            if !responses.isEmpty { conversation.delivered = conversation.decided }
        }) else { return }
        if proposal.live {
            let confirmed = CockpitConfirmation(productionConfirmed: proposal.productionConfirmed)
            if let refusal = revise(at: proposal.from, reviewed: proposal.plan, confirmed: confirmed, applied: accepted) { error = refusal }
        } else {
            launch(CockpitLaunchOrder(plan: proposal.plan, approval: proposal.approval, index: proposal.from, recovering: saved,
                                      productionConfirmed: proposal.productionConfirmed), started: { _ in accepted() })
        }
    }

    private func isChanging(_ run: CockpitRun) -> Bool {
        startingExecution || revisingExecution || answeringRuns.contains(run.id)
    }

    /// The revised plan and its approval, when `proposal` may still be applied to `run`; `live` when this window runs it.
    private func acceptable(_ proposal: CockpitConversation.Proposal, run: CockpitRun,
                            live: Bool) -> Result<(CockpitPlan, CockpitApproval), RevisionRefusal> {
        guard run.pendingRevision == nil else { return .failure(RevisionRefusal(message: "A change already waits for the running step to end.")) }
        guard proposal.from >= CockpitConversation.firstChangeable(run),
              let plan = CockpitConversation.revisedPlan(proposal, run: run) else {
            return .failure(RevisionRefusal(message: "The run moved on since this proposal. Ask the supervisor again."))
        }
        guard live || execution?.isActive != true else { return .failure(RevisionRefusal(message: Self.anotherRunGoes)) }
        let confirmed = CockpitConfirmation(productionConfirmed: run.approval?.productionConfirmed ?? false)
        return revisionApproval(plan, at: proposal.from, record: run, confirmed: confirmed).map { (plan, $0) }
    }

    /// Retries the step the run stopped at, with the conversation's decisions given to the attempt as the person's direct responses.
    /// This window's own run retries in its workflow; a run nothing runs any more continues in a new one from that step (a managed
    /// run from the first step its evidence does not support, which is that step).
    func retryWithDecisions(_ run: CockpitRun) {
        let liveExec = runs(run)
        let canSignalLive = liveExec != nil && liveExec?.state?.status == "paused"
        guard !startingExecution, liveExec != nil || execution?.isActive != true else { if liveExec == nil { error = Self.anotherRunGoes }; return }
        error = nil
        tasks.store(Task { [weak self] in
            guard let self, let saved = await self.deliverDecisions(run) else { return }
            if canSignalLive {
                let boundaryPaused = !saved.currentMembers.isEmpty && saved.currentMembers.allSatisfy { saved.steps[$0].status == .waiting }
                self.control(boundaryPaused ? "resume" : "retry")
            } else if saved.plan.feature != nil {
                self.continueManaged(saved)
            } else {
                self.retryInterruptedStep(saved)
            }
        }, for: "supervisor-retry:" + run.id.uuidString)
    }

    /// Continues a managed run from the first step current evidence does not support (`continueManaged`), with the conversation's
    /// decisions given to the attempt.
    func continueManagedWithDecisions(_ run: CockpitRun) {
        tasks.store(Task { [weak self] in
            guard let self, let saved = await self.deliverDecisions(run) else { return }
            self.continueManaged(saved)
        }, for: "supervisor-continue:" + run.id.uuidString)
    }

    // MARK: Asking

    static let anotherRunGoes = "Another run is going in this window. Continue this one when it ends."

    private func ask(_ run: CockpitRun, about messageID: UUID, change: @escaping @Sendable (inout CockpitConversation) -> Void) {
        answeringRuns.insert(run.id)
        error = nil
        tasks.store(Task { [weak self] in
            defer { self?.answeringRuns.remove(run.id) }
            guard let self, let current = await self.change(run, change) else { return }
            let prompt = CockpitConversation.prompt(run: current, conversation: current.conversation ?? CockpitConversation())
            do {
                let answer = try await self.supervisorAnswer(prompt: prompt, systemPrompt: CockpitConversation.systemPrompt,
                                                             controls: current.plan.controls, operation: .cockpitSupervisorConversation,
                                                             for: .cockpit(run: current.id.uuidString))
                let proposal = answer.draft.flatMap { CockpitConversation.proposal($0, for: current) }.map { self.checked($0, run: current) }
                let reply = CockpitConversation.Message(at: Date(), author: .supervisor, text: answer.text, proposal: proposal)
                let waiting = CockpitConversation.waiting(answer.waiting, run: current, earlier: current.conversation?.waiting ?? [])
                guard let saved = await self.change(current, {
                    $0.answer(messageID, with: reply, decided: answer.decided, open: answer.open, waiting: waiting)
                }) else { return }
                // While the run runs, its next steps get the decisions at once (REQ-004).
                if saved.status == .running { _ = await self.deliverDecisions(saved) }
            } catch {
                let reason = error.localizedDescription
                _ = await self.change(current) { $0.leaveUnanswered(messageID, reason: reason) }
            }
        }, for: "supervisor-talk:" + run.id.uuidString)
    }

    /// The supervisor's structured answer to `prompt`, from the agent and model the run's controls name, read-only in the project.
    /// `task` is the run, and the step when the answer is about one, the call is made for.
    func supervisorAnswer(prompt: String, systemPrompt: String, controls: CockpitControls,
                          operation: AssistantOperation, for task: UsageTask) async throws -> CockpitConversation.Answer {
        try await AIOperation<CLICompletion.Request, CockpitConversation.Answer>(operation, parse: { result in
            guard let answer = CockpitConversation.parse(result.structured) else { throw CockpitSupervisor.Failure.unusable }
            return answer
        }).execute(CLICompletion.Request(project: root, prompt: prompt, systemPrompt: systemPrompt,
                                         jsonSchema: CockpitConversation.schema, readableFolder: root).with {
            $0.timeout = CockpitConversation.timeoutSeconds
            $0.toolOverride = CLITool.allCases.first { $0.displayName == controls.supervisorAgent }
            $0.model = controls.supervisorModel
            $0.effort = "medium"
            $0.task = task
        }).output
    }

    /// `proposal` with MarkView's refusal when the revised plan does not pass the checks of a revision of the run.
    func checked(_ proposal: CockpitConversation.Proposal, run: CockpitRun) -> CockpitConversation.Proposal {
        guard proposal.refusal == nil else { return proposal }
        var proposal = proposal
        guard let plan = CockpitConversation.revisedPlan(proposal, run: run) else {
            proposal.refusal = "The plan changed while the supervisor answered."
            return proposal
        }
        let confirmed = CockpitConfirmation(productionConfirmed: run.approval?.productionConfirmed ?? false)
        if case .failure(let refusal) = revisionApproval(plan, at: proposal.from, record: run, confirmed: confirmed) {
            proposal.refusal = refusal.message
        }
        return proposal
    }

    // MARK: The record

    /// This window's execution, when it runs `run` now with its workflow alive.
    func runs(_ run: CockpitRun) -> CockpitExecution? {
        guard let execution, execution.runID == run.id, execution.isActive else { return nil }
        return execution
    }

    /// Gives the conversation's decisions to the next attempt, unless it already has them; the record as it is afterwards.
    func deliverDecisions(_ run: CockpitRun) async -> CockpitRun? {
        let responses = (run.conversation ?? CockpitConversation()).decisionNotes(at: Date())
        guard !responses.isEmpty else { return run }
        return await change(run, responses: responses) { $0.delivered = $0.decided }
    }

    /// Changes `run`'s conversation, and adds `responses` to its notes, where its record lives. The changed record, or nil when it
    /// could not be saved (`error` says why).
    func change(_ run: CockpitRun, responses: [CockpitCuratorNote] = [],
                        _ change: @escaping @Sendable (inout CockpitConversation) -> Void) async -> CockpitRun? {
        if let execution = runs(run) {
            await execution.changeConversation(change, responses: responses)
            return execution.record
        }
        let root = root
        do {
            let saved = try await Task.detached {
                var saved = try CockpitRunStore.load(run.id, root: root)
                saved.changeConversation(change)
                for note in responses { saved.addNote(note) }
                try CockpitRunStore.save(saved, root: root)
                return saved
            }.value
            showSaved(saved)
            return saved
        } catch {
            self.error = "The conversation with the supervisor could not be saved: \(error.localizedDescription)"
            return nil
        }
    }
}
