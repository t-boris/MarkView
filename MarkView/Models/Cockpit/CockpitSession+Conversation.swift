import Foundation

/// The person's conversation with the supervisor of a run that waits for them, and where it leads: a retry that carries the decisions,
/// or an accepted change of the remaining plan (talk-to-the-supervisor-of-a-paused-cockpit). The conversation is kept in the run record
/// wherever that lives: through the execution when this window runs the run, in its saved file when nothing runs it (after a restart).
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

    /// The person accepts the proposal of the supervisor's answer `messageID`. After the checks of a revision (`revisionApproval`), the
    /// run goes on from the proposal's first step with the revised plan and the decisions: this window's own run is revised in its
    /// workflow; a run nothing runs any more continues in a new one that keeps its passed steps and their evidence.
    func acceptProposal(_ messageID: UUID, run: CockpitRun) {
        guard let proposal = run.conversation?.proposal(of: messageID), proposal.outcome == .open, proposal.refusal == nil,
              !startingExecution, !revisingExecution, !answeringRuns.contains(run.id) else { return }
        guard let plan = CockpitConversation.revisedPlan(proposal, run: run) else {
            error = "The plan changed since this proposal. Ask the supervisor again."
            return
        }
        let live = runs(run) != nil
        guard live || execution?.isActive != true else { error = Self.anotherRunGoes; return }
        let productionConfirmed = run.approval?.productionConfirmed ?? false
        let approval: CockpitApproval
        switch revisionApproval(plan, at: proposal.from, record: run, productionConfirmed: productionConfirmed) {
        case .failure(let refusal): error = refusal.message; return
        case .success(let approved): approval = approved
        }
        error = nil
        let responses = (run.conversation ?? CockpitConversation()).decisionNotes(at: Date())
        let now = Date()
        tasks.store(Task { [weak self] in
            guard let self, let saved = await self.change(run, responses: responses, { conversation in
                conversation.decide(messageID, accepted: true, at: now)
                if !responses.isEmpty { conversation.delivered = conversation.decided }
            }) else { return }
            if live { self.revise(at: proposal.from, reviewed: plan, productionConfirmed: productionConfirmed) }
            else { self.launch(plan: plan, approval: approval, index: proposal.from, recovering: saved, productionConfirmed: productionConfirmed) }
        }, for: "supervisor-accept:" + run.id.uuidString)
    }

    /// Retries the step the run stopped at, with the conversation's decisions given to the attempt as the person's direct responses.
    /// This window's own run retries in its workflow; a run nothing runs any more continues in a new one from that step.
    func retryWithDecisions(_ run: CockpitRun) {
        let live = runs(run) != nil
        guard !startingExecution, live || execution?.isActive != true else { if !live { error = Self.anotherRunGoes }; return }
        error = nil
        tasks.store(Task { [weak self] in
            guard let self, let saved = await self.deliverDecisions(run) else { return }
            if live { self.control("retry") } else { self.retryInterruptedStep(saved) }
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

    private static let anotherRunGoes = "Another run is going in this window. Continue this one when it ends."

    private func ask(_ run: CockpitRun, about messageID: UUID, change: @escaping @Sendable (inout CockpitConversation) -> Void) {
        answeringRuns.insert(run.id)
        error = nil
        let root = root
        tasks.store(Task { [weak self] in
            defer { self?.answeringRuns.remove(run.id) }
            guard let self, let current = await self.change(run, change) else { return }
            let prompt = CockpitConversation.prompt(run: current, conversation: current.conversation ?? CockpitConversation())
            let controls = current.plan.controls
            do {
                let answer = try await AIOperation<CLICompletion.Request, CockpitConversation.Answer>(name: "cockpit-supervisor-conversation", parse: { result in
                    guard let answer = CockpitConversation.parse(result.structured) else { throw CockpitSupervisor.Failure.unusable }
                    return answer
                }).execute(CLICompletion.Request(project: root, prompt: prompt, systemPrompt: CockpitConversation.systemPrompt,
                                                 jsonSchema: CockpitConversation.schema, readableFolder: root,
                                                 timeout: CockpitConversation.timeoutSeconds,
                                                 toolOverride: CLITool.allCases.first { $0.displayName == controls.supervisorAgent },
                                                 model: controls.supervisorModel, effort: "medium",
                                                 label: "cockpit-supervisor-conversation")).output
                let proposal = answer.draft.flatMap { CockpitConversation.proposal($0, for: current) }.map { self.checked($0, run: current) }
                let reply = CockpitConversation.Message(at: Date(), author: .supervisor, text: answer.text, proposal: proposal)
                _ = await self.change(current) { $0.answer(messageID, with: reply, decided: answer.decided, open: answer.open) }
            } catch {
                let reason = error.localizedDescription
                _ = await self.change(current) { $0.leaveUnanswered(messageID, reason: reason) }
            }
        }, for: "supervisor-talk:" + run.id.uuidString)
    }

    /// `proposal` with MarkView's refusal when the revised plan does not pass the checks of a revision of the run.
    private func checked(_ proposal: CockpitConversation.Proposal, run: CockpitRun) -> CockpitConversation.Proposal {
        guard proposal.refusal == nil else { return proposal }
        var proposal = proposal
        guard let plan = CockpitConversation.revisedPlan(proposal, run: run) else {
            proposal.refusal = "The plan changed while the supervisor answered."
            return proposal
        }
        if case .failure(let refusal) = revisionApproval(plan, at: proposal.from, record: run,
                                                         productionConfirmed: run.approval?.productionConfirmed ?? false) {
            proposal.refusal = refusal.message
        }
        return proposal
    }

    // MARK: The record

    /// This window's execution, when it runs `run` now with its workflow alive.
    private func runs(_ run: CockpitRun) -> CockpitExecution? {
        guard let execution, execution.runID == run.id, execution.isActive else { return nil }
        return execution
    }

    /// Gives the conversation's decisions to the next attempt, unless it already has them; the record as it is afterwards.
    private func deliverDecisions(_ run: CockpitRun) async -> CockpitRun? {
        let responses = (run.conversation ?? CockpitConversation()).decisionNotes(at: Date())
        guard !responses.isEmpty else { return run }
        return await change(run, responses: responses) { $0.delivered = $0.decided }
    }

    /// Changes `run`'s conversation, and adds `responses` to its notes, where its record lives. The changed record, or nil when it
    /// could not be saved (`error` says why).
    private func change(_ run: CockpitRun, responses: [CockpitCuratorNote] = [],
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
