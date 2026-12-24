import Foundation

enum CockpitRecoveryPlanner {
    /// Decides the next autonomous action after a prerequisite step or recovery attempt fails.
    /// Never repeats a tried remedy, never violates effective controls or remaining limits,
    /// requires fresh evidence obtained after earlier failures before selecting an untried fallback (DEC-039),
    /// and never attempts to bypass external authorization, Ask-me gates, or production QA confirmations.
    static func diagnose(_ request: CockpitRecoveryRequest) -> CockpitRecoveryDecision {
        // 1. Respect hard limits.
        if let pause = limitPause(request.conditions.limits) { return pause }
        // 2. Typed failure cause, or an authentication challenge read from the words.
        if let pause = causePause(request) { return pause }
        // 3. Disabled control blocker: cannot self-widen permissions.
        if let blocked = disabledControlDecision(request) { return blocked }
        // 4. A different fresh-evidence-supported authorized remedy within remaining attempts.
        if let remedy = untriedRemedy(request) { return remedy }
        // 5. An equivalent substitution, when delegated.
        if let substitution = substitutionProposal(request) { return substitution }
        // 6. Otherwise pause with an actionable request.
        return ownerPause(request)
    }

    private static func limitPause(_ limits: CockpitRunLimits) -> CockpitRecoveryDecision? {
        if limits.timeExhausted {
            return .pauseForOwner(cause: .limitReached, neededAction: "The run reached its time limit. Raise the time limit in Plan or review the completed work.", externalAuthorization: false)
        }
        if limits.fixCyclesExhausted {
            return .pauseForOwner(cause: .limitReached, neededAction: "The run reached its fix cycle limit. Raise the fix cycle limit in Plan or review the current state.", externalAuthorization: false)
        }
        return nil
    }

    /// Prefers the typed cause; falls back to clause- and negation-aware auth classification only when the cause is
    /// untyped, other, or needsInput (REQ-001, REQ-003 AC #3).
    private static func causePause(_ request: CockpitRecoveryRequest) -> CockpitRecoveryDecision? {
        let failure = request.failure
        let step = request.step
        switch failure.cause {
        case .authenticationRequired:
            return authenticationPause(request)
        case .approvalRequired:
            let need = failure.explicitNeed ?? "Review and approve the required action for \(step.title) before continuing."
            return .pauseForOwner(cause: .needsApproval, neededAction: need, externalAuthorization: false)
        case .unknownSideEffects:
            let need = failure.explicitNeed
                ?? "Inspect the workspace and external state for \(step.title) to confirm what changed, then choose how to continue."
            return .pauseForOwner(cause: .reconciliationUnknown, neededAction: need, externalAuthorization: false)
        case .controlBlocked:
            let need = failure.explicitNeed
                ?? "Open the remaining plan to adjust effective controls or revise \(step.title), then retry."
            return .pauseForOwner(cause: .controlBlocked, neededAction: need, externalAuthorization: false)
        case .none, .other, .needsInput:
            return requiresExternalAuthorization(failure.combinedText) ? authenticationPause(request) : nil
        case .lintFailure, .testFailure, .buildFailure, .ciFailure, .transientFailure, .missingEvidence:
            // Explicitly repairable or evidence-gathering causes must never be misclassified as external auth.
            return nil
        }
    }

    private static func authenticationPause(_ request: CockpitRecoveryRequest) -> CockpitRecoveryDecision {
        .pauseForOwner(
            cause: .externalAuthorization,
            neededAction: specificAuthenticationRequest(step: request.step, failureDetail: request.failure.detail, neededInput: request.failure.neededInput),
            externalAuthorization: true
        )
    }

    private static func disabledControlDecision(_ request: CockpitRecoveryRequest) -> CockpitRecoveryDecision? {
        let combined = request.failure.combinedText.lowercased()
        if !request.effectiveControls.fileBugs && combined.contains("markview_create_bug") {
            if request.conditions.substitution.remains {
                return .proposeSubstitution(reason: "Step attempted to file a bug while File bugs is disabled; substitute a permitted reporting approach.")
            }
            return .pauseForOwner(cause: .controlBlocked, neededAction: "Enable File bugs in Plan or revise the step so it records findings in its step report instead of filing bugs.", externalAuthorization: false)
        }
        if request.step.verifiesCI && !request.allowsRepair {
            return .pauseForOwner(cause: .controlBlocked, neededAction: "Turn on Fix bugs in Plan so Cockpit can repair failing CI checks, then retry.", externalAuthorization: false)
        }
        return unrepairableFailurePause(request)
    }

    private static func unrepairableFailurePause(_ request: CockpitRecoveryRequest) -> CockpitRecoveryDecision? {
        let codeFailures: [CockpitFailureCause] = [.lintFailure, .testFailure, .buildFailure, .ciFailure]
        guard let cause = request.failure.cause, codeFailures.contains(cause),
              !request.allowsRepair, request.configuredAlternates.isEmpty else { return nil }
        let label = cause.rawValue.replacingOccurrences(of: "_", with: " ")
        return .pauseForOwner(
            cause: .controlBlocked,
            neededAction: "Turn on Fix bugs in Plan so Cockpit can repair the \(label) in \(request.step.title), then retry.",
            externalAuthorization: false
        )
    }

    private static func untriedRemedy(_ request: CockpitRecoveryRequest) -> CockpitRecoveryDecision? {
        let eligible = request.step.isPrerequisite
            || request.step.recovery != nil
            || (request.failure.cause?.isRepairableCodeOrCI == true && request.allowsRepair)
        guard eligible, request.attempts.used < request.attempts.max,
              let remedy = evidenceSupportedRemedy(for: request),
              !request.attempts.normalizedTried.contains(remedy.assignment.trimmingCharacters(in: .whitespacesAndNewlines))
        else { return nil }
        return .tryRemedy(assignment: remedy.assignment, reason: remedy.reason)
    }

    private static func substitutionProposal(_ request: CockpitRecoveryRequest) -> CockpitRecoveryDecision? {
        let allowance = request.conditions.substitution
        guard allowance.remains else { return nil }
        let agent = request.step.agent
        if let altAgent = allowance.availableAgents.first(where: { $0 != agent && !(allowance.agentFullAccessArgs[$0] ?? []).isEmpty }),
           isAgentFailure(request.failure.combinedText.lowercased()) {
            return .proposeSubstitution(reason: "Step agent \(agent) failed; substitute available unattended agent \(altAgent).")
        }
        if !request.plan.alternatives.isEmpty {
            return .proposeSubstitution(reason: "Step failed after recovery attempts; evaluate approved alternative within delegation.")
        }
        return nil
    }

    private static func ownerPause(_ request: CockpitRecoveryRequest) -> CockpitRecoveryDecision {
        let failure = request.failure
        let needed = failure.explicitNeed
            ?? "Review the failure details for \(request.step.title), supply the needed input or adjust the remaining plan, and retry."
        let asksForInput = failure.explicitNeed != nil || failure.cause == .needsInput
        return .pauseForOwner(
            cause: asksForInput ? .needsInput : .prerequisiteFailed,
            neededAction: needed,
            externalAuthorization: false
        )
    }

    /// Returns one concise, specific authentication request for an external authorization pause.
    static func specificAuthenticationRequest(
        step: CockpitStep,
        failureDetail: String,
        neededInput: String?
    ) -> String {
        if let explicit = neededInput?.trimmingCharacters(in: .whitespacesAndNewlines), !explicit.isEmpty {
            return explicit
        }
        let firstLine = CockpitText.firstLine(failureDetail)
        if !firstLine.isEmpty {
            return "Complete the required authentication for \(step.title) (\(firstLine)) and retry."
        }
        return "Complete the required external authentication for \(step.title) and retry."
    }

    /// Proposes a deterministic equivalent substitute plan that swaps an unavailable/errored agent for another
    /// available unattended-capable agent, preserving all goals, criteria, controls, and delivery obligations.
    static func substituteAgent(
        in plan: CockpitPlan,
        stepIndex: Int,
        newAgent: String
    ) -> CockpitPlan {
        var copy = plan
        guard copy.steps.indices.contains(stepIndex) else { return copy }
        copy.setAgent(newAgent, forStep: copy.steps[stepIndex].id)
        return copy
    }

    private static func isAgentFailure(_ lower: String) -> Bool {
        let markers = [
            "not installed", "mcp", "rate limit", "quota", "overloaded", "context length",
            "terminal exited", "agent failed to start", "binary not found"
        ]
        return markers.contains { lower.contains($0) }
    }
}
