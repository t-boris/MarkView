import Foundation

// MARK: - Step failure and recovery

/// A step that failed where the run would pause, with what choosing its remedy needs.
private struct CockpitFailedStep {
    let plan: CockpitPlan
    let step: CockpitStep
    let stepIndex: Int
    let passedCount: Int
    let isManaged: Bool
    let liveSwitches: CockpitLiveSwitches
}

/// What a pause that needs a changed plan tells the owner.
private struct CockpitPlanChangeRequest {
    let summary: String
    let neededAction: String
}

/// What became of giving a failed step to another agent.
private enum CockpitSubstitutionOutcome {
    case applied
    /// The run has no approval to substitute under.
    case unavailable
    /// The owner has to change the plan: no other agent, the validator's refusal, or the change could not be applied.
    case needsPlanChange(CockpitPlanChangeRequest)
}

/// A replacement step the planner proposes for a failed one, and why.
private struct CockpitSubstitutionCandidate {
    let plan: CockpitPlan
    let reason: String
    let evidence: String
    let priorFingerprint: String
}

extension CockpitSession {
    /// Diagnoses a pausing step failure or failed recovery attempt to choose an alternate authorized remedy,
    /// apply a validated delegated substitution, or persist an actionable pause handoff (REQ-002, REQ-003).
    func handleStepFailure(_ reply: inout CockpitHostReply, task: CockpitHostTask, reviewed: ReviewedExecution, stepID: UUID) async {
        guard let stepIndex = reviewed.plan.steps.firstIndex(where: { $0.id == stepID }) else { return }
        let step = reviewed.plan.steps[stepIndex]
        if stepIndex == reviewed.plan.steps.count - 1 && task.recoveryAttempt != nil {
            verifyRecoveredFinalStep(&reply, task: task, reviewed: reviewed, stepIndex: stepIndex)
            return
        }
        guard step.isPrerequisite || task.recoveryAttempt != nil else { return }

        let failed = CockpitFailedStep(plan: reviewed.plan, step: step, stepIndex: stepIndex,
                                       passedCount: execution?.record?.steps.filter { $0.status == .passed }.count ?? 0,
                                       isManaged: reviewed.plan.feature != nil,
                                       liveSwitches: execution?.liveCuts ?? CockpitLiveSwitches())
        let tried = execution?.triedRemedies(forStep: task.step.id) ?? []

        switch diagnosis(of: failed, result: reply.result, task: task, tried: tried) {
        case .tryRemedy(let assignment, _):
            // Let a configured primary recovery run on attempt 1 when it hasn't been tried yet;
            // otherwise direct Temporal to try the alternate evidence-supported remedy.
            reply.result.nextRecoveryAssignment = Self.untriedPrimaryRecovery(of: step, task: task, tried: tried) ?? assignment
            reply.result.pauseForOwner = nil

        case .proposeSubstitution(let reason):
            switch await substitute(failed, reason: reason, detail: reply.result.detail, task: task) {
            case .applied:
                break
            case .unavailable:
                reply.result.pauseForOwner = true
                reply.result.nextRecoveryAssignment = nil
            case .needsPlanChange(let request):
                requirePlanChange(&reply, failed: failed, request)
            }

        case .pauseForOwner(let cause, let neededAction, let externalAuth):
            pauseFailedStep(&reply, failed: failed, cause: cause, need: (action: neededAction, externalAuthorization: externalAuth))
        }
    }

    /// A step whose agent cannot work at all (`agent_unavailable`) goes to another agent whatever kind of step it is, when the
    /// plan's approval delegated substitutions; true when the plan was changed so and the step runs again. Nothing pauses here: a
    /// step that could not be handed over fails as its kind does (the run goes on after an ordinary step, BUG-130). The revision
    /// reaches the workflow before this step's result does, so the workflow runs the step again and not the next one.
    func handOver(_ reply: CockpitHostReply, task: CockpitHostTask, reviewed: ReviewedExecution, stepID: UUID) async -> Bool {
        // Not a step that ran together with others: the workflow starts again from the replaced step, and would run the members
        // after it a second time.
        guard reply.error.isEmpty, !reply.result.passed, reply.result.failureCause == .agentUnavailable,
              (task.groupMembers?.count ?? 1) <= 1,
              let stepIndex = reviewed.plan.steps.firstIndex(where: { $0.id == stepID }) else { return false }
        let failed = CockpitFailedStep(plan: reviewed.plan, step: reviewed.plan.steps[stepIndex], stepIndex: stepIndex,
                                       passedCount: execution?.record?.steps.filter { $0.status == .passed }.count ?? 0,
                                       isManaged: reviewed.plan.feature != nil,
                                       liveSwitches: execution?.liveCuts ?? CockpitLiveSwitches())
        guard case .proposeSubstitution(let reason) = diagnosis(of: failed, result: reply.result, task: task, tried: []),
              case .applied = await substitute(failed, reason: reason, detail: reply.result.detail, task: task) else { return false }
        return true
    }

    private func pauseFailedStep(_ reply: inout CockpitHostReply, failed: CockpitFailedStep, cause: CockpitPauseHandoff.Cause,
                                 need: (action: String, externalAuthorization: Bool)) {
        Self.holdForOwner(&reply, neededAction: need.action)
        reply.result.nextRecoveryReadOnly = nil
        let summary = CockpitText.firstLine(reply.result.detail)
        execution?.setPauseHandoff(CockpitPauseHandoff(
            stepID: failed.step.id,
            stepNumber: failed.stepIndex + 1,
            stepTitle: failed.step.title,
            cause: cause,
            causeSummary: summary.isEmpty ? "\(failed.step.title) could not proceed." : summary,
            triedActions: [],
            neededAction: need.action,
            externalAuthorizationRequired: need.externalAuthorization,
            recommendedActions: Self.recommendedActions(for: cause, isManaged: failed.isManaged),
            preservedPassedSteps: failed.passedCount
        ))
    }

    /// The next actions offered on a pause, by its cause.
    static func recommendedActions(for cause: CockpitPauseHandoff.Cause, isManaged: Bool) -> [CockpitPauseHandoff.ActionKind] {
        switch cause {
        case .controlBlocked, .planChangeNeeded, .limitReached:
            return [.openPlanForReview, .retryStep, .endRun]
        case .needsInput:
            return isManaged ? [.retryStep, .continueFromEvidence] : [.retryStep, .openPlanForReview]
        default:
            return isManaged ? [.retryStep, .continueFromEvidence, .openPlanForReview] : [.retryStep, .openPlanForReview]
        }
    }

    /// Makes the reply pause the run for the owner, asking for `neededAction` unless the step already said what it needs.
    static func holdForOwner(_ reply: inout CockpitHostReply, neededAction: String) {
        reply.result.pauseForOwner = true
        reply.result.nextRecoveryAssignment = nil
        reply.result.nextRecoveryReadOnly = nil
        if reply.result.neededInput?.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ?? true {
            reply.result.neededInput = neededAction
        }
    }

    /// A recovery attempt of the final step is judged like the final step itself.
    private func verifyRecoveredFinalStep(_ reply: inout CockpitHostReply, task: CockpitHostTask, reviewed: ReviewedExecution, stepIndex: Int) {
        guard let runRecord = execution?.record else { return }
        let step = reviewed.plan.steps[stepIndex]
        let preview = runRecord.previewingStepResult(stepID: step.id,
                                                     CockpitStepOutcome(reply.result, recoveryAttempt: task.recoveryAttempt))
        let verification = CockpitFinalVerification(preview: preview, verdict: CockpitCompletionVerifier.evaluate(preview), step: step,
                                                    stepIndex: stepIndex, isManaged: reviewed.plan.feature != nil,
                                                    attemptsUsed: task.recoveryAttempt ?? 0)
        applyPostVerificationDecision(&reply, verification: verification, task: task)
    }

    private func diagnosis(of failed: CockpitFailedStep, result: CockpitHostResult, task: CockpitHostTask,
                           tried: [String]) -> CockpitRecoveryDecision {
        let priorFailureDetails = (execution?.record?.allResults ?? [])
            .filter { $0.stepID == failed.step.id && !$0.passed }
            .map(\.detail)
        let currentApproval = execution?.record?.approval
        let fullAccessArgs = Dictionary(uniqueKeysWithValues: CLITool.allCases.map { ($0.displayName, $0.fullAccessArgs) })
        let substitution = CockpitSubstitutionAllowance(
            availableAgents: agents.map(\.name),
            agentFullAccessArgs: fullAccessArgs,
            delegated: currentApproval?.delegatedSubstitutions ?? false,
            used: execution?.record?.substitutions?.count ?? 0,
            limit: currentApproval?.substitutionLimit ?? CockpitSubstitutionDelegation.defaultLimit)
        return CockpitRecoveryPlanner.diagnose(CockpitRecoveryRequest(
            step: failed.step,
            plan: failed.plan,
            failure: CockpitFailureReport(detail: result.detail, neededInput: result.neededInput, cause: result.failureCause,
                                          priorDetails: priorFailureDetails),
            attempts: CockpitAttemptBudget(used: task.recoveryAttempt ?? (execution?.record?.recoveryAttempts ?? 0),
                                           max: failed.step.recovery?.boundedAttempts ?? CockpitStepRecovery.maxAllowedAttempts,
                                           tried: tried),
            conditions: CockpitRecoveryConditions(
                liveSwitches: failed.liveSwitches,
                limits: CockpitRunLimits(remainingTimeSeconds: execution?.remainingTimeSeconds(),
                                         remainingFixCycles: execution?.remainingFixCycles()),
                substitution: substitution)
        ))
    }

    private static func untriedPrimaryRecovery(of step: CockpitStep, task: CockpitHostTask, tried: [String]) -> String? {
        guard task.recoveryAttempt == nil, let primary = step.recovery?.trimmedAssignment, !primary.isEmpty,
              !tried.contains(primary) else { return nil }
        return primary
    }

    /// Replaces the failed step with another agent's when the plan's approval delegated that; what the owner is asked for otherwise.
    private func substitute(_ failed: CockpitFailedStep, reason: String, detail: String, task: CockpitHostTask) async -> CockpitSubstitutionOutcome {
        guard let execution, let runRecord = execution.record, let approval = runRecord.approval else { return .unavailable }
        let step = failed.step
        guard let altAgent = agents.first(where: { $0.name != step.agent && !$0.permissions.isEmpty }) else {
            return .needsPlanChange(CockpitPlanChangeRequest(summary: "Owner approval required: \(reason)",
                                    neededAction: "Open the remaining plan to revise or replace \(step.title), then continue."))
        }
        let first = CockpitText.firstLine(detail)
        let proposal = CockpitSubstitutionCandidate(
            plan: CockpitRecoveryPlanner.substituteAgent(in: failed.plan, stepIndex: failed.stepIndex, newAgent: altAgent.name),
            reason: reason,
            evidence: first.isEmpty ? "Step \(failed.stepIndex + 1) (\(step.title)) failed." : first,
            priorFingerprint: task.planFingerprint)
        let env = await probeFeasibilityEnvironment(for: proposal.plan)
        let validation = CockpitSubstitutionValidator.validate(CockpitSubstitutionProposal(
            candidate: proposal.plan,
            approvedPlan: failed.plan,
            approval: approval,
            liveSwitches: failed.liveSwitches,
            usedSubstitutions: runRecord.substitutions?.count ?? 0,
            fromStepIndex: failed.stepIndex,
            reason: reason,
            evidence: proposal.evidence,
            environment: env
        ))
        switch validation {
        case .success(let newApproval):
            do {
                try await apply(proposal, approval: newApproval, failed: failed, on: execution)
                return .applied
            } catch {
                return .needsPlanChange(CockpitPlanChangeRequest(
                    summary: "Delegated substitution could not be applied: \(error.localizedDescription)",
                    neededAction: "Open the remaining plan to review and approve a replacement step, then continue."))
            }
        case .failure(let rejection):
            return .needsPlanChange(CockpitPlanChangeRequest(summary: "Owner approval required: \(rejection.localizedDescription)",
                                    neededAction: "Open the remaining plan to review and approve the proposed change."))
        }
    }

    private func apply(_ proposal: CockpitSubstitutionCandidate, approval: CockpitApproval, failed: CockpitFailedStep,
                       on execution: CockpitExecution) async throws {
        let step = failed.step
        let stepIndex = failed.stepIndex
        let newFingerprint = try CockpitTemporalPlan(proposal.plan).fingerprint
        let subRecord = CockpitSubstitutionRecord(
            at: Date(),
            replacedStepIDs: [step.id],
            replacedStepTitles: [step.title],
            newStepIDs: [proposal.plan.steps[stepIndex].id],
            newStepTitles: [proposal.plan.steps[stepIndex].title],
            reason: proposal.reason,
            evidence: proposal.evidence,
            fromStepIndex: stepIndex,
            priorFingerprint: proposal.priorFingerprint,
            newFingerprint: newFingerprint
        )
        reviewedExecutions[newFingerprint] = ReviewedExecution(plan: proposal.plan, productionConfirmed: approval.productionConfirmed)
        try await execution.applyDelegatedSubstitution(
            subRecord,
            plan: proposal.plan,
            approval: approval,
            step: stepIndex,
            explanation: "Applied delegated substitution from step \(stepIndex + 1): \(proposal.reason)"
        )
    }

    private func requirePlanChange(_ reply: inout CockpitHostReply, failed: CockpitFailedStep, _ request: CockpitPlanChangeRequest) {
        reply.result.pauseForOwner = true
        reply.result.nextRecoveryAssignment = nil
        execution?.setPauseHandoff(CockpitPauseHandoff(
            stepID: failed.step.id,
            stepNumber: failed.stepIndex + 1,
            stepTitle: failed.step.title,
            cause: .planChangeNeeded,
            causeSummary: request.summary,
            triedActions: [],
            neededAction: request.neededAction,
            externalAuthorizationRequired: false,
            recommendedActions: [.openPlanForReview, .retryStep, .endRun],
            preservedPassedSteps: failed.passedCount
        ))
    }
}
