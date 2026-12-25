import AppKit
import Foundation
import MarkViewCore
import WebKit
import XCTest
@testable import MarkView

/// The shipping editor in an offscreen window, with the recorder of the messages it sends to the app.
@MainActor struct OrganismEditorPage {
    let editor: URL
    let bridge = ArchitectureBridgeRecorder()
    let loaded = ArchitecturePageLoad()
    let web: WKWebView
    let window: NSWindow
    private let configuration = WKWebViewConfiguration()

    init() throws {
        editor = try XCTUnwrap(Bundle.main.url(forResource: "index", withExtension: "html", subdirectory: "Editor"))
            .deletingLastPathComponent()
        _ = NSApplication.shared
        configuration.websiteDataStore = .nonPersistent()
        configuration.userContentController.add(bridge, name: "bridge")
        let contract = try BridgeContract(contentsOf: editor.appendingPathComponent("js/bridge-contract.json"))
        configuration.userContentController.addUserScript(contract.userScript)
        web = WKWebView(frame: NSRect(x: 0, y: 0, width: 1280, height: 820), configuration: configuration)
        // Use the same offscreen host as native QA. An unordered window throttles
        // the shipping page's animation and timer callbacks during the camera sweep.
        let bounds = NSRect(x: -30000, y: -30000, width: web.frame.width, height: web.frame.height)
        window = QAWebWindow(contentRect: bounds, styleMask: [.borderless], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.ignoresMouseEvents = true
        window.contentView = web
        window.orderBack(nil)
        XCTAssertTrue(NSScreen.screens.allSatisfy { !$0.frame.intersects(window.frame) }, "Organism editor stays offscreen")
        XCTAssertFalse(window.isKeyWindow || window.isMainWindow, "Organism editor does not take focus")
    }

    func close() {
        web.stopLoading()
        web.navigationDelegate = nil
        configuration.userContentController.removeScriptMessageHandler(forName: "bridge")
        window.contentView = nil
        window.close()
    }

    func waitUntil(_ seconds: TimeInterval, until done: () -> Bool) async {
        let end = Date().addingTimeInterval(seconds)
        while !done() && Date() < end {
            try? await Task.sleep(nanoseconds: 50_000_000)
        }
    }

    func load() async {
        web.navigationDelegate = loaded
        web.loadFileURL(editor.appendingPathComponent("index.html"), allowingReadAccessTo: editor)
        await waitUntil(45) { loaded.done }
    }
}

extension EditorHostTests {
    @MainActor
    func testCodeOrganismViewAndThreeBundleInShippingEditor() async throws {
        let (repo, _) = try OrganismHostFixture.makeMultiLanguageRepo()
        defer { try? FileManager.default.removeItem(at: repo) }

        let host = OrganismTestHost(project: repo)
        let store = CodeOrganismStore(host: host)
        await store.build(root: repo)?.value
        XCTAssertNil(store.state.error)

        let stateData = try organismEncodedState(store.state)
        let stateJSON = try XCTUnwrap(String(data: stateData, encoding: .utf8))

        let page = try OrganismEditorPage()
        defer { page.close() }
        await page.load()
        XCTAssertTrue(page.loaded.done, "shipping editor loaded")
        guard page.loaded.done else { return }

        let (report, jsonText) = try await organismViewReport(page, rootPath: repo.standardizedFileURL.path, stateJSON: stateJSON)
        try checkViewReport(report, jsonText: jsonText, bridge: page.bridge)
        await checkSourceOpenReceived(page)
        try await checkMessageRoute(web: page.web, bridge: page.bridge)
        try await checkSystemOverlays(web: page.web, bridge: page.bridge)
        try await checkExecution(web: page.web, bridge: page.bridge)
        try await checkReadableShell(web: page.web, window: page.window)
    }

    private func organismEncodedState<State: Encodable>(_ state: State) throws -> Data {
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        return try encoder.encode(state)
    }

    @MainActor private func organismViewReport(_ page: OrganismEditorPage, rootPath: String, stateJSON: String) async throws
        -> (report: [String: Any], jsonText: String) {
        var jsResult: Result<Any, Error>?
        page.web.callAsyncJavaScript(
            organismViewScript,
            arguments: ["root": rootPath, "stateJSON": stateJSON],
            in: nil,
            in: .page
        ) { jsResult = $0 }
        await page.waitUntil(30) { jsResult != nil }

        let raw = try XCTUnwrap(jsResult, "organism WebKit check finished").get()
        let jsonText = try XCTUnwrap(raw as? String)
        let report = try XCTUnwrap(JSONSerialization.jsonObject(with: Data(jsonText.utf8)) as? [String: Any])
        return (report, jsonText)
    }

    @MainActor private func checkSourceOpenReceived(_ page: OrganismEditorPage) async {
        let bridge = page.bridge
        let hasOpenSource: () -> Bool = {
            bridge.messages.contains { msg in
                (msg["type"] as? String) == "arch"
                    && ((msg["payload"] as? [String: Any])?["action"] as? String) == "organismOpenSource"
            }
        }
        await page.waitUntil(5) { hasOpenSource() }
        XCTAssertTrue(
            hasOpenSource(),
            "WebViewBridge received organismOpenSource from shipping editor: \(bridge.messages)"
        )
    }
}
