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

    /// The card on the left and the details on the right are dragged to the width the person wants, fold away, and
    /// come back as they were left for this project (Boris, 2026-12-27: "either too little room or too much"). They
    /// lie over the picture, which keeps the whole view ("it need not stay between the panels").
    func testTheSidePanelsAreDraggedFoldedAndKeptForTheProject() async throws {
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
            const wait = () => new Promise(r => setTimeout(r, 250));
            await wait();
            const view = document.getElementById('arch-living');
            const shown = el => !!el && el.getClientRects().length > 0;
            const box = name => view.querySelector(name).getBoundingClientRect();
            const now = () => ({ card: Math.round(box('.living-io').width), details: shown(view.querySelector('.living-panel')) ? Math.round(box('.living-panel').width) : 0,
                picture: Math.round(box('.living-canvas').width), view: Math.round(view.getBoundingClientRect().width),
                open: Math.round((shown(view.querySelector('.living-panel')) ? box('.living-panel').left : box('.living-canvas').right) - box('.living-io').right),
                cardBody: shown(view.querySelector('.living-io > div')), grips: Array.from(view.querySelectorAll('.living-grip')).filter(shown).length });
            const drag = async (grip, by) => {
                const at = box(grip), x = at.left + at.width / 2, y = at.top + at.height / 2;
                const event = (type, dx) => new PointerEvent(type, { bubbles: true, button: 0, clientX: x + dx, clientY: y, pointerId: 1 });
                view.querySelector(grip).dispatchEvent(event('pointerdown', 0));
                window.dispatchEvent(event('pointermove', by / 2));
                window.dispatchEvent(event('pointermove', by));
                window.dispatchEvent(event('pointerup', by));
                await wait();
            };
            const steps = { start: now() };
            await drag('.living-grip-right', -90); steps.detailsWider = now();
            await drag('.living-grip-left', 70); steps.cardWider = now();
            await drag('.living-grip-right', -5000); steps.detailsWidest = now();
            await drag('.living-grip-right', 5000); steps.detailsNarrowest = now();
            view.querySelector('.living-fold').click(); await wait(); steps.detailsFolded = now();
            view.querySelector('.living-fold').click(); await wait(); steps.detailsBack = now();
            view.querySelector('.living-io-title').click(); await wait(); steps.cardFolded = now();
            // Another project has the usual sizes; this one gets its own back. The view reads them when its project
            // changes and draws itself again.
            const living = window.MVArchitecture.living;
            living.panels.load('/another/project'); living.fit(); await wait(); steps.another = now();
            living.panels.load(rootPath); living.fit(); await wait(); steps.again = now();
            view.querySelector('.living-io-title').click(); await wait(); steps.cardBack = now();
            return JSON.stringify(steps);
            """, ["payload": try XCTUnwrap(stand.store.living.payload), "rootPath": stand.store.rootPath ?? ""])
        func step(_ name: String, _ part: String) throws -> Int { try XCTUnwrap((seen[name] as? [String: Any])?[part] as? Int, "\(name).\(part): \(seen)") }
        XCTAssertEqual(try step("start", "card"), 280)
        XCTAssertEqual(try step("start", "details"), 380)
        XCTAssertEqual(try step("start", "grips"), 2, "each panel has its strip to drag: \(seen)")
        XCTAssertEqual(try step("detailsWider", "details"), 470, "dragging the strip to the left widens the details")
        XCTAssertEqual(try step("detailsWider", "open"), try step("start", "open") - 90, "over the picture, which keeps its size")
        for name in ["start", "detailsWider", "detailsWidest", "detailsFolded", "cardFolded"] {
            XCTAssertEqual(try step(name, "picture"), try step(name, "view"), "\(name): the picture has the whole view")
        }
        XCTAssertEqual(try step("cardWider", "card"), 350)
        XCTAssertEqual(try step("cardWider", "open"), try step("detailsWider", "open") - 70)
        XCTAssertGreaterThanOrEqual(try step("detailsWidest", "open"), 260, "some of the picture stays open between the panels: \(seen)")
        XCTAssertEqual(try step("detailsWidest", "card"), 350, "the other panel is not squeezed")
        XCTAssertEqual(try step("detailsNarrowest", "details"), 200, "a panel is never narrower than it can be read")
        XCTAssertEqual(try step("detailsFolded", "details"), 0, "the details fold away")
        XCTAssertGreaterThan(try step("detailsFolded", "open"), try step("detailsNarrowest", "open") + 200, "and uncover the picture")
        XCTAssertEqual(try step("detailsFolded", "grips"), 1)
        XCTAssertEqual(try step("detailsBack", "details"), 200, "they come back as wide as they were")
        XCTAssertEqual((seen["cardFolded"] as? [String: Any])?["cardBody"] as? Bool, false, "the card folds to its title: \(seen)")
        XCTAssertEqual(try step("cardFolded", "grips"), 1)
        XCTAssertEqual(try step("another", "details"), 380, "another project has the usual sizes: \(seen)")
        XCTAssertEqual((seen["another"] as? [String: Any])?["cardBody"] as? Bool, true)
        XCTAssertEqual(try step("again", "details"), 200, "this project gets its own back")
        XCTAssertEqual((seen["again"] as? [String: Any])?["cardBody"] as? Bool, false)
        XCTAssertEqual(try step("cardBack", "card"), 350, "the card opens at the width it was dragged to")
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
