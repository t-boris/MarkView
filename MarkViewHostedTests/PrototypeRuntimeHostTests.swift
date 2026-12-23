import AppKit
import Foundation
import WebKit
import XCTest
import MarkViewCore
@testable import MarkView

final class PrototypeRuntimeHostTests: XCTestCase {
    @MainActor func testRuntime() throws {
        try PrototypeRuntimeChecks().run()
    }
}

/// The page under test: what it reported and whether it finished loading.
@MainActor final class PrototypeRuntimePage: NSObject, WKScriptMessageHandler, WKNavigationDelegate {
    var messages: [String] = []
    var finished = false
    func userContentController(_ c: WKUserContentController, didReceive m: WKScriptMessage) { messages.append("\(m.body)") }
    func webView(_ w: WKWebView, didFinish n: WKNavigation!) { finished = true }
}

/// The generated runtime, written to a temporary folder with fixture screens and driven in a WebKit view.
@MainActor final class PrototypeRuntimeChecks {
    var failures = 0
    var checks = 0

    func check(_ ok: Bool, _ what: String) {
        checks += 1
        if !ok { print("FAIL \(what)"); failures += 1 }
    }

    func run() throws {
        let fm = FileManager.default
        let work = fm.temporaryDirectory.appendingPathComponent("mvruntime-tests-\(UUID().uuidString)")
        let site = work.appendingPathComponent("site")
        defer { try? fm.removeItem(at: work) }
        writeSite(at: site)
        let listener = try errorListener()

        _ = NSApplication.shared
        let browser = PrototypeRuntimeBrowser(site: site, listener: listener)
        defer { browser.close() }
        checkLoadAndNavigation(browser)
        checkRoles(browser)
        checkQueryAndRouteParameters(browser)
        checkBrokenAndUnknownRoutes(browser)
        checkDataStore(browser)
        checkForcedStates(browser)
        checkScreensAndOverlays(browser)
        checkAudit(browser)
        checkSeedProblems()

        print("Prototype runtime hosted checks: \(checks)")
        XCTAssertEqual(failures, 0)
    }

    /// The error listener the Studio injects, read from its source so that the test runs the shipping script.
    private func errorListener() throws -> String {
        let sourceRoot = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
        let viewSource = try String(contentsOf: sourceRoot.appendingPathComponent("MarkView/Views/Prototype/PrototypeStudioView.swift"), encoding: .utf8)
        let pattern = try NSRegularExpression(pattern: #"(?s)( *window\.addEventListener\('error'.*?\n *\}\);)"#)
        let match = try XCTUnwrap(pattern.firstMatch(in: viewSource, range: NSRange(viewSource.startIndex..., in: viewSource)))
        let range = try XCTUnwrap(Range(match.range(at: 1), in: viewSource))
        let listener = String(viewSource[range]).replacingOccurrences(of: #"\\"#, with: #"\"#) + "\n"
        return listener
    }
}
