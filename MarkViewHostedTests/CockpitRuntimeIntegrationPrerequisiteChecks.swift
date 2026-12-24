import Foundation
import MarkViewCore
import XCTest
@testable import MarkView

/// Through the packaged runtime: a prerequisite that stays blocked, and the person's decisions that unblock it.
extension CockpitRuntimeIntegrationHostTests {
    /// BUG-128: bounded prerequisite recovery runs automatically, pauses with neededInput if the blocker persists,
    /// refuses a same-run revision that skips the failed prerequisite, and succeeds after the person responds and retries.
    @MainActor func checkPrerequisiteRecovery(_ run: CockpitPackagedRun) async throws {
        let fixture = try makePrerequisiteFixture()
        let events = CockpitHostEvents()
        let execution = try await startBlockedPrerequisiteRun(run, fixture, events: events)
        try await checkBypassIsRefused(execution, fixture)
        try await checkRetryWithDecisions(run, fixture, running: (execution, events))
    }

    private func makePrerequisiteFixture() throws -> CockpitPrerequisiteFixture {
        let prereqStep = CockpitStep(title: "Check chat", agent: "Codex", assignment: "Send test message", completionCondition: "AI replies",
                                     isPrerequisite: true, recovery: CockpitStepRecovery(assignment: "Attempt automatic sign-in", maxAttempts: 1))
        let dependentStep = CockpitStep(title: "Run QA", agent: "Codex", assignment: "Run QA", completionCondition: "Done")
        let prereqPlan = CockpitPlan(goal: "Verify chat", controls: CockpitControls(), scenarios: [], steps: [prereqStep, dependentStep],
                                     successCriteria: ["Done"], unavailableOutcomes: [], alternatives: [], productionQA: nil)
        let prereqApproval = try XCTUnwrap(CockpitApproval(plan: prereqPlan, productionConfirmed: false))
        return CockpitPrerequisiteFixture(prereqStep: prereqStep, dependentStep: dependentStep, plan: prereqPlan, approval: prereqApproval)
    }

    @MainActor private func startBlockedPrerequisiteRun(_ run: CockpitPackagedRun, _ fixture: CockpitPrerequisiteFixture,
                                                       events prereqEvents: CockpitHostEvents) async throws -> CockpitExecution {
        let root = run.root, service = run.service
        let prereqStep = fixture.prereqStep, prereqPlan = fixture.plan, prereqApproval = fixture.approval
        let prereqHolder = CockpitExecutionHolder()
        let prereqExec = CockpitExecution(root: root, service: service) { task in
            await prereqEvents.add(task)
            if task.recoveryAttempt != nil {
                return CockpitHostReply(result: CockpitHostResult(passed: true, detail: "Tried automatic sign-in", build: ""), error: "")
            }
            if task.step.id == prereqStep.id.uuidString {
                let hasResponse = await prereqHolder.hasStepResponse
                if !hasResponse {
                    return CockpitHostReply(result: CockpitHostResult(passed: false, detail: "Sign-in still required", build: "", neededInput: "Supply a prod test account"), error: "")
                }
            }
            return CockpitHostReply(result: CockpitHostResult(passed: true, detail: "Passed", build: "p1"), error: "")
        }
        prereqHolder.execution = prereqExec
        try await prereqExec.start(plan: prereqPlan, approval: prereqApproval, step: 0)
        try await cockpitPause(150) { !(prereqExec.state?.status == "paused" && prereqExec.record?.steps[0].status == .failed) }
        let tasksBeforeRetry = await prereqEvents.tasks
        guard prereqExec.state?.status == "paused",
              prereqExec.record?.failedStepNeededInput == "Supply a prod test account",
              triedRecoveryOnce(tasksBeforeRetry, step: prereqStep.id) else {
            throw CockpitFixtureFailure("bounded prerequisite recovery did not attempt recovery once, re-check, and pause with neededInput: count=\(tasksBeforeRetry.count), status=\(prereqExec.state?.status ?? "nil")")
        }
        return prereqExec
    }

    /// The step, one recovery attempt, and the step again.
    private func triedRecoveryOnce(_ tasks: [CockpitHostTask], step: UUID) -> Bool {
        guard tasks.count == 3 else { return false }
        let isPlainStep = { (task: CockpitHostTask) in task.step.id == step.uuidString && task.recoveryAttempt == nil }
        return isPlainStep(tasks[0]) && tasks[1].recoveryAttempt == 1 && isPlainStep(tasks[2])
    }

    @MainActor private func checkBypassIsRefused(_ prereqExec: CockpitExecution, _ fixture: CockpitPrerequisiteFixture) async throws {
        let prereqPlan = fixture.plan
        var bypassCandidate = prereqPlan; bypassCandidate.steps[0].assignment = "Revised check"
        let bypassCandidateApproval = try XCTUnwrap(CockpitApproval(plan: bypassCandidate, productionConfirmed: false))
        var refusedBypass = false
        do {
            try await prereqExec.replan(bypassCandidate, approval: bypassCandidateApproval, step: 1)
        } catch CockpitExecution.Failure.prerequisiteRequired {
            refusedBypass = true
        }
        guard refusedBypass else { throw CockpitFixtureFailure("replan allowed bypassing an unpassed failed prerequisite") }
    }

    @MainActor private func checkRetryWithDecisions(_ run: CockpitPackagedRun, _ fixture: CockpitPrerequisiteFixture,
                                                  running: (execution: CockpitExecution, events: CockpitHostEvents)) async throws {
        let root = run.root, prereqStep = fixture.prereqStep, dependentStep = fixture.dependentStep
        let prereqExec = running.execution, prereqEvents = running.events
        // The decisions of the conversation with the supervisor reach the retried step as the person's direct responses.
        var conversation = CockpitConversation()
        conversation.decided = ["Use disposable prod account"]
        let decided = conversation.decided
        await prereqExec.changeConversation({ $0.decided = decided; $0.delivered = decided }, responses: conversation.decisionNotes(at: Date()))
        try await prereqExec.control("retry")
        try await cockpitPause(150) { prereqExec.state?.status != "finished" }
        let finalPrereqTasks = await prereqEvents.tasks
        let savedPrereqRun = try CockpitRunStore.load(try XCTUnwrap(prereqExec.runID), root: root)
        guard prereqExec.state?.status == "finished",
              ran(finalPrereqTasks, after: 3, [prereqStep.id, dependentStep.id]),
              heardDecision(savedPrereqRun), savedPrereqRun.conversation?.delivered == decided else {
            throw CockpitFixtureFailure("a retry with the decisions did not unblock prerequisite and run dependent step: status=\(prereqExec.state?.status ?? "nil"), tasks=\(finalPrereqTasks.count)")
        }
    }

    /// Whether the tasks after the first `count` are exactly these steps, in this order.
    private func ran(_ tasks: [CockpitHostTask], after count: Int, _ steps: [UUID]) -> Bool {
        tasks.count == count + steps.count && tasks.dropFirst(count).map(\.step.id) == steps.map(\.uuidString)
    }

    private func heardDecision(_ run: CockpitRun) -> Bool {
        run.notes?.contains(where: { $0.kind == .stepResponse && $0.text == "Decision: Use disposable prod account" }) == true
    }
}
