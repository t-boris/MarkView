import AppKit
import Foundation
import WebKit
import XCTest
import MarkViewCore
@testable import MarkView

/// A WebKit view on the fixture site, with the error listener and the audit script installed as the Studio installs them.
@MainActor final class PrototypeRuntimeBrowser {
    let page: PrototypeRuntimePage
    private let configuration: WKWebViewConfiguration
    private let view: WKWebView

    init(site: URL, listener: String) {
        let page = PrototypeRuntimePage()
        let configuration = WKWebViewConfiguration()
        // The runtime keeps the chosen role in localStorage; a persistent store would carry it into the next run.
        configuration.websiteDataStore = WKWebsiteDataStore.nonPersistent()
        configuration.setURLSchemeHandler(PrototypeSchemeHandler(root: site), forURLScheme: PrototypeSchemeHandler.scheme)
        configuration.userContentController.add(page, name: "mvError")
        configuration.userContentController.addUserScript(WKUserScript(source: listener, injectionTime: .atDocumentStart, forMainFrameOnly: true))
        configuration.userContentController.addUserScript(WKUserScript(source: PrototypeAudit.script, injectionTime: .atDocumentStart, forMainFrameOnly: true))
        let view = WKWebView(frame: NSRect(x: 0, y: 0, width: 1000, height: 700), configuration: configuration)
        view.navigationDelegate = page
        self.page = page
        self.configuration = configuration
        self.view = view
    }

    func close() {
        configuration.userContentController.removeScriptMessageHandler(forName: "mvError")
        view.stopLoading()
    }

    /// Loads the index page and waits for it.
    func load() {
        view.load(URLRequest(url: PrototypeSchemeHandler.address(of: "index.html")!))
        let deadline = Date().addingTimeInterval(15)
        while !page.finished && Date() < deadline { spin(0.05) }
        spin(1.0)
    }

    func spin(_ seconds: TimeInterval) { RunLoop.current.run(until: Date().addingTimeInterval(seconds)) }
    func js(_ source: String, wait: TimeInterval = 0) -> Any? {
        var result: Any?, done = false
        view.callAsyncJavaScript(source, arguments: [:], in: nil, in: .page) { outcome in
            if case .success(let value) = outcome { result = value } else if case .failure(let error) = outcome { result = "ERROR \(error)" }
            done = true
        }
        let deadline = Date().addingTimeInterval(30)
        while !done && Date() < deadline { spin(0.05) }
        if wait > 0 { spin(wait) }
        return result
    }
    func go(_ route: String) { _ = js("location.hash = '\(route)'"); spin(0.8) }
    func text(_ selector: String = ".app-main") -> String { js("var e = document.querySelector('\(selector)'); return e ? e.innerText : ''") as? String ?? "" }
}
