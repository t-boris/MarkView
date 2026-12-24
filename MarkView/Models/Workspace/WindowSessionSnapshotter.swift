import Foundation

/// What a window offers so that its session can be saved and restored (`AR-14` step 7). The snapshotter reaches the window's own
/// parts (tabs, panels, layout, interface state) directly; what only the window can open (a folder, a terminal, a browser, an
/// architecture view, a tool) goes through the calls below.
@MainActor
protocol WindowSessionHost: AnyObject {
    var tabs: TabsController { get }
    var chrome: WindowChrome { get }
    var layout: PanelLayout { get }
    var windowUI: WindowUIState { get }
    var themeSettings: WindowThemeSettings { get }
    /// The folder the window has open, if any.
    var windowFolder: URL? { get }
    /// The folder of the terminal tab `id`; nil once that terminal is gone.
    func terminalDirectory(for id: UUID) -> URL?
    /// Opens `url`; the task ends with its setup, true when the folder opened.
    func openFolder(_ url: URL) -> Task<Bool, Never>
    func openTool(_ tool: ToolID)
    func openFile(_ url: URL)
    func openGitHubTab(_ item: GitHubItem)
    /// Reopens an architecture view from its cache, without scanning or reviewing anything.
    func restoreArchitectureTab(scope: String)
    func restoreTerminal(in directory: URL)
    func restoreBrowser(_ url: URL)
}

/// Takes a window's session (`WorkspaceWindowState`) and puts it back: the folder, the tabs with their unsaved drafts and scroll
/// positions, the active tab, the panels and the interface state. The saved form is the one `WindowSessionStorage` writes; what the
/// window cannot show again (an in-memory Insight job, a live UI Studio session, a file that is gone) is left out.
@MainActor
enum WindowSessionSnapshotter {
    static func snapshot(of host: WindowSessionHost, id: UUID) -> WorkspaceWindowState {
        let tabs = host.tabs
        var state = WorkspaceWindowState(id: id, folder: host.windowFolder)
        state.theme = host.themeSettings
        state.uiState = host.windowUI.saved
        for (index, tab) in tabs.openTabs.enumerated() {
            guard let saved = savedState(of: tab, in: host) else { continue }
            if index == tabs.activeTabIndex { state.activeTabIndex = state.tabs.count }
            state.tabs.append(saved)
        }
        state.panels = panelState(of: host)
        return state
    }

    /// The form `tab` is saved in; nil for a tab the window cannot show again.
    private static func savedState(of tab: OpenTab, in host: WindowSessionHost) -> WorkspaceTabState? {
        switch tab.kind {
        case .file: return fileState(of: tab, scroll: host.tabs.scroll)
        case .image: return .image(tab.url)
        case .pdf: return .pdf(tab.url)
        case .archive: return .archive(tab.url)
        case .data: return .data(tab.url)
        case .github(let item): return .github(item)
        case .architecture(let scope): return .architecture(scope)
        case .terminal, .browser, .insight, .prototype, .tool, .uiStudio, .cockpit:
            return savedSessionState(of: tab.kind, in: host)
        }
    }

    private static func fileState(of tab: OpenTab, scroll: DocumentScrollSideTable) -> WorkspaceTabState {
        let draft = tab.isModified ? WorkspaceDraft(content: tab.content, original: tab.originalContent) : nil
        return .file(url: tab.url, draft: draft, notes: tab.notesView, scroll: Double(scroll.scrollPosition(for: tab.id)))
    }

    /// The saved form of a tab that holds a session or a tool instead of a file.
    private static func savedSessionState(of kind: TabKind, in host: WindowSessionHost) -> WorkspaceTabState? {
        switch kind {
        case .terminal(let terminalID):
            return host.terminalDirectory(for: terminalID).map { .terminal($0) }
        case .browser(let session):
            guard let url = session.url, isWebURL(url) else { return nil }
            return .browser(url)
        case .tool, .uiStudio, .cockpit:
            // A tool tab is saved when its descriptor says so; UI Studio (a live session with a development server) and the
            // Cockpit are opened again from the View menu or the toolbar.
            guard let tool = kind.toolID, ToolRegistry.shared.isRestorable(tool) else { return nil }
            return .tool(tool)
        default:
            // Insight jobs are in memory and have their own export workflow; a prototype is reopened from AI Tools → Prototype.
            return nil
        }
    }

    private static func panelState(of host: WindowSessionHost) -> WorkspacePanelState {
        var panels = WorkspacePanelState(workspaceArea: host.layout.workspaceArea.rawValue,
            workSection: host.layout.workSection.rawValue,
            navigator: host.layout.navigatorTab.rawValue, left: host.layout.leftPanel,
            feature: host.layout.issuesFeature, git: host.layout.gitSection.rawValue, stage: host.layout.featureStage.rawValue,
            showFiles: false, showNavigator: false, welcomeBackdrop: host.layout.welcomeBackdrop.rawValue)
        host.chrome.save(into: &panels)
        return panels
    }

    static func restore(_ state: WorkspaceWindowState, into host: WindowSessionHost) async {
        host.windowUI.restore(state.uiState)
        let tabs = host.tabs
        if let folder = state.folder, folder.isFileURL, isDirectory(folder) {
            // The tabs come back only into the folder once it has opened: a setup that stopped (the window closed, another folder
            // chosen meanwhile) ends the restore (BUG-139), and a folder chosen meanwhile wins over the old session.
            guard await host.openFolder(folder).value, host.windowFolder == folder else { return }
        }
        var selected: Int?
        for (savedIndex, saved) in state.tabs.enumerated() {
            let before = tabs.openTabs.count
            await restoreTab(saved, into: host)
            if savedIndex == state.activeTabIndex, tabs.openTabs.count > before { selected = before }
        }
        tabs.activeTabIndex = state.activeTabIndex == -1 ? -1 : (selected ?? (tabs.openTabs.isEmpty ? -1 : 0))
        if let panels = state.panels { restorePanels(panels, into: host) }
    }

    private static func restoreTab(_ saved: WorkspaceTabState, into host: WindowSessionHost) async {
        switch saved {
        case .file(let url, let draft, let notes, let scroll):
            await restoreFile(url, draft: draft, view: (notes: notes, scroll: scroll), into: host.tabs)
        case .tool(let tool): restoreTool(tool, into: host)
        case .image(let url), .pdf(let url), .data(let url), .archive(let url): restoreViewer(url, into: host)
        case .github(let item): host.openGitHubTab(item)
        case .architecture(let scope): host.restoreArchitectureTab(scope: scope)
        case .terminal(let directory): restoreTerminal(in: directory, into: host)
        case .browser(let url): restoreBrowser(url, into: host)
        }
    }

    private static func restoreFile(_ url: URL, draft: WorkspaceDraft?, view: (notes: Bool, scroll: Double),
                                    into tabs: TabsController) async {
        guard url.isFileURL else { return }
        let before = tabs.openTabs.count
        if FileManager.default.fileExists(atPath: url.path) { await tabs.openTextFile(url) }
        if tabs.openTabs.count == before, let draft {
            // A removed file must not take the unsaved editor text with it.
            var tab = OpenTab(url: url, content: draft.content, originalContent: draft.original)
            tab.headings = TabsController.headings(in: draft.content)
            tabs.appendTab(tab)
        }
        guard tabs.openTabs.count > before else { return }
        let restoredScroll: CGFloat = view.scroll.isFinite ? CGFloat(max(0, view.scroll)) : 0
        tabs.updateTab(at: before) { tab in
            if let draft {
                tab.content = draft.content
                tab.isModified = draft.content != tab.originalContent
                tab.headings = TabsController.headings(in: draft.content)
            }
            tab.notesView = view.notes
        }
        tabs.scroll.setScrollPosition(restoredScroll, for: tabs.openTabs[before].id)
    }

    private static func restoreTool(_ tool: ToolID, into host: WindowSessionHost) {
        if ToolRegistry.shared.isRestorable(tool) { host.openTool(tool) }
    }

    private static func restoreViewer(_ url: URL, into host: WindowSessionHost) {
        if url.isFileURL, FileManager.default.fileExists(atPath: url.path) { host.openFile(url) }
    }

    private static func restoreTerminal(in directory: URL, into host: WindowSessionHost) {
        if directory.isFileURL, isDirectory(directory) { host.restoreTerminal(in: directory) }
    }

    private static func restoreBrowser(_ url: URL, into host: WindowSessionHost) {
        if isWebURL(url) { host.restoreBrowser(url) }
    }

    private static func isDirectory(_ url: URL) -> Bool {
        (try? url.resourceValues(forKeys: [.isDirectoryKey]).isDirectory) == true
    }

    private static func isWebURL(_ url: URL) -> Bool {
        ["http", "https"].contains(url.scheme?.lowercased() ?? "")
    }

    private static func restorePanels(_ panels: WorkspacePanelState, into host: WindowSessionHost) {
        let layout = host.layout
        restoreWorkArea(panels, into: layout)
        layout.leftPanel = panels.left == "issues" ? "issues" : "files"
        layout.issuesFeature = panels.feature
        layout.gitSection = GitSection(rawValue: panels.git) ?? .changes
        layout.featureStage = FeatureStage.stored(panels.stage)
        // A session saved before BUG-120 has none: the window keeps the starting choice it was created with.
        if let backdrop = panels.welcomeBackdrop { layout.welcomeBackdrop = WelcomeBackdrop.stored(backdrop) }
        host.chrome.restore(panels)
    }

    private static func restoreWorkArea(_ panels: WorkspacePanelState, into layout: PanelLayout) {
        layout.workspaceArea = panels.workspaceArea.flatMap(WorkspaceArea.init) ?? .files
        let restoredWorkSection = panels.workSection.flatMap(WorkSection.init) ?? .features
        layout.workSection = restoredWorkSection == .terminal ? .features : restoredWorkSection
        let restoredNavigator = NavigatorTab(rawValue: panels.navigator) ?? .contents
        layout.navigatorTab = [.terminal, .git, .search].contains(restoredNavigator) ? .contents : restoredNavigator
    }
}
