import AppKit
import Foundation
import MarkViewCore
import WebKit
import XCTest
@testable import MarkView

@MainActor
private final class OrganismTestHost: ArchitectureHost {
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

private enum OrganismHostFixture {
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

    static func makeSpan(
        traceId: String,
        spanId: String,
        parentSpanId: String? = nil,
        name: String,
        startNs: Int64,
        endNs: Int64,
        statusCode: Int = 1,
        attributes: [[String: Any]] = [],
        links: [[String: Any]] = [],
        events: [[String: Any]] = []
    ) -> [String: Any] {
        var span: [String: Any] = [
            "traceId": traceId,
            "spanId": spanId,
            "name": name,
            "startTimeUnixNano": String(startNs),
            "endTimeUnixNano": String(endNs),
            "status": ["code": statusCode],
            "attributes": attributes,
            "links": links,
            "events": events
        ]
        if let parentSpanId { span["parentSpanId"] = parentSpanId }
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

extension EditorHostTests {
    func testOrganismCommandsParseAndRejectMalformedPayloads() {
        let invalid: [String: Any] = ["snapshotId": "live:workspace", "token": UUID().uuidString,
                                     "kind": "move", "source": "orders", "members": [3], "target": "risk"]
        XCTAssertNil(XRayCommand.parse("organismBoundaryPreview", payload: invalid))
        XCTAssertNil(XRayCommand.parse("organismBoundaryApply", payload: ["snapshotId": "a", "token": "../rules"]))

        XCTAssertEqual(
            XRayCommand.parse("organismBuild", payload: [:]),
            .organismBuild(mode: nil, gitRevision: nil, includeTestsAndDocs: false)
        )
        XCTAssertEqual(
            XRayCommand.parse("organismBuild", payload: ["mode": "live", "includeTestsAndDocs": true]),
            .organismBuild(mode: "live", gitRevision: nil, includeTestsAndDocs: true)
        )
        XCTAssertEqual(
            XRayCommand.parse("organismBuild", payload: ["mode": "commit", "gitRevision": "abc1234"]),
            .organismBuild(mode: "commit", gitRevision: "abc1234", includeTestsAndDocs: false)
        )
        XCTAssertNil(XRayCommand.parse("organismBuild", payload: ["mode": "invalid"]))
        XCTAssertNil(XRayCommand.parse("organismBuild", payload: ["gitRevision": "--exec=bad"]))

        XCTAssertEqual(
            XRayCommand.parse("organismSelectSnapshot", payload: ["snapshotId": "commit:abc"]),
            .organismSelectSnapshot(snapshotId: "commit:abc")
        )
        XCTAssertNil(XRayCommand.parse("organismSelectSnapshot", payload: ["snapshotId": "  "]))

        XCTAssertEqual(XRayCommand.parse("organismCaptureLocal", payload: [:]), .organismCaptureLocal)

        XCTAssertEqual(
            XRayCommand.parse("organismCamera", payload: [
                "snapshotId": "commit:abc",
                "position": ["x": 1, "y": 2, "z": 3],
                "target": ["x": 0, "y": 0, "z": 0],
                "fov": 50
            ]),
            .organismCamera(
                snapshotId: "commit:abc",
                camera: OrganismCameraState(
                    position: OrganismVec3(x: 1, y: 2, z: 3),
                    target: OrganismVec3(x: 0, y: 0, z: 0),
                    fov: 50
                )
            )
        )
        XCTAssertNil(XRayCommand.parse("organismCamera", payload: [
            "snapshotId": "commit:abc",
            "position": ["x": 1, "y": 2, "z": 3],
            "target": ["x": 0, "y": 0, "z": 0],
            "fov": 5
        ]))

        XCTAssertEqual(XRayCommand.parse("organismImportTrace", payload: [:]), .organismImportTrace(path: nil))
        XCTAssertEqual(
            XRayCommand.parse("organismImportTrace", payload: ["path": "/tmp/run-1"]),
            .organismImportTrace(path: "/tmp/run-1")
        )

        XCTAssertEqual(
            XRayCommand.parse("organismSelectRecording", payload: ["recordingId": "rec-1"]),
            .organismSelectRecording(recordingId: "rec-1")
        )
        XCTAssertEqual(XRayCommand.parse("organismSelectRecording", payload: [:]), .organismSelectRecording(recordingId: nil))

        XCTAssertEqual(
            XRayCommand.parse("organismCompare", payload: ["recordingIdA": "a", "recordingIdB": "b"]),
            .organismCompare(recordingIdA: "a", recordingIdB: "b")
        )
        XCTAssertNil(XRayCommand.parse("organismCompare", payload: ["recordingIdA": "a"]))
        XCTAssertEqual(
            XRayCommand.parse("organismCompareRevisions", payload: ["baseRevision": "main", "targetRevision": "live", "includeTestsAndDocs": false]),
            .organismCompareRevisions(baseRevision: "main", targetRevision: "live", includeTestsAndDocs: false)
        )
        XCTAssertEqual(
            XRayCommand.parse("organismCompareRevisions", payload: [:]),
            .organismCompareRevisions(baseRevision: nil, targetRevision: nil, includeTestsAndDocs: false)
        )
        XCTAssertNil(XRayCommand.parse("organismCompareRevisions", payload: ["baseRevision": "--evil"]))

        XCTAssertEqual(
            XRayCommand.parse("organismDeleteRecording", payload: ["recordingId": "rec-1"]),
            .organismDeleteRecording(recordingId: "rec-1")
        )
        XCTAssertNil(XRayCommand.parse("organismDeleteRecording", payload: [:]))

        XCTAssertEqual(
            XRayCommand.parse("organismOpenSource", payload: ["snapshotId": "commit:abc", "path": "internal/payment/handler.go", "line": 7]),
            .organismOpenSource(.init(snapshotId: "commit:abc", path: "internal/payment/handler.go", line: 7, endLine: nil))
        )
        XCTAssertNil(XRayCommand.parse("organismOpenSource", payload: ["snapshotId": "commit:abc", "path": "../secret.txt"]))
        XCTAssertNil(XRayCommand.parse("organismOpenSource", payload: ["snapshotId": "commit:abc", "path": "/etc/passwd"]))

        XCTAssertEqual(
            XRayCommand.parse("organismSearchContent", payload: ["query": "  orders.created "]),
            .organismSearchContent(query: "orders.created")
        )
        XCTAssertEqual(XRayCommand.parse("organismSearchContent", payload: ["query": ""]), .organismSearchContent(query: ""))
        XCTAssertNil(XRayCommand.parse("organismSearchContent", payload: [:]))
        XCTAssertNil(XRayCommand.parse("organismSearchContent", payload: ["query": String(repeating: "x", count: 201)]))

        XCTAssertEqual(
            XRayCommand.parse("organismSaveMapping", payload: [
                "kind": "serviceOperation",
                "service": "payment-svc",
                "operation": "POST /pay",
                "targetKind": "function",
                "filePath": "internal/payment/handler.go",
                "functionName": "Charge"
            ]),
            .organismSaveMapping(.init(
                kind: .serviceOperation,
                id: nil,
                service: "payment-svc",
                operation: "POST /pay",
                targetKind: "function",
                modulePath: nil,
                filePath: "internal/payment/handler.go",
                enclosingType: nil,
                functionName: "Charge",
                line: nil
            ))
        )
        XCTAssertNil(XRayCommand.parse("organismSaveMapping", payload: ["kind": "serviceOnly", "service": "svc"]))
        XCTAssertEqual(
            XRayCommand.parse("organismDeleteMapping", payload: ["kind": "serviceOnly", "id": "rule-1"]),
            .organismDeleteMapping(kind: .serviceOnly, id: "rule-1")
        )
    }

    @MainActor
    func testCodeOrganismStoreSnapshotsFolderScopeAndCapturedSourceAfterEdits() async throws {
        let (repo, commit1) = try OrganismHostFixture.makeMultiLanguageRepo()
        defer { try? FileManager.default.removeItem(at: repo) }

        // 0. Default build runs in Live Local Mode: excludes tests/docs, populates living anatomy + external boundaries, no .dde snapshots created
        try AtomicFile.write("package payment\n\nfunc TestCharge() {}\n", to: repo.appendingPathComponent("internal/payment/handler_test.go"))
        try AtomicFile.write("# Architecture Notes\n", to: repo.appendingPathComponent("docs/readme.md"))
        let projectHost = OrganismTestHost(project: repo)
        let store = CodeOrganismStore(host: projectHost)
        await store.build(root: repo)?.value

        XCTAssertNil(store.state.error)
        XCTAssertTrue(store.state.liveMode)
        let liveModel = try XCTUnwrap(store.state.model)
        XCTAssertEqual(liveModel.sourceKind, .liveWorkspace)
        XCTAssertFalse(liveModel.files.contains { $0.filePath == "internal/payment/handler_test.go" }, "Tests excluded by default")
        XCTAssertFalse(liveModel.files.contains { $0.filePath == "docs/readme.md" }, "Docs excluded by default")
        let liveAnatomy = try XCTUnwrap(liveModel.anatomy)
        XCTAssertGreaterThan(liveAnatomy.profile.excludedFilesCount, 0)
        XCTAssertFalse(liveAnatomy.organs.isEmpty)
        XCTAssertFalse(liveAnatomy.vitalFlows.isEmpty)
        let resolvedLiveFile = await store.resolveSourceURL(
            snapshotId: liveModel.snapshotId,
            path: "internal/payment/handler.go",
            root: repo
        )
        XCTAssertEqual(
            resolvedLiveFile.map { ProjectPaths.canonical($0).path },
            ProjectPaths.canonical(repo.appendingPathComponent("internal/payment/handler.go")).path
        )

        // 1a. Commit mode defaults to production filtering (excludes tests/docs like notes/spec.custom) & runs full anatomy + branches (DEC-020)
        await store.build(mode: "commit", gitRevision: commit1, includeTestsAndDocs: false, root: repo)?.value
        XCTAssertNil(store.state.error)
        XCTAssertFalse(store.state.liveMode)
        let prodCommit1 = try XCTUnwrap(store.state.model)
        XCTAssertFalse(prodCommit1.files.contains { $0.filePath == "notes/spec.custom" }, "Commit mode must exclude doc/notes files when includeTestsAndDocs is false")
        XCTAssertNotNil(prodCommit1.anatomy?.security, "Commit mode must enrich full anatomy & security from real commit blobs")
        XCTAssertFalse(store.state.branches.isEmpty, "Store must populate Git branches for revision & diff selectors")

        // 1b. Explicit commit mode with includeTestsAndDocs: true includes unparsed fallback files and persists snapshot at commit1
        await store.build(mode: "commit", gitRevision: commit1, includeTestsAndDocs: true, root: repo)?.value

        XCTAssertNil(store.state.error)
        XCTAssertFalse(store.state.liveMode)
        let model1 = try XCTUnwrap(store.state.model)
        let layout1 = try XCTUnwrap(store.state.layout)
        XCTAssertEqual(model1.snapshotId, OrganismSnapshotIdentity.committedId(gitRevision: commit1))
        XCTAssertTrue(model1.files.contains { $0.filePath == "notes/spec.custom" && !$0.isParsed && $0.loc == 3 })
        XCTAssertTrue(model1.languageReports.contains { $0.language == "go" && $0.precision == .filesAndFunctions })
        XCTAssertTrue(model1.languageReports.contains { $0.language == "python" && $0.precision == .filesAndFunctions })

        // Save custom camera and verify reopen restores coordinates and camera (REQ-003)
        let customCamera = OrganismCameraState(
            position: OrganismVec3(x: 11, y: 22, z: 33),
            target: OrganismVec3(x: 1, y: 2, z: 3),
            fov: 48
        )
        await store.saveCamera(customCamera, snapshotId: model1.snapshotId, root: repo)?.value

        let reopenedStore = CodeOrganismStore(host: OrganismTestHost(project: repo))
        await reopenedStore.selectSnapshot(snapshotId: model1.snapshotId, root: repo)?.value
        XCTAssertEqual(reopenedStore.state.layout?.camera, customCamera)
        XCTAssertEqual(reopenedStore.state.layout?.modulePositions, layout1.modulePositions)

        // 2. Folder scope filters repository map while preserving exact saved repository coordinates (DEC-011)
        let folderURL = repo.appendingPathComponent("internal", isDirectory: true)
        let folderHost = OrganismTestHost(project: folderURL, projectRoot: repo)
        let folderStore = CodeOrganismStore(host: folderHost)
        await folderStore.build(mode: "commit", gitRevision: commit1, includeTestsAndDocs: true, root: folderURL)?.value
        let scopedModel = try XCTUnwrap(folderStore.state.model)
        let scopedLayout = try XCTUnwrap(folderStore.state.layout)
        XCTAssertEqual(folderStore.state.folderScope, "internal")
        let editor = folderStore.editorState
        XCTAssertEqual(editor.model?.files.map(\.id), model1.files.map(\.id))
        XCTAssertEqual(editor.model?.snapshotId, scopedModel.snapshotId)
        XCTAssertEqual(editor.folderScope, "internal")
        XCTAssertEqual(editor.layout, scopedLayout)
        XCTAssertFalse(scopedModel.modules.contains { $0.modulePath == "cmd/server" })
        XCTAssertFalse(scopedModel.modules.contains { $0.modulePath == "scripts" })
        XCTAssertTrue(scopedModel.modules.contains { $0.modulePath == "internal/payment" })
        XCTAssertTrue(scopedModel.modules.contains { $0.modulePath == "internal/adapter" })
        XCTAssertEqual(
            scopedLayout.modulePositions["mod:internal/payment"],
            layout1.modulePositions["mod:internal/payment"],
            "Folder scope must retain exact repository map coordinates"
        )
        XCTAssertTrue(scopedModel.moduleVessels.allSatisfy { vessel in
            let ids = Set(scopedModel.modules.map(\.id))
            return ids.contains(vessel.sourceModuleId) && ids.contains(vessel.targetModuleId)
        })

        // 3. Make a second commit modifying gateway.go, then open historical commit1 source (REQ-001, REQ-006)
        let gwURL = repo.appendingPathComponent("internal/adapter/gateway.go")
        try AtomicFile.write("package adapter\n\ntype Gateway struct{}\n\nfunc (g Gateway) Submit() error {\n\t// commit 2 version\n\treturn nil\n}\n", to: gwURL)
        try OrganismHostFixture.git(["add", "internal/adapter/gateway.go"], in: repo)
        try OrganismHostFixture.git(["commit", "-q", "-m", "Commit 2"], in: repo)

        let resolvedHistorical = await store.resolveSourceURL(
            snapshotId: model1.snapshotId,
            path: "internal/adapter/gateway.go",
            root: repo
        )
        let historicalURL = try XCTUnwrap(resolvedHistorical)
        let historicalText = try String(contentsOf: historicalURL, encoding: .utf8)
        XCTAssertFalse(historicalText.contains("commit 2 version"), "Must open exact commit1 blob even after HEAD advanced")
        XCTAssertEqual(store.relativePath(for: historicalURL), "internal/adapter/gateway.go")

        // 3b. Architectural revision diff: compare commit1 vs Live Local (DEC-020)
        await store.compareRevisions(baseRevision: commit1, targetRevision: "live", includeTestsAndDocs: false, root: repo)?.value
        XCTAssertNil(store.state.error)
        let revDiff = try XCTUnwrap(store.state.revisionDiff)
        XCTAssertEqual(revDiff.baseRevision, commit1)
        XCTAssertEqual(revDiff.targetLabel, "Live Local")
        XCTAssertEqual(revDiff.modifiedModuleCount, 1)
        XCTAssertTrue(revDiff.modules.contains { $0.moduleId == "mod:internal/adapter" && $0.status == .modified })
        // Clear revision comparison cleanly
        await store.compareRevisions(baseRevision: nil, targetRevision: nil, includeTestsAndDocs: false, root: repo)?.value
        XCTAssertNil(store.state.revisionDiff)

        // 4. Local-edits snapshot with an UNTRACKED file, two traces imported & compared, then working tree mutated/deleted (DEC-007, REQ-006)
        let untrackedPath = "internal/adapter/retry_helper.go"
        let untrackedOriginal = "package adapter\n\nfunc BackoffRetry() error {\n\treturn nil // captured untracked v1\n}\n"
        try AtomicFile.write(untrackedOriginal, to: repo.appendingPathComponent(untrackedPath))
        await store.captureLocalSnapshot(root: repo)?.value
        let localSnapshotId = try XCTUnwrap(store.state.currentSnapshotId)
        XCTAssertTrue(localSnapshotId.hasPrefix("local:"))
        let commit2 = try OrganismHostFixture.git(["rev-parse", "HEAD"], in: repo)
        XCTAssertNotEqual(localSnapshotId, OrganismSnapshotIdentity.committedId(gitRevision: commit2))

        // Import two conforming payment recordings referencing that local-edits snapshot
        let bundleParent = FileManager.default.temporaryDirectory
            .appendingPathComponent("mv-organism-bundles-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: bundleParent) }

        let baseNs: Int64 = 1_733_800_000_000_000_000
        let runA = try OrganismHostFixture.writeBundle(
            in: bundleParent,
            name: "pay-ok",
            manifest: [
                "schemaVersion": 1,
                "gitCommit": commit2,
                "recordingId": "pay-ok",
                "name": "Payment Success",
                "recordingStartUnixNano": String(baseNs),
                "sourceMode": "local-edits",
                "sourceSnapshotId": localSnapshotId
            ],
            spans: [
                "resourceSpans": [[
                    "resource": ["attributes": [OrganismHostFixture.strAttr("service.name", "payment-svc")]],
                    "scopeSpans": [[
                        "spans": [
                            OrganismHostFixture.makeSpan(
                                traceId: "11111111111111111111111111111111",
                                spanId: "aaaa000000000001",
                                name: "Handler.Charge",
                                startNs: baseNs + 5_000_000,
                                endNs: baseNs + 60_000_000,
                                attributes: [
                                    OrganismHostFixture.strAttr("code.file.path", "internal/payment/handler.go"),
                                    OrganismHostFixture.strAttr("code.function.name", "Charge"),
                                    OrganismHostFixture.intAttr("code.line.number", 7),
                                    OrganismHostFixture.strAttr("markview.step.key", "payment.handler"),
                                    OrganismHostFixture.intAttr("markview.attempt", 1)
                                ]
                            ),
                            OrganismHostFixture.makeSpan(
                                traceId: "11111111111111111111111111111111",
                                spanId: "aaaa000000000002",
                                parentSpanId: "aaaa000000000001",
                                name: "Gateway.Submit",
                                startNs: baseNs + 15_000_000,
                                endNs: baseNs + 50_000_000,
                                attributes: [
                                    OrganismHostFixture.strAttr("code.file.path", "internal/adapter/gateway.go"),
                                    OrganismHostFixture.strAttr("code.function.name", "Submit"),
                                    OrganismHostFixture.intAttr("code.line.number", 5),
                                    OrganismHostFixture.strAttr("markview.step.key", "payment.adapter"),
                                    OrganismHostFixture.intAttr("markview.attempt", 1)
                                ]
                            )
                        ]
                    ]]
                ]]
            ]
        )

        let runB = try OrganismHostFixture.writeBundle(
            in: bundleParent,
            name: "pay-retry",
            manifest: [
                "schemaVersion": 1,
                "gitCommit": commit2,
                "recordingId": "pay-retry",
                "name": "Payment Retry",
                "recordingStartUnixNano": String(baseNs + 10_000_000_000),
                "sourceMode": "local-edits",
                "sourceSnapshotId": localSnapshotId
            ],
            spans: [
                "resourceSpans": [[
                    "resource": ["attributes": [OrganismHostFixture.strAttr("service.name", "payment-svc")]],
                    "scopeSpans": [[
                        "spans": [
                            OrganismHostFixture.makeSpan(
                                traceId: "22222222222222222222222222222222",
                                spanId: "bbbb000000000001",
                                name: "Handler.Charge",
                                startNs: baseNs + 10_005_000_000,
                                endNs: baseNs + 10_180_000_000,
                                attributes: [
                                    OrganismHostFixture.strAttr("code.file.path", "internal/payment/handler.go"),
                                    OrganismHostFixture.strAttr("code.function.name", "Charge"),
                                    OrganismHostFixture.intAttr("code.line.number", 7),
                                    OrganismHostFixture.strAttr("markview.step.key", "payment.handler"),
                                    OrganismHostFixture.intAttr("markview.attempt", 1)
                                ]
                            ),
                            OrganismHostFixture.makeSpan(
                                traceId: "22222222222222222222222222222222",
                                spanId: "bbbb000000000002",
                                parentSpanId: "bbbb000000000001",
                                name: "Gateway.Submit",
                                startNs: baseNs + 10_015_000_000,
                                endNs: baseNs + 10_045_000_000,
                                statusCode: 2,
                                attributes: [
                                    OrganismHostFixture.strAttr("code.file.path", "internal/adapter/gateway.go"),
                                    OrganismHostFixture.strAttr("code.function.name", "Submit"),
                                    OrganismHostFixture.intAttr("code.line.number", 5),
                                    OrganismHostFixture.strAttr("markview.step.key", "payment.adapter"),
                                    OrganismHostFixture.intAttr("markview.attempt", 1)
                                ]
                            ),
                            OrganismHostFixture.makeSpan(
                                traceId: "22222222222222222222222222222222",
                                spanId: "bbbb000000000003",
                                parentSpanId: "bbbb000000000001",
                                name: "BackoffRetry",
                                startNs: baseNs + 10_080_000_000,
                                endNs: baseNs + 10_150_000_000,
                                attributes: [
                                    OrganismHostFixture.strAttr("code.file.path", untrackedPath),
                                    OrganismHostFixture.strAttr("code.function.name", "BackoffRetry"),
                                    OrganismHostFixture.intAttr("code.line.number", 3),
                                    OrganismHostFixture.strAttr("markview.step.key", "payment.adapter"),
                                    OrganismHostFixture.intAttr("markview.attempt", 2)
                                ],
                                links: [[
                                    "traceId": "22222222222222222222222222222222",
                                    "spanId": "bbbb000000000002",
                                    "attributes": [OrganismHostFixture.boolAttr("markview.retry", true)]
                                ]]
                            )
                        ]
                    ]]
                ]]
            ]
        )

        await store.importTrace(bundleURL: runA, root: repo)?.value
        XCTAssertNil(store.state.error)
        await store.importTrace(bundleURL: runB, root: repo)?.value
        XCTAssertNil(store.state.error)
        await store.compareRecordings(recordingIdA: "pay-ok", recordingIdB: "pay-retry", root: repo)?.value
        XCTAssertNil(store.state.error)

        let comparison = try XCTUnwrap(store.state.comparison)
        XCTAssertEqual(comparison.snapshotId, localSnapshotId)
        XCTAssertEqual(comparison.pairs.count, 2)
        XCTAssertEqual(comparison.onlyInB.count, 1)
        XCTAssertTrue(comparison.divergences.contains { $0.kind == .retryAdded && $0.resolution.filePath == untrackedPath })

        // Delete the untracked file from the working tree — divergence navigation must STILL open exact captured v1 source!
        try FileManager.default.removeItem(at: repo.appendingPathComponent(untrackedPath))
        XCTAssertFalse(FileManager.default.fileExists(atPath: repo.appendingPathComponent(untrackedPath).path))

        let retryDiv = try XCTUnwrap(comparison.divergences.first { $0.kind == .retryAdded })
        let retryFilePath = try XCTUnwrap(retryDiv.resolution.filePath)
        let resolvedCaptured = await store.resolveSourceURL(
            snapshotId: comparison.snapshotId,
            path: retryFilePath,
            root: repo
        )
        let capturedURL = try XCTUnwrap(resolvedCaptured)
        let capturedText = try String(contentsOf: capturedURL, encoding: .utf8)
        XCTAssertEqual(capturedText, untrackedOriginal)
        XCTAssertEqual(store.relativePath(for: capturedURL), untrackedPath)
    }

    @MainActor
    func testCodeOrganismViewAndThreeBundleInShippingEditor() async throws {
        let (repo, _) = try OrganismHostFixture.makeMultiLanguageRepo()
        defer { try? FileManager.default.removeItem(at: repo) }

        let host = OrganismTestHost(project: repo)
        let store = CodeOrganismStore(host: host)
        await store.build(root: repo)?.value
        XCTAssertNil(store.state.error)

        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        let stateData = try encoder.encode(store.state)
        let stateJSON = try XCTUnwrap(String(data: stateData, encoding: .utf8))

        let editor = try XCTUnwrap(Bundle.main.url(forResource: "index", withExtension: "html", subdirectory: "Editor"))
            .deletingLastPathComponent()
        _ = NSApplication.shared
        let configuration = WKWebViewConfiguration()
        configuration.websiteDataStore = .nonPersistent()
        let bridge = ArchitectureBridgeRecorder()
        configuration.userContentController.add(bridge, name: "bridge")
        let contract = try BridgeContract(contentsOf: editor.appendingPathComponent("js/bridge-contract.json"))
        configuration.userContentController.addUserScript(contract.userScript)
        let web = WKWebView(frame: NSRect(x: 0, y: 0, width: 1280, height: 820), configuration: configuration)
        let window = NSWindow(contentRect: web.frame, styleMask: [.titled], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.contentView = web
        defer {
            web.stopLoading()
            web.navigationDelegate = nil
            configuration.userContentController.removeScriptMessageHandler(forName: "bridge")
            window.contentView = nil
            window.close()
        }

        func waitUntil(_ seconds: TimeInterval, until done: () -> Bool) async {
            let end = Date().addingTimeInterval(seconds)
            while !done() && Date() < end {
                try? await Task.sleep(nanoseconds: 50_000_000)
            }
        }

        let loaded = ArchitecturePageLoad()
        web.navigationDelegate = loaded
        web.loadFileURL(editor.appendingPathComponent("index.html"), allowingReadAccessTo: editor)
        await waitUntil(45) { loaded.done }
        XCTAssertTrue(loaded.done, "shipping editor loaded")
        guard loaded.done else { return }

        let checkScript = """
        const rootPath = root;
        const orgState = JSON.parse(stateJSON);
        const snapPayload = {
            root: rootPath,
            snapshot: {
                views: [{ id: 'modules', nodes: [{ id: 'm:', kind: 'root', name: 'Repo' }], edges: [] }],
                coverage: {},
                metrics: {},
                deploymentHints: [],
                scannedAt: new Date().toISOString()
            }
        };
        window.showArchitecture(snapPayload);
        const orgBtn = document.querySelector('[data-arch-view="organism"]');
        if (!orgBtn) return JSON.stringify({ error: 'missing organism button' });
        orgBtn.click();
        window.setOrganismState(rootPath, orgState);

        // Wait up to 4s for lazy vendor/js/three.bundle.js to load into window.MVThree
        const start = Date.now();
        while (!window.MVThree && Date.now() - start < 4000) {
            await new Promise(r => setTimeout(r, 40));
        }

        const section = document.getElementById('arch-organism');
        const labelsBtn = section && section.querySelector('button[data-organism-control="labels"]');
        if (labelsBtn) {
            labelsBtn.click();
        }
        const labelsAfterToggle = labelsBtn ? labelsBtn.getAttribute('aria-pressed') : null;

        // Open source through mvBridge contract validation from the Organism view
        const firstFile = orgState.model.files[0];
        const sentOpen = window.mvBridge.send('arch', {
            action: 'organismOpenSource',
            snapshotId: orgState.currentSnapshotId,
            path: firstFile.filePath,
            line: 1
        }, 'bridge');

        const langPills = section ? section.querySelectorAll('.organism-precision-badge').length : 0;
        const atlasBtns = section ? Array.from(section.querySelectorAll('.organism-atlas-strip button')) : [];
        const atlasLayers = atlasBtns.length;
        const atlasLabels = atlasBtns.map(b => (b.textContent || '').trim());
        const atlasAllPressedInitially = atlasBtns.every(b => b.getAttribute('aria-pressed') === 'true');
        const atlasDistinctColors = new Set(atlasBtns.map(b => (b.style.getPropertyValue('--layer-color') || '').trim().toLowerCase()).filter(Boolean)).size;
        // Verify multi-select toggle: clicking one layer turns ONLY it off (plus All off), DEC-022
        const foundLayerBtn = atlasBtns.find(b => (b.textContent || '').trim() === 'Foundation');
        const allLayerBtn = atlasBtns.find(b => (b.textContent || '').trim() === 'All');
        let foundationAfterToggleOff = null;
        let allAfterFoundationOff = null;
        if (foundLayerBtn && allLayerBtn) {
            foundLayerBtn.click();
            foundationAfterToggleOff = foundLayerBtn.getAttribute('aria-pressed');
            allAfterFoundationOff = allLayerBtn.getAttribute('aria-pressed');
            allLayerBtn.click();
        }
        // Verify Security layer solo (via dblclick) renders Security & Trust Boundaries inspector view (DEC-019, DEC-022)
        const secLayerBtn = atlasBtns.find(b => (b.textContent || '').trim() === 'Security');
        let securityHeading = '';
        let transportWhileSecuritySolo = null;
        if (secLayerBtn) {
            secLayerBtn.dispatchEvent(new MouseEvent('dblclick', { bubbles: true, cancelable: true }));
            securityHeading = ((section && section.querySelector('.organism-hero-card h4')) || {}).textContent || '';
            const trBtn = atlasBtns.find(b => (b.textContent || '').trim() === 'Transport');
            transportWhileSecuritySolo = trBtn ? trBtn.getAttribute('aria-pressed') : null;
            if (allLayerBtn) allLayerBtn.click();
        }
        const panBtn = section && section.querySelector('button[data-organism-control="pan-mode"]');
        if (panBtn) panBtn.click();
        const panAfterToggle = panBtn ? panBtn.getAttribute('aria-pressed') : null;
        // Verify Shell / Peel / Inside Only mode switching, recursive Module -> File -> Function drill-down & Breadcrumbs (DEC-017, DEC-021, DEC-022)
        const peelBtn = section && section.querySelector('button[data-organism-control="peel-mode"]');
        if (peelBtn) peelBtn.click();
        const peelAfterToggle = peelBtn ? peelBtn.getAttribute('aria-pressed') : null;
        const insideBtn = section && section.querySelector('button[data-organism-control="inside-mode"]');
        if (insideBtn) insideBtn.click();
        const insideAfterToggle = insideBtn ? insideBtn.getAttribute('aria-pressed') : null;
        const insideBanner = section && section.querySelector('.organism-inside-banner');
        const insideBannerVisible = !!(insideBanner && !insideBanner.hidden);
        const insideBannerTitle = (insideBanner && insideBanner.querySelector('.organism-inside-title') || {}).textContent || '';
        const breadcrumbCount = insideBanner ? insideBanner.querySelectorAll('.organism-breadcrumbs .organism-crumb-btn').length : 0;
        const soloShellBtn = section && section.querySelector('button[data-organism-control="solo-shell-toggle"]');
        const soloShellInitial = soloShellBtn ? soloShellBtn.getAttribute('aria-pressed') : null;
        if (soloShellBtn) soloShellBtn.click();
        const soloShellAfterToggle = soloShellBtn ? soloShellBtn.getAttribute('aria-pressed') : null;
        // Drill deeper from Module -> File -> Function via Inspector buttons and verify breadcrumbs grow 2 -> 3 -> 4!
        let fileBreadcrumbCount = 0;
        let fnBreadcrumbCount = 0;
        const fileDiveBtn = section && Array.from(section.querySelectorAll('.organism-file-card button')).find(b => (b.textContent || '').includes('Inside'));
        if (fileDiveBtn) {
            fileDiveBtn.click();
            fileBreadcrumbCount = insideBanner ? insideBanner.querySelectorAll('.organism-breadcrumbs .organism-crumb-btn').length : 0;
            const fnDiveBtn = section && Array.from(section.querySelectorAll('.organism-item-row button')).find(b => (b.textContent || '').includes('Focus'));
            if (fnDiveBtn) {
                fnDiveBtn.click();
                fnBreadcrumbCount = insideBanner ? insideBanner.querySelectorAll('.organism-breadcrumbs .organism-crumb-btn').length : 0;
            }
        }
        const exitInsideBtn = section && section.querySelector('button[data-organism-control="exit-inside"]');
        if (exitInsideBtn) exitInsideBtn.click();
        const insideBannerHiddenAfterExit = !!(insideBanner && insideBanner.hidden);
        const shellBtn = section && section.querySelector('button[data-organism-control="shell-mode"]');
        const shellAfterExit = shellBtn ? shellBtn.getAttribute('aria-pressed') : null;
        // Return inspector to System Overview before asserting the 4 overview KPI tiles
        const overviewBackBtn = section && Array.from(section.querySelectorAll('.organism-inspector-head-actions button')).find(b => (b.textContent || '').includes('Overview'));
        if (overviewBackBtn && !overviewBackBtn.hidden) overviewBackBtn.click();
        // Verify Static Imports & Backbone toggles (DEC-018)
        const importsBtn = section && section.querySelector('button[data-organism-control="static-imports"]');
        if (importsBtn) importsBtn.click();
        const importsAfterToggle = importsBtn ? importsBtn.getAttribute('aria-pressed') : null;
        const backboneBtn = section && section.querySelector('button[data-organism-control="backbone-toggle"]');
        if (backboneBtn) backboneBtn.click();
        const backboneAfterToggle = backboneBtn ? backboneBtn.getAttribute('aria-pressed') : null;
        const hasNavHud = !!(section && section.querySelector('.organism-nav-hud'));
        const hasRevisionSelect = !!(section && section.querySelector('select[data-organism-control="revision-select"]'));
        const hasCompareSelect = !!(section && section.querySelector('select[data-organism-control="compare-revision-select"]'));
        const hasSearchInput = !!(section && section.querySelector('.organism-search-input'));
        const inspectorHeading = (section && section.querySelector('.organism-inspector-head h4') || {}).textContent || '';
        const kpiTiles = section ? section.querySelectorAll('.organism-kpi-tile').length : 0;
        // Verify collapsible sections never flex-shrink/clip and the inspector body scrolls when overflowing.
        const inspBody = section && section.querySelector('.organism-inspector-body');
        const openSections = section ? Array.from(section.querySelectorAll('details.organism-section[open]')) : [];
        const clippedSections = openSections.filter(d => d.scrollHeight > d.clientHeight + 2).length;
        let inspectorScrollable = false;
        if (inspBody) {
            const origMaxH = inspBody.style.maxHeight;
            inspBody.style.maxHeight = '220px';
            inspBody.scrollTop = 120;
            inspectorScrollable = inspBody.scrollHeight > inspBody.clientHeight && inspBody.scrollTop > 0;
            inspBody.style.maxHeight = origMaxH;
            inspBody.scrollTop = 0;
        }
        const archLegend = document.getElementById('arch-legend');
        const archLegendHidden = !archLegend || getComputedStyle(archLegend).display === 'none';
        const identityCard = section && section.querySelector('.organism-identity-card');
        const identityVisible = !!(identityCard && !identityCard.hidden);
        const hasCanvas = !!(section && section.querySelector('canvas'));
        const hasThree = !!(window.MVThree && window.MVThree.Scene && window.MVThree.OrbitControls);
        const visible = !!(section && !section.hidden);

        // Focus bar: search isolates its results, Active only, a signal stepped from the selection, and arrangements.
        const control = name => section && section.querySelector('[data-organism-control="' + name + '"]');
        const shown = () => { const stats = window.MVArchitecture.organism.getStats(); return stats ? stats.visibleModules : -1; };
        const pause = ms => new Promise(r => setTimeout(r, ms));
        const banner = section && section.querySelector('.organism-focus-banner');
        const bannerText = () => (banner && !banner.hidden) ? (banner.querySelector('.organism-focus-banner-text') || {}).textContent || '' : '';
        const focus = { errors: [], totalModules: orgState.model.modules.length };
        const onPageError = e => focus.errors.push(String(e && e.message || e));
        window.addEventListener('error', onPageError);
        try {
            focus.shownAtStart = shown();
            focus.bannerHiddenAtStart = !!(banner && banner.hidden);
            const searchInput = section.querySelector('.organism-search-input');
            searchInput.value = 'Charge';
            searchInput.dispatchEvent(new Event('input', { bubbles: true }));
            await pause(450);
            focus.searchBanner = bannerText();
            focus.shownWhileSearching = shown();
            focus.searchHits = section.querySelectorAll('.organism-search-hit').length;
            const handlerFile = orgState.model.files.find(f => f.filePath === 'internal/adapter/gateway.go');
            window.setOrganismContentSearch(rootPath, {
                snapshotId: orgState.currentSnapshotId, query: 'Charge', truncated: false, error: null,
                hits: [{ filePath: handlerFile.filePath, line: 6, count: 1, snippet: 'return payment.Handler{}.Charge()' }]
            });
            focus.contentHits = section.querySelectorAll('.organism-content-hit').length;
            focus.contentBanner = bannerText();
            focus.shownWithContentHit = shown();
            const firstHit = section.querySelector('.organism-search-hit');
            if (firstHit) firstHit.click();
            focus.bannerAfterOpeningHit = bannerText();
            focus.backToResults = !!Array.from(section.querySelectorAll('button')).find(b => (b.textContent || '').includes('Search results'));
            control('active-mark').click();
            control('focus-clear').click();
            focus.searchValueAfterClear = searchInput.value;
            focus.shownAfterClear = shown();
            control('active-only').click();
            focus.activeOnlyPressed = control('active-only').getAttribute('aria-pressed');
            focus.activeBanner = bannerText();
            focus.shownActiveOnly = shown();
            control('active-add-linked').click();
            focus.shownActiveWithLinked = shown();
            control('active-only').click();
            focus.shownAfterActiveOff = shown();
            control('signal-start').click();
            focus.signalBanner = bannerText();
            focus.shownSignalStart = shown();
            control('signal-next').click();
            focus.signalBannerNext = bannerText();
            control('focus-clear').click();
            focus.bannerHiddenAfterSignal = !!(banner && banner.hidden);
            const arrange = control('arrange-mode');
            focus.arrangeModes = Array.from(arrange.options).map(o => o.value);
            for (const mode of focus.arrangeModes) {
                arrange.value = mode;
                arrange.dispatchEvent(new Event('change', { bubbles: true }));
                await pause(60);
                focus['shownArranged_' + mode] = shown();
            }
            arrange.value = 'organs';
            arrange.dispatchEvent(new Event('change', { bubbles: true }));
            control('active-clear').click();
            focus.activeOnlyLabelAfterClear = (control('active-only').textContent || '').trim();
        } catch (e) {
            focus.errors.push('threw: ' + String(e && e.stack || e));
        }
        // Aim the saved camera through an actual member. The shell must win the same ray.
        const atlasChecks = [];
        const requireAtlas = (ok, message) => {
            if (!ok) throw new Error(message);
            atlasChecks.push(message);
        };
        const card = () => section.querySelector('.organism-hero-card[data-organ-id]');
        const groups = orgState.model.anatomy.organGroups;
        const single = groups.find(g => g.moduleIds.length === 1 && g.moduleIds.includes('mod:cmd/server'));
        const multi = groups.find(g => g.moduleIds.includes('mod:internal/payment'));
        const overview = () => { if (!overviewBackBtn.hidden) overviewBackBtn.click(); };
        const byId = (selector, id) => Array.from(section.querySelectorAll(selector)).find(el => !el.hidden && el.dataset.organId === id);
        const canvas = section.querySelector('canvas');
        const reachable = el => {
            const box = el.getBoundingClientRect();
            const top = document.elementFromPoint(box.x + box.width / 2, box.y + box.height / 2);
            return !!top && el.contains(top);
        };
        // Synthetic pointer IDs have no OS capture. Leave raycasting and the selection handlers intact.
        canvas.setPointerCapture = () => {};
        canvas.releasePointerCapture = () => {};
        labelsBtn.click();
        try {
            for (const theme of ['light', 'dark']) {
                document.documentElement.dataset.theme = theme;
                window.MVArchitecture.organism.setTheme();
                for (const group of [single, multi]) {
                    overview();
                    const label = theme + ' ' + group.name;
                    const target = orgState.layout.modulePositions[group.moduleIds[0]].position;
                    orgState.layout.camera = { target, position: { x: target.x, y: target.y || 0.001, z: target.z + group.radius * 5 + 12 }, fov: 50 };
                    orgState.model.snapshotId = label;
                    window.setOrganismState(rootPath, orgState);
                    const row = byId('.organism-search-hit[data-organ-id]', group.id);
                    row.click();
                    const summary = card().textContent;
                    requireAtlas(card().dataset.organId === group.id, label + ' outline');
                    const sections = Array.from(inspBody.querySelectorAll('.organism-section-title'), el => el.textContent);
                    requireAtlas(['Modules', 'Cells', 'Inputs and entry points', 'Outputs', 'State', 'Neighbors'].every(t => sections.includes(t))
                        && summary.includes('Inferred') && summary.includes(group.paths[0]), label + ' inspector');
                    const members = () => inspBody.querySelectorAll('.organism-section .organism-search-hit');
                    const count = members().length;
                    for (let i = 0; i < count; i++) {
                        members()[i].click();
                        inspBody.querySelector('.organism-organ-back').click();
                        if (card()?.dataset.organId !== group.id) throw new Error(label + ' return from row ' + i);
                    }
                    requireAtlas(count >= group.moduleIds.length + 1, label + ' inspect members and return');
                    overview();
                    const rect = canvas.getBoundingClientRect();
                    const point = { clientX: rect.left + rect.width / 2, clientY: rect.top + rect.height / 2, bubbles: true, pointerId: 1, pointerType: 'mouse' };
                    canvas.dispatchEvent(new PointerEvent('pointerdown', point));
                    canvas.dispatchEvent(new PointerEvent('pointerup', point));
                    requireAtlas(card()?.dataset.organId === group.id && card().textContent === summary, label + ' surface');
                    const chip = byId('.organism-label[data-organ-id]', group.id);
                    requireAtlas(chip && reachable(chip), label + ' label hit area');
                    overview();
                    chip.click();
                    requireAtlas(card()?.dataset.organId === group.id && card().textContent === summary, label + ' label');
                    control('open-cutaway').click();
                    const plane = section.querySelector('.organism-cutaway');
                    const cell = plane.querySelector('.organism-cut-cell');
                    requireAtlas(reachable(cell), label + ' cell hit area');
                    cell.click();
                    requireAtlas(!plane.hidden && cell.getAttribute('aria-pressed') === 'true' &&
                        inspBody.querySelector('.organism-hero-card h4')?.textContent === cell.textContent, label + ' cell');
                    const sourceButton = Array.from(inspBody.querySelectorAll('button')).find(b => b.textContent.includes('Open Source'));
                    sourceButton.click();
                    window.leaveArchitectureView();
                    window.showArchitecture(snapPayload);
                    requireAtlas(!plane.hidden && inspBody.querySelector('.organism-hero-card h4')?.textContent === cell.textContent,
                        label + ' return from source');
                    inspBody.querySelector('.organism-organ-back').click();
                    requireAtlas(card()?.dataset.organId === group.id && !plane.hidden, label + ' source and cell breadcrumb');
                    if (group === multi) {
                        const connection = plane.querySelector('[data-pick-kind="fileDependency"]');
                        requireAtlas(reachable(connection), label + ' connection hit area');
                        connection.click();
                        requireAtlas(inspBody.querySelectorAll('.organism-endpoint-btn').length === 2 &&
                            connection.getAttribute('aria-pressed') === 'true', label + ' internal connection');
                    } else {
                        const port = plane.querySelector('.organism-rim-port');
                        requireAtlas(reachable(port), label + ' port hit area');
                        port.click();
                        requireAtlas(inspBody.querySelector('[data-port-id]')?.dataset.portId === port.dataset.pickId, label + ' port');
                    }
                    plane.querySelector('[data-organism-control="close-cutaway"]').click();
                    requireAtlas(plane.hidden && card()?.dataset.organId === group.id && card().textContent === summary, label + ' restore');
                    overview();
                    requireAtlas(!!byId('.organism-search-hit[data-organ-id]', group.id), label + ' back to overview');
                }
            }
        } catch (e) {
            focus.errors.push('Atlas after ' + atlasChecks.at(-1) + ': ' + String(e) + ' ' + e.stack);
        }
        window.removeEventListener('error', onPageError);

        return JSON.stringify({
            atlasChecks,
            focus,
            visible,
            hasCanvas,
            hasThree,
            langPills,
            atlasLayers,
            atlasLabels,
            atlasAllPressedInitially,
            atlasDistinctColors,
            foundationAfterToggleOff,
            allAfterFoundationOff,
            securityHeading,
            transportWhileSecuritySolo,
            hasNavHud,
            hasRevisionSelect,
            hasCompareSelect,
            panAfterToggle,
            peelAfterToggle,
            insideAfterToggle,
            insideBannerVisible,
            insideBannerTitle,
            breadcrumbCount,
            fileBreadcrumbCount,
            fnBreadcrumbCount,
            soloShellInitial,
            soloShellAfterToggle,
            insideBannerHiddenAfterExit,
            shellAfterExit,
            importsAfterToggle,
            backboneAfterToggle,
            hasSearchInput,
            inspectorHeading,
            kpiTiles,
            clippedSections,
            inspectorScrollable,
            archLegendHidden,
            identityVisible,
            labelsAfterToggle,
            sentOpen
        });
        """

        var jsResult: Result<Any, Error>?
        web.callAsyncJavaScript(
            checkScript,
            arguments: ["root": repo.standardizedFileURL.path, "stateJSON": stateJSON],
            in: nil,
            in: .page
        ) { jsResult = $0 }
        await waitUntil(30) { jsResult != nil }

        let raw = try XCTUnwrap(jsResult, "organism WebKit check finished").get()
        let jsonText = try XCTUnwrap(raw as? String)
        let report = try XCTUnwrap(JSONSerialization.jsonObject(with: Data(jsonText.utf8)) as? [String: Any])

        XCTAssertEqual(report["visible"] as? Bool, true, "Organism view container is visible: \(jsonText)")
        XCTAssertEqual(report["hasThree"] as? Bool, true, "Three.js + OrbitControls loaded from local vendor bundle: \(jsonText)")
        XCTAssertEqual(report["hasCanvas"] as? Bool, true, "Organism mounted rendering canvas: \(jsonText)")
        XCTAssertGreaterThanOrEqual(report["langPills"] as? Int ?? 0, 2, "Language precision pills rendered: \(jsonText)")
        XCTAssertGreaterThanOrEqual(report["atlasLayers"] as? Int ?? 0, 7, "Engineering layer buttons rendered: \(jsonText)")

        XCTAssertEqual((report["atlasChecks"] as? [String])?.count, 56, "Both themes and both group sizes")

        // Focus bar, driven in the page as a person would.
        let focus = try XCTUnwrap(report["focus"] as? [String: Any], "focus report: \(jsonText)")
        let focusText = String(describing: focus)
        func shown(_ key: String) -> Int { focus[key] as? Int ?? -1 }
        let total = shown("totalModules")
        XCTAssertEqual(focus["errors"] as? [String], [], "The focus bar runs without a page error")
        XCTAssertGreaterThan(total, 2, focusText)
        XCTAssertEqual(shown("shownAtStart"), total, "Everything is shown before any focus: \(focusText)")
        XCTAssertEqual(focus["bannerHiddenAtStart"] as? Bool, true, focusText)
        XCTAssertTrue((focus["searchBanner"] as? String ?? "").contains("Search \"Charge\""), "The search says what it isolated: \(focusText)")
        XCTAssertEqual(shown("shownWhileSearching"), 1, "Only the module that holds the Charge function stays: \(focusText)")
        XCTAssertGreaterThanOrEqual(shown("searchHits"), 1, focusText)
        XCTAssertEqual(shown("contentHits"), 1, "A file found by its text is listed: \(focusText)")
        XCTAssertTrue((focus["contentBanner"] as? String ?? "").contains("by its text"), focusText)
        XCTAssertEqual(shown("shownWithContentHit"), 2, "The module of the file found by its text joins the result: \(focusText)")
        XCTAssertTrue((focus["bannerAfterOpeningHit"] as? String ?? "").contains("Search"), "Opening a result keeps the search: \(focusText)")
        XCTAssertEqual(focus["backToResults"] as? Bool, true, focusText)
        XCTAssertEqual(focus["searchValueAfterClear"] as? String, "", "Show everything empties the search field: \(focusText)")
        XCTAssertEqual(shown("shownAfterClear"), total, focusText)
        XCTAssertEqual(focus["activeOnlyPressed"] as? String, "true", focusText)
        XCTAssertTrue((focus["activeBanner"] as? String ?? "").contains("Active"), focusText)
        XCTAssertEqual(shown("shownActiveOnly"), 1, "Active only shows the one marked element with its module: \(focusText)")
        XCTAssertGreaterThan(shown("shownActiveWithLinked"), 1, "Its linked elements join the Active set: \(focusText)")
        XCTAssertEqual(shown("shownAfterActiveOff"), total, focusText)
        XCTAssertTrue((focus["signalBanner"] as? String ?? "").contains("Signal from"), focusText)
        XCTAssertEqual(shown("shownSignalStart"), 1, "Nothing is reached from the Charge function, so a signal from it leaves only its module: \(focusText)")
        XCTAssertEqual(focus["bannerHiddenAfterSignal"] as? Bool, true, focusText)
        XCTAssertEqual(focus["arrangeModes"] as? [String], ["organs", "systems", "static", "runtime", "events"], focusText)
        for mode in ["organs", "systems", "static", "runtime", "events"] {
            XCTAssertEqual(shown("shownArranged_" + mode), total, "Arranged by \(mode), every module is drawn: \(focusText)")
        }
        let searchQueries = bridge.messages
            .compactMap { ($0["type"] as? String) == "arch" ? $0["payload"] as? [String: Any] : nil }
            .filter { ($0["action"] as? String) == "organismSearchContent" }
            .compactMap { $0["query"] as? String }
        XCTAssertTrue(searchQueries.contains("Charge"), "The page asked the app to search inside the files: \(bridge.messages)")
        XCTAssertEqual(searchQueries.last, "", "Clearing the search clears the text search too: \(searchQueries)")
        let atlasLabels = (report["atlasLabels"] as? [String]) ?? []
        XCTAssertTrue(atlasLabels.contains("Interface") && atlasLabels.contains("Transport") && atlasLabels.contains("Data") && atlasLabels.contains("Security"), "Engineering & Security layer labels present: \(atlasLabels)")
        XCTAssertEqual(report["atlasAllPressedInitially"] as? Bool, true, "All top-bar layer filters start enabled alongside All (DEC-022): \(jsonText)")
        XCTAssertEqual(report["atlasDistinctColors"] as? Int, report["atlasLayers"] as? Int, "Every top-bar layer filter has a distinct color (DEC-022): \(jsonText)")
        XCTAssertEqual(report["foundationAfterToggleOff"] as? String, "false", "Clicking one layer filter turns it off independently: \(jsonText)")
        XCTAssertEqual(report["allAfterFoundationOff"] as? String, "false", "Disabling a single layer switches All filter off: \(jsonText)")
        XCTAssertEqual(report["securityHeading"] as? String, "Security & Trust Boundaries", "Soloing Security renders Security Inspector overview: \(jsonText)")
        XCTAssertEqual(report["transportWhileSecuritySolo"] as? String, "false", "Soloing Security disables other layer filters: \(jsonText)")
        XCTAssertFalse(atlasLabels.contains("Circulatory") || atlasLabels.contains("Lymphatic") || atlasLabels.contains("Nutrient") || atlasLabels.contains("Skeleton"), "Biological layer jargon removed: \(atlasLabels)")
        XCTAssertEqual(report["hasNavHud"] as? Bool, true, "Pan/orbit/zoom navigation HUD rendered: \(jsonText)")
        XCTAssertEqual(report["hasRevisionSelect"] as? Bool, true, "Revision/branch selector rendered in primary toolbar: \(jsonText)")
        XCTAssertEqual(report["hasCompareSelect"] as? Bool, true, "Compare vs branch/commit selector rendered in primary toolbar: \(jsonText)")
        XCTAssertEqual(report["panAfterToggle"] as? String, "true", "Move/Pan mode toggle updated aria-pressed: \(jsonText)")
        XCTAssertEqual(report["peelAfterToggle"] as? String, "true", "Peel shell mode toggle updated aria-pressed: \(jsonText)")
        XCTAssertEqual(report["insideAfterToggle"] as? String, "true", "Inside Only mode toggle updated aria-pressed: \(jsonText)")
        XCTAssertEqual(report["insideBannerVisible"] as? Bool, true, "Inside Only floating banner shown when entering module interior: \(jsonText)")
        XCTAssertTrue((report["insideBannerTitle"] as? String ?? "").contains("Inside:"), "Inside banner names focused module: \(jsonText)")
        XCTAssertGreaterThanOrEqual(report["breadcrumbCount"] as? Int ?? 0, 2, "Breadcrumbs show System -> Module hierarchy: \(jsonText)")
        XCTAssertGreaterThanOrEqual(report["fileBreadcrumbCount"] as? Int ?? 0, 3, "Drilling into File updates breadcrumbs to System -> Module -> File: \(jsonText)")
        XCTAssertGreaterThanOrEqual(report["fnBreadcrumbCount"] as? Int ?? 0, 4, "Drilling into Function updates breadcrumbs to System -> Module -> File -> Function: \(jsonText)")
        XCTAssertEqual(report["soloShellInitial"] as? String, "true", "Shell Outline with interfaces defaults ON when entering Inside mode: \(jsonText)")
        XCTAssertEqual(report["soloShellAfterToggle"] as? String, "false", "Shell Outline toggle inside Inside mode switches cleanly: \(jsonText)")
        XCTAssertEqual(report["insideBannerHiddenAfterExit"] as? Bool, true, "Exiting Inside Only hides floating banner: \(jsonText)")
        XCTAssertEqual(report["shellAfterExit"] as? String, "true", "Exiting Inside Only restores Shell mode: \(jsonText)")
        XCTAssertEqual(report["importsAfterToggle"] as? String, "false", "Static Imports toggle updated aria-pressed: \(jsonText)")
        XCTAssertEqual(report["backboneAfterToggle"] as? String, "false", "Backbone toggle updated aria-pressed: \(jsonText)")
        XCTAssertEqual(report["hasSearchInput"] as? Bool, true, "Quick search input rendered inside System Inspector: \(jsonText)")
        XCTAssertEqual(report["inspectorHeading"] as? String, "System Inspector", "System Inspector heading rendered: \(jsonText)")
        XCTAssertGreaterThanOrEqual(report["kpiTiles"] as? Int ?? 0, 4, "KPI metric tiles rendered in System Inspector: \(jsonText)")
        XCTAssertEqual(report["clippedSections"] as? Int, 0, "Collapsible sections must not be flex-shrunk or clipped: \(jsonText)")
        XCTAssertEqual(report["inspectorScrollable"] as? Bool, true, "System Inspector body must scroll vertically when content overflows: \(jsonText)")
        XCTAssertEqual(report["archLegendHidden"] as? Bool, true, "2D graph legend hidden in Organism mode: \(jsonText)")
        XCTAssertEqual(report["identityVisible"] as? Bool, true, "System identity card rendered: \(jsonText)")
        XCTAssertEqual(report["labelsAfterToggle"] as? String, "false", "Labels toggle updated aria-pressed: \(jsonText)")
        XCTAssertEqual(report["sentOpen"] as? Bool, true, "organismOpenSource passed mvBridge contract: \(jsonText)")

        let hasOpenSource: () -> Bool = {
            bridge.messages.contains { msg in
                (msg["type"] as? String) == "arch"
                    && ((msg["payload"] as? [String: Any])?["action"] as? String) == "organismOpenSource"
            }
        }
        await waitUntil(5) { hasOpenSource() }
        XCTAssertTrue(
            hasOpenSource(),
            "WebViewBridge received organismOpenSource from shipping editor: \(bridge.messages)"
        )
        try await checkMessageRoute(web: web, bridge: bridge)
        try await checkSystemOverlays(web: web, bridge: bridge)
        try await checkExecution(web: web, bridge: bridge)
        try await checkReadableShell(web: web, window: window)
    }

    /// Readable Shell view (REQ-005): nothing written over the stage covers another label or a panel, at two window
    /// sizes, in both themes, across camera steps and with systems, routes and an organ picked.
    @MainActor
    private func checkReadableShell(web: WKWebView, window: NSWindow) async throws {
        let fixture = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
            .appendingPathComponent("Tests/Fixtures/OrganismSystems")
        let repo = FileManager.default.temporaryDirectory.appendingPathComponent("mv-shell-\(UUID().uuidString)")
        try await Task.detached { try FileManager.default.copyItem(at: fixture, to: repo) }.value
        defer { try? FileManager.default.removeItem(at: repo) }
        let store = CodeOrganismStore(host: OrganismTestHost(project: repo))
        await store.build(root: repo)?.value
        XCTAssertNil(store.state.error)
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        let state = try XCTUnwrap(String(data: encoder.encode(store.state), encoding: .utf8))
        let script = """
        try {
            window.showArchitecture({root, snapshot: {views: [{id: 'modules', nodes: [{id: 'm:', kind: 'root', name: 'Shop'}], edges: []}],
                coverage: {}, metrics: {}, deploymentHints: [], scannedAt: new Date().toISOString()}});
            document.querySelector('[data-arch-view="organism"]').click();
            document.documentElement.dataset.theme = theme;
            window.setOrganismState(root, JSON.parse(json));
            window.MVArchitecture.organism.setTheme();
            const view = document.getElementById('arch-organism');
            const stage = view.querySelector('.organism-stage-wrap');
            // A frame of the page, where the page is drawing; the wait alone where it is not.
            let drawn = 0;
            const settle = async () => {
                await Promise.race([new Promise(r => requestAnimationFrame(() => { drawn += 1; r(); })), new Promise(r => setTimeout(r, 300))]);
                await new Promise(r => setTimeout(r, 350));
            };
            const shown = el => !el.hidden && el.getClientRects().length && getComputedStyle(el).visibility !== 'hidden';
            const box = el => { const r = el.getBoundingClientRect(); return { l: r.left, t: r.top, r: r.right, b: r.bottom, name: (el.className + ' ' + el.textContent).slice(0, 60) }; };
            const cross = (a, b) => a.l < b.r - 0.5 && a.r > b.l + 0.5 && a.t < b.b - 0.5 && a.b > b.t + 0.5;
            const problems = [];
            let frames = 0, organNames = 0, routeLines = 0;
            function count(tag) {
                frames += 1;
                const labels = Array.from(stage.querySelectorAll('.organism-label, .organism-system-map .organism-route-label')).filter(shown).map(box);
                const host = stage.firstElementChild;
                const panels = Array.from(stage.children).filter(el => el !== host && shown(el)).map(box).filter(p => p.r - p.l > 6 && p.b - p.t > 6);
                const edge = stage.getBoundingClientRect();
                organNames += stage.querySelectorAll('.organism-label.is-region-organ:not([hidden])').length;
                for (let i = 0; i < labels.length; i++) {
                    const a = labels[i];
                    if (a.l < edge.left - 0.5 || a.r > edge.right + 0.5 || a.t < edge.top - 0.5 || a.b > edge.bottom + 0.5) problems.push(tag + ': outside the view: ' + a.name);
                    for (const p of panels) if (cross(a, p)) problems.push(tag + ': on a panel: ' + a.name + ' / ' + p.name);
                    for (let j = i + 1; j < labels.length; j++) if (cross(a, labels[j])) problems.push(tag + ': ' + a.name + ' / ' + labels[j].name);
                }
                // A quiet route has no label: every label of the system map belongs to a stub, a lit or the current route.
                const lines = Array.from(stage.querySelectorAll('.organism-system-map .organism-route-line')).filter(el => !el.hidden);
                const named = Array.from(stage.querySelectorAll('.organism-system-map .organism-route-label')).filter(el => !el.hidden).length;
                const mayName = lines.filter(el => el.matches('.is-stub, .is-lit, .is-current')).length;
                routeLines += lines.length;
                if (named > mayName) { problems.push(tag + ': ' + named + ' route labels for ' + mayName + ' named routes'); }
            }
            const nav = text => Array.from(view.querySelectorAll('.organism-nav-btn')).find(b => b.textContent.trim() === text);
            async function sweep(tag) {
                for (const step of ['', '+', '+', '←', '↑', '−', '−', '−', '→', '→', '↓', '⌖ Fit']) {
                    if (step) nav(step).click();
                    await settle();
                    count(tag + ' ' + (step || 'start'));
                }
            }
            const labelsOn = view.querySelector('button[data-organism-control="labels"]');
            if (labelsOn.getAttribute('aria-pressed') === 'false') labelsOn.click();
            view.querySelector('[data-organism-control="system-index"]').click();
            view.querySelector('[data-full-anatomy]').click();
            await settle();
            await sweep('all systems');
            view.querySelector('[data-legend-system="nervous"]').click();
            await new Promise(r => setTimeout(r, 1800));
            await sweep('one system');
            view.querySelector('[data-legend-system="nervous"]').click();
            await new Promise(r => setTimeout(r, 1800));
            view.querySelector('[data-organism-control="system-index"]').click();
            for (const id of ['exchange', 'transport']) {
                view.querySelector('.organism-inspector-body [data-system-view="' + id + '"]').click();
                await settle();
                await sweep(id + ' routes');
                view.querySelector('[data-organism-control="system-index"]').click();
            }
            const organ = stage.querySelector('.organism-label.is-region-organ:not([hidden])');
            if (organ) { organ.click(); await settle(); await sweep('organ selected'); }
            return JSON.stringify({ frames, drawn, organNames, routeLines, problems: problems.slice(0, 8), count: problems.length });

        } catch (error) {
            return JSON.stringify({ error: String(error) + " · " + error.stack });
        }
        """
        let original = window.frame
        defer { window.setFrame(original, display: false) }
        for (size, theme) in [(NSSize(width: 1500, height: 800), "dark"), (NSSize(width: 1100, height: 700), "light")] {
            window.setContentSize(size)
            web.frame = NSRect(origin: .zero, size: size)
            let text: String = try await withCheckedThrowingContinuation { continuation in
                web.callAsyncJavaScript(script, arguments: ["root": repo.path, "json": state, "theme": theme], in: nil, in: .page) { result in
                    continuation.resume(with: result.map { $0 as? String ?? "{}" })
                }
            }
            let report = try XCTUnwrap(JSONSerialization.jsonObject(with: Data(text.utf8)) as? [String: Any])
            let label = "\(Int(size.width))x\(Int(size.height)) \(theme): \(text)"
            XCTAssertNil(report["error"], label)
            XCTAssertEqual(report["count"] as? Int, 0, "Labels over labels, panels or the edge of the view, " + label)
            XCTAssertEqual(report["frames"] as? Int, 60, label)
            XCTAssertGreaterThan(report["organNames"] as? Int ?? 0, 60, "Organs are named in the views that were counted, " + label)
            XCTAssertGreaterThan(report["routeLines"] as? Int ?? 0, 0, "Routes were drawn in the views that were counted, " + label)
        }
    }

    @MainActor
    private func checkExecution(web: WKWebView, bridge: ArchitectureBridgeRecorder) async throws {
        let fixture = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
            .appendingPathComponent("Tests/Fixtures/OrganismExecution")
        let repo = FileManager.default.temporaryDirectory.appendingPathComponent("mv-execution-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: repo) }
        let (sha, scenario) = try await Task.detached {
            try FileManager.default.copyItem(at: fixture, to: repo)
            try OrganismHostFixture.git(["init", "-q"], in: repo)
            try OrganismHostFixture.git(["add", "."], in: repo)
            try OrganismHostFixture.git(["-c", "user.name=Test", "-c", "user.email=test@example.com", "commit", "-qm", "Fixture"], in: repo)
            let path = "services/worker/tasks.ts"
            let site = ProcessGraph.Source(path: path, line: 4, endLine: 4)
            let nodes = ["start", "quote", "reserve", "wait"].map { id in
                ProcessGraph.Node(id: id, kind: id == "start" ? .fork : id == "wait" ? .join : .action,
                                  details: .init(title: id, explanation: "Promise.all", input: "", output: ""), sources: [site])
            }
            let edges = ["quote", "reserve"].flatMap { id in
                [ProcessGraph.Edge(id: id, ends: .init(from: "start", to: id), kind: .parallel, label: "Start", sources: [site]),
                 ProcessGraph.Edge(id: id + "-done", ends: .init(from: id, to: "wait"), label: "Fulfilled", sources: [site])]
            }
            let graph = ProcessGraph(summary: .init(title: "Saved check", question: "What can run together?", takeaway: "Both"), nodes: nodes, edges: edges)
            let inspected = try ProcessGraphSource.inspect(graph, root: repo, allowedPaths: [path])
            return (try OrganismHostFixture.git(["rev-parse", "HEAD"], in: repo),
                    ProcessScenario(graph: graph, signatures: inspected.signatures, sourceHashes: inspected.hashes))
        }.value
        var snapshot = ArchitectureSnapshot(views: [], coverage: [:], deploymentHints: [], scannedAt: Date())
        snapshot.processGraphs = [scenario]
        let host = OrganismTestHost(project: repo, snapshot: snapshot)
        let store = CodeOrganismStore(host: host)
        await store.build(mode: "commit", gitRevision: sha, root: repo)?.value
        XCTAssertNil(store.state.error)
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        let json = try XCTUnwrap(String(data: encoder.encode(store.editorState), encoding: .utf8))
        let base: Int64 = 1_700_000_000_000_000_000
        let trace = "0123456789abcdef0123456789abcdef"
        let operations = [("INSERT", 6, "42", "v1"), ("UPDATE", 10, "42", "v2"),
                          ("SELECT", 9, "17", "v2"), ("SELECT", 10, "42", "v2"), ("SELECT", 10, "42", "")]
        var spans = operations.enumerated().map { i, op in
            let start = base + Int64(i) * 10_000_000
            let path = i < 2 ? "services/orders/write.ts" : "services/worker/read.ts"
            return OrganismHostFixture.makeSpan(traceId: trace, spanId: "aaaa00000000000\(i + 1)",
                name: op.0, startNs: start, endNs: start + 5_000_000, attributes: [
                    OrganismHostFixture.strAttr("code.file.path", path),
                    OrganismHostFixture.intAttr("code.line.number", op.1),
                    OrganismHostFixture.strAttr("db.namespace", "shop"),
                    OrganismHostFixture.strAttr("db.collection.name", "sales.orders"),
                    OrganismHostFixture.strAttr("db.operation.name", op.0),
                    OrganismHostFixture.strAttr("markview.state.key", "order_id=" + op.2),
                    OrganismHostFixture.strAttr("markview.state.version", op.3),
                    OrganismHostFixture.boolAttr("markview.state.committed", i < 2)
                ])
        }
        spans.append(OrganismHostFixture.makeSpan(traceId: trace, spanId: "aaaa000000000006",
            name: "Identity check", startNs: base + 60_000_000, endNs: base + 65_000_000, attributes: [
                OrganismHostFixture.strAttr("code.file.path", "services/pricing/quote.ts"),
                OrganismHostFixture.intAttr("code.line.number", 13),
                OrganismHostFixture.strAttr("markview.guard.rule", "authenticate")
            ]))
        let bundle = try OrganismHostFixture.writeBundle(in: repo, name: "run", manifest: [
            "schemaVersion": 1, "gitCommit": sha, "recordingId": "rows", "name": "Row history"
        ], spans: ["resourceSpans": [["resource": ["attributes": [OrganismHostFixture.strAttr("service.name", "fixture")]],
                                      "scopeSpans": [["spans": spans]]]]])
        await store.importTrace(bundleURL: bundle, root: repo)?.value
        XCTAssertNil(store.state.error)
        let recorded = try XCTUnwrap(String(data: encoder.encode(store.editorState), encoding: .utf8))
        let before = bridge.messages.count
        let script = """
        try {
            const require = (ok, label) => { if (!ok) throw new Error(label); };
            window.showArchitecture({root, snapshot: {views: [{id: 'modules', nodes: [{id: 'm:', kind: 'root', name: 'Execution'}], edges: []}],
                coverage: {}, metrics: {}, deploymentHints: [], scannedAt: new Date().toISOString()}});
            document.querySelector('[data-arch-view="organism"]').click();
            const view = document.getElementById('arch-organism');
            const body = view.querySelector('.organism-inspector-body');
            const get = selector => body.querySelector(selector);
            const all = selector => Array.from(body.querySelectorAll(selector));
            const choose = layer => {
                view.querySelector('[data-organism-control="system-index"]').click();
                get('[data-system-view="' + layer + '"]').click();
            };
            const open = (kind, name) => {
                const row = all('[data-system-site][data-mechanism="' + kind + '"]').find(el => el.textContent.includes(name));
                require(row, kind + ' · ' + name);
                row.click();
            };
            for (const theme of ['light', 'dark']) {
                document.documentElement.dataset.theme = theme;
                window.MVArchitecture.organism.setTheme();
                window.setOrganismState(root, JSON.parse(json));
                choose('control');
                open('ProcessGraph', 'Saved check');
                require(all('[data-control-lane]').length === 2 && get('[data-control-action="Join"]').textContent.includes('Fulfilled'), 'Graph lanes');
                choose('control');
                open('Registration', '/check');
                get('[data-follow-operation="check"]').click();
                const lanes = all('[data-control-lane]');
                require(lanes.length === 3 && lanes[0].getBoundingClientRect().left !== lanes[1].getBoundingClientRect().left, 'Separate lanes');
                require(get('[data-control-action="Join"]').textContent.includes('every input') &&
                    get('[data-control-action="Wait"]') && get('[data-control-action="Resume"]') &&
                    get('[data-control-action="Enqueue"]') && body.textContent.includes('Otherwise'), 'Control operations');
                get('[data-control-action="Decision"] button').click();
                get('[data-follow-operation="quote"]').click();
                require(view.querySelector('[data-system-marker="control"].is-current')?.textContent.includes('quote'), 'Nested call stays selected');
                get('[data-control-action="Return"] button').click();
                get('.organism-path-back').click();
                require(get('[data-control-action="Join"]'), 'Return to handler');
                choose('state');
                open('Database', 'sales.orders');
                require(all('[data-access="Read"]').length === 2 && all('[data-access="Write"]').length === 2 &&
                    body.textContent.includes('COMMIT') && body.textContent.includes('Owner · orders'), 'Shared, owned table');
                get('[data-state-operation="INSERT"]').click();
                get('[data-state-operation="SELECT"]').click();
                get('[data-follow-operation*="setInterval"]').click();
                get('[data-system-point="Registration"]').click();
                get('.organism-path-back').click();
                all('button').find(el => el.textContent === 'Model row versions').click();
                const fields = all('[data-version-input]');
                require(get('[data-row-key="order_id=42"]').textContent.includes('Version unknown'), 'Unknown version');
                ['v1','v2','v2','v2'].forEach((v,i) => { fields[i].value = v; });
                fields[3].dispatchEvent(new Event('input', {bubbles:true}));
                require(all('[data-causal-writer]').length === 1 && get('[data-causal-writer]').dataset.rowKey === 'order_id=42' &&
                    get('[data-causal-writer]').textContent.includes('Simulated') && get('[data-causal-writer]').textContent.includes('UPDATE'), 'Version choice');
                fields[0].value = 'v2';
                fields[0].dispatchEvent(new Event('input', {bubbles:true}));
                require(!get('[data-causal-writer]') && body.textContent.includes('Ambiguous committed version'), 'Competing writes');
                choose('state');
                open('File', 'last-order.txt');
                require(get('[data-access="Subscribe"]') && get('[data-access="Write"]') && get('[data-access="Read"]'), 'File directions');
                choose('exchange');
                open('UI', 'click');
                require(body.textContent.includes('refreshQuote') && body.textContent.includes('DOM event'), 'UI receptor');
                choose('exchange');
                open('Process', 'spawn');
                require(body.textContent.includes('quote') && body.textContent.includes('Launch arguments'), 'Process exit');
                choose('exchange');
                open('File', 'fs.watch');
                require(body.textContent.includes('reload') &&
                    get('[data-exchange-direction="inbound"]').textContent.includes('last-order.txt'), 'File event');
                choose('exchange');
                open('HTTP', 'In · GET /preview');
                require(get('[data-port-checks="0"]')?.textContent.includes('No check located') &&
                    !get('[data-guard-rule]'), 'Unrelated helper does not protect preview');
                choose('exchange');
                open('HTTP', 'In · POST /price');
                const guardRows = () => all('[data-guard-rule]');
                require(get('[data-exchange-direction="inbound"]')?.textContent.includes('pricing · price') &&
                    guardRows().map(el => el.dataset.guardRule).join() === 'validatePayload,authenticate,authorize', 'Price guards');
                require(['HTTP 400','HTTP 401','HTTP 403'].every((status, i) => guardRows()[i].textContent.includes(status)), 'Denials');
                get('[data-system-point="Handler"]').click();
                get('[data-rejection="authenticate"]').click();
                get('[data-follow-operation="price"]').click();
                require(get('[data-control-action="Send"]'), 'Explore handler');
                get('.organism-path-back').click();
                get('[data-follow-operation^="validatePayload"]').click();
                get('[data-follow-operation^="authenticate"]').click();
                get('[data-follow-operation^="authorize"]').click();
                require(get('[data-guard-rule="authorize"]') && body.textContent.includes('Protected operations'), 'Accepted path');
                get('[data-follow-operation*="quotes.example"]').click();
                const exit = get('[data-exchange-direction="outbound"]');
                require(exit && ['quotes.example','JSON.stringify(input)','QuoteRequest','opaque','pricing'].every(v =>
                    exit.textContent.includes(v)), 'Opaque HTTP endpoint');
                get('[data-system-point="outbound"]').click();
                get('[data-exchange-type="QuoteRequest"]').click();
                get('[data-follow-operation^="In · Response"]').click();
                require(get('[data-exchange-direction="inbound"]')?.textContent.includes('JSON · quote: Quote'), 'Returned quote');
                get('[data-system-point="inbound"]').click();
                get('[data-exchange-type="Quote"]').click();
                get('.organism-path-back').click();
                get('[data-follow-operation="In · POST /price"]').click();
                require(get('[data-port-checks="3"]'), 'Trace exit back to entry');
                const replies = all('[data-follow-operation="Out · Response · POST /price"]');
                require(replies.length === 4 && replies[3].textContent.includes('quote'), 'Three exits and the successful reply');
                replies[3].click();
                require(get('[data-exchange-direction="outbound"]')?.textContent.includes('HTTP client'), 'Server reply to initiator');
                get('[data-system-point="outbound"]').click();
                choose('protection');
                const pricing = all('.organism-search-hit').find(item =>
                    item.textContent.includes('pricing') && item.textContent.includes('Organ'));
                pricing.click();
                get('[data-organism-control="open-cutaway"]').click();
                const port = Array.from(view.querySelectorAll('[data-pick-kind="organPort"]'))
                    .find(el => el.textContent.includes('HTTP · POST /price'));
                require(port, 'Pricing membrane');
                port.click();
                require(get('[data-port-id]') && get('[data-port-checks="3"]'), 'Membrane port checks');
                const cell = Array.from(view.querySelectorAll('[data-cell-systems]')).find(el =>
                    el.textContent === 'price' && el.dataset.participating?.includes('Protection'));
                require(cell, 'Pricing cell with protection');
                cell.click();
                open('Authentication', 'authenticate');
                get('[data-system-point="Check"]').click();
                get('[data-full-anatomy]').click();
                window.setOrganismState(root, JSON.parse(recorded));
                choose('state');
                open('Database', 'sales.orders');
                const link = get('[data-causal-writer]');
                require(all('[data-causal-writer]').length === 1 && link.dataset.causalWriter.endsWith('0002') &&
                    link.textContent.includes('Observed · span attributes') && link.textContent.includes('0004') &&
                    all('[data-row-key="order_id=42"]').length === 2 && body.textContent.includes('Version unknown'), 'Observed provenance');
                choose('control');
                const occurrences = all('[data-occurrence]');
                require(new Set(occurrences.map(el => el.dataset.occurrence)).size === 6, 'Repeated calls stay distinct');
                occurrences[4].click();
                require(body.textContent.includes('SELECT') && body.textContent.includes('0005'), 'Selected occurrence');
                choose('protection');
                require(body.textContent.includes('1 of 3 sites'), 'Reached count');
                const hits = Array.from(view.querySelectorAll('[data-reached="true"]'));
                require(hits.length === 1 && hits[0].textContent.includes('Authentication') &&
                    view.querySelectorAll('[data-reached="false"]').length === 2, 'Recorded and source markers');
                hits[0].click();
                require(get('[data-guard-origin="recorded"]') && get('[data-guard-span]'), 'Reached marker opens evidence');
                get('[data-guard-span]').click();
                require(body.textContent.includes('0006') && get('[data-system-site="protection"]'), 'Span to guard');
                choose('exchange');
                open('HTTP', 'In · POST /price');
                require(all('[data-guard-origin="code"]').length === 2 && all('[data-guard-origin="recorded"]').length === 1 &&
                    get('[data-guard-origin="recorded"]').dataset.guardRule === 'authenticate', 'Code guards remain visible as context');
                choose('control');
                get('[data-full-anatomy]').click();
            }
            return 'passed';
        } catch (error) { return String(error) + ' · ' + error.stack; }
        """
        let result: String = try await withCheckedThrowingContinuation { continuation in
            web.callAsyncJavaScript(script, arguments: ["root": repo.path, "json": json, "recorded": recorded], in: nil, in: .page) { result in
                continuation.resume(with: result.map { $0 as? String ?? "No result" })
            }
        }
        XCTAssertEqual(result, "passed")
        let opens = bridge.messages.dropFirst(before).compactMap { $0["payload"] as? [String: Any] }
            .filter { ($0["action"] as? String) == "organismOpenSource" }
        let expected = [("worker/tasks.ts", 3), ("worker/tasks.ts", 12), ("orders/write.ts", 6), ("worker/read.ts", 9), ("worker/read.ts", 3),
                        ("pricing/quote.ts", 9), ("pricing/quote.ts", 14), ("pricing/quote.ts", 19), ("pricing/quote.ts", 1),
                        ("pricing/quote.ts", 20), ("pricing/quote.ts", 4),
                        ("pricing/quote.ts", 21), ("pricing/quote.ts", 13)]
        XCTAssertEqual(opens.count, 2 * expected.count)
        for (index, message) in opens.enumerated() {
            let site = expected[index % expected.count]
            XCTAssertEqual(message["snapshotId"] as? String, store.state.currentSnapshotId)
            XCTAssertEqual(message["path"] as? String, "services/" + site.0)
            XCTAssertEqual(message["line"] as? Int, site.1)
        }
        try await checkScenarioTimeline(web: web, bridge: bridge, store: store, repo: repo, commit: json, recorded: recorded)
    }

    @MainActor
    private func checkScenarioTimeline(web: WKWebView, bridge: ArchitectureBridgeRecorder, store: CodeOrganismStore,
                                       repo: URL, commit: String, recorded: String) async throws {
        let path = "services/pricing/quote.ts"
        try await Task.detached {
            let file = repo.appendingPathComponent(path)
            let source = try String(contentsOf: file, encoding: .utf8)
            try ("// Working copy\n\n" + source).write(to: file, atomically: true, encoding: .utf8)
        }.value
        await store.build(mode: "live", gitRevision: nil, root: repo)?.value
        XCTAssertNil(store.state.error)
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        let live = try XCTUnwrap(String(data: encoder.encode(store.editorState), encoding: .utf8))
        let liveId = store.state.currentSnapshotId
        let before = bridge.messages.count
        let script = """
        try {
            const require = (ok, label) => { if (!ok) throw new Error(label); };
            const view = document.getElementById('arch-organism');
            const body = view.querySelector('.organism-inspector-body');
            const at = sel => view.querySelector(sel);
            const control = id => at('[data-scenario-control="' + id + '"]');
            const rows = (kind = '') => Array.from(view.querySelectorAll('[data-scenario-row]' +
                (kind ? '[data-operation="' + kind + '"]' : '')));
            const row = (kind, label) => rows(kind).find(el => el.textContent.includes(label));
            const active = () => at('[data-scenario-row][aria-current="true"]');
            const selected = () => body.querySelector('[data-scenario-selected]');
            const payload = {root, snapshot: {views: [{id: 'modules', nodes: [{id: 'm:', kind: 'root', name: 'Execution'}],
                edges: []}], coverage: {}, metrics: {}, deploymentHints: [], scannedAt: new Date().toISOString()}};
            const choose = layer => {
                at('[data-organism-control="system-index"]').click();
                body.querySelector('[data-system-view="' + layer + '"]').click();
            };
            const open = (kind, label) => Array.from(body.querySelectorAll('[data-system-site][data-mechanism="' + kind + '"]'))
                .find(el => el.textContent.includes(label)).click();
            const model = JSON.parse(commit).model;
            const engine = window.MVOrganism;
            const idx = engine.indexModel(model);
            const index = engine.systemIndex(model, idx);
            const simulate = name => {
                const fnId = model.functions.find(fn => fn.name === name).id;
                const plan = engine.simulationPlan(model, idx, index, {fnId, label: name});
                return plan.run(plan.defaults).rows;
            };
            const effects = name => simulate(name).map(r => r.mechanism).filter(Boolean).join();
            require(effects('refresh') === 'Database,Database,Cache,File', 'Two independent reads and modeled local writes');
            require(effects('store') === 'Database,Database,Database', 'Modeled BEGIN, INSERT and COMMIT');
            require(effects('refreshQuote') === 'CLI,Process,Stream', 'Modeled arguments, launch and stream');
            require(effects('reload') === 'File', 'Modeled file read');
            for (const theme of ['light', 'dark']) {
                document.documentElement.dataset.theme = theme;
                window.MVArchitecture.organism.setTheme();
                window.setOrganismState(root, JSON.parse(live));
                choose('exchange');
                open('HTTP', 'In · POST /price');
                body.querySelector('[data-explore-source]').click();
                require(at('.organism-scenario-title').textContent.includes('Live local code'), 'Live source path');
                const decision = row('Decision', 'validatePayload');
                decision.click();
                const id = decision.dataset.scenarioRow;
                require(selected()?.dataset.scenarioSelected === id, 'Decision remains selected');
                const causes = selected().querySelector('[data-scenario-direction="causes"]');
                const effects = selected().querySelector('[data-scenario-direction="consequences"]');
                require(causes.querySelectorAll('button').length === 1 && effects.querySelectorAll('button').length === 2,
                    'Independent causes and alternatives');
                selected().querySelector('[data-atlas-source$=":12"]').click();
                window.leaveArchitectureView();
                window.showArchitecture(payload);
                const guard = at('[data-system-marker="protection"].is-current');
                require(selected()?.dataset.scenarioSelected === id && guard?.textContent.includes('validatePayload'),
                    'Return from source preserves the occurrence and map marker');
                selected().querySelector('[data-scenario-direction="consequences"] button').click();
                require(selected().textContent.includes('True') && active().closest('[data-scenario-lane]') !== decision.closest('[data-scenario-lane]'),
                    'True alternative has its own lane');
                selected().querySelector('[data-scenario-direction="consequences"] button').click();
                require(selected().textContent.includes('HTTP 400'), 'Terminal boundary result');
                selected().querySelector('[data-scenario-direction="causes"] button').click();
                selected().querySelector('[data-scenario-direction="causes"] button').click();
                require(active().dataset.scenarioRow === id, 'Return to the decision');
                selected().querySelector('[data-scenario-direction="consequences"] button:last-child').click();
                require(selected().textContent.includes('False'), 'False alternative');
                control('previous').click();
                control('next').click();
                require(active().textContent.includes('False'), 'Occurrence-based navigation');
                control('play').click();
                require(control('play').textContent === 'Pause', 'Play');
                control('play').click();
                require(control('play').textContent === 'Play', 'Pause');
                decision.click();
                window.setOrganismState(root, JSON.parse(commit));
                require(active()?.textContent.includes('validatePayload') && !at('.organism-scenario-title').textContent.includes('Live local code'),
                    'Selected route rebound to commit');
                selected().querySelector('[data-atlas-source$=":10"]').click();
                control('close').click();

                choose('exchange');
                open('HTTP', 'In · POST /price');
                body.querySelector('[data-explore-source]').click();
                control('simulate').click();
                const dialog = () => at('.organism-simulation[open]');
                const args = () => dialog().querySelector('[data-simulation-field="input"]');
                const edit = (el, value, action = 'input') => {
                    el.value = value;
                    el.dispatchEvent(new Event(action));
                };
                const outcome = label => dialog().querySelector('[data-simulation-choice*="' + label + '"]');
                const run = () => dialog().querySelector('[data-simulation-run]');
                edit(args(), '{"input":{"sku":1}}');
                require(run().disabled && dialog().textContent.includes('input.sku'), 'Field-specific error');
                edit(args(), '{"input":{"sku":"A"}}');
                for (const test of ['validatePayload', 'authenticate', 'authorize']) edit(outcome(test), 'False', 'change');
                const payloadField = () => outcome('quotes.example').closest('.organism-simulation-choice').querySelector('textarea');
                const quoteField = payloadField();
                edit(quoteField, '{"price":false}');
                require(run().disabled && dialog().textContent.includes('Quote.price'), 'Invalid response field');
                edit(quoteField, '{"price":19}');
                require(payloadField() === quoteField && !run().disabled, 'Editing a response keeps the active field');
                run().click();
                require(!dialog() && row('Receive', 'HTTP 200') && !rows('Error').length, 'Modeled quote');
                row('Boundary exit', 'Encode JSON').click();
                require(selected().textContent.includes('"price":19'), 'Quote sent to caller');
                control('simulate').click();
                require(args().value.includes('"A"') && payloadField().value.includes('19'), 'Edit preserves earlier inputs');
                edit(outcome('quotes.example'), 'Timeout', 'change');
                run().click();
                require(row('Error', 'Timeout') && rows('Send').length === 1 && !rows('Boundary exit').length &&
                    !rows('Receive').length, 'Timeout drops the old continuation without a retry');
                control('simulate').click();
                edit(outcome('validatePayload'), 'True', 'change');
                run().click();
                row('Boundary exit', 'Send status').click();
                require(!rows('Send').length && selected().textContent.includes('400'), 'Rejected input does not call pricing');
                control('explore').click();
                require(rows('Alternative').length && !rows('Error').length, 'Source exploration has no fixture outcomes');
                control('close').click();

                choose('protection');
                open('Authentication', 'authenticate');
                body.querySelector('[data-explore-source]').click();
                require(active().textContent.includes('Decision') && active().textContent.includes('authenticate'),
                    'An internal operation opens its own decision');
                control('close').click();

                choose('control');
                open('Registration', '/check');
                body.querySelector('[data-explore-source]').click();
                require(row('Join', 'Successful fulfillment') && row('Call', 'quote') && row('Call', 'reserve'), 'Parallel call lanes');
                require(row('Call', 'quote').closest('[data-scenario-lane]') !== row('Call', 'reserve').closest('[data-scenario-lane]'), 'Independent lanes');
                row('Call', 'quote').click();
                selected().querySelector('[data-collapse-call]').click();
                require(!row('Entry', 'quote'), 'Collapsed internal call');
                selected().querySelector('[data-collapse-call]').click();
                require(row('Entry', 'quote'), 'Expanded internal call');
                control('close').click();

                choose('control');
                open('Public method', 'Run');
                body.querySelector('[data-explore-source]').click();
                row('Dispatch', 'worker.Apply').click();
                const candidates = selected().querySelector('[data-scenario-direction="consequences"]').textContent;
                require(candidates.includes('Local.Apply') && candidates.includes('Remote.Apply') &&
                    candidates.includes('unresolved') && !candidates.includes('Unrelated'), 'Dynamic dispatch evidence');
                control('close').click();
                window.setOrganismState(root, JSON.parse(recorded));
                require(at('.organism-scenario-title').textContent.includes('Recorded run'), 'Recorded occurrence adapter');
                const repeats = rows('Span').filter(el => el.textContent.includes('SELECT'));
                require(repeats.length === 3 && new Set(repeats.map(el => el.dataset.scenarioRow)).size === 3, 'Recorded repeats');
                repeats[2].click();
                require(selected().dataset.scenarioSelected.endsWith('0005') && at('.organism-inspector-body').textContent.includes('Timing'),
                    'Occurrence selection uses the recorded span');
            }
            return 'passed';
        } catch (error) { return String(error) + ' · ' + error.stack; }
        """
        let result: String = try await withCheckedThrowingContinuation { continuation in
            web.callAsyncJavaScript(script, arguments: ["root": repo.path, "live": live, "commit": commit, "recorded": recorded],
                                    in: nil, in: .page) { result in
                continuation.resume(with: result.map { $0 as? String ?? "No result" })
            }
        }
        XCTAssertEqual(result, "passed")
        let opens = bridge.messages.dropFirst(before).compactMap { $0["payload"] as? [String: Any] }
            .filter { ($0["action"] as? String) == "organismOpenSource" }
        let commitId = (try JSONSerialization.jsonObject(with: Data(commit.utf8)) as? [String: Any])?["currentSnapshotId"] as? String
        XCTAssertEqual(opens.count, 4)
        for (i, message) in opens.enumerated() {
            XCTAssertEqual(message["path"] as? String, path)
            XCTAssertEqual(message["line"] as? Int, i.isMultiple(of: 2) ? 12 : 10)
            XCTAssertEqual(message["snapshotId"] as? String, i.isMultiple(of: 2) ? liveId : commitId)
        }
    }

    @MainActor
    private func checkSystemOverlays(web: WKWebView, bridge: ArchitectureBridgeRecorder) async throws {
        let fixture = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
            .appendingPathComponent("Tests/Fixtures/OrganismSystems")
        let repo = FileManager.default.temporaryDirectory.appendingPathComponent("mv-systems-\(UUID().uuidString)")
        try await Task.detached { try FileManager.default.copyItem(at: fixture, to: repo) }.value
        defer { try? FileManager.default.removeItem(at: repo) }
        let host = OrganismTestHost(project: repo)
        let store = CodeOrganismStore(host: host)
        await store.build(root: repo)?.value
        XCTAssertNil(store.state.error)
        let snapshot = try XCTUnwrap(store.state.currentSnapshotId)
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        let state = try XCTUnwrap(String(data: encoder.encode(store.state), encoding: .utf8))
        let before = bridge.messages.count
        let script = """
        try {
            const require = (ok, label) => { if (!ok) throw new Error(label); };
            window.showArchitecture({root, snapshot: {views: [{id: 'modules', nodes: [{id: 'm:', kind: 'root', name: 'Shop'}], edges: []}],
                coverage: {}, metrics: {}, deploymentHints: [], scannedAt: new Date().toISOString()}});
            document.querySelector('[data-arch-view="organism"]').click();
            window.setOrganismState(root, JSON.parse(json));
            const view = document.getElementById('arch-organism');
            const body = view.querySelector('.organism-inspector-body');
            const get = selector => body.querySelector(selector);
            const marker = layer => view.querySelector('[data-system-marker="' + layer + '"].is-current');
            const row = (kind, text) => Array.from(body.querySelectorAll('[data-mechanism="' + kind + '"][data-system-site]'))
                .find(button => button.textContent.includes(text));
            const tap = element => {
                require(element && !element.hidden, 'Projected button');
                const b = element.getBoundingClientRect();
                require(element.contains(document.elementFromPoint(b.x + b.width / 2, b.y + b.height / 2)), 'Hit ' + element.title);
                element.click();
            };
            const index = () => view.querySelector('[data-organism-control="system-index"]').click();
            const transport = () => { index(); get('[data-system-view="transport"]').click(); };
            for (const theme of ['light', 'dark']) {
                document.documentElement.dataset.theme = theme;
                window.MVArchitecture.organism.setTheme();
                index();
                require(body.querySelectorAll('[data-system-view]').length === 6, 'Six views');
                require(body.querySelectorAll('[data-module-role]').length === 9, 'Nine roles');
                require(view.querySelector('.organism-arrange-select option[value="systems"]'), 'Systems arrangement');
                get('[data-system-view="transport"]').click();
                require(row('Bridge','addOrder') && row('IPC','receipt') && row('Queue','jobs') &&
                    row('gRPC','Stock/Reserve') && row('Direct call','Normalize'), 'All mechanisms');
                const bundle = Array.from(view.querySelectorAll('[data-system-marker="transport"]'))
                    .find(button => button.textContent.includes('4 × NATS'));
                require(bundle, 'Four NATS candidates bundled');
                bundle.click();
                require(body.querySelectorAll('[data-system-site="transport"]').length === 4, 'Each port pair in bundle');
                view.querySelector('[data-map-system="transport"]').click();
                row('Bridge', 'addOrder').click();
                require(get('[data-system-point="Registration"]') && get('[data-system-point="Handler"]') &&
                    body.textContent.includes('AddOrder') && !body.textContent.includes('Encode JSON response'), 'Bridge only');
                get('[data-system-point="Handler"]').click();
                row('struct', 'AddOrder').click();
                require(body.textContent.includes('sku: String'), 'Swift bridge declaration');
                get('[data-system-point="Definition"]').click();
                transport();
                row('IPC', 'receipt').click();
                require(get('[data-system-point="Handler"]').textContent.includes('show') &&
                    body.textContent.includes('Process boundary'), 'IPC endpoint');
                transport();
                row('Queue', 'jobs').click();
                require(get('[data-system-point="Handler"]').textContent.includes('work') &&
                    body.textContent.includes('Routing rule unknown'), 'Queue endpoint');
                transport();
                index();
                get('[data-system-view="exchange"]').click();
                row('gRPC', 'Out · shop.Stock/Reserve').click();
                require(['opaque','SKU','Protobuf','Result'].every(s => body.textContent.includes(s)), 'External signature');
                get('[data-follow-operation^="In · Response"]').click();
                require(get('[data-exchange-direction="inbound"]').textContent.includes('Result'), 'RPC reply');
                index();
                get('[data-system-view="exchange"]').click();
                row('Bridge', 'addOrder').click();
                require(body.textContent.includes('Inline handler') && body.textContent.includes('AddOrder'), 'Bridge entry');
                transport();
                row('gRPC', 'Stock/Reserve').click();
                require(['SKU', 'Result', 'Unary', 'Implementation unknown'].every(s => body.textContent.includes(s)), 'RPC signature and gap');
                row('message', 'Result').click();
                require(get('[data-system-point="Consumes"]').textContent.includes('worker') &&
                    body.textContent.includes('Producer unknown'), 'RPC client consumes the reply');
                get('[data-overlay="contracts"]').click();
                require(!marker('contracts') && get('[data-selected-site="transport"][data-mechanism="gRPC"]'),
                    'Removing the reply joint retains its RPC');
                transport();
                row('Direct call', 'Normalize').click();
                require(get('[data-system-point="Callee"]') && body.textContent.includes('Return'), 'Direct call and return');
                transport();
                row('HTTP', '/inventory').click();
                require(body.textContent.includes('JSON.stringify(order)') && body.textContent.includes('Encode JSON response'), 'HTTP request and response');
                get('[data-system-point="Response"]').click();
                const location = () => marker('transport').style.transform;
                const original = location();
                get('[data-overlay="contracts"]').click();
                require(location() === original && marker('contracts'), 'Add contracts without moving HTTP');
                tap(marker('contracts'));
                require(get('[data-selected-site="contracts"]') && body.textContent.includes('sku: string') &&
                    body.textContent.includes('count: number') && body.textContent.includes('Static dependency'), 'HTTP joint');
                get('[data-system-point="Definition"]').click();
                get('[data-system-point="Consumes"]').click();
                tap(marker('transport'));
                require(get('[data-selected-site="transport"]') && get('[data-mechanism="HTTP"]'), 'Transport selection');
                get('[data-system-point="Sender"]').click();
                get('[data-overlay="contracts"]').click();
                require(!marker('contracts') && location() === original && get('[data-selected-site="transport"]'), 'Retained crossing');
                transport();
                row('NATS','stock.new').click();
                get('[data-system-topic="stock.new"]').click();
                const routing = get('[data-routing]').textContent;
                for (const phrase of ['Publisher', 'Independent subscription', 'Exact subject', 'Pattern', 'stock.*',
                    'Competing group jobs.fast', 'audit', 'reserve', 'backfill']) require(routing.includes(phrase), 'Missing ' + phrase);
                index();
                get('[data-system-view="structure"]').click();
                require(!row('interface', 'Footnote'), 'Type mention alone does not make a joint');
                get('[data-system-backbone]').click();
                require(body.textContent.includes('Foundation Backbone'), 'Backbone');
                row('Shared function', 'Normalize').click();
                require(body.querySelectorAll('[data-system-point="Uses"]').length === 2, 'Dependent organs');
                get('[data-system-point="Definition"]').click();
                get('[data-system-point="Uses"]').click();
                get('[data-full-anatomy]').click();
                require(!view.querySelector('[data-system-marker]') && get('[data-organ-id]'), 'Restored anatomy');
                transport();
                const checkout = Array.from(body.querySelectorAll('.organism-search-hit'))
                    .find(item => item.textContent.includes('checkout') && item.textContent.includes('Organ'));
                checkout.click();
                get('[data-organism-control="open-cutaway"]').click();
                const cell = Array.from(view.querySelectorAll('[data-cell-systems]'))
                    .find(item => item.textContent === 'send' && item.dataset.participating?.includes('Transport'));
                require(cell, 'Participating cell in checkout');
                cell.click();
                require(body.textContent.includes('Local type · Preview') && body.textContent.includes('label: Label'), 'Local type and fields');
                get('[data-full-anatomy]').click();
                // Exercise the same keydown handlers as the packaged inspector, without a map hit.
                const media = window.matchMedia;
                window.matchMedia = query => query.includes('prefers-reduced-motion') ?
                    { matches: theme === 'dark' } : media.call(window, query);
                try {
                    const press = (key, element = document.activeElement) => {
                        element.focus();
                        require(document.activeElement === element, 'Focus ' + key + ' on ' + element.className);
                        element.dispatchEvent(new KeyboardEvent('keydown', { key, bubbles: true, cancelable: true }));
                    };
                    const activate = (element, name) => {
                        require(element, 'Keyboard target ' + name);
                        press('Enter', element);
                    };
                    const outline = () => press('o', view.querySelector('[data-organism-control="outline"]'));
                    const list = selector => Array.from(body.querySelectorAll(selector));
                    const note = () => view.querySelector('.organism-navigation-note');
                    const scope = folderScope => window.setOrganismState(root, { ...JSON.parse(json), folderScope });
                    outline();
                    press('ArrowDown');
                    require(document.activeElement.dataset.organId, 'Arrow from group summary to organ');
                    const home = list('[data-organ-id]').find(element => element.textContent.includes('checkout'));
                    activate(home, 'checkout');
                    const homeId = home.dataset.organId;
                    const port = get('[data-member-kind="organPort"]');
                    activate(port, 'port');
                    const portId = port.dataset.memberId;
                    require(get('[data-port-id]')?.dataset.portId === portId, 'Organ port selected');
                    press('Escape');
                    require(document.activeElement.dataset.memberId === portId &&
                        get('[data-organ-id]')?.dataset.organId === homeId, 'Return to the port in its organ');
                    press('Escape');
                    require(document.activeElement.dataset.organId === homeId, 'Return to outline');
                    const aggregate = list('[data-route-count]').find(el => el.dataset.routeCount === '4' && el.textContent.includes('NATS'));
                    activate(aggregate, 'aggregate');
                    require(list('[data-system-site="transport"]').length === 4, 'Named aggregate members');
                    press('Escape');
                    activate(get('[data-system-view="transport"]'), 'transport');
                    activate(row('HTTP', '/inventory'), 'HTTP');
                    activate(row('interface', 'OrderRequest'), 'contract');
                    require(get('[data-selected-site="contracts"]'), 'Contract via keyboard');
                    press('Escape');
                    require(get('[data-selected-site="transport"]') && document.activeElement.textContent.includes('OrderRequest'),
                        'Back to carrier and invoking control');
                    activate(get('[data-explore-source]'), 'scenario');
                    press('t');
                    const firstStep = document.activeElement;
                    require(firstStep.dataset.scenarioRow, 'Timeline shortcut');
                    press('ArrowDown');
                    const step = document.activeElement.dataset.scenarioRow;
                    require(step && firstStep.dataset.scenarioRow !== step, 'Next row by keyboard');
                    press('Enter');
                    require(get('[data-scenario-selected]')?.dataset.scenarioSelected === step &&
                        view.querySelector('.organism-step-direction').textContent.includes('→') &&
                        view.querySelector('[data-scenario-control="play"]').textContent === 'Play', 'Paused direction and selection');
                    press('Escape');
                    require(document.activeElement.dataset.scenarioRow === step &&
                        firstStep.getAttribute('aria-current') === 'true', 'Back to current timeline');
                    press('Enter');
                    scope('packages/shared');
                    require(!get('[data-scenario-selected]') && !note().hidden && note().textContent.includes('scenario step'),
                        'Filtering the active step does not select another row');
                    scope(null);
                    require(get('[data-scenario-selected]')?.dataset.scenarioSelected === step, 'Restore the previous timeline occurrence');
                    view.querySelector('[data-scenario-control="close"]').click();
                    outline();
                    activate(list('[data-organ-id]').find(el => el.dataset.organId === homeId), 'home for focus');
                    const camera = () => JSON.stringify(window.MVArchitecture.organism.getStats().camera);
                    const beforeFocus = camera();
                    press('/');
                    const field = document.activeElement;
                    require(field.classList.contains('organism-search-input'), 'Search shortcut');
                    field.value = 'send';
                    field.dispatchEvent(new Event('input'));
                    press('ArrowDown');
                    require(document.activeElement.classList.contains('organism-search-hit'), 'Reach results');
                    press('Enter');
                    const context = () => get('.organism-focus-homes')?.textContent.includes('checkout') &&
                        get('[data-continuations]')?.textContent.includes('inventory') &&
                        Array.from(view.querySelectorAll('.organism-label[data-organ-id]')).some(el =>
                            !el.hidden && el.dataset.organId === homeId) &&
                        Array.from(view.querySelectorAll('[data-system-marker]')).some(el => el.title.includes('to inventory'));
                    require(context(), 'Search keeps the outline and named continuation');
                    // Fit is synchronous even in an offscreen WebView without animation frames.
                    view.querySelector('[data-organism-control="fit-all"]').click();
                    require(camera() !== beforeFocus, 'Camera actually moved during focus');
                    const tool = name => view.querySelector('[data-organism-control="' + name + '"]');
                    tool('active-mark').click();
                    tool('focus-clear').click();
                    require(camera() === beforeFocus && get('[data-organ-id]')?.dataset.organId === homeId, 'Search restores camera and selection');
                    tool('active-only').click();
                    require(context(), 'Active set keeps the outline and continuation');
                    view.querySelector('[data-organism-control="fit-all"]').click();
                    require(camera() !== beforeFocus, 'Active camera is framed on the subset');
                    tool('active-only').click();
                    require(camera() === beforeFocus && get('[data-organ-id]')?.dataset.organId === homeId, 'Active restores camera and selection');
                    tool('active-clear').click();

                    activate(get('[data-member-kind="organPort"]'), 'port before scope');
                    const selectedPort = get('[data-port-id]').dataset.portId;
                    scope('services');
                    require(get('[data-port-id]')?.dataset.portId === selectedPort, 'Filter keeps exact port');
                    scope('packages/contracts');
                    require(!get('[data-port-id]') && !note().hidden && note().textContent.includes('packages/contracts'),
                        'Unavailable selection is explained');
                    scope(null);
                    require(note().hidden && get('[data-port-id]')?.dataset.portId === selectedPort, 'Restore port by ID');
                    const earlier = JSON.parse(json);
                    earlier.model.snapshotId = earlier.currentSnapshotId = 'prior-snapshot';
                    earlier.model.sourceKind = 'committed';
                    window.setOrganismState(root, earlier);
                    require(get('[data-port-id]')?.dataset.portId === selectedPort, 'Retain port on historical snapshot');
                    scope('packages/shared');
                    require(body.textContent.includes('No recording selected'), 'No recording still allows navigation');
                    outline();
                    activate(get('[data-system-view="transport"]'), 'empty transport');
                    require(body.textContent.includes('No recognized transport'), 'Explain absent transport');
                    const partial = JSON.parse(json);
                    partial.folderScope = 'packages/shared';
                    for (const file of partial.model.files) {
                        file.precision = 'filesOnly';
                        file.isParsed = false;
                    }
                    partial.model.functions = [];
                    window.setOrganismState(root, partial);
                    outline();
                    const moduleRow = get('[data-module-id]');
                    activate(moduleRow.closest('details').querySelector('summary'), 'modules');
                    activate(moduleRow, 'module with partial analysis');
                    require(body.textContent.includes('File precision'), 'Module gives actual coverage');
                    activate(get('.organism-file-name'), 'file with partial analysis');
                    require(body.textContent.includes('File precision') && body.textContent.includes('normalize.go'), 'File precision');
                    activate(list('button').find(b => b.textContent === 'Open Source ↗'), 'partial source');
                    const dense = JSON.parse(json);
                    const ports = dense.model.anatomy.sites.ports;
                    const request = ports.find(p => p.mechanism === 'HTTP' && p.direction === 'outbound');
                    for (let i = 0; i < 75; ++i) ports.push({ ...request, destination: '/sample/' + i });
                    window.setOrganismState(root, dense);
                    outline();
                    activate(get('[data-system-view="transport"]'), 'dense transport');
                    activate(get('[data-show-more]'), 'second page');
                    const member = document.activeElement.dataset.siteId;
                    require(member && list('[data-system-site="transport"]').length > 60, 'Focus on the next page of routes');
                    press('Enter');
                    require(get('[data-selected-site="transport"]'), 'Open a route beyond the first page');
                    press('Escape');
                    require(document.activeElement.dataset.siteId === member, 'Return to the same route beyond the first page');
                    scope(null);
                    outline();
                    view.querySelector('.organism-inspector-head-actions button[title*="overview"]').click();
                } finally {
                    window.matchMedia = media;
                }
            }
            return "passed";
        } catch (error) {
            return String(error) + " · " + error.stack;
        }
        """
        let result: String = try await withCheckedThrowingContinuation { continuation in
            web.callAsyncJavaScript(script, arguments: ["root": repo.path, "json": state], in: nil, in: .page) { result in
                continuation.resume(with: result.map { $0 as? String ?? "Missing systems result" })
            }
        }
        XCTAssertEqual(result, "passed")
        guard result == "passed" else { return }
        let opens = bridge.messages.dropFirst(before).compactMap { $0["payload"] as? [String: Any] }
            .filter { ($0["action"] as? String) == "organismOpenSource" }
        let expected = [("services/inventory/Bridge.swift", 9), ("services/inventory/Bridge.swift", 2),
                        ("services/inventory/receive.ts", 4), ("packages/contracts/order.ts", 1), ("services/checkout/send.ts", 6),
                        ("services/checkout/send.ts", 7), ("packages/shared/normalize.go", 3), ("services/inventory/event.go", 7),
                        ("packages/shared/normalize.go", 1)]
        XCTAssertEqual(opens.count, expected.count * 2)
        for (i, message) in opens.enumerated() {
            let site = expected[i % expected.count]
            XCTAssertEqual(message["snapshotId"] as? String, snapshot)
            XCTAssertEqual(message["path"] as? String, site.0)
            XCTAssertEqual(message["line"] as? Int, site.1)
        }
    }

    @MainActor
    private func checkMessageRoute(web: WKWebView, bridge: ArchitectureBridgeRecorder) async throws {
        let fixture = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
            .appendingPathComponent("Tests/Fixtures/OrganismOrders")
        let repo = FileManager.default.temporaryDirectory.appendingPathComponent("mv-route-\(UUID().uuidString)")
        try await Task.detached { try FileManager.default.copyItem(at: fixture, to: repo) }.value
        defer { try? FileManager.default.removeItem(at: repo) }
        let host = OrganismTestHost(project: repo)
        let store = CodeOrganismStore(host: host)
        await store.build(root: repo)?.value
        XCTAssertNil(store.state.error)
        let snapshot = try XCTUnwrap(store.state.currentSnapshotId)
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        let state = try XCTUnwrap(String(data: encoder.encode(store.state), encoding: .utf8))
        let before = bridge.messages.count
        let script = """
        try {
        const require = (ok, label) => { if (!ok) throw new Error(label); };
        const payload = {root, snapshot: {views: [{id: 'modules', nodes: [{id: 'm:', kind: 'root', name: 'Orders'}], edges: []}],
            coverage: {}, metrics: {}, deploymentHints: [], scannedAt: new Date().toISOString()}};
        window.showArchitecture(payload);
        document.querySelector('[data-arch-view="organism"]').click();
        const state = JSON.parse(json);
        window.setOrganismState(root, state);
        const view = document.getElementById('arch-organism');
        const body = view.querySelector('.organism-inspector-body');
        const route = name => body.querySelector('[data-route-subject="' + name + '"]');
        const control = name => body.querySelector('[data-route-control="' + name + '"]');
        const marker = name => view.querySelector('[data-route-marker="' + name + '"]');
        const group = state.model.anatomy.organGroups.find(g => g.name === 'orders');
        const outline = () => body.querySelector('[data-organ-id="' + group.id + '"]');
        const overview = () => view.querySelector('.organism-inspector-head-actions button:last-child').click();
        const visible = el => {
            const b = el.getBoundingClientRect();
            return el.contains(document.elementFromPoint(b.x + b.width / 2, b.y + b.height / 2));
        };
        const details = async el => {
            const ready = new Promise(resolve => el.addEventListener('toggle', resolve, { once: true }));
            el.open = true;
            await ready;
        };
        for (const theme of ['light', 'dark']) {
            document.documentElement.dataset.theme = theme;
            window.MVArchitecture.organism.setTheme();
            require(outline(), 'Orders is selectable');
            outline().click();
            require(route('orders.rejected'), 'Unmatched publication listed on organ');
            body.querySelector('[data-organism-control="open-cutaway"]').click();
            view.querySelector('.organism-cut-cell[title="services/orders/main.go"]').click();
            require(route('orders.created').textContent.includes('submit'), 'Sender in file cell');
            route('orders.created').click();
            require(body.textContent.includes('Possible delivery') && body.textContent.includes('exact subject') &&
                !body.textContent.includes('0x34'), 'Static routes carry no example values');
            const location = () => marker('transport').style.transform;
            const original = location();
            require(visible(marker('transport')) && visible(marker('contracts')), theme + ' two reachable map markers');
            control('contracts').click();
            require(!marker('contracts') && location() === original, 'Remove joint in place');
            control('contracts').click();
            require(location() === original && marker('possible'), 'Restore joint without moving route');
            for (const layer of ['transport', 'contracts']) {
                marker(layer).click();
                body.querySelector('[data-route-layer="' + layer + '"]').click();
            }
            require(visible(marker('possible')), 'Receiver hit area');
            marker('possible').click();
            require(document.activeElement.dataset.routeSource === 'services/risk/main.go:11', 'Map to registration');
            control('example').click();
            const timeline = view.querySelector('.organism-scenario');
            require(timeline.querySelector('.organism-scenario-title').textContent.includes('Simulation') &&
                Array.from(timeline.querySelectorAll('[data-operation="Transform"]')).some(el => el.textContent.includes('Message bytes → string')),
                'The modeled example shares the causal timeline');
            for (const value of ['Supplied input', 'ID: "42"', 'Cents: 1500', '[]byte(order.ID)', '0x34 0x32 · 2 bytes',
                'Cents is omitted', 'Assumed delivery', 'Derived receiver string · "42"', 'ledger.Record(string(msg.Data))',
                'approve(msg)', 'Reuses message data', 'No known subscriber']) {
                require(body.textContent.includes(value), 'Missing ' + value);
            }
            const exampleWhy = body.querySelector('[data-atlas-why]');
            await details(exampleWhy);
            require(exampleWhy.textContent.includes('Simulation input') && exampleWhy.textContent.includes('Heuristic') &&
                exampleWhy.textContent.includes('Source code'), 'Independent evidence labels');
            const addresses = Array.from(body.querySelectorAll('[data-route-source]'), el => el.dataset.routeSource);
            for (const address of ['services/orders/main.go:14', 'packages/types/order.go:5', 'packages/subjects/subjects.go:4',
                'services/risk/main.go:11', 'services/risk/main.go:14', 'services/risk/main.go:15',
                'services/risk/ledger/book.go:5', 'services/risk/main.go:16', 'services/risk/main.go:19', 'services/risk/main.go:20']) {
                require(addresses.includes(address), 'Missing source ' + address);
            }
            body.querySelector('[data-route-source="packages/types/order.go:5"]').click();
            window.leaveArchitectureView();
            window.showArchitecture(payload);
            require(body.textContent.includes('Derived receiver string'), 'Return to the same example');
            control('example').click();
            require(!body.textContent.includes('0x34'), 'Clear example');
            control('example').click();
            const step = name => timeline.querySelector('[data-scenario-control="' + name + '"]');
            const write = () => timeline.querySelector('[data-operation="Write"]');
            const frameText = () => body.querySelector('[data-simulation-memory]').textContent;
            require(write() && write().textContent.includes('exposure'), 'Modeled ledger write');
            write().click();
            require(frameText().includes('"42":1') && body.textContent.includes('Missing → 1'), 'Default update');
            step('previous').click();
            require(frameText().includes('Missing') && !frameText().includes('"42":1'), 'Rewind restores missing counter');
            step('next').click();
            require(frameText().includes('"42":1'), 'Forward navigation has no duplicate effect');
            step('simulate').click();
            const field = name => view.querySelector('dialog[open] [data-simulation-field="' + name + '"]');
            const run = () => view.querySelector('dialog[open] [data-simulation-run]');
            field('memory').value = '{"exposure":{"42":5}}';
            run().click();
            write().click();
            require(frameText().includes('"42":6'), 'Supplied memory');
            step('simulate').click();
            const delivery = view.querySelector('dialog[open] [data-simulation-choice*="orders.created"]');
            delivery.value = 'No delivery';
            delivery.dispatchEvent(new Event('change'));
            run().click();
            require(!write() && !timeline.querySelector('[data-operation="Receive"]'), 'Delivery disabled');
            step('close').click();
            overview();
            outline().click();
            route('orders.created').click();
            route('risk.approved').click();
            require(body.textContent.includes('No known subscriber') && body.textContent.includes('risk.approved'), 'Terminal route');
            overview();
            require(!marker('transport') && !marker('contracts'), 'Clear overlays');
            outline().click();
            route('orders.rejected').click();
            require(body.textContent.includes('No known subscriber'), 'Unmatched rejection');
            overview();
            const metric = name => body.querySelector('[data-metric="' + name + '"]');
            const participants = () => Array.from(body.querySelectorAll('.organism-count-disclosure [data-participant]'),
                row => row.dataset.participant);
            require(body.textContent.includes('Tests and docs excluded') && body.textContent.includes('Partial analysis'),
                'Coverage and file-only precision');
            metric('Lines').click();
            require(participants().length === state.model.files.length &&
                new Set(participants()).size === state.model.files.length, 'One contribution per file');
            const riskFiles = state.model.files.filter(f => f.filePath.startsWith('services/risk/'));
            const risk = state.model.anatomy.organGroups.find(g => g.name === 'risk');
            body.querySelector('[data-organ-id="' + risk.id + '"]').click();
            metric('Files').click();
            require(participants().length === 2 && riskFiles.every(f => participants().includes(f.id)),
                'Risk owns its two files despite multiple roles');
            metric('Lines').click();
            require(metric('Lines').querySelector('.organism-kpi-val').textContent ===
                String(riskFiles.reduce((n, f) => n + f.loc, 0)), 'Risk sums unique file lines');
            const consumers = metric('Event consumers');
            await details(consumers.parentElement.parentElement);
            await details(consumers);
            const consumer = consumers.querySelector('[data-participant]');
            require(consumer?.textContent.includes('orders.created'), 'Resolved event consumer');
            await details(consumer);
            require(consumer.textContent.includes('services/orders/main.go:15') &&
                consumer.textContent.includes('services/risk/main.go:11'), 'Counter exposes sender and receiver');
            body.querySelector('[data-organism-control="open-cutaway"]').click();
            const plane = view.querySelector('.organism-cutaway');
            const riskFile = () => plane.querySelector('.organism-cut-cell[title="services/risk/main.go"]');
            const role = name => body.querySelector('[data-atlas-role="' + name + '"]');
            for (const [name, line] of [['Registration', 11], ['Input handler', 14], ['Publication', 20]]) {
                riskFile().click();
                require(role(name), 'File role ' + name);
                role(name).click();
                const address = 'services/risk/main.go:' + line;
                const selected = () => body.querySelector('[data-selected-role="' + name + '"]');
                require(selected()?.querySelector('[data-atlas-source]')?.dataset.atlasSource.split('–')[0] === address,
                    name + ' selection');
                const why = body.querySelector('[data-atlas-why]');
                await details(why);
                require(why.textContent.includes('Source code') && why.textContent.includes(address), 'Site evidence');
                if (line === 11) require(why.textContent.includes('services/orders/main.go:15') &&
                    why.textContent.includes('services/risk/main.go:14'), 'Registration links both sides');
                if (line === 20) require(role('Wire contract') && why.textContent.includes('unresolved'), 'Publication and wire roles');
                selected().querySelector('[data-atlas-source]').click();
                window.leaveArchitectureView();
                window.showArchitecture(payload);
                require(!plane.hidden && selected(), 'Return to ' + name);
            }
            body.querySelector('.organism-cell-back').click();
            const cell = () => body.querySelector('[data-atlas-cell]');
            require(cell()?.textContent.includes('services/risk/ledger/book.go') &&
                cell().textContent.includes('services/risk/main.go') && role('Registration') && role('Publication') &&
                role('Public method') && role('Mutation'), 'Multi-file membrane, method and state');
            body.querySelector('[data-atlas-job="Update exposure"]').click();
            const job = () => body.querySelector('[data-selected-job="Update exposure"]');
            require(job() && body.textContent.includes('onOrderCreated') && body.textContent.includes('Record') &&
                body.textContent.includes('Message bytes → string') && body.textContent.includes('exposure[id]++'),
                'Functions, conversion and write');
            body.querySelector('[data-atlas-source="services/risk/ledger/book.go:6"]').click();
            window.leaveArchitectureView();
            window.showArchitecture(payload);
            require(!plane.hidden && job(), 'Restore group and Risk cutaway');
            body.querySelector('.organism-cell-back').click();
            require(cell()?.textContent.includes('onOrderCreated'), 'Restore behavioral cell');
            riskFile().click();
            require(route('orders.created').textContent.includes('onOrderCreated') &&
                route('risk.approved').textContent.includes('approve'), 'Both directions in Risk');
            route('orders.created').click();
            require(body.querySelector('[data-route-source="services/risk/main.go:11"]'), 'Registration from Risk');
            body.querySelector('.organism-organ-back').click();
            require(body.querySelector('[data-organ-id="' + risk.id + '"]'), 'Return to Risk');
            view.querySelector('[data-organism-control="system-index"]').click();
            body.querySelector('[data-system-view="control"]').click();
            body.querySelector('[data-system-site][data-mechanism="Callback"]').click();
            require(body.textContent.includes('Possible invocation'), 'Registration alone is not an invocation');
            const follow = name => body.querySelector('[data-follow-operation="' + name + '"]').click();
            follow('onOrderCreated');
            require(body.textContent.includes('ledger.Record') && body.textContent.includes('Inside cell'), 'Control reaches the Risk cell');
            follow('Record');
            follow('exposure');
            const memory = view.querySelector('[data-system-marker="state"].is-current');
            require(memory?.textContent.includes('Write → exposure') && !memory.hidden, 'State marker stays selected');
            require(body.textContent.includes('Process memory') && body.textContent.includes('Owner · risk') &&
                !body.textContent.includes('Database'), 'Process-local exposure');
            body.querySelector('[data-state-operation="exposure[id]++"]').click();
            window.leaveArchitectureView();
            window.showArchitecture(payload);
            body.querySelector('.organism-path-back').click();
            body.querySelector('.organism-path-back').click();
            require(body.querySelector('[data-follow-operation="Record"]'), 'Back to handler');
            view.querySelector('[data-organism-control="system-index"]').click();
            body.querySelector('[data-system-view="exchange"]').click();
            Array.from(body.querySelectorAll('[data-system-site="exchange"]')).find(el =>
                el.textContent.includes('subscribe · orders.created')).click();
            require(body.textContent.includes('onOrderCreated') && body.textContent.includes('External broker') &&
                body.textContent.includes('localhost:4222'), 'Risk broker entry');
            body.querySelector('[data-project-bus]').click();
            require(body.textContent.includes('Project bus') && body.textContent.includes('External broker connections'), 'Logical hub');
            body.querySelector('[data-full-anatomy]').click();
        }
        window.setOrganismState(root, { ...state, folderScope: 'services/risk' });
        const files = body.querySelector('[data-metric="Files"]');
        require(files.querySelector('.organism-kpi-val').textContent === '2 / ' + state.model.files.length,
            'Folder keeps the repository denominator');
        files.click();
        const rows = Array.from(body.querySelectorAll('.organism-count-disclosure [data-participant]'));
        require(rows.length === state.model.files.length && rows.filter(r => r.textContent.includes('Visible')).length === 2,
            'Filtered list accounts for every file');
        return "passed";
        } catch (error) {
            return String(error) + " · " + error.stack;
        }
        """
        let result: String = try await withCheckedThrowingContinuation { continuation in
            web.callAsyncJavaScript(script, arguments: ["root": repo.path, "json": state], in: nil, in: .page) { result in
                continuation.resume(with: result.map { $0 as? String ?? "Missing route result" })
            }
        }
        XCTAssertEqual(result, "passed")
        guard result == "passed" else { return }
        let opens = bridge.messages.dropFirst(before).compactMap { $0["payload"] as? [String: Any] }
            .filter { ($0["action"] as? String) == "organismOpenSource" }
        let expected = Array(repeating: ("services/orders/main.go", 15), count: 4) + [
            ("packages/types/order.go", 5), ("services/risk/main.go", 11), ("services/risk/main.go", 14),
            ("services/risk/main.go", 20), ("services/risk/ledger/book.go", 6), ("services/risk/ledger/book.go", 6)
        ]
        XCTAssertEqual(opens.count, expected.count * 2)
        for (i, message) in opens.enumerated() {
            let site = expected[i % expected.count]
            XCTAssertEqual(message["snapshotId"] as? String, snapshot)
            XCTAssertEqual(message["path"] as? String, site.0)
            XCTAssertEqual(message["line"] as? Int, site.1)
        }
        try await checkProjectBoundaries(web: web, bridge: bridge, repo: repo, store: store)
    }

    @MainActor
    private func checkProjectBoundaries(
        web: WKWebView, bridge: ArchitectureBridgeRecorder, repo: URL, store: CodeOrganismStore
    ) async throws {
        let risk = "organ:services/risk", orders = "organ:services/orders", ledger = "mod:services/risk/ledger"
        let files = try XCTUnwrap(store.state.model?.files)
        func originals() throws -> [Data] { try files.map { try Data(contentsOf: repo.appendingPathComponent($0.filePath)) } }
        let before = try originals()
        let host = OrganismTestHost(project: repo)
        func page(_ state: CodeOrganismStore.State, _ code: String, kind: String = "") async throws -> String {
            let encoder = JSONEncoder()
            encoder.dateEncodingStrategy = .iso8601
            let json = try XCTUnwrap(String(data: encoder.encode(state), encoding: .utf8))
            let script = """
            const st = JSON.parse(json);
            window.setOrganismState(root, st);
            const view = document.getElementById('arch-organism');
            const body = view.querySelector('.organism-inspector-body');
            const control = key => body.querySelector('[data-boundary="' + key + '"]');
            const overview = () => view.querySelector('.organism-inspector-head-actions button:last-child').click();
            const open = () => {
                overview();
                body.querySelector('[data-organ-id="' + risk + '"]').click();
            };
            const must = (value, label) => { if (!value) throw new Error(label); };
            \(code)
            """
            return try await withCheckedThrowingContinuation { continuation in
                web.callAsyncJavaScript(script, arguments: ["root": repo.path, "json": json, "kind": kind,
                    "risk": risk, "orders": orders, "ledger": ledger], in: nil, in: .page) { result in
                    continuation.resume(with: result.map { $0 as? String ?? "Missing result" })
                }
            }
        }
        func receive(_ action: String, since start: Int) async throws {
            for _ in 0..<50 {
                let payloads = bridge.messages.dropFirst(start).compactMap { $0["payload"] as? [String: Any] }
                if let payload = payloads.last(where: { $0["action"] as? String == action }) {
                    switch XRayCommand.parse(action, payload: payload) {
                    case .organismBoundaryPreview(let snap, let token, let edit):
                        await store.changeBoundary(snapshotId: snap, token: token, edit: edit, root: repo)?.value
                    case .organismBoundaryApply(let snap, let token):
                        await store.changeBoundary(snapshotId: snap, token: token, root: repo)?.value
                    default: XCTFail("Invalid boundary request")
                    }
                    XCTAssertNil(store.state.error)
                    return
                }
                try await Task.sleep(for: .milliseconds(20))
            }
            XCTFail("Missing request for \(action)")
        }
        let original = try XCTUnwrap(store.state.model?.anatomy?.organGroups)
        for kind in ["rename", "split", "merge", "share", "move", "remove"] {
            let initial = store.state.model
            let start = bridge.messages.count
            let sent = try await page(store.state, """
                document.documentElement.dataset.theme = ['split','move','rename'].includes(kind) ? 'light' : 'dark';
                open();
                control('edit').click();
                if (kind === 'remove') control('remove').click();
                else {
                    const select = control('kind');
                    select.value = kind;
                    select.dispatchEvent(new Event('change'));
                    if (control('name')) control('name').value = 'Exposure';
                    if (control('target')) control('target').value = orders;
                    if (['split','share','move'].includes(kind)) {
                        body.querySelector('input[value="' + ledger + '"]').click();
                    }
                    control('preview').click();
                }
                return 'sent';
                """, kind: kind)
            XCTAssertEqual(sent, "sent")
            try await receive("organismBoundaryPreview", since: start)
            XCTAssertEqual(store.state.model, initial)
            let preview = try XCTUnwrap(store.state.boundaryPreview)
            XCTAssertEqual(preview.groups.flatMap(\.moduleIds).sorted(), initial?.modules.map(\.id).sorted())
            let summary = try await page(store.state, """
                const panel = body.querySelector('.organism-boundary-result');
                must(panel.textContent.includes('Before') && panel.textContent.includes('After'), 'No preview');
                must(panel.textContent.includes('services/risk/ledger'), 'No ledger');
                must(panel.querySelectorAll('details')[1].querySelector('.organism-boundary-rule'), 'No connections');
                if (kind === 'move' || kind === 'remove') {
                    must(panel.textContent.includes('Internal · risk') && panel.textContent.includes('risk → orders'), 'No reclassification');
                    control('apply').click();
                } else control('cancel').click();
                return 'ok';
                """, kind: kind)
            XCTAssertEqual(summary, "ok")
            guard kind == "move" || kind == "remove" else {
                XCTAssertFalse(FileManager.default.fileExists(atPath: ProjectPaths.organismBoundariesFolder(repo).path))
                continue
            }
            try await receive("organismBoundaryApply", since: start)
            XCTAssertEqual(store.state.model?.anatomy?.organGroups, preview.groups)
            let reopened = CodeOrganismStore(host: host)
            await reopened.build(root: repo)?.value
            XCTAssertNil(reopened.state.error)
            let model = try XCTUnwrap(reopened.state.model)
            let groups = try XCTUnwrap(model.anatomy?.organGroups)
            XCTAssertEqual(groups.flatMap(\.moduleIds).sorted(), model.modules.map(\.id).sorted())
            XCTAssertEqual(model.anatomy?.organs[ledger]?.groupId, kind == "move" ? orders : risk)
            if kind == "remove" { XCTAssertEqual(groups, original) }
            let rendered = try await page(reopened.state, """
                open();
                const moved = kind === 'move';
                const hero = body.querySelector('.organism-hero-card');
                must(hero.textContent.includes(moved ? 'Project-defined' : 'Inferred'), 'Wrong origin');
                const count = name => Number(body.querySelector('[data-metric="' + name + '"] .organism-kpi-val').textContent);
                must(count('Modules') === (moved ? 1 : 2) && count('Files') === (moved ? 1 : 2), 'Stale counts');
                const outputs = Array.from(body.querySelectorAll('details')).find(el => el.querySelector('summary').textContent.includes('Outputs'));
                must(outputs.textContent.includes('orders') === moved, 'Wrong crossing port');
                const group = st.model.anatomy.organGroups.find(g => g.id === risk);
                must(group.moduleIds.includes(ledger) !== moved, 'Wrong membership');
                return 'ok';
                """, kind: kind)
            XCTAssertEqual(rendered, "ok")
        }
        XCTAssertEqual(try originals(), before)

        // Save a commit-specific assignment, capture a different working tree organization,
        // then move an Orders cell to Risk. The two historical views must stay independent.
        let format = "mod:services/orders/format"
        let commit = try await Task.detached {
            let f = repo.appendingPathComponent("services/orders/format/format.go")
            try AtomicFile.write("package format\nfunc Encode() {}\n", to: f)
            try OrganismHostFixture.git(["init", "-q"], in: repo)
            try OrganismHostFixture.git(["add", "services", "packages", "go.mod"], in: repo)
            try OrganismHostFixture.git(["-c", "user.name=Test", "-c", "user.email=test@example.com",
                                         "commit", "-q", "-m", "Fixture"], in: repo)
            return try OrganismHostFixture.git(["rev-parse", "HEAD"], in: repo)
        }.value
        func apply(_ edit: OrganismBoundaryRules.Edit) async throws {
            let model = try XCTUnwrap(store.state.model)
            let token = try XCTUnwrap(model.boundaries?.token)
            await store.changeBoundary(snapshotId: model.snapshotId, token: token, edit: edit, root: repo)?.value
            let preview = try XCTUnwrap(store.state.boundaryPreview)
            await store.changeBoundary(snapshotId: model.snapshotId, token: preview.token, root: repo)?.value
            XCTAssertNil(store.state.error)
        }
        await store.build(mode: "commit", gitRevision: commit, root: repo)?.value
        let inferred = try XCTUnwrap(store.state.model?.anatomy?.organGroups)
        XCTAssertTrue(inferred.allSatisfy { $0.projectDefined == false })
        try await apply(.init(kind: .move, source: risk, target: orders, members: [ledger]))
        let savedCommit = try XCTUnwrap(store.state.currentSnapshotId)
        await store.build(root: repo)?.value
        XCTAssertEqual(store.state.model?.anatomy?.organs[ledger]?.groupId, risk)
        try await apply(.init(kind: .rename, source: orders, name: "Orders"))
        let formatPath = "services/orders/format/format.go"
        let localText = "package format\n\n// Captured edit\nfunc Encode() {}\nfunc Inspect() {}\n"
        try AtomicFile.write(localText, to: repo.appendingPathComponent(formatPath))
        await store.captureLocalSnapshot(root: repo)?.value
        let captured = try XCTUnwrap(store.state.currentSnapshotId)
        XCTAssertTrue(captured.hasPrefix("local:"))
        XCTAssertEqual(store.state.model?.boundaries?.document.snapshotId, captured)
        let trace = "11111111111111111111111111111111"
        let parent = "aaaa000000000001"
        let bundleParent = FileManager.default.temporaryDirectory.appendingPathComponent("mv-orders-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: bundleParent) }
        func importRun(_ name: String, key: String, annotated: Bool) async throws {
            let base: Int64 = annotated ? 1_733_900_000_000_000_000 : 1_733_800_000_000_000_000
            let attr = OrganismHostFixture.strAttr
            var fields = [
                attr("messaging.destination.name", "orders.created"), attr("markview.message.id", "publish-42"),
                attr(key, "42"), OrganismHostFixture.intAttr("order.cents", 1500),
                attr(annotated ? "order.version" : "legacy.version", annotated ? "v2" : "v1"),
                attr("document.body", "private-body-marker"), attr("http.request.header.authorization", "credential-marker")
            ]
            if annotated {
                fields.append(attr("markview.payload.field." + key, "id"))
                fields.append(attr("markview.payload.field.document.body", "body"))
                fields.append(attr("markview.payload.field.absent", "price"))
                fields.append(attr("markview.payload.field.note", "note"))
                fields.append(attr("note", "test"))
                fields.append(attr("markview.payload.field.order.version", "version"))
            }
            let events: [[String: Any]] = [
                ["name": "markview.message.send", "timeUnixNano": String(base + 45_000_000), "attributes": fields],
                ["name": "markview.message.send", "timeUnixNano": String(base + 46_000_000),
                 "attributes": [attr("messaging.destination.name", "audit"), attr("markview.message.id", "audit-1")]]
            ]
            var spans = [
                OrganismHostFixture.makeSpan(traceId: trace, spanId: parent, name: "submit",
                    startNs: base, endNs: base + 80_000_000, statusCode: annotated ? 0 : 1,
                    attributes: [attr("code.file.path", "services/orders/main.go"),
                                 attr("markview.step.key", "submit"), OrganismHostFixture.intAttr("markview.attempt", 1),
                                 attr("code.function.name", "submit"), OrganismHostFixture.intAttr("code.line.number", 15)],
                    events: events),
                OrganismHostFixture.makeSpan(traceId: trace, spanId: "aaaa000000000002", parentSpanId: parent, name: "Encode",
                    startNs: base + 10_000_000, endNs: base + 40_000_000,
                    attributes: [attr("code.file.path", formatPath), attr("code.function.name", "Encode")]),
                OrganismHostFixture.makeSpan(traceId: trace, spanId: "aaaa000000000003", parentSpanId: parent, name: "Opaque",
                    startNs: base + 50_000_000, endNs: base + 54_000_000, statusCode: 2),
                OrganismHostFixture.makeSpan(traceId: trace, spanId: "aaaa000000000004", parentSpanId: parent, name: "markview.wait",
                    startNs: base + 54_000_000, endNs: base + 62_000_000,
                    attributes: [attr("markview.wait.kind", "retry_backoff")]),
                OrganismHostFixture.makeSpan(traceId: trace, spanId: "aaaa000000000005", parentSpanId: parent, name: "Opaque",
                    startNs: base + 62_000_000, endNs: base + 76_000_000,
                    attributes: [OrganismHostFixture.intAttr("markview.attempt", 2)],
                    links: [["traceId": trace, "spanId": "aaaa000000000003",
                             "attributes": [["key": "markview.retry", "value": ["boolValue": true]]]]])
            ]
            if annotated {
                spans.append(OrganismHostFixture.makeSpan(traceId: trace, spanId: "aaaa000000000006", parentSpanId: parent,
                    name: "Retry once more", startNs: base + 76_000_000, endNs: base + 79_000_000, statusCode: 2,
                    attributes: [attr("markview.step.key", "publish.retry"), OrganismHostFixture.intAttr("markview.attempt", 3)],
                    links: [["traceId": trace, "spanId": "aaaa000000000005",
                             "attributes": [OrganismHostFixture.boolAttr("markview.retry", true)]]]))
            }
            let bundle = try OrganismHostFixture.writeBundle(in: bundleParent, name: name, manifest: [
                "schemaVersion": 1, "gitCommit": commit, "recordingId": name, "name": name,
                "recordingStartUnixNano": String(base), "sourceMode": "local-edits", "sourceSnapshotId": captured
            ], spans: ["resourceSpans": [["resource": ["attributes": [attr("service.name", "orders")]],
                                          "scopeSpans": [["spans": spans]]]]])
            await store.importTrace(bundleURL: bundle, root: repo)?.value
            XCTAssertNil(store.state.error)
            XCTAssertEqual(store.state.activeRecording?.spans.count, annotated ? 6 : 5)
        }
        try await importRun("orders", key: "legacy.order_id", annotated: false)
        XCTAssertEqual(store.state.activeRecording?.spans.first?.events.first?.bindings, [])
        let mappings: [[String: String]] = [
            ["snapshotId": captured, "service": "orders", "operation": "submit", "direction": "send",
             "destination": "orders.created", "attribute": "legacy.order_id", "field": "id"],
            ["snapshotId": captured, "service": "orders", "operation": "submit", "direction": "send",
             "destination": "orders.created", "attribute": "legacy.version", "field": "version"],
            ["snapshotId": captured, "service": "orders", "operation": "submit", "direction": "send",
             "destination": "orders.created", "attribute": "note", "field": "memo"]
        ]
        // The same source can be imported twice with different project boundaries.
        await store.selectRecording(recordingId: nil, root: repo)?.value
        let encode = try XCTUnwrap(store.state.model?.functions.first { $0.name == "Encode" })
        let moveStart = bridge.messages.count
        _ = try await page(store.state, """
            overview();
            body.querySelector('[data-organ-id="' + orders + '"]').click();
            control('edit').click();
            control('kind').value = 'cell';
            control('kind').dispatchEvent(new Event('change'));
            control('target').value = risk;
            const choice = name => Array.from(body.querySelectorAll('input[data-cell]')).find(el => el.dataset.cell.includes(name));
            must(choice('Inspect') && choice('Encode'), 'Individual cells from one file');
            choice('Encode').click();
            control('preview').click();
            return 'sent';
            """)
        try await receive("organismBoundaryPreview", since: moveStart)
        _ = try await page(store.state, """
            must(body.querySelector('.organism-boundary-result').textContent.includes('Encode'), 'Named cell preview');
            control('apply').click();
            return 'apply';
            """)
        try await receive("organismBoundaryApply", since: moveStart)
        let assignment = try XCTUnwrap(store.state.model?.boundaries?.document.rules.last)
        XCTAssertEqual(assignment.members, [encode.id])
        _ = try await page(store.state, """
            const names = id => {
                overview();
                body.querySelector('[data-organ-id="' + id + '"]').click();
                return Array.from(body.querySelectorAll('[data-member-kind="atlasCell"]')).map(el => el.textContent).join(' ');
            };
            const left = names(orders), right = names(risk);
            must(left.includes('Inspect') && !left.includes('Encode') && right.includes('Encode') &&
                !right.includes('Inspect'), 'A single cell changes home');
            return 'moved';
            """)
        try await importRun("modern", key: "order.key", annotated: true)
        await store.selectRecording(recordingId: nil, root: repo)?.value
        try await apply(.init(kind: .remove, ruleId: assignment.id))
        try AtomicFile.write("package format\nfunc Encode() { /* newer */ }\n", to: repo.appendingPathComponent(formatPath))
        await store.build(root: repo)?.value
        try await apply(.init(kind: .move, source: orders, target: risk, members: [format]))
        let restored = CodeOrganismStore(host: host)
        await restored.build(root: repo)?.value
        XCTAssertEqual(restored.state.model?.anatomy?.organs[format]?.groupId, risk)
        await restored.selectSnapshot(snapshotId: savedCommit, root: repo)?.value
        XCTAssertEqual(restored.state.model?.anatomy?.organs[ledger]?.groupId, orders)
        XCTAssertEqual(restored.state.model?.anatomy?.organs[format]?.groupId, orders)
        XCTAssertEqual(restored.state.model?.anatomy?.organGroups?.first { $0.id == orders }?.name, "orders")
        func install(_ rules: [[String: String]]) throws {
            let data = try JSONSerialization.data(withJSONObject: ["schemaVersion": 1, "payloadMappings": rules])
            try AtomicFile.write(data, to: ProjectPaths.organismMappingsFile(repo))
        }
        try install(mappings)
        await restored.selectRecording(recordingId: "orders", root: repo)?.value
        XCTAssertEqual(restored.state.currentSnapshotId, captured)
        XCTAssertEqual(restored.state.model?.anatomy?.organs[ledger]?.groupId, risk)
        XCTAssertEqual(restored.state.model?.anatomy?.organs[format]?.groupId, orders)
        XCTAssertEqual(restored.state.model?.boundaries?.document.rules.count, 1)
        let beforeOpens = bridge.messages.count
        for run in ["orders", "modern"] {
            if run == "modern" {
                await restored.selectRecording(recordingId: run, root: repo)?.value
            }
            let replay = try await page(restored.state, """
                const row = op => view.querySelector('[data-scenario-row][data-operation="' + op + '"]');
                const current = () => body.querySelector('[data-scenario-selected]');
                const field = key => body.querySelector('[data-payload-field="' + key + '"]');
                const modern = st.activeRecording.recordingId === 'modern';
                for (const theme of ['light','dark']) {
                    document.documentElement.dataset.theme = theme;
                    const child = Array.from(view.querySelectorAll('.organism-span-bar')).find(b => b.textContent.includes('Encode'));
                    must(child?.textContent.includes(modern ? 'Crossing · Orders (Project-defined) → risk (Project-defined)' :
                        'Internal · Orders (Project-defined)'), 'Wrong timeline boundary');
                    child.click();
                    const map = view.querySelector('.organism-call-boundary');
                    must(!map.hidden && map.textContent === child.dataset.boundaryLabel, 'Wrong map boundary');
                    must(body.textContent.includes(map.textContent), 'Different selection boundary');
                    const selected = view.querySelector('[data-scenario-row][aria-current="true"]');
                    must(selected.textContent.includes(map.textContent) && current().textContent.includes('10 ms → 40 ms'),
                        'Wrong common timeline selection');
                    Array.from(body.querySelectorAll('button')).find(b => b.textContent === 'Open Snapshot Source').click();
                    overview();
                    body.querySelector('[data-organ-id="' + orders + '"]').click();
                    const sender = Array.from(body.querySelectorAll('[data-member-kind="atlasCell"]')).find(
                        el => el.textContent.includes('orders.created'));
                    must(sender, 'Sender cell');
                    sender.click();
                    const picker = view.querySelector('[data-occurrences]');
                    const audit = Array.from(picker?.options || []).find(o => o.text.includes('audit'));
                    must(audit && picker.options.length >= 2, 'All occurrences of the selected cell');
                    picker.value = audit.value;
                    picker.dispatchEvent(new Event('change'));
                    must(current().textContent.includes('46 ms') && current().textContent.includes('audit'), 'Individual send selection');
                    row('Send').click();
                    must(current().textContent.includes('45 ms') && current().textContent.includes('No confirmed receive') &&
                        !row('Receive') && current().textContent.includes('orders.created'), 'Missing receive invented');
                    must(field('id')?.dataset.capture === 'captured' && field('id').textContent.includes('42') &&
                        field('id').textContent.includes(modern ? 'Producer annotation' : 'Project mapping'), 'Field binding');
                    const metadata = body.querySelector('[data-recorded-metadata]').textContent;
                    must(metadata.includes('order.cents') && metadata.includes('1500') && !field('order.cents') &&
                        !json.includes('private-body-marker') && !json.includes('credential-marker'), 'Unbound data and privacy');
                    if (modern) {
                        must(field('body')?.dataset.capture === 'redacted' && field('price')?.dataset.capture === 'unavailable',
                            'Missing and redacted values');
                        must(field('memo')?.dataset.capture === 'conflict' && field('note')?.dataset.capture === 'conflict',
                            'Both claims remain visible');
                    }
                    view.querySelector('[aria-label="Step to next event"]').click();
                    must(current().textContent.includes('audit-1') && current().textContent.includes('46 ms'), 'Next event');
                    view.querySelector('[aria-label="Step to previous event"]').click();
                    must(field('id') && current().textContent.includes('45 ms'), 'Back to captured ID');
                    view.querySelectorAll('[data-message-event]')[1].click();
                    must(current().textContent.includes('46 ms') && current().textContent.includes('audit-1') &&
                        current().textContent.includes('Unavailable · metadata only') && !field('id'), 'Metadata-only tick');
                    view.querySelector('.organism-gap-bar').click();
                    must(current().textContent.includes('Unobserved interval') && !body.querySelector('[data-explore-source]'),
                        'Gap must not invent source');
                    row('Error').click();
                    must(current().textContent.includes('Observed · no unique source') &&
                        current().textContent.includes('50 ms → 54 ms') && current().textContent.includes('0003'), 'Unmapped error');
                    row('Wait').click();
                    must(current().textContent.includes('54 ms → 62 ms') && current().textContent.includes('retry_backoff'), 'Wait');
                    row('Retry').click();
                    must(current().textContent.includes('62 ms → 76 ms') && current().textContent.includes('0003') &&
                        current().textContent.includes('0005') && row('Retry').textContent.includes('Attempt 2'), 'Retry');
                }
                return 'ok';
                """)
            XCTAssertEqual(replay, "ok")
        }
        let opens = bridge.messages.dropFirst(beforeOpens).compactMap { $0["payload"] as? [String: Any] }
            .filter { ($0["action"] as? String) == "organismOpenSource" }
        XCTAssertEqual(opens.count, 4)
        for request in opens {
            XCTAssertEqual(request["snapshotId"] as? String, captured)
            XCTAssertEqual(request["path"] as? String, formatPath)
            XCTAssertEqual(request["line"] as? Int, 4)
        }
        let url = await restored.resolveSourceURL(snapshotId: captured, path: formatPath, root: repo)
        XCTAssertEqual(try String(contentsOf: XCTUnwrap(url), encoding: .utf8), localText)
        let modeChange = try await page(restored.state, """
            view.querySelector('[data-scenario-row][data-operation="Send"]').click();
            body.querySelector('[data-explore-source]').click();
            return 'requested';
            """)
        XCTAssertEqual(modeChange, "requested")
        XCTAssertTrue(bridge.messages.dropFirst(beforeOpens).contains {
            ($0["payload"] as? [String: Any])?["action"] as? String == "organismSelectRecording"
        })
        await restored.selectRecording(recordingId: nil, root: repo)?.value
        let explored = try await page(restored.state, """
            must(view.querySelector('.organism-scenario-title').textContent.includes('Explore from source'),
                'Mode switch to source');
            must(!view.querySelector('[data-message-event]') && !body.querySelector('[data-payload-field]') &&
                !view.querySelector('.organism-scenario').textContent.includes('Observation gap'), 'Recorded evidence leaked');
            view.querySelector('[data-scenario-control="close"]').click();
            return 'source';
            """)
        XCTAssertEqual(explored, "source")
        let separate = try OrganismHostFixture.writeBundle(in: bundleParent, name: "committed", manifest: [
            "schemaVersion": 1, "gitCommit": commit, "recordingId": "committed", "sourceSnapshotId": savedCommit
        ], spans: ["resourceSpans": [["scopeSpans": [["spans": [OrganismHostFixture.makeSpan(
            traceId: trace, spanId: parent, name: "submit", startNs: 1, endNs: 2
        )]]]]]])
        await restored.importTrace(bundleURL: separate, root: repo)?.value
        XCTAssertNil(restored.state.error)
        await restored.selectRecording(recordingId: "orders", root: repo)?.value
        func selectComparison(_ other: String) async throws {
            let start = bridge.messages.count
            _ = try await page(restored.state, """
                const picker = view.querySelector('#organism-compare-select');
                const option = Array.from(picker.options).find(o => o.value === kind);
                must(option && (kind !== 'committed' || option.textContent.includes('different source snapshot')), 'Compare option');
                picker.value = kind;
                picker.dispatchEvent(new Event('change', { bubbles: true }));
                return 'requested';
                """, kind: other)
            for _ in 0..<50 {
                let payload = bridge.messages.dropFirst(start).compactMap { $0["payload"] as? [String: Any] }
                    .first { $0["action"] as? String == "organismCompare" }
                if let payload, case .organismCompare(let a, let b) = XRayCommand.parse("organismCompare", payload: payload) {
                    XCTAssertEqual(a, "orders")
                    XCTAssertEqual(b, other)
                    await restored.compareRecordings(recordingIdA: a, recordingIdB: b, root: repo)?.value
                    return
                }
                try await Task.sleep(for: .milliseconds(20))
            }
            XCTFail("Missing organismCompare request")
        }
        try await selectComparison("committed")
        XCTAssertNil(restored.state.comparison)
        XCTAssertEqual(restored.state.activeRecording?.recordingId, "orders")
        _ = try await page(restored.state, """
            must(view.querySelector('.organism-status.is-error')?.textContent.includes('different source snapshots'),
                'Incompatible snapshot explanation');
            must(!view.querySelector('.is-run-b'), 'Incompatible run must remain separate');
            return 'explained';
            """)
        try await selectComparison("modern")
        XCTAssertNil(restored.state.error)
        let compare = try XCTUnwrap(restored.state.comparison)
        XCTAssertEqual(compare.placementB?.groups.first { $0.id == risk }?.functionIds, [encode.id])
        XCTAssertEqual(compare.pairs.count, 1)
        XCTAssertEqual(compare.divergences.map(\.kind), [.statusMismatch, .payloadChanged, .retryAdded])
        XCTAssertEqual(compare.onlyInB.first { $0.attemptNumber == 3 }?.durationMs, 3)
        let compared = try await page(restored.state, """
            const button = text => Array.from(body.querySelectorAll('button')).find(b => b.textContent.includes(text));
            const occurrence = () => view.querySelector('[data-scenario-row][aria-current="true"]');
            const current = () => body.querySelector('[data-scenario-selected]');
            const side = s => body.querySelector('[data-comparison-side="' + s + '"]');
            const field = (s, key) => side(s)?.querySelector('[data-payload-field="' + key + '"]');
            for (const theme of ['light','dark']) {
                document.documentElement.dataset.theme = theme;
                window.MVArchitecture.organism.setTheme();
                const lane = s => view.querySelector('.organism-lane.is-run-' + s);
                for (const s of ['b', 'a']) {
                    const bar = Array.from(lane(s).querySelectorAll('.organism-span-bar')).find(b => b.textContent.includes('Encode'));
                    bar.click();
                    const boundary = bar.dataset.boundaryLabel;
                    must(boundary.startsWith(s === 'b' ? 'Crossing · Orders' : 'Internal · Orders') &&
                        occurrence().textContent.includes(boundary) &&
                        view.querySelector('.organism-call-boundary').textContent === boundary,
                        'Run-specific boundary in the track, timeline and map');
                }
                must(lane('a').textContent.includes('Run A: orders') && lane('b').textContent.includes('Run B: modern') &&
                    getComputedStyle(lane('a').querySelector('.organism-span-bar')).borderTopStyle === 'solid' &&
                    getComputedStyle(lane('b').querySelector('.organism-span-bar')).borderTopStyle === 'dashed', 'Text and patterns');
                view.querySelector('[title="Jump to first supported divergence"]').click();
                must(body.textContent.includes('statusMismatch') && body.textContent.includes('0 ms'), 'First observed divergence');
                button('Inspect Run A Span').click();
                must(current().textContent.includes('submit') && occurrence().textContent.includes('submit'), 'Run A sequence');
                lane('a').querySelector('[data-message-event]').click();
                must(side('A').textContent.includes('45 ms') && side('B').textContent.includes('45 ms') &&
                    side('A').textContent.includes('ok') && side('B').textContent.includes('unset') &&
                    side('A').textContent.includes('no confirmed receive') && side('B').textContent.includes('no confirmed receive'),
                    'Independent statuses and recording starts');
                must(field('A','id').dataset.payloadComparison === 'unchanged' && field('A','id').textContent.includes('Project mapping') &&
                    field('B','id').textContent.includes('Producer annotation') && field('B','id').textContent.includes('42'), 'Two bindings');
                must(field('A','version').dataset.payloadComparison === 'changed' && field('A','version').textContent.includes('v1') &&
                    field('B','version').textContent.includes('v2'), 'Actual changed field');
                must(['body', 'price', 'memo', 'note'].every(name => field('A', name).dataset.payloadComparison === 'unavailable' &&
                    field('B', name).dataset.payloadComparison === 'unavailable') &&
                    field('B','memo').dataset.capture === 'conflict' && field('B','body').dataset.capture === 'redacted', 'Inconclusive evidence');
                must(side('A').querySelector('[data-recorded-metadata]').textContent.includes('order.cents') &&
                    side('B').querySelector('[data-recorded-metadata]').textContent.includes('order.cents') &&
                    !json.includes('private-body-marker') && !json.includes('credential-marker'), 'Metadata and privacy');
                side('B').querySelector('button').click();
                must(view.querySelector('.organism-scenario-title').textContent.includes('modern') &&
                    occurrence().dataset.operation === 'Send' && button('Open Snapshot Source'), 'Run B occurrence and mapped participant');
                side('A').querySelector('button').click();
                must(view.querySelector('.organism-scenario-title').textContent.includes('orders') &&
                    occurrence().dataset.operation === 'Send' && button('Open Snapshot Source'), 'Return to Run A participant');
                lane('b').querySelectorAll('[data-message-event]')[1].click();
                must(side('A').textContent.includes('Unavailable · metadata only') && side('B').textContent.includes('Unavailable · metadata only') &&
                    !body.querySelector('[data-payload-comparison="changed"]'), 'Empty paired crossing');
                view.querySelector('[data-unpaired-occurrences]').click();
                must(body.textContent.includes('Missing step key or attempt') && body.textContent.includes('Retry once more · attempt 3') &&
                    body.textContent.includes('76 ms · 3 ms duration · error'), 'Unpaired coverage, retry interval and status');
                button('Retry once more').click();
                must(current().textContent.includes('76 ms → 79 ms') && occurrence().textContent.includes('Retry once more'),
                    'Retry in its own sequence');
                must(view.querySelector('[data-organism-control="compare-revision-select"]'), 'Separate structural comparison');
            }
            return 'compared';
            """)
        XCTAssertEqual(compared, "compared")
        // Even an explicit subsequent revision of this same snapshot's rules cannot
        // reclassify the imported occurrence. Leaving playback restores the newer edit.
        await store.selectSnapshot(snapshotId: captured, root: repo)?.value
        try await apply(.init(kind: .move, source: orders, target: risk, members: [format]))
        XCTAssertEqual(store.state.model?.anatomy?.organs[format]?.groupId, risk)
        await store.selectRecording(recordingId: "orders", root: repo)?.value
        XCTAssertEqual(store.state.model?.anatomy?.organs[format]?.groupId, orders)
        await store.selectRecording(recordingId: nil, root: repo)?.value
        XCTAssertEqual(store.state.model?.anatomy?.organs[format]?.groupId, risk)

        // Two windows opened the same live model. A stale preview cannot replace the winner.
        await store.build(root: repo)?.value
        await restored.build(root: repo)?.value
        let stale = try XCTUnwrap(restored.state.model)
        await restored.changeBoundary(snapshotId: stale.snapshotId, token: try XCTUnwrap(stale.boundaries?.token),
            edit: .init(kind: .rename, source: risk, name: "Other"), root: repo)?.value
        let oldPreview = try XCTUnwrap(restored.state.boundaryPreview)
        try await apply(.init(kind: .rename, source: risk, name: "Risk"))
        await restored.changeBoundary(snapshotId: stale.snapshotId, token: oldPreview.token, root: repo)?.value
        XCTAssertNotNil(restored.state.error)
        await restored.build(root: repo)?.value
        XCTAssertEqual(restored.state.model?.anatomy?.organGroups?.first { $0.id == risk }?.name, "Risk")
        XCTAssertEqual(try originals(), before)

        // Lose the source path and offer two plausible moves. Neither can be
        // assigned until the user chooses a replacement and applies the preview.
        let replacement = "mod:services/alpha/format", other = "mod:services/beta/format"
        try await Task.detached {
            let old = repo.appendingPathComponent("services/orders/format/format.go")
            for service in ["alpha", "beta"] {
                try AtomicFile.write(try Data(contentsOf: old), to: repo.appendingPathComponent("services/\(service)/format/format.go"))
            }
            try FileManager.default.removeItem(at: old)
        }.value
        await store.build(root: repo)?.value
        XCTAssertEqual(store.state.model?.boundaries?.reviews.first?.candidates, [replacement, other])
        let start = bridge.messages.count
        let review = try await page(store.state, """
            overview();
            control('review').click();
            const list = control('replacement');
            must(control('repair').disabled && !list.value, 'No implicit choice');
            must(Array.from(list.options).filter(o => o.text.startsWith('Candidate')).length === 2, 'No alternatives');
            list.value = 'mod:services/alpha/format';
            list.dispatchEvent(new Event('change'));
            control('repair').click();
            return 'ok';
            """)
        XCTAssertEqual(review, "ok")
        try await receive("organismBoundaryPreview", since: start)
        XCTAssertNotEqual(store.state.model?.anatomy?.organs[replacement]?.groupId, risk)
        let confirmation = try await page(store.state, """
            must(body.textContent.includes('services/alpha/format'), 'Missing replacement');
            control('apply').click();
            return 'ok';
            """)
        XCTAssertEqual(confirmation, "ok")
        try await receive("organismBoundaryApply", since: start)
        await restored.build(root: repo)?.value
        XCTAssertEqual(restored.state.model?.boundaries?.reviews.count, 0)
        XCTAssertEqual(restored.state.model?.anatomy?.organs[replacement]?.groupId, risk)
        XCTAssertNotEqual(restored.state.model?.anatomy?.organs[other]?.groupId, risk)
        XCTAssertEqual(try originals(), before)
    }
}
