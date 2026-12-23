import Foundation
import MarkViewCore
import XCTest
@testable import MarkView

extension CockpitRuntimeIntegrationHostTests {
    /// A request the runtime cannot perform says why, in the control tool's words (BUG-142). macOS had removed the runtime's TLS
    /// identity, and every request then failed with a message that did not say so.
    @MainActor func testARuntimeRequestSaysWhyItFailed() async throws {
        let runtime = try cockpitRuntimePath()
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("cockpit-request-" + UUID().uuidString, isDirectory: true)
        let service = CockpitService(root: root, bundled: URL(fileURLWithPath: runtime))
        let removed = root.appendingPathComponent("removed-runtime", isDirectory: true).path
        let tls = CockpitTLSFiles(ca: removed + "/ca.pem", cert: removed + "/identity.pem", key: removed + "/identity-key.pem")
        let request = CockpitTemporalRequest(address: "127.0.0.1:7233", queue: "test", workflowID: "test-" + UUID().uuidString,
                                             action: "state", plan: nil, approval: nil, command: nil, tls: tls)
        do {
            _ = try await service.request(request)
            XCTFail("a request without the runtime's credentials succeeded")
        } catch {
            XCTAssertEqual(error.localizedDescription,
                           "The local cockpit runtime could not perform the request: local Temporal credentials unavailable.")
        }
    }

    /// Steps that run at the same time (cockpit-runs-independent-plan-steps-side-by-side REQ-003, REQ-004, DEC-003), through the packaged
    /// runtime and the app's execution: the members of a group start before either ends, their results are saved in plan order whatever
    /// order they end in, and the run's time grows by the group's wall-clock time, not by the sum of its members.
    @MainActor func testGroupMembersRunTogetherThroughThePackagedRuntime() async throws {
        let runtime = try cockpitRuntimePath()
        let root = try makeCockpitRoot("cockpit-group-")
        defer { if AgentProcesses.count == 0 { try? FileManager.default.removeItem(at: root) } }
        let service = CockpitService(root: root, bundled: URL(fileURLWithPath: runtime))
        let (plan, first, slow, quick, last) = makeGroupPlan()
        XCTAssertEqual(plan.parallelGroups, [1..<3])
        let spans = CockpitStepSpans()
        let slowID = slow.id.uuidString, quickID = quick.id.uuidString
        let execution = CockpitExecution(root: root, service: service) { task in
            await spans.began(task)
            if task.step.id == slowID { try? await Task.sleep(nanoseconds: 2_000_000_000) }
            if task.step.id == quickID { try? await Task.sleep(nanoseconds: 1_200_000_000) }
            await spans.ended(task.step.id)
            return CockpitHostReply(result: CockpitHostResult(passed: true, detail: "Inspected \(task.step.title)", build: ""), error: "")
        }
        defer { execution.shutdown(); service.stop() }
        let approval = try XCTUnwrap(CockpitApproval(plan: plan, productionConfirmed: false))
        try await execution.start(plan: plan, approval: approval, step: 0)
        try await cockpitPause(300) { execution.state?.status != "finished" }
        XCTAssertEqual(execution.state?.status, "finished")
        let runID = try XCTUnwrap(execution.runID)
        let saved = try CockpitRunStore.load(runID, root: root)
        XCTAssertEqual(saved.status, .finished)
        XCTAssertEqual(saved.results.map(\.stepID), [first.id, slow.id, quick.id, last.id], "the group's results are saved in plan order")
        XCTAssertTrue(saved.steps.allSatisfy { $0.status == .passed })

        try await checkMembersOverlapped(spans, members: (slow.id.uuidString, quick.id.uuidString), next: last.id.uuidString,
                                         first: first.id.uuidString)
        let seconds = try XCTUnwrap(saved.activeSeconds)
        XCTAssertGreaterThanOrEqual(seconds, 2.0, "the slow member's time counts")
        XCTAssertLessThan(seconds, 3.0, "the group counts by the clock, not as 2 s + 1.2 s")
    }

    private func makeGroupPlan() -> (CockpitPlan, CockpitStep, CockpitStep, CockpitStep, CockpitStep) {
        func step(_ title: String, group: String? = nil) -> CockpitStep {
            var step = CockpitStep(title: title, agent: "Codex", assignment: "Inspect \(title)", completionCondition: "\(title) inspected")
            step.parallelGroup = group
            return step
        }
        let (first, slow, quick, last) = (step("First"), step("Slow", group: "checks"), step("Quick", group: "checks"), step("Last"))
        var controls = CockpitControls()
        controls.parallelSteps = true
        let plan = CockpitPlan(goal: "Inspect", controls: controls, scenarios: [], steps: [first, slow, quick, last], successCriteria: ["Inspected"],
                               unavailableOutcomes: [], alternatives: [], productionQA: nil)
        return (plan, first, slow, quick, last)
    }

    private func checkMembersOverlapped(_ spans: CockpitStepSpans, members: (slow: String, quick: String), next: String, first: String) async throws {
        let slowID = members.slow, quickID = members.quick
        let began = await spans.begins, ended = await spans.ends, tasks = await spans.tasks
        let slowBegan = try XCTUnwrap(began[slowID]), quickBegan = try XCTUnwrap(began[quickID])
        let slowEnded = try XCTUnwrap(ended[slowID]), quickEnded = try XCTUnwrap(ended[quickID])
        XCTAssertTrue(slowBegan < quickEnded && quickBegan < slowEnded, "both members ran at the same time")
        XCTAssertTrue(quickEnded < slowEnded, "the quick member ended first, yet its result comes second")
        XCTAssertTrue(try XCTUnwrap(began[next]) >= slowEnded, "the next step starts after every member has ended")
        let memberTasks = tasks.filter { $0.step.id == slowID || $0.step.id == quickID }
        XCTAssertEqual(memberTasks.count, 2)
        XCTAssertTrue(memberTasks.allSatisfy { $0.groupMembers == [slowID, quickID] && $0.step.group == "checks" })
        XCTAssertTrue(memberTasks.allSatisfy { $0.priorResults.map(\.stepID) == [first] },
                      "each member receives the results recorded before the group")
    }
}
