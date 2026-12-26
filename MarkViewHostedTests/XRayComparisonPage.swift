import AppKit
import Foundation
import MarkViewCore
import WebKit
import XCTest
@testable import MarkView


final class ComparisonBridgeRecorder: NSObject, WKScriptMessageHandler {
    var messages: [[String: Any]] = []
    func userContentController(_ controller: WKUserContentController, didReceive message: WKScriptMessage) {
        if let body = message.body as? [String: Any] { messages.append(body) }
    }
    /// The payloads the page posted for one X-Ray action.
    func sent(_ action: String) -> [[String: Any]] {
        messages.compactMap { $0["payload"] as? [String: Any] }.filter { $0["action"] as? String == action }
    }
}
final class ComparisonPageLoad: NSObject, WKNavigationDelegate {
    var done = false
    func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) { done = true }
}

/// The shipping editor in a hidden web view, with what the page posted to the app.
@MainActor final class ComparisonPage {
    let bridge = ComparisonBridgeRecorder()
    let web: WKWebView
    let loaded = ComparisonPageLoad()
    private let config = WKWebViewConfiguration()
    private let window: NSWindow

    init(editor: String) {
        config.websiteDataStore = .nonPersistent()
        config.userContentController.add(bridge, name: "bridge")
        config.userContentController.addUserScript(MainActor.assumeIsolated { try! BridgeContract(contentsOf: URL(fileURLWithPath: editor + "/js/bridge-contract.json")).userScript })  // the page gets the bridge contract from the app (AR-28)
        let web = WKWebView(frame: NSRect(x: 0, y: 0, width: 1400, height: 900), configuration: config)
        let window = NSWindow(contentRect: web.frame, styleMask: [.titled], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.contentView = web
        self.web = web
        self.window = window
        web.navigationDelegate = loaded
        web.loadFileURL(URL(fileURLWithPath: editor + "/index.html"), allowingReadAccessTo: URL(fileURLWithPath: editor))
    }

    func close() {
        web.stopLoading()
        web.navigationDelegate = nil
        config.userContentController.removeScriptMessageHandler(forName: "bridge")
        window.contentView = nil
        window.close()
    }

    func spin(_ seconds: TimeInterval, until done: () -> Bool = { false }) {
        let end = Date().addingTimeInterval(seconds)
        while !done() && Date() < end { RunLoop.main.run(mode: .default, before: Date().addingTimeInterval(0.005)) }
    }

    /// Run `body` (an async function body) in the page and return its string result.
    func js(_ body: String, timeout: TimeInterval = 30) -> String {
        var out: String?
        web.callAsyncJavaScript(body, arguments: [:], in: nil, in: .page) { result in
            switch result {
            case .success(let value): out = value as? String ?? "\(String(describing: value))"
            case .failure(let error): out = "JSERROR: " + ((error as NSError).userInfo["WKJavaScriptExceptionMessage"] as? String ?? error.localizedDescription)
            }
        }
        spin(timeout) { out != nil }
        return out ?? "TIMEOUT"
    }
}

func expectDetailed(_ condition: Bool, _ message: String, _ detail: String = "", line: UInt = #line) {
    XCTAssertTrue(condition, message + " " + String(detail.prefix(700)), line: line)
}

/// The facts by node that a script of the page returned as JSON.
func parseFacts(_ text: String) -> [String: [String: Any]] {
    guard let data = text.data(using: .utf8), let object = try? JSONSerialization.jsonObject(with: data) as? [String: [String: Any]] else { return [:] }
    return object
}

/// The test's project and the helpers its scripts use, defined on the page's `window`.
let comparisonPrelude = """
window.make = function(opts) {
    opts = opts || {};
    const sha = 'a'.repeat(40);
    const sizes = { 'src/core/engine.js': 120, 'src/core/util.js': 40, 'src/core/fresh.js': 30, 'src/ui/view.js': 200, 'src/ui/panel.js': 80 };
    const owner = path => path.startsWith('src/core') ? 'core' : 'ui';
    const modules = [{ id: 'm:', kind: 'root', name: 'project', files: 5, loc: 470 },
        { id: 'm:src', parent: 'm:', kind: 'dir', name: 'src', path: 'src', files: 5 },
        { id: 'm:src/core', parent: 'm:src', kind: 'dir', name: 'core', path: 'src/core', files: 3 },
        { id: 'm:src/ui', parent: 'm:src', kind: 'dir', name: 'ui', path: 'src/ui', files: 2 }];
    const logical = [{ id: 'l:', kind: 'root', name: 'project' },
        { id: 'l:c:core', parent: 'l:', kind: 'component', name: 'Core', files: 3 },
        { id: 'l:c:ui', parent: 'l:', kind: 'component', name: 'UI', files: 2 }];
    const metrics = {};
    Object.keys(sizes).forEach(path => {
        modules.push({ id: 'm:' + path, parent: 'm:src/' + path.split('/')[1], kind: 'file', name: path.split('/').pop(), path, language: 'javascript', loc: sizes[path], files: 1 });
        logical.push({ id: 'l:f:' + path, parent: 'l:c:' + owner(path), kind: 'file', name: path.split('/').pop(), path, language: 'javascript', loc: sizes[path], files: 1 });
        metrics['m:' + path] = { loc: sizes[path], complexity: 10, commits: 3, bugfixes: 0, isTest: false, tested: true, testFiles: [], lastChanged: 1790000000,
            functions: 4, maxFunctionComplexity: path.includes('engine') ? 25 : 3, maxFunctionName: 'run', complexFunctions: path.includes('engine') ? 1 : 0 };
    });
    const files = [
        { path: 'src/core/engine.js', additions: 10, deletions: 2, ranges: [[5, 14]] },
        { path: 'src/ui/view.js', additions: 3, deletions: 1, ranges: [[20, 22]] },
        { path: 'src/core/fresh.js', additions: 30, deletions: 0, ranges: [[1, 30]] },
        { path: 'src/ui/old-panel.js', additions: 0, deletions: 60, ranges: [], deleted: true },
        { path: 'src/legacy/old.js', additions: 0, deletions: 40, ranges: [], deleted: true }];
    const payload = {
        mode: opts.folder ? 'folder' : opts.project ? undefined : 'pr', root: '/tmp/project', busy: false, filters: [], describing: [], outlining: [],
        searchSummaries: {}, searchAnswers: {}, understandingAnswers: {}, edgeNotes: {}, codeSequenceDiagrams: [], codeSequenceInfo: [],
        automaticState: {}, automaticAnalysis: true,
        snapshot: { views: [{ id: 'modules', nodes: modules, edges: [] }, { id: 'logical', nodes: logical, edges: [{ source: 'l:f:src/ui/view.js', target: 'l:f:src/core/engine.js', kind: 'imports', weight: 1 }] }],
            coverage: {}, metrics, deploymentHints: [], scannedAt: '2026-11-08T10:00:00Z',
            components: [{ id: 'core', name: 'Core', purpose: 'The engine' }, { id: 'ui', name: 'UI', purpose: 'The screens' }],
            assignments: { 'src/legacy/old.js': { component: 'core' }, 'src/ui/old-panel.js': { component: 'ui' } }, overrides: {} },
        prSources: [{ id: 'local', title: 'All changes vs main' }, { id: 'at:' + sha, title: 'Working copy vs aaaaaaaa (2026-11-05 14:32) Fix it' }],
        pr: opts.noChange ? undefined : { source: { id: 'at:' + sha, title: 'Working copy vs aaaaaaaa (2026-11-05 14:32) Fix it' }, files, reviewed: false, dependencies: [], chat: [],
            analysis: opts.analysis ? { summary: 'Touches the engine', verdict: 'attention', impact: [{ component: 'core', risk: 'low', note: 'Small and covered' }], risks: [], checks: [] } : undefined },
        history: opts.history };
    return JSON.parse(JSON.stringify(payload));
};
window.cyNow = () => document.getElementById('arch-graph')._cyreg.cy;
window.afterRender = async function() {
    await new Promise(r => setTimeout(r, 80));
};
window.waitFor = async function(fn, ms) {
    const end = performance.now() + (ms || 3000);
    while (performance.now() < end) {
        if (fn()) return true;
        await new Promise(r => setTimeout(r, 15));
    }
    return !!fn();
};
window.settle = async function(minNodes) {
    await window.waitFor(() => {
        const g = document.getElementById('arch-graph')._cyreg;
        return g && g.cy && g.cy.nodes().length >= (minNodes || 1);
    }, 15000);
    await window.afterRender();
};
window.node = id => window.cyNow().getElementById(id);
window.info = id => { const n = window.node(id); return n.length ? { label: n.data('label'), changed: n.data('changed'), removed: n.data('removed'), dimmed: n.data('dimmed'),
    fill: n.data('fill'), parent: n.parent().length ? n.parent().id() : '', border: n.style('border-style'), halo: Number(n.style('underlay-opacity')), w: n.data('w') } : null; };
"""
