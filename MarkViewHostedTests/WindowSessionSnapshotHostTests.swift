import Foundation
import MarkViewCore
import XCTest
@testable import MarkView

// A window's theme is its id; these are the ids the checks use.
private extension AppTheme {
    static let midnight = AppTheme("midnight")
}


/// A window as the snapshotter sees it.
@MainActor
private final class SnapshotterFakeHost: WindowSessionHost {
    let tabs = TabsController(prompts: NoPrompts())
    let suiteName: String
    let chrome: WindowChrome
    let layout: PanelLayout
    let windowUI: WindowUIState

    init() {
        let name = "snapshotter-" + UUID().uuidString
        let defaults = UserDefaults(suiteName: name)!
        suiteName = name
        chrome = WindowChrome(defaults: defaults)
        layout = PanelLayout(defaults: defaults)
        windowUI = WindowUIState(defaults: defaults)
    }

    deinit { UserDefaults(suiteName: suiteName)?.removePersistentDomain(forName: suiteName) }
    var themeSettings = WindowThemeSettings.fallback
    var windowFolder: URL?
    var terminals: [UUID: URL] = [:]
    /// The calls the manager alone can answer, in order.
    var calls: [String] = []
    /// A folder the person chose while the session was being restored.
    var folderChosenMeanwhile: URL?

    func terminalDirectory(for id: UUID) -> URL? { terminals[id] }
    func openFolder(_ url: URL) -> Task<Bool, Never> {
        calls.append("folder:" + url.lastPathComponent)
        windowFolder = folderChosenMeanwhile ?? url
        return Task { true }
    }
    func openTool(_ tool: ToolID) {
        calls.append("tool:" + tool.rawValue)
        var tab = OpenTab(url: URL(fileURLWithPath: "/tmp/.tool-\(tool)"), content: "", originalContent: "")
        tab.kind = .tool(tool)
        tabs.appendTab(tab)
    }
    func openFile(_ url: URL) {
        calls.append("file:" + url.lastPathComponent)
        tabs.openDocument(url)
    }
    func openGitHubTab(_ item: GitHubItem) {
        calls.append("github:" + item.title)
        var tab = OpenTab(url: URL(fileURLWithPath: "/tmp/" + item.marker), content: "", originalContent: "")
        tab.kind = .github(item)
        tabs.appendTab(tab)
    }
    func restoreArchitectureTab(scope: String) {
        calls.append("architecture:" + scope)
        var tab = OpenTab(url: URL(fileURLWithPath: "/tmp/.xray-" + scope), content: "", originalContent: "")
        tab.kind = .architecture(scope: scope)
        tabs.appendTab(tab)
    }
    func restoreTerminal(in directory: URL) {
        calls.append("terminal:" + directory.lastPathComponent)
        let id = UUID()
        terminals[id] = directory
        var tab = OpenTab(url: directory.appendingPathComponent(".terminal"), content: "", originalContent: "")
        tab.kind = .terminal(id)
        tabs.appendTab(tab)
    }
    func restoreBrowser(_ url: URL) {
        calls.append("browser:" + url.absoluteString)
        var tab = OpenTab(url: url, content: "", originalContent: "")
        tab.kind = .browser(BrowserSession(url: url, dataStore: .nonPersistent(), prompts: NoPrompts()))
        tabs.appendTab(tab)
    }
}

/// The project folder a session is taken from, with a file of each kind.
private struct SnapshotterFiles {
    let root, note, draft, picture, paper, rows: URL

    init(root: URL) {
        self.root = root
        note = root.appendingPathComponent("note.md")
        draft = root.appendingPathComponent("draft.md")
        picture = root.appendingPathComponent("picture.png")
        paper = root.appendingPathComponent("paper.pdf")
        rows = root.appendingPathComponent("rows.csv")
    }
}

/// A window's session taken and put back (`AR-14` step 7): the real `TabsController`, `WindowChrome`, `PanelLayout` and
/// `WindowUIState` of one window are saved through the real session storage and restored into another window. Only what the manager
/// alone can open (a folder, a terminal, a browser, an architecture view, a tool) is played by a fake host that records the calls.
private enum WindowSessionSnapshotterChecks {
    static func check(_ condition: Bool, _ message: String, line: UInt = #line) {
        XCTAssertTrue(condition, message, line: line)
    }

    static func write(_ text: String, to url: URL) { try? text.write(to: url, atomically: true, encoding: .utf8) }

    @MainActor
    static func kindName(_ tab: OpenTab) -> String {
        switch tab.kind {
        case .file, .image, .pdf, .data, .archive: return documentName(tab)
        case .github(let item): return "github:" + item.title
        case .architecture(let scope): return "architecture:" + scope
        case .terminal: return "terminal"
        case .browser(let session): return "browser:" + (session.url?.absoluteString ?? "")
        case .tool(let tool): return "tool:" + tool.rawValue
        default: return "other"
        }
    }

    @MainActor
    private static func documentName(_ tab: OpenTab) -> String {
        let name = tab.url.lastPathComponent
        switch tab.kind {
        case .file: return "file:" + name
        case .image: return "image:" + name
        case .pdf: return "pdf:" + name
        case .data: return "data:" + name
        case .archive: return "archive:" + name
        default: return "other"
        }
    }

    @MainActor
    static func run() async {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("snapshotter-\(UUID().uuidString)")
        try? FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let files = SnapshotterFiles(root: root)
        writeFixtures(files)

        // --- A window with every kind of tab, panels and interface state.
        let source = SnapshotterFakeHost()
        await openDocumentTabs(in: source, files: files)
        openOtherTabs(in: source, root: root)
        guard addUnsavedInsight(to: source, root: root) else { return }
        arrangePanels(of: source)
        guard let (state, loaded) = await snapshotThroughStorage(source, root: root) else { return }

        // --- Another window takes it.
        let target = SnapshotterFakeHost()
        await WindowSessionSnapshotter.restore(loaded, into: target)
        checkRestoredTabs(target, root: root, files: files)
        checkRestoredPanels(target, loaded: loaded, source: source)

        await checkChangedFiles(loaded, files: files)
        await checkWelcomeTab(state)
        await checkChosenFolderWins(loaded, root: root)
        await checkHostileSession(root: root, rows: files.rows)
    }

    private static func writeFixtures(_ files: SnapshotterFiles) {
        write("# Note\n\nsaved\n", to: files.note)
        write("# Draft\n\nfrom disk\n", to: files.draft)
        for url in [files.picture, files.paper, files.rows] { try? Data("x".utf8).write(to: url) }
    }

    @MainActor
    private static func openDocumentTabs(in source: SnapshotterFakeHost, files: SnapshotterFiles) async {
        source.windowFolder = files.root
        source.themeSettings = WindowThemeSettings(theme: .midnight, accents: [.midnight: ThemeColor(0xFF4D9A)])
        await source.tabs.openTextFile(files.note)
        await source.tabs.openTextFile(files.draft)
        source.tabs.updateTabContent("# Draft\n\nunsaved typing\n", documentID: source.tabs.openTabs[1].id)
        source.tabs.scroll.setScrollPosition(321.5, for: source.tabs.openTabs[0].id)
        source.tabs.scroll.setScrollPosition(88, for: source.tabs.openTabs[1].id)
        source.tabs.updateTab(at: 0) { $0.notesView = true }
        source.tabs.openDocument(files.picture)
        source.tabs.openDocument(files.paper)
        source.tabs.openDocument(files.rows)
    }

    @MainActor
    private static func openOtherTabs(in source: SnapshotterFakeHost, root: URL) {
        source.openGitHubTab(.issue(number: 33, repo: "owner/repo", title: "#33"))
        source.restoreArchitectureTab(scope: "src")
        source.openTool(.git)
        source.openTool(.uiStudio)          // saved only when the descriptor says so
        source.restoreTerminal(in: root)
        source.restoreBrowser(URL(string: "https://example.com/page")!)
        var local = OpenTab(url: URL(string: "file:///tmp/local.html")!, content: "", originalContent: "")
        local.kind = .browser(BrowserSession(url: URL(string: "file:///tmp/local.html"), dataStore: .nonPersistent(), prompts: NoPrompts()))
        source.tabs.appendTab(local)        // only http(s) pages are saved
    }

    /// Adds a tab the session must not save and picks the active tab. False when the fixture cannot be made.
    @MainActor
    private static func addUnsavedInsight(to source: SnapshotterFakeHost, root: URL) -> Bool {
        var insight = OpenTab(url: URL(fileURLWithPath: "/tmp/.insight"), content: "", originalContent: "")
        guard let cache = try? InsightCache(workspaceURL: root, sessionId: UUID(), pagePolicy: "") else {
            check(false, "insight cache fixture created"); return false
        }
        insight.kind = .insight(InsightSession(folderURL: root, mdFiles: [], graphRAG: nil, cache: cache))
        source.tabs.appendTab(insight)      // in-memory jobs are not saved
        source.tabs.activeTabIndex = source.tabs.openTabs.firstIndex { kindName($0) == "pdf:paper.pdf" } ?? -1
        return true
    }

    @MainActor
    private static func arrangePanels(of source: SnapshotterFakeHost) {
        source.chrome.showFileTree = true
        source.chrome.showTOC = true
        source.chrome.showCenter = true
        source.chrome.terminalVisible = true
        source.chrome.agentsVisible = true
        source.layout.workspaceArea = .work
        source.layout.workSection = .git
        source.layout.navigatorTab = .feature
        source.layout.leftPanel = "issues"
        source.layout.issuesFeature = "feature-one"
        source.layout.gitSection = .pullRequests
        source.layout.featureStage = .build
        source.layout.welcomeBackdrop = WelcomeBackdrop.all.last!
        source.windowUI.set("Documents", for: Setting.searchPanelMode, publishing: false)
        source.windowUI.set(412.0, for: Setting.uiStudioInspectorWidth, publishing: false)
    }

    /// The snapshot of the window, and what a relaunch reads of it.
    @MainActor
    private static func snapshotThroughStorage(_ source: SnapshotterFakeHost, root: URL) async -> (WorkspaceWindowState, WorkspaceWindowState)? {
        let id = UUID()
        let state = WindowSessionSnapshotter.snapshot(of: source, id: id)
        check(state.id == id && state.folder == root, "the snapshot names the window and its folder")
        check(state.tabs.count == 10, "ten of the thirteen tabs are saved: not the live UI Studio, the local page or the Insight job (\(state.tabs.count))")

        // Through the real storage, as a relaunch does.
        let storageURL = root.appendingPathComponent("windowSessions.json")
        let storage = WindowSessionStorage(url: storageURL)
        let saved = try? await storage.save(WindowSessionArchive(windows: [state]), revision: 1)
        check(saved == .saved, "the session is written")
        guard let loaded = await WindowSessionStorage(url: storageURL).load()?.windows.first else {
            check(false, "the session is read back by a new process"); return nil
        }
        return (state, loaded)
    }
}

/// What a restored window must hold.
private extension WindowSessionSnapshotterChecks {
    @MainActor
    static func checkRestoredTabs(_ target: SnapshotterFakeHost, root: URL, files: SnapshotterFiles) {
        let restored = target.tabs.openTabs.map(kindName)
        let wanted = ["file:note.md", "file:draft.md", "image:picture.png", "pdf:paper.pdf", "data:rows.csv", "github:#33", "architecture:src",
                      "tool:git", "terminal", "browser:https://example.com/page"]
        check(restored == wanted, "the tabs come back in order (\(restored))")
        check(target.windowFolder == root && target.calls.first == "folder:" + root.lastPathComponent, "the folder is opened before the tabs")
        check(target.tabs.activeTabIndex == 3, "the active tab is the one that was active (\(target.tabs.activeTabIndex))")
        checkRestoredDrafts(target, files: files)
        check(target.terminals.values.first == root, "the terminal is opened in its folder")
    }

    @MainActor
    private static func checkRestoredDrafts(_ target: SnapshotterFakeHost, files: SnapshotterFiles) {
        check(target.tabs.openTabs[0].content == "# Note\n\nsaved\n" && !target.tabs.openTabs[0].isModified, "a clean file is read from disk")
        check(target.tabs.openTabs[0].notesView, "the notes view of a tab comes back")
        check(target.tabs.openTabs[1].content == "# Draft\n\nunsaved typing\n" && target.tabs.openTabs[1].isModified, "unsaved typing comes back as a draft")
        check(target.tabs.openTabs[1].originalContent == "# Draft\n\nfrom disk\n", "the draft still knows what the disk holds")
        check(target.tabs.openTabs[1].headings.map(\.text) == ["Draft"], "a restored draft lists its own headings")
        check(target.tabs.scroll.scrollPosition(for: target.tabs.openTabs[0].id) == 321.5
              && target.tabs.scroll.scrollPosition(for: target.tabs.openTabs[1].id) == 88, "scroll positions come back")
        check((try? String(contentsOf: files.draft)) == "# Draft\n\nfrom disk\n", "restoring a draft does not write the file")
    }

    @MainActor
    private static func checkRestoredSections(_ target: SnapshotterFakeHost) {
        check(target.layout.workspaceArea == .work && target.layout.leftPanel == "issues" && target.layout.issuesFeature == "feature-one"
              && target.layout.gitSection == .pullRequests && target.layout.featureStage == .build && target.layout.navigatorTab == .feature,
              "the tab each panel shows comes back")
        check(target.layout.workSection == .git, "the Work section comes back")
    }

    /// The panels and what the window shows of itself.
    @MainActor
    static func checkRestoredPanels(_ target: SnapshotterFakeHost, loaded: WorkspaceWindowState, source: SnapshotterFakeHost) {
        // The panels and what the window shows of itself.
        check(target.chrome.showFileTree && target.chrome.showTOC && target.chrome.showCenter && target.chrome.terminalVisible && target.chrome.agentsVisible,
              "the panels come back")
        checkRestoredSections(target)
        check(target.layout.welcomeBackdrop == WelcomeBackdrop.all.last!, "the window's welcome backdrop comes back")
        check(target.windowUI.value(Setting.searchPanelMode) == "Documents" && target.windowUI.value(Setting.uiStudioInspectorWidth) == 412,
              "the interface state of the window comes back")
        check(loaded.theme == source.themeSettings, "the theme settings of the window are in the session")
    }

    /// A session whose files changed while the app was closed.
    @MainActor
    static func checkChangedFiles(_ loaded: WorkspaceWindowState, files: SnapshotterFiles) async {
        try? FileManager.default.removeItem(at: files.note)         // clean file removed: nothing to show
        try? FileManager.default.removeItem(at: files.draft)        // modified file removed: the typing must survive
        try? FileManager.default.removeItem(at: files.picture)
        let afterwards = SnapshotterFakeHost()
        await WindowSessionSnapshotter.restore(loaded, into: afterwards)
        let names = afterwards.tabs.openTabs.map(kindName)
        check(!names.contains("file:note.md") && !names.contains("image:picture.png"), "files that are gone are not reopened (\(names))")
        check(names.contains("file:draft.md"), "a removed file keeps the unsaved text the person typed")
        if let index = names.firstIndex(of: "file:draft.md") {
            check(afterwards.tabs.openTabs[index].content == "# Draft\n\nunsaved typing\n" && afterwards.tabs.openTabs[index].isModified,
                  "the kept draft is modified and holds the typing")
        }
        check(afterwards.tabs.openTabs[afterwards.tabs.activeTabIndex].kind.isPDFTab, "the active tab is found again after others dropped out")
    }

    /// The Welcome tab is a choice too.
    @MainActor
    static func checkWelcomeTab(_ state: WorkspaceWindowState) async {
        var welcome = state
        welcome.activeTabIndex = -1
        let atWelcome = SnapshotterFakeHost()
        await WindowSessionSnapshotter.restore(welcome, into: atWelcome)
        check(atWelcome.tabs.activeTabIndex == -1 && !atWelcome.tabs.openTabs.isEmpty, "a window that showed the Welcome tab shows it again")
    }

    /// A folder chosen while the old session loads wins: nothing of the old session opens.
    @MainActor
    static func checkChosenFolderWins(_ loaded: WorkspaceWindowState, root: URL) async {
        let busy = SnapshotterFakeHost()
        busy.folderChosenMeanwhile = root.appendingPathComponent("elsewhere")
        await WindowSessionSnapshotter.restore(loaded, into: busy)
        check(busy.tabs.openTabs.isEmpty && busy.calls == ["folder:" + root.lastPathComponent], "a folder chosen meanwhile wins over the old session")
    }

    /// What a session must not do.
    @MainActor
    static func checkHostileSession(root: URL, rows: URL) async {
        var hostile = WorkspaceWindowState(id: UUID(), folder: URL(string: "https://example.com/not-a-folder"))
        hostile.tabs = [.file(url: URL(string: "https://example.com/a.md")!, draft: nil, notes: false, scroll: 0),
                        .file(url: rows, draft: nil, notes: false, scroll: .infinity),
                        .browser(URL(string: "file:///etc/passwd")!), .terminal(root.appendingPathComponent("missing-folder")),
                        .tool(.uiStudio)]
        hostile.activeTabIndex = 99
        let careful = SnapshotterFakeHost()
        await WindowSessionSnapshotter.restore(hostile, into: careful)
        check(careful.calls.isEmpty, "a web address is no folder, a non-file tab, a local page, a missing folder and a tool that is not restorable open nothing (\(careful.calls))")
        check(careful.tabs.openTabs.count == 1 && careful.tabs.scroll.scrollPosition(for: careful.tabs.openTabs[0].id) == 0,
              "a scroll position that is not a number becomes the top of the file")
        check(careful.tabs.activeTabIndex == 0, "an active tab index past the end falls back to the first tab")
    }
}

extension TabKind {
    var isPDFTab: Bool { if case .pdf = self { return true }; return false }
}

extension EditorHostTests {
    @MainActor func testWindowSessionSnapshotAndRestore() async { await WindowSessionSnapshotterChecks.run() }

    /// A restore whose folder setup stops, because the window closes or another folder is chosen while the folder still loads,
    /// ends at once, opens none of the old tabs and lets a closed window go (BUG-139).
    @MainActor func testARestoreEndsWhenItsFolderSetupStops() async throws {
        let base = FileManager.default.temporaryDirectory.appendingPathComponent("markview-restore-" + UUID().uuidString)
        let folder = base.appendingPathComponent("project")
        let other = base.appendingPathComponent("other")
        for url in [folder, other] { try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true) }
        defer { try? FileManager.default.removeItem(at: base) }
        let note = folder.appendingPathComponent("note.md")
        try Data("# Note\n".utf8).write(to: note)
        var state = WorkspaceWindowState(id: UUID(), folder: folder)
        state.tabs = [.file(url: note, draft: nil, notes: false, scroll: 0)]

        for closes in [true, false] {
            let stop = closes ? "the window closes" : "another folder is chosen"
            weak var released: WorkspaceManager?
            do {
                let workspace = WorkspaceManager(prompts: QAPlayerPrompts(), recentFilesURL: base.appendingPathComponent("recent.json"))
                released = workspace
                let restore = Task { await WindowSessionSnapshotter.restore(state, into: workspace) }
                // The setup waits 100 ms before it reads the folder: the stop comes in that time.
                try await Task.sleep(nanoseconds: 20_000_000)
                let chosen = closes ? nil : workspace.openFolder(other)
                if closes { workspace.windowWillClose() }
                let ended = await RestoreEnd.within(3, restore)
                XCTAssertTrue(ended, "the restore ends when \(stop)")
                if let chosen {
                    let opened = await chosen.value
                    XCTAssertTrue(opened && workspace.windowFolder?.lastPathComponent == "other", "the folder chosen meanwhile opens")
                    workspace.windowWillClose()
                }
                XCTAssertTrue(workspace.tabs.openTabs.isEmpty, "no tab of the old session opens when \(stop)")
            }
            for _ in 0..<300 where released != nil { try await Task.sleep(nanoseconds: 10_000_000) }
            XCTAssertNil(released, "nothing of the restore keeps the window once \(stop) and it closed")
        }
    }
}

/// Whether a restore ends in time; a restore that never ends leaves only this check's waiting task behind.
@MainActor
private final class RestoreEnd {
    private var ended = false

    static func within(_ seconds: Int, _ restore: Task<Void, Never>) async -> Bool {
        let end = RestoreEnd()
        Task { await restore.value; end.ended = true }
        for _ in 0..<(seconds * 100) where !end.ended { try? await Task.sleep(nanoseconds: 10_000_000) }
        return end.ended
    }
}
