import SwiftUI

/// The panes of a workspace window: navigation, the centre with its tabs, the start screen and the right pane.
extension WorkspaceWindow {
    @ViewBuilder
    var navigationPane: some View {
        LeftPanelView()
            .environmentObject(workspaceManager)
    }

    var rightPane: some View {
        VStack(spacing: 0) {
            TOCView(layout: layout, terminals: workspaceManager.terminals)
            if fileTree.rootNode != nil {
                Divider()
                ProjectChangeReviewBar(review: changeReview)
                    .environmentObject(workspaceManager)
            }
        }
    }

    var workspaceCenter: some View {
        VStack(spacing: 0) {
            TabBarView(browser: workspaceManager.browser)
            filesCenter
        }
        .background(ambientWelcomeScene == nil ? palette.bg : Color.clear)
    }

    private var filesCenter: some View {
        VStack(spacing: 0) {
            if !workspaceManager.codeXRay.selectionActions.isEmpty {
                SelectionActionBar(coordinator: workspaceManager.codeXRay)
            }
            if let resume = requests.handoffResume,
               layout.workspaceArea == .files {
                HandoffResumeBar(resume: resume)
            }
            if tabs.openTabs.indices.contains(tabs.activeTabIndex) {
                KeptAssumptionsView(project: fileTree.rootNode?.url, place: assumptionsPlace(of: tabs.openTabs[tabs.activeTabIndex]), padding: 8)
                tabContent(tabs.openTabs[tabs.activeTabIndex])
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                DiagnosticsBarView()
            } else {
                welcomeView.environment(\.palette, workspaceManager.theme.palette)
            }
            ResearchBar(research: workspaceManager.research.jobs,
                        root: fileTree.rootNode?.url,
                        activeFile: tabs.activeTab.flatMap { $0.isFileBacked ? $0.url : nil },
                        activeContent: tabs.activeTab?.content ?? "")
        }
    }

    /// Where the assumptions behind what `tab` shows are kept. Those of a bug report are shown in the panel beside it.
    private func assumptionsPlace(of tab: OpenTab) -> AssistantAssumptions.Place? {
        switch tab.kind {
        case .file, .data, .image, .pdf:
            return workspaceManager.flow.features.bug(at: tab.url) == nil ? .file(tab.url, in: fileTree.rootNode?.url) : nil
        case .architecture: return .screen(.xray)
        case .insight: return .screen(.insight)
        case .prototype: return .screen(.prototype)
        default: return tab.kind.toolID.flatMap { Self.assumptionScreens[$0] }.map { .screen($0) }
        }
    }

    private static let assumptionScreens: [ToolID: AssistantWork.Screen] = [
        .qa: .qa, .cockpit: .cockpit, .uiStudio: .uiStudio, .discussions: .discussions, .presentations: .presentations,
        .deployments: .deployments, .changeReview: .changeReview,
    ]

    /// The editor stays in the view tree under the other kinds of tab, so it keeps its page.
    private func tabContent(_ activeTab: OpenTab) -> some View {
        let editorVisible = isEditorTab(activeTab.kind)
        return ZStack {
            EditorView(research: workspaceManager.research, insight: workspaceManager.insight, taskBag: workspaceManager.taskBag,
                       audit: workspaceManager.toolTabs.audit)
                .opacity(editorVisible ? 1 : 0)
                .allowsHitTesting(editorVisible)
                .accessibilityHidden(!editorVisible)
            tabOverlay(activeTab)
        }
    }

    private func isEditorTab(_ kind: TabKind) -> Bool {
        switch kind {
        case .file, .data, .architecture, .insight: return true
        default: return false
        }
    }

    /// What is drawn over the editor for a tab the editor does not show itself.
    @ViewBuilder
    private func tabOverlay(_ activeTab: OpenTab) -> some View {
        switch activeTab.kind {
        case .terminal(let id):
            if let session = workspaceManager.terminals.tabTerminal(id) {
                TerminalTabView(session: session)
            }
        case .image:
            ImageViewerView(url: activeTab.url)
                .id(activeTab.id)
        case .pdf(let reader):
            PDFReaderView(url: activeTab.url, reader: reader, citationHost: workspaceManager.pdfCitations)
                .id(activeTab.id)
        case .archive:
            ArchiveTabView(url: activeTab.url)
                .id(activeTab.id)
        default:
            sessionOverlay(activeTab)
        }
    }

    /// The overlays of tabs that hold a session or item of their own, else the view of a tool.
    @ViewBuilder
    private func sessionOverlay(_ activeTab: OpenTab) -> some View {
        switch activeTab.kind {
        case .browser(let session):
            BrowserTabView(session: session, browser: workspaceManager.browser)
                .environmentObject(workspaceManager)
                .id(activeTab.id)
        case .prototype(let session):
            PrototypeStudioView(session: session, terminals: workspaceManager.terminals, browser: workspaceManager.browser)
                .id(activeTab.id)
        case .github(let item):
            GitHubTabView(item: item)
                .environmentObject(workspaceManager)
                .id(activeTab.id)
        default:
            if let tool = activeTab.kind.toolID {
                ToolTabViews.view(for: tool, context: .init(workspace: workspaceManager, tab: activeTab, changeReview: changeReview))
                    .id(activeTab.id)
            }
        }
    }

    func activate(_ area: WorkspaceArea) {
        chrome.showCenter = true
        switch area {
        case .files:
            if let id = lastFilesTab,
               let index = tabs.openTabs.firstIndex(where: { $0.id == id }) {
                tabs.activeTabIndex = index
            } else if let index = tabs.openTabs.firstIndex(where: { tab in
                switch tab.kind {
                case .file, .image, .pdf, .archive, .tool, .terminal, .browser, .prototype, .uiStudio, .cockpit: return true
                default: return false
                }
            }) {
                tabs.activeTabIndex = index
            }
            layout.workspaceArea = .files
        case .projectMap:
            workspaceManager.codeXRay.openArchitecture()
        case .work:
            layout.workspaceArea = .work
            layout.leftPanel = "issues"
            workspaceManager.flow.showFeatureContext(workspaceManager.flow.features.active?.slug)
        }
    }

    // MARK: - Welcome View

    /// The pinned welcome tab: action tiles over an animated backdrop (`WelcomeScreen`). What each tile does is
    /// decided here, with the same calls as the menus and the search commands.
    private var welcomeView: some View {
        ProjectWelcomeScreen(root: fileTree.rootNode?.url,
                      isGitRepo: git.isGitRepo,
                      store: workspaceManager.flow.features,
                      backdrop: Binding(get: { layout.welcomeBackdrop },
                                        set: { layout.welcomeBackdrop = $0 }),
                      shufflePick: $welcomeShufflePick, drawsBackdrop: ambientWelcomeScene == nil,
                      perform: performWelcomeAction) {
            welcomeStartList
        }
    }

    /// Below the tiles: the handoffs of the open project, or the drafts and recent projects to start from.
    @ViewBuilder
    private var welcomeStartList: some View {
        if fileTree.rootNode != nil {
            HandoffStartList(store: workspaceManager.flow.features)
                .frame(maxWidth: 700)
        } else {
            ProjectDraftList(drafts: ProjectDraftStore.shared) { id in
                requests.newProject = NewProjectRequest(resume: id)
            }
            if !workspaceManager.project.recentProjects.isEmpty {
                recentProjectList
            }
        }
    }

    private var recentProjectList: some View {
        VStack(alignment: .leading, spacing: 5) {
            Text("Recent projects").uiFont(size: 13, weight: .semibold)
            ForEach(workspaceManager.project.recentProjects, id: \.self) { path in
                RecentProjectRow(path: path) {
                    workspaceManager.openFolder(URL(fileURLWithPath: path, isDirectory: true))
                } onRemove: {
                    workspaceManager.project.removeRecentProject(path)
                }
            }
        }
        .padding(12)
        .background(RoundedRectangle(cornerRadius: 10).fill(palette.bgActive.opacity(0.94)))
        .frame(maxWidth: 600, alignment: .leading)
    }

    private func performWelcomeAction(_ id: WelcomeActionID) {
        switch id {
        case .newFeature, .quickFeature, .newBug, .understand, .research, .newProject: startFromWelcome(id)
        case .terminal, .tool, .tasks, .xray, .search, .files, .openFile, .browser, .openFolder: showFromWelcome(id)
        }
    }

    /// The tiles that start new work.
    private func startFromWelcome(_ id: WelcomeActionID) {
        switch id {
        case .newFeature: startTrackedIntake(.feature)
        case .quickFeature: startTrackedIntake(.quickFeature)
        case .newBug: startTrackedIntake(.bug)
        case .understand: requests.intake = IntakeRequest(kind: .understand)
        case .research: workspaceManager.flow.newResearch()
        case .newProject: requests.newProject = NewProjectRequest()
        default: break
        }
    }

    /// An intake whose result is followed in Tasks.
    private func startTrackedIntake(_ kind: IntakeKind) {
        requests.intake = IntakeRequest(kind: kind)
        layout.workspaceArea = .work
    }

    /// The tiles that show or open something that is already there.
    private func showFromWelcome(_ id: WelcomeActionID) {
        switch id {
        case .terminal: workspaceManager.showAIConsole()
        case .tool(let tool): workspaceManager.openTool(tool)
        case .tasks: activate(.work)
        case .xray: workspaceManager.codeXRay.openArchitecture()
        case .search: chrome.showGlobalSearch = true
        case .files: activate(.files)
        case .openFile: openFile()
        case .browser: _ = workspaceManager.browser.open(nil)
        case .openFolder: openFolder()
        default: break
        }
    }

    // MARK: - Actions

    private func openFile() {
        let panel = NSOpenPanel()
        panel.showsHiddenFiles = true
        panel.allowsMultipleSelection = false
        panel.canChooseDirectories = false

        if panel.runModal() == .OK, let url = panel.url {
            workspaceManager.openFile(url)
        }
    }

    private func openFolder() {
        let panel = NSOpenPanel()
        panel.allowsMultipleSelection = false
        panel.canChooseDirectories = true
        panel.canChooseFiles = false

        if panel.runModal() == .OK, let url = panel.url {
            workspaceManager.openFolder(url)
        }
    }
}

/// A recent folder on the start screen: click opens it; the hover "×" or the context menu
/// removes it from the list.
private struct RecentProjectRow: View {
    @Environment(\.palette) private var palette
    let path: String
    let onOpen: () -> Void
    let onRemove: () -> Void
    @State private var hovering = false

    var body: some View {
        HStack(spacing: 6) {
            Button(action: onOpen) {
                Label(URL(fileURLWithPath: path).lastPathComponent, systemImage: "folder")
            }
            .buttonStyle(.plain)
            .help(path)
            Button(action: onRemove) {
                Image(systemName: "xmark.circle.fill")
                    .foregroundColor(palette.textDim)
            }
            .buttonStyle(.plain)
            .help("Remove from Recent Projects")
            .opacity(hovering ? 1 : 0)
        }
        .onHover { hovering = $0 }
        .contextMenu {
            Button("Open") { onOpen() }
            Button("Remove from Recent Projects") { onRemove() }
        }
    }
}
