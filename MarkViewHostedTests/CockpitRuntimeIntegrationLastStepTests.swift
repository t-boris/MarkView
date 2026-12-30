import Foundation
import MarkViewCore
import XCTest
@testable import MarkView

extension CockpitRuntimeIntegrationHostTests {
    /// Through the packaged runtime: a run that waits on its failed last step ends as finished when that step is left to the owner,
    /// in the workflow and in the saved record, and the step is not run again (BUG-196).
    @MainActor func testARunLeftAtItsLastStepEndsAsFinished() async throws {
        let runtime = try cockpitRuntimePath()
        let root = try makeCockpitRoot("cockpit-last-step-")
        defer { if AgentProcesses.count == 0 { try? FileManager.default.removeItem(at: root) } }
        let service = CockpitService(root: root, bundled: URL(fileURLWithPath: runtime))
        defer { service.stop() }
        let work = CockpitStep(title: "Work", agent: "Codex", assignment: "Do the work", completionCondition: "Done")
        let verify = CockpitStep(title: "Final verification", agent: "Codex", assignment: "Check every criterion",
                                 completionCondition: "Every criterion is met", isPrerequisite: true)
        let plan = CockpitPlan(goal: "Deliver", controls: CockpitControls(), scenarios: [], steps: [work, verify],
                               successCriteria: ["The owner confirmed the delivery"], unavailableOutcomes: [], alternatives: [], productionQA: nil)
        let approval = try XCTUnwrap(CockpitApproval(plan: plan, productionConfirmed: false))
        let events = CockpitHostEvents()
        let execution = CockpitExecution(root: root, service: service) { task in
            await events.add(task)
            guard task.step.id == verify.id.uuidString else {
                return CockpitHostReply(result: CockpitHostResult(passed: true, detail: "Done", build: "b1"), error: "")
            }
            return CockpitHostReply(result: CockpitHostResult(passed: false, detail: "One criterion needs the owner's confirmation", build: "",
                                                              neededInput: "Confirm the delivery", pauseForOwner: true), error: "")
        }
        defer { execution.shutdown(appClosing: false) }
        try await execution.start(plan: plan, approval: approval, step: 0)
        try await cockpitPause(150) { !(execution.state?.status == "paused" && execution.record?.stoppedOnLastStep == true) }
        guard let waiting = execution.record, waiting.stoppedOnLastStep else {
            throw CockpitFixtureFailure("the run did not wait on its failed last step: status=\(execution.state?.status ?? "none"), "
                                        + "steps=\(execution.record?.steps.map(\.status) ?? [])")
        }

        let left = CockpitAutopilot.parking([], run: waiting, stepID: verify.id, mustPark: false, finishes: true)
        await execution.changeConversation { $0.waiting = left }
        try await execution.control("finish")
        try await cockpitPause(300) { execution.isActive }
        let saved = try CockpitRunStore.load(try XCTUnwrap(execution.runID), root: root)
        let ran = await events.tasks.filter { $0.recoveryAttempt == nil }.map(\.step.id)
        guard !execution.isActive, execution.state?.status == "finished", saved.status == .finished, saved.currentIndex == nil,
              saved.steps.map(\.status) == [.passed, .failed], ran == [work.id.uuidString, verify.id.uuidString],
              saved.conversation?.waiting?.map(\.step?.id) == [verify.id],
              CockpitRunPhase(run: saved, coordinator: nil) == .finishedWaiting else {
            throw CockpitFixtureFailure("the run left at its last step did not end as finished: active=\(execution.isActive), "
                                        + "workflow=\(execution.state?.status ?? "none"), status=\(saved.status), steps=\(saved.steps.map(\.status)), "
                                        + "ran=\(ran.count) steps, phase=\(CockpitRunPhase(run: saved, coordinator: nil))")
        }
    }
}
