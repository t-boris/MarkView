import Foundation
import MarkViewCore
import XCTest
@testable import MarkView

/// The managed implementation run: an Ask me step, its approval, and a continuation of a stopped run.
extension CockpitRuntimeIntegrationHostTests {
    /// A managed implementation run (agent-aware-implementation-runs): an Ask me step waits for the person's answer and runs again on
    /// Retry; a continuation of the same run keeps its passed steps and runs only from the step evidence selected.
    @MainActor func checkAskFirstAndContinuation(_ run: CockpitPackagedRun) async throws {
        let managed = try makeManagedFixture()
        try await checkAskFirstStep(run, managed)
        let pausedRun = try await stopOnFailedMergeStep(run, managed)
        try await checkContinuation(run, managed, from: pausedRun)
    }

    private func makeManagedFixture() throws -> CockpitManagedFixture {
        let feature = CockpitFeatureContext(slug: "fixture", title: "Fixture", folder: "docs/features/fixture", branch: "feat/fixture",
                                            done: DefinitionOfDone(items: []), mandatory: ["merge"])
        let workStep = CockpitStep(title: "Work", agent: "Codex", assignment: "Work", completionCondition: "Done", isPrerequisite: true, kind: .work)
        let mergeStep = CockpitStep(title: "Merge", agent: "Codex", assignment: "Merge", completionCondition: "Merged", isPrerequisite: true,
                                    kind: .merge, doneItem: "merge", asksFirst: true)
        var managedPlan = CockpitPlan(goal: "Implement", controls: CockpitControls(), scenarios: [], steps: [workStep, mergeStep],
                                      successCriteria: ["Done"], unavailableOutcomes: [], alternatives: [], productionQA: nil)
        managedPlan.feature = feature
        let managedApproval = try XCTUnwrap(CockpitApproval(plan: managedPlan, productionConfirmed: false))
        return CockpitManagedFixture(plan: managedPlan, approval: managedApproval, workStep: workStep, mergeStep: mergeStep)
    }

    @MainActor private func checkAskFirstStep(_ run: CockpitPackagedRun, _ fixture: CockpitManagedFixture) async throws {
        let root = run.root, service = run.service, managedPlan = fixture.plan, managedApproval = fixture.approval
        let mergeStep = fixture.mergeStep
        let holder = CockpitExecutionHolder()
        let managedEvents = CockpitHostEvents()
        let managed = CockpitExecution(root: root, service: service) { task in
            await managedEvents.add(task)
            if task.step.id == mergeStep.id.uuidString {
                let approved = await holder.approved(mergeStep.id)
                if !approved { return CockpitHostReply(result: CockpitHostResult(passed: false, detail: "Waiting for your approval: Merge.", build: ""), error: "") }
            }
            return CockpitHostReply(result: CockpitHostResult(passed: true, detail: "Done", build: "m1"), error: "")
        }
        holder.execution = managed
        try await managed.start(plan: managedPlan, approval: managedApproval, step: 0)
        try checkTheRunCountsForItsFeature(managed, root: root)
        try await cockpitPause(150) { !(managed.state?.status == "paused" && managed.record?.steps[1].status == .failed) }
        guard managed.state?.status == "paused", managed.record?.steps[1].status == .failed, await managedEvents.tasks.count == 2 else {
            throw CockpitFixtureFailure("an Ask me step did not wait for the person")
        }
        await managed.updateManaged({ $0.decide(mergeStep.id, approved: true) }, event: "You approved Merge.")
        try await managed.control("retry")
        try await cockpitPause(150) { managed.state?.status != "finished" }
        guard managed.state?.status == "finished", await managedEvents.tasks.count == 3,
              approvalIsRecorded(managed, mergeStep: mergeStep.id) else {
            throw CockpitFixtureFailure("the person's approval did not let the Ask me step run: status \(managed.state?.status ?? "none")")
        }
    }

    /// What a run made for a feature uses is the feature's in the usage ledger, from the run's start on.
    @MainActor private func checkTheRunCountsForItsFeature(_ managed: CockpitExecution, root: URL) throws {
        guard let run = managed.runID else { throw CockpitFixtureFailure("the managed run has no id after its start") }
        let ledger = AssistantUsage.ledger, project = AssistantUsage.project(root)
        try ledger.addNow([UsageEntry(key: "managed-step-" + run.uuidString, started: Date(), seconds: 1, project: project,
                                      operation: SessionLogFold.operation, work: .coding, task: .cockpit(run: run.uuidString, step: "s"),
                                      assistant: "codex", model: "m", tokens: UsageTokens(input: 10, output: 1), source: .cockpit,
                                      session: "managed-" + run.uuidString)])
        let tasks = ledger.groups(UsageFilter(matching: [.project: project, .session: "managed-" + run.uuidString]), by: .task).map(\.key)
        guard tasks == ["feature:fixture"] else {
            throw CockpitFixtureFailure("the managed run's work is not counted for its feature: \(tasks)")
        }
    }

    @MainActor private func stopOnFailedMergeStep(_ run: CockpitPackagedRun, _ fixture: CockpitManagedFixture) async throws -> CockpitRun {
        let root = run.root, service = run.service, managedPlan = fixture.plan, managedApproval = fixture.approval
        let workStep = fixture.workStep
        let pausedEvents = CockpitHostEvents()
        let pausing = CockpitExecution(root: root, service: service) { task in
            await pausedEvents.add(task)
            let passed = task.step.id == workStep.id.uuidString
            return CockpitHostReply(result: CockpitHostResult(passed: passed, detail: passed ? "Done" : "Blocked", build: ""), error: "")
        }
        try await pausing.start(plan: managedPlan, approval: managedApproval, step: 0)
        try await cockpitPause(150) { pausing.state?.status != "paused" }
        try await pausing.control("stop")
        try await cockpitPause(150) { pausing.isActive }
        let pausedRun = try CockpitRunStore.load(try XCTUnwrap(pausing.runID), root: root)
        guard pausedRun.status == .stopped, pausedRun.steps[0].status == .passed, pausedRun.steps[1].status == .failed else {
            throw CockpitFixtureFailure("the managed run did not stop on its failed step")
        }
        return pausedRun
    }

    @MainActor private func checkContinuation(_ run: CockpitPackagedRun, _ fixture: CockpitManagedFixture, from pausedRun: CockpitRun) async throws {
        let root = run.root, service = run.service, managedPlan = fixture.plan, managedApproval = fixture.approval
        let mergeStep = fixture.mergeStep
        let continuedEvents = CockpitHostEvents()
        let continuing = CockpitExecution(root: root, service: service) { task in
            await continuedEvents.add(task)
            return CockpitHostReply(result: CockpitHostResult(passed: true, detail: "Merged", build: ""), error: "")
        }
        try await continuing.start(plan: managedPlan, approval: managedApproval, step: 1, recovering: pausedRun)
        try await cockpitPause(150) { continuing.state?.status != "finished" }
        let continuedRun = try CockpitRunStore.load(pausedRun.id, root: root)
        guard continuing.state?.status == "finished", await continuedEvents.tasks.map(\.step.id) == [mergeStep.id.uuidString],
              bothStepsPassed(continuedRun) else {
            throw CockpitFixtureFailure("a managed continuation did not keep its passed step and run only from the selected one")
        }
    }

    @MainActor private func approvalIsRecorded(_ managed: CockpitExecution, mergeStep: UUID) -> Bool {
        managed.record?.managed?.decision(for: mergeStep)?.approved == true
            && managed.record?.events?.contains(where: { $0.kind == .managed && $0.text == "You approved Merge." }) == true
    }

    private func bothStepsPassed(_ run: CockpitRun) -> Bool {
        run.steps[0].status == .passed && run.steps[1].status == .passed && run.status == .finished
    }
}
