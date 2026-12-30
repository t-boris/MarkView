import Foundation

// MARK: Post-verification continuation & owner-approved write (REQ-001, DEC-038)

/// Pending owner approval required before Cockpit may execute any new write action discovered
/// after final verification (DEC-038, REQ-001).
struct CockpitPendingWriteApproval: Codable, Equatable, Sendable {
    var id: UUID = UUID()
    var stepID: UUID
    var missingCriteria: [String]
    var proposedAction: String
    var reason: String
    var requestedAt: Date = Date()
    var approvedAt: Date? = nil
    var approved: Bool? = nil
}

/// Next action chosen when final verification finishes with missing evidence, unmet criteria,
/// or unresolved failures (DEC-038, REQ-001).
enum CockpitPostVerificationDecision: Equatable, Sendable {
    /// Every approved criterion, mandatory check, and delivery requirement is verified.
    case verified
    /// Gather fresh evidence using strictly read-only operations, then recheck final verification.
    case gatherFreshEvidence(assignment: String, criteria: [String], reason: String)
    /// Invoke an already-authorized repair path from the approved plan (such as CI recovery under DEC-037),
    /// then recheck final verification in the same run.
    case invokeAuthorizedRepair(assignment: String, sourceStepID: UUID?, reason: String)
    /// A new write action outside already-authorized repair paths is required; pause and obtain explicit owner approval first (DEC-038).
    case requestOwnerWriteApproval(proposedAction: String, missingCriteria: [String], reason: String)
    /// Cannot continue automatically (exhausted limits, external authentication, unknown side effects, declined mandatory step); produce actionable handoff.
    case pauseForOwner(cause: CockpitPauseHandoff.Cause, neededAction: String, externalAuthorization: Bool)
}

/// A finished final verification put to post-verification planning.
struct CockpitPostVerificationRequest {
    var run: CockpitRun
    var finalStep: CockpitStep
    var verdict: CockpitCompletionVerdict
    var failure: CockpitFailureReport
    var attempts: CockpitAttemptBudget
    var conditions: CockpitRecoveryConditions = CockpitRecoveryConditions()

    var hasInterruptedStep: Bool { run.steps.contains { $0.status == .interrupted } }
}

extension CockpitCompletionVerifier {
    static func planPostVerification(_ request: CockpitPostVerificationRequest) -> CockpitPostVerificationDecision {
        // 1. Every criterion, mandatory check, and delivery obligation is verified.
        if request.verdict.status == .succeeded {
            return .verified
        }
        // 2. Hard limits (AC 8).
        // 3. The cause the step named: authentication, unknown side effects, a blocked control, an approval (ACs 3, 4, 8).
        // 4-5. Conditions that need the owner whatever the cause.
        if let decision = limitPause(request) ?? causeDecision(request) ?? standingPause(request) {
            return decision
        }
        // 7. Gather fresh evidence; 8. use an already-authorized repair path; 9. ask to approve a new write.
        return freshEvidenceDecision(request)
            ?? authorizedCIRepair(request)
            ?? authorizedStepRepair(request)
            ?? ownerWriteRequest(request)
            // 10. Fallback actionable pause naming remaining items.
            ?? remainingItemsPause(request)
    }

    private static func limitPause(_ request: CockpitPostVerificationRequest) -> CockpitPostVerificationDecision? {
        let remaining = request.verdict.remainingItems.count
        if request.conditions.limits.timeExhausted {
            return .pauseForOwner(
                cause: .limitReached,
                neededAction: "The run reached its time limit with \(remaining) remaining item(s). Raise the time limit in Plan or review the completed work.",
                externalAuthorization: false
            )
        }
        if request.conditions.limits.fixCyclesExhausted {
            return .pauseForOwner(
                cause: .limitReached,
                neededAction: "The run reached its fix cycle limit with \(remaining) remaining item(s). Raise the fix cycle limit in Plan or review the current state.",
                externalAuthorization: false
            )
        }
        return nil
    }

    private static func causeDecision(_ request: CockpitPostVerificationRequest) -> CockpitPostVerificationDecision? {
        let failure = request.failure
        let title = request.finalStep.title
        switch failure.cause {
        case .authenticationRequired:
            return authenticationPause(request)
        case .unknownSideEffects:
            let need = failure.explicitNeed
                ?? "Inspect the workspace and external state for \(title) to confirm what changed, then choose how to continue."
            return .pauseForOwner(cause: .reconciliationUnknown, neededAction: need, externalAuthorization: false)
        case .controlBlocked:
            let need = failure.explicitNeed
                ?? "Open the remaining plan to adjust effective controls or revise \(title), then retry."
            return .pauseForOwner(cause: .controlBlocked, neededAction: need, externalAuthorization: false)
        case .approvalRequired:
            return interruptedStepPause(request) ?? requiredWriteApproval(request)
        case .needsInput:
            // The step says it needs something from the person: no repair of the run supplies that.
            return .pauseForOwner(cause: .needsInput, neededAction: remainingItemsAction(request), externalAuthorization: false)
        case .none, .other, .agentUnavailable, .lintFailure, .testFailure, .buildFailure, .ciFailure, .transientFailure, .missingEvidence:
            return nil
        }
    }

    private static func authenticationPause(_ request: CockpitPostVerificationRequest) -> CockpitPostVerificationDecision {
        .pauseForOwner(
            cause: .externalAuthorization,
            neededAction: CockpitRecoveryPlanner.specificAuthenticationRequest(
                step: request.finalStep,
                failureDetail: request.failure.detail,
                neededInput: request.failure.neededInput
            ),
            externalAuthorization: true
        )
    }

    private static func interruptedStepPause(_ request: CockpitPostVerificationRequest) -> CockpitPostVerificationDecision? {
        guard request.hasInterruptedStep else { return nil }
        return .pauseForOwner(
            cause: .reconciliationUnknown,
            neededAction: "An earlier step was interrupted with unknown side effects. Review the reconciliation evidence before continuing.",
            externalAuthorization: false
        )
    }

    private static func requiredWriteApproval(_ request: CockpitPostVerificationRequest) -> CockpitPostVerificationDecision {
        let criteria = extractActionableRemainingCriteria(from: request.verdict, excludingStepID: request.finalStep.id, includeMissingEvidenceFallback: true)
        return .requestOwnerWriteApproval(
            proposedAction: requiredWriteAction(request, criteria: criteria),
            missingCriteria: criteria,
            reason: "Final verification reported that a new write action requires explicit owner approval before proceeding."
        )
    }

    private static func requiredWriteAction(_ request: CockpitPostVerificationRequest, criteria: [String]) -> String {
        if let need = request.failure.explicitNeed {
            return need
        }
        if !criteria.isEmpty {
            return targetedRepairAction(criteria)
        }
        let firstLine = CockpitText.firstLine(request.failure.detail)
        if !firstLine.isEmpty {
            return firstLine
        }
        return "Perform the required write/repair action for \(request.finalStep.title), then rerun read-only final verification."
    }

    private static func targetedRepairAction(_ criteria: [String]) -> String {
        "Perform a targeted write/repair step to resolve the remaining criteria (\(criteria.joined(separator: "; "))), then rerun read-only final verification."
    }

    private static func standingPause(_ request: CockpitPostVerificationRequest) -> CockpitPostVerificationDecision? {
        if let pause = interruptedStepPause(request) {
            return pause
        }
        // A declined mandatory delivery step cannot be recovered without owner approval.
        if request.verdict.incompleteDelivery.contains(where: { $0.hasPrefix("Required delivery step declined:") }) {
            return .pauseForOwner(
                cause: .needsApproval,
                neededAction: "Approve the declined required delivery step or update the checklist before continuing.",
                externalAuthorization: false
            )
        }
        // Post-verification recovery budget.
        let attempts = request.attempts
        if attempts.used >= attempts.max {
            return .pauseForOwner(
                cause: .limitReached,
                neededAction: "Post-verification recovery reached its attempt limit (\(attempts.used) of \(attempts.max)). Remaining items: \(request.verdict.remainingItems.joined(separator: "; ")).",
                externalAuthorization: false
            )
        }
        return nil
    }

    private static func remainingItemsPause(_ request: CockpitPostVerificationRequest) -> CockpitPostVerificationDecision {
        .pauseForOwner(
            cause: .prerequisiteFailed,
            neededAction: remainingItemsAction(request),
            externalAuthorization: false
        )
    }

    private static func remainingItemsAction(_ request: CockpitPostVerificationRequest) -> String {
        let summary = request.verdict.remainingItems
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty }
            .joined(separator: "; ")
        if let explicit = request.failure.explicitNeed {
            if !summary.isEmpty && !explicit.contains(summary) {
                return "\(explicit) Remaining items: \(summary)."
            }
            return explicit
        }
        if !summary.isEmpty {
            return "Review the remaining verification items before continuing: \(summary)."
        }
        return "Review the final verification outcome for \(request.finalStep.title) before continuing."
    }

    private static func ownerWriteRequest(_ request: CockpitPostVerificationRequest) -> CockpitPostVerificationDecision? {
        let verdict = request.verdict
        guard !verdict.unmetCriteria.isEmpty || !verdict.unresolvedFailures.isEmpty || !verdict.incompleteDelivery.isEmpty else { return nil }
        let missingCriteria = extractActionableRemainingCriteria(from: verdict, excludingStepID: request.finalStep.id, includeMissingEvidenceFallback: false)
        guard !missingCriteria.isEmpty else { return nil }
        return .requestOwnerWriteApproval(
            proposedAction: targetedRepairAction(missingCriteria),
            missingCriteria: missingCriteria,
            reason: "Final verification found remaining criteria that require a new write action outside the run's already-authorized recovery paths. Owner approval is required before writing."
        )
    }
}
