import AppKit
import Foundation
import MarkViewCore
import WebKit
import XCTest
@testable import MarkView

private func processFixture() throws -> (URL, ProcessGraph, ArchView) {
    let root = FileManager.default.temporaryDirectory.appendingPathComponent("mv-process-" + UUID().uuidString)
    try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
    let text = (1...120).map { "value_\($0) = \($0)" }.joined(separator: "\r\n")
    try text.write(to: root.appendingPathComponent("flow.py"), atomically: true, encoding: .utf8)
    let source = ProcessGraph.Source(path: "flow.py", line: 1, endLine: 120, note: "The selected source range.")
    let nodes = ["entry", "result"].map {
        ProcessGraph.Node(id: $0, details: .init(title: $0, explanation: "Handles the request", input: "Request", output: "Result"),
                          sources: [source])
    }
    let graph = ProcessGraph(summary: .init(title: "Request", question: "How is the request handled?", takeaway: "Source-backed flow."),
                             nodes: nodes,
                             edges: [.init(id: "handoff", ends: .init(from: "entry", to: "result"), label: "Pass result", sources: [source])])
    let modules = ArchView(id: "modules", nodes: [ArchNode(id: "m:", kind: "root", name: "Fixture", signature: "root-v1"),
        ArchNode(id: "m:flow.py", parent: "m:", kind: "file", name: "flow.py", path: "flow.py", language: "python", signature: "file-v1")], edges: [])
    return (root, graph, modules)
}

@MainActor
private final class ProcessTestHost: ArchitectureHost {
    var snapshot: ArchitectureSnapshot?
    let project: URL?
    let projectRoot: URL? = nil
    var rootPath: String?
    var status: String?
    var isBusy = false
    var response: ProcessGraph
    var calls = 0
    var pageRevisions = 0
    var error: String?
    var reply: ((CLICompletion.Request) throws -> [String: Any])?
    private var token = 0

    init(root: URL, graph: ProcessGraph, modules: ArchView) {
        project = root
        rootPath = root.standardizedFileURL.path
        response = graph
        snapshot = ArchitectureSnapshot(views: [modules], coverage: [:], deploymentHints: [], scannedAt: Date())
    }

    func processView(_ view: String) -> ArchView? { snapshot?.view(view) }
    func outline(for path: String) -> XRayContent.Outline? { nil }
    func commit(_ next: ArchitectureSnapshot, db: SemanticDatabase?) { snapshot = next }
    func show(_ next: ArchitectureSnapshot) { snapshot = next }
    func answerCache(_ root: URL) -> URL { root }
    func bump() { pageRevisions += 1 }
    func setError(_ message: String?) { error = message }
    func setStatus(_ text: String?) { status = text }
    func beginRun() -> Int { token += 1; isBusy = true; return token }
    func endRun(_ run: Int) { if run == token { isBusy = false } }
    func assistantCall(_ request: CLICompletion.Request, as operation: AssistantOperation, root: URL, db: SemanticDatabase?,
                       call: Int, fresh: Bool) async throws -> [String: Any] {
        try request.validateSchema()
        calls += 1
        if let reply { return try reply(request) }
        let data = try JSONEncoder().encode(response)
        return try XCTUnwrap(JSONSerialization.jsonObject(with: data) as? [String: Any])
    }
}

extension EditorHostTests {
    func testProcessSourceClippingAndChangedSource() throws {
        let (root, graph, _) = try processFixture()
        defer { try? FileManager.default.removeItem(at: root) }
        let inspected = try ProcessGraphSource.inspect(graph, root: root, allowedPaths: ["flow.py"])
        let snippet = try ProcessGraphSource.snippet(key: "selected", source: graph.nodes[0].sources[0], root: root,
                                                   allowedPaths: ["flow.py"], expectedHash: inspected.hashes["flow.py"])
        XCTAssertEqual(snippet.line, 1)
        XCTAssertEqual(snippet.endLine, 80)
        XCTAssertEqual(snippet.requestedEndLine, 120)
        XCTAssertFalse(snippet.code.contains("\r"))
        XCTAssertFalse(snippet.stale)
        XCTAssertTrue(snippet.truncated)
        XCTAssertEqual(inspected.signatures["flow.py"], ArchitectureScanner.sourceSignature("flow.py", root: root))
        try ("changed = True\n" + snippet.code + String(repeating: "\n", count: 100))
            .write(to: root.appendingPathComponent("flow.py"), atomically: true, encoding: .utf8)
        let changed = try ProcessGraphSource.snippet(key: "selected", source: graph.nodes[0].sources[0], root: root,
                                                   allowedPaths: ["flow.py"], expectedHash: inspected.hashes["flow.py"])
        XCTAssertTrue(changed.stale)
        XCTAssertTrue(changed.code.hasPrefix("changed = True"))
    }

    func testProcessSourceRejectsEscapingSymlinkAndUnknownFiles() throws {
        let (root, graph, _) = try processFixture()
        let (outside, _, _) = try processFixture()
        defer { try? FileManager.default.removeItem(at: root); try? FileManager.default.removeItem(at: outside) }
        try FileManager.default.createSymbolicLink(at: root.appendingPathComponent("linked.py"),
                                                  withDestinationURL: outside.appendingPathComponent("flow.py"))
        let source = ProcessGraph.Source(path: "linked.py", line: 1, endLine: 2)
        XCTAssertThrowsError(try ProcessGraphSource.snippet(key: "x", source: source, root: root,
                                                           allowedPaths: ["linked.py"], expectedHash: nil))
        XCTAssertThrowsError(try ProcessGraphSource.inspect(graph, root: root, allowedPaths: []))
    }

    @MainActor func testProcessTracePersistsAndSourceSelectionUsesSavedEvidence() async throws {
        let (root, graph, modules) = try processFixture()
        defer { try? FileManager.default.removeItem(at: root) }
        let host = ProcessTestHost(root: root, graph: graph, modules: modules)
        let store = ProcessGraphStore(host: host)
        let task = store.trace(question: graph.question, root: root, db: nil)
        await task?.value
        let saved = try XCTUnwrap(host.snapshot?.processGraphs?.first)
        XCTAssertEqual(saved.graph.question, graph.question)
        XCTAssertEqual(host.calls, 1)
        XCTAssertFalse(host.isBusy)
        XCTAssertFalse(store.state.tracing)
        store.loadLevel(scenario: saved.id, parent: nil)
        XCTAssertEqual(store.state.levels[saved.id + "|"]?.edges.count, 1)
        let read = store.loadSource(scenario: saved.id, node: "entry", index: 0, root: root)
        await read?.value
        let key = saved.id + "|entry|0"
        XCTAssertEqual(store.state.snippets[key]?.path, "flow.py")
        XCTAssertFalse(try XCTUnwrap(store.state.snippets[key]?.stale))
        XCTAssertEqual(host.pageRevisions, 0, "Level and source selection must not rebuild the architecture payload")
        XCTAssertNil(store.loadSource(scenario: saved.id, node: "unknown", index: 0, root: root))
        XCTAssertNil(store.loadSource(scenario: saved.id, node: "entry", index: 7, root: root))
    }

    @MainActor func testProcessResetCancelsPendingTrace() async throws {
        let (root, graph, modules) = try processFixture()
        defer { try? FileManager.default.removeItem(at: root) }
        let host = ProcessTestHost(root: root, graph: graph, modules: modules)
        let store = ProcessGraphStore(host: host)
        let task = store.trace(question: graph.question, root: root, db: nil)
        store.reset()
        await task?.value
        XCTAssertNil(host.snapshot?.processGraphs)
        XCTAssertFalse(store.state.tracing)
        XCTAssertTrue(store.state.snippets.isEmpty)
    }

    func testProcessSnapshotsRemainBackwardCompatible() throws {
        let (root, graph, modules) = try processFixture()
        defer { try? FileManager.default.removeItem(at: root) }
        var snapshot = ArchitectureSnapshot(views: [modules], coverage: [:], deploymentHints: [], scannedAt: Date())
        let old = try JSONEncoder().encode(snapshot)
        XCTAssertNil(try JSONDecoder().decode(ArchitectureSnapshot.self, from: old).processGraphs)
        snapshot.processGraphs = [.init(graph: graph, signatures: ["flow.py": "v1"], sourceHashes: ["flow.py": "hash"])]
        let restored = try JSONDecoder().decode(ArchitectureSnapshot.self, from: JSONEncoder().encode(snapshot))
        XCTAssertEqual(restored.processGraphs, snapshot.processGraphs)
    }

    @MainActor func testProcessDiscoveryAndTraceReuseOnlyTheSameScannedScope() async throws {
        let (root, graph, modules) = try processFixture()
        defer { try? FileManager.default.removeItem(at: root) }
        let host = ProcessTestHost(root: root, graph: graph, modules: modules)
        let store = ProcessGraphStore(host: host)
        let target = ProcessTarget(view: "logical", node: "billing")
        var files = modules
        files.nodes.append(ArchNode(id: "other", kind: "file", name: "unrelated", path: "other.py", language: "python", signature: "v1"))
        var owned = modules.nodes[1]
        owned.parent = "billing"
        let logical = ArchView(id: "logical", nodes: [ArchNode(id: "billing", kind: "component", name: "Billing"), owned], edges: [])
        host.snapshot?.views = [files, logical]
        var entry = "flow.py"
        host.reply = { request in
            XCTAssertTrue(request.prompt.contains("Billing"))
            XCTAssertFalse(request.prompt.contains("other.py"))
            return ["flows": [["title": "Handle request", "question": graph.question,
                               "source": ["path": entry, "line": 1, "endLine": 5, "note": "Entry"]]]]
        }
        func find() async { await store.run(.discover, target: target, language: "document", root: root, db: nil)?.value }
        await find()
        XCTAssertEqual(host.snapshot?.processCatalogs?.first?.flows.first?.source.path, "flow.py")
        let db = try await SemanticDatabase.open(workspacePath: root)
        try await db.saveArchitecture(try XCTUnwrap(host.snapshot))
        host.snapshot = await db.loadArchitecture()
        await find()
        XCTAssertEqual(host.calls, 1, "Reopening the persisted catalog is a cache hit")
        let modulesIndex = try XCTUnwrap(host.snapshot?.views.firstIndex { $0.id == "modules" })
        let otherIndex = try XCTUnwrap(host.snapshot?.views[modulesIndex].nodes.firstIndex { $0.path == "other.py" })
        host.snapshot?.views[modulesIndex].nodes[otherIndex].signature = "changed elsewhere"
        await find()
        XCTAssertEqual(host.calls, 1)
        let fileIndex = try XCTUnwrap(host.snapshot?.views[modulesIndex].nodes.firstIndex { $0.path == "flow.py" })
        host.snapshot?.views[modulesIndex].nodes[fileIndex].signature = "changed inside"
        await find()
        XCTAssertEqual(host.calls, 2)
        entry = "other.py"
        await store.run(.discover, target: target, language: "French", root: root, db: nil)?.value
        XCTAssertEqual(host.snapshot?.processCatalogs?.count, 1, "An invalid cross-scope answer must not replace a saved catalog")
        XCTAssertNotNil(host.error)
        host.reply = nil
        await store.trace(question: graph.question, target: target, root: root, db: nil)?.value
        let scoped = try XCTUnwrap(store.state.selectedScenario)
        await store.trace(question: graph.question, target: target, root: root, db: nil)?.value
        XCTAssertEqual(host.calls, 4)
        XCTAssertEqual(scoped, store.state.selectedScenario)
        await store.trace(question: graph.question, root: root, db: nil)?.value
        XCTAssertNotEqual(scoped, store.state.selectedScenario)
        XCTAssertEqual(host.snapshot?.processGraphs?.count, 2)
    }

    /// BUG-154: the assistant cites an entry a few lines past the end of its file (lines 21-120 of a 72-line file). A flow is kept
    /// when its entry touches the scanned code of the scope, the part inside the file is saved, and a flow that does not touch the
    /// code is left out on its own instead of discarding every suggested flow.
    @MainActor func testProcessDiscoveryKeepsFlowsWhoseEntryTouchesTheCode() async throws {
        let (root, graph, modules) = try processFixture()
        defer { try? FileManager.default.removeItem(at: root) }
        let host = ProcessTestHost(root: root, graph: graph, modules: modules)
        let store = ProcessGraphStore(host: host)
        func flow(_ title: String, _ path: String, _ line: Int, _ endLine: Int) -> [String: Any] {
            ["title": title, "question": "How does \(title.lowercased()) work?",
             "source": ["path": path, "line": line, "endLine": endLine, "note": "Entry"]]
        }
        host.reply = { _ in
            ["flows": [flow("Handle request", "flow.py", 1, 5),
                       flow("Settle payment", "flow.py", 100, 200),
                       flow("Send receipt", "flow.py", 130, 140),
                       flow("Import data", "other.py", 1, 5),
                       flow("handle request", "flow.py", 10, 12)]]
        }
        await store.run(.discover, target: ProcessTarget(), language: "document", root: root, db: nil)?.value
        XCTAssertNil(host.error)
        let flows = try XCTUnwrap(host.snapshot?.processCatalogs?.first?.flows)
        XCTAssertEqual(flows.map(\.title), ["Handle request", "Settle payment"],
                       "An entry that runs past the end of its file still touches the code; one past the end, outside the scanned files "
                       + "or with a title already used does not")
        XCTAssertEqual(flows.map(\.source.endLine), [5, 120], "The saved entry is the part inside the file")

        host.reply = { _ in ["flows": [flow("Send receipt", "flow.py", 130, 140), flow("Import data", "other.py", 1, 5)]] }
        await store.run(.discover, target: ProcessTarget(), language: "French", root: root, db: nil)?.value
        XCTAssertEqual(host.snapshot?.processCatalogs?.count, 1, "No suggested flow touches the code: nothing is saved")
        let error = try XCTUnwrap(host.error)
        XCTAssertTrue(error.contains("None of the 2 suggested flows"), error)
    }

    @MainActor func testProcessSymbolDiscoveryRequiresEvidenceInsideSelectedDeclaration() async throws {
        let (root, graph, modules) = try processFixture()
        defer { try? FileManager.default.removeItem(at: root) }
        let host = ProcessTestHost(root: root, graph: graph, modules: modules)
        host.snapshot?.views.append(ArchView(id: "code", nodes: [
            ArchNode(id: "first", kind: "entity", name: "first", path: "flow.py", line: 4),
            ArchNode(id: "second", kind: "entity", name: "second", path: "flow.py", line: 12)
        ], edges: []))
        let domain = try await ProcessDomain.resolve(.init(view: "code", node: "first"), host: host)
        XCTAssertTrue(domain.containsEntry(.init(path: "flow.py", line: 7, endLine: 9)))
        XCTAssertFalse(domain.containsEntry(.init(path: "flow.py", line: 12, endLine: 14)))
    }

    @MainActor func testProcessTranslationKeepsCitationsAndGraphStructure() async throws {
        let (root, graph, modules) = try processFixture()
        defer { try? FileManager.default.removeItem(at: root) }
        let host = ProcessTestHost(root: root, graph: graph, modules: modules)
        let store = ProcessGraphStore(host: host)
        await store.trace(question: graph.question, root: root, db: nil)?.value
        let original = try XCTUnwrap(store.state.selectedScenario)
        host.reply = { request in
            let json = try XCTUnwrap(request.prompt.components(separatedBy: "\n").last)
            let strings = try JSONDecoder().decode([String].self, from: Data(json.utf8))
            return ["strings": strings.map { "FR " + $0 }]
        }
        await store.run(.translate(original), target: .init(), language: "French", root: root, db: nil)?.value
        let saved = try XCTUnwrap(host.snapshot?.processGraphs?.last)
        XCTAssertEqual(saved.graph.title, "FR " + graph.title)
        XCTAssertEqual(saved.graph.nodes[0].explanation, "FR " + graph.nodes[0].explanation)
        XCTAssertEqual(saved.graph.edges[0].label, "FR " + graph.edges[0].label)
        XCTAssertEqual(saved.graph.nodes[0].sources[0].note, "FR The selected source range.")
        XCTAssertEqual(saved.graph.nodes.map(\.id), graph.nodes.map(\.id))
        XCTAssertEqual(saved.graph.edges[0].from, graph.edges[0].from)
        XCTAssertEqual(saved.graph.nodes[0].sources[0].line, graph.nodes[0].sources[0].line)
        await store.run(.translate(original), target: .init(), language: "French", root: root, db: nil)?.value
        XCTAssertEqual(store.state.selectedScenario, saved.id)
        XCTAssertEqual(host.calls, 2)
    }

    func testProcessCommandsRejectMalformedSelection() {
        XCTAssertEqual(XRayCommand.parse("traceProcess", payload: ["question": "  Process?  "]), .traceProcess(question: "Process?"))
        XCTAssertNil(XRayCommand.parse("traceProcess", payload: ["question": " "]))
        XCTAssertNil(XRayCommand.parse("discoverProcesses", payload: ["view": "code"]))
        XCTAssertNil(XRayCommand.parse("traceProcess", payload: ["question": "Q", "node": "part"]))
        XCTAssertNil(XRayCommand.parse("translateProcess", payload: ["scenario": "id", "language": "unknown"]))
        XCTAssertEqual(XRayCommand.parse("processLevel", payload: ["scenario": "saved"]), .processLevel(scenario: "saved", parent: nil))
        XCTAssertNil(XRayCommand.parse("processSource", payload: ["scenario": "saved", "node": "entry", "index": -1]))
        XCTAssertNil(XRayCommand.parse("processSource", payload: ["scenario": "saved", "node": "entry", "index": 8]))
        XCTAssertEqual(XRayCommand.parse("processSource", payload: ["scenario": "saved", "node": "entry", "index": 0]),
                       .processSource(scenario: "saved", node: "entry", index: 0))
    }
}


extension EditorHostTests {
    @MainActor func testProcessGraphGroupsCodeAndViewportInShippingEditor() throws {
        let editor = try XCTUnwrap(Bundle.main.url(forResource: "index", withExtension: "html", subdirectory: "Editor"))
            .deletingLastPathComponent()
        let repository = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
        let checks = try String(contentsOf: repository.appendingPathComponent("tools/tests/process-graph-web-checks.js"), encoding: .utf8)
        let fixture = try ProcessGraphWebFixture.json()
        _ = NSApplication.shared
        let configuration = WKWebViewConfiguration()
        configuration.websiteDataStore = .nonPersistent()
        let bridge = ArchitectureBridgeRecorder()
        configuration.userContentController.add(bridge, name: "bridge")
        let contract = try BridgeContract(contentsOf: editor.appendingPathComponent("js/bridge-contract.json"))
        configuration.userContentController.addUserScript(contract.userScript)
        let web = WKWebView(frame: NSRect(x: 0, y: 0, width: 1200, height: 800), configuration: configuration)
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
        func spin(_ seconds: TimeInterval, until done: () -> Bool) {
            let end = Date().addingTimeInterval(seconds)
            while !done() && Date() < end {
                RunLoop.main.run(mode: .default, before: Date().addingTimeInterval(0.05))
            }
        }
        let loaded = ArchitecturePageLoad()
        web.navigationDelegate = loaded
        web.loadFileURL(editor.appendingPathComponent("index.html"), allowingReadAccessTo: editor)
        spin(20) { loaded.done }
        XCTAssertTrue(loaded.done, "shipping editor loaded")
        guard loaded.done else { return }
        var result: Result<Any, Error>?
        web.callAsyncJavaScript(checks + "\nconst state = ProcessGraphWebChecks.setup(JSON.parse(fixtureJSON));"
                                + " return JSON.stringify(await ProcessGraphWebChecks.run(state));",
                                arguments: ["fixtureJSON": fixture], in: nil, in: .page) { result = $0 }
        spin(60) { result != nil }
        let response = try XCTUnwrap(result, "process graph checks finished").get()
        let encoded = try XCTUnwrap(response as? String)
        let summary = try XCTUnwrap(JSONSerialization.jsonObject(with: Data(encoded.utf8)) as? [String: Int])
        XCTAssertGreaterThanOrEqual(summary["passed"] ?? 0, 41)
        XCTAssertEqual(summary["blocks"], 74)
    }
}
