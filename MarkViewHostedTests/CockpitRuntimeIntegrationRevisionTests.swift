import Foundation
import MarkViewCore
import XCTest
@testable import MarkView

extension CockpitRuntimeIntegrationHostTests {
    /// A revision the coordinator never got does not stay pending (BUG-142). macOS had removed the runtime's TLS identity, the replan
    /// request failed, and the revision kept in the run held back every later revision. The run stays paused as it was.
    @MainActor func testAnUndeliveredRevisionIsWithdrawn() async throws {
        let runtime = try cockpitRuntimePath()
        let root = try makeCockpitRoot("cockpit-undelivered-")
        defer { if AgentProcesses.count == 0 { try? FileManager.default.removeItem(at: root) } }
        let service = CockpitService(root: root, bundled: URL(fileURLWithPath: runtime))
        defer { service.stop() }
        let check = CockpitStep(title: "Check access", agent: "Codex", assignment: "Check access", completionCondition: "Access works",
                                isPrerequisite: true)
        let plan = CockpitPlan(goal: "Check", controls: CockpitControls(), scenarios: [], steps: [check], successCriteria: ["Done"],
                               unavailableOutcomes: [], alternatives: [], productionQA: nil)
        let execution = CockpitExecution(root: root, service: service) { _ in
            CockpitHostReply(result: CockpitHostResult(passed: false, detail: "Access denied", build: "", neededInput: "A permission"), error: "")
        }
        defer { execution.shutdown(appClosing: false) }
        try await execution.start(plan: plan, approval: try XCTUnwrap(CockpitApproval(plan: plan, productionConfirmed: false)), step: 0)
        try await cockpitPause(150) { !(execution.state?.status == "paused" && execution.record?.steps[0].status == .failed) }
        guard execution.state?.status == "paused", execution.record?.steps[0].status == .failed else {
            throw CockpitFixtureFailure("the failed prerequisite did not pause the run: \(execution.state?.status ?? "nil")")
        }
        let endpoint = try await service.start()
        for file in [endpoint.tls.ca, endpoint.tls.cert, endpoint.tls.key] { try FileManager.default.removeItem(atPath: file) }
        var revised = plan
        revised.steps[0].assignment = "Check access with the new account"
        var refused: Error?
        do {
            try await execution.replan(revised, approval: try XCTUnwrap(CockpitApproval(plan: revised, productionConfirmed: false)), step: 0)
        } catch {
            refused = error
        }
        let saved = try CockpitRunStore.load(try XCTUnwrap(execution.runID), root: root)
        guard refused != nil, execution.record?.pendingRevision == nil, saved.pendingRevision == nil,
              saved.status == .paused, saved.plan == plan else {
            throw CockpitFixtureFailure("an undelivered revision stayed pending or changed the run: error=\(String(describing: refused)), "
                                        + "pending=\(saved.pendingRevision != nil), status=\(saved.status)")
        }
    }

    /// A change accepted while a step ran, and starting after it, is withdrawn when that step stops for the owner: the failed step is
    /// never skipped by it, the record drops it and marks the accepted proposal withdrawn (cockpit-runs-to-the-end-the-supervisor-decides).
    @MainActor func testALaterRevisionIsWithdrawnWhenTheRunningStepStopsForTheOwner() async throws {
        let runtime = try cockpitRuntimePath()
        let root = try makeCockpitRoot("cockpit-later-revision-")
        defer { if AgentProcesses.count == 0 { try? FileManager.default.removeItem(at: root) } }
        let service = CockpitService(root: root, bundled: URL(fileURLWithPath: runtime))
        defer { service.stop() }
        let build = CockpitStep(title: "Build", agent: "Codex", assignment: "Build", completionCondition: "Built")
        let decide = CockpitStep(title: "Prepare hosting", agent: "Codex", assignment: "Prepare the hosting project", completionCondition: "Prepared",
                                 isPrerequisite: true)
        let publish = CockpitStep(title: "Publish", agent: "Codex", assignment: "Publish", completionCondition: "Published")
        let plan = CockpitPlan(goal: "Launch", controls: CockpitControls(), scenarios: [], steps: [build, decide, publish],
                               successCriteria: ["Live"], unavailableOutcomes: [], alternatives: [], productionQA: nil)
        let latch = CockpitLatch(), events = CockpitHostEvents()
        let execution = CockpitExecution(root: root, service: service, handler: heldDecisionHost(decide.id, latch: latch, events: events))
        defer { execution.shutdown(appClosing: false) }
        try await execution.start(plan: plan, approval: try XCTUnwrap(CockpitApproval(plan: plan, productionConfirmed: false)), step: 0)
        // The host bridge marks the step running before the first poll has read the coordinator's state, which `replan` requires.
        try await cockpitPause(150) { execution.record?.steps[1].status != .running || execution.state?.status != "running" }
        guard execution.record?.steps[1].status == .running, execution.state?.status == "running", let running = execution.record else {
            throw CockpitFixtureFailure("the second step did not start: \(execution.record?.steps.map(\.status) ?? []), "
                                        + "state=\(execution.state?.status ?? "nil")")
        }

        try await acceptPrivacyStep(execution, running: running)
        await latch.release()
        try await cockpitPause(150) { !(execution.state?.status == "paused" && execution.record?.pendingRevision == nil) }
        let saved = try CockpitRunStore.load(try XCTUnwrap(execution.runID), root: root)
        let ran = await events.tasks.map(\.step.title)
        guard execution.state?.status == "paused", wasWithdrawn(saved, plan: plan), ran == ["Build", "Prepare hosting"] else {
            throw CockpitFixtureFailure("the later revision was not withdrawn: status=\(saved.status), steps=\(saved.steps.map(\.status)), ran=\(ran), "
                                        + "pending=\(saved.pendingRevision != nil), withdrawn=\(String(describing: saved.conversation?.messages.last?.proposal?.withdrawn))")
        }
        XCTAssertTrue(CockpitAutopilot.decides(saved), "the stop goes to the supervisor")
    }

    /// Passes every step except `decide`, which waits for the latch and then stops for the owner.
    private func heldDecisionHost(_ decide: UUID, latch: CockpitLatch, events: CockpitHostEvents) -> @Sendable (CockpitHostTask) async -> CockpitHostReply {
        return { task in
            await events.add(task)
            guard task.step.id == decide.uuidString else {
                return CockpitHostReply(result: CockpitHostResult(passed: true, detail: "Done", build: ""), error: "")
            }
            await latch.wait()
            return CockpitHostReply(result: CockpitHostResult(passed: false, detail: "The owner must approve the plan", build: "",
                                                              neededInput: "Approve the paid plan"), error: "")
        }
    }

    /// While step 2 runs: a privacy step before Publish, accepted in the conversation, waits for the step boundary.
    @MainActor private func acceptPrivacyStep(_ execution: CockpitExecution, running: CockpitRun) async throws {
        let draft = CockpitConversation.Draft(summary: "Add the privacy page", steps: [
            .init(from: 0, title: "Privacy page", assignment: "Write the privacy page", completionCondition: "Written", isPrerequisite: false),
            .init(from: 3, title: "", assignment: "", completionCondition: "", isPrerequisite: false)])
        let proposal = try XCTUnwrap(CockpitConversation.proposal(draft, for: running))
        let revised = try XCTUnwrap(CockpitConversation.revisedPlan(proposal, run: running))
        let message = CockpitConversation.Message(at: Date(), author: .supervisor, text: "Added the privacy page.", proposal: proposal)
        await execution.changeConversation { $0.add(message); $0.decide(message.id, accepted: true, at: Date()) }
        try await execution.replan(revised, approval: try XCTUnwrap(CockpitApproval(plan: revised, productionConfirmed: false, review: CockpitLaunchReview(startingStep: proposal.from))),
                                   step: proposal.from)
        try await cockpitPause(50) { execution.state?.pendingFingerprint.isEmpty != false }
        guard execution.record?.pendingRevision != nil, execution.state?.pendingFingerprint.isEmpty == false else {
            throw CockpitFixtureFailure("the change did not wait for the step boundary")
        }
    }

    private func wasWithdrawn(_ saved: CockpitRun, plan: CockpitPlan) -> Bool {
        saved.status == .paused && saved.plan == plan && saved.pendingRevision == nil
            && saved.steps.map(\.status) == [.passed, .failed, .waiting] && saved.conversation?.messages.last?.proposal?.withdrawn == true
    }
}
