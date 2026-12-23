import Foundation
import MarkViewCore
import XCTest
@testable import MarkView

extension CockpitRuntimeIntegrationHostTests {
    @MainActor func checkProjectClose(_ run: CockpitPackagedRun, approval: CockpitApproval) async throws {
        let closing = try await startClosingRun(run, approval: approval)
        let partial = CockpitProgress(passNumber: 1, activity: "Partial work", scenarioCoverage: [], bugs: [], fixes: [], latestChange: "Changed file", blockers: [], buildLogPath: nil)
        try await closing.execution.saveProgress(partial, stepID: run.step.id, planFingerprint: run.plan.fingerprint)
        try await checkSteeringIsSaved(closing.execution, root: run.root)
        let recovered = try await checkShutdownKeepsEvidence(closing, root: run.root, partial: partial)
        try await checkRecovery(run, approval: approval, recovered: recovered, partial: partial)
    }

    @MainActor private func startClosingRun(_ run: CockpitPackagedRun, approval: CockpitApproval) async throws -> CockpitClosingRun {
        let root = run.root, service = run.service, original = run.original
        let closingEvents = CockpitHostEvents()
        let closingExit = CockpitLatch()
        let closing = CockpitExecution(root: root, service: service) { task in
            await closingEvents.add(task)
            do { try await Task.sleep(nanoseconds: 120_000_000_000) }
            catch { await closingEvents.cancelled(); await closingExit.wait() }
            return CockpitHostReply(result: CockpitHostResult(passed: false, detail: "Interrupted", build: ""), error: "closed")
        }
        try await closing.start(plan: original, approval: approval, step: 0)
        try await cockpitPause(100) { await closingEvents.tasks.isEmpty }
        guard await !closingEvents.tasks.isEmpty else { throw CockpitFixtureFailure("project-close step did not start") }
        return CockpitClosingRun(execution: closing, events: closingEvents, exit: closingExit)
    }

    @MainActor private func checkSteeringIsSaved(_ closing: CockpitExecution, root: URL) async throws {
        // A refusal the gate reports, a lever and a note are saved by tasks the execution keeps (none makes its caller wait).
        func refusals(_ runs: [CockpitRun]) -> Int { runs.flatMap { $0.events ?? [] }.filter { $0.kind == .refusal }.count }
        var cutDeployment = CockpitLiveSwitches()
        cutDeployment.deploymentCut = true
        closing.noteGate(tool: "markview_deployments_run", refusal: "deployment is switched off")
        closing.setLiveCuts(cutDeployment)
        closing.sendNote("check the build log first")
        for _ in 0..<50 {
            let runs = try CockpitRunStore.loadAll(root: root)
            if refusals(runs) == 1, runs.contains(where: { $0.switches == cutDeployment && $0.notes?.count == 1 }) { break }
            try await Task.sleep(nanoseconds: 100_000_000)
        }
        let saving = try CockpitRunStore.loadAll(root: root)
        guard refusals(saving) == 1, saving.contains(where: { $0.switches == cutDeployment && $0.notes?.first?.text == "check the build log first" }) else {
            throw CockpitFixtureFailure("a refusal, a lever and a note of a running step were not saved on the run")
        }
    }

    @MainActor private func checkShutdownKeepsEvidence(_ closingRun: CockpitClosingRun, root: URL, partial: CockpitProgress) async throws -> CockpitRun {
        let closing = closingRun.execution, closingEvents = closingRun.events, closingExit = closingRun.exit
        closing.shutdown()
        try await cockpitPause(100) { await closingEvents.cancellations == 0 }
        guard await closingEvents.cancellations == 1 else { throw CockpitFixtureFailure("closing the project left its host task running") }
        // Cancellation reaches the host before its step-end accounting finishes. Let the host
        // return and wait for that already-started accounting before comparing the late call.
        await closingExit.release()
        let accounted = try await usageWasAccounted(root)
        guard accounted else { throw CockpitFixtureFailure("closing execution did not persist step usage") }
        // Nothing is written for a closed execution: a gate call that arrives late saves no refusal.
        let beforeLate = try CockpitRunStore.loadAll(root: root)
        closing.noteGate(tool: "markview_deployments_run", refusal: "arrived after the project closed")
        try await Task.sleep(nanoseconds: 800_000_000)
        guard try CockpitRunStore.loadAll(root: root) == beforeLate else { throw CockpitFixtureFailure("a closed execution wrote to the run it had") }
        let afterClose = try CockpitRunStore.loadAll(root: root)
        guard let recovered = afterClose.first(where: { $0.status == .paused && $0.steps.contains(where: { $0.status == .interrupted && $0.progress == partial }) }) else { throw CockpitFixtureFailure("closed execution did not retain interrupted evidence") }
        return recovered
    }

    @MainActor private func checkRecovery(_ run: CockpitPackagedRun, approval: CockpitApproval, recovered: CockpitRun, partial: CockpitProgress) async throws {
        let root = run.root, service = run.service, original = run.original
        let recoveryEvents = CockpitHostEvents()
        let recovery = CockpitExecution(root: root, service: service) { task in
            await recoveryEvents.add(task)
            return CockpitHostReply(result: CockpitHostResult(passed: true, detail: "Continued", build: "b5"), error: "")
        }
        try await recovery.start(plan: original, approval: approval, step: 0, recovering: recovered)
        try await cockpitPause(150) { recovery.state?.status != "finished" }
        guard recovery.state?.status == "finished", let resumedTask = await recoveryEvents.tasks.first,
              resumedTask.priorResults.last?.result.interrupted == true, resumedTask.priorResults.last?.result.progress == partial else {
            throw CockpitFixtureFailure("user-selected continuation lost interrupted evidence")
        }
        let continued = try CockpitRunStore.load(recovered.id, root: root)
        guard continued.results.count == 2, continued.results[0].interrupted == true, continued.results[1].passed else {
            throw CockpitFixtureFailure("continued run did not preserve its history")
        }
    }

    /// Waits up to 10 s for the closed run to hold its note together with the active time of its step.
    private func usageWasAccounted(_ root: URL) async throws -> Bool {
        for _ in 0..<100 {
            let runs = try CockpitRunStore.loadAll(root: root)
            if runs.contains(where: { $0.notes?.first?.text == "check the build log first" && $0.activeSeconds != nil }) { return true }
            try await Task.sleep(nanoseconds: 100_000_000)
        }
        return false
    }
}
