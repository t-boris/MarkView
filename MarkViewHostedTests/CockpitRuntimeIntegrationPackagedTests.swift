import Foundation
import MarkViewCore
import XCTest
@testable import MarkView

extension CockpitRuntimeIntegrationHostTests {
    @MainActor func testPackagedCockpitRuntime() async throws {
        print("Cockpit runtime uses supplied override: \(ProcessInfo.processInfo.environment["MARKVIEW_TEST_RUNTIME"] != nil)")
        let runtime = try cockpitRuntimePath()
        let root = try makeCockpitRoot("cockpit-test-")
        defer { if AgentProcesses.count == 0 { try? FileManager.default.removeItem(at: root) } }
        let service = CockpitService(root: root, bundled: URL(fileURLWithPath: runtime))
        let events = CockpitHostEvents()
        let bridge = try makeInterruptibleBridge(events)
        defer { bridge.stop(); service.stop() }
        let runtimeRoot = CockpitService.runtimeRoot
        let abandoned = try makeAbandonedRuntime(under: runtimeRoot)
        defer { try? FileManager.default.removeItem(at: abandoned) }
        let endpoint = try await service.start()
        let runtimeDirectory = try await checkRuntimeDirectory(endpoint, under: runtimeRoot, abandoned: abandoned)
        let queue = "test-" + UUID().uuidString
        let worker = try await service.worker(socket: bridge.path, queue: queue)
        defer { worker.stop() }
        let step = CockpitStep(title: "One", agent: "Codex", assignment: "Inspect", completionCondition: "Done")
        let run = try CockpitPackagedRun(root: root, service: service, endpoint: endpoint, queue: queue, step: step)
        try await checkApprovedStep(run, events: events)
        try await checkPauseCancelsStep(run, events: events)
        let approval = try await checkExecutionHistory(run)
        try await checkProjectClose(run, approval: approval)
        try await checkRevision(run)
        let waiting = try await startWaitingWorkflow(run)
        try await checkAskFirstAndContinuation(run)
        try await checkPrerequisiteRecovery(run)
        try await checkFailedStepGoesOn(run)
        worker.stop(); bridge.stop(); service.stop()
        try await checkShutdown(runtimeDirectory)
        try await checkRestart(run, waiting: waiting)
        print("Cockpit packaged runtime integration checks passed")
    }

    @MainActor private func makeInterruptibleBridge(_ events: CockpitHostEvents) throws -> CockpitHostBridge {
        return try CockpitHostBridge { task in
            await events.add(task)
            if task.step.title == "Interrupt" {
                do { try await Task.sleep(nanoseconds: 120_000_000_000) }
                catch { await events.cancelled() }
                return CockpitHostReply(result: CockpitHostResult(passed: false, detail: "Interrupted", build: ""), error: "interrupted")
            }
            return CockpitHostReply(result: CockpitHostResult(passed: true, detail: "Done", build: "build-1"), error: "")
        }
    }

    /// A directory left by a server that was killed: its lock file stays, nobody holds the lock (BUG-142).
    private func makeAbandonedRuntime(under runtimeRoot: URL) throws -> URL {
        let abandoned = runtimeRoot.appendingPathComponent("mvt-abandoned-" + UUID().uuidString.lowercased(), isDirectory: true)
        try FileManager.default.createDirectory(at: abandoned, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        try Data("pem".utf8).write(to: abandoned.appendingPathComponent("identity-key.pem"))
        try Data().write(to: abandoned.appendingPathComponent("server.lock"))
        try FileManager.default.setAttributes([.modificationDate: Date(timeIntervalSinceNow: -3_600)], ofItemAtPath: abandoned.path)
        return abandoned
    }

    @MainActor private func checkRuntimeDirectory(_ endpoint: CockpitEndpoint, under runtimeRoot: URL, abandoned: URL) async throws -> URL {
        let runtimeDirectory = URL(fileURLWithPath: endpoint.tls.key).deletingLastPathComponent()
        // The TLS identity every request needs lives where macOS's temporary-file cleaner does not reach, and the server
        // that starts removes the directories of servers that are gone.
        guard runtimeDirectory.deletingLastPathComponent().standardizedFileURL.path == runtimeRoot.standardizedFileURL.path,
              !runtimeDirectory.resolvingSymlinksInPath().path.hasPrefix("/private/tmp/"),
              FileManager.default.fileExists(atPath: endpoint.tls.key),
              FileManager.default.fileExists(atPath: runtimeDirectory.appendingPathComponent("server.lock").path) else {
            throw CockpitFixtureFailure("the runtime directory is not a locked directory under \(runtimeRoot.path): \(runtimeDirectory.path)")
        }
        for _ in 0..<50 where FileManager.default.fileExists(atPath: abandoned.path) { try await Task.sleep(nanoseconds: 100_000_000) }
        guard !FileManager.default.fileExists(atPath: abandoned.path) else { throw CockpitFixtureFailure("an abandoned runtime directory was not removed") }
        return runtimeDirectory
    }

    private func checkShutdown(_ runtimeDirectory: URL) async throws {
        for _ in 0..<300 where AgentProcesses.count != 0 { try await Task.sleep(nanoseconds: 100_000_000) }
        guard AgentProcesses.count == 0 else { throw CockpitFixtureFailure("local helper processes did not stop") }
        guard !FileManager.default.fileExists(atPath: runtimeDirectory.path) else { throw CockpitFixtureFailure("per-launch runtime directory remained after shutdown") }
    }
}
