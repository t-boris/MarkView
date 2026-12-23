import Foundation

/// Where an approved run starts and what was disclosed to the owner before it (DEC-031).
struct CockpitLaunchReview {
    var startingStep = 0
    /// The owner explicitly confirmed proceeding from a selected step despite disclosed blockers.
    var blockersConfirmed = false
    /// The feasibility report the approval was made with; its blockers are what is disclosed.
    var feasibility: CockpitFeasibilityReport? = nil
    /// What was disclosed earlier, when no report is given.
    var disclosedBlockers: [CockpitFeasibilityIssue] = []
}

/// The person's approval of one exact plan.
struct CockpitApproval: Codable, Equatable {
    private let plan: CockpitPlan
    let productionConfirmed: Bool
    /// Explicit advance delegation allowing Cockpit to substitute equivalent remaining steps within approved limits (DEC-027).
    let delegatedSubstitutions: Bool
    /// Maximum number of delegated substitutions permitted in this run.
    let substitutionLimit: Int
    /// Step index approved to start from (0 = beginning of plan, >0 = selected step).
    let startingStep: Int
    /// True when the owner explicitly confirmed proceeding from a selected step despite disclosed blockers (DEC-031).
    let blockersConfirmed: Bool
    /// Mandatory blockers disclosed before launch (preserved so the run can pause if reached while still unresolved).
    let disclosedBlockers: [CockpitFeasibilityIssue]

    init?(plan: CockpitPlan, productionConfirmed: Bool,
          delegation: CockpitSubstitutionDelegation = CockpitSubstitutionDelegation(),
          review: CockpitLaunchReview = CockpitLaunchReview()) {
        guard plan.approvalBlockers(productionConfirmed: productionConfirmed).isEmpty else { return nil }
        if let feasibility = review.feasibility,
           feasibility.isBlocked(startingAt: review.startingStep, blockersConfirmed: review.blockersConfirmed) {
            return nil
        }
        self.plan = plan
        self.productionConfirmed = productionConfirmed
        self.delegatedSubstitutions = delegation.allowed
        self.substitutionLimit = delegation.maxSubstitutions
        self.startingStep = max(0, review.startingStep)
        self.blockersConfirmed = review.blockersConfirmed
        self.disclosedBlockers = review.feasibility?.mandatoryBlockers ?? review.disclosedBlockers
    }

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        plan = try container.decode(CockpitPlan.self, forKey: .plan)
        productionConfirmed = try container.decode(Bool.self, forKey: .productionConfirmed)
        delegatedSubstitutions = try container.decodeIfPresent(Bool.self, forKey: .delegatedSubstitutions) ?? false
        substitutionLimit = try container.decodeIfPresent(Int.self, forKey: .substitutionLimit) ?? CockpitSubstitutionDelegation.defaultLimit
        startingStep = try container.decodeIfPresent(Int.self, forKey: .startingStep) ?? 0
        blockersConfirmed = try container.decodeIfPresent(Bool.self, forKey: .blockersConfirmed) ?? false
        disclosedBlockers = try container.decodeIfPresent([CockpitFeasibilityIssue].self, forKey: .disclosedBlockers) ?? []
    }

    func permits(_ candidate: CockpitPlan) -> Bool { candidate == plan && candidate.problems.isEmpty }
}
