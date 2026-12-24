import AppKit
import Foundation
import MarkViewCore
import WebKit
import XCTest
@testable import MarkView

/// A clock a test moves: a wait ends when the time has been moved past it.
final class DevelopmentTestClock: @unchecked Sendable {
    private let lock = NSLock()
    private var date: Date
    private var waiters: [(deadline: Date, done: CheckedContinuation<Void, Never>)] = []

    init(_ start: Date = Date()) { date = start }

    var now: Date { lock.withLock { date } }
    var clock: DevelopmentClock { DevelopmentClock(now: { self.now }, sleep: { await self.sleep($0) }) }

    func advance(by seconds: TimeInterval) {
        let due: [CheckedContinuation<Void, Never>] = lock.withLock {
            date += seconds
            let ended = waiters.filter { $0.deadline <= date }.map(\.done)
            waiters.removeAll { $0.deadline <= date }
            return ended
        }
        due.forEach { $0.resume() }
    }

    private func sleep(_ seconds: TimeInterval) async {
        await withCheckedContinuation { done in
            lock.withLock { waiters.append((date.addingTimeInterval(seconds), done)) }
        }
    }
}

/// Runs git in `folder` through the app's own way of starting a child, and gives back what it printed.
@discardableResult
func developmentGit(_ arguments: [String], in folder: URL, file: StaticString = #filePath, line: UInt = #line) async -> String {
    let result = await Subprocess.run(SubprocessSpec(
        executable: "/usr/bin/env", arguments: ["git", "-C", folder.path] + arguments, timeout: 20, maxOutputBytes: 1 << 20))
    XCTAssertTrue(result.succeeded, "git \(arguments.joined(separator: " ")): \(result.stderr)", file: file, line: line)
    return result.stdout.trimmingCharacters(in: .whitespacesAndNewlines)
}

/// A new git repository in `folder` with everything in it committed on the branch `main`.
func developmentGitInit(_ folder: URL) async {
    await developmentGit(["init", "-q", "-b", "main"], in: folder)
    await developmentGit(["config", "user.name", "Test User"], in: folder)
    await developmentGit(["config", "user.email", "test@example.com"], in: folder)
    await developmentGit(["config", "commit.gpgsign", "false"], in: folder)
    await developmentGit(["add", "."], in: folder)
    await developmentGit(["commit", "-q", "-m", "Base"], in: folder)
}

/// The shipping X-Ray page with a real project under the home folder, its real X-Ray and a real Development
/// session: the files change on disk, the session notices by itself, and the page is sent what the app sends it.
@MainActor
final class DevelopmentPageStand {
    let root: URL
    let store = ArchitectureStore()
    let session: DevelopmentSession
    let page: CodeArchitecturePage
    private let restoreSettings: () -> Void

    static let invoice = "Sources/Billing/Invoice.swift"
    static let tax = "Sources/Billing/Tax.swift"
    static let product = "Sources/Catalog/Product.swift"
    static let invoiceText = "struct Invoice {\n    var lines: [Double] = []\n    func total() -> Double { lines.reduce(0, +) }\n}\n"
    /// A small shop: two modules of Swift files and a document.
    static let shop: [String: String] = [
        invoice: invoiceText,
        tax: "struct Tax {\n    func rate(_ c: String) -> Double {\n        if c == \"DE\" { return 0.19 }\n        return 0.2\n    }\n}\n",
        product: "struct Product {\n    let name: String\n    func label() -> String { name }\n}\n",
        "README.md": "# Shop\n"
    ]

    /// Writes `files` into a new folder under the home folder (file events of the temporary folder are not
    /// delivered), scans it and loads the page.
    /// `git` makes the folder a repository with the files committed; `organismInUse: false` is a window whose
    /// Organism has not been analysed.
    init(files: [String: String] = DevelopmentPageStand.shop, git: Bool = false, organismInUse: Bool = true,
         clock: DevelopmentClock = .system) async throws {
        root = FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent(".markview-development-page-" + UUID().uuidString, isDirectory: true)
        restoreSettings = xrayQuietSettings()
        session = DevelopmentSession(project: DevelopmentProject(root: root), drawnPaths: { [store] in
            Set(store.snapshot?.views.flatMap { $0.nodes.compactMap(\.path) } ?? [])
        }, organismCoverage: { organismInUse ? false : nil }, clock: clock)
        page = try CodeArchitecturePage()
        for (path, text) in files { try write(text, to: path) }
        if git { await developmentGitInit(root) }
        store.open(root: root, db: nil)
        try await xrayWaitForScan(store)
        try await xrayWait(2000) { self.page.loaded.done }
        XCTAssertTrue(page.loaded.done, "the shipping editor loaded")
        let theme = ThemeLibrary.load(builtInFolder: ThemeCatalog.bundledFolder, userFolder: nil).resolve(.classicDark, systemIsDark: true).definition
        _ = try await run("window.setTheme('classic-dark', null, \(theme.webPayload)); return 'ok';")
        _ = try await run(Self.panelReader)
    }

    /// Reads the Development part of the details panel for the tests.
    private static let panelReader = """
        window.developmentPanelFacts = function() {
            const box = document.querySelector('#arch-details .arch-dev-panel');
            if (!box) return { shown: false };
            const rows = {};
            box.querySelectorAll('.arch-row').forEach(r => { rows[r.children[0].textContent] = r.children[1].textContent; });
            return {
                shown: true, text: box.innerText, rows,
                heading: box.querySelector('h4') ? box.querySelector('h4').textContent : '',
                files: Array.from(box.querySelectorAll('.arch-dev-file')).map(b => b.textContent),
                functions: Array.from(box.querySelectorAll('.arch-dev-table tr')).slice(1)
                    .map(tr => Array.from(tr.children).map(td => td.textContent.trim())),
            };
        };
        return 'ok';
        """

    func close() {
        page.close()
        session.reset()
        store.reset()
        restoreSettings()
        try? FileManager.default.removeItem(at: root)
    }

    /// What the app sends the page of the project's X-Ray tab.
    func stateJSON() async -> String { await session.stateJSON(scope: "", store: store, project: store) }

    /// Sends the session's state again, as the app does when the session's revision rises.
    func push() async throws {
        let state = await stateJSON()
        _ = try await run("""
            window.setDevelopmentState(rootPath, JSON.parse(state));
            await new Promise(r => setTimeout(r, 400));
            return 'ok';
            """, ["state": state, "rootPath": store.rootPath ?? ""])
    }

    /// Scans the project again, as the X-Ray does after files were added or removed.
    func rescan() async throws {
        store.scan(root: root, db: nil)
        try await Task.sleep(nanoseconds: 50_000_000)
        try await xrayWaitForScan(store)
    }

    /// Opens the Organism view on `organism` and gives back what it shows: its chips, legend and comparison banner.
    func lookAtOrganism(_ organism: CodeOrganismStore) async throws -> [String: Any] {
        try await facts("""
            const A = window.MVArchitecture;
            if (A.ui.view !== 'organism') document.querySelector('[data-arch-view="organism"]').click();
            window.setOrganismState(rootPath, JSON.parse(organism));
            const view = document.getElementById('arch-organism');
            const shown = el => !!el && !el.hidden && el.offsetParent !== null;
            const read = () => Array.from(view.querySelectorAll('.organism-label')).filter(shown)
                .map(c => ({ text: c.textContent, cls: c.className, title: c.title }));
            // The camera flies to the model: the chips are read once they have stood still for a second.
            let chips = [], still = 0;
            for (let i = 0; i < 40 && still < 4; i++) {
                await new Promise(r => setTimeout(r, 250));
                const next = read();
                still = JSON.stringify(next) === JSON.stringify(chips) ? still + 1 : 0;
                chips = next;
            }
            return JSON.stringify({
                chips,
                title: view.querySelector('.organism-diff-title').textContent,
                banner: shown(view.querySelector('.organism-diff-banner')),
                stats: view.querySelector('.organism-diff-pills').textContent,
                exit: shown(view.querySelector('[data-organism-control="exit-diff"]')),
                legend: view.querySelector('.organism-legend').textContent,
                toggle: shown(document.getElementById('arch-dev-on')), restart: shown(document.getElementById('arch-dev-restart')),
                since: document.getElementById('arch-dev-since').textContent,
            });
            """, ["rootPath": store.rootPath ?? "", "organism": try organismStateJSON(organism.state)])
    }

    func switchOn() async throws {
        session.setOn(true)
        try await xrayWait(1000) { self.session.isReady }
        XCTAssertTrue(session.isReady, "the baseline is taken")
    }

    func write(_ text: String, to path: String) throws {
        let url = root.appendingPathComponent(path)
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try text.write(to: url, atomically: true, encoding: .utf8)
    }

    func run(_ script: String, _ arguments: [String: Any] = [:]) async throws -> String {
        try await organismScriptResult(page.web, script, arguments: arguments, missing: "no result")
    }

    /// Runs `script`, which returns an object, and gives it back.
    func facts(_ script: String, _ arguments: [String: Any] = [:]) async throws -> [String: Any] {
        let text = try await run(script, arguments)
        return try XCTUnwrap(JSONSerialization.jsonObject(with: Data(text.utf8)) as? [String: Any], text)
    }

    /// Sends the X-Ray and the session's state as the app does, then opens every folder of the Structure view.
    func show(change: [String: Any]? = nil) async throws {
        let payload = await store.payloadJSON(mode: nil)
        let state = await stateJSON()
        let result = try await run("""
            const A = window.MVArchitecture;
            const xray = JSON.parse(snapshot);
            if (change) xray.pr = change;
            window.showArchitecture(xray);
            if (A.ui.view !== 'modules') document.querySelector('[data-arch-view="modules"]').click();
            window.setDevelopmentState(rootPath, JSON.parse(state));
            for (let i = 0; i < 100 && !(A.cy && A.cy.nodes().length); i++) await new Promise(r => setTimeout(r, 50));
            A.currentView().nodes.forEach(n => A.ui.expanded.modules.add(n.id));
            A.render();
            await new Promise(r => setTimeout(r, 400));
            return A.cy ? 'ok' : 'no graph';
            """, ["snapshot": payload, "state": state, "rootPath": store.rootPath ?? "", "change": change ?? NSNull()])
        XCTAssertEqual(result, "ok")
    }

    /// What the page shows of `path` and of the view as a whole.
    func look(at path: String) async throws -> [String: Any] {
        try await facts("""
            const A = window.MVArchitecture;
            const model = A.currentView().nodes.find(n => n.path === path && !n.symbol && (n.kind === 'file' || n.kind === 'doc'));
            const node = model ? A.cy.getElementById(model.id) : null;
            const badge = model ? document.querySelector('#arch-dev-badges [data-node="' + CSS.escape(model.id) + '"]') : null;
            const parent = node && node.length ? node.parent() : null;
            const parentBadge = parent && parent.length ? document.querySelector('#arch-dev-badges [data-node="' + CSS.escape(parent.id()) + '"]') : null;
            const drawn = !!(node && node.length);
            return JSON.stringify({
                drawn, wip: drawn ? node.data('wip') : null, dev: drawn ? node.data('dev') : null,
                dimmed: drawn ? node.data('devDimmed') : null, label: drawn ? node.data('label') : '',
                opacity: drawn ? Number(node.style('opacity')) : null,
                badge: badge ? badge.querySelector('b').textContent : '', badgeActive: !!badge && badge.classList.contains('is-active'),
                behind: !!badge && !badge.querySelector('u').hidden, changed: drawn ? node.data('changed') : null,
                parentWip: parent && parent.length ? parent.data('wip') : null, parentBadge: parentBadge ? parentBadge.querySelector('b').textContent : '',
                parentActive: !!parentBadge && parentBadge.classList.contains('is-active'),
                badges: document.querySelectorAll('#arch-dev-badges .arch-dev-badge').length,
                strip: document.getElementById('arch-dev-strip').hidden ? '' : document.getElementById('arch-dev-strip').textContent,
                since: document.getElementById('arch-dev-since').hidden ? '' : document.getElementById('arch-dev-since').textContent,
                restart: !document.getElementById('arch-dev-restart').hidden,
                checked: document.getElementById('arch-dev-on').checked,
                legend: document.getElementById('arch-legend').textContent,
                dimmedNodes: A.cy.nodes().filter(n => n.data('devDimmed') === 1).length, nodes: A.cy.nodes().length,
            });
            """, ["path": path])
    }

    /// Selects the element of the file or folder at `path` (nothing for nil) and gives back what the Development part
    /// of the details panel says: its text, its rows by label, the files it lists and its table of functions.
    func panel(selecting path: String?, kinds: [String] = ["file", "doc"]) async throws -> [String: Any] {
        try await facts("""
            const A = window.MVArchitecture;
            const model = path === null ? null : A.currentView().nodes.find(n => n.path === path && !n.symbol && kinds.includes(n.kind));
            if (path !== null && !model) return JSON.stringify({ missing: true });
            A.ui.developmentFile = null;
            A.ui.selected = model ? model.id : null;
            A.renderDetails();
            return JSON.stringify(window.developmentPanelFacts());
            """, ["path": path ?? NSNull(), "kinds": kinds])
    }

    /// Presses the file `name` in the panel's list of files in progress and gives back the panel.
    func panel(openingFile name: String) async throws -> [String: Any] {
        try await facts("""
            const row = Array.from(document.querySelectorAll('#arch-details .arch-dev-panel .arch-dev-file')).find(b => b.textContent.includes(name));
            if (!row) return JSON.stringify({ missing: true });
            row.click();
            return JSON.stringify(window.developmentPanelFacts());
            """, ["name": name])
    }

    /// The last thing the Development view asked the app for, as the app's parser reads it.
    func lastRequest() -> XRayCommand? {
        let asked = page.bridge.messages.compactMap { $0["payload"] as? [String: Any] }
            .last { ($0["action"] as? String ?? "").hasPrefix("development") }
        return asked.flatMap { XRayCommand.parse($0["action"] as? String ?? "", payload: $0) }
    }

    /// Waits for the session's own watcher to report exactly these differing files and, while the view is on (the
    /// files are measured only then), for their analysis. Nothing in a test tells the session that a file changed.
    func waitForChanges(_ paths: Set<String>) async throws {
        try await xrayWait(2000) {
            Set(self.session.changes.map(\.path)) == paths
                && (!self.session.isOn || self.session.ledger.pending(self.session.changes.map(DevelopmentSession.fileChange)).isEmpty)
        }
        XCTAssertEqual(Set(session.changes.map(\.path)), paths)
    }
}
