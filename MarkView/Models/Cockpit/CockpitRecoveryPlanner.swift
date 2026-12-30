
enum CockpitRecoveryPlanner {
    /// Decides the next autonomous action after a prerequisite step or recovery attempt fails.
    /// Never repeats a tried remedy, never violates effective controls or remaining limits,
    /// requires fresh evidence obtained after earlier failures before selecting an untried fallback (DEC-039),
    /// and never attempts to bypass external authorization, Ask-me gates, or production QA confirmations.
    static func diagnose(_ request: CockpitRecoveryRequest) -> CockpitRecoveryDecision {
        // 1. Respect hard limits.
        if let pause = limitPause(request.conditions.limits) { return pause }
        // 2. The cause the step named.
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

    /// The pause a named cause asks for. The cause is the one the step reported (`failureCause`): the words of a report are never
    /// read for it. A report that mentions a confirmation, a token or a sign-in is not a request for an outside login (BUG-194).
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
        case .needsInput:
            // The step says it needs something from the person: no remedy of the run supplies that.
            let need = failure.explicitNeed ?? "Supply what \(step.title) asks for, then retry."
            return .pauseForOwner(cause: .needsInput, neededAction: need, externalAuthorization: false)
        case .none, .other, .agentUnavailable, .lintFailure, .testFailure, .buildFailure, .ciFailure, .transientFailure, .missingEvidence:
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
        // Another agent takes the step when this one says it cannot work at all (`agent_unavailable`), never on words of its report.
        if request.failure.cause == .agentUnavailable,
           let altAgent = allowance.availableAgents.first(where: { $0 != agent && !(allowance.agentFullAccessArgs[$0] ?? []).isEmpty }) {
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
}
