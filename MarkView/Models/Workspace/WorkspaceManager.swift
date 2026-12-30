import SwiftUI
import Combine
import os
#if canImport(MarkViewCore)
import MarkViewCore
#endif

enum WorkspaceAITool: String {
    case architecture
    case dataflow
    case pipeline
    case deployment
    case sequence
    case er
    case critic
    case audit
    case codemap

    var opensGraphCreator: Bool {
        switch self {
        case .architecture, .dataflow, .pipeline, .deployment, .sequence, .er:
            return true
        case .critic, .audit, .codemap:
            return false
        }
    }
}

/// The observable face of one window. The window is made of parts (tabs, panels, project, terminals, browser, X-Ray, feature flow, ...)
/// built in one place, `WindowComposition` (`AR-17`); this class holds them for the views that observe it, conforms to the narrow host
/// protocols the parts ask of their window, and carries the window's own commands: open or close a folder, open a file in its ways,
/// remove the folder's metadata.
@MainActor
class WorkspaceManager: ObservableObject, Sendable, FeatureFlowTabs, WindowSessionWindow, ToolTabsWindow {
    /// How this window and its parts ask the person a question or tell them something (`AR-22`): given by the app when the window is made.
    let prompts: any UserPrompts
    /// The parts of this window. The one late binding of the window: each part is given this object through its own narrow protocol.
    private let recentFilesURL: URL?
    private(set) lazy var composition = WindowComposition(host: self, prompts: prompts, recentFilesURL: recentFilesURL)

    var project: ProjectContext { composition.project }
    var layout: PanelLayout { composition.layout }
    var windowUI: WindowUIState { composition.windowUI }
    var chrome: WindowChrome { composition.chrome }
    var requests: WindowRequests { composition.requests }
    var theme: WindowTheme { composition.theme }
    var tabs: TabsController { composition.tabs }
    var taskBag: TaskBag { composition.taskBag }
    var polling: PollingScheduler { composition.polling }
    var aiJobs: AIToolJobs { composition.aiJobs }
    var gitClient: GitClient { composition.gitClient }
    var research: ResearchMapController { composition.research }
    var flow: FeatureFlowCoordinator { composition.flow }
    var fileOperations: FileOperationsController { composition.fileOperations }
    var translator: DocumentTranslator { composition.translator }
    var terminals: AITerminalsController { composition.terminals }
    var runningAssistantTitles: [String] { terminals.runningAssistants.map(\.title) }
    var browser: BrowserHost { composition.browser }
    var codeXRay: CodeAndXRayCoordinator { composition.codeXRay }
    var insight: InsightCoordinator { composition.insight }
    var toolTabs: ToolTabsRouter { composition.toolTabs }
    var pdfCitations: PDFCitationCoordinator { composition.pdfCitations }

    // MARK: - Tool tabs

    /// Opens the tab of a tool of `ToolRegistry`, or returns to it.
    func openTool(_ id: ToolID) { toolTabs.open(id) }

    /// Files opened from outside the app on their own (Finder, Quick Action): the documents, nothing around them.
    func openDocumentsOnly(_ urls: [URL]) {
        for url in urls { openFile(url) }
        chrome.showDocumentOnly()
    }

    func presentPDFBook(_ urls: [URL]? = nil) {
        let sources: [URL]
        if let urls { sources = urls }
        else if tabs.openTabs.indices.contains(tabs.activeTabIndex), case .file = tabs.openTabs[tabs.activeTabIndex].kind { sources = [tabs.openTabs[tabs.activeTabIndex].url] }
        else { sources = [] }
        requests.pdfBookSelection = BookPDFSelection(urls: sources)
    }

    var pdfBookDrafts: [String: String] {
        var result: [String: String] = [:]
        for tab in tabs.openTabs where tab.isModified { if case .file = tab.kind { result[tab.url.path] = tab.content } }
        return result
    }
    /// Team-shared operation definitions and the process registry for this workspace root.
    @Published private(set) var projectOperations: ProjectOperationsStore?
    private var cancellables: Set<AnyCancellable> = []

    // The project is read through `project` (`ProjectProviding`). These four read-only aliases stay for the code of the regions
    // that the other decompositions of this file (`AR-14` steps 2-7) are still moving out, and go with them.
    var rootNode: FileNode? { project.rootNode }
    var projectFolder: URL? { project.projectFolder }
    var aiProject: URL? { project.aiProject }
    var semanticDatabase: SemanticDatabase? { project.database }

    /// The tab the person is looking at. A view that shows tabs observes `tabs` itself: reading them through the manager would not
    /// redraw it (`AR-15`).
    var activeTab: OpenTab? { tabs.activeTab }

    func showGitHubTab(_ item: GitHubItem, root: URL) { tabs.showGitHubTab(item, root: root) }

    /// `ToolTabsWindow`: the feature panel shown beside a document.
    func showFeatureContext(_ slug: String?) { flow.showFeatureContext(slug) }
    /// `ToolTabsWindow`: the direct handoff of "Implement with AI".
    func startImplementation(_ url: URL, done: DefinitionOfDone) { flow.startImplementation(url, done: done) }
    /// "Implement with AI" → Prepare a Cockpit plan: the feature's managed run is planned in the Cockpit (REQ-001).
    func prepareCockpitImplementation(_ url: URL, done: DefinitionOfDone) {
        guard let launch = flow.cockpitLaunch(for: url, done: done) else { return }
        toolTabs.prepareCockpitImplementation(launch.feature, goal: launch.goal)
    }

    /// `WindowSessionHost`: a restored session shows the GitHub tab again.
    func openGitHubTab(_ item: GitHubItem) { flow.openGitHubTab(item) }

    func reloadChangedOpenFiles(all: Bool) async { await tabs.reloadChangedOpenFiles(all: all) }

    init(prompts: any UserPrompts, recentFilesURL: URL? = nil) {
        self.prompts = prompts
        self.recentFilesURL = recentFilesURL
        Self.debugLog("WorkspaceManager init START")
        composition.connect()
        composition.changes
            .sink { [weak self] in self?.objectWillChange.send() }
            .store(in: &cancellables)
        Self.debugLog("WorkspaceManager init DONE")
    }

    /// Write workspace diagnostic message to the unified system log (`AR-24`, `AR-42`).
    nonisolated static func debugLog(_ msg: String) {
        AppLog.workspace.debug("\(msg)")
    }

    /// Opens `url` as the window's project. The task ends with the folder's setup: true when the folder opened, false when the
    /// setup stopped first (another folder chosen, the window closed, a tree that could not be read), so whoever waits for it goes
    /// on either way (BUG-139).
    @discardableResult
    func openFolder(_ url: URL) -> Task<Bool, Never> {
        projectOperations = ProjectOperationsStore.forRoot(url, prompts: prompts)
        project.beginOpening(url)
        // Agents working in this folder can reach its browser tabs (BUG-027) and its project tools even from
        // outside its terminals; the browser tools check the terminal-links setting themselves.
        browser.register()
        taskBag.cancelAll()
        flow.cancelWork()
        tabs.reset()
        codeXRay.reset()
        Self.debugLog("openFolder START: \(url.path)")

        // Run setup steps asynchronously — sleep briefly to let SwiftUI render each step
        let setupTask = Task { () -> Bool in
            try? await Task.sleep(nanoseconds: 100_000_000) // 100ms — let UI render progress
            guard !Task.isCancelled else { return false }
            Self.debugLog("Task started, building tree...")

            // What an earlier MarkView kept in the project's `.markview` folder (scenarios, operations, the declared server)
            // moves into `.dde` once, before anything reads the folder; a file `.dde` already has stays and is only logged.
            let adopted = await Task.detached { ProjectPaths.adoptLegacyFolder(url) }.value
            if !adopted.isEmpty { AppLog.workspace.notice("The project's .markview folder moved into .dde: \(adopted.summary)") }
            guard !Task.isCancelled else { return false }

            // Prototypes made before DEC-006 move from .dde/prototypes to docs/prototypes once, before the
            // tree and the prototype lists read the folder; a slug already there stays and is only logged.
            let migration = await Task.detached { PrototypeFiles.migrateLegacy(root: url) }.value
            if !migration.isEmpty { Self.debugLog("Prototype storage migration: \(migration.summary)") }

            guard await project.loadTree(of: url) else { return false }

            project.indexingProgress = "Setting up workspace..."
            try? await Task.sleep(nanoseconds: 100_000_000)
            guard !Task.isCancelled else { return false }

            project.startWatching(url)
            Self.debugLog("File watcher started, calling initDDEWorkspaceAsync...")

            await initDDEWorkspaceAsync(at: url)
            Self.debugLog("openFolder COMPLETE")

            // Code projects are analyzed in the background without the X-Ray tab; the store
            // honours the switch (`.off`, DEC-001) and applies the size cap from its own scan (DEC-003).
            let isCode = await Task.detached { ArchitectureScanner.looksLikeCodeProject(url) }.value
            if project.root == url, isCode {
                codeXRay.architecture.startAutomaticCodeAnalysis(root: url, db: project.database)
            }
            return !Task.isCancelled
        }
        taskBag.store(setupTask, for: "openFolder")
        return setupTask
    }

    /// Opens the folder's database and connects the services that work on it — async to keep UI responsive.
    private func initDDEWorkspaceAsync(at url: URL) async {
        do {
            guard try await project.openDatabase(at: url) else { return }
            Self.debugLog("initDDE: database opened")
            terminals.workspaceRoot = url

            project.indexingProgress = "Connecting services..."
            try? await Task.sleep(nanoseconds: 100_000_000)

            gitClient.setup(at: url)
            flow.setUp(at: url)
            toolTabs.projectOpened(url)
            Self.debugLog("initDDE: git setup done")

            // Structural indexing runs silently in background — no progress indicator
            project.indexingProgress = nil
            project.refreshSemanticViews()
            project.runStructuralIndex(at: url)
            Self.debugLog("initDDE: structural index started")
        } catch {
            Self.debugLog("initDDE: ERROR: \(error)")
            project.indexingProgress = nil
        }
    }

    // MARK: - Window session

    // The session of a window is saved and restored by `WindowSessionSnapshotter`; this is what the window itself opens for it.
    var windowFolder: URL? { rootNode?.url }
    var themeSettings: WindowThemeSettings { theme.settings }

    var sessionChanges: AnyPublisher<Void, Never> {
        objectWillChange.map { _ in () }.merge(with: composition.sessionChanges).eraseToAnyPublisher()
    }

    func windowWillClose() { composition.close() }

    func terminalDirectory(for id: UUID) -> URL? { terminals.tabTerminal(id)?.directory }

    func restoreArchitectureTab(scope: String) {
        // Reopen cached views without triggering new scans/reviews during launch.
        guard let root = rootNode?.url else { return }
        var tab = OpenTab(url: root.appendingPathComponent(ProjectPaths.placeholderName("restored-xray-" + String(ContentHash.of(scope).prefix(12)))),
                          content: "", originalContent: "")
        tab.kind = .architecture(scope: scope)
        tabs.appendTab(tab)
        codeXRay.restoreCachedXRay(scope: scope)
    }

    func restoreTerminal(in directory: URL) { openTerminal(in: directory) }

    func restoreBrowser(_ url: URL) { browser.open(url, activate: false) }

    // MARK: - Workspace metadata

    /// Delete this folder's metadata after confirmation. With `recreate`, rebuild the
    /// index right away; otherwise nothing is written again until the folder is
    /// reopened or Recreate is chosen.
    func removeMetadata(recreate: Bool) {
        guard let root = rootNode?.url else { return }
        let items = project.metadataItems()
        let list = items.isEmpty ? "Nothing is stored yet." : items.map { "• " + $0.path.replacingOccurrences(of: root.path + "/", with: "") }.joined(separator: "\n")
        let removal = UserPrompt(
            title: recreate
                ? "Rebuild MarkView data for “\(root.lastPathComponent)”?"
                : "Remove MarkView data from “\(root.lastPathComponent)”?",
            detail: """
                \(list)

                The search index, architecture, AI descriptions, filters, file contents and Insight pages are deleted. \
                Your documents and code are not touched, and neither is what you made in \(ProjectPaths.localFolderName): the QA scenarios, \
                UI Studio's environment and scenarios, the project's operations and its declared server.\
                \(recreate ? " The folder is then indexed and scanned again." : "")
                """,
            buttons: [recreate ? "Rebuild" : "Remove", "Cancel"])
        guard prompts.confirm(removal, proceedingWith: 0) else { return }

        // Stop everything that could still write into the folder.
        stopAllTerminals()
        project.stopIndexing()
        insight.cancelSessions()
        let keep = tabs.openTabs.enumerated().filter { $0.element.isFileBacked }.map(\.offset)
        for index in tabs.openTabs.indices.reversed() where !keep.contains(index) { tabs.removeTab(at: index) }
        releaseWorkspaceEngines()
        codeXRay.reset()

        let failures = project.deleteMetadata(items)
        if !failures.isEmpty {
            prompts.inform("Some items could not be deleted", failures.joined(separator: ", "))
        }
        Self.debugLog("removeMetadata: \(items.count) items removed from \(root.path), recreate=\(recreate)")
        if recreate {
            taskBag.store(Task { await initDDEWorkspaceAsync(at: root) }, for: "recreateWorkspace")
        }
    }

    /// Drop the database and every engine bound to the current workspace.
    private func releaseWorkspaceEngines() {
        toolTabs.projectClosed()
        project.releaseDatabase()
        stopAllTerminals()
        terminals.workspaceRoot = nil
    }

    /// Close the open folder and every tab, returning the window to the welcome
    /// screen so another folder can be chosen. Returns false if the user cancelled
    /// or unsaved changes could not be written.
    @discardableResult
    func closeFolder() -> Bool {
        guard operationsAllowClosing() else { return false }
        guard tabs.resolveUnsavedChanges(at: Array(tabs.openTabs.indices), before: "closing the folder") else { return false }

        Self.debugLog("closeFolder: \(rootNode?.url.path ?? "(no folder)")")
        Settings.standard.remove(Setting.lastFolder)

        // Stop work that would otherwise keep writing into the old workspace.
        insight.cancelSessions()
        stopAllTerminals()
        taskBag.cancelAll()

        tabs.reset()
        project.closeFolder()
        releaseWorkspaceEngines()
        codeXRay.reset()
        projectOperations = nil
        gitClient.reset()
        flow.reset()
        requests.pendingGraphCreatorType = nil
        return true
    }

    /// True when no project operation runs. Otherwise the person keeps them, or they are stopped and the close is repeated
    /// once they ended.
    private func operationsAllowClosing() -> Bool {
        guard let operations = projectOperations else { return true }
        let active = operations.runs.values.filter(\.isActive)
        guard !active.isEmpty else { return true }
        let stop = UserPrompt(
            title: "Stop running project operations before closing?",
            detail: active.map { $0.snapshot.label + ($0.snapshot.environment.map { " (\($0))" } ?? "") }.joined(separator: "\n"),
            buttons: ["Keep working", "Stop operations and close"])
        guard prompts.confirm(stop, proceedingWith: 1) else { return false }
        operations.cancelForClose()
        taskBag.store(Task { [weak self] in
            while operations.runs.values.contains(where: \.isActive), !Task.isCancelled {
                try? await Task.sleep(nanoseconds: 250_000_000)
            }
            guard !Task.isCancelled else { return }
            _ = self?.closeFolder()
        }, for: "closeFolderAfterOperations")
        return false
    }

    /// Initialize workspace for a single .md file — DB named after the file, indexes only this file
    func initSingleFileWorkspace(fileURL: URL) {
        let parentDir = fileURL.deletingLastPathComponent()
        Self.debugLog("initSingleFileWorkspace: dir=\(parentDir.path)")

        releaseWorkspaceEngines()

        terminals.workspaceRoot = parentDir
        gitClient.setup(at: parentDir)
        project.openSingleFile(fileURL)
    }

    // MARK: - File tree and graph tools

    /// Reload the file tree from disk. Kept for the regions of this file that other decompositions still move out (`AR-14` steps 2-7).
    func refreshFileTree() { project.fileTree.refresh() }

    /// Folder a new diagram goes into (the file tree's "New Graph Diagram"); nil = project root.
    private(set) var graphCreatorFolder: URL?

    func presentGraphCreator(for type: String = "architecture", in folder: URL? = nil) {
        graphCreatorFolder = folder
        requests.pendingGraphCreatorType = type
    }

    func dismissGraphCreator() {
        requests.pendingGraphCreatorType = nil
    }

    func runAITool(named toolName: String, contentOverride: String? = nil) {
        guard let tool = WorkspaceAITool(rawValue: toolName) else { return }

        if tool.opensGraphCreator {
            presentGraphCreator(for: tool.rawValue)
            return
        }

        switch tool {
        case .critic: runCritic(contentOverride: contentOverride)
        case .audit: runAudit()
        case .codemap: runCodemap()
        case .architecture, .dataflow, .pipeline, .deployment, .sequence, .er: break
        }
    }

    func runGraphEdit(instruction: String, currentMermaid: String) {
        editDiagram(instruction: instruction, currentMermaid: currentMermaid)
    }

    // MARK: - Agents surface and handoff

    /// Show the floating agents surface (restoring it if minimized) without changing the other panels.
    func showAIConsole() {
        chrome.agentsVisible = true
        chrome.agentsMinimized = false
    }

    func toggleAIConsole() {
        if chrome.agentsVisible && chrome.agentsMinimized {
            chrome.agentsMinimized = false
        } else {
            chrome.agentsVisible.toggle()
            if chrome.agentsVisible { chrome.agentsMinimized = false }
        }
    }

    // MARK: - Host window

    /// The window this workspace is shown in; set by its view. Control tools list, focus and name windows by it.
    weak var hostWindow: NSWindow? {
        didSet { if let hostWindow, hostWindow !== oldValue { polling.follow(window: hostWindow) } }
    }

    /// A window with nothing open: no folder, no tab. Agents may open a project in it; they never replace a project.
    var isBlank: Bool { rootNode == nil && tabs.openTabs.isEmpty }

    // MARK: - Terminal tabs

    /// Open a terminal in `folder` as an editor tab; `startupCommand` is typed once the shell is up.
    @discardableResult
    func openTerminal(in folder: URL, startupCommand: String? = nil, title: String? = nil,
                      activate: Bool = true) -> TerminalSession {
        let session = terminals.makeTabTerminal(in: folder, startupCommand: startupCommand, title: title)
        var tab = OpenTab(url: folder.appendingPathComponent(ProjectPaths.placeholderName("terminal-" + session.id.uuidString)),
                          content: "", originalContent: "")
        tab.kind = .terminal(session.id)
        tabs.appendTab(tab, activate: activate)
        return session
    }


    /// End every terminal of the window, and the watch over open files that runs while they do.
    private func stopAllTerminals() {
        terminals.stopAll()
        tabs.stopWatchingOpenFiles()
    }
}
