import Foundation
import MarkViewCore
import WebKit
import XCTest
@testable import MarkView

@MainActor
final class OrganismTestHost: ArchitectureHost {
    var snapshot: ArchitectureSnapshot?
    var project: URL?
    var projectRoot: URL?
    var rootPath: String?
    var status: String?
    var isBusy = false
    var pageRevisions = 0
    var error: String?
    private var token = 0

    init(project: URL, projectRoot: URL? = nil, snapshot: ArchitectureSnapshot? = nil) {
        self.project = project
        self.projectRoot = projectRoot
        self.rootPath = project.standardizedFileURL.path
        self.snapshot = snapshot
    }

    func processView(_ view: String) async -> ArchView? { snapshot?.view(view) }
    func outline(for path: String) -> XRayContent.Outline? { nil }
    func commit(_ next: ArchitectureSnapshot, db: SemanticDatabase?) { snapshot = next }
    func show(_ next: ArchitectureSnapshot) { snapshot = next }
    func answerCache(_ root: URL) -> URL { projectRoot ?? project ?? root }
    func bump() { pageRevisions += 1 }
    func setError(_ message: String?) { error = message }
    func setStatus(_ text: String?) { status = text }
    func beginRun() -> Int { token += 1; isBusy = true; return token }
    func endRun(_ run: Int) { if run == token { isBusy = false } }
    func assistantCall(
        _ request: CLICompletion.Request,
        root: URL,
        db: SemanticDatabase?,
        call: Int,
        fresh: Bool
    ) async throws -> [String: Any] {
        [:]
    }
}

/// Where a span sits in its trace.
struct SpanIdentity {
    let traceId: String
    let spanId: String
    var parentSpanId: String?
}

/// When a span ran and how it ended.
struct SpanTiming {
    let startNs: Int64
    let endNs: Int64
    var statusCode = 1
}

/// What a span carries besides its identity and timing.
struct SpanDetail {
    var attributes: [[String: Any]] = []
    var links: [[String: Any]] = []
    var events: [[String: Any]] = []
}

enum OrganismHostFixture {
    @discardableResult
    static func git(_ args: [String], in dir: URL) throws -> String {
        let result = Subprocess.runBlocking(SubprocessSpec(
            executable: "/usr/bin/env",
            arguments: ["git", "-C", dir.path] + args,
            timeout: 15,
            maxOutputBytes: 1024 * 1024
        ))
        guard result.succeeded else {
            throw NSError(
                domain: "OrganismHostFixture",
                code: Int(result.exitCode),
                userInfo: [NSLocalizedDescriptionKey: "git \(args.joined(separator: " ")) failed: \(result.stderr)"]
            )
        }
        return result.stdout.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    static func makeMultiLanguageRepo() throws -> (repo: URL, commit1: String) {
        let root = FileManager.default.temporaryDirectory
            .appendingPathComponent("mv-organism-host-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        try git(["init", "-q"], in: root)
        try git(["config", "user.name", "Test User"], in: root)
        try git(["config", "user.email", "test@example.com"], in: root)

        let files: [String: String] = [
            "go.mod": "module example.com/pay\n\ngo 1.22\n",
            "cmd/server/main.go": """
                package main

                import "example.com/pay/internal/payment"

                func main() {
                    h := payment.Handler{}
                    h.Charge()
                }
                """,
            "internal/payment/handler.go": """
                package payment

                import "example.com/pay/internal/adapter"

                type Handler struct{}

                func (h Handler) Charge() error {
                    a := adapter.Gateway{}
                    return a.Submit()
                }
                """,
            "internal/adapter/gateway.go": """
                package adapter

                type Gateway struct{}

                func (g Gateway) Submit() error {
                    return nil
                }
                """,
            "scripts/reconcile.py": """
                def main():
                    return compute_delta(10, 5)

                def compute_delta(a, b):
                    return a - b
                """,
            "notes/spec.custom": "line 1\nline 2\nline 3\n"
        ]

        for (rel, content) in files {
            let target = root.appendingPathComponent(rel)
            try AtomicFile.write(content, to: target)
        }
        try git(["add", "."], in: root)
        try git(["commit", "-q", "-m", "Initial multi-language payment repo"], in: root)
        let sha = try git(["rev-parse", "HEAD"], in: root)
        return (root, sha)
    }

    static func writeBundle(
        in parent: URL,
        name: String,
        manifest: [String: Any],
        spans: [String: Any],
        overlayFiles: [String: String] = [:]
    ) throws -> URL {
        let dir = parent.appendingPathComponent(name, isDirectory: true)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let manifestData = try JSONSerialization.data(withJSONObject: manifest, options: [.prettyPrinted, .sortedKeys])
        let spansData = try JSONSerialization.data(withJSONObject: spans, options: [.prettyPrinted, .sortedKeys])
        try AtomicFile.write(manifestData, to: dir.appendingPathComponent("manifest.json"))
        try AtomicFile.write(spansData, to: dir.appendingPathComponent("spans.json"))
        for (rel, content) in overlayFiles {
            let fileURL = dir.appendingPathComponent("source").appendingPathComponent(rel)
            try AtomicFile.write(content, to: fileURL)
        }
        return dir
    }

    static func makeSpan(_ identity: SpanIdentity, name: String, _ timing: SpanTiming, _ detail: SpanDetail = SpanDetail()) -> [String: Any] {
        var span: [String: Any] = [
            "traceId": identity.traceId,
            "spanId": identity.spanId,
            "name": name,
            "startTimeUnixNano": String(timing.startNs),
            "endTimeUnixNano": String(timing.endNs),
            "status": ["code": timing.statusCode],
            "attributes": detail.attributes,
            "links": detail.links,
            "events": detail.events
        ]
        if let parentSpanId = identity.parentSpanId { span["parentSpanId"] = parentSpanId }
        return span
    }

    static func strAttr(_ key: String, _ value: String) -> [String: Any] {
        ["key": key, "value": ["stringValue": value]]
    }

    static func intAttr(_ key: String, _ value: Int) -> [String: Any] {
        ["key": key, "value": ["intValue": String(value)]]
    }

    static func boolAttr(_ key: String, _ value: Bool) -> [String: Any] {
        ["key": key, "value": ["boolValue": value]]
    }
}

/// The JSON a page is given, with the dates as the app writes them.
func organismStateJSON<State: Encodable>(_ state: State) throws -> String {
    let encoder = JSONEncoder()
    encoder.dateEncodingStrategy = .iso8601
    return try XCTUnwrap(String(data: encoder.encode(state), encoding: .utf8))
}

/// Runs an async script in the page and returns its string result, or `missing` when the result is not a string.
@MainActor
func organismScriptResult(_ web: WKWebView, _ script: String, arguments: [String: Any], missing: String) async throws -> String {
    try await withCheckedThrowingContinuation { continuation in
        web.callAsyncJavaScript(script, arguments: arguments, in: nil, in: .page) { result in
            continuation.resume(with: result.map { $0 as? String ?? missing })
        }
    }
}

/// The source openings the page asked for after the first `count` bridge messages.
func organismSourceOpens(_ bridge: ArchitectureBridgeRecorder, after count: Int) -> [[String: Any]] {
    bridge.messages.dropFirst(count).compactMap { $0["payload"] as? [String: Any] }
        .filter { ($0["action"] as? String) == "organismOpenSource" }
}
