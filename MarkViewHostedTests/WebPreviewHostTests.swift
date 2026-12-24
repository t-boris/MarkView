// The web preview: project discovery, web clips, the terminal browser bridge, server probing and the page converter.
import Foundation
import XCTest

@testable import MarkView

/// What the groups of web preview checks count together.
@MainActor
final class WebPreviewReport {
    private(set) var checks = 0
    private(set) var failures = 0

    func check(_ name: String, _ condition: Bool, _ detail: () -> String) {
        checks += 1
        if !condition { failures += 1; print("FAIL \(name): \(detail())") }
    }
}

@MainActor
protocol WebPreviewChecking {
    var report: WebPreviewReport { get }
}

extension WebPreviewChecking {
    var fm: FileManager { .default }

    func check(_ name: String, _ condition: Bool, _ detail: @autoclosure () -> String = "") {
        report.check(name, condition, detail)
    }
}

/// A group of checks that writes its project files under its own temporary folder.
@MainActor
protocol WebPreviewFixtures {
    var tmp: URL { get }
}

extension WebPreviewFixtures {
    func write(_ path: String, _ text: String) {
        let url = tmp.appendingPathComponent(path)
        try! FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try! text.write(to: url, atomically: true, encoding: .utf8)
    }
}

final class WebPreviewHostTests: XCTestCase {
    @MainActor func testWebPreview() throws {
        let report = WebPreviewReport()
        let oldCapture = BrowserSession.captureScriptURL
        let oldLauncher = WebAppPreview.webOnlyLauncher
        defer { BrowserSession.captureScriptURL = oldCapture; WebAppPreview.webOnlyLauncher = oldLauncher }
        let fm = FileManager.default
        let tmp = fm.temporaryDirectory.appendingPathComponent("markview-web-preview-\(UUID().uuidString)")

        WebPreviewDiscoveryChecks(report: report, tmp: tmp).run()
        WebPreviewElectronChecks(report: report, tmp: tmp).run()
        let tmpWorkspace = fm.temporaryDirectory.appendingPathComponent("markview-web-workspace-\(UUID().uuidString)")
        WebPreviewWorkspaceChecks(report: report, tmp: tmpWorkspace).run()
        WebPreviewClipChecks(report: report, tmp: tmp).run()
        try? fm.removeItem(at: tmp)
        WebPreviewTerminalChecks(report: report).run()
        WebPreviewProbeChecks(report: report).run()
        WebPreviewPageChecks(report: report).run()

        print("Web preview hosted checks: \(report.checks)")
        XCTAssertEqual(report.failures, 0)
    }
}
