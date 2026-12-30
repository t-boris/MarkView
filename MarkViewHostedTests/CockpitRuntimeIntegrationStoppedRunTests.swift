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
        try checkTheRestartOnlyAdded(stopped: stopped, finished: finished, steps: [prepare.id, build.id, verify.id])
    }

    /// BUG-200: the step that was stopped and run again has both of its attempts in the run, and the run's figures are the sum
    /// of all four; the step's own record remembers only when it began the second time.
    private func checkTheRestartOnlyAdded(stopped: CockpitRun, finished: CockpitRun, steps: [UUID]) throws {
        let before = stopped.attempts ?? [], after = finished.attempts ?? []
        let interrupted = try XCTUnwrap(before.last)
        XCTAssertEqual(before.map(\.stepID), [steps[0], steps[1]])
        XCTAssertEqual(after.map(\.stepID), [steps[0], steps[1], steps[1], steps[2]], "every time a step's agent ran is kept")
        XCTAssertEqual(Array(after.prefix(2)), before, "continuing the run changed nothing of what it had spent")
        XCTAssertTrue(after.allSatisfy { $0.endedAt != nil && $0.agent == "Codex" })
        let telemetry = CockpitRunTelemetry.build(run: finished, live: false, now: Date())
        let rebuilt = try XCTUnwrap(telemetry.byStep[steps[1]])
        let spentBefore = interrupted.workedSeconds(until: Date())
        XCTAssertEqual(rebuilt.attempts, 2)
        XCTAssertGreaterThan(spentBefore, 0)
        XCTAssertEqual(rebuilt.durationSeconds, spentBefore + after[2].workedSeconds(until: Date()), accuracy: 0.001)
        XCTAssertEqual(telemetry.totalDurationSeconds, after.reduce(0) { $0 + $1.workedSeconds(until: Date()) }, accuracy: 0.001)
        XCTAssertEqual(telemetry.totalAttempts, 4)
        let window = try XCTUnwrap(finished.steps[1].startedAt)
        XCTAssertGreaterThan(window, try XCTUnwrap(interrupted.endedAt), "the step's record began again; its first attempt is not in it")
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
        // The host ends the interrupted step's attempt itself; reading the run from its file would end it too.
        try await cockpitPause(100) { hanging.record?.attempts?.last?.endedAt == nil }
        guard hanging.record?.attempts?.map({ $0.endedAt != nil }) == [true, true] else {
            throw CockpitFixtureFailure("the stop did not end the attempt of the step it interrupted: \(hanging.record?.attempts?.count ?? 0) attempts")
        }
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
