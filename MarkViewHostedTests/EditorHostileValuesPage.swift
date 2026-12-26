import AppKit
import WebKit
import XCTest
@testable import MarkView

/// The shipping editor page in a hidden window, with the bridge that drives it and the tally of the checks made against it.
@MainActor
final class EditorHostileValuesPage {
    var failures = 0
    var checks = 0
    let editor: String
    let delegate = RecordingDelegate()
    let bridge: WebViewBridge
    let web: WKWebView
    private let window: NSWindow
    private let loaded = Loaded()

    private final class Loaded: NSObject, WKNavigationDelegate {
        var done = false
        func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) { done = true }
    }

    init(editor: String, contract: BridgeContract) {
        self.editor = editor
        bridge = WebViewBridge(contract: contract)
        bridge.delegate = delegate
        let config = WKWebViewConfiguration()
        config.userContentController.add(bridge.messages, name: "bridge")
        config.userContentController.addUserScript(MainActor.assumeIsolated { contract.userScript })
        web = WKWebView(frame: NSRect(x: 0, y: 0, width: 1100, height: 760), configuration: config)
        window = NSWindow(contentRect: web.frame, styleMask: [.titled], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.alphaValue = 0
    }

    func close() { web.stopLoading(); window.close() }

    /// Loads the page and waits for it.
    func load() {
        window.contentView = web
        web.navigationDelegate = loaded
        web.loadFileURL(URL(fileURLWithPath: editor + "/index.html"), allowingReadAccessTo: URL(fileURLWithPath: editor))

        spin(30) { loaded.done }
        check(loaded.done, "the shipping editor page loaded")
        spin(10) { page("return String(typeof window.setContent === 'function' && typeof window.mvSetDocument === 'function');") == "true" }
    }

    func check(_ ok: Bool, _ message: String, _ detail: String = "") {
        checks += 1
        if !ok { failures += 1 }
        print("\(ok ? "ok  " : "FAIL") \(message) \(ok ? "" : String(detail.prefix(700)))")
    }

    func spin(_ seconds: TimeInterval, until done: () -> Bool = { false }) {
        let end = Date().addingTimeInterval(seconds)
        while !done() && Date() < end { RunLoop.main.run(mode: .default, before: Date().addingTimeInterval(0.005)) }
    }

    func page(_ body: String, _ arguments: [String: Any] = [:], timeout: TimeInterval = 30) -> String {
        var out: String?
        web.callAsyncJavaScript(body, arguments: arguments, in: nil, in: .page) { result in
            switch result {
            case .success(let value): out = value as? String ?? "\(String(describing: value))"
            case .failure(let error): out = "JSERROR: " + ((error as NSError).userInfo["WKJavaScriptExceptionMessage"] as? String ?? error.localizedDescription)
            }
        }
        spin(timeout) { out != nil }
        return out ?? "TIMEOUT"
    }

    /// What the recorders hold, compared with `expected` (name and arguments, in order) inside the page. "ok" when equal.
    func compare(_ expected: [[String: Any]]) -> String {
        page("""
        const canon = (v) => Array.isArray(v) ? v.map(canon) : (v && typeof v === 'object') ? Object.keys(v).sort().reduce((o, k) => { o[k] = canon(v[k]); return o; }, {}) : v;
        const same = (a, b) => JSON.stringify(canon(a)) === JSON.stringify(canon(b));
        const got = window.__spy; window.__spy = [];
        if (got.length !== expected.length) return 'count ' + got.length + ' of ' + expected.length + ': ' + got.map(g => g.name).join(',');
        for (let i = 0; i < got.length; i++) {
          if (got[i].name !== expected[i].name) return 'name ' + got[i].name + ' != ' + expected[i].name;
          if (!same(got[i].args, expected[i].args)) return 'args of ' + got[i].name + ': ' + JSON.stringify(got[i].args).slice(0, 300);
        }
        return 'ok';
        """, ["expected": expected])
    }
}
