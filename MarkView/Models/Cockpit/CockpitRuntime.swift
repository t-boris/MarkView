import Foundation
import CryptoKit
import Darwin
#if canImport(MarkViewCore)
import MarkViewCore
#endif

struct CockpitTLSFiles: Codable { var ca: String; var cert: String; var key: String }
struct CockpitEndpoint: Codable { var address: String; var tls: CockpitTLSFiles }
struct CockpitTemporalStep: Codable {
    var id: String; var title: String; var agent: String; var assignment: String; var completionCondition: String
    var prerequisite: Bool; var qaScenarioID: String?; var recovery: CockpitStepRecovery? = nil
    /// The label of the group the step runs at the same time with, sent only for a group the plan allows (`CockpitPlan.group`).
    var group: String? = nil
}
struct CockpitTemporalPlan: Codable {
    var fingerprint: String
    var goal: String
    var controls: String
    var successCriteria: [String]
    var steps: [CockpitTemporalStep]
    var initialResults: [CockpitHostEntry]

    init(_ plan: CockpitPlan, prior: [CockpitRun.StepResult] = []) throws {
        let encoder = JSONEncoder(); encoder.outputFormatting = [.sortedKeys, .withoutEscapingSlashes]
        let data = try encoder.encode(plan)
        fingerprint = SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined()
        goal = plan.goal
        controls = String(decoding: try encoder.encode(plan.controls), as: UTF8.self)
        successCriteria = plan.successCriteria
        steps = plan.steps.enumerated().map { index, step in
            CockpitTemporalStep(id: step.id.uuidString, title: step.title, agent: step.agent, assignment: step.assignment,
                                completionCondition: step.completionCondition, prerequisite: step.isPrerequisite,
                                qaScenarioID: step.qaScenarioID, recovery: step.recovery,
                                group: plan.group(containing: index).count > 1 ? step.groupLabel : nil)
        }
        initialResults = try prior.map { result in
            let oldFingerprint = try CockpitTemporalPlan(result.plan).fingerprint
            return CockpitHostEntry(stepID: result.stepID.uuidString,
                result: CockpitHostResult(passed: result.passed, detail: result.detail, build: result.build, scenarioID: result.scenarioID,
                                          qaRunID: result.qaRunID, progress: result.progress, interrupted: result.interrupted,
                                          neededInput: result.neededInput, recoveryAttempt: result.recoveryAttempt,
                                          continuedAfterFailure: result.continuedAfterFailure, failureCause: result.failureCause), planFingerprint: oldFingerprint)
        }
    }
}
struct CockpitTemporalApproval: Codable {
    var fingerprint: String; var step: Int
    /// The members of the starting group that already passed before an interruption and do not run again (REQ-006).
    var kept: [String]? = nil
}
struct CockpitTemporalRevision: Codable { var expectedFingerprint: String; var plan: CockpitTemporalPlan; var step: Int }
struct CockpitTemporalRequest: Codable {
    var address: String
    var queue: String
    var workflowID: String
    var action: String
    var plan: CockpitTemporalPlan?
    var approval: CockpitTemporalApproval?
    var command: String?
    var tls: CockpitTLSFiles
    var revision: CockpitTemporalRevision? = nil
}

/// One service per project within this app process. Windows use their own workers and private host sockets.
@MainActor
final class CockpitService {
    enum Failure: LocalizedError {
        /// `command` carries why the request failed, as the runtime's control tool said it (BUG-142).
        case missingRuntime, invalidResponse, command(String)
        var errorDescription: String? {
            switch self {
            case .missingRuntime: return "The local cockpit runtime is not included in this build."
            case .invalidResponse: return "The local cockpit runtime returned an invalid response."
            case .command(let reason):
                return reason.isEmpty ? "The local cockpit runtime could not perform the request."
                                      : "The local cockpit runtime could not perform the request: \(reason)"
            }
        }

        /// The first line the control tool wrote to its error output (it prints one line), or what stopped it.
        static func reason(of result: SubprocessResult, timeout: Int) -> String {
            if result.timedOut { return "it did not answer within \(timeout) seconds." }
            if result.succeeded && result.truncated { return "its answer was too long." }
            let line = result.stderr.split(whereSeparator: \.isNewline).lazy
                .map { $0.trimmingCharacters(in: .whitespaces) }.first { !$0.isEmpty } ?? ""
            let clipped = line.count > 300 ? String(line.prefix(300)) + "…" : line
            if clipped.isEmpty { return "the control tool ended with status \(result.exitCode)." }
            return clipped.hasSuffix(".") || clipped.hasSuffix("…") ? clipped : clipped + "."
        }
    }
    private static var services: [String: CockpitService] = [:]
    static func forProject(_ root: URL) -> CockpitService {
        let root = root.standardizedFileURL
        if let existing = services[root.path] { return existing }
        let service = CockpitService(root: root); services[root.path] = service; return service
    }

    private let root: URL
    private let bundledOverride: URL?
    private var startup: Task<CockpitEndpoint, Error>?
    private var server: CockpitChild?
    init(root: URL, bundled: URL? = nil) { self.root = root; self.bundledOverride = bundled }

    private var bundled: URL? {
        if let bundledOverride { return bundledOverride }
        #if arch(arm64)
        let arch = "arm64"
        #else
        let arch = "amd64"
        #endif
        return Bundle.main.resourceURL?.appendingPathComponent("Cockpit/" + arch, isDirectory: true)
    }

    /// Where each server launch keeps its private directory: the TLS identity every request of the app needs, the server's
    /// configuration and PostgreSQL's work files. Not /tmp: macOS removes files there that were not touched for a few days,
    /// while a run may wait longer than that (BUG-142). The server locks its directory while it runs and removes the
    /// directories of servers that are gone.
    nonisolated static var runtimeRoot: URL {
        FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("MarkView", isDirectory: true)
            .appendingPathComponent("Cockpit", isDirectory: true)
            .appendingPathComponent("runtime", isDirectory: true)
    }

    func start() async throws -> CockpitEndpoint {
        if let startup {
            let endpoint = try await startup.value
            if server?.isRunning == true { return endpoint }
            self.startup = nil
            server = nil
        }
        guard let bundled else { throw Failure.missingRuntime }
        let state = ProjectPaths.cockpitTemporalFolder(root)
        let runtimeRoot = Self.runtimeRoot
        let runtime = runtimeRoot.appendingPathComponent("mvt-" + UUID().uuidString.lowercased(), isDirectory: true)
        let startup = Task { [weak self] () throws -> CockpitEndpoint in
            let serverURL = bundled.appendingPathComponent("bin/server")
            let postgres = bundled.appendingPathComponent("postgres")
            let supervisor = bundled.appendingPathComponent("bin/postgres-supervisor")
            let available = await Task.detached { () -> Bool in
                guard FileManager.default.isExecutableFile(atPath: serverURL.path),
                      FileManager.default.isExecutableFile(atPath: supervisor.path),
                      FileManager.default.fileExists(atPath: postgres.path) else { return false }
                do {
                    try FileManager.default.createDirectory(at: runtimeRoot, withIntermediateDirectories: true,
                                                            attributes: [.posixPermissions: 0o700])
                } catch {
                    AppLog.app.error("Cockpit runtime folder could not be created: \(error.localizedDescription, privacy: .private)")
                    return false
                }
                return mkdir(runtime.path, 0o700) == 0
            }.value
            guard available else { throw Failure.missingRuntime }
            let (child, data) = try await CockpitChild.launch(executable: serverURL, arguments: ["--runtime", runtime.path, "--state", state.path,
                                                                                              "--postgres", postgres.path, "--supervisor", supervisor.path], onExit: {
                // Only remove the app-created per-launch directory, after its server has exited.
                do { try FileManager.default.removeItem(at: runtime) } catch {
                    // The next server removes the directories of servers that are gone.
                    AppLog.app.notice("Cockpit runtime folder was not removed: \(error.localizedDescription, privacy: .private)")
                }
            })
            guard let endpoint = try? JSONDecoder().decode(CockpitEndpoint.self, from: data) else { child.stop(); throw Failure.invalidResponse }
            self?.server = child
            return endpoint
        }
        self.startup = startup
        do { return try await startup.value } catch { self.startup = nil; throw error }
    }

    func worker(socket: String, queue: String) async throws -> CockpitChild {
        let endpoint = try await start()
        guard let bundled else { throw Failure.missingRuntime }
        let (child, data) = try await CockpitChild.launch(executable: bundled.appendingPathComponent("bin/worker"), arguments: [
            "--address", endpoint.address, "--queue", queue, "--socket", socket,
            "--ca", endpoint.tls.ca, "--cert", endpoint.tls.cert, "--key", endpoint.tls.key
        ])
        guard let ready = try? JSONDecoder().decode([String: Bool].self, from: data), ready["ready"] == true else { child.stop(); throw Failure.invalidResponse }
        return child
    }

    func watchdog(ptyDescriptor: Int32, shell: pid_t, onExit: @escaping @Sendable () -> Void) async throws -> CockpitChild {
        guard let bundled else { close(ptyDescriptor); onExit(); throw Failure.missingRuntime }
        let (child, data) = try await CockpitChild.launch(executable: bundled.appendingPathComponent("bin/terminal-watchdog"),
                                                         arguments: ["--shell-pid", String(shell)], ptyDescriptor: ptyDescriptor, onExit: onExit)
        guard let ready = try? JSONDecoder().decode([String: Bool].self, from: data), ready["ready"] == true else { child.stop(); throw Failure.invalidResponse }
        return child
    }

    func request(_ request: CockpitTemporalRequest) async throws -> Data {
        guard let bundled else { throw Failure.missingRuntime }
        let data = try JSONEncoder().encode(request)
        let timeout = 30
        let result = await Subprocess.run(SubprocessSpec(
            executable: bundled.appendingPathComponent("bin/control").path, timeout: TimeInterval(timeout), maxOutputBytes: 2 * 1024 * 1024
        ).with { $0.stdin = data })
        guard result.succeeded, !result.truncated, let output = result.stdout.data(using: .utf8) else {
            throw Failure.command(Failure.reason(of: result, timeout: timeout))
        }
        return output
    }

    func stop() {
        startup?.cancel()
        startup = nil
        server?.stop()
        server = nil
    }
}
