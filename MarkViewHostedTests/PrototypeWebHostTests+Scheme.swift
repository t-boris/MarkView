import AppKit
import Foundation
import MarkViewCore
import WebKit
import XCTest
@testable import MarkView

final class PrototypeSchemePage: NSObject, WKScriptMessageHandler, WKNavigationDelegate {
    var messages: [String] = []
    var finished = false
    func userContentController(_ c: WKUserContentController, didReceive m: WKScriptMessage) { messages.append("\(m.body)") }
    func webView(_ w: WKWebView, didFinish n: WKNavigation!) { finished = true }
}

extension EditorHostTests {
    @MainActor func testPrototypeSchemePathsAndErrors() throws {
        let fm = FileManager.default
        let work = fm.temporaryDirectory.appendingPathComponent("mvproto-tests-\(UUID().uuidString)")
        let site = work.appendingPathComponent("site")
        defer { try? fm.removeItem(at: work) }
        writeSchemePages(into: PrototypeTestSite(url: site))
        writeSchemeLinks(site: site, work: work)

        checkSchemePathRules(in: site)
        checkSchemeAddressesAndTypes()

        let listener = try previewErrorListener()

        _ = NSApplication.shared
        let handler = PrototypeSchemeHandler(root: site)
        checkErrorsThroughScheme(handler, listener: listener)
        checkErrorsThroughFiles(site: site, handler: handler, listener: listener)
    }

    private func writeSchemePages(into site: PrototypeTestSite) {
        site.write("index.html", """
        <!doctype html><html><head><meta charset="utf-8"></head><body><div id="app"></div>
        <script src="data.js"></script>
        <script src="app.js"></script>
        <script src="screens/home.js"></script>
        <script src="screens/broken.js"></script>
        <script>App.start()</script>
        </body></html>
        """)
        site.write("data.js", "var DB = {items:[1,2,3]};")
        site.write("app.js", "var App = {screens:[], register:function(s){this.screens.push(s)}, start:function(){document.getElementById('app').textContent='started '+this.screens.length}};")
        site.write("screens/home.js", "App.register({id:'home'});")
        site.write("screens/broken.js", "App.register({id:'broken'});\nundefinedFunction();\n")
        site.write("components/card.html", "<!doctype html><title>card</title>")
        site.write("my file.js", "window.spaced = true;")
        site.write("data.json", "{\"ok\":true}")
        site.write("fetcher.html", """
        <!doctype html><html><body><script>
        fetch('data.json').then(r => r.json()).then(j => window.webkit.messageHandlers.mvError.postMessage('FETCHED ' + j.ok))
          .catch(e => window.webkit.messageHandlers.mvError.postMessage('FETCH FAILED ' + e));
        </script></body></html>
        """)
    }

    private func writeSchemeLinks(site: URL, work: URL) {
        let fm = FileManager.default
        let secret = work.appendingPathComponent("secret.txt")
        try! "secret".write(to: secret, atomically: true, encoding: .utf8)
        try! fm.createSymbolicLink(at: site.appendingPathComponent("escape.txt"), withDestinationURL: secret)
        try! fm.createSymbolicLink(at: site.appendingPathComponent("inside.js"), withDestinationURL: site.appendingPathComponent("data.js"))
    }

    private func checkSchemePathRules(in site: URL) {
        func file(_ path: String) -> String? {
            if case .file(let url) = PrototypeSchemeHandler.lookup(path: path, in: site) { return url.lastPathComponent }
            return nil
        }
        checkScheme(file("/") == "index.html", "root serves index.html")
        checkScheme(file("") == "index.html", "empty path serves index.html")
        checkScheme(file("/index.html") == "index.html", "index.html by name")
        checkScheme(file("/screens/broken.js") == "broken.js", "screen script")
        checkScheme(file("/components/card.html") == "card.html", "component page")
        checkScheme(file("/my%20file.js") == "my file.js", "percent-encoded name")
        checkScheme(file("/inside.js") == "data.js", "symlink that stays inside is served")
        checkScheme(PrototypeSchemeHandler.lookup(path: "/../secret.txt", in: site) == .forbidden, "parent traversal is forbidden")
        checkScheme(PrototypeSchemeHandler.lookup(path: "/%2e%2e/secret.txt", in: site) == .forbidden, "encoded parent traversal is forbidden")
        checkScheme(PrototypeSchemeHandler.lookup(path: "/screens/../app.js", in: site) == .forbidden, "inner .. is forbidden")
        checkScheme(PrototypeSchemeHandler.lookup(path: "/escape.txt", in: site) == .forbidden, "symlink out of the site is forbidden")
        checkScheme(PrototypeSchemeHandler.lookup(path: "/a%00b", in: site) == .forbidden, "NUL byte is forbidden")
        checkScheme(PrototypeSchemeHandler.lookup(path: "/nope.js", in: site) == .missing, "missing file")
        checkScheme(PrototypeSchemeHandler.lookup(path: "/screens", in: site) == .missing, "directory without index.html")
    }

    private func checkSchemeAddressesAndTypes() {
        checkScheme(PrototypeSchemeHandler.address(of: "index.html")?.absoluteString == "mvproto://site/index.html", "address of the index")
        checkScheme(PrototypeSchemeHandler.address(of: "components/card.html", fragment: "#home")?.absoluteString
              == "mvproto://site/components/card.html#home", "address with a fragment")
        checkScheme(PrototypeSchemeHandler.address(of: "my file.js")?.absoluteString == "mvproto://site/my%20file.js", "address encodes a space")
        checkScheme(PrototypeSchemeHandler.contentType(of: URL(fileURLWithPath: "/a/app.js")) == "text/javascript; charset=utf-8", "js type")
        checkScheme(PrototypeSchemeHandler.contentType(of: URL(fileURLWithPath: "/a/index.html")) == "text/html; charset=utf-8", "html type")
        checkScheme(PrototypeSchemeHandler.contentType(of: URL(fileURLWithPath: "/a/styles.css")) == "text/css; charset=utf-8", "css type")
        checkScheme(PrototypeSchemeHandler.contentType(of: URL(fileURLWithPath: "/a/logo.png")) == "image/png", "png type")
        checkScheme(PrototypeSchemeHandler.contentType(of: URL(fileURLWithPath: "/a/x.zzzunknown")) == "application/octet-stream", "unknown type")
    }

    /// The error listener the preview injects, read from its source so that the test runs the shipping script.
    private func previewErrorListener() throws -> String {
        let viewSourceURL = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
            .appendingPathComponent("MarkView/Views/Prototype/PrototypeStudioView.swift")
        let viewSource = try String(contentsOf: viewSourceURL, encoding: .utf8)
        let expression = try NSRegularExpression(pattern: #"(?s)( *window\.addEventListener\('error'.*?\n *\}\);)"#)
        let sourceRange = NSRange(viewSource.startIndex..., in: viewSource)
        let match = try XCTUnwrap(expression.firstMatch(in: viewSource, range: sourceRange))
        let listener = (viewSource as NSString).substring(with: match.range(at: 1)).replacingOccurrences(of: #"\\"#, with: #"\"#)
        checkScheme(listener.contains("addEventListener('error'"), "the preview's error listener was extracted")
        return listener
    }

    /// Loads one page of the site the way `load` says and returns what it reported.
    @MainActor private func reportedMessages(_ name: String, handler: PrototypeSchemeHandler, listener: String, _ load: (WKWebView) -> Void) -> [String] {
        let page = PrototypeSchemePage()
        let configuration = WKWebViewConfiguration()
        configuration.websiteDataStore = .nonPersistent()
        configuration.setURLSchemeHandler(handler, forURLScheme: PrototypeSchemeHandler.scheme)
        configuration.userContentController.add(page, name: "mvError")
        configuration.userContentController.addUserScript(WKUserScript(source: listener, injectionTime: .atDocumentStart, forMainFrameOnly: true))
        let view = WKWebView(frame: NSRect(x: 0, y: 0, width: 800, height: 600), configuration: configuration)
        view.navigationDelegate = page
        defer { view.stopLoading(); view.navigationDelegate = nil; configuration.userContentController.removeScriptMessageHandler(forName: "mvError") }
        load(view)
        let deadline = Date().addingTimeInterval(15)
        while !page.finished && Date() < deadline { RunLoop.current.run(until: Date().addingTimeInterval(0.05)) }
        RunLoop.current.run(until: Date().addingTimeInterval(1.0))
        checkScheme(page.finished, "\(name): page finished loading")
        return page.messages
    }

    @MainActor private func checkErrorsThroughScheme(_ handler: PrototypeSchemeHandler, listener: String) {
        let served = reportedMessages("scheme", handler: handler, listener: listener) { $0.load(URLRequest(url: PrototypeSchemeHandler.address(of: "index.html")!)) }
        print("     reported through mvproto://: \(served)")
        checkScheme(served.count == 1, "one error reported through the scheme")
        checkScheme(served.first?.contains("undefinedFunction") == true, "the real error text arrives, not 'Script error.'")
        checkScheme(served.first?.contains("screens/broken.js:2") == true, "the error names the screen file and line")

        let fetched = reportedMessages("fetch", handler: handler, listener: listener) { $0.load(URLRequest(url: PrototypeSchemeHandler.address(of: "fetcher.html")!)) }
        checkScheme(fetched == ["FETCHED true"], "a page can fetch its own data file")
    }

    @MainActor private func checkErrorsThroughFiles(site: URL, handler: PrototypeSchemeHandler, listener: String) {
        let baseline = reportedMessages("file", handler: handler, listener: listener) { $0.loadFileURL(site.appendingPathComponent("index.html"), allowingReadAccessTo: site) }
        print("     reported through file:// (the old way): \(baseline)")
        checkScheme(baseline.first?.contains("undefinedFunction") == false, "baseline: file:// hides the text (the cause of BUG-047)")
    }

    private func checkScheme(_ condition: Bool, _ message: String, line: UInt = #line) {
        XCTAssertTrue(condition, message, line: line)
    }
}
