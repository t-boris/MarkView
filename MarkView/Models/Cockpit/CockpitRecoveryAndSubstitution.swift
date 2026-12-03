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

// MARK: Failure diagnosis & multi-remedy recovery (REQ-002 AC #1)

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
        substitutionLimit: Int = CockpitSubstitutionDelegation.defaultLimit
    ) -> CockpitRecoveryDecision {
        let combined = [failureDetail, neededInput ?? ""].joined(separator: "\n").lowercased()

        // 1. Respect hard limits.
        if let remaining = remainingTimeSeconds, remaining <= 0 {
            return .pauseForOwner(cause: .limitReached, neededAction: "The run reached its time limit. Raise the time limit in Plan or review the completed work.", externalAuthorization: false)
        }
        if let remaining = remainingFixCycles, remaining <= 0 {
            return .pauseForOwner(cause: .limitReached, neededAction: "The run reached its fix cycle limit. Raise the fix cycle limit in Plan or review the current state.", externalAuthorization: false)
        }

        // 2. External authorization / credentials / human approval always stay with the authorized person (REQ-003 AC #3).
        if requiresExternalAuthorization(combined) {
            let need = (neededInput?.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty == false)
                ? neededInput!.trimmingCharacters(in: .whitespacesAndNewlines)
                : "Provide the required external authorization, credentials, or redacted evidence, then retry this step."
            return .pauseForOwner(cause: .externalAuthorization, neededAction: need, externalAuthorization: true)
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

        // 4. Check for a different evidence-supported authorized remedy within remaining attempts (REQ-002 AC #1).
        let normalizedTried = Set(triedRemedies.map { $0.trimmingCharacters(in: .whitespacesAndNewlines) })
        if step.isPrerequisite && attemptsUsed < maxAttempts {
            if let candidate = evidenceSupportedRemedy(step: step, plan: plan, combinedLower: combined, failureDetail: failureDetail, effective: effective, liveSwitches: liveSwitches),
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
        let explicitNeed = neededInput?.trimmingCharacters(in: .whitespacesAndNewlines)
        let needed = (explicitNeed?.isEmpty == false)
            ? explicitNeed!
            : "Review the failure details for \(step.title), supply the needed input or adjust the remaining plan, and retry."
        return .pauseForOwner(
            cause: (explicitNeed?.isEmpty == false) ? .needsInput : .prerequisiteFailed,
            neededAction: needed,
            externalAuthorization: false
        )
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

    static func requiresExternalAuthorization(_ lower: String) -> Bool {
        let markers = [
            "authorization", "authorize", "credentials", "api key", "secret", "two-factor", "2fa", "mfa",
            "sign-in required", "login required", "broker qualification", "redacted evidence",
            "external approval", "permission denied by remote", "account access", "oauth",
            "авторизац", "подтверждени", "учётн", "учетн", "доступ к аккаунту"
        ]
        return markers.contains { lower.contains($0) }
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
        effective: CockpitControls,
        liveSwitches: CockpitLiveSwitches
    ) -> (assignment: String, reason: String)? {
        // Explicit alternate remedies on the step recovery config, if any.
        if let alternates = step.recovery?.alternateAssignments {
            for alt in alternates {
                let trimmed = alt.trimmingCharacters(in: .whitespacesAndNewlines)
                if !trimmed.isEmpty {
                    return (trimmed, "Trying configured alternate recovery strategy supported by the failure evidence.")
                }
            }
        }
        // Evidence-driven alternate remedy when a CI / test / build recovery attempt failed with new failure output.
        guard plan.allowsRepair(by: liveSwitches) else { return nil }
        if step.verifiesCI {
            if combinedLower.contains("lint") || combinedLower.contains("swiftlint") || combinedLower.contains("architecture-lint") {
                return (
                    "The previous CI repair did not resolve the lint failure. Run the project's lint scripts locally, fix every reported lint violation on the feature branch (never on main), commit, push, and report the new head commit.",
                    "New failure evidence indicates a lint violation; running targeted lint diagnosis and repair."
                )
            }
            if combinedLower.contains("timeout") || combinedLower.contains("flaky") || combinedLower.contains("cancelled") || combinedLower.contains("pending") {
                return (
                    "The previous CI check failed due to a transient timeout or cancellation. Inspect `gh pr checks` and `gh run list`, rerun only failed workflow jobs with `gh run rerun --failed` if no code defect is present, or apply a minimal fix on the feature branch if a real defect is found.",
                    "New failure evidence indicates a transient CI timeout or cancelled job; attempting targeted rerun/recheck."
                )
            }
            if !failureDetail.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                return (
                    "The previous recovery attempt failed with new evidence: \(CockpitText.firstLine(failureDetail)). Re-read the full failing job logs with `gh run view --log-failed`, diagnose the root cause differently from the prior attempt, apply a minimal verified fix on the feature branch, run the affected test locally, commit, and push.",
                    "Applying an alternate root-cause CI repair informed by the latest failure output."
                )
            }
        }
        if effective.fixBugs, step.isPrerequisite, (combinedLower.contains("test") || combinedLower.contains("build") || combinedLower.contains("compile")) {
            return (
                "Diagnose the build or test failure reported in priorResults (\(CockpitText.firstLine(failureDetail))), apply a minimal fix within the approved goal and controls, verify locally, and report the evidence.",
                "Failure evidence points to a repairable build or test error within approved Fix bugs controls."
            )
        }
        return nil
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
        case supplyInputAndRetry
        case retryStep
        case approveStep
        case openPlanForReview
        case continueFromEvidence
        case stopDelegates
        case resumeRun
        case endRun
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
        let combinedLower = (waiting + "\n" + (neededInput ?? "")).lowercased()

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
                    : "Retry the interrupted step, skip to the next step, edit the remaining plan, or end this run.",
                externalAuthorizationRequired: false,
                recommendedActions: isManaged ? [.continueFromEvidence, .openPlanForReview, .endRun] : [.retryStep, .openPlanForReview, .endRun],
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

        let isExternalAuth = CockpitRecoveryPlanner.requiresExternalAuthorization(combinedLower)
        if isExternalAuth {
            return CockpitPauseHandoff(
                stepID: stepID, stepNumber: stepNumber, stepTitle: stepTitle,
                cause: .externalAuthorization,
                causeSummary: waiting.isEmpty ? "\(stepTitle) requires an external authorization that stays with the authorized person." : CockpitText.firstLine(waiting),
                triedActions: tried,
                neededAction: neededInput ?? "Complete the required external authorization or supply the approved credentials/evidence, then retry.",
                externalAuthorizationRequired: true,
                recommendedActions: isManaged ? [.retryStep, .continueFromEvidence, .openPlanForReview] : [.supplyInputAndRetry, .retryStep, .openPlanForReview],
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
                recommendedActions: isManaged ? [.supplyInputAndRetry, .retryStep, .continueFromEvidence] : [.supplyInputAndRetry, .retryStep, .openPlanForReview],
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
