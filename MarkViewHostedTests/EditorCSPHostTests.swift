import AppKit
import WebKit
import XCTest
@testable import MarkView

private struct EditorCSPContext {
    let root: String
    let deadline: Date
    let storage: WKWebsiteDataStore
    func spin(_ seconds: TimeInterval, until done: () -> Bool = { false }) {
        let end = min(Date().addingTimeInterval(seconds), deadline)
        while !done() && Date() < end { RunLoop.main.run(mode: .default, before: Date().addingTimeInterval(0.02)) }
    }
}

/// The editor page loaded the way EditorView.loadEditorPage loads it: page text with a base URL, then the preferences script and
/// (when the page took one) the nonce script at document start.
@MainActor private final class EditorCSPPage {
    let web: WKWebView
    let window: NSWindow
    let bridge = RecordingScriptHandler()
    let loaded = LoadedNavigation()
    let folder: PrototypeSchemeHandler
    let context: EditorCSPContext
    init(context: EditorCSPContext, html: String, nonce: String?, own: [String: String] = [:]) {
        self.context = context
        self.folder = EditorPage.resourceHandler(root: URL(fileURLWithPath: context.root, isDirectory: true))
        let config = WKWebViewConfiguration()
        config.websiteDataStore = context.storage
        config.setURLSchemeHandler(folder, forURLScheme: PrototypeSchemeHandler.scheme)
        config.userContentController.add(bridge, name: "bridge")
        config.userContentController.addUserScript(try! BridgeContract(contentsOf: URL(fileURLWithPath: context.root + "/js/bridge-contract.json")).userScript)  // the page gets the bridge contract from the app (AR-28)
        config.userContentController.addUserScript(WKUserScript(source: EditorWindowPrefs.script(values: own), injectionTime: .atDocumentStart, forMainFrameOnly: true))
        if let nonce {
            config.userContentController.addUserScript(WKUserScript(source: EditorPage.nonceScript(nonce), injectionTime: .atDocumentStart, forMainFrameOnly: true))
        }
        web = WKWebView(frame: NSRect(x: 0, y: 0, width: 1100, height: 760), configuration: config)
        window = NSWindow(contentRect: web.frame, styleMask: [.titled], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.alphaValue = 0
        window.contentView = web
        web.navigationDelegate = loaded
        web.loadHTMLString(html, baseURL: EditorPage.resourceBaseURL)
        context.spin(30) { loaded.done }
        context.spin(1.5)
    }
    func js(_ body: String, timeout: TimeInterval = 60) -> String {
        var out: String?
        web.callAsyncJavaScript(body, arguments: [:], in: nil, in: .page) { result in
            switch result {
                case .success(let value): out = value as? String ?? "\(String(describing: value))"
                case .failure(let error): out = "JSERROR: " + ((error as NSError).userInfo["WKJavaScriptExceptionMessage"] as? String ?? error.localizedDescription)
            }
        }
        context.spin(timeout) { out != nil }
        return out ?? "TIMEOUT"
    }
    func close() { web.stopLoading(); web.configuration.userContentController.removeScriptMessageHandler(forName: "bridge"); window.close() }
}

private enum CSPPageScripts {
    static let insightFrame = #"""
            window.__frameMessages = [];
            let markReady;
            const ready = new Promise(resolve => { markReady = resolve; });
            window.addEventListener('message', ev => {
                if (ev.data && ev.data.type) window.__frameMessages.push(ev.data.type);
                if (ev.data && ev.data.type === 'insightIframeReady') markReady();
                if (ev.data && ev.data.evil) window.__frameMessages.push('evil');
            });
            window.__inlineRan = false;
            const inline = document.createElement('script');
            inline.textContent = 'window.__inlineRan = true;';
            document.body.appendChild(inline);
            let srcdoc = await window.buildInsightSrcdoc({ title: 'T', sections: [] }, '');
            srcdoc = srcdoc.replace('</body>', '<script>parent.postMessage({ evil: true }, "*")</script></body>');
            const frame = document.createElement('iframe');
            frame.setAttribute('sandbox', 'allow-scripts');
            frame.srcdoc = srcdoc;
            document.body.appendChild(frame);
            await Promise.race([ready, new Promise(r => setTimeout(r, 4000))]);
            await new Promise(r => setTimeout(r, 400));
            return JSON.stringify({ ready: window.__frameMessages.indexOf('insightIframeReady') >= 0, evil: window.__frameMessages.indexOf('evil') >= 0, inline: window.__inlineRan,
                csp: (srcdoc.replace(/&#39;/g, "'").match(/script-src [^;"]+/) || [''])[0] });
            """#
}

private func decode(_ text: String) -> [String: Any] {
    (try? JSONSerialization.jsonObject(with: Data(text.utf8))) as? [String: Any] ?? [:]
}

extension EditorHostTests {
    @MainActor func testEditorPageCSPAndNonce() throws {
        let bundled = try XCTUnwrap(Bundle.main.url(forResource: "index", withExtension: "html", subdirectory: "Editor"))
            .deletingLastPathComponent().path
        let editor = ProcessInfo.processInfo.environment["MARKVIEW_CSP_EDITOR"] ?? bundled
        let context = EditorCSPContext(root: editor, deadline: Date().addingTimeInterval(180), storage: .nonPersistent())

        _ = NSApplication.shared
        let original = try String(contentsOfFile: editor + "/index.html", encoding: .utf8)

        // 1. The real function on the shipped page text.
        let prepared = EditorPage.prepare(original)
        checkCSP(prepared.nonce != nil, "EditorPage.prepare gives the shipped index.html a nonce")
        let nonce = prepared.nonce ?? ""
        checkCSP(prepared.html != original && prepared.html.replacingOccurrences(of: " 'nonce-\(nonce)'", with: "") == original,
              "the prepared page differs from index.html by the nonce token and by nothing else")

        checkPreparedPage(context, prepared: prepared, nonce: nonce)
        checkPageToldANonceItsPolicyLacks(context, original: original, nonce: nonce)
        checkPagesThatCannotTakeANonce(context, original: original, nonce: nonce)
    }

    private func checkCSP(_ ok: Bool, _ message: String, _ detail: String = "", file: StaticString = #filePath, line: UInt = #line) {
        XCTAssertTrue(ok, "\(message): \(detail.prefix(900))", file: file, line: line)
    }

    /// The page under that policy, loaded the way the app loads it.
    @MainActor private func checkPreparedPage(_ context: EditorCSPContext, prepared: (html: String, nonce: String?), nonce: String) {
        let page = EditorCSPPage(context: context, html: prepared.html, nonce: prepared.nonce, own: ["markview-font-size": "17"])
        defer { page.close() }
        checkCSP(page.js("return String(typeof window.setContent === 'function' && typeof window.buildInsightSrcdoc === 'function');") == "true",
              "the page's own scripts run under the prepared policy")
        checkCSP(page.js("return getComputedStyle(document.getElementById('find-bar')).display;") == "none",
              "the bundled editor stylesheet hides the find bar until it is opened")
        let policy = page.js("return document.querySelector('meta[http-equiv=\"Content-Security-Policy\"]').content;")
        let scriptSrc = policy.components(separatedBy: ";").map { $0.trimmingCharacters(in: .whitespaces) }.first { $0.hasPrefix("script-src") } ?? ""
        checkCSP(scriptSrc == "script-src 'self' 'wasm-unsafe-eval' 'nonce-\(nonce)'", "WebKit reads script-src with 'self', 'wasm-unsafe-eval' and the nonce", scriptSrc)
        checkCSP(page.js("return String(window.__markviewInsightNonce);") == nonce, "the page is told the same nonce")
        checkCSP(page.js("return String(localStorage.getItem('markview-font-size'));") == "17", "the preferences script answers from the window's own value")
        _ = page.js("localStorage.setItem('markview-font-size', 19); return 'ok';")
        context.spin(0.5)
        checkCSP(page.bridge.messages.contains { ($0["type"] as? String) == "editorWindowPref" && (($0["payload"] as? [String: Any])?["value"] as? String) == "19" },
              "and reports a save to the app through the bridge")
        checkInsightFrame(page, nonce: nonce)
    }

    @MainActor private func checkInsightFrame(_ page: EditorCSPPage, nonce: String) {
        let withNonce = decode(page.js(CSPPageScripts.insightFrame))
        checkCSP(withNonce["ready"] as? Bool == true, "the Insight frame built by the page runs its nonce-gated script under the page's policy", "\(withNonce)")
        checkCSP(withNonce["evil"] as? Bool == false && withNonce["inline"] as? Bool == false, "while a script without the nonce, in the page or in the frame, does not run", "\(withNonce)")
        checkCSP((withNonce["csp"] as? String) == "script-src 'nonce-\(nonce)'", "and the frame asks for the same nonce", "\(withNonce)")
    }

    /// The miss that used to be silent: the page keeps its original policy but is told a nonce.
    @MainActor private func checkPageToldANonceItsPolicyLacks(_ context: EditorCSPContext, original: String, nonce: String) {
        let missed = EditorCSPPage(context: context, html: original, nonce: nonce, own: [:])
        defer { missed.close() }
        let withoutPolicy = decode(missed.js(CSPPageScripts.insightFrame, timeout: 60))
        checkCSP(withoutPolicy["ready"] as? Bool == false, "a page whose policy lacks the nonce leaves the Insight frame inert (the failure EditorPage.prepare now reports)", "\(withoutPolicy)")
    }

    /// Pages whose policy cannot take the nonce fail closed.
    @MainActor private func checkPagesThatCannotTakeANonce(_ context: EditorCSPContext, original: String, nonce: String) {
        let noScriptSrc = original.replacingOccurrences(of: "script-src 'self' 'wasm-unsafe-eval'; ", with: "")
        let renamed = original.replacingOccurrences(of: "script-src ", with: "script-src-elem ")
        let noPolicy = original.replacingOccurrences(of: "http-equiv=\"Content-Security-Policy\"", with: "http-equiv=\"refresh\"")
        checkCSP(noScriptSrc != original && renamed != original && noPolicy != original, "the three broken pages differ from index.html")
        for (name, broken) in [("no script-src", noScriptSrc), ("a renamed directive", renamed), ("no policy element", noPolicy)] {
            let result = EditorPage.prepare(broken)
            checkCSP(result.nonce == nil && result.html == broken, "a page with \(name) is loaded untouched and with no nonce", result.html.prefix(120).description)
        }
        checkCSP(EditorPage.injectNonce("bad nonce\"", into: original) == nil, "a nonce that is not a plain token is refused")
        checkCSP(EditorPage.injectNonce(nonce, into: original) != nil, "and the same page takes a plain one")

        let failClosed = EditorCSPPage(context: context, html: noScriptSrc, nonce: EditorPage.prepare(noScriptSrc).nonce, own: [:])
        defer { failClosed.close() }
        let closed = failClosed.js("""
            const srcdoc = await window.buildInsightSrcdoc({ title: 'T', sections: [] }, '');
            return JSON.stringify({ nonce: String(window.__markviewInsightNonce), csp: (srcdoc.replace(/&#39;/g, "'").match(/script-src [^;"]+/) || [''])[0] });
            """)
        checkCSP(decode(closed)["nonce"] as? String == "undefined" && decode(closed)["csp"] as? String == "script-src 'none'",
              "a page that took no nonce builds the Insight frame with script-src 'none'", closed)
    }
}
