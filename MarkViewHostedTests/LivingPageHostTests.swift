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

        // The view takes the tab for itself.
        let layout = try await stand.facts("""
            const shown = el => !!el && el.getClientRects().length > 0;
            return JSON.stringify({
                others: Array.from(document.querySelector('.arch-main').children).filter(shown).map(el => el.id),
                legend: shown(document.getElementById('arch-legend')) });
            """)
        XCTAssertEqual(layout["others"] as? [String], ["arch-living"], "\(layout)")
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
        XCTAssertEqual(seen["whole"] as? [String], ["Around Tax"], "one unnamed system, told by its most used type: \(seen)")
        XCTAssertTrue((seen["path"] as? String ?? "").hasPrefix("Whole program"), "\(seen)")
        XCTAssertGreaterThan((seen["inside"] as? [String] ?? []).count, 0, "diving shows what is inside: \(seen)")
    }

    /// The Living tab shows the program three ways. Each button shows its own picture: the form in space, the two
    /// boards flat. The floors of "Layers" are gone (Boris, 2026-12-27).
    func testTheLivingTabOffersTheFormTheDeploymentAndTheApplications() async throws {
        let stand = try await DevelopmentPageStand(files: [
            "Sources/Invoice.swift": "struct Invoice {\n    let tax: Tax\n    func total() -> Double { tax.rate() }\n}\n",
            "Other/Tax.swift": "struct Tax {\n    func rate() -> Double { 0.2 }\n}\n",
        ])
        defer { stand.close() }
        try await stand.show()
        stand.store.living.build(root: stand.root, scope: "")
        try await xrayWait(2000) { stand.store.living.payload != nil }
        let seen = try await stand.facts("""
            document.querySelector('[data-arch-view="living"]').click();
            await new Promise(r => setTimeout(r, 1500));
            window.setLivingMap(rootPath, JSON.parse(payload));
            await new Promise(r => setTimeout(r, 500));
            const view = document.getElementById('arch-living');
            const shown = el => !!el && el.getClientRects().length > 0;
            const buttons = Array.from(view.querySelectorAll('.living-modes button'));
            const pictures = {};
            for (const button of buttons) {
                button.click();
                await new Promise(r => setTimeout(r, 400));
                pictures[button.textContent] = { on: button.classList.contains('on'), space: shown(view.querySelector('.living-canvas')),
                    board: shown(view.querySelector('.living-board')), hint: view.querySelector('.living-head p').textContent.slice(0, 24) };
            }
            return JSON.stringify({ names: buttons.map(b => b.textContent), pictures });
            """, ["payload": try XCTUnwrap(stand.store.living.payload), "rootPath": stand.store.rootPath ?? ""])
        XCTAssertEqual(seen["names"] as? [String], ["Living form", "Deployment", "Applications"], "\(seen)")
        let pictures = try XCTUnwrap(seen["pictures"] as? [String: [String: Any]], "\(seen)")
        XCTAssertEqual(pictures["Living form"]?["space"] as? Bool, true, "\(seen)")
        XCTAssertEqual(pictures["Living form"]?["board"] as? Bool, false, "\(seen)")
        for flat in ["Deployment", "Applications"] {
            XCTAssertEqual(pictures[flat]?["board"] as? Bool, true, "\(flat) is a board: \(seen)")
            XCTAssertEqual(pictures[flat]?["space"] as? Bool, false, "\(flat): \(seen)")
        }
        XCTAssertEqual(pictures["Deployment"]?["hint"] as? String, "One row per way of shipp", "each mode has its own hint: \(seen)")
        XCTAssertEqual(pictures["Applications"]?["hint"] as? String, "What the repository is m", "\(seen)")
    }

    func testAQuestionRanksTheComponentsByHowMuchOfEachIsAboutIt() async throws {
        let stand = try await DevelopmentPageStand(files: [
            "app/limits.py": "class RiskLimits:\n    def check(self):\n        self.stop()\n    def stop(self):\n        pass\n",
            "app/screen.py": "class Screen:\n    def draw(self):\n        pass\n    def title(self):\n        return 'risk'\n    def close(self):\n        pass\n",
        ])
        defer { stand.close() }
        AIAssistantRunner.setTestRunner { request, _, _ in
            let answer: [String: Any] = request.label == "living-rating"
                ? ["components": [["component": 0, "relevance": 90, "why": "It holds the limits."]]]
                : ["terms": ["risk"], "explanation": "Limits and checks."]
            return try CLICompletion.Result(text: "", structured: answer, inputTokens: 1, outputTokens: 1, costUSD: nil)
        }
        defer { AIAssistantRunner.setTestRunner(nil) }
        try await stand.show()
        _ = try await stand.run("document.querySelector('[data-arch-view=\"living\"]').click(); await new Promise(r => setTimeout(r, 1500)); return 'ok';")
        stand.store.living.build(root: stand.root, scope: "")
        try await xrayWait(2000) { stand.store.living.payload != nil }
        let map = try XCTUnwrap(stand.store.living.payload)
        stand.store.living.search("where is risk handled", ask: true, root: stand.root, scope: "")
        try await xrayWait(2000) { stand.store.living.found?.contains("\"ratings\"") == true }
        let found = try XCTUnwrap(stand.store.living.found)

        let seen = try await stand.facts("""
            window.setLivingMap(rootPath, JSON.parse(map));
            await new Promise(r => setTimeout(r, 500));
            window.setLivingFound(rootPath, JSON.parse(found));
            await new Promise(r => setTimeout(r, 500));
            const view = document.getElementById('arch-living');
            const texts = selector => Array.from(view.querySelectorAll(selector)).map(n => n.textContent);
            const panel = view.querySelector('.living-panel').textContent;
            const ranked = texts('.living-ranked-head'), examples = texts('.living-example'), labels = texts('.living-organ b');
            view.querySelector('.living-ranked-head').click();
            await new Promise(r => setTimeout(r, 500));
            const inside = texts('.living-ranked-head'), path = view.querySelector('.living-crumbs').textContent;
            Array.from(view.querySelectorAll('.living-panel button')).find(b => b.textContent === 'Clear').click();
            window.setLivingFound(rootPath, JSON.parse(found));
            await new Promise(r => setTimeout(r, 300));
            return JSON.stringify({ panel, ranked, examples, labels, inside, path,
                                    after: texts('.living-ranked-head'), plain: texts('.living-organ b') });
            """, ["map": map, "found": found, "rootPath": stand.store.rootPath ?? ""])
        let ranked = try XCTUnwrap(seen["ranked"] as? [String])
        XCTAssertEqual(ranked.count, 1, "\(seen)")
        XCTAssertTrue(ranked[0].hasSuffix("AI 90%"), "the assistant's rating is shown: \(seen)")
        XCTAssertTrue((seen["panel"] as? String ?? "").contains("It holds the limits."), "\(seen)")
        XCTAssertTrue((seen["labels"] as? [String] ?? []).contains { $0.hasSuffix("· AI 90%") }, "and on the picture: \(seen)")
        XCTAssertEqual((seen["examples"] as? [String])?.first, "RiskLimits.check", "\(seen)")
        XCTAssertNotEqual(seen["inside"] as? [String], ranked, "a click goes inside, where the parts are ranked: \(seen)")
        XCTAssertEqual(seen["after"] as? [String], [], "a cleared search stays cleared: \(seen)")
        XCTAssertFalse((seen["plain"] as? [String] ?? []).contains { $0.contains("%") }, "\(seen)")
    }
}
