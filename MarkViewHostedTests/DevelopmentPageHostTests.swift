import AppKit
import Foundation
import MarkViewCore
import WebKit
import XCTest
@testable import MarkView

/// The Development view in the shipping X-Ray page: a real project under the home folder, its real X-Ray and a real
/// session. The files change on disk, the session notices by itself, and the page is sent what the app sends it.
@MainActor
final class DevelopmentPageHostTests: XCTestCase {
    private var stand: DevelopmentPageStand!
    private var root: URL { stand.root }
    private var store: ArchitectureStore { stand.store }
    private var session: DevelopmentSession { stand.session }
    private var page: CodeArchitecturePage { stand.page }

    private let invoice = DevelopmentPageStand.invoice
    private let tax = DevelopmentPageStand.tax
    private let product = DevelopmentPageStand.product
    private let invoiceText = DevelopmentPageStand.invoiceText

    override func setUp() async throws { stand = try await DevelopmentPageStand() }
    override func tearDown() async throws { stand.close() }

    private func write(_ text: String, to path: String) throws { try stand.write(text, to: path) }
    private func run(_ script: String, _ arguments: [String: Any] = [:]) async throws -> String { try await stand.run(script, arguments) }
    private func facts(_ script: String, _ arguments: [String: Any] = [:]) async throws -> [String: Any] { try await stand.facts(script, arguments) }
    private func show(change: [String: Any]? = nil) async throws { try await stand.show(change: change) }
    private func look(at path: String) async throws -> [String: Any] { try await stand.look(at: path) }
    private func lastRequest() -> XRayCommand? { stand.lastRequest() }
    private func waitForChanges(_ paths: Set<String>) async throws { try await stand.waitForChanges(paths) }

    // MARK: - The view

    func testTheSwitchMarksChangedFilesDimsTheRestAndDrillsDown() async throws {
        try await show()
        var seen = try await look(at: invoice)
        XCTAssertEqual(seen["checked"] as? Bool, false)
        XCTAssertEqual(seen["badges"] as? Int, 0)
        XCTAssertEqual(seen["dimmedNodes"] as? Int, 0, "off: the view is as it was")
        XCTAssertEqual(seen["restart"] as? Bool, false)

        // The switch asks the app; the app's parser reads what the page sent.
        _ = try await run("document.getElementById('arch-dev-on').click(); return 'ok';")
        XCTAssertEqual(lastRequest(), .development(.turn(on: true)))
        session.setOn(true)
        try await xrayWait(1000) { self.session.isReady }
        try await show()
        seen = try await look(at: invoice)
        XCTAssertEqual(seen["checked"] as? Bool, true)
        XCTAssertTrue((seen["strip"] as? String ?? "").contains("No development in progress"), "\(seen)")
        XCTAssertTrue((seen["since"] as? String ?? "").hasPrefix("Baseline "))
        XCTAssertEqual(seen["dimmedNodes"] as? Int, seen["nodes"] as? Int, "nothing is in progress: everything is dimmed")
        XCTAssertEqual(seen["badges"] as? Int, 0)

        // A file changes on disk.
        try write(invoiceText + "extension Invoice {\n    func isEmpty() -> Bool {\n        if lines.isEmpty { return true }\n        return false\n    }\n}\n", to: invoice)
        try await waitForChanges([invoice])
        try await show()
        seen = try await look(at: invoice)
        XCTAssertEqual(seen["wip"] as? Int, 1, "\(seen)")
        XCTAssertEqual(seen["dev"] as? String, "modified")
        XCTAssertEqual(seen["dimmed"] as? Int, 0)
        XCTAssertEqual(seen["badge"] as? String, "WIP · Modified")
        XCTAssertEqual(seen["badgeActive"] as? Bool, true, "changed in the last 60 seconds: the badge is animated")
        XCTAssertEqual(seen["parentWip"] as? Int, 1, "the folder follows its file")
        XCTAssertEqual(seen["parentBadge"] as? String, "WIP")
        XCTAssertEqual(seen["strip"] as? String, "")
        XCTAssertTrue((seen["since"] as? String ?? "").contains("1 file in progress"), "\(seen)")
        XCTAssertTrue((seen["legend"] as? String ?? "").contains("other git worktrees are not shown"))
        let other = try await look(at: tax)
        XCTAssertEqual(other["wip"] as? Int, 0)
        XCTAssertEqual(other["dimmed"] as? Int, 1)
        XCTAssertLessThan(try XCTUnwrap(other["opacity"] as? Double), 0.5, "an unchanged file is dimmed")
        XCTAssertEqual(try XCTUnwrap(seen["opacity"] as? Double), 1, accuracy: 0.01)

        try await checkDrillDown()

        try await checkAnalysisBehind()

        // Identical to the baseline again.
        try write(invoiceText, to: invoice)
        try await waitForChanges([])
        try await show()
        seen = try await look(at: invoice)
        XCTAssertEqual(seen["wip"] as? Int, 0)
        XCTAssertEqual(seen["dimmed"] as? Int, 1)
        XCTAssertEqual(seen["badges"] as? Int, 0)

        // A removed file stays where it was, until Start over.
        try FileManager.default.removeItem(at: root.appendingPathComponent(product))
        try await waitForChanges([product])
        store.scan(root: root, db: nil)
        try await Task.sleep(nanoseconds: 50_000_000)
        try await xrayWaitForScan(store)
        try await show()
        seen = try await look(at: product)
        XCTAssertEqual(seen["drawn"] as? Bool, true, "the removed file is still drawn")
        XCTAssertEqual(seen["dev"] as? String, "removed")
        XCTAssertEqual(seen["badge"] as? String, "Removed")
        XCTAssertTrue((seen["label"] as? String ?? "").hasPrefix("✕ "))
        let ghost = try await facts("""
            const A = window.MVArchitecture;
            A.ui.selected = A.currentView().nodes.find(n => n.path === path && n.kind === 'file').id; A.renderDetails();
            const details = document.getElementById('arch-details');
            const text = details.textContent, parts = details.children.length;
            A.ui.selected = null; A.renderDetails();
            return JSON.stringify({ text, parts });
            """, ["path": product])
        XCTAssertTrue((ghost["text"] as? String ?? "").contains("Removed label"), "what was in the removed file is listed as removed: \(ghost)")
        XCTAssertEqual(ghost["parts"] as? Int, 1, "a removed element shows only what the Development view says of it")

        _ = try await run("document.getElementById('arch-dev-restart').click(); return 'ok';")
        XCTAssertEqual(lastRequest(), .development(.startOver))
        session.startOver()
        try await xrayWait(1000) { self.session.isReady }
        try await show()
        seen = try await look(at: product)
        XCTAssertEqual(seen["drawn"] as? Bool, false, "Start over: the removed element is gone")
        XCTAssertEqual(seen["badges"] as? Int, 0)

        // Off: every mark is gone, the session stays.
        session.setOn(false)
        try await show()
        seen = try await look(at: invoice)
        XCTAssertEqual(seen["checked"] as? Bool, false)
        XCTAssertEqual(seen["dimmedNodes"] as? Int, 0)
        XCTAssertEqual(seen["since"] as? String, "")
        XCTAssertNotNil(session.startedAt)
    }

    /// A half-written file: the label says the data is behind, and the last successful analysis stays.
    private func checkAnalysisBehind() async throws {
        let before = session.changes.first?.fingerprint
        try write(invoiceText + "extension Invoice {\n    func isEmpty() -> Bool {\n        if lines.isEmpty {\n", to: invoice)
        try await xrayWait(2000) { self.session.changes.first?.fingerprint != before }
        try await Task.sleep(nanoseconds: 500_000_000)
        try await show()
        let seen = try await look(at: invoice)
        XCTAssertEqual(seen["wip"] as? Int, 1)
        XCTAssertEqual(seen["behind"] as? Bool, true, "the element says its data is behind: \(seen)")
        let panel = try await facts("""
            const A = window.MVArchitecture;
            A.ui.selected = A.currentView().nodes.find(n => n.path === path && n.kind === 'file').id; A.renderDetails();
            const text = document.querySelector('#arch-details .arch-dev-panel').textContent;
            A.ui.selected = null; A.renderDetails();
            return JSON.stringify({ text });
            """, ["path": invoice])
        let text = panel["text"] as? String ?? ""
        XCTAssertTrue(text.contains("data updating"), text)
        XCTAssertTrue(text.contains("Lines4 → 10 (+6)") && text.contains("isEmpty"), "the last successful analysis is kept: " + text)
        XCTAssertFalse(text.lowercased().contains("failed"), "no error state of its own")
    }

    /// Module → file → functions, with the numbers before and after, and the way to the line diff. Read-only.
    private func checkDrillDown() async throws {
        let panel = try await facts("""
            const A = window.MVArchitecture;
            const pick = path => { const n = A.currentView().nodes.find(n => n.path === path); A.ui.selected = n.id; A.renderDetails(); };
            const box = () => document.querySelector('#arch-details .arch-dev-panel');
            const folder = A.currentView().nodes.find(n => n.name === 'Billing');
            A.ui.selected = folder.id; A.renderDetails();
            const group = box().textContent;
            pick(path);
            const file = box().textContent;
            const buttons = Array.from(box().querySelectorAll('button')).map(b => b.textContent);
            box().querySelector('button.arch-btn').click();
            A.ui.selected = null; A.renderDetails();
            return JSON.stringify({ group, file, buttons, summary: box().textContent });
            """, ["path": invoice])
        let group = panel["group"] as? String ?? "", file = panel["file"] as? String ?? ""
        XCTAssertTrue(group.contains("Billing") && group.contains("Files in progress") && group.contains("1 modified"), group)
        XCTAssertTrue(file.contains("Lines4 → 10 (+6)"), file)
        XCTAssertTrue(file.contains("Complexity1 → 2 (+1)"), file)
        XCTAssertTrue(file.contains("isEmpty") && file.contains("Added"), file)
        XCTAssertEqual(panel["buttons"] as? [String], ["Open line-by-line diff"], "nothing to edit, revert or approve")
        XCTAssertEqual(lastRequest(), .development(.openDiff(path: invoice)))
        XCTAssertTrue((panel["summary"] as? String ?? "").contains("In progress here1 file"), "\(panel)")
    }

    func testATabWithItsOwnChangeColouringGetsOnlyDimmingAndBadges() async throws {
        session.setOn(true)
        try await xrayWait(1000) { self.session.isReady }
        try write(invoiceText + "extension Invoice { func isEmpty() -> Bool { lines.isEmpty } }\n", to: invoice)
        try await waitForChanges([invoice])
        let change: [String: Any] = [
            "source": ["id": "working", "title": "Uncommitted changes"], "dependencies": [],
            "files": [["path": tax, "additions": 2, "deletions": 0, "changes": [], "findings": []],
                      ["path": invoice, "additions": 1, "deletions": 0, "changes": [], "findings": []]]
        ]
        try await show(change: change)
        _ = try await run("""
            const A = window.MVArchitecture;
            A.currentView().nodes.filter(n => n.kind === 'file').forEach(n => A.ui.expanded.modules.delete(n.id));
            const select = document.getElementById('arch-overlay'); select.value = 'pr'; select.dispatchEvent(new Event('change'));
            A.render();
            await new Promise(r => setTimeout(r, 300)); return 'ok';
            """)
        let marked = try await look(at: invoice), other = try await look(at: tax)
        XCTAssertEqual(marked["wip"] as? Int, 1)
        XCTAssertEqual(marked["dev"] as? String, "", "no status colour of the Development view")
        XCTAssertEqual(marked["badge"] as? String, "WIP")
        XCTAssertEqual(marked["changed"] as? Int, 1, "the comparison keeps its own mark")
        XCTAssertEqual(other["changed"] as? Int, 1, "changed in the comparison")
        XCTAssertEqual(other["dimmed"] as? Int, 1, "and the same as the session baseline: dimmed")
        XCTAssertEqual(other["badge"] as? String, "")
        let legend = marked["legend"] as? String ?? ""
        XCTAssertTrue(legend.contains("Two baselines") && legend.contains("Uncommitted changes") && legend.contains("session baseline"), legend)
    }

    func testAFolderTabNamesTheChangesOutsideItsScope() async throws {
        let folder = ArchitectureStore()
        defer { folder.reset() }
        folder.open(root: root.appendingPathComponent("Sources/Catalog", isDirectory: true), db: nil)
        try await xrayWaitForScan(folder)
        session.setOn(true)
        try await xrayWait(1000) { self.session.isReady }
        try write(invoiceText + "// note\n", to: invoice)
        try await waitForChanges([invoice])

        let payload = await folder.payloadJSON(mode: XRayScope.mode(scope: "Sources/Catalog"))
        let state = await session.stateJSON(scope: "Sources/Catalog", store: folder, project: store)
        let seen = try await facts("""
            const A = window.MVArchitecture;
            window.showArchitecture(JSON.parse(snapshot));
            document.querySelector('[data-arch-view="modules"]').click();
            window.setDevelopmentState(rootPath, JSON.parse(state));
            for (let i = 0; i < 100 && !(A.cy && A.cy.nodes().length); i++) await new Promise(r => setTimeout(r, 50));
            const strip = document.getElementById('arch-dev-strip');
            const facts = { strip: strip.hidden ? '' : strip.textContent, badges: document.querySelectorAll('#arch-dev-badges .arch-dev-badge').length,
                nodes: A.cy.nodes().length, dimmed: A.cy.nodes().filter(n => n.data('devDimmed') === 1).length };
            strip.querySelector('button').click();
            return JSON.stringify(facts);
            """, ["snapshot": payload, "state": state, "rootPath": folder.rootPath ?? ""])
        XCTAssertTrue((seen["strip"] as? String ?? "").contains("1 change outside this scope"), "\(seen)")
        XCTAssertEqual(seen["badges"] as? Int, 0)
        XCTAssertEqual(seen["dimmed"] as? Int, seen["nodes"] as? Int)
        XCTAssertGreaterThan(seen["nodes"] as? Int ?? 0, 0)
        XCTAssertEqual(lastRequest(), .development(.wholeProject))
    }

    func testTheOrganismDrawsTheSessionAsItsComparison() async throws {
        let organism = CodeOrganismStore(host: OrganismTestHost(project: root))
        await organism.build(root: root)?.value
        XCTAssertNil(organism.state.error)
        session.setOn(true)
        try await xrayWait(1000) { self.session.isReady }
        try write(invoiceText + "extension Invoice { func isEmpty() -> Bool { lines.isEmpty } }\n", to: invoice)
        try await waitForChanges([invoice])
        try await xrayWait(2000) { self.session.organismDiff != nil }
        try await show()
        let seen = try await facts("""
            document.querySelector('[data-arch-view="organism"]').click();
            window.setOrganismState(rootPath, JSON.parse(organism));
            await new Promise(r => setTimeout(r, 600));
            const view = document.getElementById('arch-organism');
            const shown = el => !!el && !el.hidden && el.offsetParent !== null;
            return JSON.stringify({
                title: view.querySelector('.organism-diff-title').textContent,
                banner: shown(view.querySelector('.organism-diff-banner')),
                stats: view.querySelector('.organism-diff-pills').textContent,
                exit: shown(view.querySelector('[data-organism-control="exit-diff"]')),
                legend: view.querySelector('.organism-legend').textContent,
                toggle: shown(document.getElementById('arch-dev-on')), restart: shown(document.getElementById('arch-dev-restart')),
                since: document.getElementById('arch-dev-since').textContent,
            });
            """, ["rootPath": store.rootPath ?? "", "organism": try organismStateJSON(organism.state)])
        XCTAssertTrue((seen["title"] as? String ?? "").hasPrefix("Development · Session baseline"), "\(seen)")
        XCTAssertEqual(seen["banner"] as? Bool, true)
        XCTAssertTrue((seen["stats"] as? String ?? "").contains("~1 mod"), "the module of the changed file is modified: \(seen)")
        XCTAssertEqual(seen["exit"] as? Bool, false, "the Development view is left with its own switch")
        XCTAssertEqual(seen["toggle"] as? Bool, true, "the Organism has the switch")
        XCTAssertEqual(seen["restart"] as? Bool, true)
        XCTAssertTrue((seen["since"] as? String ?? "").hasPrefix("Baseline "))
    }
}
