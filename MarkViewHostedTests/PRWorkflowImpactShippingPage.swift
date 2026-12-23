import AppKit
import Foundation
import WebKit
import XCTest
@testable import MarkView

/// The shipping editor page in an off-screen window, with the bridge messages it sends recorded.
@MainActor
final class PRImpactShippingPage {
    let bridge: ComparisonBridgeRecorder
    private let editor: URL
    private let config: WKWebViewConfiguration
    private let web: WKWebView
    private let window: NSWindow
    private let loaded = ComparisonPageLoad()

    init() throws {
        editor = try XCTUnwrap(Bundle.main.url(forResource: "index", withExtension: "html", subdirectory: "Editor"))
            .deletingLastPathComponent()
        _ = NSApplication.shared
        config = WKWebViewConfiguration()
        config.websiteDataStore = .nonPersistent()
        bridge = ComparisonBridgeRecorder()
        config.userContentController.add(bridge, name: "bridge")
        let contract = try BridgeContract(contentsOf: editor.appendingPathComponent("js/bridge-contract.json"))
        config.userContentController.addUserScript(contract.userScript)
        web = WKWebView(frame: NSRect(x: 0, y: 0, width: 1400, height: 900), configuration: config)
        window = NSWindow(contentRect: web.frame, styleMask: [.titled], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.contentView = web
    }

    func close() {
        web.stopLoading()
        web.navigationDelegate = nil
        config.userContentController.removeScriptMessageHandler(forName: "bridge")
        window.contentView = nil
        window.close()
    }

    /// Loads the editor and reports whether the navigation finished.
    func load() -> Bool {
        web.navigationDelegate = loaded
        web.loadFileURL(editor.appendingPathComponent("index.html"), allowingReadAccessTo: editor)
        spin(20) { loaded.done }
        return loaded.done
    }

    private func spin(_ seconds: TimeInterval, until done: () -> Bool) {
        let end = Date().addingTimeInterval(seconds)
        while !done() && Date() < end {
            RunLoop.main.run(mode: .default, before: Date().addingTimeInterval(0.05))
        }
    }

    func evalJS(_ body: String) throws -> String {
        var result: Result<Any, Error>?
        web.callAsyncJavaScript(body, arguments: [:], in: nil, in: .page) { result = $0 }
        spin(20) { result != nil }
        let value = try XCTUnwrap(result, "JS evaluation completed").get()
        return value as? String ?? String(describing: value)
    }
}
