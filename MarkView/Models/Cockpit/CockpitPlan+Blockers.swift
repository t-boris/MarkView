import Foundation

// MARK: What keeps a plan from being approved

extension CockpitPlan {
    /// Why the plan cannot be approved, and which step each reason belongs to (nil: the plan as a whole).
    struct Blocker: Equatable {
        var stepID: UUID?
        var message: String
    }

    /// What is missing in the plan itself, whatever the QA environments chosen or the person's confirmations.
    var structuralBlockers: [Blocker] {
        outlineBlockers + steps.enumerated().flatMap { Self.blockers(of: $0.element, number: $0.offset + 1) } + evidenceBlockers
    }

    var problems: [String] { structuralBlockers.map(\.message) }

    private static func isBlank(_ value: String) -> Bool { value.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }

    private var outlineBlockers: [Blocker] {
        var result: [Blocker] = []
        if Self.isBlank(goal) { result.append(Blocker(stepID: nil, message: "A goal is required.")) }
        if steps.isEmpty { result.append(Blocker(stepID: nil, message: "At least one step is required.")) }
        if Set(steps.map(\.id)).count != steps.count { result.append(Blocker(stepID: nil, message: "Step identifiers must be unique.")) }
        return result
    }

    private static func blockers(of step: CockpitStep, number: Int) -> [Blocker] {
        var result: [Blocker] = []
        if isBlank(step.title) || isBlank(step.agent) || isBlank(step.assignment) || isBlank(step.completionCondition) {
            result.append(Blocker(stepID: step.id, message: "Step \(number) needs a title, agent, assignment and completion condition."))
        }
        if let recovery = step.recovery {
            if !step.isPrerequisite {
                result.append(Blocker(stepID: step.id, message: "Step \(number) can use automatic recovery only when marked as a prerequisite."))
            } else if isBlank(recovery.assignment) || !(1...CockpitStepRecovery.maxAllowedAttempts).contains(recovery.maxAttempts) {
                result.append(Blocker(stepID: step.id, message: "Step \(number) recovery needs an assignment and 1 to \(CockpitStepRecovery.maxAllowedAttempts) attempts."))
            }
        }
        return result
    }

    private var evidenceBlockers: [Blocker] {
        var result: [Blocker] = []
        if successCriteria.isEmpty || successCriteria.contains(where: Self.isBlank) {
            result.append(Blocker(stepID: nil, message: "Explicit success criteria are required."))
        }
        if let qa = productionQA, Self.isBlank(qa.exactPlan) || qa.dataChangingActions.contains(where: Self.isBlank) {
            result.append(Blocker(stepID: nil, message: "Production QA needs the exact plan and data-changing actions."))
        }
        return result
    }

    /// Whether Cockpit may change source to repair a failing step: the controls (as the person's levers leave them) allow fixing, or
    /// the plan is a managed run, whose CI repair writes by decision (agent-aware-implementation-runs DEC-037).
    func allowsRepair(by cuts: CockpitLiveSwitches = CockpitLiveSwitches()) -> Bool { feature != nil || controls.narrowed(by: cuts).fixBugs }

    /// What the person should know before approving, without it blocking approval: a CI step Cockpit cannot repair, or would not retry.
    var advisories: [String] {
        steps.enumerated().compactMap { index, step in
            guard step.verifiesCI else { return nil }
            if !allowsRepair() {
                return "Step \(index + 1) verifies CI, but Fix bugs is off: Cockpit cannot repair a failing check and will stop at this step. "
                    + "Turn on Fix bugs to allow repairs on the branch."
            }
            if step.recovery?.isConfigured != true {
                return "Step \(index + 1) verifies CI without recovery: the run stops at its first failure. Turn on bounded recovery for this step."
            }
            return nil
        }
    }

    /// Everything that keeps `CockpitApproval` from existing for this plan, in the order the checks run. `CockpitApproval`
    /// is created only when this is empty, so the screen can say why instead of leaving a button grey.
    func approvalBlockers(productionConfirmed: Bool) -> [Blocker] {
        let structural = structuralBlockers
        guard structural.isEmpty else { return structural }
        let conflicts = conflictBlockers
        guard conflicts.isEmpty else { return conflicts }
        let blocker = scenarioAssignmentBlocker
            ?? qaReviewBlocker(productionConfirmed: productionConfirmed)
            ?? productionConfirmationBlocker(productionConfirmed)
        return blocker.map { [$0] } ?? []
    }

    private var conflictBlockers: [Blocker] {
        guard let feature, !feature.conflictsAcknowledged else { return [] }
        return feature.conflicts.map {
            Blocker(stepID: nil, message: $0.message + " Change the checklist in Build, or acknowledge that this run delivers only what the checklist asks.")
        }
    }

    private var scenarioAssignmentBlocker: Blocker? {
        guard Set(steps.compactMap(\.qaScenarioID)) == Set(scenarios) else {
            return Blocker(stepID: nil, message: "Each selected QA scenario must be assigned to a step.")
        }
        guard scenarios.isEmpty || steps.last?.qaScenarioID == nil else {
            return Blocker(stepID: steps.last?.id, message: "QA must be followed by a final verification step.")
        }
        if scenarios.isEmpty, qaReviews?.isEmpty == false {
            return Blocker(stepID: nil, message: "The plan carries a QA review for a scenario it does not run.")
        }
        return nil
    }

    private func qaReviewBlocker(productionConfirmed: Bool) -> Blocker? {
        guard !scenarios.isEmpty else { return nil }
        guard let reviews = qaReviews, covers(reviews) else {
            return Blocker(stepID: nil, message: "Choose an environment for each QA scenario and review its exact plan.")
        }
        let production = reviews.filter(\.production)
        if production.contains(where: \.productionConfirmationRequired) && !productionConfirmed {
            return Blocker(stepID: nil, message: "Production QA needs your confirmation of the data-changing actions.")
        }
        if !production.isEmpty,
           productionQA != CockpitProductionQA(exactPlan: production.map(\.exactPlan).joined(separator: "\n\n"),
                                               dataChangingActions: production.flatMap(\.dataChangingActions)) {
            return Blocker(stepID: nil, message: "The production QA plan does not match the reviewed scenarios.")
        }
        return nil
    }

    /// One complete review for each selected scenario, and no other.
    private func covers(_ reviews: [CockpitQAReview]) -> Bool {
        reviews.count == scenarios.count
            && Set(reviews.map(\.scenarioID)) == Set(scenarios) && Set(scenarios).count == scenarios.count
            && reviews.allSatisfy { !$0.fingerprint.isEmpty && !$0.exactPlan.isEmpty && !$0.targetID.isEmpty }
    }

    private func productionConfirmationBlocker(_ productionConfirmed: Bool) -> Blocker? {
        guard let qa = productionQA, !qa.dataChangingActions.isEmpty, !productionConfirmed else { return nil }
        return Blocker(stepID: nil, message: "Production QA needs your confirmation of the data-changing actions.")
    }
}
