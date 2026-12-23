import Foundation
import MarkViewCore
import XCTest
@testable import MarkView

extension CockpitRuntimeIntegrationHostTests {
    /// talk-to-the-supervisor-of-a-paused-cockpit: a run paused on a failed prerequisite when MarkView closed is no window's run any
    /// more. The person's decisions and the change of the remaining plan they accepted reach a new workflow, which goes on from the
    /// failed step with the revised plan and keeps the passed step and every earlier result.
    @MainActor func testAPausedRunNoWindowRunsGoesOnWithTheAcceptedPlan() async throws {
        let runtime = try cockpitRuntimePath()
        let root = try makeCockpitRoot("cockpit-conversation-")
        defer { if AgentProcesses.count == 0 { try? FileManager.default.removeItem(at: root) } }
        let service = CockpitService(root: root, bundled: URL(fileURLWithPath: runtime))
        defer { service.stop() }
        let write = CockpitStep(title: "Write", agent: "Codex", assignment: "Write the app", completionCondition: "Written")
        let host = CockpitStep(title: "Prepare hosting", agent: "Codex", assignment: "Prepare the hosting project", completionCondition: "Prepared",
                               isPrerequisite: true)
        let publish = CockpitStep(title: "Publish", agent: "Codex", assignment: "Publish", completionCondition: "Published")
        let verify = CockpitStep(title: "Verify", agent: "Codex", assignment: "Verify", completionCondition: "Verified")
        let plan = CockpitPlan(goal: "Launch", controls: CockpitControls(), scenarios: [], steps: [write, host, publish, verify],
                               successCriteria: ["Live"], unavailableOutcomes: [], alternatives: [], productionQA: nil)
        var paused = try await pauseOnHosting(root: root, service: service, plan: plan, hosting: host.id)
        // What the conversation leaves in the record before the run goes on: the decision as the person's direct response, and the
        // accepted proposal that publishes in the hosting step.
        let draft = CockpitConversation.Draft(summary: "Publish as part of hosting", steps: [
            .init(from: 2, title: "Prepare hosting and publish", assignment: "Prepare the hosting project in Frankfurt and publish",
                  completionCondition: "Published", isPrerequisite: true),
            .init(from: 4, title: "", assignment: "", completionCondition: "", isPrerequisite: false),
        ])
        let proposal = try XCTUnwrap(CockpitConversation.proposal(draft, for: paused))
        let revised = try XCTUnwrap(CockpitConversation.revisedPlan(proposal, run: paused))
        let revisedApproval = try XCTUnwrap(CockpitApproval(plan: revised, productionConfirmed: false, review: CockpitLaunchReview(startingStep: proposal.from)))
        try recordDecision(on: &paused, root: root)

        let events = CockpitHostEvents()
        let holder = CockpitExecutionHolder()
        let continuing = CockpitExecution(root: root, service: service) { task in
            await events.add(task)
            let heard = await holder.heard("Decision: Region: Frankfurt")
            return CockpitHostReply(result: CockpitHostResult(passed: heard, detail: heard ? "Done" : "No decision heard", build: ""), error: "")
        }
        holder.execution = continuing
        defer { continuing.shutdown(appClosing: false) }
        try await continuing.start(plan: revised, approval: revisedApproval, step: proposal.from, recovering: paused)
        try await cockpitPause(150) { continuing.state?.status != "finished" }
        let finished = try CockpitRunStore.load(paused.id, root: root)
        let ran = await events.tasks.map(\.step.title)
        guard continuing.state?.status == "finished", ran == ["Prepare hosting and publish", "Verify"],
              wentOnWithRevision(finished, hosting: host.id) else {
            throw CockpitFixtureFailure("the paused run did not go on with the accepted plan: status=\(finished.status), ran=\(ran), "
                                        + "steps=\(finished.steps.map(\.status))")
        }
    }

    /// Runs the plan until the hosting step stops for the owner, closes that execution and returns the saved run.
    @MainActor private func pauseOnHosting(root: URL, service: CockpitService, plan: CockpitPlan, hosting: UUID) async throws -> CockpitRun {
        let approval = try XCTUnwrap(CockpitApproval(plan: plan, productionConfirmed: false))
        let first = CockpitExecution(root: root, service: service) { task in
            let passed = task.step.id != hosting.uuidString
            return CockpitHostReply(result: CockpitHostResult(passed: passed, detail: passed ? "Done" : "The owner must choose the region",
                                                              build: "", neededInput: passed ? nil : "Choose the region"), error: "")
        }
        try await first.start(plan: plan, approval: approval, step: 0)
        try await cockpitPause(150) { !(first.state?.status == "paused" && first.record?.steps[1].status == .failed) }
        guard first.record?.steps.map(\.status) == [.passed, .failed, .waiting, .waiting] else {
            throw CockpitFixtureFailure("the prerequisite did not pause the run: \(first.record?.steps.map(\.status) ?? [])")
        }
        first.shutdown()
        let paused = try CockpitRunStore.load(try XCTUnwrap(first.runID), root: root)
        guard paused.status == .paused, CockpitConversation.isOffered(for: paused) else {
            throw CockpitFixtureFailure("the closed run does not wait for the person: status=\(paused.status)")
        }
        return paused
    }

    private func recordDecision(on paused: inout CockpitRun, root: URL) throws {
        var conversation = CockpitConversation()
        conversation.decided = ["Region: Frankfurt"]
        paused.changeConversation { $0.decided = ["Region: Frankfurt"]; $0.delivered = ["Region: Frankfurt"] }
        for note in conversation.decisionNotes(at: Date()) { paused.addNote(note) }
        try CockpitRunStore.save(paused, root: root)
    }

    private func wentOnWithRevision(_ finished: CockpitRun, hosting: UUID) -> Bool {
        let resultsKept = finished.steps[0].detail == "Done" && finished.results.contains(where: { $0.stepID == hosting && !$0.passed })
        return finished.status == .finished && finished.plan.steps.map(\.title) == ["Write", "Prepare hosting and publish", "Verify"]
            && finished.steps.map(\.status) == [.passed, .passed, .passed] && resultsKept
            && finished.conversation?.decided == ["Region: Frankfurt"]
    }
}
