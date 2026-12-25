import Foundation
import MarkViewCore
import WebKit
import XCTest
@testable import MarkView

/// The Living view in the shipping page: the page asks, the app builds the map of the scanned project, the page draws it.
@MainActor
final class LivingPageHostTests: XCTestCase {
    func testThePageAsksForTheMapAndDrawsTheClassesOfTheProject() async throws {
        let stand = try await DevelopmentPageStand(files: [
            "Sources/Invoice.swift": "struct Invoice {\n    let tax: Tax\n    func total() -> Double { tax.rate() }\n}\n",
            "Other/Tax.swift": "struct Tax {\n    func rate() -> Double { 0.2 }\n}\n",
        ])
        defer { stand.close() }
        try await stand.show()
        _ = try await stand.run("document.querySelector('[data-arch-view=\"living\"]').click(); await new Promise(r => setTimeout(r, 1500)); return 'ok';")
        let asked = stand.page.bridge.messages.compactMap { $0["payload"] as? [String: Any] }.compactMap { $0["action"] as? String }
        XCTAssertTrue(asked.contains("livingBuild"), "\(asked)")
        XCTAssertEqual(XRayCommand.parse("livingBuild", payload: [:]), .livingBuild)

        // The view takes the tab for itself, and the old 3D view is not offered.
        let layout = try await stand.facts("""
            const shown = el => !!el && el.getClientRects().length > 0;
            return JSON.stringify({
                others: Array.from(document.querySelector('.arch-main').children).filter(shown).map(el => el.id),
                organism: shown(document.querySelector('[data-arch-view="organism"]')),
                legend: shown(document.getElementById('arch-legend')) });
            """)
        XCTAssertEqual(layout["others"] as? [String], ["arch-living"], "\(layout)")
        XCTAssertEqual(layout["organism"] as? Bool, false)
        XCTAssertEqual(layout["legend"] as? Bool, false)

        stand.store.living.build(root: stand.root, scope: "")
        try await xrayWait(2000) { stand.store.living.payload != nil }
        let payload = try XCTUnwrap(stand.store.living.payload)
        let seen = try await stand.facts("""
            window.setLivingMap(rootPath, JSON.parse(payload));
            await new Promise(r => setTimeout(r, 500));
            const view = document.getElementById('arch-living');
            const names = () => Array.from(view.querySelectorAll('.living-label b')).map(n => n.textContent);
            const whole = names();
            const notice = view.querySelector('.living-message');
            view.querySelector('.living-label.living-action').click();
            const panel = view.querySelector('.living-panel').textContent;
            view.querySelector('.living-label.living-action').dispatchEvent(new MouseEvent('dblclick', { bubbles: true }));
            await new Promise(r => setTimeout(r, 300));
            return JSON.stringify({ panel, shown: !view.hidden, notice: notice.hidden ? '' : notice.textContent, whole,
                                    inside: names(), path: view.querySelector('.living-crumbs').textContent });
            """, ["payload": payload, "rootPath": stand.store.rootPath ?? ""])
        XCTAssertEqual(seen["shown"] as? Bool, true, "\(seen)")
        XCTAssertEqual(seen["notice"] as? String, "", "\(seen)")
        XCTAssertTrue((seen["panel"] as? String ?? "").contains("2 functions"), "a selected body is described: \(seen)")
        XCTAssertEqual(seen["whole"] as? [String], ["Tax"], "one system, named by its most used type: \(seen)")
        XCTAssertTrue((seen["path"] as? String ?? "").hasPrefix("Whole program"), "\(seen)")
        XCTAssertGreaterThan((seen["inside"] as? [String] ?? []).count, 0, "diving shows what is inside: \(seen)")
    }
}
