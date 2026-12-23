import Foundation
import MarkViewCore
import XCTest
@testable import MarkView

@MainActor
final class AuditProject: ProjectProviding {
    let root: URL?
    init(root: URL) { self.root = root }
    var aiProject: URL? { root }
    var linkedFolderURLs: [URL] { [] }
    var searchRoots: [URL] { root.map { [$0] } ?? [] }
    var database: SemanticDatabase? { nil }
    func relativePath(of url: URL) -> String {
        guard let root else { return url.path }
        let base = root.standardizedFileURL.path + "/", path = url.standardizedFileURL.path
        return path.hasPrefix(base) ? String(path.dropFirst(base.count)) : path
    }

    func markdownFiles(in folder: URL) -> [URL] { [] }
    func cacheDirectory(for url: URL) -> URL { url.deletingLastPathComponent() }
    func refreshFileTree() {}
    func containerRoot(for url: URL) -> URL? { root }
}

/// The assistant terminal of the window: a Claude Code session that is never started.
@MainActor
final class AuditAssistant: AssistantPrompting {
    var assistantIsBusy = false
    let session: TerminalSession
    private(set) var prompts: [String] = []
    init(root: URL) { session = TerminalSession(directory: root, profile: .assistant(CLITool(rawValue: "claude")!)) }
    func sendToAssistant(submit: Bool, to terminal: TerminalSession?, promptFor: (TerminalSession) -> String?) -> TerminalSession? {
        guard submit, let prompt = promptFor(terminal ?? session) else { return nil }
        prompts.append(prompt)
        return terminal ?? session
    }
}

/// The scripted assistant: what it answers for a file, and every request it got.
final class AuditScript: @unchecked Sendable {
    struct Failed: LocalizedError { var errorDescription: String? { "The assistant returned no answer." } }
    private let lock = NSLock()
    private var requests: [CLICompletion.Request] = []
    private var findings: [String: [[String: Any]]] = [:]
    private var failing: Set<String> = []
    private var verdicts: [[String: Any]] = []
    private var hold = false

    func set(findings: [String: [[String: Any]]], failing: Set<String> = [], verdicts: [[String: Any]] = [], hold: Bool = false) {
        lock.lock(); defer { lock.unlock() }
        self.findings = findings; self.failing = failing; self.verdicts = verdicts; self.hold = hold
    }
    var seen: [CLICompletion.Request] { lock.lock(); defer { lock.unlock() }; return requests }
    func forget() { lock.lock(); requests = []; lock.unlock() }
    private var held: Bool { lock.lock(); defer { lock.unlock() }; return hold }

    func answer(_ request: CLICompletion.Request) async throws -> [String: Any] {
        lock.lock(); requests.append(request); lock.unlock()
        while held { try await Task.sleep(nanoseconds: 10_000_000) }
        lock.lock(); defer { lock.unlock() }
        if request.label == "Audit: check findings" { return ["verdicts": verdicts] }
        if failing.contains(where: { request.prompt.contains($0) }) { throw Failed() }
        // A file is named in the list of a project slice, or heads its listing in a slice of a change.
        return ["findings": findings.first { request.prompt.contains("- " + $0.key + " (") || request.prompt.contains("=== " + $0.key + " (") }?.value ?? []]
    }
}

/// What the host asked the window to open.
final class AuditOpenedLog {
    var urls: [URL] = []
}

extension AuditHostTests {
    @MainActor func makeHost(_ root: URL, features: FeatureStore? = nil, assistant: AuditAssistant? = nil,
                                     open: @escaping (URL) -> Void = { _ in }) -> AuditHost {
        AuditHost(project: AuditProject(root: root), features: features ?? FeatureStore(), assistants: assistant ?? AuditAssistant(root: root),
                  gitHubRepo: { nil }, open: open)
    }

    @MainActor func settle(_ host: AuditHost, polls: Int = 600) async {
        for _ in 0..<polls where host.stage != nil { try? await Task.sleep(nanoseconds: 20_000_000) }
    }

    @MainActor func waitUntil(_ what: String, polls: Int = 500, until done: @escaping () -> Bool) async {
        for _ in 0..<polls where !done() { try? await Task.sleep(nanoseconds: 20_000_000) }
        XCTAssertTrue(done(), what)
    }

    func write(_ text: String, to path: String, in root: URL, executable: Bool = false) throws {
        let fm = FileManager.default
        let url = root.appendingPathComponent(path)
        try fm.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try text.write(to: url, atomically: true, encoding: .utf8)
        if executable { try fm.setAttributes([.posixPermissions: 0o755], ofItemAtPath: url.path) }
    }
}
