import Foundation

extension CockpitPauseHandoff {
    /// Synthesizes a complete actionable handoff from any paused or interrupted run (including legacy runs).
    static func make(for run: CockpitRun) -> CockpitPauseHandoff {
        let paused = CockpitPausedRun(run)
        // A structured pauseHandoff that was explicitly saved is enriched and returned.
        if let persisted = run.pauseHandoff {
            return paused.refreshed(persisted)
        }
        // Otherwise the cause, needed action, and recommended direct actions are derived from the run state.
        return paused.runStateHandoff ?? paused.failureHandoff ?? paused.stalledHandoff
    }
}

/// A paused run read once: the step it stopped on and what was already tried there.
private struct CockpitPausedRun {
    let run: CockpitRun
    let passedCount: Int
    let targetIndex: Int?
    let step: CockpitStep?
    let triedActions: [String]

    init(_ run: CockpitRun) {
        self.run = run
        passedCount = run.steps.filter { $0.status == .passed }.count
        let target = Self.targetIndex(of: run)
        targetIndex = target
        let step = target.flatMap { run.plan.steps.indices.contains($0) ? run.plan.steps[$0] : nil }
        self.step = step
        triedActions = Self.triedActions(in: run, stepID: step?.id, targetIndex: target)
    }

    private var stepID: UUID? { step?.id }
    private var stepNumber: Int? { targetIndex.map { $0 + 1 } }
    private var stepTitle: String { step?.title ?? "Current step" }
    private var isManaged: Bool { run.plan.feature != nil }
    private var neededInput: String? { run.failedStepNeededInput }
    private var waiting: String { run.waitingReason.trimmingCharacters(in: .whitespacesAndNewlines) }

    private var lastFailureCause: CockpitFailureCause? {
        stepID.flatMap { id in run.allResults.last(where: { $0.stepID == id && !$0.passed })?.failureCause }
    }

    /// The first line of the waiting reason, or `fallback` when the run gives none.
    private func headline(or fallback: String) -> String {
        let line = CockpitText.firstLine(waiting)
        return line.isEmpty ? fallback : line
    }

    private static func targetIndex(of run: CockpitRun) -> Int? {
        if let failed = run.currentMembers.first(where: { run.steps[$0].status == .failed }) { return failed }
        if let interrupted = run.currentMembers.first(where: { run.steps[$0].status == .interrupted }) { return interrupted }
        return run.currentIndex
    }

    /// Everything Cockpit already tried on this step.
    private static func triedActions(in run: CockpitRun, stepID: UUID?, targetIndex: Int?) -> [String] {
        var tried = stepID.map { recordedActions(in: run, stepID: $0, targetIndex: targetIndex) } ?? []
        for item in run.pauseHandoff?.triedActions ?? [] where !tried.contains(item) {
            tried.append(item)
        }
        if tried.isEmpty, let detail = targetIndex.map({ CockpitText.firstLine(run.steps[$0].detail) }), !detail.isEmpty {
            tried.append(detail)
        }
        return tried
    }

    private static func recordedActions(in run: CockpitRun, stepID: UUID, targetIndex: Int?) -> [String] {
        var tried = attemptLines(run.allResults.filter { $0.stepID == stepID })
        let questionsCount = (run.exchanges ?? []).filter { $0.stepID == stepID.uuidString }.count
        if questionsCount > 0 {
            tried.append("Consulted supervisor (\(questionsCount) \(questionsCount == 1 ? "question" : "questions")).")
        }
        let substitutions = (run.substitutions ?? []).filter { $0.replacedStepIDs.contains(stepID) || $0.fromStepIndex == targetIndex }
        tried += substitutions.map { "Delegated substitution: \($0.reason)" }
        return tried
    }

    private static func attemptLines(_ results: [CockpitRun.StepResult]) -> [String] {
        var lines: [String] = []
        var mainAttempt = 0
        for result in results {
            let line = CockpitText.firstLine(result.detail)
            let summary = line.isEmpty ? "no summary" : line
            let verdict = result.passed ? "passed" : "failed"
            if let recovery = result.recoveryAttempt {
                lines.append("Recovery attempt \(recovery) (\(verdict)): \(summary)")
            } else if result.interrupted == true {
                lines.append("Interrupted attempt: \(line.isEmpty ? "partial execution recorded" : line)")
            } else {
                mainAttempt += 1
                lines.append("Step attempt \(mainAttempt) (\(verdict)): \(summary)")
            }
        }
        return lines
    }

    func refreshed(_ persisted: CockpitPauseHandoff) -> CockpitPauseHandoff {
        var handoff = persisted
        handoff.triedActions = triedActions
        handoff.preservedPassedSteps = passedCount
        if handoff.stepID == nil { handoff.stepID = stepID }
        if handoff.stepNumber == nil { handoff.stepNumber = stepNumber }
        if handoff.stepTitle.isEmpty { handoff.stepTitle = stepTitle }
        return handoff
    }

    private func handoff(
        _ cause: CockpitPauseHandoff.Cause,
        summary: String,
        needed: String,
        actions: [CockpitPauseHandoff.ActionKind],
        externalAuthorization: Bool = false
    ) -> CockpitPauseHandoff {
        CockpitPauseHandoff(
            stepID: stepID, stepNumber: stepNumber, stepTitle: stepTitle,
            cause: cause,
            causeSummary: summary,
            triedActions: triedActions,
            neededAction: needed,
            externalAuthorizationRequired: externalAuthorization,
            recommendedActions: actions,
            preservedPassedSteps: passedCount
        )
    }

    // MARK: Pauses read from the state of the run

    var runStateHandoff: CockpitPauseHandoff? {
        delegatesHandoff ?? appRestartedHandoff ?? interruptedHandoff ?? boundaryPausedHandoff ?? pendingWriteHandoff ?? askFirstHandoff
    }

    private var boundaryPausedHandoff: CockpitPauseHandoff? {
        guard run.status == .paused, !run.currentMembers.isEmpty,
              run.currentMembers.allSatisfy({ run.steps[$0].status == .waiting }) else { return nil }
        return handoff(
            .pausedByUser,
            summary: waiting.isEmpty ? "The run is paused before \(stepTitle)." : waiting,
            needed: "Resume the run from \(stepTitle), adjust the remaining plan, or end this run.",
            actions: isManaged ? [.resumeRun, .continueFromEvidence, .openPlanForReview, .endRun] : [.resumeRun, .openPlanForReview, .endRun]
        )
    }

    private var delegatesHandoff: CockpitPauseHandoff? {
        guard !(run.managed?.delegates.isEmpty ?? true) else { return nil }
        return handoff(
            .delegatesRunning,
            summary: "Background processes from the previous step are still running and could modify the workspace.",
            needed: "Stop the surviving background processes before retrying or continuing.",
            actions: [.stopDelegates, .endRun]
        )
    }

    private var appRestartedHandoff: CockpitPauseHandoff? {
        guard run.interruptedByAppClose == true else { return nil }
        return handoff(
            .appRestarted,
            summary: waiting.isEmpty ? "MarkView closed while this step was running. Resumption requires your explicit decision." : waiting,
            needed: "Review the verified evidence and choose how to continue this run.",
            actions: isManaged ? [.continueFromEvidence, .endRun] : [.openPlanForReview, .endRun]
        )
    }

    private var interruptedHandoff: CockpitPauseHandoff? {
        guard run.currentMembers.contains(where: { run.steps[$0].status == .interrupted }) else { return nil }
        return handoff(
            .reconciliationUnknown,
            summary: waiting.isEmpty ? "The step was interrupted and its outcome could not be confirmed automatically." : waiting,
            needed: isManaged
                ? "Inspect the known results and choose whether to continue from evidence or adjust the remaining plan."
                // A stopped run has ended already (BUG-143).
                : "Retry the interrupted step, skip to the next step, "
                    + (run.isUnfinished ? "edit the remaining plan, or end this run." : "or edit the remaining plan."),
            actions: isManaged ? [.continueFromEvidence, .openPlanForReview, .endRun] : [.retryStep, .openPlanForReview, .endRun]
        )
    }

    private var pendingWriteHandoff: CockpitPauseHandoff? {
        guard let pendingWrite = run.pendingWriteApproval, pendingWrite.approved == nil else { return nil }
        return CockpitPauseHandoff.makeForPendingWrite(
            step: CockpitPauseStep(id: stepID ?? pendingWrite.stepID, number: stepNumber, title: stepTitle),
            request: CockpitPendingWriteRequest(
                missingCriteria: pendingWrite.missingCriteria,
                proposedAction: pendingWrite.proposedAction,
                reason: pendingWrite.reason
            ),
            history: CockpitPausedWork(triedActions: triedActions, preservedPassedSteps: passedCount)
        )
    }

    private var askFirstHandoff: CockpitPauseHandoff? {
        guard let step, step.asksFirst == true, run.managed?.decision(for: step.id) == nil else { return nil }
        return handoff(
            .needsApproval,
            summary: "\(step.title) is set to \"Ask me\" and requires your approval before proceeding.",
            needed: "Approve or decline \(step.title).",
            actions: [.approveStep, .endRun]
        )
    }

    // MARK: Pauses read from the failure

    var failureHandoff: CockpitPauseHandoff? {
        unknownEffectsHandoff ?? approvalHandoff ?? externalAuthorizationHandoff ?? blockedControlHandoff ?? neededInputHandoff
    }

    private var unknownEffectsHandoff: CockpitPauseHandoff? {
        guard lastFailureCause == .unknownSideEffects else { return nil }
        return handoff(
            .reconciliationUnknown,
            summary: headline(or: "\(stepTitle) ended with unknown side effects and requires your review before continuing."),
            needed: neededInput ?? "Inspect workspace and external state before retrying or revising the remaining plan.",
            actions: isManaged ? [.continueFromEvidence, .openPlanForReview, .endRun] : [.retryStep, .openPlanForReview, .endRun]
        )
    }

    private var approvalHandoff: CockpitPauseHandoff? {
        guard lastFailureCause == .approvalRequired else { return nil }
        return handoff(
            .needsApproval,
            summary: headline(or: "\(stepTitle) requires your approval before proceeding."),
            needed: neededInput ?? "Review and approve the requested action or open the remaining plan to adjust it.",
            actions: [.openPlanForReview, .retryStep, .endRun]
        )
    }

    private var authenticationAction: String {
        if let needed = neededInput?.trimmingCharacters(in: .whitespacesAndNewlines), !needed.isEmpty {
            return needed
        }
        let firstLine = CockpitText.firstLine(waiting)
        if !firstLine.isEmpty {
            return "Complete the required authentication for \(stepTitle) (\(firstLine)) and retry."
        }
        return "Complete the required external authentication for \(stepTitle) and retry."
    }

    private var externalAuthorizationHandoff: CockpitPauseHandoff? {
        guard lastFailureCause == .authenticationRequired else { return nil }
        return handoff(
            .externalAuthorization,
            summary: headline(or: "\(stepTitle) requires an external authorization that stays with the authorized person."),
            needed: authenticationAction,
            actions: isManaged ? [.retryStep, .continueFromEvidence, .openPlanForReview] : [.retryStep, .openPlanForReview],
            externalAuthorization: true
        )
    }

    /// A control of the run stands in the way: the step said so (`control_blocked`), or it is a CI step that failed where the run may
    /// not repair. Both are facts of the run; the words of the report are not read (BUG-194).
    private var isBlockedByAControl: Bool {
        if lastFailureCause == .controlBlocked { return true }
        guard let step, let targetIndex, run.steps.indices.contains(targetIndex), run.steps[targetIndex].status == .failed else { return false }
        return step.verifiesCI && !run.plan.allowsRepair(by: run.switches ?? CockpitLiveSwitches())
    }

    private var blockedControlHandoff: CockpitPauseHandoff? {
        guard isBlockedByAControl else { return nil }
        return handoff(
            .controlBlocked,
            summary: headline(or: "Effective run controls do not permit the action required by this step."),
            needed: neededInput ?? "Open the remaining plan to adjust controls or revise the blocked step.",
            actions: [.openPlanForReview, .retryStep]
        )
    }

    private var neededInputHandoff: CockpitPauseHandoff? {
        guard let neededInput, !neededInput.isEmpty else { return nil }
        return handoff(
            .needsInput,
            summary: headline(or: "\(stepTitle) needs your input to proceed."),
            needed: neededInput,
            actions: isManaged ? [.retryStep, .continueFromEvidence] : [.retryStep, .openPlanForReview]
        )
    }

    /// A limit of the plan is used up, by what the run has used: its working time or its fix cycles.
    private var limitIsUsedUp: Bool {
        let controls = run.plan.controls
        let limits = CockpitRunLimits(
            remainingTimeSeconds: CockpitStepMeter.remainingSeconds(limitMinutes: controls.timeLimitMinutes, used: run.activeSeconds ?? 0),
            remainingFixCycles: controls.fixCycleLimit.map { $0 - (run.fixCyclesUsed ?? 0) }
        )
        return limits.timeExhausted || limits.fixCyclesExhausted
    }

    var stalledHandoff: CockpitPauseHandoff {
        handoff(
            limitIsUsedUp ? .limitReached : .prerequisiteFailed,
            summary: headline(or: "The run is paused."),
            needed: "Retry the step, adjust the remaining plan, or continue from verified evidence.",
            actions: isManaged ? [.retryStep, .continueFromEvidence, .openPlanForReview] : [.retryStep, .openPlanForReview]
        )
    }
}
