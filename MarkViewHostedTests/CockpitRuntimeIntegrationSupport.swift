import Foundation
import MarkViewCore
import XCTest
@testable import MarkView

struct CockpitFixtureFailure: LocalizedError {
    let message: String
    init(_ message: String) { self.message = message }
    var errorDescription: String? { message }
}

struct CockpitFixtureEntry: Decodable { let stepID: String }
struct CockpitFixtureState: Decodable { let status: String; let results: [CockpitFixtureEntry] }
actor CockpitHostEvents {
    private(set) var tasks: [CockpitHostTask] = []
    private(set) var cancellations = 0
    func add(_ task: CockpitHostTask) { tasks.append(task) }
    func cancelled() { cancellations += 1 }
}
actor CockpitLatch {
    private var open = false
    private var continuation: CheckedContinuation<Void, Never>?
    func wait() async {
        if open { return }
        await withCheckedContinuation { continuation = $0 }
    }
    func release() { open = true; continuation?.resume(); continuation = nil }
}

/// The runtime packaged in the app for this architecture, unless the environment supplies another one.
func cockpitRuntimePath() throws -> String {
    #if arch(arm64)
    let architecture = "arm64"
    #else
    let architecture = "amd64"
    #endif
    let path = ProcessInfo.processInfo.environment["MARKVIEW_TEST_RUNTIME"]
        ?? Bundle.main.resourceURL?.appendingPathComponent("Cockpit/" + architecture).path
    return try XCTUnwrap(path, "The packaged runtime path is unavailable")
}

/// A private directory of its own for one test's runs.
func makeCockpitRoot(_ prefix: String) throws -> URL {
    let root = FileManager.default.temporaryDirectory.appendingPathComponent(prefix + UUID().uuidString, isDirectory: true)
    try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
    return root
}

/// Checks `pending` before each pause of 0.1 s and pauses only while it holds, for at most `attempts` checks.
@MainActor
func cockpitPause(_ attempts: Int, while pending: () async -> Bool) async throws {
    for _ in 0..<attempts where await pending() { try await Task.sleep(nanoseconds: 100_000_000) }
}

/// Captures planner and completion-verifier decisions emitted inside host task handlers.
actor CockpitDecisionLog {
    private(set) var recoveries: [CockpitRecoveryDecision] = []
    private(set) var verdicts: [CockpitCompletionVerdict] = []
    private(set) var postVerifications: [CockpitPostVerificationDecision] = []
    func addRecovery(_ decision: CockpitRecoveryDecision) { recoveries.append(decision) }
    func addVerdict(_ verdict: CockpitCompletionVerdict) { verdicts.append(verdict) }
    func addPostVerification(_ decision: CockpitPostVerificationDecision) { postVerifications.append(decision) }
}

/// When each host task of a run began and ended, by step id.
actor CockpitStepSpans {
    private(set) var tasks: [CockpitHostTask] = []
    private(set) var begins: [String: Date] = [:]
    private(set) var ends: [String: Date] = [:]
    func began(_ task: CockpitHostTask) { tasks.append(task); begins[task.step.id] = Date() }
    func ended(_ id: String) { ends[id] = Date() }
}

/// The execution a managed fixture's host handler reads its run from.
@MainActor final class CockpitExecutionHolder {
    var execution: CockpitExecution?

    var hasStepResponse: Bool { execution?.liveNotes.contains(where: { $0.kind == .stepResponse }) == true }

    func heard(_ note: String) -> Bool { execution?.liveNotes.contains { $0.text == note } == true }

    func approved(_ stepID: UUID) -> Bool { execution?.record?.managed?.decision(for: stepID)?.approved == true }

    func recordTried(_ task: CockpitHostTask) {
        execution?.recordTriedRemedy(task.step.assignment, forStep: task.step.id)
    }

    func routePrerequisite(_ reply: CockpitHostReply, _ task: CockpitHostTask) -> CockpitRoutedPrerequisite {
        guard let exec = execution else { return CockpitRoutedPrerequisite(reply: reply, decision: nil) }
        return CockpitUnattendedFixture.routePrerequisiteFailure(reply: reply, task: task, execution: exec)
    }

    func routeFinal(_ reply: CockpitHostReply, _ task: CockpitHostTask) -> CockpitRoutedFinal {
        guard let exec = execution else { return CockpitRoutedFinal(reply: reply, verdict: nil, decision: nil) }
        return CockpitUnattendedFixture.routeFinalVerification(reply: reply, task: task, execution: exec)
    }
}
