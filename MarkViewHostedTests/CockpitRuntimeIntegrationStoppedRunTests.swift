import Foundation
import MarkViewCore
import XCTest
@testable import MarkView

extension CockpitRuntimeIntegrationHostTests {
    /// Stop interrupts the step that was running, and the stopped run goes on from that step with the steps that passed kept (BUG-143).
    /// The step's agent hangs until the stop cancels it, as the pickup-sim agent stayed silent for 72 minutes.
    @MainActor func testAStoppedRunContinuesFromTheStepItStoppedOn() async throws {
        let runtime = try cockpitRuntimePath()
        let root = try makeCockpitRoot("cockpit-stopped-")
        defer { if AgentProcesses.count == 0 { try? FileManager.default.removeItem(at: root) } }
        let service = CockpitService(root: root, bundled: URL(fileURLWithPath: runtime))
        defer { service.stop() }
        let prepare = CockpitStep(title: "Prepare", agent: "Codex", assignment: "Prepare", completionCondition: "Prepared")
        let build = CockpitStep(title: "Build", agent: "Codex", assignment: "Build", completionCondition: "Built")
        let verify = CockpitStep(title: "Verify", agent: "Codex", assignment: "Verify", completionCondition: "Verified")
        let plan = CockpitPlan(goal: "Deliver", controls: CockpitControls(), scenarios: [], steps: [prepare, build, verify],
                               successCriteria: ["Done"], unavailableOutcomes: [], alternatives: [], productionQA: nil)
        let approval = try XCTUnwrap(CockpitApproval(plan: plan, productionConfirmed: false))
        let hanging = hangingExecution(root: root, service: service, hangingOn: build.id)
        defer { hanging.shutdown(appClosing: false) }
        let stopped = try await stopHangingRun(hanging, plan: plan, root: root)
        let events = CockpitHostEvents()
        let continuing = CockpitExecution(root: root, service: service) { task in
            await events.add(task)
            return CockpitHostReply(result: CockpitHostResult(passed: true, detail: "Done", build: ""), error: "")
        }
        defer { continuing.shutdown(appClosing: false) }
        try await continuing.start(plan: plan, approval: approval, step: 1, recovering: stopped)
        try await cockpitPause(150) { continuing.state?.status != "finished" }
        let finished = try CockpitRunStore.load(stopped.id, root: root)
        let ran = await events.tasks.map(\.step.id)
        guard continuing.state?.status == "finished", finished.status == .finished, ran == [build.id.uuidString, verify.id.uuidString],
              keptPassedAndInterrupted(finished, interrupted: build.id) else {
            throw CockpitFixtureFailure("the stopped run did not go on from its interrupted step: status=\(finished.status), "
                                        + "ran=\(ran.count) steps, steps=\(finished.steps.map(\.status))")
        }
    }

    private func keptPassedAndInterrupted(_ finished: CockpitRun, interrupted: UUID) -> Bool {
        finished.steps.map(\.status) == [.passed, .passed, .passed]
            && finished.results.contains(where: { $0.stepID == interrupted && $0.interrupted == true })
    }

    /// An execution whose agent hangs on `build` until the step is cancelled.
    @MainActor private func hangingExecution(root: URL, service: CockpitService, hangingOn build: UUID) -> CockpitExecution {
        return CockpitExecution(root: root, service: service) { task in
            if task.step.id == build.uuidString {
                try? await Task.sleep(nanoseconds: 300_000_000_000)
                return CockpitHostReply(result: CockpitHostResult(passed: false, detail: "", build: ""), error: "The step was cancelled.")
            }
            return CockpitHostReply(result: CockpitHostResult(passed: true, detail: "Done", build: ""), error: "")
        }
    }

    /// Runs the plan until the second step hangs, stops it and returns the run as it was saved.
    @MainActor private func stopHangingRun(_ hanging: CockpitExecution, plan: CockpitPlan, root: URL) async throws -> CockpitRun {
        let approval = try XCTUnwrap(CockpitApproval(plan: plan, productionConfirmed: false))
        try await hanging.start(plan: plan, approval: approval, step: 0)
        try await cockpitPause(150) { hanging.record?.steps[1].status != .running }
        guard hanging.record?.steps[1].status == .running else { throw CockpitFixtureFailure("the second step did not start") }
        try await hanging.control("stop")
        try await cockpitPause(300) { hanging.isActive }
        let stopped = try CockpitRunStore.load(try XCTUnwrap(hanging.runID), root: root)
        // The live record is what the run screen shows; the saved one is what a later launch continues.
        guard !hanging.isActive, hanging.record?.steps.map(\.status) == [.passed, .interrupted, .waiting],
              interruptedAsSaved(stopped) else {
            throw CockpitFixtureFailure("a stop did not interrupt the running step: active=\(hanging.isActive), status=\(stopped.status), "
                                        + "steps=\(stopped.steps.map(\.status))")
        }
        return stopped
    }

    private func interruptedAsSaved(_ stopped: CockpitRun) -> Bool {
        stopped.status == .stopped && stopped.steps.map(\.status) == [.passed, .interrupted, .waiting]
            && CockpitRunPhase(run: stopped, coordinator: nil) == .interrupted
    }
}
