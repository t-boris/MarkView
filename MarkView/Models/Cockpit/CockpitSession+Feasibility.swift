import Foundation
import MarkViewCore

// MARK: - Pre-launch feasibility of the plan on screen

extension CockpitSession {
    func preparedPlan(startingAt index: Int) throws -> CockpitPlan {
        guard var plan = plan?.selectingStart(index) else { throw CockpitPlanning.ParseError.invalid(["Choose a starting step."]) }
        guard !plan.scenarios.isEmpty else { return plan }
        let reviews = try plan.scenarios.map { id -> CockpitQAReview in
            guard let scenario = qaScenarios.first(where: { $0.id == id }),
                  let target = qaTargets[id] ?? (scenario.targets.count == 1 ? scenario.targets.first?.id : nil) else {
                throw CockpitPlanning.ParseError.invalid(["Choose an environment for each QA scenario."])
            }
            return try CockpitQAReviewBuilder.make(scenario: scenario, targetID: target, savedLogins: qaLogins)
        }
        plan.qaReviews = reviews
        let production = reviews.filter(\.production)
        plan.productionQA = production.isEmpty ? nil : CockpitProductionQA(exactPlan: production.map(\.exactPlan).joined(separator: "\n\n"),
                                                                            dataChangingActions: production.flatMap(\.dataChangingActions))
        return plan
    }

    /// Probes workspace, agents, git/GitHub auth, and QA readiness off the main thread and publishes a feasibility report (REQ-001).
    func refreshFeasibility(startingAt index: Int, productionConfirmed: Bool = false) {
        guard let currentPlan = plan else {
            feasibilityReport = nil
            lastFeasibilityEnvironment = nil
            lastFeasibilityCheckedAt = nil
            return
        }
        let cuts = execution?.liveCuts ?? CockpitLiveSwitches()
        tasks.store(Task { [weak self] in
            guard let self else { return }
            let env = await self.probeFeasibilityEnvironment(for: currentPlan)
            guard !Task.isCancelled, self.plan == currentPlan else { return }
            let planToEval = (try? self.preparedPlan(startingAt: index)) ?? currentPlan
            let report = CockpitFeasibility.evaluate(
                plan: planToEval,
                startingAt: index,
                environment: env,
                choices: CockpitOwnerChoices(cuts: cuts, productionConfirmed: productionConfirmed)
            )
            self.lastFeasibilityEnvironment = env
            self.lastFeasibilityCheckedAt = report.checkedAt
            self.feasibilityReport = report
        }, for: "feasibility")
    }

    func probeFeasibilityEnvironment(for targetPlan: CockpitPlan) async -> CockpitFeasibilityEnvironment {
        var choices = self.agents
        if choices.isEmpty {
            choices = await self.loadAgents()
            if !choices.isEmpty { self.agents = choices }
        }
        let availableAgents = choices.map(\.name)
        let activeRun = self.execution?.record ?? self.recoveryRun
        let approvedAskStepIDs = Set((activeRun?.managed?.decisions ?? []).filter(\.approved).map(\.stepID))

        var qaMissingSources: [String: String] = [:]
        if !targetPlan.scenarios.isEmpty {
            let root = self.root
            let scenarioIDs = targetPlan.scenarios
            let targets = self.qaTargets
            qaMissingSources = await Task.detached { Self.missingQASources(root: root, scenarioIDs: scenarioIDs, targets: targets) }.value
        }

        return await CockpitFeasibility.probeEnvironment(
            root: root,
            plan: targetPlan,
            availableAgents: availableAgents,
            qaMissingSources: qaMissingSources,
            approvedAskStepIDs: approvedAskStepIDs
        )
    }

    /// Why each scenario of the plan cannot be reviewed yet, by scenario id. Reads the project's scenarios and the saved logins.
    private nonisolated static func missingQASources(root: URL, scenarioIDs: [String], targets: [String: String]) -> [String: String] {
        let listing = QAStore.loadScenarios(root)
        let savedLogins = BrowserPasswordStore.shared.all()
        let loginRefs = Set(savedLogins.map { QALoginReference(host: $0.host, username: $0.username) })
        var missing: [String: String] = [:]
        for scenarioID in scenarioIDs {
            guard let scenario = listing.scenarios.first(where: { $0.id == scenarioID }) else {
                missing[scenarioID] = "QA scenario \(scenarioID) was not found in this project."
                continue
            }
            guard let targetID = targets[scenarioID] ?? (scenario.targets.count == 1 ? scenario.targets.first?.id : nil) else {
                missing[scenarioID] = "No QA environment selected for scenario \(scenarioID)."
                continue
            }
            do {
                _ = try CockpitQAReviewBuilder.make(scenario: scenario, targetID: targetID, savedLogins: loginRefs)
            } catch {
                missing[scenarioID] = error.localizedDescription
            }
        }
        return missing
    }

    func matchingFeasibility(for reviewed: CockpitPlan, startingAt index: Int, productionConfirmed: Bool) -> CockpitFeasibilityReport? {
        if let report = feasibilityReport, report.startingStep == index {
            if let env = lastFeasibilityEnvironment, lastFeasibilityCheckedAt == report.checkedAt {
                let cuts = execution?.liveCuts ?? CockpitLiveSwitches()
                return CockpitFeasibility.evaluate(
                    plan: reviewed,
                    startingAt: index,
                    environment: env,
                    choices: CockpitOwnerChoices(cuts: cuts, productionConfirmed: productionConfirmed)
                )
            }
            return report
        }
        if let env = lastFeasibilityEnvironment {
            let cuts = execution?.liveCuts ?? CockpitLiveSwitches()
            return CockpitFeasibility.evaluate(
                plan: reviewed,
                startingAt: index,
                environment: env,
                choices: CockpitOwnerChoices(cuts: cuts, productionConfirmed: productionConfirmed)
            )
        }
        return feasibilityReport
    }
}
