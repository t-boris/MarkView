import AppKit
import Foundation
import MarkViewCore
import WebKit
import XCTest
@testable import MarkView

/// The shipping editor in a hidden window, with the recorder of the messages it sends to the app.
@MainActor struct CodeArchitecturePage {
    let bridge = ArchitectureBridgeRecorder()
    let loaded = ArchitecturePageLoad()
    private let config = WKWebViewConfiguration()
    let web: WKWebView
    private let window: NSWindow

    init() throws {
        let editor = try XCTUnwrap(Bundle.main.url(forResource: "index", withExtension: "html", subdirectory: "Editor"))
            .deletingLastPathComponent().path
        _ = NSApplication.shared
        config.websiteDataStore = .nonPersistent()
        config.userContentController.add(bridge, name: "bridge")
        config.userContentController.addUserScript(MainActor.assumeIsolated { try! BridgeContract(contentsOf: URL(fileURLWithPath: editor + "/js/bridge-contract.json")).userScript })  // the page gets the bridge contract from the app (AR-28)
        web = WKWebView(frame: NSRect(x: 0, y: 0, width: 1200, height: 800), configuration: config)
        window = NSWindow(contentRect: web.frame, styleMask: [.titled], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.contentView = web
        web.navigationDelegate = loaded
        web.loadFileURL(URL(fileURLWithPath: editor + "/index.html"), allowingReadAccessTo: URL(fileURLWithPath: editor))
    }

    func close() {
        web.stopLoading()
        web.navigationDelegate = nil
        config.userContentController.removeScriptMessageHandler(forName: "bridge")
        window.contentView = nil
        window.close()
    }

    func check(_ condition: Bool, _ message: String, _ detail: String = "", file: StaticString = #filePath, line: UInt = #line) {
        XCTAssertTrue(condition, message + " " + String(detail.prefix(600)), file: file, line: line)
    }

    func spin(_ seconds: TimeInterval, until done: () -> Bool = { false }) {
        let end = Date().addingTimeInterval(seconds)
        while !done() && Date() < end { RunLoop.main.run(mode: .default, before: Date().addingTimeInterval(0.05)) }
    }

    /// Run `body` (an async function body) in the page and return its string result.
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
