import AppKit
import WebKit
import XCTest
@testable import MarkView

/// Keeps every message a page posts to the handler it is registered as.
final class RecordingScriptHandler: NSObject, WKScriptMessageHandler {
    var messages: [[String: Any]] = []
    func userContentController(_ controller: WKUserContentController, didReceive message: WKScriptMessage) {
        if let body = message.body as? [String: Any] { messages.append(body) }
    }
}

/// For pages that post messages a test does not read.
final class SilentScriptHandler: NSObject, WKScriptMessageHandler {
    func userContentController(_ controller: WKUserContentController, didReceive message: WKScriptMessage) {}
}

final class LoadedNavigation: NSObject, WKNavigationDelegate {
    var done = false
    func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) { done = true }
}

/// The shipping editor page in a window that is never seen, driven from a test.
@MainActor final class HostedEditorPage {
    struct Options {
        var size = NSSize(width: 1200, height: 800)
        var keepsWebsiteData = true
        var runLoopStep: TimeInterval = 0.005
        /// No wait runs past this moment.
        var deadline = Date.distantFuture
        var scriptTimeout: TimeInterval = 20
    }

    let options: Options
    private let web: WKWebView
    private let window: NSWindow
    private let loaded = LoadedNavigation()

    var isLoaded: Bool { loaded.done }

    init(editor: String, bridge: WKScriptMessageHandler, options: Options = Options(),
         configure: (WKWebViewConfiguration) -> Void = { _ in }) throws {
        self.options = options
        _ = NSApplication.shared
        let config = WKWebViewConfiguration()
        if !options.keepsWebsiteData { config.websiteDataStore = .nonPersistent() }
        configure(config)
        config.userContentController.add(bridge, name: "bridge")
        config.userContentController.addUserScript(try BridgeContract(contentsOf: URL(fileURLWithPath: editor + "/js/bridge-contract.json")).userScript)
        web = WKWebView(frame: NSRect(origin: .zero, size: options.size), configuration: config)
        window = NSWindow(contentRect: web.frame, styleMask: [.titled], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.alphaValue = 0
        window.contentView = web
        web.navigationDelegate = loaded
        web.loadFileURL(URL(fileURLWithPath: editor + "/index.html"), allowingReadAccessTo: URL(fileURLWithPath: editor))
    }

    func close() {
        web.stopLoading()
        web.configuration.userContentController.removeScriptMessageHandler(forName: "bridge")
        window.close()
    }

    func spin(_ seconds: TimeInterval, until done: () -> Bool = { false }) {
        let end = min(Date().addingTimeInterval(seconds), options.deadline)
        while !done() && Date() < end { RunLoop.main.run(mode: .default, before: Date().addingTimeInterval(options.runLoopStep)) }
    }

    /// Run `body` (an async function body) in the page and return its string result.
    func js(_ body: String, arguments: [String: Any] = [:], timeout: TimeInterval? = nil) -> String {
        var out: String?
        web.callAsyncJavaScript(body, arguments: arguments, in: nil, in: .page) { result in
            switch result {
                case .success(let value): out = value as? String ?? "\(String(describing: value))"
                case .failure(let error): out = "JSERROR: " + ((error as NSError).userInfo["WKJavaScriptExceptionMessage"] as? String ?? error.localizedDescription)
            }
        }
        spin(timeout ?? options.scriptTimeout) { out != nil }
        return out ?? "TIMEOUT"
    }
}

/// Checks a page makes about itself in script, reported as test assertions.
@MainActor struct PageScriptChecks {
    let page: HostedEditorPage

    func check(_ ok: Bool, _ message: String, _ detail: String = "", file: StaticString = #filePath, line: UInt = #line) {
        XCTAssertTrue(ok, "\(message): \(detail.prefix(900))", file: file, line: line)
    }

    /// Runs one block of page script that returns a JSON array of {name, ok, detail} and prints every entry as a check.
    func runChecks(_ title: String, _ body: String) {
        let answer = page.js(body)
        guard let data = answer.data(using: .utf8), let list = (try? JSONSerialization.jsonObject(with: data)) as? [[String: Any]] else {
            check(false, "\(title) returned results", answer)
            return
        }
        for entry in list { check(entry["ok"] as? Bool == true, entry["name"] as? String ?? title, entry["detail"] as? String ?? "") }
    }

    /// Waits for the page and confirms what the checks rely on.
    func waitForEditor() {
        page.spin(30) { page.isLoaded }
        check(page.isLoaded, "shipping editor page loaded")
        var ready = ""
        page.spin(10) {
            ready = page.js("return String(typeof window.setContent === 'function' && typeof window.mvKit === 'object' && typeof window.mermaid === 'object');")
            return ready == "true"
        }
        check(ready == "true", "the page has setContent, mvKit and Mermaid", ready)
    }
}
