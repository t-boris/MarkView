import Foundation
import MarkViewCore
import XCTest
@testable import MarkView

extension CockpitRuntimeIntegrationHostTests {
    /// BUG-130: through the packaged workflow, a failed step that is not a prerequisite is recorded and the next step runs and sees
    /// it; the host's answer never decides it (the workflow tells the host before the step and overwrites the flag after it).
    @MainActor func checkFailedStepGoesOn(_ run: CockpitPackagedRun) async throws {
        let root = run.root, service = run.service
        let discoveryStep = CockpitStep(title: "Discovery QA", agent: "Codex", assignment: "Run QA", completionCondition: "QA passes")
        let fixStep = CockpitStep(title: "Fix what QA found", agent: "Codex", assignment: "Fix", completionCondition: "Fixed")
        let discoveryPlan = CockpitPlan(goal: "Discover and fix", controls: CockpitControls(), scenarios: [], steps: [discoveryStep, fixStep],
                                        successCriteria: ["Done"], unavailableOutcomes: [], alternatives: [], productionQA: nil)
        let discoveryEvents = CockpitHostEvents()
        let discovery = CockpitExecution(root: root, service: service, handler: discoveryHost(discoveryEvents, discovery: discoveryStep.id))
        try await discovery.start(plan: discoveryPlan, approval: try XCTUnwrap(CockpitApproval(plan: discoveryPlan, productionConfirmed: false)), step: 0)
        try await cockpitPause(150) { !(discovery.state?.status == "finished" || discovery.state?.status == "paused") }
        let discoveryTasks = await discoveryEvents.tasks
        let discoveryRun = try CockpitRunStore.load(try XCTUnwrap(discovery.runID), root: root)
        guard discovery.state?.status == "finished", sawEarlierFailure(discoveryTasks),
              recordedFailureAndWentOn(discoveryRun) else {
            throw CockpitFixtureFailure("a failed regular step did not let the run go on: status=\(discovery.state?.status ?? "nil"), tasks=\(discoveryTasks.count)")
        }
    }

    private func discoveryHost(_ discoveryEvents: CockpitHostEvents, discovery step: UUID) -> @Sendable (CockpitHostTask) async -> CockpitHostReply {
        return { task in
            await discoveryEvents.add(task)
            if task.step.id == step.uuidString {
                return CockpitHostReply(result: CockpitHostResult(passed: false, detail: "QA scenario, run r1: Main line: blocked", build: "",
                                                                 progress: CockpitProgress(passNumber: 1, activity: "QA finished", scenarioCoverage: [], bugs: ["BUG-717"],
                                                                                           fixes: [], latestChange: "", blockers: [], buildLogPath: nil), neededInput: "QA did not pass."), error: "")
            }
            return CockpitHostReply(result: CockpitHostResult(passed: true, detail: "Fixed", build: "d1"), error: "")
        }
    }

    /// Both steps ran with the flag set, and the second one received the first one's failure.
    private func sawEarlierFailure(_ tasks: [CockpitHostTask]) -> Bool {
        guard tasks.count == 2 else { return false }
        let prior = tasks[1].priorResults.last?.result
        return tasks.allSatisfy { $0.continuesAfterFailure == true }
            && prior?.passed == false && prior?.continuedAfterFailure == true && prior?.progress?.bugs == ["BUG-717"]
    }

    private func recordedFailureAndWentOn(_ run: CockpitRun) -> Bool {
        run.status == .finished && run.steps.map(\.status) == [.failed, .passed]
            && run.results.first?.continuedAfterFailure == true && run.failedStepTitles == ["Step 1: Discovery QA"]
    }
}
