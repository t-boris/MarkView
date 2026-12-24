import AppKit
import Foundation
import MarkViewCore
import WebKit
import XCTest
@testable import MarkView

/// The rules of the Development view in the shipping X-Ray page, on a real project and a real session whose clock
/// the test moves: the 60 seconds of the activity indicator, what an added function shows, what is left after the
/// view is switched off, the steps of a process, and what was inside a removed folder.
@MainActor
final class DevelopmentRulesHostTests: XCTestCase {
    private var stand: DevelopmentPageStand!
    private var time: DevelopmentTestClock!
    private let invoice = DevelopmentPageStand.invoice
    private let tax = DevelopmentPageStand.tax
    private let product = DevelopmentPageStand.product
    private let invoiceText = DevelopmentPageStand.invoiceText

    override func setUp() async throws {
        time = DevelopmentTestClock()
        // No Organism in this window: only the session's own quiet moment redraws.
        stand = try await DevelopmentPageStand(organismInUse: false, clock: time.clock)
    }

    override func tearDown() async throws { stand.close() }

    /// Moves the clock and waits for the session to say that what it shows has changed.
    private func advance(_ seconds: TimeInterval) async throws {
        let revision = stand.session.revision
        time.advance(by: seconds)
        try await xrayWait(1000) { self.stand.session.revision > revision }
        XCTAssertGreaterThan(stand.session.revision, revision, "the session redraws at the quiet moment by itself")
    }

    // MARK: - The 60 seconds of the activity indicator

    func testTheIndicatorMovesForSixtySecondsAfterAChangeAndStopsAtOnceWhenTheFileIsTheSameAgain() async throws {
        try await stand.switchOn()
        try stand.write(invoiceText + "// one\n", to: invoice)
        try await stand.waitForChanges([invoice])
        try await stand.show()
        var seen = try await stand.look(at: invoice)
        XCTAssertEqual(seen["badge"] as? String, "WIP · Modified")
        XCTAssertEqual(seen["badgeActive"] as? Bool, true, "changed just now: \(seen)")
        XCTAssertEqual(seen["parentActive"] as? Bool, true, "the parent follows: \(seen)")
        XCTAssertTrue((seen["since"] as? String ?? "").contains("changing now"), "\(seen)")

        // 59 seconds on it still moves; nothing has asked the session to redraw.
        let revision = stand.session.revision
        time.advance(by: 59)
        try await Task.sleep(nanoseconds: 200_000_000)
        XCTAssertEqual(stand.session.revision, revision)
        try await stand.push()
        seen = try await stand.look(at: invoice)
        XCTAssertEqual(seen["badgeActive"] as? Bool, true, "\(seen)")

        // Past 60 seconds: the badge stays and stands still, and so does the parent's.
        try await advance(2)
        try await stand.push()
        seen = try await stand.look(at: invoice)
        XCTAssertEqual(seen["badge"] as? String, "WIP · Modified", "still differs: \(seen)")
        XCTAssertEqual(seen["badgeActive"] as? Bool, false, "\(seen)")
        XCTAssertEqual(seen["parentBadge"] as? String, "WIP")
        XCTAssertEqual(seen["parentActive"] as? Bool, false, "\(seen)")
        XCTAssertFalse((seen["since"] as? String ?? "").contains("changing now"), "\(seen)")

        // A new change starts the 60 seconds again.
        try stand.write(invoiceText + "// two\n", to: invoice)
        try await xrayWait(2000) { self.stand.session.activity.isActive(self.invoice, at: self.time.now) }
        try await stand.push()
        seen = try await stand.look(at: invoice)
        XCTAssertEqual(seen["badgeActive"] as? Bool, true, "\(seen)")
        XCTAssertEqual(seen["parentActive"] as? Bool, true)
        // 30 seconds on, the first change's minute has long ended; this one's has not.
        time.advance(by: 30)
        try await stand.push()
        seen = try await stand.look(at: invoice)
        XCTAssertEqual(seen["badgeActive"] as? Bool, true, "30 seconds after the second change: \(seen)")

        // Identical to the baseline again: the badge and its indicator go at once, with the parent's.
        try stand.write(invoiceText, to: invoice)
        try await stand.waitForChanges([])
        try await stand.push()
        seen = try await stand.look(at: invoice)
        XCTAssertEqual(seen["badges"] as? Int, 0, "\(seen)")
        XCTAssertNotEqual(seen["wip"] as? Int, 1)
        XCTAssertNotEqual(seen["parentWip"] as? Int, 1)
    }

    // MARK: - An added function or file has no "before"

    func testAnAddedFunctionAndAnAddedFileShowWhatTheyAreNowWithNoBefore() async throws {
        try await stand.switchOn()
        let added = "Sources/Billing/Refund.swift"
        try stand.write(invoiceText + "extension Invoice {\n    func isLarge() -> Bool {\n        if lines.count > 9 { return true }\n        return false\n    }\n}\n", to: invoice)
        try stand.write("struct Refund {\n    func amount() -> Double { 1 }\n}\n", to: added)
        try await stand.waitForChanges([invoice, added])
        try await stand.rescan()
        try await stand.show()

        var panel = try await stand.panel(selecting: invoice)
        let functions = panel["functions"] as? [[String]] ?? []
        let isLarge = try XCTUnwrap(functions.first { $0.first?.contains("isLarge") == true }, "\(panel)")
        XCTAssertTrue(isLarge[0].hasPrefix("Added"), "\(isLarge)")
        XCTAssertEqual(isLarge[1], "4", "its size now, and nothing before it")
        XCTAssertEqual(isLarge[2], "2", "its complexity now, and nothing before it")
        let rows = panel["rows"] as? [String: String] ?? [:]
        XCTAssertTrue((rows["Lines"] ?? "").contains("→"), "the file itself was there before: \(rows)")

        panel = try await stand.panel(selecting: added)
        XCTAssertEqual(panel["heading"] as? String, "Refund.swiftAdded", "\(panel)")
        let addedRows = panel["rows"] as? [String: String] ?? [:]
        XCTAssertEqual(addedRows["Lines"], "3", "\(addedRows)")
        XCTAssertFalse((addedRows["Complexity"] ?? "→").contains("→"), "\(addedRows)")
        XCTAssertFalse((addedRows["Complexity"] ?? "—").contains("—"), "\(addedRows)")
        let amount = try XCTUnwrap((panel["functions"] as? [[String]] ?? []).first { $0.first?.contains("amount") == true }, "\(panel)")
        XCTAssertEqual(Array(amount.dropFirst()), ["1", "1"])

        // The Organism has not been analysed in this window: the summary says why it lists no channel changes.
        panel = try await stand.panel(selecting: nil)
        XCTAssertTrue((panel["text"] as? String ?? "").contains("shown once the Organism view has analysed the project"), "\(panel)")
        XCTAssertNil(stand.session.organismDiff)
    }

    // MARK: - Off leaves the view as it was

    private func arrangement() async throws -> String {
        try await stand.run("""
            const A = window.MVArchitecture, ui = A.ui, sets = o => Object.keys(o).sort().map(k => [k, Array.from(o[k]).sort()]);
            return JSON.stringify({
                view: ui.view, selected: ui.selected, focus: ui.focus, overlay: ui.overlay, onlyFlagged: ui.onlyFlagged,
                hidden: Array.from(ui.hidden).sort(), expanded: sets(ui.expanded),
                zoom: Math.round(A.cy.zoom() * 1000), pan: [Math.round(A.cy.pan().x), Math.round(A.cy.pan().y)],
                nodes: A.cy.nodes().map(n => [n.id(), Math.round(n.position('x')), Math.round(n.position('y')), n.data('label'),
                                              Number(n.style('opacity'))]).sort(),
                edges: A.cy.edges().map(e => e.id()).sort(),
                details: document.getElementById('arch-details').innerText,
            });
            """)
    }

    func testSwitchingOffLeavesSelectionScopeAndLayoutAsTheyWere() async throws {
        try await stand.show()
        // The person's own arrangement: a folder in focus, a file selected, the picture moved.
        _ = try await stand.run("""
            const A = window.MVArchitecture;
            const folder = A.currentView().nodes.find(n => n.path === 'Sources/Billing' && n.kind === 'dir');
            A.ui.focus.modules = folder.id;
            A.ui.selected = A.currentView().nodes.find(n => n.path === path && n.kind === 'file').id;
            A.render();
            await new Promise(r => setTimeout(r, 500));
            A.cy.zoom(A.cy.zoom() * 0.8); A.cy.panBy({ x: 37, y: -21 });
            A.cy.getElementById(A.ui.selected).position({ x: 111, y: 222 });
            A.renderDetails();
            return 'ok';
            """, ["path": tax])
        let before = try await arrangement()
        XCTAssertTrue(before.contains("Sources/Billing"), before)

        try await stand.switchOn()
        try stand.write(invoiceText + "// changed\n", to: invoice)
        try await stand.waitForChanges([invoice])
        try await stand.push()
        let during = try await stand.look(at: invoice)
        XCTAssertEqual(during["badge"] as? String, "WIP · Modified", "the view is on and marks: \(during)")
        let marked = try await arrangement()
        XCTAssertNotEqual(marked, before, "the unchanged elements are dimmed while it is on")

        stand.session.setOn(false)
        try await stand.push()
        let after = try await arrangement()
        XCTAssertEqual(after, before, "selection, scope, layout, zoom and the details are what they were")
        let seen = try await stand.look(at: invoice)
        XCTAssertEqual(seen["badges"] as? Int, 0)
    }

    // MARK: - The steps of a process

    func testAProcessStepOfAChangedFileCarriesTheBadgeWithItsGroupAndTheOthersAreDimmed() async throws {
        let graph = ProcessGraph(
            summary: .init(title: "Bill an order", question: "How is an order billed?", takeaway: "Total, then tax.", omitted: ""),
            nodes: [
                ProcessGraph.Node(id: "billing", kind: .action, details: .init(title: "Billing", explanation: "Totals and tax", input: "", output: ""), sources: []),
                ProcessGraph.Node(id: "total", parent: "billing", kind: .entry, details: .init(title: "Total the invoice", explanation: "Adds the lines", input: "lines", output: "total"),
                                  sources: [.init(path: invoice, line: 3, endLine: 3, note: "Total")]),
                ProcessGraph.Node(id: "rate", parent: "billing", kind: .action, details: .init(title: "Find the tax rate", explanation: "By country", input: "country", output: "rate"),
                                  sources: [.init(path: tax, line: 2, endLine: 5, note: "Rate")]),
                ProcessGraph.Node(id: "label", kind: .exit, details: .init(title: "Label the product", explanation: "Its name", input: "product", output: "label"),
                                  sources: [.init(path: product, line: 3, endLine: 3, note: "Label")])
            ],
            edges: [
                .init(id: "e1", ends: .init(from: "total", to: "rate"), label: "Tax", sources: []),
                .init(id: "e2", ends: .init(from: "billing", to: "label"), label: "Print", sources: [])
            ],
            version: 1)
        let scenario = ProcessScenario(id: "billing-flow", graph: graph, signatures: [:], sourceHashes: [:])
        try await stand.switchOn()
        try stand.write(invoiceText + "// changed\n", to: invoice)
        try await stand.waitForChanges([invoice])
        try await stand.show()

        let read = """
            return JSON.stringify(Object.fromEntries(Array.from(document.querySelectorAll('#arch-process [data-process-node]')).map(step => {
                const badge = step.querySelector('.arch-dev-badge');
                return [step.dataset.processNode, { wip: step.classList.contains('dev-wip'), dimmed: step.classList.contains('dev-dimmed'),
                    badge: badge ? badge.textContent : '', active: !!badge && badge.classList.contains('is-active') }];
            })));
            """
        func steps(_ level: String) async throws -> [String: [String: Any]] {
            let shown = try await stand.facts("""
                const A = window.MVArchitecture, graph = JSON.parse(scenario).graph, inside = id => graph.nodes.filter(n => (n.parent || '') === id);
                A.ui.payload.snapshot.processGraphs = [JSON.parse(scenario)];
                if (A.ui.view !== 'process') document.querySelector('[data-arch-view="process"]').click();
                window.setProcessState(rootPath, { levels: {
                    'billing-flow|': { nodes: inside(''), edges: [graph.edges[1]], boundary: [] },
                    'billing-flow|billing': { nodes: inside('billing'), edges: [graph.edges[0]], boundary: [] } }, snippets: {}, errors: {} });
                if (level) { const group = document.querySelector('#arch-process [data-process-node="billing"]'); group.dispatchEvent(new MouseEvent('dblclick', { bubbles: true })); }
                for (let i = 0; i < 60 && !document.querySelector('#arch-process [data-process-node="' + (level ? 'total' : 'label') + '"]'); i++) await new Promise(r => setTimeout(r, 100));
                await new Promise(r => setTimeout(r, 300));
                \(read)
                """, ["scenario": try organismStateJSON(scenario), "rootPath": stand.store.rootPath ?? "", "level": level])
            return shown as? [String: [String: Any]] ?? [:]
        }

        // The top level: the group that holds the changed step carries the badge; the step of another file is dimmed.
        var shown = try await steps("")
        XCTAssertEqual(shown["billing"]?["wip"] as? Bool, true, "\(shown)")
        XCTAssertEqual(shown["billing"]?["badge"] as? String, "WIP")
        XCTAssertEqual(shown["billing"]?["active"] as? Bool, true, "changed just now")
        XCTAssertEqual(shown["label"]?["dimmed"] as? Bool, true, "\(shown)")
        XCTAssertEqual(shown["label"]?["badge"] as? String, "")

        // Inside the group: the step whose source is the changed file, and not its neighbour.
        shown = try await steps("billing")
        XCTAssertEqual(shown["total"]?["wip"] as? Bool, true, "\(shown)")
        XCTAssertEqual(shown["total"]?["badge"] as? String, "WIP")
        XCTAssertEqual(shown["rate"]?["dimmed"] as? Bool, true, "\(shown)")
        XCTAssertEqual(shown["rate"]?["wip"] as? Bool, false)

        // Sixty seconds on the badge stands still; off, nothing is marked or dimmed.
        try await advance(61)
        try await stand.push()
        var again = try await stand.facts(read) as? [String: [String: Any]] ?? [:]
        XCTAssertEqual(again["total"]?["wip"] as? Bool, true)
        XCTAssertEqual(again["total"]?["active"] as? Bool, false, "\(again)")
        stand.session.setOn(false)
        try await stand.push()
        again = try await stand.facts(read) as? [String: [String: Any]] ?? [:]
        XCTAssertEqual(again["total"]?["wip"] as? Bool, false, "\(again)")
        XCTAssertEqual(again["rate"]?["dimmed"] as? Bool, false)
    }

    // MARK: - What was inside a removed folder

    func testOpeningARemovedFolderListsWhatWasRemovedInsideIt() async throws {
        try await stand.switchOn()
        try await stand.show()   // the X-Ray has drawn the folder: its files are known to the session
        try FileManager.default.removeItem(at: stand.root.appendingPathComponent("Sources/Catalog", isDirectory: true))
        try await stand.waitForChanges([product])
        try await stand.rescan()
        XCTAssertNil(stand.store.snapshot?.view("modules")?.nodes.first { ($0.path ?? "").hasPrefix("Sources/Catalog") }, "the X-Ray no longer has the folder")
        try await stand.show()

        let ghost = try await stand.facts("""
            const A = window.MVArchitecture;
            const node = A.currentView().nodes.find(n => n.devGhost && n.path === 'Sources/Catalog');
            if (!node) return JSON.stringify({ missing: A.currentView().nodes.filter(n => n.devGhost).map(n => n.id) });
            const drawn = A.cy.getElementById(node.id);
            const badge = document.querySelector('#arch-dev-badges [data-node="' + CSS.escape(node.id) + '"] b');
            A.ui.developmentFile = null; A.ui.selected = node.id; A.renderDetails();
            const parent = A.currentView().nodes.find(n => n.id === node.parent);
            const beside = A.currentView().nodes.filter(n => n.parent === node.parent && n.kind === 'dir' && !n.devGhost).map(n => n.path);
            return JSON.stringify(Object.assign({ label: drawn.data('label'), parent: parent ? parent.kind : '', beside,
                badge: badge ? badge.textContent : '', kind: node.kind }, window.developmentPanelFacts()));
            """)
        XCTAssertNil(ghost["missing"], "the removed folder is drawn as one ghost: \(ghost)")
        XCTAssertEqual(ghost["badge"] as? String, "Removed", "\(ghost)")
        XCTAssertEqual(ghost["label"] as? String, "✕ Catalog")
        XCTAssertEqual(ghost["parent"] as? String, "root", "under the nearest element above it that is still there: \(ghost)")
        XCTAssertEqual(ghost["beside"] as? [String], ["Sources/Billing"], "beside the folder that stayed")
        XCTAssertTrue((ghost["heading"] as? String ?? "").hasPrefix("Catalog"), "\(ghost)")
        XCTAssertTrue((ghost["heading"] as? String ?? "").hasSuffix("Removed"))
        XCTAssertEqual((ghost["rows"] as? [String: String])?["Files in progress"], "1 · 1 removed")
        XCTAssertEqual((ghost["files"] as? [String])?.count, 1)
        XCTAssertTrue((ghost["files"] as? [String])?.first?.contains(product) ?? false, "\(ghost)")

        let file = try await stand.panel(openingFile: "Product.swift")
        XCTAssertEqual(file["heading"] as? String, "Product.swiftRemoved", "\(file)")
        XCTAssertEqual((file["rows"] as? [String: String])?["Lines"], "4 → —", "what it was, and nothing after")
        let label = try XCTUnwrap((file["functions"] as? [[String]] ?? []).first { $0.first?.contains("label") == true }, "\(file)")
        XCTAssertTrue(label[0].hasPrefix("Removed"))
        XCTAssertEqual(label[1], "1 → —")
    }
}
