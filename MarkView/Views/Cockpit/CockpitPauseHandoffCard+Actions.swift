import SwiftUI

/// The buttons under a pause: what answers the pause, then how the run goes on or ends.
extension CockpitPauseHandoffCard {
    func actionRow(_ facts: Facts) -> some View {
        HStack(spacing: 8) {
            stopProcessesButton(facts)
            stepApprovalButtons(facts.handoff)
            writeApprovalButtons(facts)
            supervisorButton(facts.aliveDelegates)
            if isOrdinaryInterrupted(facts) {
                interruptedButtons
            } else {
                continuationButtons(facts)
            }
            endRunButton(facts.handoff)
            Spacer(minLength: 0)
        }
    }

    private var isAnswering: Bool { session.answeringRuns.contains(run.id) }

    private var blockedByOtherLiveRun: Bool { !live && session.execution?.isActive == true }

    private func isOrdinaryInterrupted(_ facts: Facts) -> Bool {
        !facts.isManaged && phase == .interrupted && (run.status == .paused || run.status == .stopped)
    }

    @ViewBuilder private func stopProcessesButton(_ facts: Facts) -> some View {
        if facts.handoff.recommendedActions.contains(.stopDelegates), !facts.aliveDelegates.isEmpty {
            Button("Stop these processes") { session.stopDelegates(run) }
                .buttonStyle(.borderedProminent).controlSize(.small)
        }
    }

    @ViewBuilder private func stepApprovalButtons(_ handoff: CockpitPauseHandoff) -> some View {
        if handoff.recommendedActions.contains(.approveStep), live, let stepID = handoff.stepID {
            Button("Approve") { session.decide(stepID: stepID, approved: true) }
                .buttonStyle(.borderedProminent).controlSize(.small)
            Button("Decline") { session.decide(stepID: stepID, approved: false) }
                .buttonStyle(.bordered).controlSize(.small)
        }
    }

    @ViewBuilder private func writeApprovalButtons(_ facts: Facts) -> some View {
        if facts.handoff.recommendedActions.contains(.approveWriteAction), let pendingWrite = run.pendingWriteApproval, pendingWrite.approved == nil {
            Button("Approve write & resume") { session.approvePendingWriteAndResume(run) }
                .buttonStyle(.borderedProminent).controlSize(.small)
                .disabled(session.revisingExecution || session.startingExecution || blockedByOtherLiveRun || !facts.aliveDelegates.isEmpty)
            Button("Decline") { session.declinePendingWrite(run) }
                .buttonStyle(.bordered).controlSize(.small)
                .disabled(session.revisingExecution || session.startingExecution)
        }
    }

    @ViewBuilder private func supervisorButton(_ aliveDelegates: [CockpitProcessRecord]) -> some View {
        if run.liveControls.supervisor, CockpitConversation.isOffered(for: run), canAct || !live {
            let again = run.conversation?.undecided.map { $0.pause == CockpitAutopilot.pauseKey(run) && $0.byOwner != true } ?? false
            Button(again ? "Ask the supervisor again" : "Let the supervisor decide") { session.decideForOwner(run, byOwner: true) }
                .buttonStyle(.borderedProminent).controlSize(.small)
                .disabled(!canContinue(aliveDelegates: aliveDelegates) || isAnswering)
                .help("The supervisor decides this stop in your place, inside the controls you approved, and the run goes on.")
        }
    }

    // MARK: An interrupted run that Cockpit does not manage

    @ViewBuilder private var interruptedButtons: some View {
        let interruptedIndex = run.currentMembers.first(where: { run.steps[$0].status == .interrupted }) ?? run.currentIndex
        if let interruptedIndex {
            Button("Retry step \(interruptedIndex + 1)") {
                session.retryInterruptedStep(run, skipToNext: false)
            }
            .buttonStyle(.borderedProminent).controlSize(.small)
            .disabled(session.startingExecution || blockedByOtherLiveRun)
        }
        if let nextIndex = stepAfterGroup(of: interruptedIndex) {
            Button("Skip to step \(nextIndex + 1)") {
                session.retryInterruptedStep(run, skipToNext: true)
            }
            .buttonStyle(.bordered).controlSize(.small)
            .disabled(session.startingExecution || blockedByOtherLiveRun)
        }
        recoveryButton("Edit plan & continue", usePending: false)
        if run.pendingRevision != nil {
            recoveryButton("Review pending plan", usePending: true)
        }
    }

    private func stepAfterGroup(of index: Int?) -> Int? {
        index.flatMap { idx in
            let upper = run.plan.group(containing: idx).upperBound
            return run.plan.steps.indices.contains(upper) ? upper : nil
        }
    }

    private func recoveryButton(_ title: String, usePending: Bool) -> some View {
        Button(title) {
            if live { session.stopAndPrepareRecovery(run, usePending: usePending) }
            else { session.prepareRecovery(run, usePending: usePending) }
        }
        .buttonStyle(.bordered).controlSize(.small)
        .disabled(session.loadingRecovery || blockedByOtherLiveRun)
    }

    // MARK: Every other pause

    @ViewBuilder private func continuationButtons(_ facts: Facts) -> some View {
        let actions = facts.handoff.recommendedActions
        if actions.contains(.retryStep), canRetry(facts) {
            retryButton(facts)
        }
        if actions.contains(.resumeRun), canAct {
            Button("Resume") { session.control("resume") }
                .buttonStyle(.borderedProminent).controlSize(.small)
        }
        if facts.isManaged, actions.contains(.continueFromEvidence) {
            continueFromEvidenceButton(facts.aliveDelegates)
        }
        if actions.contains(.openPlanForReview) {
            Button("Open remaining plan") { session.openPlanForRun(run) }
                .buttonStyle(.bordered).controlSize(.small).disabled(isAnswering)
        }
    }

    /// A run paused on a failed step that no window runs any more (after a restart) retries in a new workflow from that step.
    private func canRetry(_ facts: Facts) -> Bool {
        let isCurrentFailed = run.currentMembers.contains { run.steps[$0].status == .failed }
        return (canAct || (!live && !facts.isManaged && run.status == .paused)) && (facts.isPrereq || isCurrentFailed)
    }

    private func retryTitle(isPrereq: Bool) -> String {
        let decisions = run.conversation.map { $0.decided != $0.delivered ? $0.decided.count : 0 } ?? 0
        return (isPrereq ? "Retry prerequisite" : "Retry step")
            + (decisions > 0 ? " with \(decisions) \(decisions == 1 ? "decision" : "decisions")" : "")
    }

    @ViewBuilder private func retryButton(_ facts: Facts) -> some View {
        let retry = Button(retryTitle(isPrereq: facts.isPrereq)) { session.retryWithDecisions(run) }
        let disabled = !canContinue(aliveDelegates: facts.aliveDelegates) || isAnswering
        if facts.showConversation { retry.buttonStyle(.borderedProminent).controlSize(.small).disabled(disabled) }
        else { retry.buttonStyle(.bordered).controlSize(.small).disabled(disabled) }
    }

    private func continueFromEvidenceButton(_ aliveDelegates: [CockpitProcessRecord]) -> some View {
        Button(session.continuingManaged ? "Checking evidence…" : "Continue from evidence") { session.continueManagedWithDecisions(run) }
            .buttonStyle(.borderedProminent).controlSize(.small)
            .disabled(!aliveDelegates.isEmpty || session.continuingManaged || blockedByOtherLiveRun || isAnswering)
    }

    // MARK: Ending

    @ViewBuilder private func endRunButton(_ handoff: CockpitPauseHandoff) -> some View {
        if run.isUnfinished, (handoff.recommendedActions.contains(.endRun) || phase.needsAttention), (!live || phase == .interrupted) {
            Button("End run") {
                if live { session.stopAndEndRun(run) } else { session.endRun(run) }
            }
            .buttonStyle(.bordered).controlSize(.small)
            .disabled(session.startingExecution)
        }
    }
}
