import AppKit
import Foundation
import MarkViewCore
import WebKit
import XCTest
@testable import MarkView

/// One Development session for every X-Ray tab of a project, in a real window on a real git repository: the project's
/// tab, folder tabs (one opened after files were removed), the tab of a change, and the Organism. The switch and
/// "Start over" are pressed in the page; the tabs are opened the way the app opens them.
@MainActor
final class DevelopmentTabsHostTests: XCTestCase {
    private var stand: DevelopmentWindowStand!
    private let invoice = DevelopmentPageStand.invoice
    private let tax = DevelopmentPageStand.tax
    private let product = DevelopmentPageStand.product

    override func setUp() async throws {
        var files = DevelopmentPageStand.shop
        files[".gitignore"] = ".dde/\n"
        stand = try await DevelopmentWindowStand(files: files) { root in
            await developmentGitInit(root)
            // A branch whose only change is the product: the change the "#pr" tab will show.
            await developmentGit(["checkout", "-q", "-b", "feature"], in: root)
            try "struct Product {\n    let name: String\n    func label() -> String { name.uppercased() }\n}\n"
                .write(to: root.appendingPathComponent(DevelopmentPageStand.product), atomically: true, encoding: .utf8)
            await developmentGit(["commit", "-q", "-am", "Feature"], in: root)
            await developmentGit(["checkout", "-q", "main"], in: root)
        }
    }

    override func tearDown() async throws { await stand.close() }

    /// What the tab on screen shows of the session.
    private static let facts = """
        const A = window.MVArchitecture;
        if (!A || !A.ui.payload || !A.development) return JSON.stringify({ drawn: false });
        const s = A.development.state(), view = A.cy && A.ui.view !== 'organism' ? A.currentView() : null;
        const named = id => { const n = view && view.nodes.find(n => n.id === id); return n ? (n.path || n.name) : id; };
        const shown = el => !!el && !el.hidden && el.offsetParent !== null;
        return JSON.stringify({
            drawn: !!view && A.cy.nodes().length > 0, root: A.ui.payload.root || '', change: !!A.ui.prTab, view: A.ui.view,
            checked: document.getElementById('arch-dev-on').checked, toggle: shown(document.getElementById('arch-dev-on').parentElement),
            startedAt: s ? s.startedAt : null, ready: !!(s && s.ready), inScope: s && s.counts ? s.counts.inScope : null,
            project: s && s.counts ? s.counts.project : null,
            since: document.getElementById('arch-dev-since').textContent,
            strip: document.getElementById('arch-dev-strip').hidden ? '' : document.getElementById('arch-dev-strip').textContent,
            badges: Array.from(document.querySelectorAll('#arch-dev-badges .arch-dev-badge'))
                .map(b => named(b.dataset.node) + ' = ' + b.querySelector('b').textContent).sort(),
            ghosts: view ? view.nodes.filter(n => n.devGhost && n.kind === 'file').map(n => n.path).sort() : [],
            dimmed: view ? A.cy.nodes().filter(n => n.data('devDimmed') === 1).length : 0,
        });
        """

    /// Draws the Structure view with every folder open, then waits until the tab shows what `holds` asks for.
    private func tab(_ what: String, file: StaticString = #filePath, line: UInt = #line,
                     until holds: ([String: Any]) -> Bool) async throws -> [String: Any] {
        var seen: [String: Any] = [:]
        for _ in 0..<300 {
            _ = await stand.page(DevelopmentWindowStand.structure)
            if let text = await stand.page(Self.facts), let read = try? JSONSerialization.jsonObject(with: Data(text.utf8)) as? [String: Any] {
                seen = read
                if seen["drawn"] as? Bool == true, holds(seen) { return seen }
            }
            try await Task.sleep(nanoseconds: 100_000_000)
        }
        XCTFail("\(what): \(seen)", file: file, line: line)
        return seen
    }

    private func root(_ seen: [String: Any], endsWith suffix: String) -> Bool { (seen["root"] as? String ?? "").hasSuffix(suffix) }
    private func badges(_ seen: [String: Any]) -> [String] { seen["badges"] as? [String] ?? [] }
    private func press(_ id: String) async { _ = await stand.page("document.getElementById('\(id)').click(); return 'ok';") }

    private func showProject() { stand.workspace.codeXRay.openArchitecture() }
    private func showFolder(_ scope: String) { stand.workspace.codeXRay.openXRayTab(scope: scope) }
    private func rescanProject() async throws {
        let store = stand.workspace.codeXRay.architecture
        try await xrayWaitForScan(store)
        store.scan(root: stand.root, db: stand.workspace.project.database)
        try await Task.sleep(nanoseconds: 50_000_000)
        try await xrayWaitForScan(store)
    }

    func testEveryTabOfTheProjectShowsOneSessionAndTheNoticeOfAChangeTabLeadsToTheWholeProject() async throws {
        let session = stand.session
        var seen = try await tab("the project's tab, off") { self.root($0, endsWith: "/shop") }
        XCTAssertEqual(seen["checked"] as? Bool, false)

        // A second tab of the project: the X-Ray of one folder. Its switch turns the project's session on.
        showFolder("Sources/Billing")
        seen = try await tab("the folder's tab, off") { self.root($0, endsWith: "/Sources/Billing") }
        XCTAssertEqual(seen["checked"] as? Bool, false)
        await press("arch-dev-on")
        seen = try await tab("the folder's tab, on") { $0["ready"] as? Bool == true }
        XCTAssertTrue(session.isOn)
        let started = try XCTUnwrap(session.startedAt).timeIntervalSince1970
        XCTAssertEqual(seen["checked"] as? Bool, true)
        XCTAssertEqual(seen["startedAt"] as? Double ?? 0, started, accuracy: 0.001)
        let since = try XCTUnwrap(seen["since"] as? String)
        XCTAssertTrue(since.hasPrefix("Baseline "), since)

        // The project's tab is on too, with the same start time; so is its Organism.
        showProject()
        seen = try await tab("the project's tab, on") { self.root($0, endsWith: "/shop") && $0["ready"] as? Bool == true }
        XCTAssertEqual(seen["checked"] as? Bool, true)
        XCTAssertEqual(seen["startedAt"] as? Double ?? 0, started, accuracy: 0.001)
        XCTAssertEqual(seen["since"] as? String, since)
        _ = await stand.page("document.querySelector('[data-arch-view=\"organism\"]').click(); return 'ok';")
        let organism = try await stand.waitFor("organism on \(since)", """
            const A = window.MVArchitecture, on = document.getElementById('arch-dev-on');
            const shown = !!on.parentElement && on.parentElement.offsetParent !== null;
            return A.ui.view + (shown && on.checked ? ' on ' : ' off ') + document.getElementById('arch-dev-since').textContent;
            """)
        XCTAssertEqual(organism, "organism on \(since)", "the Organism shows the same switch, on, with the same baseline")

        // Files change and one is removed: every tab marks them.
        try stand.write("struct Tax {\n    func rate(_ c: String) -> Double { 0.25 }\n}\n", to: tax)
        // Removed with git: the X-Ray lists the files of a repository through git, so a file leaves it with the index.
        await developmentGit(["rm", "-q", invoice], in: stand.root)
        seen = try await tab("the project's tab marks both") {
            self.badges($0).contains(self.tax + " = WIP · Modified") && self.badges($0).contains(self.invoice + " = WIP · Removed")
        }
        XCTAssertEqual(seen["inScope"] as? Int, 2)
        showFolder("Sources/Billing")
        seen = try await tab("the folder's tab marks both") {
            self.root($0, endsWith: "/Sources/Billing") && self.badges($0).contains("Tax.swift = WIP · Modified")
        }
        // Removed in place while the folder's X-Ray still draws the file, a ghost once it was scanned again.
        XCTAssertTrue(badges(seen).contains { $0.hasPrefix("Invoice.swift = ") && $0.hasSuffix("Removed") }, "\(seen)")
        XCTAssertEqual(seen["startedAt"] as? Double ?? 0, started, accuracy: 0.001)

        // The X-Ray is scanned again and no longer has the removed file. A tab opened only now starts with the
        // project's state: the same start time, the mark, and the removed file as a ghost.
        try await rescanProject()
        showFolder("Sources")
        // Waits for the mark on the file itself: while its folder is still closed the folder carries a plain "WIP".
        seen = try await tab("a tab opened later") {
            self.root($0, endsWith: "/shop/Sources") && $0["ready"] as? Bool == true
                && self.badges($0).contains("Billing/Tax.swift = WIP · Modified")
        }
        XCTAssertEqual(seen["checked"] as? Bool, true)
        XCTAssertEqual(seen["startedAt"] as? Double ?? 0, started, accuracy: 0.001)
        XCTAssertTrue((seen["since"] as? String ?? "").hasPrefix(since), "the same baseline time: \(seen)")
        XCTAssertEqual(seen["ghosts"] as? [String], ["Billing/Invoice.swift"], "removed before this tab was opened: \(seen)")
        XCTAssertTrue(badges(seen).contains("Billing/Tax.swift = WIP · Modified"), "\(seen)")
        XCTAssertTrue(badges(seen).contains("Billing/Invoice.swift = Removed"), "\(seen)")
        XCTAssertEqual(seen["inScope"] as? Int, 2)

        // The tab of a change that touches neither file: it names the changes outside its scope.
        stand.workspace.codeXRay.compareBranch("feature", reverse: true)
        seen = try await tab("the change's tab") { $0["change"] as? Bool == true && $0["ready"] as? Bool == true }
        let files = Set(stand.workspace.codeXRay.architecture.review.prOverlay?.files.map(\.path) ?? [])
        XCTAssertEqual(files, [product], "the change shown is the product alone")
        XCTAssertEqual(seen["checked"] as? Bool, true)
        XCTAssertEqual(seen["startedAt"] as? Double ?? 0, started, accuracy: 0.001)
        XCTAssertTrue((seen["strip"] as? String ?? "").contains("2 changes outside this scope"), "\(seen)")
        XCTAssertEqual(badges(seen), [], "nothing in the change differs from the session baseline")
        XCTAssertGreaterThan(seen["dimmed"] as? Int ?? 0, 0, "and all of it is dimmed")

        // Its switch leads to the project's own tab, where both are marked.
        _ = await stand.page("document.querySelector('#arch-dev-strip button').click(); return 'ok';")
        seen = try await tab("the whole project after the notice's switch") {
            $0["change"] as? Bool == false && self.root($0, endsWith: "/shop") && self.badges($0).contains(self.tax + " = WIP · Modified")
        }
        XCTAssertTrue(String(describing: stand.workspace.tabs.activeTab?.kind).contains("architecture(scope: \"\")"), String(describing: stand.workspace.tabs.activeTab?.kind))
        XCTAssertEqual(seen["ghosts"] as? [String], [invoice])
        XCTAssertTrue(badges(seen).contains(invoice + " = Removed"), "\(seen)")
        XCTAssertEqual(seen["strip"] as? String, "", "the notice is gone: the changes are in this scope")

        // Start over in this tab: every tab is cleared and shows the new start time.
        await press("arch-dev-restart")
        try await xrayWait(1000) { (session.startedAt?.timeIntervalSince1970 ?? started) > started && session.isReady }
        let restarted = try XCTUnwrap(session.startedAt).timeIntervalSince1970
        XCTAssertGreaterThan(restarted, started)
        for (scope, suffix) in [("", "/shop"), ("Sources/Billing", "/Sources/Billing"), ("Sources", "/shop/Sources")] {
            if scope.isEmpty { showProject() } else { showFolder(scope) }
            seen = try await tab("\(suffix) after Start over") {
                self.root($0, endsWith: suffix) && $0["ready"] as? Bool == true && ($0["startedAt"] as? Double ?? 0) > started
            }
            XCTAssertEqual(seen["startedAt"] as? Double ?? 0, restarted, accuracy: 0.001, "\(suffix)")
            XCTAssertEqual(badges(seen), [], "\(suffix): \(seen)")
            XCTAssertEqual(seen["ghosts"] as? [String], [], "\(suffix)")
            XCTAssertEqual(seen["project"] as? Int, 0)
            XCTAssertTrue((seen["strip"] as? String ?? "").contains("No development in progress"), "\(seen)")
        }

        // Off in the last tab: off in the others.
        await press("arch-dev-on")
        seen = try await tab("the last tab, off") { $0["checked"] as? Bool == false }
        XCTAssertFalse(session.isOn)
        showProject()
        seen = try await tab("the project's tab, off again") { self.root($0, endsWith: "/shop") && $0["checked"] as? Bool == false }
        XCTAssertNil(seen["startedAt"] as? Double)
        showFolder("Sources/Billing")
        seen = try await tab("the folder's tab, off again") { self.root($0, endsWith: "/Sources/Billing") && $0["checked"] as? Bool == false }
        XCTAssertEqual(seen["badges"] as? [String], [])
    }
}
