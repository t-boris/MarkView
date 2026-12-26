import AppKit
import WebKit
import XCTest
@testable import MarkView

private func check(_ condition: Bool, _ name: String, line: UInt = #line) {
    XCTAssertTrue(condition, name, line: line)
}

@MainActor private func qaWindowFixtureSpin(_ seconds: Double, until done: () -> Bool = { false }) {
    let end = Date().addingTimeInterval(seconds)
    while !done() && Date() < end { RunLoop.main.run(mode: .default, before: Date().addingTimeInterval(0.01)) }
}

@MainActor private final class QAWindowFixturePlayer {
    private var closed = false
    let output: String?
    let useSystemWindow: Bool
    let web: WKWebView
    let window: NSWindow
    init(useSystemWindow: Bool, output: String?) {
        self.useSystemWindow = useSystemWindow
        self.output = output
        let config = WKWebViewConfiguration()
        config.websiteDataStore = .nonPersistent()
        web = WKWebView(frame: NSRect(x: 0, y: 0, width: 1280, height: 800), configuration: config)
        let type: NSWindow.Type = useSystemWindow ? NSWindow.self : QAWebWindow.self
        window = type.init(contentRect: NSRect(x: -30000, y: -30000, width: 1280, height: 800),
                           styleMask: [.borderless], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.contentView = web
        window.orderBack(nil)
    }
    func eval(_ script: String) -> Any? {
        var done = false
        var value: Any?
        web.evaluateJavaScript(script) { result, error in
            if let error { print("JavaScript error:", error.localizedDescription); XCTFail(error.localizedDescription) }
            value = result
            done = true
        }
        qaWindowFixtureSpin(5) { done }
        XCTAssertTrue(done, "JavaScript completes")
        return value
    }
    func capture(_ name: String) -> Int {
        var done = false
        var green = 0
        web.takeSnapshot(with: nil) { image, _ in
            if let tiff = image?.tiffRepresentation, let bitmap = NSBitmapImageRep(data: tiff) {
                green = Self.greenSamples(in: bitmap)
                if let output = self.output, let png = bitmap.representation(using: .png, properties: [:]) {
                    try! png.write(to: URL(fileURLWithPath: output).appendingPathComponent(name + ".png"))
                }
            }
            done = true
        }
        qaWindowFixtureSpin(5) { done }
        XCTAssertTrue(done, "snapshot completes")
        return green
    }
    /// Samples a coarse grid: a transparent dialog has zero green samples.
    private static func greenSamples(in bitmap: NSBitmapImageRep) -> Int {
        var green = 0
        for y in stride(from: 0, to: bitmap.pixelsHigh, by: 16) {
            for x in stride(from: 0, to: bitmap.pixelsWide, by: 16) {
                if let c = bitmap.colorAt(x: x, y: y)?.usingColorSpace(.deviceRGB),
                   c.greenComponent > 0.9, c.redComponent < 0.1, c.blueComponent < 0.1 { green += 1 }
            }
        }
        return green
    }
    func close() {
        guard !closed else { return }
        closed = true
        web.stopLoading()
        window.contentView = nil
        window.close()
    }
}

private let dialogFixtureHTML = """
<!doctype html><style>
body { background: white; color: black }
dialog { width: 500px; height: 400px; background: #00ff00; color: black }
dialog::backdrop { background: rgba(20,12,10,.6) }
@keyframes panel-in { from { opacity: 0; transform: scale(.98) translateY(-4px) }
 to { opacity: 1; transform: scale(1) translateY(0) } }
dialog[open] { animation: panel-in 220ms cubic-bezier(.16,1,.3,1) }
</style><h1>Package page</h1><button id="open" onclick="document.querySelector('dialog').showModal()">Choose date</button>
<dialog><h1>Calendar</h1><button id="day" onclick="document.querySelector('#chosen').textContent='25 November 2026'">25</button>
<p id="chosen">No date selected</p><button onclick="document.querySelector('dialog').close()">Done</button></dialog>
<script>window.framesSeen=0;function tick(){framesSeen++;requestAnimationFrame(tick)}requestAnimationFrame(tick)</script>
"""

extension BrowserFrameHostTests {
    @MainActor func testQAOffscreenWebWindows() throws {
        let application = NSApplication.shared
        let originalKeyWindow = application.keyWindow
        let useSystemWindow = ProcessInfo.processInfo.environment["MARKVIEW_QA_SYSTEM_WINDOW"] == "1"
        let output = ProcessInfo.processInfo.environment["MARKVIEW_QA_SCREENSHOT_DIR"]
        if let output { try FileManager.default.createDirectory(atPath: output, withIntermediateDirectories: true) }
        let first = QAWindowFixturePlayer(useSystemWindow: useSystemWindow, output: output)
        let second = QAWindowFixturePlayer(useSystemWindow: useSystemWindow, output: output)
        defer { first.close(); second.close() }
        for player in [first, second] {
            player.web.loadHTMLString(dialogFixtureHTML, baseURL: URL(string: "https://qa.invalid/"))
        }
        qaWindowFixtureSpin(5) {
            [first, second].allSatisfy {
                $0.eval("document.readyState === 'complete' && (window.framesSeen || 0) > 0") as? Bool == true
            }
        }
        for (index, player) in [first, second].enumerated() {
            checkOffscreenPage(player, number: index + 1)
        }
        for attempt in 1...2 {
            checkDialog(attempt: attempt, in: first, beside: second)
        }
        first.window.orderOut(nil)
        qaWindowFixtureSpin(0.2)
        check(!first.window.occlusionState.contains(.visible), "ordered-out window does not claim visibility")
        first.close()
        second.close()
        check(application.keyWindow === originalKeyWindow, "original key window is unchanged")
    }

    @MainActor private func checkOffscreenPage(_ player: QAWindowFixturePlayer, number: Int) {
            check(player.eval("document.readyState") as? String == "complete", "player \(number) loads")
            check(player.eval("document.hidden") as? Bool == false, "offscreen page is visible to WebKit")
            check(player.eval("framesSeen > 0") as? Bool == true, "requestAnimationFrame advances")
            check(NSScreen.screens.allSatisfy { !$0.frame.intersects(player.window.frame) }, "host remains outside every screen")
            check(!player.window.isKeyWindow && !player.window.isMainWindow, "host never takes focus")
    }

    @MainActor private func checkDialog(attempt: Int, in first: QAWindowFixturePlayer, beside second: QAWindowFixturePlayer) {
            _ = first.eval("document.querySelector('#open').click(); true")
            let animationFinished = "document.getAnimations().length === 0 && getComputedStyle(document.querySelector('dialog')).opacity === '1'"
            qaWindowFixtureSpin(5) { first.eval(animationFinished) as? Bool == true }
            check(first.eval(animationFinished) as? Bool == true, "dialog entrance finishes on open \(attempt)")
            check(first.capture("dialog-\(attempt)") > 500, "screenshot contains the dialog on open \(attempt)")
            check(second.capture("other-player-\(attempt)") == 0, "other player is unaffected")
        clickDay(in: first)
        qaWindowFixtureSpin(0.1)
            check(first.eval("document.querySelector('#chosen').textContent") as? String == "25 November 2026", "native input selects a date")
            _ = first.eval("document.querySelector('dialog').close(); document.querySelector('#chosen').textContent='No date selected'; true")
    }

    /// Uses the same native event path as BrowserAgentExecutor, not a script click.
    @MainActor private func clickDay(in first: QAWindowFixturePlayer) {
            let point = first.eval("JSON.stringify((()=>{let r=document.querySelector('#day').getBoundingClientRect();return {x:r.x+r.width/2,y:r.y+r.height/2}})())") as? String ?? "{}"
            let coords = (try? JSONSerialization.jsonObject(with: Data(point.utf8))) as? [String: Double] ?? [:]
            var local = CGPoint(x: coords["x"] ?? 0, y: coords["y"] ?? 0)
            if !first.web.isFlipped { local.y = first.web.bounds.height - local.y }
            let location = first.web.convert(local, to: nil)
            for type in [NSEvent.EventType.leftMouseDown, .leftMouseUp] {
                let event = NSEvent.mouseEvent(with: type, location: location, modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime,
                                              windowNumber: first.window.windowNumber, context: nil, eventNumber: 0, clickCount: 1, pressure: 1)!
                if type == .leftMouseDown { first.web.mouseDown(with: event) } else { first.web.mouseUp(with: event) }
            }
    }
}
