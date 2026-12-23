import Foundation
#if canImport(MarkViewCore)
import MarkViewCore
#endif

// Playwright Regression Export (feature qa-turn-a-web-finding-into-a-repeatable, REQ-001, DEC-016..DEC-019):
// the testable command-runner and browser-driver abstractions of the pre-export replay. The engine is in
// QARegressionReplayEngine.swift, MarkView's WebKit driver in QARegressionWebKitDriver*.swift.

// MARK: - Command runner abstractions

struct QARegressionCommandResult: Equatable, Sendable {
    var exitCode: Int32
    var stdout: String
    var stderr: String
    var timedOut: Bool = false

    /// Bounded combined output excerpt suitable for UI status and diagnostics.
    var combinedOutput: String {
        var parts: [String] = []
        if timedOut {
            parts.append("Setup command timed out.")
        }
        let out = stdout.trimmingCharacters(in: .whitespacesAndNewlines)
        let err = stderr.trimmingCharacters(in: .whitespacesAndNewlines)
        if !out.isEmpty { parts.append(out) }
        if !err.isEmpty { parts.append(err) }
        let joined = parts.joined(separator: "\n")
        let limit = 2000
        guard joined.count > limit else { return joined }
        return String(joined.prefix(limit / 2)) + "\n[… output omitted]\n" + String(joined.suffix(limit / 2))
    }
}

protocol QARegressionCommandRunner: Sendable {
    func run(
        command: String,
        workingDirectory: URL,
        environment: [String: String],
        timeout: TimeInterval
    ) async throws -> QARegressionCommandResult
}

struct QASubprocessCommandRunner: QARegressionCommandRunner {
    func run(
        command: String,
        workingDirectory: URL,
        environment: [String: String],
        timeout: TimeInterval
    ) async throws -> QARegressionCommandResult {
        #if canImport(MarkViewCore)
        let spec = SubprocessSpec(
            executable: "/bin/sh",
            arguments: ["-lc", command],
            cwd: workingDirectory,
            timeout: max(1, timeout)
        ).with { $0.environment = environment.isEmpty ? nil : environment }
        let result = await Subprocess.run(spec)
        return QARegressionCommandResult(
            exitCode: result.exitCode,
            stdout: result.stdout,
            stderr: result.stderr,
            timedOut: result.timedOut
        )
        #else
        throw QARegressionReplayError.setupCommandUnavailable
        #endif
    }
}

// MARK: - Browser driver abstractions

enum QARegressionCheckResult: Equatable, Sendable {
    case passed(String)
    case failed(String)
    case error(String)
}

protocol QARegressionBrowserDriver: Sendable {
    var backendName: String { get }
    func configure(rendering: QARenderingSettings, faults: [QAFault]) async throws
    func perform(_ step: QARecordedStep, baseURL: String, environment: [String: String]) async throws
    func evaluate(_ assertion: QABehavioralAssertion, baseURL: String) async throws -> QARegressionCheckResult
    func captureRegion(_ region: QACaptureRegion, rendering: QARenderingSettings) async throws -> Data
    func close() async
}

protocol QARegressionBrowserDriverFactory: Sendable {
    func makeDriver() async throws -> any QARegressionBrowserDriver
}

enum QARegressionReplayError: Error, LocalizedError, Equatable, Sendable {
    case driverClosed
    case missingLocator(String)
    case missingEnvironmentVariable(String)
    case invalidURL(String)
    case locatorNotFound(String)
    case ambiguousLocator(String)
    case unsupportedStep(String)
    case driverError(String)
    case setupCommandUnavailable

    var errorDescription: String? {
        switch self {
        case .driverClosed:
            return "Replay browser session is closed."
        case .missingLocator(let step):
            return "Step \"\(step)\" is missing a target locator."
        case .missingEnvironmentVariable(let message):
            return message
        case .invalidURL(let raw):
            return "\"\(raw)\" is not a valid URL."
        case .locatorNotFound(let message):
            return message
        case .ambiguousLocator(let message):
            return message
        case .unsupportedStep(let message):
            return message
        case .driverError(let message):
            return message
        case .setupCommandUnavailable:
            return "Subprocess runner is unavailable in this build configuration."
        }
    }
}
