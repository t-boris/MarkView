import Foundation
import MarkViewCore
import XCTest
@testable import MarkView

/// Comprehensive verification suite for feature
/// `deployments-verify-which-release-is-actually-serving-an` (REQ-001 ACs #1–#24, DEC-001..DEC-003).
@MainActor
final class DeploymentVerificationHostTests: XCTestCase {
    // MARK: - Helpers

    func tempFolder(_ prefix: String) throws -> URL {
        let dir = FileManager.default.temporaryDirectory
            .appendingPathComponent("\(prefix)-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir
    }

    func date(_ iso: String) -> Date {
        GitHubDeploymentResolver.parseISO8601(iso) ?? Date(timeIntervalSince1970: 0)
    }

    nonisolated static func probeStdout(checks: [(id: String, status: String, detail: String)]) -> String {
        var lines = [
            "@@MV|os|Linux",
            "@@MV|host|staging-1",
            "@@MV|kernel|6.8.0",
            "@@MV|uptime|3600",
            "@@MV|cpus|4",
            "@@MV|load|0.20 0.15 0.10",
            "@@MV|memtotal|8388608",
            "@@MV|memavail|4194304",
        ]
        for item in checks {
            lines.append("@@MV|check|\(item.id)|\(item.status)|\(item.detail)")
        }
        return lines.joined(separator: "\n") + "\n"
    }

    func managedPlan(targetEnvironment: String = "staging", deployMode: DoneMode = .require) -> CockpitPlan {
        var checklist = DefinitionOfDone(items: DefinitionOfDone.builtIn)
        for index in checklist.items.indices where checklist.items[index].id == "deploy" {
            checklist.items[index].mode = deployMode
        }
        let context = CockpitFeatureContext(
            slug: "sample-release",
            title: "Sample Release",
            folder: "docs/features/sample-release",
            branch: "feat/sample-release",
            done: checklist,
            mandatory: ["pr", "ci", "merge"]
        )
        let workStep = CockpitStep(title: "Implement", agent: "Codex", assignment: "Implement", completionCondition: "Implemented")
        let composed = CockpitManagedRun.compose(
            work: [workStep],
            criteria: ["Feature works"],
            feature: context,
            agents: CockpitManagedAgents(implementer: "Codex", reviewer: "Claude Code", delegation: ["Codex"])
        )
        var controls = CockpitControls()
        controls.deployment = targetEnvironment
        var plan = CockpitPlan(
            goal: "Deliver release",
            controls: controls,
            scenarios: [],
            steps: composed.steps,
            successCriteria: composed.criteria,
            unavailableOutcomes: [],
            alternatives: [],
            productionQA: nil
        )
        plan.feature = context
        return plan
    }
}
