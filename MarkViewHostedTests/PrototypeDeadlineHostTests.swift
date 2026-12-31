import CryptoKit
import Foundation
import XCTest
@testable import MarkView

/// A run context with no language note and no usage counting.
func prototypeRunContext(_ root: URL, stage: @escaping PrototypeAI.Stage = { _ in }) -> PrototypeAI.RunContext {
    PrototypeAI.RunContext(root: root, language: "", record: { _ in }, stage: stage)
}

enum PrototypeDeadlineChecks {
    static func main() async throws {
        try await requirementsMode()
        try await codeMode()
        try await fragmentedSync()
        try await widgetsMode()
        try await sweepMode()
        try await stubMode()
    }

    static func put(_ path: String, _ content: String, in root: URL) throws {
        let url = root.appendingPathComponent(path)
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try content.write(to: url, atomically: true, encoding: .utf8)
    }

    /// Collects the build phases from the `@Sendable` stage closure.
    final class Phases: @unchecked Sendable {
        private let lock = NSLock()
        private var items: [String] = []
        func add(_ text: String) { lock.lock(); items.append(text); lock.unlock() }
        var first: String? { lock.lock(); defer { lock.unlock() }; return items.first }
        var last: String? { lock.lock(); defer { lock.unlock() }; return items.last }
        var all: [String] { lock.lock(); defer { lock.unlock() }; return items }
    }

    /// SHA-256 of every file under `root` except the prototype storage, by relative path.
    static func checksums(root: URL) throws -> [String: String] {
        var out: [String: String] = [:]
        let base = root.standardizedFileURL.path + "/"
        guard let walker = FileManager.default.enumerator(at: root, includingPropertiesForKeys: [.isRegularFileKey]) else { return out }
        for case let url as URL in walker {
            let path = String(url.standardizedFileURL.path.dropFirst(base.count))
            if path == PrototypeFiles.storageFolder || path.hasPrefix(PrototypeFiles.storageFolder + "/") { continue }
            guard (try? url.resourceValues(forKeys: [.isRegularFileKey]))?.isRegularFile == true else { continue }
            let data = try Data(contentsOf: url)
            out[path] = SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined()
        }
        return out
    }
}

final class PrototypeDeadlineHostTests: XCTestCase {
    func testPrototypeDeadlineAndRecovery() async throws {
        let runner: PrototypeAI.AssistantRunner = { request, delta, activity in
            try await PrototypeAssistantFixture.run(request, onDelta: delta, onActivity: activity)
        }
        try await PrototypeAI.$assistantRunner.withValue(runner) {
            try await PrototypeDeadlineChecks.main()
        }
    }

    func testConcurrentRunsKeepTheirOwnAssistant() async throws {
        @Sendable func run(_ name: String) async throws -> String {
            let runner: PrototypeAI.AssistantRunner = { request, _, _ in
                try CLICompletion.Result(text: name + ":" + request.detail, structured: nil,
                                         inputTokens: 0, outputTokens: 0, costUSD: nil)
            }
            return try await PrototypeAI.$assistantRunner.withValue(runner) {
                try await PrototypeAI.call(.init(system: "", prompt: "", schema: nil, operation: .prototypeSpec, detail: name),
                                           in: prototypeRunContext(FileManager.default.temporaryDirectory)).text
            }
        }
        async let first = run("first")
        async let second = run("second")
        let values = try await [first, second]
        XCTAssertEqual(values, ["first:first", "second:second"])
        XCTAssertNil(PrototypeAI.assistantRunner)
    }
}
