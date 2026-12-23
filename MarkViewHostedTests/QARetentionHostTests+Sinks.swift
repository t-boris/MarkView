import Foundation
import MarkViewCore
import XCTest
@testable import MarkView

struct QARetentionSinkFailure: LocalizedError {
    var message: String
    var errorDescription: String? { message }
}

actor QARetentionKeysSink: QABugSink {
    var keys: [String]
    var failing = false
    let slow: Bool
    init(_ keys: [String], slow: Bool = false) { self.keys = keys; self.slow = slow }
    func setFailing(_ value: Bool) { failing = value }
    func bugFolder() async -> URL? { nil }
    func filedBugs(forKeys wanted: [String]) async throws -> [String: String] { [:] }
    func allFiledKeys() async throws -> [String] {
        if slow { try await Task.sleep(nanoseconds: 30_000_000_000) }
        if failing { throw QARetentionSinkFailure(message: "the folder is locked") }
        return keys
    }
    func createBug(_ report: QABugReport) async throws -> String { throw QARetentionSinkFailure(message: "not used") }
    func applyTriage(key: String, _ change: QABugTriageChange) async throws -> QABugTriageOutcome { .noReport }
}

/// The sink of the real bug folder, as far as the retention rule uses it.
actor QARetentionDiskBugs: QABugSink {
    let folder: URL
    init(folder: URL) { self.folder = folder }
    func bugFolder() async -> URL? { folder }
    func filedBugs(forKeys keys: [String]) async throws -> [String: String] { try QABugIndex.filedBugs(in: folder, keys: Set(keys)) }
    func allFiledKeys() async throws -> [String] { try QABugIndex.allKeys(in: folder) }
    func createBug(_ report: QABugReport) async throws -> String { throw QARetentionSinkFailure(message: "not used") }
    func applyTriage(key: String, _ change: QABugTriageChange) async throws -> QABugTriageOutcome { .noReport }
}
