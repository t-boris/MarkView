import Foundation

// MARK: Actionable pause handoff (REQ-003)

/// Structured handoff presented whenever a run pauses and requires the owner (REQ-003).
struct CockpitPauseHandoff: Codable, Equatable, Sendable {
    enum Cause: String, Codable, Equatable, Sendable {
        case needsInput
        case needsApproval
        case externalAuthorization
        case controlBlocked
        case planChangeNeeded
        case disclosedBlocker
        case reconciliationUnknown
        case appRestarted
        case limitReached
        case delegatesRunning
        case prerequisiteFailed
        case pausedByUser
    }

    enum ActionKind: String, Codable, Equatable, Sendable {
        case retryStep
        case approveStep
        case approveWriteAction
        case openPlanForReview
        case continueFromEvidence
        case stopDelegates
        case resumeRun
        case endRun

        /// Runs saved before 7.65.0 may name "supplyInputAndRetry", the one-shot response field the conversation with the supervisor
        /// replaced; what it did was a retry. Reading it as one keeps every saved run readable.
        init(from decoder: Decoder) throws {
            let raw = try decoder.singleValueContainer().decode(String.self)
            if raw == "supplyInputAndRetry" { self = .retryStep; return }
            guard let kind = ActionKind(rawValue: raw) else {
                throw DecodingError.dataCorrupted(.init(codingPath: decoder.codingPath, debugDescription: "Unknown pause action \(raw)"))
            }
            self = kind
        }
    }

    var stepID: UUID?
    var stepNumber: Int?
    var stepTitle: String
    var cause: Cause
    var causeSummary: String
    var triedActions: [String]
    var neededAction: String
    var externalAuthorizationRequired: Bool
    var recommendedActions: [ActionKind]
    var preservedPassedSteps: Int

    /// Synthesizes an actionable `.needsApproval` handoff when a run requires owner approval
    /// before performing a new write action (REQ-001).
    static func makeForPendingWrite(
        step: CockpitPauseStep,
        request: CockpitPendingWriteRequest,
        history: CockpitPausedWork
    ) -> CockpitPauseHandoff {
        let resolvedTitle = step.title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? "Current step" : step.title
        let criteria = request.missingCriteria
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty }
        return CockpitPauseHandoff(
            stepID: step.id,
            stepNumber: step.number,
            stepTitle: resolvedTitle,
            cause: .needsApproval,
            causeSummary: pendingWriteSummary(reason: request.reason, criteria: criteria, stepTitle: resolvedTitle),
            triedActions: history.triedActions,
            neededAction: pendingWriteAction(proposed: request.proposedAction, criteria: criteria),
            externalAuthorizationRequired: false,
            recommendedActions: [.approveWriteAction, .openPlanForReview, .endRun],
            preservedPassedSteps: history.preservedPassedSteps
        )
    }

    private static func pendingWriteSummary(reason: String, criteria: [String], stepTitle: String) -> String {
        let trimmedReason = reason.trimmingCharacters(in: .whitespacesAndNewlines)
        if !trimmedReason.isEmpty {
            return trimmedReason
        }
        if !criteria.isEmpty {
            return "Owner approval is required before performing a new write action to resolve: \(criteria.joined(separator: "; "))."
        }
        return "\(stepTitle) requires owner approval before performing a new write action."
    }

    private static func pendingWriteAction(proposed: String, criteria: [String]) -> String {
        let trimmedAction = proposed.trimmingCharacters(in: .whitespacesAndNewlines)
        var parts: [String] = []
        if !criteria.isEmpty {
            parts.append("Missing criteria: \(criteria.joined(separator: "; ")).")
        }
        if !trimmedAction.isEmpty {
            parts.append("Proposed write action: \(trimmedAction).")
        }
        parts.append("Approve this write action to resume the same run with its history and completed steps preserved, or open the plan to revise.")
        return parts.joined(separator: " ")
    }
}

/// The step a pause is about.
struct CockpitPauseStep {
    var id: UUID?
    var number: Int?
    var title: String
}

/// The write action a pause asks the owner to approve.
struct CockpitPendingWriteRequest {
    var missingCriteria: [String]
    var proposedAction: String
    var reason: String
}

/// What the run did before it paused.
struct CockpitPausedWork {
    var triedActions: [String]
    var preservedPassedSteps: Int
}
