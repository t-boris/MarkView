import Foundation
import MarkViewCore
import WebKit
import XCTest
@testable import MarkView

/// The committed execution fixture: its repository, commit and the store that built it.
struct OrganismExecutionRun {
    let store: CodeOrganismStore
    let repo: URL
    let sha: String
}

extension EditorHostTests {
    @MainActor
    func checkExecution(web: WKWebView, bridge: ArchitectureBridgeRecorder) async throws {
        let fixture = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
            .appendingPathComponent("Tests/Fixtures/OrganismExecution")
        let repo = FileManager.default.temporaryDirectory.appendingPathComponent("mv-execution-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: repo) }
        let (sha, scenario) = try await Task.detached { try Self.commitExecutionFixture(fixture, into: repo) }.value
        var snapshot = ArchitectureSnapshot(views: [], coverage: [:], deploymentHints: [], scannedAt: Date())
        snapshot.processGraphs = [scenario]
        let host = OrganismTestHost(project: repo, snapshot: snapshot)
        let store = CodeOrganismStore(host: host)
        await store.build(mode: "commit", gitRevision: sha, root: repo)?.value
        XCTAssertNil(store.state.error)
        let json = try organismStateJSON(store.editorState)
        let run = OrganismExecutionRun(store: store, repo: repo, sha: sha)
        let recorded = try await importRowHistory(run)
        let before = bridge.messages.count
        let result = try await organismScriptResult(web, organismExecutionScript, arguments: ["root": repo.path, "json": json, "recorded": recorded], missing: "No result")
        XCTAssertEqual(result, "passed")
        checkExecutionSources(organismSourceOpens(bridge, after: before), snapshotId: store.state.currentSnapshotId)
        try await checkScenarioTimeline(web: web, bridge: bridge, input: OrganismTimelineInput(store: store, repo: repo, commit: json, recorded: recorded))
    }

    /// Copies the fixture into a new repository, commits it and builds the saved process graph against it.
    nonisolated private static func commitExecutionFixture(_ fixture: URL, into repo: URL) throws -> (String, ProcessScenario) {
        try FileManager.default.copyItem(at: fixture, to: repo)
        try OrganismHostFixture.git(["init", "-q"], in: repo)
        try OrganismHostFixture.git(["add", "."], in: repo)
        try OrganismHostFixture.git(["-c", "user.name=Test", "-c", "user.email=test@example.com", "commit", "-qm", "Fixture"], in: repo)
        let path = "services/worker/tasks.ts"
        let graph = savedCheckGraph(path: path)
        let inspected = try ProcessGraphSource.inspect(graph, root: repo, allowedPaths: [path])
        return (try OrganismHostFixture.git(["rev-parse", "HEAD"], in: repo),
                ProcessScenario(graph: graph, signatures: inspected.signatures, sourceHashes: inspected.hashes))
    }

    nonisolated private static func savedCheckGraph(path: String) -> ProcessGraph {
        let site = ProcessGraph.Source(path: path, line: 4, endLine: 4)
        let nodes = ["start", "quote", "reserve", "wait"].map { id in
            ProcessGraph.Node(id: id, kind: id == "start" ? .fork : id == "wait" ? .join : .action,
                              details: .init(title: id, explanation: "Promise.all", input: "", output: ""), sources: [site])
        }
        let edges = ["quote", "reserve"].flatMap { id in
            [ProcessGraph.Edge(id: id, ends: .init(from: "start", to: id), kind: .parallel, label: "Start", sources: [site]),
             ProcessGraph.Edge(id: id + "-done", ends: .init(from: id, to: "wait"), label: "Fulfilled", sources: [site])]
        }
        return ProcessGraph(summary: .init(title: "Saved check", question: "What can run together?", takeaway: "Both"), nodes: nodes, edges: edges)
    }

    private func rowSpans(trace: String, base: Int64) -> [[String: Any]] {
        let operations = [("INSERT", 6, "42", "v1"), ("UPDATE", 10, "42", "v2"),
                          ("SELECT", 9, "17", "v2"), ("SELECT", 10, "42", "v2"), ("SELECT", 10, "42", "")]
        var spans = operations.enumerated().map { i, op in
            let start = base + Int64(i) * 10_000_000
            let path = i < 2 ? "services/orders/write.ts" : "services/worker/read.ts"
            return OrganismHostFixture.makeSpan(
                SpanIdentity(traceId: trace, spanId: "aaaa00000000000\(i + 1)"),
                name: op.0,
                SpanTiming(startNs: start, endNs: start + 5_000_000),
                SpanDetail(attributes: [
                    OrganismHostFixture.strAttr("code.file.path", path),
                    OrganismHostFixture.intAttr("code.line.number", op.1),
                    OrganismHostFixture.strAttr("db.namespace", "shop"),
                    OrganismHostFixture.strAttr("db.collection.name", "sales.orders"),
                    OrganismHostFixture.strAttr("db.operation.name", op.0),
                    OrganismHostFixture.strAttr("markview.state.key", "order_id=" + op.2),
                    OrganismHostFixture.strAttr("markview.state.version", op.3),
                    OrganismHostFixture.boolAttr("markview.state.committed", i < 2)
                ])
            )
        }
        spans.append(OrganismHostFixture.makeSpan(
            SpanIdentity(traceId: trace, spanId: "aaaa000000000006"),
            name: "Identity check",
            SpanTiming(startNs: base + 60_000_000, endNs: base + 65_000_000),
            SpanDetail(attributes: [
                OrganismHostFixture.strAttr("code.file.path", "services/pricing/quote.ts"),
                OrganismHostFixture.intAttr("code.line.number", 13),
                OrganismHostFixture.strAttr("markview.guard.rule", "authenticate")
            ])
        ))
        return spans
    }

    /// Imports the recorded row history and returns the editor state that holds it.
    @MainActor private func importRowHistory(_ run: OrganismExecutionRun) async throws -> String {
        let store = run.store, repo = run.repo, sha = run.sha
        let base: Int64 = 1_700_000_000_000_000_000
        let trace = "0123456789abcdef0123456789abcdef"
        let spans = rowSpans(trace: trace, base: base)
        let bundle = try OrganismHostFixture.writeBundle(in: repo, name: "run", manifest: [
            "schemaVersion": 1, "gitCommit": sha, "recordingId": "rows", "name": "Row history"
        ], spans: ["resourceSpans": [["resource": ["attributes": [OrganismHostFixture.strAttr("service.name", "fixture")]],
                                      "scopeSpans": [["spans": spans]]]]])
        await store.importTrace(bundleURL: bundle, root: repo)?.value
        XCTAssertNil(store.state.error)
        return try organismStateJSON(store.editorState)
    }

    private func checkExecutionSources(_ opens: [[String: Any]], snapshotId: String?) {
        let expected = [("worker/tasks.ts", 3), ("worker/tasks.ts", 12), ("orders/write.ts", 6), ("worker/read.ts", 9), ("worker/read.ts", 3),
                        ("pricing/quote.ts", 9), ("pricing/quote.ts", 14), ("pricing/quote.ts", 19), ("pricing/quote.ts", 1),
                        ("pricing/quote.ts", 20), ("pricing/quote.ts", 4),
                        ("pricing/quote.ts", 21), ("pricing/quote.ts", 13)]
        XCTAssertEqual(opens.count, 2 * expected.count)
        for (index, message) in opens.enumerated() {
            let site = expected[index % expected.count]
            XCTAssertEqual(message["snapshotId"] as? String, snapshotId)
            XCTAssertEqual(message["path"] as? String, "services/" + site.0)
            XCTAssertEqual(message["line"] as? Int, site.1)
        }
    }
}

/// Follows control flow, state and exchanges of the execution fixture through the inspector in both themes.
private let organismExecutionScript = """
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
