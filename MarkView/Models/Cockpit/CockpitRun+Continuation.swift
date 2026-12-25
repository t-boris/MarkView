import Foundation

/// An interrupted step that authoritative evidence shows as completed, and why the run goes on past it.
struct CockpitVerifiedCompletion: Equatable {
    var stepID: UUID
    var evidence: String
    var build: String
    var explanation: String
}

/// An equivalent step substitution the plan approval delegated: what is recorded, the plan and approval it leads to, and the step it
/// starts at.
struct CockpitDelegatedSubstitution {
    var record: CockpitSubstitutionRecord
    var plan: CockpitPlan
    var approval: CockpitApproval
    var step: Int
    var explanation: String
}

// MARK: Continuing after an interruption, a verified completion or a delegated substitution
extension CockpitRun {
    /// The user explicitly chose a starting point after reviewing an interrupted step's known evidence, or, on a run paused on a failed
    /// step that no window runs any more, retried it or accepted a change of the remaining plan (talk-to-the-supervisor-of-a-paused-cockpit).
    /// In a group, every interrupted member leaves a partial result; when the run continues at the same group of the same plan, the
    /// members that passed before the interruption are kept and do not run again (REQ-006).
    mutating func continueAfterInterruption(plan newPlan: CockpitPlan, approval: CockpitApproval, at index: Int, now: Date = Date()) -> Bool {
        let interrupted = currentMembers.filter { steps[$0].status == .interrupted }
        let failed = status == .paused ? currentMembers.filter { steps[$0].status == .failed } : []
        let waiting = status == .paused ? currentMembers.filter { steps[$0].status == .waiting } : []
        guard (status == .paused || status == .stopped), let oldIndex = currentIndex, steps.indices.contains(oldIndex),
              !interrupted.isEmpty || !failed.isEmpty || !waiting.isEmpty,
              approval.permits(newPlan), newPlan.steps.indices.contains(index) else { return false }
        let kept = newPlan == plan ? Set(currentMembers.filter { steps[$0].status == .passed }.map { steps[$0].stepID }) : []
        recordInterruptedMembers()
        let before = steps
        plan = newPlan
        self.approval = approval
        steps = newPlan.steps.enumerated().map { offset, step in
            if offset >= index, kept.contains(step.id), let old = before.first(where: { $0.stepID == step.id }), newPlan.members(from: index).contains(offset) {
                return StepRecord(stepID: step.id, status: .passed, detail: old.detail, progress: old.progress, startedAt: old.startedAt, endedAt: old.endedAt)
            }
            if offset < index, before.indices.contains(offset), before[offset].stepID == step.id, before[offset].status == .passed {
                return before[offset]
            }
            return StepRecord(stepID: step.id, status: offset < index ? .skipped : .waiting)
        }
        currentIndex = index
        status = .running
        waitingReason = ""
        neededInput = nil
        recoveryAttempts = nil
        pendingRevision = nil
        pauseHandoff = nil
        interruptedByAppClose = nil
        pendingWriteApproval = nil
        log(.recovered, step: index, "Continuing from step \(index + 1) after " + (interrupted.isEmpty ? "the step failed." : "an interruption."), at: now)
        beginMembers(from: index, at: now)
        return true
    }

    /// The members of the current group that were kept from before an interruption: they passed and do not run again.
    var keptMembers: [String] {
        guard isAtGroup, status == .running else { return [] }
        return currentMembers.filter { steps[$0].status == .passed }.map { steps[$0].stepID.uuidString }
    }

    /// The results of an interrupted step or group join the run: the members that ended first, then a partial result for each member
    /// that was interrupted, in plan order.
    private mutating func recordInterruptedMembers() {
        let ended = groupResults ?? []
        groupResults = nil
        for index in currentMembers {
            if let result = ended.first(where: { $0.stepID == steps[index].stepID }) {
                results.append(result)
            } else if steps[index].status == .interrupted {
                let partial = steps[index]
                results.append(StepResult(plan: plan, stepID: partial.stepID, passed: false,
                                          detail: "Interrupted; effects may be incomplete. " + partial.detail, build: "",
                                          progress: partial.progress, interrupted: true))
            }
        }
    }

    /// The person continues a managed run that paused on a failed or interrupted step, from the step evidence selected (DEC-027). The
    /// plan and its approval stay as they were; an interrupted step's partial result is kept, and so are the changes in the checkout.
    mutating func continueManaged(at index: Int, explanation: String? = nil, now: Date = Date()) -> Bool {
        guard plan.feature != nil, status == .paused || status == .stopped, let approval, approval.permits(plan),
              steps.indices.contains(index) else { return false }
        if currentIndex != nil { recordInterruptedMembers() }
        let before = steps
        steps = plan.steps.enumerated().map { offset, step in
            if offset < index { return StepRecord(stepID: step.id, status: before[offset].status == .passed ? .passed : .skipped, detail: before[offset].detail) }
            return StepRecord(stepID: step.id)
        }
        currentIndex = index
        status = .running
        waitingReason = ""
        neededInput = nil
        recoveryAttempts = nil
        pendingRevision = nil
        pauseHandoff = nil
        interruptedByAppClose = nil
        pendingWriteApproval = nil
        let given = explanation?.trimmingCharacters(in: .whitespacesAndNewlines)
        let message = given.flatMap { $0.isEmpty ? nil : $0 }
            ?? "Continuing from step \(index + 1), the first step current evidence does not support."
        continuationExplanation = message
        log(.recovered, step: index, message, at: now)
        beginMembers(from: index, at: now)
        return true
    }

    /// Credits an interrupted operation whose completion was verified by authoritative evidence while MarkView remained open,
    /// preserving all prior results and automatically continuing at `nextIndex` (REQ-004 AC #4–#5, DEC-032).
    mutating func creditVerifiedInterruptedStep(_ completion: CockpitVerifiedCompletion, nextIndex: Int, now: Date = Date()) -> Bool {
        guard interruptedByAppClose != true, status == .paused || status == .stopped, let approval, approval.permits(plan) else { return false }
        let stepID = completion.stepID, evidence = completion.evidence
        guard let stepIdx = steps.firstIndex(where: { $0.stepID == stepID }) else { return false }
        results.append(StepResult(plan: plan, stepID: stepID, passed: true, detail: evidence, build: completion.build, progress: steps[stepIdx].progress))
        steps[stepIdx].status = .passed
        steps[stepIdx].detail = evidence
        steps[stepIdx].endedAt = now
        groupResults = nil
        waitingReason = ""
        neededInput = nil
        recoveryAttempts = nil
        pendingRevision = nil
        pauseHandoff = nil
        continuationExplanation = completion.explanation
        log(.recovered, step: stepIdx, "Verified interrupted step completed: \(CockpitText.firstLine(evidence))", at: now, signal: true)
        if steps.indices.contains(nextIndex) {
            for offset in steps.indices where offset >= nextIndex {
                steps[offset] = StepRecord(stepID: plan.steps[offset].id)
            }
            currentIndex = nextIndex
            status = .running
            beginMembers(from: nextIndex, at: now)
        } else {
            currentIndex = nil
            status = .finished
            let verdict = completionVerdict
            log(.finished, step: nil, verdict.summary, at: now)
        }
        return true
    }

    /// Automatically retries an interrupted step after verifying it left no local or external side effects while MarkView remained open (DEC-032).
    mutating func retryVerifiedCleanInterruptedStep(at index: Int, evidence: String, explanation: String, now: Date = Date()) -> Bool {
        guard interruptedByAppClose != true, status == .paused || status == .stopped, let approval, approval.permits(plan),
              steps.indices.contains(index) else { return false }
        if currentIndex != nil { recordInterruptedMembers() }
        let before = steps
        steps = plan.steps.enumerated().map { offset, step in
            if offset < index { return before[offset] }
            return StepRecord(stepID: step.id)
        }
        reconciliationRetriesUsed = (reconciliationRetriesUsed ?? 0) + 1
        currentIndex = index
        status = .running
        waitingReason = ""
        neededInput = nil
        recoveryAttempts = nil
        pendingRevision = nil
        pauseHandoff = nil
        continuationExplanation = explanation
        log(.recovered, step: index, "Verified no side effects from interruption (\(CockpitText.firstLine(evidence))); automatically retrying step \(index + 1).", at: now, signal: true)
        beginMembers(from: index, at: now)
        return true
    }

    /// Applies an equivalent step substitution at a safe step boundary under explicit plan-approval delegation (DEC-027, REQ-002, REQ-004).
    /// Prior results keep their original `plan` and `build` associations; supported steps before `index` are preserved.
    mutating func applyDelegatedSubstitution(_ substitution: CockpitDelegatedSubstitution, now: Date = Date()) -> Bool {
        let record = substitution.record, newPlan = substitution.plan, newApproval = substitution.approval, index = substitution.step
        guard approval?.delegatedSubstitutions == true, newApproval.permits(newPlan), newPlan.steps.indices.contains(index) else { return false }
        let before = steps
        plan = newPlan
        approval = newApproval
        steps = newPlan.steps.enumerated().map { offset, step in
            if offset < index, let prior = before.first(where: { $0.stepID == step.id && $0.status == .passed }) {
                return prior
            }
            return StepRecord(stepID: step.id, status: offset < index ? .skipped : .waiting)
        }
        substitutions = (substitutions ?? []) + [record]
        currentIndex = index
        status = .running
        waitingReason = ""
        neededInput = nil
        recoveryAttempts = nil
        pendingRevision = nil
        groupResults = nil
        pauseHandoff = nil
        interruptedByAppClose = nil
        continuationExplanation = substitution.explanation
        log(.substituted, step: index, "Delegated substitution applied from step \(index + 1): \(record.reason)", at: now, signal: true)
        beginMembers(from: index, at: now)
        return true
    }
}
