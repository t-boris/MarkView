import AppKit
import Foundation
import WebKit
@testable import MarkView

final class InsightPageLoad: NSObject, WKNavigationDelegate {
    var done = false
    func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) { done = true }
    func webView(_ webView: WKWebView, didFail navigation: WKNavigation!, withError error: Error) { done = true }
    func webView(_ webView: WKWebView, didFailProvisionalNavigation navigation: WKNavigation!, withError error: Error) { done = true }
}

/// Hidden windows that load pages of one insight cache, under one deadline for the whole test.
@MainActor
final class InsightPageBrowser {
    let cache: InsightCache
    let deadline: Date
    private var keep: [AnyObject] = []   // windows and delegates live as long as the run
    // Every policy violation the page reports, kept for the checks.
    private let recordViolations = WKUserScript(source: """
        window.__violations = [];
        document.addEventListener('securitypolicyviolation', function (e) { window.__violations.push(e.violatedDirective + ' ' + (e.blockedURI || '')); });
        """, injectionTime: .atDocumentStart, forMainFrameOnly: true)

    init(cache: InsightCache, deadline: Date) {
        self.cache = cache
        self.deadline = deadline
    }

    func closeWindows() {
        for case let window as NSWindow in keep {
            (window.contentView as? WKWebView)?.stopLoading()
            (window.contentView as? WKWebView)?.navigationDelegate = nil
            window.contentView = nil
            window.close()
        }
    }

    func spin(_ seconds: TimeInterval, until done: () -> Bool = { false }) {
        let end = min(Date().addingTimeInterval(seconds), deadline)
        while !done() && Date() < end { RunLoop.main.run(mode: .default, before: Date(timeIntervalSinceNow: 0.02)) }
    }

    func open(_ id: UUID) -> WKWebView {
        let config = WKWebViewConfiguration()
        config.websiteDataStore = .nonPersistent()
        config.userContentController.addUserScript(recordViolations)
        let web = WKWebView(frame: NSRect(x: 0, y: 0, width: 900, height: 1400), configuration: config)
        let window = NSWindow(contentRect: web.frame, styleMask: [.titled], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.alphaValue = 0
        window.contentView = web
        let loaded = InsightPageLoad()
        web.navigationDelegate = loaded
        keep += [loaded, window]
        let url = cache.rootDirectory.appendingPathComponent("nodes/\(id.uuidString).html")
        web.loadFileURL(url, allowingReadAccessTo: cache.rootDirectory)
        spin(60) { loaded.done }
        return web
    }

    func js(_ web: WKWebView, _ body: String, timeout: TimeInterval = 60) -> String {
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

    private let probe = """
        const w = window;
        const seen = k => String(typeof w[k] === 'undefined' ? 'no' : w[k]);
        return JSON.stringify({
            injected: seen('__injected'), handler: seen('__handler'), svg: seen('__svg'), link: seen('__link'),
            title: seen('__title'), sectionTitle: seen('__sectionTitle'), crumb: seen('__crumb'),
            violations: w.__violations || [],
            mermaid: typeof w.mermaid, chart: typeof w.Chart
        });
        """
    func state(_ web: WKWebView) -> [String: Any] {
        let text = js(web, probe)
        return ((try? JSONSerialization.jsonObject(with: Data(text.utf8))) as? [String: Any]) ?? ["error": text]
    }
}
