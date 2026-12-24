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

/// A substitute plan offered in place of the approved one, with what justifies it.
struct CockpitSubstitutionProposal {
    var candidate: CockpitPlan
    var approvedPlan: CockpitPlan
    var approval: CockpitApproval
    var liveSwitches: CockpitLiveSwitches = CockpitLiveSwitches()
    var usedSubstitutions: Int = 0
    var fromStepIndex: Int
    var reason: String
    var evidence: String
    var environment: CockpitFeasibilityEnvironment? = nil

    /// The steps of `plan` that the substitution would still have to run.
    func remainingSteps(of plan: CockpitPlan) -> ArraySlice<CockpitStep> {
        plan.steps.dropFirst(min(fromStepIndex, plan.steps.count))
    }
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
            case .delegationNotGranted, .limitReached, .emptyReasonOrEvidence:
                return delegationMessage
            case .goalChanged, .criteriaChanged, .permissionsWidened, .mandatoryCheckDropped, .deliveryObligationDropped:
                return approvedScopeMessage
            case .qaOrProductionConfirmationRequired, .separateConfirmationChanged:
                return confirmationMessage
            case .planInvalid, .infeasibleSubstitute:
                return substitutePlanMessage
            }
        }

        private var delegationMessage: String {
            switch self {
            case .delegationNotGranted:
                return "Equivalent step substitutions were not delegated during plan approval."
            case .limitReached(let used, let limit):
                return "Delegated substitution limit reached (\(used) of \(limit))."
            case .emptyReasonOrEvidence:
                return "A delegated substitution must record both its reason and supporting evidence."
            default:
                return ""
            }
        }

        private var approvedScopeMessage: String {
            switch self {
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
            default:
                return ""
            }
        }

        private var confirmationMessage: String {
            switch self {
            case .qaOrProductionConfirmationRequired(let detail):
                return "Changes affecting QA exact plans or production confirmations require owner approval: \(detail)"
            case .separateConfirmationChanged(let detail):
                return "Changes affecting separate owner confirmation gates require owner approval: \(detail)"
            default:
                return ""
            }
        }

        private var substitutePlanMessage: String {
            switch self {
            case .planInvalid(let detail):
                return "The proposed substitute plan is invalid: \(detail)"
            case .infeasibleSubstitute(let detail):
                return "The proposed substitute plan has an unresolved feasibility blocker: \(detail)"
            default:
                return ""
            }
        }
    }

    static func validate(_ proposal: CockpitSubstitutionProposal) -> Result<CockpitApproval, Rejection> {
        if let rejection = delegationRejection(proposal)
            ?? scopeRejection(proposal)
            ?? obligationRejection(proposal)
            ?? confirmationRejection(proposal)
            ?? planRejection(proposal) {
            return .failure(rejection)
        }
        let approval = proposal.approval
        guard let newApproval = CockpitApproval(
            plan: proposal.candidate,
            productionConfirmed: approval.productionConfirmed,
            delegation: CockpitSubstitutionDelegation(allowed: approval.delegatedSubstitutions,
                                                      maxSubstitutions: approval.substitutionLimit),
            review: CockpitLaunchReview(startingStep: proposal.fromStepIndex, blockersConfirmed: approval.blockersConfirmed,
                                        disclosedBlockers: approval.disclosedBlockers)
        ) else {
            return .failure(.planInvalid("substitute plan did not pass approval validation"))
        }
        return .success(newApproval)
    }

    private static func delegationRejection(_ proposal: CockpitSubstitutionProposal) -> Rejection? {
        let approval = proposal.approval
        guard approval.delegatedSubstitutions else { return .delegationNotGranted }
        guard proposal.usedSubstitutions < approval.substitutionLimit else {
            return .limitReached(used: proposal.usedSubstitutions, limit: approval.substitutionLimit)
        }
        guard !proposal.reason.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
              !proposal.evidence.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            return .emptyReasonOrEvidence
        }
        return nil
    }

    private static func scopeRejection(_ proposal: CockpitSubstitutionProposal) -> Rejection? {
        let candidate = proposal.candidate
        let approvedPlan = proposal.approvedPlan
        guard candidate.goal == approvedPlan.goal else { return .goalChanged }
        guard !candidate.successCriteria.isEmpty, Set(candidate.successCriteria) == Set(approvedPlan.successCriteria) else {
            return .criteriaChanged
        }
        // Controls must never widen beyond the current effective controls (approved narrowed by live switches).
        let effective = approvedPlan.controls.narrowed(by: proposal.liveSwitches)
        return widenedPermission(from: effective, to: candidate.controls).map { .permissionsWidened($0) }
    }

    private static func obligationRejection(_ proposal: CockpitSubstitutionProposal) -> Rejection? {
        if let approvedFeature = proposal.approvedPlan.feature {
            return deliveryRejection(proposal, approvedFeature: approvedFeature)
        }
        return ordinaryRunRejection(proposal)
    }

    /// Managed feature metadata & delivery obligations must stay intact.
    private static func deliveryRejection(_ proposal: CockpitSubstitutionProposal, approvedFeature: CockpitFeatureContext) -> Rejection? {
        guard proposal.candidate.feature == approvedFeature else {
            return .deliveryObligationDropped("feature delivery context changed")
        }
        let remainingApproved = proposal.remainingSteps(of: proposal.approvedPlan)
        let remainingCandidate = proposal.remainingSteps(of: proposal.candidate)
        let requiredKinds: [CockpitStepKind] = [.tests, .review, .reverify, .version, .pullRequest, .checks, .merge, .release, .final]
        for kind in requiredKinds where remainingApproved.contains(where: { $0.kind == kind }) {
            if !remainingCandidate.contains(where: { $0.kind == kind }) {
                return .deliveryObligationDropped("missing mandatory \(kind.rawValue) step")
            }
        }
        let requiredDoneItems = Set(remainingApproved.compactMap(\.doneItem))
        let candidateDoneItems = Set(remainingCandidate.compactMap(\.doneItem))
        for item in requiredDoneItems where !candidateDoneItems.contains(item) {
            return .deliveryObligationDropped("missing Definition of Done step \(item)")
        }
        return nil
    }

    /// Ordinary runs: preserve every QA scenario and keep a non-QA final verification step when approved had one.
    private static func ordinaryRunRejection(_ proposal: CockpitSubstitutionProposal) -> Rejection? {
        if Set(proposal.candidate.scenarios) != Set(proposal.approvedPlan.scenarios) {
            return .qaOrProductionConfirmationRequired("QA scenarios list changed")
        }
        let approvedPrerequisites = proposal.remainingSteps(of: proposal.approvedPlan).filter(\.isPrerequisite)
        let candidatePrerequisites = proposal.remainingSteps(of: proposal.candidate).filter(\.isPrerequisite)
        if let first = approvedPrerequisites.first, candidatePrerequisites.isEmpty {
            return .mandatoryCheckDropped(first.title)
        }
        return nil
    }

    private static func confirmationRejection(_ proposal: CockpitSubstitutionProposal) -> Rejection? {
        // Preserve exact-plan QA reviews and production QA confirmations (REQ-002 AC #4).
        let candidate = proposal.candidate
        if candidate.productionQA != proposal.approvedPlan.productionQA || candidate.qaReviews != proposal.approvedPlan.qaReviews {
            return .qaOrProductionConfirmationRequired("exact QA plan or production QA changed")
        }
        if candidate.productionQA != nil && !proposal.approval.productionConfirmed {
            return .qaOrProductionConfirmationRequired("production QA requires explicit owner confirmation")
        }
        // Never drop or bypass separate Ask-me owner confirmation gates.
        let candidateGates = askFirstGates(proposal.remainingSteps(of: candidate))
        for gate in askFirstGates(proposal.remainingSteps(of: proposal.approvedPlan)) where !candidateGates.contains(gate) {
            return .separateConfirmationChanged("removed Ask-me gate for \(gate)")
        }
        return nil
    }

    private static func askFirstGates(_ steps: ArraySlice<CockpitStep>) -> Set<String> {
        Set(steps.filter { $0.asksFirst == true }.compactMap { $0.doneItem ?? $0.title })
    }

    private static func planRejection(_ proposal: CockpitSubstitutionProposal) -> Rejection? {
        let productionConfirmed = proposal.approval.productionConfirmed
        if let first = proposal.candidate.approvalBlockers(productionConfirmed: productionConfirmed).first {
            return .planInvalid(first.message)
        }
        guard let environment = proposal.environment else { return nil }
        let report = CockpitFeasibility.evaluate(
            plan: proposal.candidate,
            startingAt: proposal.fromStepIndex,
            environment: environment,
            choices: CockpitOwnerChoices(cuts: proposal.liveSwitches, productionConfirmed: productionConfirmed)
        )
        return report.mandatoryBlockers.first.map { .infeasibleSubstitute($0.reason) }
    }

    private static func widenedPermission(from effective: CockpitControls, to proposed: CockpitControls) -> String? {
        let switches: [(KeyPath<CockpitControls, Bool>, String)] = [
            (\.fileBugs, "File bugs"), (\.fixBugs, "Fix bugs"), (\.createScenarios, "Create scenarios"), (\.build, "Build"),
            (\.supervisor, "Supervisor"), (\.allowDelegation, "Subagent delegation"), (\.parallelSteps, "Parallel steps")
        ]
        if let widened = switches.first(where: { proposed[keyPath: $0.0] && !effective[keyPath: $0.0] }) {
            return "\(widened.1) cannot be enabled"
        }
        return widenedDeployment(from: effective, to: proposed) ?? widenedLimit(from: effective, to: proposed)
    }

    private static func widenedDeployment(from effective: CockpitControls, to proposed: CockpitControls) -> String? {
        guard !CockpitStepPolicy.isDeploymentDisabled(proposed.deployment) else { return nil }
        guard CockpitStepPolicy.isDeploymentDisabled(effective.deployment)
                || proposed.deployment.caseInsensitiveCompare(effective.deployment) != .orderedSame else { return nil }
        return "Deployment target cannot be enabled or changed from \(effective.deployment)"
    }

    private static func widenedLimit(from effective: CockpitControls, to proposed: CockpitControls) -> String? {
        if let limit = effective.timeLimitMinutes, exceeds(proposed.timeLimitMinutes, limit: limit) {
            return "Time limit cannot exceed \(limit) minutes"
        }
        if let limit = effective.fixCycleLimit, exceeds(proposed.fixCycleLimit, limit: limit) {
            return "Fix cycle limit cannot exceed \(limit)"
        }
        return nil
    }

    /// No proposed limit is an unlimited one, which exceeds every approved limit.
    private static func exceeds(_ proposed: Int?, limit: Int) -> Bool {
        proposed.map { $0 > limit } ?? true
    }
}
