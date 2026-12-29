import AppKit
import WebKit
import XCTest
import MarkViewCore
@testable import MarkView

@MainActor private func spin(_ seconds: TimeInterval, until done: () -> Bool = { false }) {
    let end = Date().addingTimeInterval(seconds)
    while !done() && Date() < end { RunLoop.main.run(mode: .default, before: Date().addingTimeInterval(0.005)) }
}

private final class Loaded: NSObject, WKNavigationDelegate {
    var done = false
    func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) { done = true }
}

/// A hidden window around a web view; the page is `file` of the editor folder.
@MainActor private final class Page {
    let web: WKWebView
    let window: NSWindow
    let loaded = Loaded()
    init(file: String, handlerName: String, handler: WKScriptMessageHandler, contract: BridgeContract) {
        let config = WKWebViewConfiguration()
        config.userContentController.add(handler, name: handlerName)
        config.userContentController.addUserScript(contract.userScript)
        web = WKWebView(frame: NSRect(x: 0, y: 0, width: 1100, height: 760), configuration: config)
        window = NSWindow(contentRect: web.frame, styleMask: [.titled], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.alphaValue = 0
        window.contentView = web
        web.navigationDelegate = loaded
        web.loadFileURL(Bundle.main.url(forResource: (file as NSString).deletingPathExtension, withExtension: (file as NSString).pathExtension, subdirectory: "Editor")!, allowingReadAccessTo: Bundle.main.url(forResource: "index", withExtension: "html", subdirectory: "Editor")!.deletingLastPathComponent())
    }

    func js(_ body: String, timeout: TimeInterval = 20) -> String {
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

/// The shipping editor page with the app's bridge behind it, and what the bridge heard and refused.
@MainActor private struct EditorPageChecks {
    let check: BridgeChecks
    let delegate: RecordingDelegate
    let refusals: BridgeLog
    let editorPage: Page

    func assertLoadsWithTheContract() {
        spin(30) { editorPage.loaded.done }
        check(editorPage.loaded.done, "the shipping editor page loaded")
        var ready = ""
        spin(10) {
            ready = editorPage.js("return typeof window.mvBridgeContract + ':' + typeof mvBridge.send;")
            return ready == "object:function"
        }
        check(ready == "object:function", "the page has the contract and mvBridge.send before its own scripts run")
    }

    // The app loads a document and names its tab in the same script; the page then sends what it was given.
    func assertLoadedDocumentReachesTheDelegate() {
        let tab = UUID()
        delegate.calls.removeAll(); delegate.documentIDs.removeAll()
        _ = editorPage.js("window.mvSetDocument(\"\(tab.uuidString)\"); window.setContent('# Contract title\\n\\nSome text.'); return 'ok';")
        spin(5) { delegate.calls.contains("didUpdateContent") && delegate.calls.contains("didExtractHeadings") }
        check(delegate.calls.contains("didUpdateContent") && delegate.documentIDs.contains(tab), "the page's contentChanged reaches the delegate and names the tab", "\(delegate.calls) \(delegate.documentIDs)")
        check(delegate.lastHeadings.map { $0.text } == ["Contract title"], "the page's headingsUpdated array reaches the delegate", "\(delegate.lastHeadings)")
        check(refusals.lines.isEmpty, "nothing the page sent while it rendered was refused", "\(refusals.lines)")
    }

    // A message the contract allows, sent by hand through mvBridge.
    func assertValidMessagesReachTheirHandlers() {
        delegate.calls.removeAll()
        var sentOK = editorPage.js("return String(mvBridge.send('insightRequestSave', { sessionId: 'session-1' }, 'bridge'));")
        spin(2) { delegate.calls.contains("bridgeRequestInsightSave") }
        check(sentOK == "true" && delegate.calls.contains("bridgeRequestInsightSave"), "a contract-valid message reaches its handler", "\(sentOK) \(delegate.calls)")
        sentOK = editorPage.js("return String(mvBridge.send('code', { action: 'navBack' }, 'bridge')) + String(mvBridge.send('arch', { action: 'rescan' }, 'bridge'));")
        spin(2) { delegate.calls.contains("didReceiveCodeAction") && delegate.calls.contains("didReceiveArchitectureAction") }
        check(delegate.calls.contains("didReceiveCodeAction") && delegate.calls.contains("didReceiveArchitectureAction"), "the code and X-Ray messages reach their handlers", "\(sentOK) \(delegate.calls)")
    }

    // What the page refuses: the console says why, nothing is posted, the app hears nothing.
    func assertThePageRefusesWhatTheContractDoesNotAllow() {
        delegate.calls.removeAll(); refusals.lines.removeAll()
        let pageRefusal = editorPage.js("""
        window.__errors = [];
        console.error = function(m) { window.__errors.push(String(m)); };
        const results = [
          mvBridge.send('contentChanged', { markdown: 7 }, 'bridge'),
          mvBridge.send('linkClicked', {}, 'bridge'),
          mvBridge.send('no-such-type', { secret: 'TOPSECRET-1' }, 'bridge'),
          mvBridge.send('arch', { action: 'no-such-action' }, 'bridge'),
          mvBridge.send('insightBreadcrumbClicked', { sessionId: 's', nodeId: 'not-a-uuid' }, 'bridge'),
          mvBridge.send('ready', {}, 'no-such-channel'),
        ];
        return JSON.stringify({ results: results, errors: window.__errors });
        """)
        spin(0.15)
        let refused = (try? JSONSerialization.jsonObject(with: Data(pageRefusal.utf8))) as? [String: Any] ?? [:]
        check((refused["results"] as? [Bool]) == Array(repeating: false, count: 6), "the page refuses a mistyped field, a missing field, an undeclared type, an undeclared action, a bad UUID and an undeclared channel", pageRefusal)
        let errors = (refused["errors"] as? [String]) ?? []
        check(errors.count == 6 && errors[0].contains("contentChanged") && errors[0].contains("payload.markdown") && !errors.joined().contains("TOPSECRET"),
              "each refusal is on the console with the type and the field name, without a value", "\(errors)")
        check(delegate.calls.isEmpty && refusals.lines.isEmpty, "a refused message never leaves the page", "\(delegate.calls) \(refusals.lines)")
    }

    // What the app refuses when a message is posted around mvBridge.
    func assertTheAppRefusesWhatIsPostedAroundMvBridge() {
        let raw = editorPage.js("""
        const post = (m) => window.webkit.messageHandlers.bridge.postMessage(m);
        post({ type: 'linkClicked', payload: { href: 42, note: 'TOPSECRET-2' }, doc: '' });
        post({ type: 'no-such-type', payload: { note: 'TOPSECRET-2' }, doc: '' });
        post({ type: 'scrollPosition', doc: '' });
        post('not a message');
        post({ type: 'ready', payload: {}, doc: '' });
        return 'posted';
        """)
        spin(3) { refusals.lines.count >= 4 && delegate.calls.contains("bridgeEditorReady") }
        check(raw == "posted" && refusals.lines.count == 4, "the app refuses a mistyped, an undeclared, a payload-less and a malformed message posted around mvBridge", "\(refusals.lines)")
        check(!refusals.lines.joined().contains("TOPSECRET") && !refusals.lines.joined().contains("42"), "the app's log names types and fields, never values", "\(refusals.lines)")
        check(delegate.calls == ["bridgeEditorReady"], "only the valid one of them reached the delegate", "\(delegate.calls)")
    }

    // A message only the top frame may send, posted from a frame inside the page.
    func assertOnlyTheTopFrameSendsItsMessages() {
        delegate.calls.removeAll(); refusals.lines.removeAll()
        _ = editorPage.js("""
        const frame = document.createElement('iframe');
        document.body.appendChild(frame);
        frame.contentWindow.webkit.messageHandlers.bridge.postMessage({ type: 'insightRequestSave', payload: { sessionId: 's' }, doc: '' });
        frame.contentWindow.webkit.messageHandlers.bridge.postMessage({ type: 'linkClicked', payload: { href: 'https://example.com' }, doc: '' });
        return 'posted';
        """)
        spin(3) { delegate.calls.contains("didClickLink") }
        check(refusals.lines.count == 1 && refusals.lines[0].contains("insightRequestSave") && refusals.lines[0].contains("top frame"), "a top-frame-only message from a frame is refused", "\(refusals.lines)")
        check(delegate.calls == ["didClickLink"], "a message any frame may send is taken from a frame", "\(delegate.calls)")
    }
}

/// The shipping discussion page behind the thread view's coordinator.
@MainActor private struct DiscussionPageChecks {
    let check: BridgeChecks
    let coordinator: DiscussionThreadView.Coordinator
    let discussion: Page

    func assertShowsTheTurns() {
        coordinator.view = discussion.web
        coordinator.update(turns: [DiscussionTurn(id: 1, question: "Which contract?", answer: "The one in bridge-contract.json.", createdAt: Date())], live: nil, theme: WebThemeArguments(id: "classic-dark", accent: nil, payload: "{}"))
        let discussionRefusals = BridgeLog()
        coordinator.messages.reject = { discussionRefusals.lines.append($0) }
        spin(30) { discussion.loaded.done }
        check(discussion.loaded.done, "the shipping discussion page loaded")
        // The page's own `ready` reached the typed handler, which sent the turns.
        spin(10) { discussion.js("return document.getElementById('thread').textContent;").contains("Which contract?") }
        let thread = discussion.js("return document.getElementById('thread').textContent;")
        check(thread.contains("Which contract?") && thread.contains("bridge-contract.json"), "the discussion page's ready message reaches its handler, which sends the turns", thread)
        check(discussionRefusals.lines.isEmpty, "nothing the discussion page sent was refused", "\(discussionRefusals.lines)")
        let refusedByPage = discussion.js("window.__errors = []; console.error = function(m) { window.__errors.push(String(m)); }; return String(mvBridge.send('copy', { text: '' }, 'discussion')) + ':' + String(mvBridge.send('save', { name: 'a' }, 'discussion')) + ':' + window.__errors.length;")
        check(refusedByPage == "false:false:2", "the discussion page refuses an empty copy and a save without data", refusedByPage)
    }

    // A hostile turn: the page shows markup and quote characters as text (AR-29: it escapes through mvKit.escapeHtml).
    func assertShowsAHostileTurnAsText() {
        let hostileQuestion = "<img src=x onerror=window.__pwn=1> it's \"quoted\" & <b>bold</b>"
        coordinator.update(turns: [DiscussionTurn(id: 2, question: hostileQuestion, answer: "plain answer", createdAt: Date())], live: nil, theme: WebThemeArguments(id: "classic-dark", accent: nil, payload: "{}"))
        spin(10) { discussion.js("return document.getElementById('thread').textContent;").contains("plain answer") }
        let hostile = discussion.js("const q = document.querySelector('#thread .q'); return JSON.stringify({ text: q ? q.textContent : null, imgs: document.querySelectorAll('#thread img, #thread .q b').length, ran: window.__pwn === undefined });")
        let hostileResult = (try? JSONSerialization.jsonObject(with: Data(hostile.utf8))) as? [String: Any] ?? [:]
        check(hostileResult["text"] as? String == hostileQuestion && hostileResult["imgs"] as? Int == 0 && hostileResult["ran"] as? Bool == true,
              "a question with markup and both quote characters is shown as text and runs nothing", hostile)
    }
}

final class BridgeContractHostTests: XCTestCase {
    @MainActor func testEditorAndDiscussionBridge() throws {
        let editor = try XCTUnwrap(Bundle.main.url(forResource: "index", withExtension: "html", subdirectory: "Editor")).deletingLastPathComponent().path
        let check = BridgeChecks(detailLimit: 700)
        let previousContract = BridgeContract.bundledURL
        defer { BridgeContract.bundledURL = previousContract }
        BridgeContract.bundledURL = URL(fileURLWithPath: editor + "/js/bridge-contract.json")
        let contract = try! BridgeContract(contentsOf: BridgeContract.bundledURL!)

        // MARK: - The editor page

        let delegate = RecordingDelegate()
        let bridge = WebViewBridge(contract: contract)
        bridge.delegate = delegate
        let refusals = BridgeLog()
        bridge.messages.reject = { refusals.lines.append($0) }
        let editorPage = Page(file: "index.html", handlerName: "bridge", handler: bridge.messages, contract: contract)
        defer { editorPage.web.stopLoading(); editorPage.window.close() }
        let editorChecks = EditorPageChecks(check: check, delegate: delegate, refusals: refusals, editorPage: editorPage)
        editorChecks.assertLoadsWithTheContract()
        editorChecks.assertLoadedDocumentReachesTheDelegate()
        editorChecks.assertValidMessagesReachTheirHandlers()
        editorChecks.assertThePageRefusesWhatTheContractDoesNotAllow()
        editorChecks.assertTheAppRefusesWhatIsPostedAroundMvBridge()
        editorChecks.assertOnlyTheTopFrameSendsItsMessages()

        // MARK: - The discussion page

        let coordinator = DiscussionThreadView.Coordinator()
        let discussion = Page(file: "discussion.html", handlerName: "discussion", handler: coordinator.messages, contract: contract)
        defer { discussion.web.stopLoading(); discussion.window.close() }
        let thread = DiscussionPageChecks(check: check, coordinator: coordinator, discussion: discussion)
        thread.assertShowsTheTurns()
        thread.assertShowsAHostileTurnAsText()

        print("Bridge contract hosted checks: \(check.checks)")
        XCTAssertEqual(check.failures, 0)
    }
}

@MainActor
private final class PopupTestHost: NSObject, WKUIDelegate, WKNavigationDelegate, WKScriptMessageHandler {
    var popup: BrowserPopup?
    var closed = false
    var received: String?
    var openResult: String?

    func webView(_ webView: WKWebView, createWebViewWith configuration: WKWebViewConfiguration,
                 for action: WKNavigationAction, windowFeatures: WKWindowFeatures) -> WKWebView? {
        guard BrowserPopup.isPopup(windowFeatures) else { return nil }
        let popup = BrowserPopup(configuration: configuration, features: windowFeatures) { _, _ in nil }
        popup.onClose = { [weak self] _ in self?.closed = true }
        self.popup = popup
        return popup.webView
    }

    func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
        webView.evaluateJavaScript("""
        window.addEventListener('message', e => window.webkit.messageHandlers.t.postMessage('msg:' + e.data));
        var p = window.open('about:blank', 'auth', 'width=500,height=600');
        if (p) { p.document.write('<script>window.opener.postMessage("signed-in", "*"); window.close();<\\/script>'); p.document.close(); }
        String(p !== null)
        """) { [weak self] result, _ in self?.openResult = result as? String }
    }

    func userContentController(_ controller: WKUserContentController, didReceive message: WKScriptMessage) {
        received = message.body as? String
    }
}

extension BridgeContractHostTests {
    @MainActor func testPopupPreservesOpenerAndCloses() {
        let host = PopupTestHost()
        let configuration = WKWebViewConfiguration()
        configuration.userContentController.add(host, name: "t")
        defer { configuration.userContentController.removeScriptMessageHandler(forName: "t"); host.popup?.close() }
        let view = WKWebView(frame: NSRect(x: 0, y: 0, width: 300, height: 300), configuration: configuration)
        view.uiDelegate = host
        view.navigationDelegate = host
        view.loadHTMLString("<html><body>x</body></html>", baseURL: URL(string: "https://example.com"))
        XCTAssertFalse(BrowserPopup.isPopup(WKWindowFeatures()))
        let deadline = Date().addingTimeInterval(10)
        while Date() < deadline && !(host.openResult == "true" && host.received == "msg:signed-in" && host.closed) {
            RunLoop.main.run(until: Date().addingTimeInterval(0.02))
        }
        XCTAssertEqual(host.openResult, "true", "window.open returns a window")
        XCTAssertEqual(host.received, "msg:signed-in", "popup posts back to its opener")
        XCTAssertTrue(host.closed, "window.close closes the popup")
    }
}
