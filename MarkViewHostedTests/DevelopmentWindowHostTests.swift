import AppKit
import Foundation
import MarkViewCore
import SwiftUI
import WebKit
import XCTest
@testable import MarkView

/// The Development view in a real window: the window's own parts, the real editor view and its page. The page's switch
/// is pressed in the page, the files change on disk, and nothing else tells the app or the page about either.
@MainActor
final class DevelopmentWindowHostTests: XCTestCase {
    private var stand: DevelopmentWindowStand!
    private let invoice = "Sources/Billing/Invoice.swift"
    private let invoiceText = "struct Invoice {\n    var lines: [Double] = []\n    func total() -> Double { lines.reduce(0, +) }\n}\n"

    override func setUp() async throws {
        stand = try await DevelopmentWindowStand(files: [
            invoice: invoiceText, "Sources/Catalog/Product.swift": "struct Product { let name: String }\n"
        ])
    }

    override func tearDown() async throws { await stand.close() }

    private func write(_ text: String, to path: String) throws { try stand.write(text, to: path) }
    private func page(_ script: String) async -> String? { await stand.page(script, ["path": invoice]) }
    private func waitFor(_ expected: String, _ script: String) async throws -> String? {
        try await stand.waitFor(expected, script, ["path": invoice])
    }

    /// What the page shows of the changed file: "off", "idle", or its badge.
    private let badgeScript = """
        const A = window.MVArchitecture;
        if (!A || !A.cy || !A.development) return 'no page';
        const s = A.development.ready();
        if (!s) return A.development.state() ? 'reading' : 'off';
        const node = A.currentView().nodes.find(n => n.path === path && n.kind === 'file');
        const badge = node && document.querySelector('#arch-dev-badges [data-node="' + CSS.escape(node.id) + '"] b');
        return badge ? badge.textContent : (s.counts.project ? 'unmarked' : 'idle');
        """

    func testTheRealWindowFollowsThePageSwitchAndTheFilesOnDisk() async throws {
        let workspace = stand.workspace
        let other = WorkspaceManager(prompts: QAPlayerPrompts(), recentFilesURL: stand.base.appendingPathComponent("other-recent.json"))
        defer { other.windowWillClose() }
        let session = stand.session

        // The X-Ray is drawn; the view is off.
        let drawn = try await waitFor("drawn", DevelopmentWindowStand.structure)
        XCTAssertEqual(drawn, "drawn")
        let off = await page(badgeScript)
        XCTAssertEqual(off, "off")
        XCTAssertFalse(session.isOn)

        // The switch in the page turns the project's session on; the page is told by the app.
        _ = await page("document.getElementById('arch-dev-on').click(); return 'ok';")
        try await xrayWait(1000) { session.isOn && session.isReady }
        XCTAssertTrue(session.isOn, "the page's switch reaches the session of the window's project")
        XCTAssertFalse(other.codeXRay.development.isOn, "another window's project keeps its own switch")
        let idle = try await waitFor("idle", badgeScript)
        XCTAssertEqual(idle, "idle")
        let started = try XCTUnwrap(session.startedAt)

        // A file changes on disk: the badge appears with no action of anyone.
        try write(invoiceText + "extension Invoice { func isEmpty() -> Bool { lines.isEmpty } }\n", to: invoice)
        let marked = try await waitFor("WIP · Modified", badgeScript)
        XCTAssertEqual(marked, "WIP · Modified")

        // Its line-by-line difference opens in the file change viewer, on the difference from the baseline.
        _ = await page("""
            const A = window.MVArchitecture;
            A.ui.selected = A.currentView().nodes.find(n => n.path === path && n.kind === 'file').id; A.renderDetails();
            document.querySelector('#arch-details .arch-dev-panel button.arch-btn').click();
            return 'ok';
            """)
        try await xrayWait(500) { session.inspected != nil }
        XCTAssertEqual(session.inspected?.change.path, invoice)
        XCTAssertEqual(session.inspected?.change.before, invoiceText)
        XCTAssertTrue(String(describing: workspace.tabs.activeTab?.kind).contains("changeReview"), String(describing: workspace.tabs.activeTab?.kind))
        workspace.codeXRay.openArchitecture()

        // Identical to the baseline again: the badge goes by itself.
        try write(invoiceText, to: invoice)
        let undone = try await waitFor("idle", badgeScript)
        XCTAssertEqual(undone, "idle")
        XCTAssertNil(session.inspected, "nothing differs: there is no difference to show")

        // Start over in the page: a new baseline, at once.
        try write(invoiceText + "// again\n", to: invoice)
        _ = try await waitFor("WIP · Modified", badgeScript)
        _ = await page("document.getElementById('arch-dev-restart').click(); return 'ok';")
        try await xrayWait(1000) { (session.startedAt ?? started) > started && session.isReady }
        XCTAssertGreaterThan(try XCTUnwrap(session.startedAt), started)
        let cleared = try await waitFor("idle", badgeScript)
        XCTAssertEqual(cleared, "idle")

        // Off in the page.
        _ = await page("document.getElementById('arch-dev-on').click(); return 'ok';")
        let last = try await waitFor("off", badgeScript)
        XCTAssertEqual(last, "off")
        XCTAssertNotNil(session.startedAt, "switching off keeps the session")

        // Another project in the window: the session ends with the one it belonged to.
        _ = await workspace.openFolder(stand.base).value
        XCTAssertNil(workspace.codeXRay.development.startedAt)
        XCTAssertFalse(workspace.codeXRay.development.isOn)
    }
}
