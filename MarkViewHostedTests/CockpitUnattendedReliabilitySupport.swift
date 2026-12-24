import Foundation
import MarkViewCore
import XCTest
@testable import MarkView

/// What a fixture step says beyond its title; anything left out is derived from the title.
struct StepDetail {
    var agent = "Codex"
    var assignment: String?
    var condition: String?
    var prerequisites: [CockpitStepPrerequisite]?
}

/// What the planner discloses it could not include, with what it offers instead.
struct PlanDisclosures {
    var unavailable: [String] = []
    var alternatives: [String] = []
}

extension CockpitUnattendedReliabilityHostTests {
    func env(ghAuthenticated: Bool? = true) -> CockpitFeasibilityEnvironment {
        CockpitFeasibilityEnvironment(
            workspacePath: "/tmp/project",
            isGitRepository: true,
            availableAgents: ["Codex", "Claude Code"],
            agentFullAccessArgs: ["Codex": ["--dangerously-bypass-approvals-and-sandbox"], "Claude Code": ["--dangerously-skip-permissions"]],
            ghAuthenticated: ghAuthenticated,
            deploymentEnvironments: [],
            missingQAEvidenceSources: [:]
        )
    }

    func step(
        _ title: String,
        prerequisite: Bool = false,
        kind: CockpitStepKind? = nil,
        recovery: CockpitStepRecovery? = nil,
        detail: StepDetail = StepDetail()
    ) -> CockpitStep {
        CockpitStep(
            title: title,
            agent: detail.agent,
            assignment: detail.assignment ?? "Perform \(title)",
            completionCondition: detail.condition ?? "\(title) verified",
            isPrerequisite: prerequisite,
            kind: kind,
            recovery: recovery,
            prerequisites: detail.prerequisites
        )
    }

    func makePlan(
        steps: [CockpitStep],
        controls: CockpitControls = CockpitControls(),
        criteria: [String] = ["All checks pass"],
        disclosed: PlanDisclosures = PlanDisclosures(),
        feature: CockpitFeatureContext? = nil
    ) -> CockpitPlan {
        var plan = CockpitPlan(
            goal: "Ship feature unattended",
            controls: controls,
            scenarios: [],
            steps: steps,
            successCriteria: criteria,
            unavailableOutcomes: disclosed.unavailable,
            alternatives: disclosed.alternatives,
            productionQA: nil
        )
        plan.feature = feature
        return plan
    }
}
