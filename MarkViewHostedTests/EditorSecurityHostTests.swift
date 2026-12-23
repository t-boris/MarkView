import AppKit
import WebKit
import XCTest
@testable import MarkView

/// Loads a page of the editor folder from disk and waits until `readyJS` is true; nil when it never is.
@MainActor private func loadFile(_ file: URL, allowingReadAccessTo dir: URL, readyJS: String, userScripts: [WKUserScript] = []) async -> WKWebView? {
    let config = WKWebViewConfiguration()
    config.websiteDataStore = .nonPersistent()
    for script in userScripts { config.userContentController.addUserScript(script) }
    let webView = WKWebView(frame: NSRect(x: 0, y: 0, width: 800, height: 600), configuration: config)
    webView.loadFileURL(file, allowingReadAccessTo: dir)
    let deadline = Date().addingTimeInterval(10)
    while Date() < deadline {
        if let res = try? await webView.evaluateJavaScript(readyJS) as? Bool, res {
            return webView
        }
        try? await Task.sleep(nanoseconds: 50_000_000)
    }
    return nil
}

private final class ProbeHandler: NSObject, WKScriptMessageHandler {
    var message: String?
    func userContentController(_ userContentController: WKUserContentController, didReceive msg: WKScriptMessage) {
        message = msg.body as? String
    }
}

extension EditorHostTests {
    @MainActor func testEditorBaselineSecurity() async throws {
        let editorDir = try XCTUnwrap(Bundle.main.url(forResource: "index", withExtension: "html", subdirectory: "Editor"))
            .deletingLastPathComponent()

        checkVendoredFiles(editorDir)
        // The app's own nonce and nonce script (EditorPage, FU-26), not a copy of them.
        let nonce = EditorPage.makeNonce()
        try await checkIndexPage(editorDir, nonce: nonce)
        await checkStandalonePages(editorDir)
        try await checkNonceBlocksOtherScripts(editorDir, nonce: nonce)
    }

    private func check(_ label: String, _ condition: Bool, file: StaticString = #filePath, line: UInt = #line) {
        XCTAssertTrue(condition, label, file: file, line: line)
    }

    /// Vendored offline dependencies and externalized scripts exist on disk (AR-01, AR-03).
    private func checkVendoredFiles(_ editorDir: URL) {
        for relPath in [
            "vendor/js/dompurify.min.js",
            "vendor/js/turndown.min.js",
            "vendor/js/turndown-plugin-gfm.min.js",
            "js/mv-kit.js",
            "js/markview-terminal.js"
        ] {
            check("AR-01/AR-03: \(relPath) exists locally",
                  FileManager.default.fileExists(atPath: editorDir.appendingPathComponent(relPath).path))
        }
    }

    /// Live WebKit check of AR-01/AR-02/AR-03/FU-10/FU-13 sanitization, style filtering, TOC escaping, SVG sanitization and CSP.
    @MainActor private func checkIndexPage(_ editorDir: URL, nonce: String) async throws {
        let nonceScript = WKUserScript(source: EditorPage.nonceScript(nonce), injectionTime: .atDocumentStart, forMainFrameOnly: true)
        let webView = await loadFile(
            editorDir.appendingPathComponent("index.html"),
            allowingReadAccessTo: editorDir,
            readyJS: "typeof window.setContent === 'function' && typeof window.DOMPurify !== 'undefined' && typeof window.mvKit === 'object' && typeof window.mvKit.sanitizeHtml === 'function' && typeof window.TurndownService === 'function'",
            userScripts: [nonceScript]
        )
        check("AR-01/AR-03: shipping index.html loads DOMPurify, mvKit, and TurndownService offline", webView != nil)

        guard let webView else { return }
        let indexCspMeta = (try? await webView.evaluateJavaScript("document.querySelector('meta[http-equiv=\"Content-Security-Policy\"]')?.content || ''") as? String) ?? ""
        check("AR-01: index.html runtime CSP enforces script-src without unsafe-inline",
              indexCspMeta.contains("script-src 'self' 'wasm-unsafe-eval'") && !indexCspMeta.contains("script-src 'self' 'unsafe-inline'"))
        try await checkMarkdownSanitising(webView)
        await checkInsightSrcdocPolicy(webView, nonce: nonce)
    }

    @MainActor private func checkMarkdownSanitising(_ webView: WKWebView) async throws {
        let mdCheck = try await webView.evaluateJavaScript(BaselineSecurityPageScripts.markdownSanitising) as? String ?? "{}"

        if let mdData = mdCheck.data(using: .utf8),
           let mdObj = try? JSONSerialization.jsonObject(with: mdData) as? [String: Any] {
            checkSanitisedMarkdown(mdObj)
        } else {
            check("AR-01/FU-13: live index.html check returned valid JSON", false)
        }
    }

    private func checkSanitisedMarkdown(_ mdObj: [String: Any]) {
        let gone = ["xssFired", "hasScript", "hasStyleTag", "hasOnerror", "hasJavascriptHref", "hasFileScheme", "hasDataHTML", "hasDataSVG"]
        let present = ["hasPngData", "hasHeading", "badStyleStripped", "mathStyleKept"]
        let dangerRemoved = gone.allSatisfy { (mdObj[$0] as? Bool) == false }
        let safeKept = present.allSatisfy { (mdObj[$0] as? Bool) == true }
        check("AR-01/FU-13: untrusted Markdown script, <style>, dangerous CSS, onerror, javascript:, file:, data:text/html, and data:image/svg+xml are stripped while safe PNG, KaTeX styles, and heading survive",
              dangerRemoved && safeKept)
        check("AR-01 (10.3): updateTOCStatus escapes heading HTML instead of injecting live DOM nodes",
              (mdObj["tocEscaped"] as? Bool) == true)
        check("AR-01 (10.3)/FU-20: mvKit.sanitizeMermaidSvg strips <script> and event handlers from SVG and keeps only the style rules that start at the SVG's own id",
              (mdObj["svgSafe"] as? Bool) == true)
        let cdnStripped = (mdObj["cdnStripped"] as? String) ?? ""
        check("FU-13/AR-02: sanitizeMarkdownHTML fails closed without DOMPurify and stripCDNTags uses shared sanitizer",
              (mdObj["failClosed"] as? Bool) == true &&
              cdnStripped.contains("data-chart") &&
              !cdnStripped.contains("evil()") &&
              !cdnStripped.lowercased().contains("<style"))
    }

    /// buildInsightSrcdoc uses a strict nonce-only policy (no blob:/data:) and fails closed to 'none' without a nonce.
    @MainActor private func checkInsightSrcdocPolicy(_ webView: WKWebView, nonce: String) async {
        _ = try? await webView.evaluateJavaScript(BaselineSecurityPageScripts.insightSrcdoc)
        var srcdocRes: String?
        let srcdocDeadline = Date().addingTimeInterval(5)
        while srcdocRes == nil && Date() < srcdocDeadline {
            if let value = try? await webView.evaluateJavaScript("window.__srcdocCheckResult") as? String {
                srcdocRes = value
                break
            }
            try? await Task.sleep(nanoseconds: 25_000_000)
        }

        if let sData = (srcdocRes ?? "{}").data(using: .utf8),
           let sObj = try? JSONSerialization.jsonObject(with: sData) as? [String: String] {
            let withNonceScriptSrc = sObj["withNonceScriptSrc"] ?? ""
            let withoutNonceScriptSrc = sObj["withoutNonceScriptSrc"] ?? ""
            check("FU-10/AR-02: buildInsightSrcdoc uses nonce-only script-src without blob: or data:",
                  withNonceScriptSrc == "script-src 'nonce-\(nonce)'")
            check("FU-10/AR-02: buildInsightSrcdoc fails closed to script-src 'none' when nonce is missing",
                  withoutNonceScriptSrc == "script-src 'none'")
        } else {
            check("FU-10/AR-02: buildInsightSrcdoc async check returned valid JSON", false)
        }
    }

    /// Live WebKit check of book.html, discussion.html and terminal.html: strict CSP and external scripts.
    @MainActor private func checkStandalonePages(_ editorDir: URL) async {
        for pageName in ["book.html", "discussion.html"] {
            let pageWeb = await loadFile(
                editorDir.appendingPathComponent(pageName),
                allowingReadAccessTo: editorDir,
                readyJS: "typeof window.DOMPurify === 'function' && typeof window.markdownit === 'function' && typeof window.mvKit === 'object' && typeof window.mvKit.sanitizeHtml === 'function'"
            )
            var cspOK = false
            var inlineCount = -1
            if let pageWeb {
                let csp = (try? await pageWeb.evaluateJavaScript("document.querySelector('meta[http-equiv=\"Content-Security-Policy\"]')?.content || ''") as? String) ?? ""
                inlineCount = (try? await pageWeb.evaluateJavaScript("document.querySelectorAll('script:not([src])').length") as? Int) ?? -1
                cspOK = csp.contains("script-src 'self';") && !csp.contains("script-src 'self' 'unsafe-inline'")
            }
            check("AR-01/FU-13: \(pageName) runs offline under script-src 'self' with mvKit and 0 inline scripts (inline=\(inlineCount))",
                  pageWeb != nil && cspOK && inlineCount == 0)
        }
        await checkTerminalPage(editorDir)
    }

    @MainActor private func checkTerminalPage(_ editorDir: URL) async {
        let termWeb = await loadFile(
            editorDir.appendingPathComponent("terminal.html"),
            allowingReadAccessTo: editorDir,
            readyJS: "typeof window.mvWrite === 'function' && typeof window.mvSetTheme === 'function' && typeof window.mvKit === 'object'"
        )
        var termCSPOK = false
        var termInlineCount = -1
        if let termWeb {
            let csp = (try? await termWeb.evaluateJavaScript("document.querySelector('meta[http-equiv=\"Content-Security-Policy\"]')?.content || ''") as? String) ?? ""
            termInlineCount = (try? await termWeb.evaluateJavaScript("document.querySelectorAll('script:not([src])').length") as? Int) ?? -1
            termCSPOK = csp.contains("script-src 'self';") && !csp.contains("script-src 'self' 'unsafe-inline'")
        }
        check("AR-01 (10.3): terminal.html runs under strict CSP script-src 'self' with 0 inline scripts (inline=\(termInlineCount))",
              termWeb != nil && termCSPOK && termInlineCount == 0)
    }

    /// A CSP nonce blocks scripts without it in the parent and in srcdoc while allowing the script that has it.
    @MainActor private func checkNonceBlocksOtherScripts(_ editorDir: URL, nonce: String) async throws {
        let handler = ProbeHandler()
        let cfg = WKWebViewConfiguration()
        cfg.websiteDataStore = .nonPersistent()
        cfg.userContentController.add(handler, name: "probe")
        let nonceWeb = WKWebView(frame: NSRect(x: 0, y: 0, width: 400, height: 300), configuration: cfg)
        defer { nonceWeb.stopLoading(); cfg.userContentController.removeScriptMessageHandler(forName: "probe") }
        let nonceParentHTML = try nonceProbeHTML(editorDir, nonce: nonce)
        nonceWeb.loadHTMLString(nonceParentHTML, baseURL: nil)
        let nonceDeadline = Date().addingTimeInterval(5)
        while handler.message == nil && Date() < nonceDeadline {
            try? await Task.sleep(nanoseconds: 50_000_000)
        }
        let msg = handler.message ?? ""
        checkProbeMessage(msg)
    }

    private func nonceProbeHTML(_ editorDir: URL, nonce: String) throws -> String {
        // The parent page's policy is the shipped index.html's own Content-Security-Policy element after the app's own injection
        // (EditorPage.injectNonce), not a hand-built copy that could drift from it (FU-26).
        let shippedIndex = (try? String(contentsOf: editorDir.appendingPathComponent("index.html"), encoding: .utf8)) ?? ""
        let injectedIndex = EditorPage.injectNonce(nonce, into: shippedIndex) ?? ""
        let rawMeta = injectedIndex.range(of: #"<meta http-equiv="Content-Security-Policy"[^>]*>"#, options: .regularExpression).map { String(injectedIndex[$0]) } ?? ""
        check("FU-26: EditorPage.injectNonce puts the nonce into script-src of the shipped index.html policy",
              rawMeta.contains("script-src 'self' 'wasm-unsafe-eval' 'nonce-\(nonce)'"))
        let childCSP = "default-src 'none'; script-src 'nonce-\(nonce)'; style-src 'unsafe-inline'; connect-src 'none'; img-src data: blob:; font-src data:; object-src 'none'; base-uri 'none'; frame-ancestors 'none'"
        let srcdoc = "<!DOCTYPE html><meta http-equiv='Content-Security-Policy' content=\"\(childCSP)\"><script>window.__unnonced=1; parent.postMessage({evil:true},'*');</script><script nonce='\(nonce)'>parent.postMessage({good:true, unnonced: !!window.__unnonced},'*');</script>"
        let srcdocJSON = String(data: try JSONSerialization.data(withJSONObject: srcdoc, options: .fragmentsAllowed), encoding: .utf8)!
        let nonceParentHTML = """
        <!DOCTYPE html><html><head>\(rawMeta)</head><body>
        <script>window.__unnoncedParent = true;</script>
        <script nonce="\(nonce)">
        window.addEventListener('message', function(ev) {
            if (window.webkit && window.webkit.messageHandlers && window.webkit.messageHandlers.probe) {
                window.webkit.messageHandlers.probe.postMessage(JSON.stringify({ origin: ev.origin, data: ev.data, parentUnnonced: !!window.__unnoncedParent }));
            }
        });
        var f = document.createElement('iframe');
        f.sandbox = 'allow-scripts';
        f.srcdoc = \(srcdocJSON);
        document.body.appendChild(f);
        </script></body></html>
        """
        return nonceParentHTML
    }

    private func checkProbeMessage(_ msg: String) {
        if let msgData = msg.data(using: .utf8),
           let msgObj = try? JSONSerialization.jsonObject(with: msgData) as? [String: Any],
           let dataObj = msgObj["data"] as? [String: Any] {
            check("FU-10: Nonced CSP blocks un-nonced parent and srcdoc scripts while allowing nonced Insight iframe execution",
                  (dataObj["good"] as? Bool) == true &&
                  dataObj["evil"] == nil &&
                  (dataObj["unnonced"] as? Bool) == false &&
                  (msgObj["parentUnnonced"] as? Bool) == false)
        } else {
            check("FU-10: Nonced CSP iframe test received structured probe message", false)
        }
    }
}
