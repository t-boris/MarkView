import Foundation
import MarkViewCore
import SQLite3
import XCTest
@testable import MarkView

extension SemanticDatabase {
    func fixtureTotalChanges() -> Int32 { sqlite3_total_changes(db) }
    func fixtureReviewCount() -> Int32 {
        var statement: OpaquePointer?
        defer { sqlite3_finalize(statement) }
        guard sqlite3_prepare_v2(db, "SELECT COUNT(*) FROM arch_reviews", -1, &statement, nil) == SQLITE_OK,
              sqlite3_step(statement) == SQLITE_ROW else { return -1 }
        return sqlite3_column_int(statement, 0)
    }
}
final class WeakXRayDatabase {
    weak var value: SemanticDatabase?
}
actor XRayCancellationFixture {
    enum Mode { case wait, answer, review, fail }
    var mode: Mode = .wait
    var requested: [String] = []
    var cancelled: [String] = []
    var deltas: [String: [String]] = [:]
    var holdCancellation = false
    var cancellationEntries = 0
    var cancellationWaiters: [CheckedContinuation<Void, Never>] = []

    func answerNextCalls() { mode = .answer }
    func failNextCalls() { mode = .fail }
    func waitForCalls() { mode = .wait }
    func reviewNextCalls() { mode = .review }
    func stream(_ pieces: [String], for label: String) { deltas[label] = pieces }
    func holdCancellations() { holdCancellation = true }
    func cancellationEntryCount() -> Int { cancellationEntries }
    func releaseCancellations() {
        holdCancellation = false
        let waiters = cancellationWaiters
        cancellationWaiters = []
        for waiter in waiters { waiter.resume() }
    }
    func requests(_ label: String) -> Int { requested.filter { $0 == label }.count }
    func cancellations(_ label: String) -> Int { cancelled.filter { $0 == label }.count }
    func requestCount() -> Int { requested.count }
    func cancellationCount() -> Int { cancelled.count }

    func run(_ request: CLICompletion.Request, onDelta: (@Sendable (String) -> Void)?) async throws -> CLICompletion.Result {
        requested.append(request.label)
        for piece in deltas[request.label] ?? [] { onDelta?(piece) }
        if mode == .fail { throw NSError(domain: "XRayFixture", code: 1) }
        if mode == .review {
            let object: [String: Any] = ["summary": "Fixture review", "files": [[
                "path": "Sources/App/Model.swift", "verdict": "concern", "risk": "low", "summary": "Fixture concern",
                "findings": [["line": 1, "severity": "warning", "message": "Fixture finding"]],
            ]]]
            return try CLICompletion.Result(text: "", structured: object, inputTokens: 0, outputTokens: 0, costUSD: nil)
        }
        if mode == .answer {
            let object: [String: Any] = ["summary": "A fixture model.", "sections": [[
                "startLine": 1, "endLine": 2, "title": "Model", "explanation": "A model.", "importance": "normal",
            ]]]
            return try CLICompletion.Result(text: "A fixture answer.", structured: object, inputTokens: 0, outputTokens: 0, costUSD: nil)
        }
        do { try await Task.sleep(nanoseconds: 120_000_000_000) }
        catch {
            if holdCancellation {
                cancellationEntries += 1
                await withCheckedContinuation { cancellationWaiters.append($0) }
            }
            cancelled.append(request.label)
            throw error
        }
        throw CancellationError()
    }
}
final class XRayNavigationEvents: @unchecked Sendable {
    let lock = NSLock()
    var values: [String] = []
    func append(_ value: String) { lock.lock(); values.append(value); lock.unlock() }
    func count() -> Int { lock.lock(); defer { lock.unlock() }; return values.count }
    func containsStopped(_ id: String) -> Bool {
        lock.lock(); defer { lock.unlock() }
        return values.contains { value in
            guard let data = value.data(using: .utf8),
                  let event = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any] else { return false }
            return event["id"] as? String == id && event["stopped"] as? Bool == true
        }
    }
}
/// Turns automatic analysis and the GitHub integration off; the returned closure restores both settings.
func xrayQuietSettings() -> () -> Void {
    let settings = Settings.standard
    let oldAuto = settings.stored(Setting.autoAnalyze)
    let oldGitHub = settings.stored(Setting.gitHubEnabled)
    settings.set(false, for: Setting.autoAnalyze)
    settings.set(false, for: Setting.gitHubEnabled)
    return {
        settings.set(oldAuto, for: Setting.autoAnalyze)
        settings.set(oldGitHub, for: Setting.gitHubEnabled)
    }
}

/// Looks every 10 ms, at most `attempts` times, until `done` holds; gives up quietly, so the caller asserts the outcome.
@MainActor func xrayWait(_ attempts: Int, until done: () async -> Bool) async throws {
    for _ in 0..<attempts {
        if await done() { return }
        try await Task.sleep(nanoseconds: 10_000_000)
    }
}

/// Waits for the store to hold a scan and to be idle.
@MainActor func xrayWaitForScan(_ store: ArchitectureStore) async throws {
    try await xrayWait(1000) { store.snapshot != nil && !store.isBusy }
}

/// The two source files of the small project the cancellation checks scan.
func xrayWriteSources(_ sources: URL) throws {
    try "struct Model { var id = 1 }\n".write(to: sources.appendingPathComponent("Model.swift"), atomically: true, encoding: .utf8)
    try "struct ViewThing { let model = Model() }\n".write(to: sources.appendingPathComponent("ViewThing.swift"), atomically: true, encoding: .utf8)
}
