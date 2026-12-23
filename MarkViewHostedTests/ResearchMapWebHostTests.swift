import AppKit
import Foundation
import MarkViewCore
import WebKit
import XCTest
@testable import MarkView

final class ResearchMapWebHostTests: XCTestCase {
    @MainActor func testResearchMapWeb() throws {
        let editor = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
            .appendingPathComponent("MarkView/Resources/Editor").path
        let progress = ResearchMapWebProgress()
        let watchdog = DispatchSource.makeTimerSource(queue: .global())
        watchdog.schedule(deadline: .now() + 5, repeating: 5)
        watchdog.setEventHandler {
            if progress.elapsed() > 120 || Date().timeIntervalSince(progress.started) > 1200 {
                FileHandle.standardError.write(Data("TIMEOUT: research-map WebKit test stopped making progress\n".utf8))
                exit(1)
            }
        }
        watchdog.resume()
        defer { watchdog.cancel() }
        let harness = ResearchMapWebHarness(editor: editor, progress: progress)
        defer { harness.close() }
        try harness.run()
    }
}

// Independent watchdog: the host process is isolated to this suite.
final class ResearchMapWebProgress: @unchecked Sendable {
    private let lock = NSLock()
    private var last = Date()
    let started = Date()
    func reached() { lock.lock(); last = Date(); lock.unlock() }
    func elapsed() -> TimeInterval { lock.lock(); defer { lock.unlock() }; return Date().timeIntervalSince(last) }
}

/// The shipping editor page with the research map, driven the way a person drives it, in a window outside every display.
@MainActor
final class ResearchMapWebHarness {
    struct Message { let type: String; let doc: String; let payload: [String: Any] }
    final class Bridge: NSObject, WKScriptMessageHandler {
        var messages: [Message] = []
        func userContentController(_ controller: WKUserContentController, didReceive message: WKScriptMessage) {
            guard let body = message.body as? [String: Any], let type = body["type"] as? String else { return }
            messages.append(Message(type: type, doc: body["doc"] as? String ?? "<missing>", payload: body["payload"] as? [String: Any] ?? [:]))
        }
    }
    final class Loaded: NSObject, WKNavigationDelegate {
        var done = false
        func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) { done = true }
    }

    let editor: String
    let progress: ResearchMapWebProgress
    var errorsSeen = 0
    var errorProbe: (() -> Int)?
    var checksCompleted = 0
    let config = WKWebViewConfiguration()
    let bridge = Bridge()
    var web: WKWebView!
    var window: QAWebWindow!
    let loaded = Loaded()
    var mark = 0
    var themeLibrary: ThemeLibrary!
    var baselineErrors = 0
    var baselineReports = 0
    let tabP = UUID().uuidString, tabM = UUID().uuidString, tabN = UUID().uuidString
    let mapText = "---\ntype: research-map\nid: 2026-11-04-builds\ntitle: Why do builds get slow?\nstatus: complete\n---\n\n# Why do builds get slow?\n\n## Map\n\n- [Why do builds get slow?](#n1)\n"
    var swiftSource = ""
    var longEllipse = ""
    var longDiamond = ""
    var deepNodes = ""
    var flowSource = ""
    var imageSVG = ""
    var imageData = ""
    var flowText = ""
    var theme0 = ""
    var card3 = ""
    var mapViewBefore = ""
    var tinyPNG = ""
    var pngBytes: [UInt8] = []
    var pngBase64 = ""

    init(editor: String, progress: ResearchMapWebProgress) {
        self.editor = editor
        self.progress = progress
    }

    func check(_ ok: Bool, _ message: String, _ detail: @autoclosure () -> String = "") {
        progress.reached()
        checksCompleted += 1
        if checksCompleted.isMultiple(of: 50) {
            FileHandle.standardError.write(Data("research-map WebKit: \(checksCompleted) checks; latest: \(message)\n".utf8))
        }
        if !ok { XCTFail("\(message): \(String(detail().prefix(900)))") }
        if let probe = errorProbe {
            let count = probe()
            if count > errorsSeen { errorsSeen = count; print("info: page error first observed at \(message)") }
        }
    }

    func run() throws {
        try openPage()
        checkOpeningAndSelection()
        checkMenusAndDialogs()
        checkIconsAndNumbers()
        checkShapesAndSizes()
        checkResizing()
        checkFoldingAndFocus()
        checkDiagramsAndImages()
        checkExportAndArrangement()
        checkEditingAndNavigation()
        checkSnapshotsAndViews()
        checkArrowsAndConnections()
        checkPicturesAndErrors()
    }

    private func openPage() throws {
        try openEditorPage()
        check(NSScreen.screens.allSatisfy { !$0.frame.intersects(window.frame) }, "research-map host stays outside every display")
        check(!window.isKeyWindow && !window.isMainWindow, "research-map host does not take focus")
        loadEditorPage()
        spin(40) { loaded.done }
        check(loaded.done, "shipping editor page loaded")
        loadEditorTheme()
        checkPageAPI()
        check(js(Self.pageHelpers) == "installed", "test helpers installed in the page")
    }
}
