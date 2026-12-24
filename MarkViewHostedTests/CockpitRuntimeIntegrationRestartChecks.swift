import Foundation
import MarkViewCore
import XCTest
@testable import MarkView

extension CockpitRuntimeIntegrationHostTests {
    @MainActor func checkRevision(_ run: CockpitPackagedRun) async throws {
        let root = run.root, service = run.service
        let latch = CockpitLatch(), revisionEvents = CockpitHostEvents()
        let oldStep = CockpitStep(title: "Old", agent: "Codex", assignment: "Work", completionCondition: "Done")
        let obsolete = CockpitStep(title: "Obsolete", agent: "Codex", assignment: "Work", completionCondition: "Done")
        let oldPlan = CockpitPlan(goal: "Old goal", controls: CockpitControls(), scenarios: [], steps: [oldStep, obsolete], successCriteria: ["Done"], unavailableOutcomes: [], alternatives: [], productionQA: nil)
        let newStep = CockpitStep(title: "New", agent: "Codex", assignment: "New work", completionCondition: "Done")
        let newPlan = CockpitPlan(goal: "New goal", controls: CockpitControls(), scenarios: [], steps: [newStep], successCriteria: ["Done"], unavailableOutcomes: [], alternatives: [], productionQA: nil)
        let revised = CockpitExecution(root: root, service: service,
                                       handler: revisionHost(root: root, gate: (latch, revisionEvents), old: oldStep.id, new: newStep.id))
        try await revised.start(plan: oldPlan, approval: try XCTUnwrap(CockpitApproval(plan: oldPlan, productionConfirmed: false)), step: 0)
        try await waitForRunningStep(revised, events: revisionEvents)
        guard revised.state?.status == "running", await revisionEvents.tasks.count == 1 else { throw CockpitFixtureFailure("revision test did not start") }
        try await revised.replan(newPlan, approval: try XCTUnwrap(CockpitApproval(plan: newPlan, productionConfirmed: false)), step: 0)
        try await Task.sleep(nanoseconds: 500_000_000)
        guard await revisionEvents.tasks.count == 1 else { throw CockpitFixtureFailure("revision ran before the current step finished") }
        await latch.release()
        try await cockpitPause(150) { revised.state?.status != "finished" }
        guard revised.state?.status == "finished", await revisionEvents.tasks.count == 2 else { throw CockpitFixtureFailure("approved revision did not finish") }
        let revisions = try CockpitRunStore.loadAll(root: root)
        guard let history = revisions.first(where: { $0.plan.id == newPlan.id }), history.results.count == 2,
              history.results[0].plan.id == oldPlan.id, history.results[1].plan.id == newPlan.id else { throw CockpitFixtureFailure("revision lost plan history") }
    }

    /// Holds the old step until the latch opens and refuses the new step unless the old result was saved first.
    private func revisionHost(root: URL, gate: (latch: CockpitLatch, events: CockpitHostEvents), old: UUID, new: UUID)
        -> @Sendable (CockpitHostTask) async -> CockpitHostReply {
        let latch = gate.latch, revisionEvents = gate.events
        return { task in
            await revisionEvents.add(task)
            if task.step.id == old.uuidString { await latch.wait() }
            if task.step.id == new.uuidString {
                let durable = await Task.detached { Self.hasSavedResult(of: old, root: root) }.value
                guard durable else { return CockpitHostReply(result: CockpitHostResult(passed: false, detail: "", build: ""), error: "Previous result was not durable before the next step") }
            }
            return CockpitHostReply(result: CockpitHostResult(passed: true, detail: "Done", build: "b4"), error: "")
        }
    }

    private static func hasSavedResult(of step: UUID, root: URL) -> Bool {
        (try? CockpitRunStore.loadAll(root: root))?.contains(where: { $0.results.contains(where: { $0.stepID == step }) }) == true
    }

    @MainActor private func waitForRunningStep(_ revised: CockpitExecution, events revisionEvents: CockpitHostEvents) async throws {
        for _ in 0..<100 {
            if revised.state?.status == "running", await !revisionEvents.tasks.isEmpty { break }
            try await Task.sleep(nanoseconds: 100_000_000)
        }
    }

    /// Starts a workflow that waits for approval, to be resumed after the runtime restarts.
    @MainActor func startWaitingWorkflow(_ run: CockpitPackagedRun) async throws -> CockpitWaitingWorkflow {
        let service = run.service
        let waiting = CockpitWaitingWorkflow(run: run, id: "test-" + UUID().uuidString)
        _ = try await service.request(waiting.request("start", endpoint: run.endpoint))
        var readyToRestart = false
        for _ in 0..<90 {
            if let data = try? await service.request(waiting.request("state", endpoint: run.endpoint)),
               let value = try? JSONDecoder().decode(CockpitFixtureState.self, from: data), value.status == "awaiting-approval" {
                readyToRestart = true; break
            }
            try await Task.sleep(nanoseconds: 1_000_000_000)
        }
        guard readyToRestart else { throw CockpitFixtureFailure("workflow did not reach approval before restart") }
        return waiting
    }

    @MainActor func checkRestart(_ run: CockpitPackagedRun, waiting: CockpitWaitingWorkflow) async throws {
        let service = run.service, queue = run.queue, step = run.step, plan = run.plan
        let restarted = try await service.start()
        let afterRestart = CockpitHostEvents()
        let newBridge = try CockpitHostBridge { task in
            await afterRestart.add(task)
            return CockpitHostReply(result: CockpitHostResult(passed: true, detail: "Done", build: "b3"), error: "")
        }
        defer { newBridge.stop() }
        let newWorker = try await service.worker(socket: newBridge.path, queue: queue)
        defer { newWorker.stop() }
        try await checkWorkflowRestored(service, waiting: waiting, endpoint: restarted)
        guard await afterRestart.tasks.isEmpty else { throw CockpitFixtureFailure("restart resumed work without approval") }
        _ = try await service.request(waiting.request("approve", endpoint: restarted, approval: CockpitTemporalApproval(fingerprint: plan.fingerprint, step: 0)))
        let resumed = try await resumedState(service, waiting: waiting, endpoint: restarted)
        guard resumed?.results.first?.stepID == step.id.uuidString, await afterRestart.tasks.count == 1 else { throw CockpitFixtureFailure("persisted workflow did not continue after approval") }
        newWorker.stop(); newBridge.stop(); service.stop()
        for _ in 0..<300 where AgentProcesses.count != 0 { try await Task.sleep(nanoseconds: 100_000_000) }
        guard AgentProcesses.count == 0 else { throw CockpitFixtureFailure("restarted helper processes did not stop") }
    }

    private func checkWorkflowRestored(_ service: CockpitService, waiting: CockpitWaitingWorkflow, endpoint restarted: CockpitEndpoint) async throws {
        var restored: CockpitFixtureState?
        var lastRestoreStatus = "no response"
        var lastRestoreError = "none"
        let restoreDeadline = Date().addingTimeInterval(90)
        while Date() < restoreDeadline {
            do {
                let data = try await service.request(waiting.request("state", endpoint: restarted))
                let value = try JSONDecoder().decode(CockpitFixtureState.self, from: data)
                lastRestoreStatus = value.status
                if value.status == "awaiting-approval" { restored = value; break }
            } catch {
                lastRestoreError = error.localizedDescription
            }
            try await Task.sleep(nanoseconds: 1_000_000_000)
        }
        guard restored?.status == "awaiting-approval" else {
            throw CockpitFixtureFailure("persisted workflow was not restored: last status \(lastRestoreStatus), last error \(lastRestoreError)")
        }
    }

    private func resumedState(_ service: CockpitService, waiting: CockpitWaitingWorkflow, endpoint restarted: CockpitEndpoint) async throws -> CockpitFixtureState? {
        var resumed: CockpitFixtureState?
        let resumeDeadline = Date().addingTimeInterval(90)
        while Date() < resumeDeadline {
            if let data = try? await service.request(waiting.request("state", endpoint: restarted)),
               let value = try? JSONDecoder().decode(CockpitFixtureState.self, from: data), value.status == "finished" { resumed = value; break }
            try await Task.sleep(nanoseconds: 1_000_000_000)
        }
        return resumed
    }
}
