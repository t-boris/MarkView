import SwiftUI
import WebKit
#if canImport(MarkViewCore)
import MarkViewCore
#endif

/// Loading the editor page into the web view, and what its navigations may open.
extension EditorView.Coordinator: WKNavigationDelegate {
    // MARK: - Page Loading

    /// Load the editor HTML from the app bundle so bundled vendor assets remain available.
    func loadEditorPage() {
        guard let webView = webView, let html = editorHTML else { return }
        isEditorReady = false
        architectureCancellable = nil
        lastLoadedContent = ""
        // The page starts at the current interface scale, so its chrome never flashes at 100%.
        appliedUIScale = uiScale
        // The page's policy takes the Insight nonce here; a page that cannot take it loads without one (FU-26).
        let prepared = EditorPage.prepare(html)
        let page = prepared.html
            .replacingOccurrences(of: "<html lang=\"en\"", with: "<html lang=\"en\" style=\"--ui-scale: \(Double(uiScale))\"")
        // This window's own text size and panel widths injected at documentStart via WKUserScript (`EditorWindowPrefs`, `FU-10`)
        // so index.html needs no inline <script> injection.
        let windowUI = parent.windowUI
        var own: [String: String] = [:]
        for key in EditorWindowPrefs.keys {
            if let value = windowUI.existing(Setting.editorPref(key)) { own[key] = value }
        }
        let prefsScript = WKUserScript(
            source: EditorWindowPrefs.script(values: own),
            injectionTime: .atDocumentStart,
            forMainFrameOnly: true
        )
        webView.configuration.userContentController.removeAllUserScripts()
        // The contract goes in first: `mvBridge.send` validates every message against it (AR-28).
        webView.configuration.userContentController.addUserScript(bridge.messages.contract.userScript)
        webView.configuration.userContentController.addUserScript(prefsScript)
        // The editor bundle's early section applies the theme before the first paint.
        // Its guarded copy at the end of the page keeps the remaining classic scripts in order.
        let bundleURL = editorResourceBaseURL.appendingPathComponent("js/editor.bundle.js")
        if let bundle = try? String(contentsOf: bundleURL, encoding: .utf8),
           let end = bundle.range(of: "/*! MARKVIEW_EDITOR_EARLY_END */") {
            webView.configuration.userContentController.addUserScript(WKUserScript(
                source: String(bundle[..<end.lowerBound]), injectionTime: .atDocumentStart, forMainFrameOnly: true
            ))
        }
        if let nonce = prepared.nonce {
            webView.configuration.userContentController.addUserScript(WKUserScript(
                source: EditorPage.nonceScript(nonce),
                injectionTime: .atDocumentStart,
                forMainFrameOnly: true
            ))
        }
        webView.loadHTMLString(page, baseURL: EditorPage.resourceBaseURL)
    }

    // MARK: - WKNavigationDelegate

    func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
        isEditorReady = true
        // Probe: did the inline <script> in index.html actually execute and
        // define our v2 functions? Result is independent of any bridge call.
        let probeJS = """
        (function() {
            try {
                var scripts = Array.from(document.scripts).map(function(s, i) {
                    return { i: i, src: s.src || '', tlen: s.textContent ? s.textContent.length : 0, type: s.type || '' };
                });
                var inlineScripts = scripts.filter(function(s) { return s.tlen > 0; });
                return JSON.stringify({
                    bridgeAvailable: !!(window.webkit && window.webkit.messageHandlers && window.webkit.messageHandlers.bridge),
                    loadInsightSkeleton: typeof window.loadInsightSkeleton,
                    setContent: typeof window.setContent,
                    scriptCount: scripts.length,
                    inlineScriptCount: inlineScripts.length,
                    inlineScriptTotalLen: inlineScripts.reduce(function(a,s){return a+s.tlen;}, 0),
                    firstInlineLen: inlineScripts[0] ? inlineScripts[0].tlen : 0,
                    firstInlineHead: inlineScripts[0] ? document.scripts[inlineScripts[0].i].textContent.substr(0, 200) : '',
                    readyState: document.readyState,
                    href: location.href,
                    bodyLen: document.body ? document.body.innerHTML.length : -1,
                    htmlLen: document.documentElement ? document.documentElement.outerHTML.length : -1
                });
            } catch (e) { return 'probe-threw: ' + String(e); }
        })()
        """
        webView.evaluateJavaScript(probeJS) { result, error in
            if let error = error {
                WebViewBridge.logInsightDiag("didFinish PROBE error=\(error.localizedDescription)")
            } else {
                WebViewBridge.logInsightDiag("didFinish PROBE result=\(String(describing: result).prefix(600))")
            }
        }
        // Load any pending content
        if let content = pendingContent {
            let docURL = pendingDocumentURL
            let tab = pendingTab
            pendingContent = nil
            pendingDocumentURL = nil
            // pendingTab intentionally retained — `updateNSView` re-writes it on
            // every redraw and subsequent `loadContentIfNeeded` calls read it.
            loadContentIfNeeded(content, documentURL: docURL, tab: tab)
        }
    }

    func webView(_ webView: WKWebView,
                  decidePolicyFor navigationAction: WKNavigationAction,
                  decisionHandler: @escaping @MainActor (WKNavigationActionPolicy) -> Void) {
        guard let url = navigationAction.request.url else {
            decisionHandler(.allow)
            return
        }

        // Allow programmatic loads (initial page load, evaluateJavaScript, etc.)
        if navigationAction.navigationType == .other {
            decisionHandler(.allow)
            return
        }

        let scheme = url.scheme?.lowercased() ?? ""

        // Fragment-only navigation (anchor links within the page)
        if url.fragment != nil, url.path == webView.url?.path {
            decisionHandler(.allow)
            return
        }

        // Local .md/.canvas file links → open in a new tab
        if scheme == "file" {
            if let citationID = PDFCitationLink.citationID(in: url.fragment) {
                decisionHandler(.cancel)
                Task { @MainActor in
                    self.parent.window?.openPDFCitation(id: citationID, fromNote: self.parent.tabs.activeTab?.url)
                }
                return
            }
            if FileType.isOpenable(url) {
                decisionHandler(.cancel)
                Task { @MainActor in
                    self.parent.window?.openFile(url, lineFragment: url.fragment)
                }
                return
            }
            // Other local files → open in Finder/default app
            decisionHandler(.cancel)
            NSWorkspace.shared.open(url)
            return
        }

        // External links → open in default browser
        if scheme == "http" || scheme == "https" || scheme == "mailto" {
            decisionHandler(.cancel)
            NSWorkspace.shared.open(url)
            return
        }

        // Everything else → cancel for safety
        decisionHandler(.cancel)
    }

    static func resolveEditorResourceBaseURL() -> URL {
        if let htmlURL = Bundle.main.url(forResource: "index", withExtension: "html", subdirectory: "Editor") {
            return htmlURL.deletingLastPathComponent()
        }

        return Bundle.main.resourceURL ?? Bundle.main.bundleURL
    }
}
