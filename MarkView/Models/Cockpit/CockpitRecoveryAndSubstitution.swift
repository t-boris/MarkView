import Foundation

// MARK: Delegated equivalent step substitutions (DEC-027, REQ-002, REQ-004)

/// Audit record of an equivalent substitution applied automatically under explicit plan-approval delegation.
struct CockpitSubstitutionRecord: Codable, Equatable, Sendable, Identifiable {
    var id: UUID = UUID()
    var at: Date
    var replacedStepIDs: [UUID]
    var replacedStepTitles: [String]
    var newStepIDs: [UUID]
    var newStepTitles: [String]
    var reason: String
    var evidence: String
    var fromStepIndex: Int
    var priorFingerprint: String
    var newFingerprint: String
}

/// Hard guardrails for delegated equivalent substitutions (DEC-027, REQ-002 AC #3 & #4).
/// Any change outside delegation, widening controls, dropping mandatory checks/criteria/delivery obligations,
/// or requiring separate owner confirmation (such as production QA or Ask-me gates) is rejected.
enum CockpitSubstitutionValidator {
    enum Rejection: Equatable, LocalizedError {
        case delegationNotGranted
        case limitReached(used: Int, limit: Int)
        case goalChanged
        case criteriaChanged
        case permissionsWidened(String)
        case mandatoryCheckDropped(String)
        case deliveryObligationDropped(String)
        case qaOrProductionConfirmationRequired(String)
        case separateConfirmationChanged(String)
        case planInvalid(String)
        case infeasibleSubstitute(String)
        case emptyReasonOrEvidence

        var errorDescription: String? {
            switch self {
            case .delegationNotGranted:
                return "Equivalent step substitutions were not delegated during plan approval."
            case .limitReached(let used, let limit):
                return "Delegated substitution limit reached (\(used) of \(limit))."
            case .goalChanged:
                return "A delegated substitution cannot change the approved goal."
            case .criteriaChanged:
                return "A delegated substitution cannot alter or drop approved completion criteria."
            case .permissionsWidened(let detail):
                return "A delegated substitution cannot widen effective permissions or limits: \(detail)"
            case .mandatoryCheckDropped(let title):
                return "A delegated substitution cannot drop a mandatory check: \(title)"
            case .deliveryObligationDropped(let detail):
                return "A delegated substitution cannot drop a required delivery obligation: \(detail)"
            case .qaOrProductionConfirmationRequired(let detail):
                return "Changes affecting QA exact plans or production confirmations require owner approval: \(detail)"
            case .separateConfirmationChanged(let detail):
                return "Changes affecting separate owner confirmation gates require owner approval: \(detail)"
            case .planInvalid(let detail):
                return "The proposed substitute plan is invalid: \(detail)"
            case .infeasibleSubstitute(let detail):
                return "The proposed substitute plan has an unresolved feasibility blocker: \(detail)"
            case .emptyReasonOrEvidence:
                return "A delegated substitution must record both its reason and supporting evidence."
            }
        }
    }

    static func validate(
        candidate: CockpitPlan,
        replacing approvedPlan: CockpitPlan,
        approval: CockpitApproval,
        liveSwitches: CockpitLiveSwitches = CockpitLiveSwitches(),
        usedSubstitutions: Int = 0,
        fromStepIndex: Int,
        reason: String,
        evidence: String,
        environment: CockpitFeasibilityEnvironment? = nil
    ) -> Result<CockpitApproval, Rejection> {
        guard approval.delegatedSubstitutions else { return .failure(.delegationNotGranted) }
        guard usedSubstitutions < approval.substitutionLimit else {
            return .failure(.limitReached(used: usedSubstitutions, limit: approval.substitutionLimit))
        }
        guard !reason.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
              !evidence.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            return .failure(.emptyReasonOrEvidence)
        }
        guard candidate.goal == approvedPlan.goal else { return .failure(.goalChanged) }
        guard !candidate.successCriteria.isEmpty, Set(candidate.successCriteria) == Set(approvedPlan.successCriteria) else {
            return .failure(.criteriaChanged)
        }

        // Controls must never widen beyond the current effective controls (approved narrowed by live switches).
        let effective = approvedPlan.controls.narrowed(by: liveSwitches)
        if let widened = widenedPermission(from: effective, to: candidate.controls) {
            return .failure(.permissionsWidened(widened))
        }

        // Managed feature metadata & delivery obligations must stay intact.
        if let approvedFeature = approvedPlan.feature {
            guard candidate.feature == approvedFeature else {
                return .failure(.deliveryObligationDropped("feature delivery context changed"))
            }
            let remainingApproved = approvedPlan.steps.dropFirst(min(fromStepIndex, approvedPlan.steps.count))
            let remainingCandidate = candidate.steps.dropFirst(min(fromStepIndex, candidate.steps.count))
            let requiredKinds: [CockpitStepKind] = [.tests, .review, .reverify, .version, .pullRequest, .checks, .merge, .release, .final]
            for kind in requiredKinds where remainingApproved.contains(where: { $0.kind == kind }) {
                if !remainingCandidate.contains(where: { $0.kind == kind }) {
                    return .failure(.deliveryObligationDropped("missing mandatory \(kind.rawValue) step"))
                }
            }
            let requiredDoneItems = Set(remainingApproved.compactMap(\.doneItem))
            let candidateDoneItems = Set(remainingCandidate.compactMap(\.doneItem))
            for item in requiredDoneItems where !candidateDoneItems.contains(item) {
                return .failure(.deliveryObligationDropped("missing Definition of Done step \(item)"))
            }
        } else {
            // Ordinary runs: preserve every QA scenario and keep a non-QA final verification step when approved had one.
            if Set(candidate.scenarios) != Set(approvedPlan.scenarios) {
                return .failure(.qaOrProductionConfirmationRequired("QA scenarios list changed"))
            }
            let remainingApprovedPrereqs = approvedPlan.steps.dropFirst(min(fromStepIndex, approvedPlan.steps.count)).filter(\.isPrerequisite)
            let remainingCandidatePrereqs = candidate.steps.dropFirst(min(fromStepIndex, candidate.steps.count)).filter(\.isPrerequisite)
            if !remainingApprovedPrereqs.isEmpty && remainingCandidatePrereqs.isEmpty {
                return .failure(.mandatoryCheckDropped(remainingApprovedPrereqs[0].title))
            }
        }

        // Preserve exact-plan QA reviews and production QA confirmations (REQ-002 AC #4).
        if candidate.productionQA != approvedPlan.productionQA || candidate.qaReviews != approvedPlan.qaReviews {
            return .failure(.qaOrProductionConfirmationRequired("exact QA plan or production QA changed"))
        }
        if candidate.productionQA != nil && !approval.productionConfirmed {
            return .failure(.qaOrProductionConfirmationRequired("production QA requires explicit owner confirmation"))
        }

        // Never drop or bypass separate Ask-me owner confirmation gates.
        let approvedAsks = Set(approvedPlan.steps.dropFirst(min(fromStepIndex, approvedPlan.steps.count)).filter { $0.asksFirst == true }.compactMap { $0.doneItem ?? $0.title })
        let candidateAsks = Set(candidate.steps.dropFirst(min(fromStepIndex, candidate.steps.count)).filter { $0.asksFirst == true }.compactMap { $0.doneItem ?? $0.title })
        for gate in approvedAsks where !candidateAsks.contains(gate) {
            return .failure(.separateConfirmationChanged("removed Ask-me gate for \(gate)"))
        }

        let blockers = candidate.approvalBlockers(productionConfirmed: approval.productionConfirmed)
        if let first = blockers.first {
            return .failure(.planInvalid(first.message))
        }

        if let environment {
            let report = CockpitFeasibility.evaluate(
                plan: candidate,
                startingAt: fromStepIndex,
                environment: environment,
                cuts: liveSwitches,
                productionConfirmed: approval.productionConfirmed
            )
            if let blocker = report.mandatoryBlockers.first {
                return .failure(.infeasibleSubstitute(blocker.reason))
            }
        }

        guard let newApproval = CockpitApproval(
            plan: candidate,
            productionConfirmed: approval.productionConfirmed,
            delegatedSubstitutions: approval.delegatedSubstitutions,
            substitutionLimit: approval.substitutionLimit,
            startingStep: fromStepIndex,
            blockersConfirmed: approval.blockersConfirmed,
            disclosedBlockers: approval.disclosedBlockers
        ) else {
            return .failure(.planInvalid("substitute plan did not pass approval validation"))
        }
        return .success(newApproval)
    }

    private static func widenedPermission(from effective: CockpitControls, to proposed: CockpitControls) -> String? {
        if proposed.fileBugs && !effective.fileBugs { return "File bugs cannot be enabled" }
        if proposed.fixBugs && !effective.fixBugs { return "Fix bugs cannot be enabled" }
        if proposed.createScenarios && !effective.createScenarios { return "Create scenarios cannot be enabled" }
        if proposed.build && !effective.build { return "Build cannot be enabled" }
        if proposed.supervisor && !effective.supervisor { return "Supervisor cannot be enabled" }
        if proposed.allowDelegation && !effective.allowDelegation { return "Subagent delegation cannot be enabled" }
        if proposed.parallelSteps && !effective.parallelSteps { return "Parallel steps cannot be enabled" }
        let effDisabled = CockpitStepPolicy.isDeploymentDisabled(effective.deployment)
        let propDisabled = CockpitStepPolicy.isDeploymentDisabled(proposed.deployment)
        if !propDisabled {
            if effDisabled || proposed.deployment.caseInsensitiveCompare(effective.deployment) != .orderedSame {
                return "Deployment target cannot be enabled or changed from \(effective.deployment)"
            }
        }
        if let effTime = effective.timeLimitMinutes {
            if proposed.timeLimitMinutes == nil || (proposed.timeLimitMinutes ?? Int.max) > effTime {
                return "Time limit cannot exceed \(effTime) minutes"
            }
        }
        if let effCycles = effective.fixCycleLimit {
            if proposed.fixCycleLimit == nil || (proposed.fixCycleLimit ?? Int.max) > effCycles {
                return "Fix cycle limit cannot exceed \(effCycles)"
            }
        }
        return nil
    }
}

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

enum CockpitRecoveryPlanner {
    /// Decides the next autonomous action after a prerequisite step or recovery attempt fails.
    /// Never repeats a remedy in `triedRemedies`, never violates effective controls or remaining limits,
    /// requires fresh evidence obtained after earlier failures before selecting an untried fallback (DEC-039),
    /// and never attempts to bypass external authorization, Ask-me gates, or production QA confirmations.
    static func diagnose(
        step: CockpitStep,
        plan: CockpitPlan,
        failureDetail: String,
        neededInput: String?,
        liveSwitches: CockpitLiveSwitches = CockpitLiveSwitches(),
        attemptsUsed: Int,
        maxAttempts: Int,
        triedRemedies: [String],
        remainingTimeSeconds: Double? = nil,
        remainingFixCycles: Int? = nil,
        availableAgents: [String] = [],
        agentFullAccessArgs: [String: [String]] = [:],
        delegatedSubstitutions: Bool = false,
        usedSubstitutions: Int = 0,
        substitutionLimit: Int = CockpitSubstitutionDelegation.defaultLimit,
        failureCause: CockpitFailureCause? = nil,
        priorFailureDetails: [String] = []
    ) -> CockpitRecoveryDecision {
        let combinedText = [failureDetail, neededInput ?? ""].joined(separator: "\n")
        let combined = combinedText.lowercased()
        let explicitNeed = neededInput?.trimmingCharacters(in: .whitespacesAndNewlines)
        let hasExplicitNeed = (explicitNeed?.isEmpty == false)

        // 1. Respect hard limits.
        if let remaining = remainingTimeSeconds, remaining <= 0 {
            return .pauseForOwner(cause: .limitReached, neededAction: "The run reached its time limit. Raise the time limit in Plan or review the completed work.", externalAuthorization: false)
        }
        if let remaining = remainingFixCycles, remaining <= 0 {
            return .pauseForOwner(cause: .limitReached, neededAction: "The run reached its fix cycle limit. Raise the fix cycle limit in Plan or review the current state.", externalAuthorization: false)
        }

        // 2. Prefer typed failureCause when available; fall back to clause- and negation-aware
        //    auth classification only when the cause is untyped, other, or needsInput (REQ-001, REQ-003 AC #3).
        switch failureCause {
        case .authenticationRequired:
            return .pauseForOwner(
                cause: .externalAuthorization,
                neededAction: specificAuthenticationRequest(step: step, failureDetail: failureDetail, neededInput: neededInput),
                externalAuthorization: true
            )
        case .approvalRequired:
            let need = hasExplicitNeed
                ? explicitNeed!
                : "Review and approve the required action for \(step.title) before continuing."
            return .pauseForOwner(cause: .needsApproval, neededAction: need, externalAuthorization: false)
        case .unknownSideEffects:
            let need = hasExplicitNeed
                ? explicitNeed!
                : "Inspect the workspace and external state for \(step.title) to confirm what changed, then choose how to continue."
            return .pauseForOwner(cause: .reconciliationUnknown, neededAction: need, externalAuthorization: false)
        case .controlBlocked:
            let need = hasExplicitNeed
                ? explicitNeed!
                : "Open the remaining plan to adjust effective controls or revise \(step.title), then retry."
            return .pauseForOwner(cause: .controlBlocked, neededAction: need, externalAuthorization: false)
        case .none, .other, .needsInput:
            if requiresExternalAuthorization(combinedText) {
                return .pauseForOwner(
                    cause: .externalAuthorization,
                    neededAction: specificAuthenticationRequest(step: step, failureDetail: failureDetail, neededInput: neededInput),
                    externalAuthorization: true
                )
            }
        case .lintFailure, .testFailure, .buildFailure, .ciFailure, .transientFailure, .missingEvidence:
            // Explicitly repairable or evidence-gathering causes must never be misclassified as external auth.
            break
        }

        // 3. Disabled control blocker: cannot self-widen permissions.
        let effective = plan.controls.narrowed(by: liveSwitches)
        if !effective.fileBugs && combined.contains("markview_create_bug") {
            if delegatedSubstitutions && usedSubstitutions < substitutionLimit {
                return .proposeSubstitution(reason: "Step attempted to file a bug while File bugs is disabled; substitute a permitted reporting approach.")
            }
            return .pauseForOwner(cause: .controlBlocked, neededAction: "Enable File bugs in Plan or revise the step so it records findings in its step report instead of filing bugs.", externalAuthorization: false)
        }
        if step.verifiesCI && !plan.allowsRepair(by: liveSwitches) {
            return .pauseForOwner(cause: .controlBlocked, neededAction: "Turn on Fix bugs in Plan so Cockpit can repair failing CI checks, then retry.", externalAuthorization: false)
        }
        let hasConfiguredAlternates = !(step.recovery?.alternateAssignments?
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty }
            .isEmpty ?? true)
        if let failureCause,
           [.lintFailure, .testFailure, .buildFailure, .ciFailure].contains(failureCause),
           !plan.allowsRepair(by: liveSwitches),
           !hasConfiguredAlternates {
            let label = failureCause.rawValue.replacingOccurrences(of: "_", with: " ")
            return .pauseForOwner(
                cause: .controlBlocked,
                neededAction: "Turn on Fix bugs in Plan so Cockpit can repair the \(label) in \(step.title), then retry.",
                externalAuthorization: false
            )
        }

        // 4. Check for a different fresh-evidence-supported authorized remedy within remaining attempts (REQ-001, REQ-002, DEC-039).
        let normalizedTried = Set(
            triedRemedies
                .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
                .filter { !$0.isEmpty }
        )
        let eligibleForRecovery = step.isPrerequisite
            || step.recovery != nil
            || (failureCause?.isRepairableCodeOrCI == true && plan.allowsRepair(by: liveSwitches))
        if eligibleForRecovery && attemptsUsed < maxAttempts {
            if let candidate = evidenceSupportedRemedy(
                step: step,
                plan: plan,
                combinedLower: combined,
                failureDetail: failureDetail,
                neededInput: neededInput,
                effective: effective,
                liveSwitches: liveSwitches,
                attemptsUsed: attemptsUsed,
                normalizedTried: normalizedTried,
                priorFailureDetails: priorFailureDetails,
                failureCause: failureCause
            ),
               !normalizedTried.contains(candidate.assignment.trimmingCharacters(in: .whitespacesAndNewlines)) {
                return .tryRemedy(assignment: candidate.assignment, reason: candidate.reason)
            }
        }

        // 5. If recovery is exhausted or unavailable and delegation is granted, check whether an equivalent substitution is viable.
        if delegatedSubstitutions && usedSubstitutions < substitutionLimit {
            if let altAgent = availableAgents.first(where: { $0 != step.agent && !(agentFullAccessArgs[$0] ?? []).isEmpty }),
               isAgentFailure(combined) {
                return .proposeSubstitution(reason: "Step agent \(step.agent) failed; substitute available unattended agent \(altAgent).")
            }
            if !plan.alternatives.isEmpty {
                return .proposeSubstitution(reason: "Step failed after recovery attempts; evaluate approved alternative within delegation.")
            }
        }

        // 6. Otherwise pause with an actionable request.
        let needed = hasExplicitNeed
            ? explicitNeed!
            : "Review the failure details for \(step.title), supply the needed input or adjust the remaining plan, and retry."
        let pauseCause: CockpitPauseHandoff.Cause = (hasExplicitNeed || failureCause == .needsInput) ? .needsInput : .prerequisiteFailed
        return .pauseForOwner(
            cause: pauseCause,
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

    /// Clause- and negation-aware classifier for real external authentication / authorization challenges.
    /// Negated statements (e.g. "No credentials are required") and code/lint/test symbols
    /// (e.g. "SwiftLint warning in OAuthClient.swift", "testAuthorizationHeader failed") return false.
    static func requiresExternalAuthorization(_ text: String) -> Bool {
        for rawClause in splitClauses(text) {
            let trimmed = rawClause.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !trimmed.isEmpty else { continue }
            let lower = trimmed.lowercased()

            // Skip clauses that explicitly negate needing credentials/auth/external approval.
            if isAuthNegationClause(lower) {
                continue
            }

            // Strong standalone authentication/authorization challenge signals.
            if matchesStrongAuthChallenge(lower) {
                return true
            }

            // Exclude lint/compiler/unit-test diagnostics referencing source files or symbols
            // when no strong standalone auth challenge matched.
            if isCodeDiagnosticClause(lower) {
                continue
            }

            // Strip source-code file references (e.g. credentials.swift, auth.ts) before pairwise checks.
            let sanitized = stripSourceFileReferences(lower)
            if matchesPairwiseAuthChallenge(sanitized) {
                return true
            }
        }
        return false
    }

    private static func isAgentFailure(_ lower: String) -> Bool {
        let markers = [
            "not installed", "mcp", "rate limit", "quota", "overloaded", "context length",
            "terminal exited", "agent failed to start", "binary not found"
        ]
        return markers.contains { lower.contains($0) }
    }

    private static func evidenceSupportedRemedy(
        step: CockpitStep,
        plan: CockpitPlan,
        combinedLower: String,
        failureDetail: String,
        neededInput: String?,
        effective: CockpitControls,
        liveSwitches: CockpitLiveSwitches,
        attemptsUsed: Int,
        normalizedTried: Set<String>,
        priorFailureDetails: [String],
        failureCause: CockpitFailureCause?
    ) -> (assignment: String, reason: String)? {
        let latestEvidenceText = [failureDetail, neededInput ?? ""].joined(separator: "\n")
        let normalizedLatest = normalizeEvidenceText(latestEvidenceText)
        let normalizedLatestDetail = normalizeEvidenceText(failureDetail)
        let normalizedPriors = Set(priorFailureDetails.map(normalizeEvidenceText).filter { !$0.isEmpty })
        let neededIsEmpty = neededInput?.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ?? true
        let isExactRepeatOfPrior = !normalizedPriors.isEmpty
            && (normalizedPriors.contains(normalizedLatest)
                || (neededIsEmpty && !normalizedLatestDetail.isEmpty && normalizedPriors.contains(normalizedLatestDetail)))

        let latestTokens = informativeTokens(from: latestEvidenceText, excludeNegatedApplicability: true)
        let priorTokens: Set<String> = priorFailureDetails.reduce(into: []) { acc, prior in
            acc.formUnion(informativeTokens(from: prior, excludeNegatedApplicability: false))
        }
        let novelTokens: Set<String> = isExactRepeatOfPrior
            ? []
            : Set(latestTokens.filter { token in !priorTokens.contains { tokensMatch(token, $0) } })
        let hasNewEvidence = !isExactRepeatOfPrior && (priorFailureDetails.isEmpty ? !latestTokens.isEmpty : !novelTokens.isEmpty)

        // 1. Evaluate ALL untried configured alternate remedies and pick the highest-scoring one
        //    supported by genuinely NEW evidence obtained after earlier failures (DEC-039).
        let configuredAlternates = (step.recovery?.alternateAssignments ?? [])
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty }
        let untriedAlternates = configuredAlternates.filter { !normalizedTried.contains($0) }

        let priorsMentionLint = priorFailureDetails.contains { prior in
            let lower = prior.lowercased()
            return lower.contains("lint") || lower.contains("swiftlint") || lower.contains("architecture")
        }

        var bestAlt: (assignment: String, score: Int)?
        for alt in untriedAlternates {
            let altTokens = informativeTokens(from: alt, excludeNegatedApplicability: false)
            var matchCount = altTokens.reduce(0) { count, altToken in
                novelTokens.contains { tokensMatch(altToken, $0) } ? count + 1 : count
            }
            if failureCause == .lintFailure && !isExactRepeatOfPrior {
                let altLower = alt.lowercased()
                let altIsLint = altLower.contains("lint") || altLower.contains("swiftlint") || altLower.contains("architecture")
                if altIsLint && (!priorsMentionLint || !novelTokens.isEmpty) {
                    matchCount = max(matchCount, 1)
                }
            }
            if matchCount > 0 {
                if bestAlt == nil || matchCount > bestAlt!.score {
                    bestAlt = (alt, matchCount)
                }
            }
        }
        if let bestAlt {
            return (bestAlt.assignment, "Trying configured alternate recovery strategy supported by new failure evidence.")
        }

        let hasExplicitUntriedAlternatesWithoutSupport = !untriedAlternates.isEmpty
        // A step that names its cause is believed: a report that says the evidence is missing, or the tests fail, and mentions that
        // lint passes is not a lint failure. Only an untyped failure is read from its words.
        let untyped = failureCause == nil || failureCause == .other
        let isLintSignal = failureCause == .lintFailure
            || untyped && (combinedLower.contains("lint") || combinedLower.contains("swiftlint") || combinedLower.contains("architecture-lint"))

        // When explicit untried alternates are configured and none are supported by new evidence,
        // do not fall through to synthetic remedies after prior failures (DEC-039).
        if hasExplicitUntriedAlternatesWithoutSupport {
            if attemptsUsed == 0 && priorFailureDetails.isEmpty {
                if isLintSignal && plan.allowsRepair(by: liveSwitches) {
                    if let lintRemedy = builtInLintRemedy(
                        step: step,
                        failureDetail: failureDetail,
                        normalizedTried: normalizedTried
                    ) {
                        return lintRemedy
                    }
                }
                if let primary = step.recovery?.trimmedAssignment,
                   !primary.isEmpty,
                   !normalizedTried.contains(primary) {
                    return (primary, "Trying configured primary recovery strategy for \(step.title).")
                }
            }
            return nil
        }

        // 2. Evidence-driven built-in remedies when repair is authorized.
        if plan.allowsRepair(by: liveSwitches) {
            let canReuseWithoutPriorsOrWithFreshEvidence = priorFailureDetails.isEmpty || hasNewEvidence

            // Targeted lint repair (for CI steps or any authorized repairable step).
            if isLintSignal,
               (step.verifiesCI || effective.fixBugs || plan.feature != nil),
               canReuseWithoutPriorsOrWithFreshEvidence,
               let lintRemedy = builtInLintRemedy(
                   step: step,
                   failureDetail: failureDetail,
                   normalizedTried: normalizedTried
               ) {
                return lintRemedy
            }

            if step.verifiesCI {
                let isTransientSignal = failureCause == .transientFailure
                    || combinedLower.contains("timeout")
                    || combinedLower.contains("flaky")
                    || combinedLower.contains("cancelled")
                    || combinedLower.contains("pending")
                if isTransientSignal && canReuseWithoutPriorsOrWithFreshEvidence {
                    let transientAssignment = "The previous CI check failed due to a transient timeout or cancellation. Inspect `gh pr checks` and `gh run list`, rerun only failed workflow jobs with `gh run rerun --failed` if no code defect is present, or apply a minimal fix on the feature branch if a real defect is found."
                    if !normalizedTried.contains(transientAssignment) {
                        return (
                            transientAssignment,
                            "New failure evidence indicates a transient CI timeout or cancelled job; attempting targeted rerun/recheck."
                        )
                    }
                }
                if !failureDetail.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty && hasNewEvidence {
                    let genericCIAssignment = "The previous recovery attempt failed with new evidence: \(CockpitText.firstLine(failureDetail)). Re-read the full failing job logs with `gh run view --log-failed`, diagnose the root cause differently from the prior attempt, apply a minimal verified fix on the feature branch, run the affected test locally, commit, and push."
                    if !normalizedTried.contains(genericCIAssignment) {
                        return (
                            genericCIAssignment,
                            "Applying an alternate root-cause CI repair informed by the latest failure output."
                        )
                    }
                }
            }

            let isBuildOrTestSignal = failureCause == .testFailure
                || failureCause == .buildFailure
                || combinedLower.contains("test")
                || combinedLower.contains("build")
                || combinedLower.contains("compile")
            if effective.fixBugs,
               (step.isPrerequisite || failureCause == .testFailure || failureCause == .buildFailure),
               isBuildOrTestSignal,
               canReuseWithoutPriorsOrWithFreshEvidence {
                let buildTestAssignment = "Diagnose the build or test failure reported in priorResults (\(CockpitText.firstLine(failureDetail))), apply a minimal fix within the approved goal and controls, verify locally, and report the evidence."
                if !normalizedTried.contains(buildTestAssignment) {
                    return (
                        buildTestAssignment,
                        "Failure evidence points to a repairable build or test error within approved Fix bugs controls."
                    )
                }
            }
        }

        // 3. Initial failure fallback to configured primary recovery if not yet tried.
        if attemptsUsed == 0 && priorFailureDetails.isEmpty,
           let primary = step.recovery?.trimmedAssignment,
           !primary.isEmpty,
           !normalizedTried.contains(primary) {
            return (primary, "Trying configured primary recovery strategy for \(step.title).")
        }

        return nil
    }

    private static func builtInLintRemedy(
        step: CockpitStep,
        failureDetail: String,
        normalizedTried: Set<String>
    ) -> (assignment: String, reason: String)? {
        if step.verifiesCI {
            let assignment = "The previous CI repair did not resolve the lint failure. Run the project's lint scripts locally, fix every reported lint violation on the feature branch (never on main), commit, push, and report the new head commit."
            guard !normalizedTried.contains(assignment) else { return nil }
            return (assignment, "Failure evidence indicates a lint violation; running targeted lint diagnosis and repair.")
        }
        let summary = CockpitText.firstLine(failureDetail)
        let detailNote = summary.isEmpty ? "" : " (\(summary))"
        let assignment = "Diagnose and repair the reported lint failure\(detailNote) within the approved goal and controls, verify lint locally, and report the evidence."
        guard !normalizedTried.contains(assignment) else { return nil }
        return (assignment, "Failure evidence indicates a repairable lint violation within approved repair controls.")
    }

    // MARK: Clause-aware & negation-aware authentication classification helpers

    private static func makeRegex(_ pattern: String, options: NSRegularExpression.Options = []) -> NSRegularExpression? {
        try? NSRegularExpression(pattern: pattern, options: options)
    }

    private static let clauseSplitRegex = makeRegex(
        #"\r?\n|[;!?]+|\.(?=\s|$)|\s+[—–]\s+|,\s+(?:but|however|although|though|while)\b"#,
        options: [.caseInsensitive]
    )

    private static let authNegationRegexes: [NSRegularExpression] = [
        #"\bno\s+(?:external\s+)?(?:credentials?|auth(?:entication|orization)?|login|sign[- ]?in|api\s+keys?|tokens?|secrets?|approvals?|account\s+access)(?:\s+(?:or|and)\s+(?:credentials?|auth(?:entication|orization)?|login|sign[- ]?in|api\s+keys?|tokens?|secrets?|approvals?))?\s+(?:(?:is|are)\s+)?(?:required|needed|necessary)\b"#,
        #"\b(?:requires?|needs?)\s+no\s+(?:external\s+)?(?:credentials?|auth(?:entication|orization)?|login|sign[- ]?in|api\s+keys?|tokens?|secrets?|approvals?|account\s+access)\b"#,
        #"\b(?:does\s+not|doesn't|do\s+not|don't|did\s+not|didn't)\s+(?:require|need)\s+(?:any\s+|an?\s+|external\s+)?(?:credentials?|auth(?:entication|orization)?|login|sign[- ]?in|api\s+keys?|tokens?|secrets?|approvals?|account\s+access)\b"#,
        #"\b(?:credentials?|auth(?:entication|orization)?|login|sign[- ]?in|api\s+keys?|tokens?|secrets?|external\s+approvals?|external\s+authorization)\s+(?:(?:is|are)\s+)?not\s+(?:required|needed|necessary)\b"#,
        #"\bnot\s+(?:an?\s+)?(?:external\s+)?(?:auth(?:entication|orization)?|credentials?|login|permissions?)\s+(?:error|failure|challenge|issue|problem|blocker)\b"#,
        #"(?:учётн\p{L}*|учетн\p{L}*|авторизац\p{L}*|аутентификац\p{L}*|токен\p{L}*|вход|подтверждени\p{L}*)(?:\s+данн\p{L}*)?\s+не\s+(?:требу\p{L}*|нужн\p{L}*)"#,
        #"не\s+(?:требу\p{L}*|нужн\p{L}*)\s+(?:никак\p{L}*\s+)?(?:учётн\p{L}*|учетн\p{L}*|авторизац\p{L}*|аутентификац\p{L}*|токен\p{L}*|вход|подтверждени\p{L}*)"#
    ].compactMap { makeRegex($0) }

    private static let withoutAuthRegex = makeRegex(
        #"\bwithout\s+(?:any\s+|an?\s+)?(?:credentials?|auth(?:entication|orization)?|login|sign[- ]?in|api\s+keys?|tokens?|secrets?)\b"#
    )
    private static let withoutAuthBlockerRegex = makeRegex(
        #"\b(?:cannot|can't|unable|failed|denied|rejected|forbidden|unauthorized|unauthenticated|401|403|blocked|missing)\b"#
    )
    private static let russianWithoutAuthRegex = makeRegex(
        #"(?:^|\s)без\s+(?:авторизац\p{L}*|аутентификац\p{L}*|учётн\p{L}*|учетн\p{L}*|токен\p{L}*)"#
    )
    private static let russianWithoutBlockerRegex = makeRegex(
        #"невозможно|нельзя|ошибк|отказан|запрещ"#
    )

    private static let strongAuthPhrases: [String] = [
        "sign-in required", "sign in required", "sign-in is required", "sign in is required",
        "login required", "log in required", "login is required", "log in is required",
        "authentication required", "authentication is required",
        "authorization required", "authorization is required",
        "requires authorization", "requires external authorization", "requires read-only authorization",
        "requires authentication", "requires credentials", "requires login", "requires sign-in",
        "credentials required", "credentials are required", "missing credentials", "invalid credentials",
        "expired credentials", "credentials expired",
        "api key required", "api key is required", "missing api key", "invalid api key", "expired api key",
        "two-factor", "one-time code", "one-time password", "otp required", "sso login",
        "redirected to sign-in", "redirected to login",
        "401 unauthorized", "http 401", "403 forbidden", "http 403",
        "permission denied by remote", "gh auth login", "not logged into",
        "account access required", "broker qualification", "redacted evidence",
        "external approval", "external authorization", "approve broker access", "grant read-only",
        "требуется авторизац", "необходима авторизац", "нужна авторизац", "войдите в аккаунт",
        "учётные данные недействительн", "учетные данные недействительн", "доступ к аккаунту",
        "внешнее подтверждени", "код подтверждени"
    ]

    private static let strongAuthRegexes: [NSRegularExpression] = [
        #"\b(?:2fa|mfa)\b"#,
        #"\bno\s+(?:valid\s+|cached\s+|active\s+|stored\s+|configured\s+)?(?:credentials?|auth(?:entication|orization)?(?:\s+token)?|api\s+keys?|oauth(?:\s+token)?|bearer\s+token|access\s+token)\s+(?:found|configured|present|available|set)\b"#
    ].compactMap { makeRegex($0) }

    private static let sourceFileRefRegex = makeRegex(
        #"\b[\w./-]+\.(?:swift|ts|tsx|js|jsx|mjs|cjs|py|go|rb|rs|java|kt|kts|m|mm|h|hpp|c|cpp|cc|cs|php|xcworkspace|xcodeproj)\b(?::\d+(?::\d+)?)?"#
    )
    private static let codeDiagnosticMarkers: [String] = [
        "swiftlint", "architecture-lint", "eslint", "pylint", "flake8", "ruff", "golangci-lint",
        "compiler error", "typecheck", "xctest", "assertion failed", "test case"
    ]
    private static let sourceLineDiagnosticRegex = makeRegex(
        #"\.(?:swift|ts|tsx|js|jsx|py|go|rb|rs|java|kt):\d+"#
    )

    private static let strictAuthNounRegex = makeRegex(
        #"\b(?:credentials?|authorization|authorize|authentication|authenticate|api\s+key|oauth|account\s+access|sign[- ]?in|log[- ]?in|(?:auth|access|refresh|bearer|session|oauth|api|github|pat)\s+tokens?|(?:api|client|auth|oauth|signing)\s+secrets?)\b|(?:^|[^\p{L}\p{N}_])(?:авторизац|аутентификац|учётн|учетн|подтверждени)"#
    )
    private static let strictAuthChallengeRegex = makeRegex(
        #"\b(?:required|require|requires|missing|expired|invalid|denied|unauthorized|unauthenticated|needed|need|needs|prompt|challenge|approve|grant|supply|provide|refresh|sign[- ]?in|log[- ]?in|re-?authenticate|blocked|waiting\s+for|failed|not\s+found|no\s+cached)\b|(?:^|[^\p{L}\p{N}_])(?:необходим|требу|нужн|истек|истёк|отсутств|недействительн|отказан)"#
    )
    private static let ambiguousAuthNounRegex = makeRegex(#"\b(?:tokens?|secrets?)\b"#)
    private static let ambiguousAuthChallengeRegex = makeRegex(
        #"\b(?:required|require|requires|missing|expired|denied|unauthorized|unauthenticated|needed|need|needs|approve|grant|supply|provide|refresh|not\s+found|no\s+cached)\b"#
    )
    private static let parserOrScannerContextRegex = makeRegex(
        #"\b(?:syntax|parse|parser|parsing|lexer|scanner|scanning|unexpected\s+token|json|yaml|ast|grammar)\b"#
    )

    private static func matches(_ regex: NSRegularExpression?, in text: String) -> Bool {
        guard let regex else { return false }
        let range = NSRange(text.startIndex..<text.endIndex, in: text)
        return regex.firstMatch(in: text, options: [], range: range) != nil
    }

    private static func splitClauses(_ text: String) -> [String] {
        guard let regex = clauseSplitRegex else { return [text] }
        let nsText = text as NSString
        let fullRange = NSRange(location: 0, length: nsText.length)
        let matches = regex.matches(in: text, options: [], range: fullRange)
        guard !matches.isEmpty else { return [text] }
        var clauses: [String] = []
        var current = 0
        for match in matches {
            if match.range.location > current {
                clauses.append(nsText.substring(with: NSRange(location: current, length: match.range.location - current)))
            }
            current = match.range.location + match.range.length
        }
        if current < nsText.length {
            clauses.append(nsText.substring(from: current))
        }
        return clauses
    }

    private static func isAuthNegationClause(_ lower: String) -> Bool {
        if authNegationRegexes.contains(where: { matches($0, in: lower) }) {
            return true
        }
        if matches(withoutAuthRegex, in: lower) && !matches(withoutAuthBlockerRegex, in: lower) {
            return true
        }
        if matches(russianWithoutAuthRegex, in: lower) && !matches(russianWithoutBlockerRegex, in: lower) {
            return true
        }
        return false
    }

    private static func matchesStrongAuthChallenge(_ lower: String) -> Bool {
        if strongAuthPhrases.contains(where: { lower.contains($0) }) {
            return true
        }
        return strongAuthRegexes.contains(where: { matches($0, in: lower) })
    }

    private static func isCodeDiagnosticClause(_ lower: String) -> Bool {
        if codeDiagnosticMarkers.contains(where: { lower.contains($0) }) {
            return true
        }
        if matches(sourceLineDiagnosticRegex, in: lower) {
            return true
        }
        // Single-clause lint/test failure naming a source file without any strong auth challenge.
        if matches(sourceFileRefRegex, in: lower),
           (lower.contains("warning") || lower.contains("lint") || lower.contains("violation") || lower.contains("test")) {
            return true
        }
        return false
    }

    private static func stripSourceFileReferences(_ lower: String) -> String {
        guard let regex = sourceFileRefRegex else { return lower }
        let range = NSRange(lower.startIndex..<lower.endIndex, in: lower)
        return regex.stringByReplacingMatches(in: lower, options: [], range: range, withTemplate: " ")
    }

    private static func matchesPairwiseAuthChallenge(_ sanitizedLower: String) -> Bool {
        if matches(strictAuthNounRegex, in: sanitizedLower)
            && matches(strictAuthChallengeRegex, in: sanitizedLower) {
            return true
        }
        if matches(ambiguousAuthNounRegex, in: sanitizedLower)
            && !matches(parserOrScannerContextRegex, in: sanitizedLower)
            && matches(ambiguousAuthChallengeRegex, in: sanitizedLower) {
            return true
        }
        return false
    }

    // MARK: Fresh-evidence tokenization & matching helpers (DEC-039)

    private static let evidenceStopWords: Set<String> = [
        "the", "and", "for", "with", "from", "that", "this", "into", "onto", "after", "before",
        "still", "same", "failed", "failure", "failures", "fail", "fails", "failing",
        "error", "errors", "unable", "could", "cannot", "cant", "step", "steps",
        "attempt", "attempts", "attempted", "attempting", "remedy", "remedies", "recovery", "recover",
        "try", "trying", "tried", "retry", "retried", "retrying",
        "check", "checked", "checking", "checks", "prerequisite", "prerequisites",
        "blocked", "blocker", "blockers", "issue", "issues", "problem", "problems",
        "again", "already", "because", "without", "instead", "when", "while", "where", "what", "which",
        "there", "here", "have", "has", "had", "been", "being", "were", "was", "are", "not", "but",
        "all", "any", "one", "two", "three", "new", "none", "nothing", "more", "found",
        "persisted", "persists", "persisting", "remains", "remaining", "unknown", "generic", "other",
        "also", "further", "additional", "details", "detail", "output", "previous", "prior",
        "initial", "original", "first", "second", "third", "primary",
        "alternate", "alternative", "alternatives", "fallback", "fallbacks", "strategy", "strategies",
        "run", "running", "runs", "using", "use", "used", "fix", "fixed", "fixing",
        "repair", "repaired", "repairing", "only", "just", "did", "does", "didnt", "doesnt",
        "will", "would", "should", "may", "might", "must", "required", "require", "requires",
        "needed", "need", "needs", "available", "unavailable",
        "applicable", "applies", "apply", "applying", "evidence", "supports", "support", "supported",
        "supporting", "result", "results", "reported", "report", "reporting", "shows", "show", "showing",
        "unchanged", "identical", "repeated", "repeat", "locally", "feature", "project", "verify", "verified"
    ]

    private static let shortDomainTokens: Set<String> = [
        "ci", "db", "pr", "ip", "ca", "ui", "os", "io", "s3", "v1", "v2"
    ]

    private static let labeledIdentifierPrefixes: Set<String> = [
        "fallback", "remedy", "alternative", "alternate", "option", "strategy",
        "path", "plan", "method", "approach", "stage", "phase", "mode",
        "target", "profile", "backend", "mirror", "region", "tier", "route", "channel"
    ]

    private static let applicabilityNegationPhrases: [String] = [
        "no new evidence", "no evidence", "without new evidence", "without evidence",
        "does not support", "doesn't support", "not supported by evidence",
        "not applicable", "does not apply", "doesn't apply", "ruled out",
        "do not try", "don't try", "skip fallback", "skip alternate"
    ]

    private static func normalizeEvidenceText(_ text: String) -> String {
        text.lowercased()
            .split(whereSeparator: \.isWhitespace)
            .joined(separator: " ")
    }

    private static func informativeTokens(from text: String, excludeNegatedApplicability: Bool) -> Set<String> {
        let clauses = excludeNegatedApplicability ? splitClauses(text) : [text]
        var tokens: Set<String> = []
        for clause in clauses {
            let lowerClause = clause.lowercased()
            if excludeNegatedApplicability,
               applicabilityNegationPhrases.contains(where: { lowerClause.contains($0) }) {
                continue
            }
            let rawWords = clause.split(whereSeparator: { !$0.isLetter && !$0.isNumber }).map(String.init)
            let loweredWords = rawWords.map { $0.lowercased() }

            for (index, rawWord) in rawWords.enumerated() {
                let lowered = loweredWords[index]
                // Capture explicit labeled identifiers such as "fallback B" or "alternative A".
                if labeledIdentifierPrefixes.contains(lowered),
                   index + 1 < loweredWords.count {
                    let next = loweredWords[index + 1]
                    if next.count == 1, let scalar = next.unicodeScalars.first, CharacterSet.alphanumerics.contains(scalar) {
                        tokens.insert("\(lowered)_\(next)")
                    }
                }
                addDomainTokenIfInformative(lowered, into: &tokens)
                // Also index camelCase sub-components (e.g. DerivedData -> derived, data; SwiftLint -> swift, lint).
                for part in splitCamelCase(rawWord) {
                    addDomainTokenIfInformative(part.lowercased(), into: &tokens)
                }
            }
        }
        return tokens
    }

    private static func addDomainTokenIfInformative(_ token: String, into tokens: inout Set<String>) {
        if shortDomainTokens.contains(token) {
            tokens.insert(token)
            return
        }
        guard token.count >= 3, !evidenceStopWords.contains(token) else { return }
        tokens.insert(token)
    }

    private static func splitCamelCase(_ word: String) -> [String] {
        let chars = Array(word)
        guard chars.count >= 4 else { return [] }
        var parts: [String] = []
        var start = 0
        for i in 1..<chars.count {
            let prev = chars[i - 1]
            let curr = chars[i]
            let nextIsLower = (i + 1 < chars.count) && chars[i + 1].isLowercase
            if (prev.isLowercase && curr.isUppercase) || (prev.isUppercase && curr.isUppercase && nextIsLower) {
                parts.append(String(chars[start..<i]))
                start = i
            }
        }
        if start > 0 {
            parts.append(String(chars[start..<chars.count]))
        }
        return parts
    }

    private static func tokenStem(_ token: String) -> String {
        if token.count >= 5 && token.hasSuffix("ies") {
            return String(token.dropLast(3)) + "y"
        }
        if token.count >= 6 && token.hasSuffix("ing") {
            return String(token.dropLast(3))
        }
        if token.count >= 5 && token.hasSuffix("ed") {
            return String(token.dropLast(2))
        }
        if token.count >= 5 && token.hasSuffix("es") {
            return String(token.dropLast(2))
        }
        if token.count >= 4 && token.hasSuffix("s") && !token.hasSuffix("ss") {
            return String(token.dropLast(1))
        }
        if token.count >= 5 && token.hasSuffix("e") {
            return String(token.dropLast(1))
        }
        return token
    }

    private static func tokensMatch(_ a: String, _ b: String) -> Bool {
        if a == b { return true }
        // Composite label tokens like "fallback_a" vs "fallback_b" must only match exactly.
        if a.contains("_") || b.contains("_") { return false }

        let sa = tokenStem(a)
        let sb = tokenStem(b)
        if sa == sb { return true }

        // Handle "re-" prefix pairs such as build/rebuild, connect/reconnect, install/reinstall.
        if a.hasPrefix("re"), a.count >= 6, tokenStem(String(a.dropFirst(2))) == sb { return true }
        if b.hasPrefix("re"), b.count >= 6, tokenStem(String(b.dropFirst(2))) == sa { return true }

        // Handle past-tense "-d" forms against compound roots (e.g. "timed" <-> "timeout").
        if a.hasSuffix("d"), a.count >= 5, b.hasPrefix(a.dropLast()) { return true }
        if b.hasSuffix("d"), b.count >= 5, a.hasPrefix(b.dropLast()) { return true }

        // Handle stem-prefix matches (e.g. cert/certificate, lint/linting, port/ports, config/configuration, migrat/migration).
        let shorter = a.count <= b.count ? a : b
        let longer = a.count <= b.count ? b : a
        if shorter.count >= 4 && longer.hasPrefix(shorter) { return true }

        return sharedPrefixLength(a, b) >= 5
    }

    private static func sharedPrefixLength(_ a: String, _ b: String) -> Int {
        var count = 0
        for (ca, cb) in zip(a, b) {
            if ca != cb { break }
            count += 1
        }
        return count
    }
}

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
        stepID: UUID?,
        stepNumber: Int?,
        stepTitle: String,
        missingCriteria: [String],
        proposedAction: String,
        reason: String,
        triedActions: [String],
        preservedPassedSteps: Int
    ) -> CockpitPauseHandoff {
        let trimmedReason = reason.trimmingCharacters(in: .whitespacesAndNewlines)
        let trimmedAction = proposedAction.trimmingCharacters(in: .whitespacesAndNewlines)
        let trimmedCriteria = missingCriteria
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty }
        let resolvedTitle = stepTitle.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? "Current step" : stepTitle

        let causeSummary: String = {
            if !trimmedReason.isEmpty {
                return trimmedReason
            }
            if !trimmedCriteria.isEmpty {
                return "Owner approval is required before performing a new write action to resolve: \(trimmedCriteria.joined(separator: "; "))."
            }
            return "\(resolvedTitle) requires owner approval before performing a new write action."
        }()

        let neededAction: String = {
            var parts: [String] = []
            if !trimmedCriteria.isEmpty {
                parts.append("Missing criteria: \(trimmedCriteria.joined(separator: "; ")).")
            }
            if !trimmedAction.isEmpty {
                parts.append("Proposed write action: \(trimmedAction).")
            }
            parts.append("Approve this write action to resume the same run with its history and completed steps preserved, or open the plan to revise.")
            return parts.joined(separator: " ")
        }()

        return CockpitPauseHandoff(
            stepID: stepID,
            stepNumber: stepNumber,
            stepTitle: resolvedTitle,
            cause: .needsApproval,
            causeSummary: causeSummary,
            triedActions: triedActions,
            neededAction: neededAction,
            externalAuthorizationRequired: false,
            recommendedActions: [.approveWriteAction, .openPlanForReview, .endRun],
            preservedPassedSteps: preservedPassedSteps
        )
    }

    /// Synthesizes a complete actionable handoff from any paused or interrupted run (including legacy runs).
    static func make(for run: CockpitRun) -> CockpitPauseHandoff {
        let passedCount = run.steps.filter { $0.status == .passed }.count
        let targetIndex: Int? = {
            if let failed = run.currentMembers.first(where: { run.steps[$0].status == .failed }) { return failed }
            if let interrupted = run.currentMembers.first(where: { run.steps[$0].status == .interrupted }) { return interrupted }
            return run.currentIndex
        }()
        let step = targetIndex.flatMap { run.plan.steps.indices.contains($0) ? run.plan.steps[$0] : nil }
        let stepID = step?.id
        let stepNumber = targetIndex.map { $0 + 1 }
        let stepTitle = step?.title ?? "Current step"

        // Collect everything Cockpit already tried on this step.
        var tried: [String] = []
        if let stepID {
            let stepResults = run.allResults.filter { $0.stepID == stepID }
            var mainAttempt = 0
            for result in stepResults {
                let line = CockpitText.firstLine(result.detail)
                if let rec = result.recoveryAttempt {
                    tried.append("Recovery attempt \(rec) (\(result.passed ? "passed" : "failed")): \(line.isEmpty ? "no summary" : line)")
                } else if result.interrupted == true {
                    tried.append("Interrupted attempt: \(line.isEmpty ? "partial execution recorded" : line)")
                } else {
                    mainAttempt += 1
                    tried.append("Step attempt \(mainAttempt) (\(result.passed ? "passed" : "failed")): \(line.isEmpty ? "no summary" : line)")
                }
            }
            let questionsCount = (run.exchanges ?? []).filter { $0.stepID == stepID.uuidString }.count
            if questionsCount > 0 {
                tried.append("Consulted supervisor (\(questionsCount) \(questionsCount == 1 ? "question" : "questions")).")
            }
            let subs = (run.substitutions ?? []).filter { $0.replacedStepIDs.contains(stepID) || $0.fromStepIndex == targetIndex }
            for sub in subs {
                tried.append("Delegated substitution: \(sub.reason)")
            }
        }
        if let persisted = run.pauseHandoff {
            for item in persisted.triedActions where !tried.contains(item) {
                tried.append(item)
            }
        }
        if tried.isEmpty, let detail = targetIndex.map({ CockpitText.firstLine(run.steps[$0].detail) }), !detail.isEmpty {
            tried.append(detail)
        }

        // If a structured pauseHandoff was explicitly saved, enrich its triedActions & preservedPassedSteps and return it.
        if var persisted = run.pauseHandoff {
            persisted.triedActions = tried
            persisted.preservedPassedSteps = passedCount
            if persisted.stepID == nil { persisted.stepID = stepID }
            if persisted.stepNumber == nil { persisted.stepNumber = stepNumber }
            if persisted.stepTitle.isEmpty { persisted.stepTitle = stepTitle }
            return persisted
        }

        // Derive cause, needed action, and recommended direct actions from run state.
        let isManaged = run.plan.feature != nil
        let aliveDelegates = !(run.managed?.delegates.isEmpty ?? true)
        let isInterrupted = run.currentMembers.contains { run.steps[$0].status == .interrupted }
        let neededInput = run.failedStepNeededInput
        let waiting = run.waitingReason.trimmingCharacters(in: .whitespacesAndNewlines)
        let combinedText = waiting + "\n" + (neededInput ?? "")
        let combinedLower = combinedText.lowercased()

        if aliveDelegates {
            return CockpitPauseHandoff(
                stepID: stepID, stepNumber: stepNumber, stepTitle: stepTitle,
                cause: .delegatesRunning,
                causeSummary: "Background processes from the previous step are still running and could modify the workspace.",
                triedActions: tried,
                neededAction: "Stop the surviving background processes before retrying or continuing.",
                externalAuthorizationRequired: false,
                recommendedActions: [.stopDelegates, .endRun],
                preservedPassedSteps: passedCount
            )
        }

        if run.interruptedByAppClose == true {
            return CockpitPauseHandoff(
                stepID: stepID, stepNumber: stepNumber, stepTitle: stepTitle,
                cause: .appRestarted,
                causeSummary: waiting.isEmpty ? "MarkView closed while this step was running. Resumption requires your explicit decision." : waiting,
                triedActions: tried,
                neededAction: "Review the verified evidence and choose how to continue this run.",
                externalAuthorizationRequired: false,
                recommendedActions: isManaged ? [.continueFromEvidence, .endRun] : [.openPlanForReview, .endRun],
                preservedPassedSteps: passedCount
            )
        }

        if isInterrupted {
            return CockpitPauseHandoff(
                stepID: stepID, stepNumber: stepNumber, stepTitle: stepTitle,
                cause: .reconciliationUnknown,
                causeSummary: waiting.isEmpty ? "The step was interrupted and its outcome could not be confirmed automatically." : waiting,
                triedActions: tried,
                neededAction: isManaged
                    ? "Inspect the known results and choose whether to continue from evidence or adjust the remaining plan."
                    // A stopped run has ended already (BUG-143).
                    : "Retry the interrupted step, skip to the next step, "
                        + (run.isUnfinished ? "edit the remaining plan, or end this run." : "or edit the remaining plan."),
                externalAuthorizationRequired: false,
                recommendedActions: isManaged ? [.continueFromEvidence, .openPlanForReview, .endRun] : [.retryStep, .openPlanForReview, .endRun],
                preservedPassedSteps: passedCount
            )
        }

        if let pendingWrite = run.pendingWriteApproval, pendingWrite.approved == nil {
            return makeForPendingWrite(
                stepID: stepID ?? pendingWrite.stepID,
                stepNumber: stepNumber,
                stepTitle: stepTitle,
                missingCriteria: pendingWrite.missingCriteria,
                proposedAction: pendingWrite.proposedAction,
                reason: pendingWrite.reason,
                triedActions: tried,
                preservedPassedSteps: passedCount
            )
        }

        if let step, step.asksFirst == true, run.managed?.decision(for: step.id) == nil {
            return CockpitPauseHandoff(
                stepID: stepID, stepNumber: stepNumber, stepTitle: stepTitle,
                cause: .needsApproval,
                causeSummary: "\(step.title) is set to \"Ask me\" and requires your approval before proceeding.",
                triedActions: tried,
                neededAction: "Approve or decline \(step.title).",
                externalAuthorizationRequired: false,
                recommendedActions: [.approveStep, .endRun],
                preservedPassedSteps: passedCount
            )
        }

        let lastFailureCause = stepID.flatMap { id in run.allResults.last(where: { $0.stepID == id && !$0.passed })?.failureCause }
        if lastFailureCause == .unknownSideEffects {
            return CockpitPauseHandoff(
                stepID: stepID, stepNumber: stepNumber, stepTitle: stepTitle,
                cause: .reconciliationUnknown,
                causeSummary: waiting.isEmpty ? "\(stepTitle) ended with unknown side effects and requires your review before continuing." : CockpitText.firstLine(waiting),
                triedActions: tried,
                neededAction: neededInput ?? "Inspect workspace and external state before retrying or revising the remaining plan.",
                externalAuthorizationRequired: false,
                recommendedActions: isManaged ? [.continueFromEvidence, .openPlanForReview, .endRun] : [.retryStep, .openPlanForReview, .endRun],
                preservedPassedSteps: passedCount
            )
        }
        if lastFailureCause == .approvalRequired {
            return CockpitPauseHandoff(
                stepID: stepID, stepNumber: stepNumber, stepTitle: stepTitle,
                cause: .needsApproval,
                causeSummary: waiting.isEmpty ? "\(stepTitle) requires your approval before proceeding." : CockpitText.firstLine(waiting),
                triedActions: tried,
                neededAction: neededInput ?? "Review and approve the requested action or open the remaining plan to adjust it.",
                externalAuthorizationRequired: false,
                recommendedActions: [.openPlanForReview, .retryStep, .endRun],
                preservedPassedSteps: passedCount
            )
        }

        let isExternalAuth: Bool = {
            switch lastFailureCause {
            case .authenticationRequired:
                return true
            case .lintFailure, .testFailure, .buildFailure, .ciFailure, .transientFailure, .missingEvidence, .controlBlocked:
                return false
            case .none, .other, .needsInput, .approvalRequired, .unknownSideEffects:
                return CockpitRecoveryPlanner.requiresExternalAuthorization(combinedText)
            }
        }()
        if isExternalAuth {
            let trimmedNeeded = neededInput?.trimmingCharacters(in: .whitespacesAndNewlines)
            let neededAction: String = {
                if let trimmedNeeded, !trimmedNeeded.isEmpty {
                    return trimmedNeeded
                }
                let firstLine = CockpitText.firstLine(waiting)
                if !firstLine.isEmpty {
                    return "Complete the required authentication for \(stepTitle) (\(firstLine)) and retry."
                }
                return "Complete the required external authentication for \(stepTitle) and retry."
            }()
            return CockpitPauseHandoff(
                stepID: stepID, stepNumber: stepNumber, stepTitle: stepTitle,
                cause: .externalAuthorization,
                causeSummary: waiting.isEmpty ? "\(stepTitle) requires an external authorization that stays with the authorized person." : CockpitText.firstLine(waiting),
                triedActions: tried,
                neededAction: neededAction,
                externalAuthorizationRequired: true,
                recommendedActions: isManaged ? [.retryStep, .continueFromEvidence, .openPlanForReview] : [.retryStep, .openPlanForReview],
                preservedPassedSteps: passedCount
            )
        }

        if combinedLower.contains("fix bugs is off") || combinedLower.contains("file bugs") || combinedLower.contains("deployment is disabled") {
            return CockpitPauseHandoff(
                stepID: stepID, stepNumber: stepNumber, stepTitle: stepTitle,
                cause: .controlBlocked,
                causeSummary: CockpitText.firstLine(waiting).isEmpty ? "Effective run controls do not permit the action required by this step." : CockpitText.firstLine(waiting),
                triedActions: tried,
                neededAction: neededInput ?? "Open the remaining plan to adjust controls or revise the blocked step.",
                externalAuthorizationRequired: false,
                recommendedActions: [.openPlanForReview, .retryStep],
                preservedPassedSteps: passedCount
            )
        }

        if let neededInput, !neededInput.isEmpty {
            return CockpitPauseHandoff(
                stepID: stepID, stepNumber: stepNumber, stepTitle: stepTitle,
                cause: .needsInput,
                causeSummary: CockpitText.firstLine(waiting).isEmpty ? "\(stepTitle) needs your input to proceed." : CockpitText.firstLine(waiting),
                triedActions: tried,
                neededAction: neededInput,
                externalAuthorizationRequired: false,
                recommendedActions: isManaged ? [.retryStep, .continueFromEvidence] : [.retryStep, .openPlanForReview],
                preservedPassedSteps: passedCount
            )
        }

        return CockpitPauseHandoff(
            stepID: stepID, stepNumber: stepNumber, stepTitle: stepTitle,
            cause: waiting.lowercased().contains("limit") ? .limitReached : .prerequisiteFailed,
            causeSummary: waiting.isEmpty ? "The run is paused." : CockpitText.firstLine(waiting),
            triedActions: tried,
            neededAction: "Retry the step, adjust the remaining plan, or continue from verified evidence.",
            externalAuthorizationRequired: false,
            recommendedActions: isManaged ? [.retryStep, .continueFromEvidence, .openPlanForReview] : [.retryStep, .openPlanForReview],
            preservedPassedSteps: passedCount
        )
    }
}
