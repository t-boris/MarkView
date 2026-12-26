import AppKit
import WebKit
import XCTest
@testable import MarkView

/// Runs the main run loop until `done` or for `seconds`.
@MainActor func themeWebSpin(_ seconds: TimeInterval, until done: () -> Bool = { false }) {
    let end = Date().addingTimeInterval(seconds)
    while !done() && Date() < end { RunLoop.main.run(mode: .default, before: Date().addingTimeInterval(0.02)) }
}

/// What one run of the web-theme test made: pages to close and folders to remove.
final class ThemeWebContext: @unchecked Sendable {
    let editor: String
    private let lock = NSLock()
    private var scratchFolders: [URL] = []
    var cleanups: [@MainActor () -> Void] = []
    init(editor: String) { self.editor = editor }
    func registerScratch(_ folder: URL) {
        lock.lock(); scratchFolders.append(folder); lock.unlock()
    }
    func cleanupScratch() -> [URL] {
        lock.lock(); let folders = scratchFolders; scratchFolders.removeAll(); lock.unlock()
        for folder in folders { try? FileManager.default.removeItem(at: folder) }
        return folders.filter { FileManager.default.fileExists(atPath: $0.path) }
    }
    @MainActor func cleanup() -> [URL] {
        let callbacks = cleanups; cleanups.removeAll()
        callbacks.forEach { $0() }
        return cleanupScratch()
    }
}

/// A page of the editor folder in a window outside every display.
@MainActor final class ThemeWebPage: NSObject, WKNavigationDelegate, WKScriptMessageHandler {
    let web: WKWebView
    let window: NSWindow
    let context: ThemeWebContext
    var loaded = false
    var messages: [[String: Any]] = []

    init(context: ThemeWebContext, width: CGFloat = 1100, height: CGFloat = 760, firstPaint: String? = nil) {
        self.context = context
        let config = WKWebViewConfiguration()
        config.websiteDataStore = .nonPersistent()
        let recorder = WKUserScript(source: """
        window.__errors = [];
        window.addEventListener('error', function (e) { window.__errors.push('error: ' + e.message + ' @' + (e.filename || '') + ':' + e.lineno); });
        window.addEventListener('unhandledrejection', function (e) { window.__errors.push('rejection: ' + (e.reason && e.reason.message || e.reason)); });
        """, injectionTime: .atDocumentStart, forMainFrameOnly: true)
        config.userContentController.addUserScript(recorder)
        // What the app injects into a page loaded from a file (discussion, terminal): the theme attributes, before the page's own scripts.
        if let firstPaint { config.userContentController.addUserScript(WKUserScript(source: firstPaint, injectionTime: .atDocumentStart, forMainFrameOnly: true)) }
        // A window that is never shown does not run transitions, so a colour would stay at its old value: measure end states.
        let still = WKUserScript(source: """
        (function () { const style = document.createElement('style'); style.textContent = '*, *::before, *::after { transition: none !important; animation: none !important; }'; document.documentElement.appendChild(style); })();
        """, injectionTime: .atDocumentStart, forMainFrameOnly: true)
        config.userContentController.addUserScript(still)
        web = WKWebView(frame: NSRect(x: 0, y: 0, width: width, height: height), configuration: config)
        window = QAWebWindow(contentRect: NSRect(x: -30000, y: -30000, width: width, height: height), styleMask: [.borderless], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.ignoresMouseEvents = true
        window.contentView = web
        super.init()
        window.orderBack(nil)
        XCTAssertTrue(NSScreen.screens.allSatisfy { !$0.frame.intersects(window.frame) }, "Theme host stays outside every display")
        XCTAssertFalse(window.isKeyWindow || window.isMainWindow, "Theme host does not take focus")
        for name in ["bridge", "discussion", "terminal"] { config.userContentController.add(self, name: name) }
        web.navigationDelegate = self
        context.cleanups.append { [weak self] in self?.cleanup() }
    }

    func cleanup() {
        web.stopLoading(); web.navigationDelegate = nil
        for name in ["bridge", "discussion", "terminal"] { web.configuration.userContentController.removeScriptMessageHandler(forName: name) }
        window.contentView = nil; window.close()
    }

    func userContentController(_ controller: WKUserContentController, didReceive message: WKScriptMessage) {
        if let body = message.body as? [String: Any] { messages.append(body) }
    }
    func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) { loaded = true }

    /// Loads a page of the editor folder. `rewrite` changes the page text first, the way the app writes the theme
    /// attributes into it; the changed page then sits in a scratch folder beside links to everything else of the editor.
    func load(_ name: String, rewrite: ((String) -> String)? = nil) {
        loaded = false
        let folder = URL(fileURLWithPath: context.editor)
        if let rewrite, let text = try? String(contentsOf: folder.appendingPathComponent(name), encoding: .utf8) {
            let scratch = FileManager.default.temporaryDirectory.appendingPathComponent("theme-web-tests-\(UUID().uuidString)")
            try? FileManager.default.createDirectory(at: scratch, withIntermediateDirectories: true)
            context.registerScratch(scratch)
            for item in (try? FileManager.default.contentsOfDirectory(atPath: folder.path)) ?? [] where item != name {
                try? FileManager.default.createSymbolicLink(at: scratch.appendingPathComponent(item), withDestinationURL: folder.appendingPathComponent(item))
            }
            let page = scratch.appendingPathComponent(name)
            try? rewrite(text).write(to: page, atomically: true, encoding: .utf8)
            web.loadFileURL(page, allowingReadAccessTo: URL(fileURLWithPath: "/"))
        } else {
            web.loadFileURL(folder.appendingPathComponent(name), allowingReadAccessTo: folder)
        }
        themeWebSpin(60) { loaded }
        themeWebSpin(10) {
            self.eval("document.readyState === 'complete' && (!!window.MarkViewThemes || typeof window.mvSetTheme === 'function')") == "true"
        }
        XCTAssertEqual(js("return String(document.visibilityState);"), "visible", "Theme host must allow WebKit's rendering clock to run")
    }

    /// Runs a function body in the page; the result is a string (JSON for structures).
    func js(_ body: String, _ arguments: [String: Any] = [:], timeout: TimeInterval = 20) -> String {
        var out: String?
        web.callAsyncJavaScript(body, arguments: arguments, in: nil, in: .page) { result in
            switch result {
                case .success(let value): out = value as? String ?? "\(String(describing: value))"
                case .failure(let error): out = "JSERROR: " + ((error as NSError).userInfo["WKJavaScriptExceptionMessage"] as? String ?? error.localizedDescription)
            }
        }
        themeWebSpin(timeout) { out != nil }
        return out ?? "TIMEOUT"
    }
    func json(_ body: String, _ arguments: [String: Any] = [:]) -> [String: Any] {
        let text = js(body, arguments)
        guard let data = text.data(using: .utf8), let object = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else { return ["error": text] }
        return object
    }
    func eval(_ expression: String) -> String { js("return String(" + expression + ");") }
    var errors: [String] {
        let text = js("return JSON.stringify(window.__errors || []);")
        return (try? JSONSerialization.jsonObject(with: Data(text.utf8)) as? [String]) ?? [text]
    }
}
