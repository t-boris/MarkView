import Foundation
import MarkViewCore
import XCTest
@testable import MarkView

extension CockpitRuntimeIntegrationHostTests {
    @MainActor func checkApprovedStep(_ run: CockpitPackagedRun, events: CockpitHostEvents) async throws {
        let service = run.service, plan = run.plan, step = run.step
        let id = "test-" + UUID().uuidString
        func request(_ action: String, approval: CockpitTemporalApproval? = nil) -> CockpitTemporalRequest {
            CockpitTemporalRequest(address: run.endpoint.address, queue: run.queue, workflowID: id, action: action, plan: action == "start" ? plan : nil,
                                   approval: approval, command: nil, tls: run.endpoint.tls)
        }
        _ = try await service.request(request("start"))
        try await Task.sleep(nanoseconds: 1_000_000_000)
        guard await events.tasks.isEmpty else { throw CockpitFixtureFailure("agent was called before approval") }
        _ = try await service.request(request("approve", approval: CockpitTemporalApproval(fingerprint: plan.fingerprint, step: 0)))
        let final = try await finishedState(run.service) { request("state") }
        guard final?.results.first?.stepID == step.id.uuidString, await events.tasks.count == 1 else { throw CockpitFixtureFailure("workflow did not execute one host task") }
        let received = await events.tasks[0]
        guard received.planFingerprint == plan.fingerprint, received.goal == "Review", received.controls == plan.controls else { throw CockpitFixtureFailure("host did not receive approved context") }
    }

    @MainActor func checkPauseCancelsStep(_ run: CockpitPackagedRun, events: CockpitHostEvents) async throws {
        let service = run.service, endpoint = run.endpoint, queue = run.queue
        let interruptedStep = CockpitStep(title: "Interrupt", agent: "Codex", assignment: "Wait", completionCondition: "Done", qaScenarioID: "scenario-1")
        let interruptedPlan = try CockpitTemporalPlan(CockpitPlan(goal: "Interrupt", controls: CockpitControls(), scenarios: [], steps: [interruptedStep], successCriteria: ["Done"], unavailableOutcomes: [], alternatives: [], productionQA: nil))
        let interruptedID = "test-" + UUID().uuidString
        func interruptedRequest(_ action: String, command: String? = nil) -> CockpitTemporalRequest {
            CockpitTemporalRequest(address: endpoint.address, queue: queue, workflowID: interruptedID, action: action,
                plan: action == "start" ? interruptedPlan : nil,
                approval: action == "approve" ? CockpitTemporalApproval(fingerprint: interruptedPlan.fingerprint, step: 0) : nil,
                command: command, tls: endpoint.tls)
        }
        _ = try await service.request(interruptedRequest("start"))
        _ = try await service.request(interruptedRequest("approve"))
        try await cockpitPause(60) { await events.tasks.count < 2 }
        guard await events.tasks.count == 2 else { throw CockpitFixtureFailure("interruptible step did not start") }
        guard await events.tasks[1].step.qaScenarioID == "scenario-1" else { throw CockpitFixtureFailure("the selected QA scenario did not reach the host") }
        _ = try await service.request(interruptedRequest("control", command: "pause"))
        try await cockpitPause(150) { await events.cancellations == 0 }
        guard await events.cancellations == 1 else { throw CockpitFixtureFailure("pausing did not cancel the active host task") }
        _ = try await service.request(interruptedRequest("control", command: "stop"))
    }

    @MainActor func checkExecutionHistory(_ run: CockpitPackagedRun) async throws -> CockpitApproval {
        let root = run.root, service = run.service, original = run.original
        let executionEvents = CockpitHostEvents()
        let execution = CockpitExecution(root: root, service: service) { task in
            await executionEvents.add(task)
            let progress = CockpitProgress(passNumber: 2, activity: "Checking", scenarioCoverage: ["s"], bugs: ["BUG-1"], fixes: [], latestChange: "Updated", blockers: [], buildLogPath: "build/log.txt", criteriaResults: [CockpitCriterionResult(criterion: "Done", met: true, evidence: "Verified")])
            return CockpitHostReply(result: CockpitHostResult(passed: true, detail: "Done", build: "build-2", progress: progress), error: "")
        }
        guard let approval = CockpitApproval(plan: original, productionConfirmed: false) else { throw CockpitFixtureFailure("valid approval rejected") }
        try await execution.start(plan: original, approval: approval, step: 0)
        try await cockpitPause(150) { execution.state?.status != "finished" }
        guard execution.state?.status == "finished", await executionEvents.tasks.count == 1 else { throw CockpitFixtureFailure("execution coordinator did not complete the approved step") }
        let saved = try CockpitRunStore.loadAll(root: root)
        guard saved.count == 1, saved[0].status == .finished, saved[0].results.first?.build == "build-2",
              saved[0].results.first?.progress?.passNumber == 2, saved[0].results.first?.progress?.bugs == ["BUG-1"],
              CockpitOutcome.evaluate(criteria: ["Done"], progress: saved[0].results.first?.progress) == .success else { throw CockpitFixtureFailure("execution history or progress was not persisted") }
        return approval
    }

    /// The workflow's state once it has finished, or nil when it has not within a minute.
    @MainActor private func finishedState(_ service: CockpitService, _ request: () -> CockpitTemporalRequest) async throws -> CockpitFixtureState? {
        for _ in 0..<60 {
            if let data = try? await service.request(request()), let value = try? JSONDecoder().decode(CockpitFixtureState.self, from: data), value.status == "finished" { return value }
            try await Task.sleep(nanoseconds: 1_000_000_000)
        }
        return nil
    }
}
