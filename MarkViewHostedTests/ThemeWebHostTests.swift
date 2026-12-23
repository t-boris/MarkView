import AppKit
import XCTest
@testable import MarkView

final class ThemeWebHostTests: XCTestCase {
    @MainActor func testWebThemes() throws {
        let root = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
        let environment = ProcessInfo.processInfo.environment
        let editor = environment["MARKVIEW_THEME_EDITOR"] ?? root.appendingPathComponent("MarkView/Resources/Editor").path
        let captureOutput = environment["MARKVIEW_THEME_CAPTURE"]
        let fixturePath: String? = captureOutput ?? root.appendingPathComponent("Tests/Fixtures/themes/classic-computed.json").path
        let context = ThemeWebContext(editor: editor)
        defer { XCTAssertTrue(context.cleanup().isEmpty, "Temporary theme fixtures must be removed") }
        let watchdog = startWatchdog(context)
        defer { watchdog.cancel() }
        _ = NSApplication.shared
        let suite = ThemeWebSuite(context: context)

        if let captureOutput {
            try suite.capture(to: captureOutput)
            return
        }
        suite.runChecks(fixturePath: fixturePath)
    }

    private func startWatchdog(_ context: ThemeWebContext) -> DispatchSourceTimer {
        let watchdog = DispatchSource.makeTimerSource(queue: .global())
        watchdog.schedule(deadline: .now() + 300)
        watchdog.setEventHandler {
            FileHandle.standardError.write(Data("TIMEOUT: web-theme test exceeded 300 seconds\n".utf8))
            _ = context.cleanupScratch()
            exit(1)
        }
        watchdog.resume()
        return watchdog
    }
}
