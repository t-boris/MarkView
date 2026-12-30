import Foundation

/// What post-verification may still do on its own: gather evidence, or repair along a path the plan already authorizes.
extension CockpitCompletionVerifier {
    /// Gather fresh evidence (strictly read-only, AC 6, DEC-038).
    static func freshEvidenceDecision(_ request: CockpitPostVerificationRequest) -> CockpitPostVerificationDecision? {
        guard onlyEvidenceIsMissing(request) else { return nil }
        let missingCriteria = extractMissingEvidenceCriteria(from: request.verdict, plan: request.run.plan)
        let criteriaList = missingCriteria.isEmpty
            ? "all stated success criteria"
            : missingCriteria.joined(separator: "; ")
        let assignment = "Gather fresh read-only verification evidence for the missing success criteria without editing any source files, committing, filing bugs, or deploying: \(criteriaList). Inspect the workspace, git history, test/CI logs, and priorResults, then report the concrete evidence in detail so final verification can recheck each criterion."
        guard !request.attempts.normalizedTried.contains(assignment.trimmingCharacters(in: .whitespacesAndNewlines)) else { return nil }
        return .gatherFreshEvidence(
            assignment: assignment,
            criteria: missingCriteria,
            reason: "Final verification left recoverable missing evidence; gathering fresh read-only evidence before rechecking."
        )
    }

    private static func onlyEvidenceIsMissing(_ request: CockpitPostVerificationRequest) -> Bool {
        let verdict = request.verdict
        let cause = request.failure.cause
        let priorUnresolvedFailures = verdict.unresolvedFailures.filter { $0.stepID != request.finalStep.id }
        return (!verdict.missingEvidence.isEmpty || cause == .missingEvidence)
            && verdict.unmetCriteria.isEmpty
            && priorUnresolvedFailures.isEmpty
            && verdict.incompleteDelivery.isEmpty
            && cause?.isRepairableCodeOrCI != true
    }

    /// Authorized CI recovery (AC 6, DEC-038, DEC-037).
    static func authorizedCIRepair(_ request: CockpitPostVerificationRequest) -> CockpitPostVerificationDecision? {
        let plan = request.run.plan
        guard let ciStep = plan.steps.first(where: { $0.verifiesCI && $0.recovery?.isConfigured == true }),
              let ciRecovery = ciStep.recovery,
              plan.allowsRepair(by: request.conditions.liveSwitches),
              isCIGap(request, ciStep: ciStep) else { return nil }
        let primary = ciRecovery.trimmedAssignment
        if !request.attempts.normalizedTried.contains(primary) {
            return .invokeAuthorizedRepair(
                assignment: primary,
                sourceStepID: ciStep.id,
                reason: "Final verification found a recoverable CI gap covered by the run's authorized CI recovery path."
            )
        }
        return alternateCIRepair(request, ciStep: ciStep)
    }

    /// The CI step's repair applies when the final step names a CI or lint failure, or when the CI step itself failed and nothing
    /// resolved it. That a report mentions CI, checks or lint says nothing: "13 checks passed, lint 21 of 21" is no CI gap (BUG-194).
    private static func isCIGap(_ request: CockpitPostVerificationRequest, ciStep: CockpitStep) -> Bool {
        let cause = request.failure.cause
        return cause == .ciFailure || cause == .lintFailure || request.verdict.unresolvedFailures.contains { $0.stepID == ciStep.id }
    }

    private static func alternateCIRepair(_ request: CockpitPostVerificationRequest, ciStep: CockpitStep) -> CockpitPostVerificationDecision? {
        let combinedGapDetail = ([request.failure.detail] + request.verdict.remainingItems)
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty }
            .joined(separator: "\n")
        let diagnosis = CockpitRecoveryPlanner.diagnose(CockpitRecoveryRequest(
            step: ciStep,
            plan: request.run.plan,
            failure: CockpitFailureReport(detail: combinedGapDetail, neededInput: request.failure.neededInput, cause: request.failure.cause),
            attempts: request.attempts,
            conditions: CockpitRecoveryConditions(liveSwitches: request.conditions.liveSwitches, limits: request.conditions.limits)
        ))
        guard case .tryRemedy(let assignment, let reason) = diagnosis else { return nil }
        let trimmed = assignment.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty && !request.attempts.normalizedTried.contains(trimmed) else { return nil }
        return .invokeAuthorizedRepair(assignment: assignment, sourceStepID: ciStep.id, reason: reason)
    }

    /// Other already-authorized step recovery in the approved plan.
    static func authorizedStepRepair(_ request: CockpitPostVerificationRequest) -> CockpitPostVerificationDecision? {
        for failure in request.verdict.unresolvedFailures {
            guard let step = request.run.plan.steps.first(where: { $0.id == failure.stepID }),
                  let recovery = step.recovery,
                  recovery.isConfigured,
                  isPermitted(recovery, of: step, request: request),
                  !request.attempts.normalizedTried.contains(recovery.trimmedAssignment) else { continue }
            return .invokeAuthorizedRepair(
                assignment: recovery.trimmedAssignment,
                sourceStepID: step.id,
                reason: "Final verification found unresolved failure in \(step.title) with an already-authorized recovery path."
            )
        }
        return nil
    }

    private static func isPermitted(_ recovery: CockpitStepRecovery, of step: CockpitStep, request: CockpitPostVerificationRequest) -> Bool {
        let plan = request.run.plan
        let liveSwitches = request.conditions.liveSwitches
        if step.verifiesCI && !plan.allowsRepair(by: liveSwitches) { return false }
        let effective = plan.controls.narrowed(by: liveSwitches)
        let assignment = recovery.trimmedAssignment.lowercased()
        if !effective.fileBugs && assignment.contains("markview_create_bug") { return false }
        return !(CockpitStepPolicy.isDeploymentDisabled(effective.deployment) && assignment.contains("markview_deployments_run"))
    }

    static func revisedPlanForApprovedWrite(
        plan: CockpitPlan,
        approvedWrite: CockpitPendingWriteApproval,
        finalStepIndex: Int
    ) -> CockpitPlan {
        var copy = plan
        guard copy.steps.indices.contains(finalStepIndex) else { return copy }
        let implementer = plan.steps.first(where: { $0.kind == .work })?.agent ?? plan.steps[finalStepIndex].agent
        let assignment = "Owner-approved write action after final verification.\n\nAction: \(approvedWrite.proposedAction)\nMissing criteria to satisfy:\n"
            + approvedWrite.missingCriteria.map { "- \($0)" }.joined(separator: "\n")
            + "\n\nApply only the approved changes within the run's goal, verify locally, and report evidence so read-only final verification can recheck every criterion."
        let repairStep = CockpitStep(
            title: "Owner-approved repair for missing criteria",
            agent: implementer,
            assignment: assignment,
            completionCondition: "The approved write action is completed with evidence so final verification can recheck the missing criteria.",
            isPrerequisite: true,
            kind: plan.feature != nil ? .fix : nil,
            ownerApprovedWrite: true
        )
        copy.steps.insert(repairStep, at: finalStepIndex)
        copy.normalizeGroups()
        return copy
    }

    private static let missingEvidencePrefixes = [
        "Missing verification evidence for criterion: ",
        "Empty evidence for criterion: "
    ]

    /// The criterion a missing-evidence line is about; the line itself when it names none.
    private static func criterionName(inMissingEvidence item: String) -> String {
        guard let prefix = missingEvidencePrefixes.first(where: { item.hasPrefix($0) }) else { return item }
        return String(item.dropFirst(prefix.count))
    }

    private static func trimmedNonEmpty(_ items: [String]) -> [String] {
        items.map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }.filter { !$0.isEmpty }
    }

    private static func uniqueTrimmed(_ items: [String]) -> [String] {
        trimmedNonEmpty(items).reduce(into: []) { unique, item in
            if !unique.contains(item) { unique.append(item) }
        }
    }

    private static func extractMissingEvidenceCriteria(
        from verdict: CockpitCompletionVerdict,
        plan: CockpitPlan
    ) -> [String] {
        let cleaned = uniqueTrimmed(verdict.missingEvidence.map(criterionName(inMissingEvidence:)))
        guard cleaned.isEmpty else { return cleaned }
        let fallback = trimmedNonEmpty(verdict.remainingItems)
        return fallback.isEmpty ? trimmedNonEmpty(plan.successCriteria) : fallback
    }

    static func extractActionableRemainingCriteria(
        from verdict: CockpitCompletionVerdict,
        excludingStepID: UUID? = nil,
        includeMissingEvidenceFallback: Bool
    ) -> [String] {
        let unmet = verdict.unmetCriteria.map { entry in
            entry.hasPrefix("Unmet criterion: ") ? String(entry.dropFirst("Unmet criterion: ".count)) : entry
        }
        let otherFailures = verdict.unresolvedFailures.filter { $0.stepID != excludingStepID }.map(\.label)
        var items = uniqueTrimmed(unmet + otherFailures + verdict.incompleteDelivery)
        if items.isEmpty {
            items = uniqueTrimmed(verdict.unresolvedFailures.filter { $0.stepID == excludingStepID }.map(\.label))
        }
        if items.isEmpty && includeMissingEvidenceFallback {
            items = uniqueTrimmed(verdict.missingEvidence.map(criterionName(inMissingEvidence:)))
        }
        return items.isEmpty ? uniqueTrimmed(verdict.remainingItems) : items
    }
}
