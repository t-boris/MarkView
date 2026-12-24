import Foundation

// MARK: Approved revisions of the remaining plan
extension CockpitRun {
    mutating func discardPendingRevision(reason: String) {
        guard let revision = pendingRevision else { return }
        pendingRevision = nil
        waitingReason = reason
        // The proposal of the conversation this revision came from (the same first step and the same steps from there) was withdrawn
        // with it: the supervisor sees it as such. A revision from the plan screen matches none.
        let steps = revision.plan.steps.dropFirst(revision.step).map(\.id)
        changeConversation { conversation in
            guard let index = conversation.messages.lastIndex(where: { message in
                guard let proposal = message.proposal, proposal.outcome != .rejected else { return false }
                return proposal.from == revision.step && proposal.after.map(\.id) == steps
            }) else { return }
            conversation.messages[index].proposal?.withdrawn = true
        }
    }

    /// The coordinator did not get the approved revision: the replan request failed and its state does not show the revision. The
    /// run goes on, or stays paused, as before, and the person may approve changes again; a revision left pending here held back
    /// every later one (BUG-142).
    mutating func withdrawRevision(fingerprint: String) -> Bool {
        guard pendingRevision?.fingerprint == fingerprint else { return false }
        pendingRevision = nil
        return true
    }

    /// Record the person's approved revision before sending it to the coordinator.
    mutating func queueRevision(plan: CockpitPlan, approval: CockpitApproval, at index: Int, fingerprint: String) -> Bool {
        guard pendingRevision == nil, (status == .running || status == .paused), approval.permits(plan), plan.steps.indices.contains(index), !fingerprint.isEmpty,
              revisionPrerequisiteBlocker(plan: plan, startingAt: index) == nil else { return false }
        pendingRevision = Revision(plan: plan, approval: approval, step: index, fingerprint: fingerprint)
        return true
    }

    /// A coordinator may adopt a revision only at a boundary; prior results keep their original plans.
    mutating func applyRevision(fingerprint: String, now: Date = Date()) -> Bool {
        guard let revision = pendingRevision, revision.fingerprint == fingerprint, revision.approval.permits(revision.plan) else { return false }
        plan = revision.plan
        approval = revision.approval
        let before = steps
        steps = plan.steps.enumerated().map { offset, step in
            if offset < revision.step, let prior = before.first(where: { $0.stepID == step.id && $0.status == .passed }) {
                return prior
            }
            return StepRecord(stepID: step.id, status: offset < revision.step ? .skipped : .waiting)
        }
        currentIndex = revision.step
        status = .running
        waitingReason = ""
        neededInput = nil
        recoveryAttempts = nil
        pendingRevision = nil
        groupResults = nil
        pauseHandoff = nil
        pendingWriteApproval = nil
        log(.revised, step: revision.step, "The approved changes were applied from step \(revision.step + 1).", at: now)
        beginMembers(from: revision.step, at: now)
        return true
    }

    /// Resumes the same run (preserving run ID, history, completed steps, and evidence) after the owner
    /// explicitly approves a new write action discovered at final verification (DEC-038, REQ-001).
    mutating func resumeWithApprovedWrite(
        plan newPlan: CockpitPlan,
        approval newApproval: CockpitApproval,
        at index: Int,
        actionSummary: String,
        now: Date = Date()
    ) -> Bool {
        guard (status == .paused || status == .stopped), newApproval.permits(newPlan), newPlan.steps.indices.contains(index) else { return false }
        let before = steps
        plan = newPlan
        approval = newApproval
        steps = newPlan.steps.enumerated().map { offset, step in
            if offset < index, let prior = before.first(where: { $0.stepID == step.id && $0.status == .passed }) {
                return prior
            }
            return StepRecord(stepID: step.id, status: offset < index ? .skipped : .waiting)
        }
        currentIndex = index
        status = .running
        waitingReason = ""
        neededInput = nil
        recoveryAttempts = nil
        pendingRevision = nil
        groupResults = nil
        pauseHandoff = nil
        interruptedByAppClose = nil
        pendingWriteApproval = nil
        let preservedCount = steps.prefix(index).filter { $0.status == .passed }.count
        continuationExplanation = "Owner approved new write action; resuming same run at step \(index + 1) with \(preservedCount) completed step(s) preserved."
        log(.revised, step: index, "Owner approved new write action and resumed run at step \(index + 1): \(CockpitText.firstLine(actionSummary))", at: now)
        beginMembers(from: index, at: now)
        return true
    }
}
