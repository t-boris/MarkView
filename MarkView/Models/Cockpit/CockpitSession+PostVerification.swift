import Foundation
import MarkViewCore

// MARK: - Post-verification and owner write approval

/// The final step's result held against the completion verifier, before Temporal is told about it.
struct CockpitFinalVerification {
    let preview: CockpitRun
    let verdict: CockpitCompletionVerdict
    let step: CockpitStep
    let stepIndex: Int
    let isManaged: Bool
    let attemptsUsed: Int

    var passedCount: Int { preview.steps.prefix(stepIndex).filter { $0.status == .passed }.count }
}

/// The plan with an approved write step, and what resuming the run with it needs.
private struct CockpitApprovedWrite {
    let plan: CockpitPlan
    let approval: CockpitApproval
    let stepIndex: Int
    let productionConfirmed: Bool
    let actionSummary: String
}

extension CockpitSession {
    /// Evaluates the final verification step against the authoritative completion verifier before acknowledging it to Temporal,
    /// routing missing evidence, authorized repair paths, or owner write approvals cleanly (DEC-038, REQ-001).
    func handleFinalVerificationOutcome(_ reply: inout CockpitHostReply, task: CockpitHostTask, reviewed: ReviewedExecution, stepID: UUID) async {
        guard let stepIndex = reviewed.plan.steps.firstIndex(where: { $0.id == stepID }),
              let runRecord = execution?.record else { return }
        let preview = runRecord.previewingStepResult(stepID: stepID, CockpitStepOutcome(reply.result, recoveryAttempt: nil))
        let verdict = CockpitCompletionVerifier.evaluate(preview)
        if verdict.status == .succeeded && reply.result.passed {
            execution?.setPendingWriteApproval(nil)
            return
        }
        let verification = CockpitFinalVerification(preview: preview, verdict: verdict, step: reviewed.plan.steps[stepIndex],
                                                    stepIndex: stepIndex, isManaged: reviewed.plan.feature != nil,
                                                    attemptsUsed: execution?.record?.recoveryAttempts ?? 0)
        applyPostVerificationDecision(&reply, verification: verification, task: task)
    }

    func applyPostVerificationDecision(_ reply: inout CockpitHostReply, verification: CockpitFinalVerification, task: CockpitHostTask) {
        let decision = CockpitCompletionVerifier.planPostVerification(CockpitPostVerificationRequest(
            run: verification.preview,
            finalStep: verification.step,
            verdict: verification.verdict,
            failure: CockpitFailureReport(detail: reply.result.detail, neededInput: reply.result.neededInput,
                                          cause: reply.result.failureCause),
            attempts: CockpitAttemptBudget(used: verification.attemptsUsed,
                                           tried: execution?.triedRemedies(forStep: task.step.id) ?? []),
            conditions: CockpitRecoveryConditions(
                liveSwitches: execution?.liveCuts ?? CockpitLiveSwitches(),
                limits: CockpitRunLimits(remainingTimeSeconds: execution?.remainingTimeSeconds(),
                                         remainingFixCycles: execution?.remainingFixCycles()))
        ))
        switch decision {
        case .verified:
            return

        case .gatherFreshEvidence(let assignment, _, let reason):
            Self.assignRecovery(&reply, assignment: assignment, readOnly: true)
            Self.appendVerifierSummary(reason, verdict: verification.verdict, to: &reply.result.detail)

        case .invokeAuthorizedRepair(let assignment, _, let reason):
            Self.assignRecovery(&reply, assignment: assignment, readOnly: false)
            Self.appendVerifierSummary(reason, verdict: verification.verdict, to: &reply.result.detail)

        case .requestOwnerWriteApproval(let proposedAction, let missingCriteria, let reason):
            requestWriteApproval(&reply, verification: verification, request: CockpitPendingWriteApproval(
                stepID: verification.step.id,
                missingCriteria: missingCriteria,
                proposedAction: proposedAction,
                reason: reason
            ))

        case .pauseForOwner(let cause, let neededAction, let externalAuth):
            pauseAfterVerification(&reply, verification: verification, cause: cause,
                                   need: (action: neededAction, externalAuthorization: externalAuth))
        }
    }

    private func pauseAfterVerification(_ reply: inout CockpitHostReply, verification: CockpitFinalVerification,
                                        cause: CockpitPauseHandoff.Cause, need: (action: String, externalAuthorization: Bool)) {
        let originallyPassed = reply.result.passed
        reply.result.passed = false
        Self.holdForOwner(&reply, neededAction: need.action)
        if originallyPassed {
            Self.appendVerifierSummary(verification.verdict.summary, verdict: verification.verdict, to: &reply.result.detail)
        }
        execution?.setPauseHandoff(CockpitPauseHandoff(
            stepID: verification.step.id,
            stepNumber: verification.stepIndex + 1,
            stepTitle: verification.step.title,
            cause: cause,
            causeSummary: Self.verificationPauseSummary(verification, originallyPassed: originallyPassed, detail: reply.result.detail),
            triedActions: [],
            neededAction: need.action,
            externalAuthorizationRequired: need.externalAuthorization,
            recommendedActions: Self.actionsAfterVerification(cause, isManaged: verification.isManaged),
            preservedPassedSteps: verification.passedCount
        ))
    }

    private static func assignRecovery(_ reply: inout CockpitHostReply, assignment: String, readOnly: Bool) {
        reply.result.passed = false
        reply.result.nextRecoveryAssignment = assignment
        reply.result.nextRecoveryReadOnly = readOnly
        reply.result.pauseForOwner = nil
    }

    private func requestWriteApproval(_ reply: inout CockpitHostReply, verification: CockpitFinalVerification,
                                      request: CockpitPendingWriteApproval) {
        reply.result.passed = false
        reply.result.nextRecoveryAssignment = nil
        reply.result.nextRecoveryReadOnly = nil
        reply.result.pauseForOwner = true
        reply.result.neededInput = request.proposedAction
        Self.appendVerifierSummary(request.reason, verdict: verification.verdict, to: &reply.result.detail)
        execution?.setPendingWriteApproval(request)
        execution?.setPauseHandoff(CockpitPauseHandoff.makeForPendingWrite(
            step: CockpitPauseStep(id: verification.step.id, number: verification.stepIndex + 1, title: verification.step.title),
            request: CockpitPendingWriteRequest(missingCriteria: request.missingCriteria, proposedAction: request.proposedAction,
                                                reason: request.reason),
            history: CockpitPausedWork(triedActions: [], preservedPassedSteps: verification.passedCount)
        ))
    }

    /// Adds to the step's detail what the verifier found and the detail does not say yet.
    private static func appendVerifierSummary(_ summaryText: String, verdict: CockpitCompletionVerdict, to detail: inout String) {
        var lines: [String] = []
        let trimmedSummary = summaryText.trimmingCharacters(in: .whitespacesAndNewlines)
        if !trimmedSummary.isEmpty && !detail.contains(trimmedSummary) {
            lines.append(trimmedSummary)
        }
        let remaining = verdict.remainingItems
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty && !detail.contains($0) }
        if !remaining.isEmpty {
            lines.append("Remaining items:\n" + remaining.map { "- \($0)" }.joined(separator: "\n"))
        }
        guard !lines.isEmpty else { return }
        let separator = detail.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? "" : "\n\n"
        detail += separator + lines.joined(separator: "\n")
    }

    private static func actionsAfterVerification(_ cause: CockpitPauseHandoff.Cause, isManaged: Bool) -> [CockpitPauseHandoff.ActionKind] {
        switch cause {
        case .needsApproval:
            return isManaged ? [.approveStep, .openPlanForReview, .endRun] : [.openPlanForReview, .retryStep, .endRun]
        case .reconciliationUnknown:
            return isManaged ? [.continueFromEvidence, .openPlanForReview, .endRun] : [.retryStep, .openPlanForReview, .endRun]
        default:
            return recommendedActions(for: cause, isManaged: isManaged)
        }
    }

    private static func verificationPauseSummary(_ verification: CockpitFinalVerification, originallyPassed: Bool, detail: String) -> String {
        if !originallyPassed {
            let first = CockpitText.firstLine(detail)
            if !first.isEmpty { return first }
        }
        if !verification.verdict.summary.isEmpty { return verification.verdict.summary }
        return "\(verification.step.title) could not verify completion."
    }

    // MARK: Post-verification owner write approval

    /// Approves a newly discovered write action requested after final verification and resumes the same run
    /// with its history and completed steps preserved (DEC-038, REQ-001).
    func approvePendingWriteAndResume(_ run: CockpitRun) {
        guard let pending = run.pendingWriteApproval, pending.approved == nil,
              !revisingExecution, !startingExecution else { return }
        let finalIndex = run.plan.steps.firstIndex(where: { $0.id == pending.stepID }) ?? (run.plan.steps.count - 1)
        guard run.plan.steps.indices.contains(finalIndex) else { return }
        let revised = CockpitCompletionVerifier.revisedPlanForApprovedWrite(
            plan: run.plan,
            approvedWrite: pending,
            finalStepIndex: finalIndex
        )
        let prodConfirmed = run.approval?.productionConfirmed ?? false
        guard let approval = Self.approvalForWrite(revised, of: run, startingStep: finalIndex) else {
            error = "The approved write step could not be added to this plan."
            return
        }
        let write = CockpitApprovedWrite(plan: revised, approval: approval, stepIndex: finalIndex,
                                         productionConfirmed: prodConfirmed, actionSummary: pending.proposedAction)
        if let execution = self.execution, execution.runID == run.id, execution.isActive, execution.state?.status == "paused" {
            replanWithWrite(write, execution: execution)
        } else {
            relaunchWithWrite(write, run: run)
        }
    }

    /// The approval of the revised plan, carrying over what the owner had confirmed and delegated for the run.
    private static func approvalForWrite(_ revised: CockpitPlan, of run: CockpitRun, startingStep: Int) -> CockpitApproval? {
        CockpitApproval(
            plan: revised,
            productionConfirmed: run.approval?.productionConfirmed ?? false,
            delegation: CockpitSubstitutionDelegation(
                allowed: run.approval?.delegatedSubstitutions ?? false,
                maxSubstitutions: run.approval?.substitutionLimit ?? CockpitSubstitutionDelegation.defaultLimit),
            review: CockpitLaunchReview(startingStep: startingStep, blockersConfirmed: run.approval?.blockersConfirmed ?? false,
                                        disclosedBlockers: run.approval?.disclosedBlockers ?? [])
        )
    }

    private func replanWithWrite(_ write: CockpitApprovedWrite, execution: CockpitExecution) {
        let fingerprint: String
        do { fingerprint = try CockpitTemporalPlan(write.plan).fingerprint } catch {
            // Nothing is replanned: the run stays paused with its approval request.
            AppLog.app.error("Cockpit could not fingerprint a plan with an approved write: \(error.localizedDescription, privacy: .private)")
            return
        }
        reviewedExecutions[fingerprint] = ReviewedExecution(plan: write.plan, productionConfirmed: write.productionConfirmed)
        pendingPlan = write.plan
        revisingExecution = true
        error = nil
        tasks.store(Task { [weak self] in
            do {
                await execution.decidePendingWriteApproval(approved: true)
                try await execution.replan(write.plan, approval: write.approval, step: write.stepIndex)
                self?.screen = .live
            } catch {
                self?.error = error.localizedDescription
                if execution.record?.pendingRevision == nil { self?.pendingPlan = nil }
            }
            self?.revisingExecution = false
        }, for: "approve-write-resume")
    }

    private func relaunchWithWrite(_ write: CockpitApprovedWrite, run: CockpitRun) {
        error = nil
        startBlocker = nil
        let root = self.root
        let runID = run.id
        tasks.store(Task { [weak self] in
            guard let self else { return }
            await self.stopActiveExecutionIfMatching(runID)
            guard !self.closingProject, !Task.isCancelled else { return }
            let latest = (try? await Task.detached { try CockpitRunStore.load(runID, root: root) }.value) ?? run
            guard latest.pendingWriteApproval?.approved == nil else { return }
            self.launch(CockpitLaunchOrder(
                plan: write.plan,
                approval: write.approval,
                index: write.stepIndex,
                recovering: latest,
                productionConfirmed: write.productionConfirmed,
                recoveryMode: .approvedWrite(actionSummary: write.actionSummary)
            ))
        }, for: "approve-write-resume")
    }

    /// Declines a proposed post-verification write action and keeps the run paused so the owner can revise the plan or end it (DEC-038).
    func declinePendingWrite(_ run: CockpitRun) {
        guard let pending = run.pendingWriteApproval, pending.approved == nil else { return }
        error = nil
        let declinedNotice = Self.declinedNotice(for: pending)
        if let execution = self.execution, execution.runID == run.id, execution.isActive {
            declineInExecution(execution, run: run, notice: declinedNotice)
        } else {
            declineInSavedRun(run, notice: declinedNotice)
        }
    }

    private static func declinedNotice(for pending: CockpitPendingWriteApproval) -> String {
        let proposedSummary = CockpitText.firstLine(pending.proposedAction)
        return proposedSummary.isEmpty
            ? "You declined the proposed write action. Open the plan to revise the remaining steps or end this run."
            : "You declined the proposed write action (\(proposedSummary)). Open the plan to revise the remaining steps or end this run."
    }

    private func declineInExecution(_ execution: CockpitExecution, run: CockpitRun, notice: String) {
        tasks.store(Task { [weak self] in
            await execution.decidePendingWriteApproval(approved: false)
            guard self != nil else { return }
            let updated = execution.record ?? run
            var handoff = updated.pauseHandoff ?? CockpitPauseHandoff.make(for: updated)
            handoff.recommendedActions = handoff.recommendedActions.filter { $0 != .approveWriteAction }
            if handoff.recommendedActions.isEmpty {
                handoff.recommendedActions = [.openPlanForReview, .endRun]
            }
            handoff.neededAction = notice
            execution.setPauseHandoff(handoff)
        }, for: "decline-write")
    }

    private func declineInSavedRun(_ run: CockpitRun, notice: String) {
        let root = self.root
        let runID = run.id
        tasks.store(Task { [weak self] in
            do {
                try await Task.detached {
                    var saved = try CockpitRunStore.load(runID, root: root)
                    saved.decidePendingWriteApproval(approved: false)
                    saved.setPauseHandoff(nil)
                    var handoff = CockpitPauseHandoff.make(for: saved)
                    handoff.recommendedActions = [.openPlanForReview, .endRun]
                    handoff.neededAction = notice
                    saved.setPauseHandoff(handoff)
                    try CockpitRunStore.save(saved, root: root)
                }.value
            } catch {
                self?.error = "The run could not be updated: \(error.localizedDescription)"
            }
            self?.loadRuns()
        }, for: "decline-write")
    }
}
