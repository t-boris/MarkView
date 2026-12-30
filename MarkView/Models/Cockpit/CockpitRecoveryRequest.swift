
// MARK: Failure diagnosis & multi-remedy recovery (REQ-002 AC #1, REQ-001, DEC-039)

/// Typed failure cause reported by a step or tool so recovery routing does not guess from free text.
enum CockpitFailureCause: String, Codable, Equatable, Sendable, CaseIterable {
    case authenticationRequired = "authentication_required"
    case approvalRequired = "approval_required"
    case lintFailure = "lint_failure"
    case testFailure = "test_failure"
    case buildFailure = "build_failure"
    case ciFailure = "ci_failure"
    case transientFailure = "transient_failure"
    case missingEvidence = "missing_evidence"
    case controlBlocked = "control_blocked"
    case unknownSideEffects = "unknown_side_effects"
    case needsInput = "needs_input"
    /// The agent itself cannot do the work, whatever the assignment: its tools are missing, its quota is used up, its context is full.
    case agentUnavailable = "agent_unavailable"
    case other = "other"

    var isRepairableCodeOrCI: Bool {
        switch self {
        case .lintFailure, .testFailure, .buildFailure, .ciFailure, .transientFailure:
            return true
        default:
            return false
        }
    }
}

/// Diagnosis of a failed step or recovery attempt, deciding between another authorized remedy,
/// delegated substitution, or an actionable pause for the owner.
enum CockpitRecoveryDecision: Equatable, Sendable {
    case tryRemedy(assignment: String, reason: String)
    case proposeSubstitution(reason: String)
    case pauseForOwner(cause: CockpitPauseHandoff.Cause, neededAction: String, externalAuthorization: Bool)
}

/// What a failed step or verification reported.
struct CockpitFailureReport {
    var detail: String
    var neededInput: String?
    var cause: CockpitFailureCause? = nil
    /// Details of the failures that came before this one on the same step.
    var priorDetails: [String] = []

    /// The input the report asks for, trimmed; nil when it asks for none.
    var explicitNeed: String? {
        guard let need = neededInput?.trimmingCharacters(in: .whitespacesAndNewlines), !need.isEmpty else { return nil }
        return need
    }

    var combinedText: String { [detail, neededInput ?? ""].joined(separator: "\n") }
}

/// The recovery attempts already spent and the remedies they tried.
struct CockpitAttemptBudget {
    var used: Int
    var max: Int = CockpitStepRecovery.maxAllowedAttempts
    var tried: [String] = []

    var normalizedTried: Set<String> {
        Set(tried.map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }.filter { !$0.isEmpty })
    }
}

/// What is left of the run's approved time and fix cycle limits; nil means unlimited.
struct CockpitRunLimits {
    var remainingTimeSeconds: Double? = nil
    var remainingFixCycles: Int? = nil

    var timeExhausted: Bool { remainingTimeSeconds.map { $0 <= 0 } ?? false }
    var fixCyclesExhausted: Bool { remainingFixCycles.map { $0 <= 0 } ?? false }
}

/// What the plan approval delegated for substituting steps, and the agents that could take over.
struct CockpitSubstitutionAllowance {
    var availableAgents: [String] = []
    var agentFullAccessArgs: [String: [String]] = [:]
    var delegated: Bool = false
    var used: Int = 0
    var limit: Int = CockpitSubstitutionDelegation.defaultLimit

    var remains: Bool { delegated && used < limit }
}

/// The run's current bounds on what recovery may do.
struct CockpitRecoveryConditions {
    var liveSwitches: CockpitLiveSwitches = CockpitLiveSwitches()
    var limits: CockpitRunLimits = CockpitRunLimits()
    var substitution: CockpitSubstitutionAllowance = CockpitSubstitutionAllowance()
}

/// A failed step put to the recovery planner.
struct CockpitRecoveryRequest {
    var step: CockpitStep
    var plan: CockpitPlan
    var failure: CockpitFailureReport
    var attempts: CockpitAttemptBudget
    var conditions: CockpitRecoveryConditions = CockpitRecoveryConditions()

    var effectiveControls: CockpitControls { plan.controls.narrowed(by: conditions.liveSwitches) }
    var allowsRepair: Bool { plan.allowsRepair(by: conditions.liveSwitches) }
    var isFirstAttempt: Bool { attempts.used == 0 && failure.priorDetails.isEmpty }

    var configuredAlternates: [String] {
        (step.recovery?.alternateAssignments ?? [])
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty }
    }
}
