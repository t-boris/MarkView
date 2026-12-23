import SwiftUI
import UniformTypeIdentifiers
#if canImport(MarkViewCore)
import MarkViewCore
#endif

// Focused value so menu commands target the active window's WorkspaceManager
struct FocusedWorkspaceKey: FocusedValueKey {
    typealias Value = WorkspaceManager
}
// Menus re-evaluate only when a focused value changes. The WorkspaceManager
// reference stays the same while a folder loads or closes, so menu state that
// depends on the folder needs its own value-typed key.
struct FocusedWorkspaceHasFolderKey: FocusedValueKey {
    typealias Value = Bool
}
extension FocusedValues {
    var workspaceManager: WorkspaceManager? {
        get { self[FocusedWorkspaceKey.self] }
        set { self[FocusedWorkspaceKey.self] = newValue }
    }
    var workspaceHasFolder: Bool? {
        get { self[FocusedWorkspaceHasFolderKey.self] }
        set { self[FocusedWorkspaceHasFolderKey.self] = newValue }
    }
}

/// Width of the left pane (Files and Issues share it), remembered across launches.
/// The left pane's width. It has no ceiling of its own: the split view lets it grow until the
/// centre and the terminal are at their minimum widths; `range` only bounds what is remembered.
enum LeftPanelWidth {
    static let range: ClosedRange<CGFloat> = 180...6000
    static let standard: CGFloat = 220

    /// The width this window last had (or, for a window that has none yet, the last one any window left).
    @MainActor static func saved(in state: WindowUIState) -> CGFloat {
        let width = CGFloat(state.value(Setting.leftPanelWidth))
        return width > 0 ? min(max(width, range.lowerBound), range.upperBound) : standard
    }

    @MainActor static func save(_ width: CGFloat, in state: WindowUIState) {
        guard range.contains(width) else { return }
        state.set(Double(width.rounded()), for: Setting.leftPanelWidth, publishing: false)
    }
}

/// Behind the left pane: when the pane appears it moves the split view's divider to the saved
/// width (HSplitView ignores `idealWidth` and hands out space itself), then saves every width
/// the user drags it to. Widths before the restore are layout passes, not the user's, and are not saved.
private struct LeftPanelWidthKeeper: NSViewRepresentable {
    let state: WindowUIState

    func makeNSView(context: Context) -> NSView { KeeperView(state: state) }
    func updateNSView(_ nsView: NSView, context: Context) {}

    final class KeeperView: NSView {
        private var restored = false
        private let state: WindowUIState

        init(state: WindowUIState) {
            self.state = state
            super.init(frame: .zero)
        }

        required init?(coder: NSCoder) { fatalError("init(coder:) is not used") }

        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            guard window != nil else { return }
            restored = false
            let width = LeftPanelWidth.saved(in: state)
            // After this layout pass, when the split view has its panes.
            DispatchQueue.main.async { [weak self] in
                guard let self, self.window != nil else { return }
                self.enclosingSplitView?.setPosition(width, ofDividerAt: 0)
                self.restored = true
            }
        }

        override func setFrameSize(_ newSize: NSSize) {
            super.setFrameSize(newSize)
            if restored { LeftPanelWidth.save(newSize.width, in: state) }
        }

        private var enclosingSplitView: NSSplitView? {
            var view = superview
            while let current = view {
                if let split = current as? NSSplitView { return split }
                view = current.superview
            }
            return nil
        }
    }
}

/// Restores the terminal column to a useful width after SwiftUI recreates the split view.
/// The user can still drag the divider; that width becomes the next starting width.
private enum RightPanelWidth {
    static let range: ClosedRange<CGFloat> = 320...1200
    static let standard: CGFloat = 500

    /// The width this window last had (or, for a window that has none yet, the last one any window left).
    @MainActor static func saved(in state: WindowUIState) -> CGFloat {
        let width = CGFloat(state.value(Setting.rightPanelWidth))
        return width > 0 ? min(max(width, range.lowerBound), range.upperBound) : standard
    }

    @MainActor static func save(_ width: CGFloat, in state: WindowUIState) {
        guard range.contains(width) else { return }
        state.set(Double(width.rounded()), for: Setting.rightPanelWidth, publishing: false)
    }
}

private struct RightPanelWidthKeeper: NSViewRepresentable {
    let centerVisible: Bool
    let state: WindowUIState

    func makeNSView(context: Context) -> KeeperView {
        let view = KeeperView(state: state)
        view.centerVisible = centerVisible
        return view
    }

    func updateNSView(_ nsView: KeeperView, context: Context) {
        let centerWasVisible = nsView.centerVisible
        nsView.centerVisible = centerVisible
        if centerVisible && !centerWasVisible { nsView.restoreWidth() }
    }

    final class KeeperView: NSView {
        private var restored = false
        var centerVisible = true
        private var saveGeneration = 0
        private let state: WindowUIState

        init(state: WindowUIState) {
            self.state = state
            super.init(frame: .zero)
        }

        required init?(coder: NSCoder) { fatalError("init(coder:) is not used") }

        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            guard window != nil else { return }
            restoreWidth()
        }

        func restoreWidth() {
            restored = false
            saveGeneration += 1
            DispatchQueue.main.async { [weak self] in
                guard let self, self.centerVisible, let split = self.enclosingSplitView,
                      split.subviews.count >= 2 else { return }
                let width = min(RightPanelWidth.saved(in: self.state), split.bounds.width / 2)
                split.setPosition(split.bounds.width - width, ofDividerAt: split.subviews.count - 2)
                self.restored = true
            }
        }

        override func setFrameSize(_ newSize: NSSize) {
            super.setFrameSize(newSize)
            saveGeneration += 1
            let generation = saveGeneration
            // task: debounces the width save; the generation check drops all but the last
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.3) { [weak self] in
                guard let self, self.saveGeneration == generation, self.restored,
                      self.centerVisible, self.window != nil,
                      (self.enclosingSplitView?.subviews.count ?? 0) >= 2,
                      abs(self.frame.width - newSize.width) < 1 else { return }
                RightPanelWidth.save(newSize.width, in: self.state)
            }
        }

        private var enclosingSplitView: NSSplitView? {
            var view = superview
            while let current = view {
                if let split = current as? NSSplitView { return split }
                view = current.superview
            }
            return nil
        }
    }
}

/// The window of one workspace. It owns the workspace and hands each part of it to the views below: a view that shows tabs, panels, the
/// folder tree or Git state observes that part itself, so typing in the editor redraws what shows the tabs and nothing else (`AR-15`).
struct ContentView: View {
    var windowSessionID = UUID()
    @StateObject private var workspaceManager = WorkspaceManager(prompts: AlertPrompts())

    var body: some View {
        WorkspaceWindow(windowSessionID: windowSessionID, workspaceManager: workspaceManager)
            .observingParts(of: workspaceManager)
    }
}

extension View {
    /// Gives the views below the parts of `workspace` they redraw with (tabs, panel selection, panels shown, requests, the project, its
    /// folder tree, Git, the translation in progress, the feature flow, the code analysis): `@EnvironmentObject` for each. And the window's
    /// own commands, which a view reads as `@Environment(\.windowCommands)` (`WindowCommands`).
    func observingParts(of workspace: WorkspaceManager) -> some View {
        environmentObject(workspace.tabs)
            .environmentObject(workspace.layout)
            .environmentObject(workspace.chrome)
            .environmentObject(workspace.windowUI)
            .environmentObject(workspace.requests)
            .environmentObject(workspace.project)
            .environmentObject(workspace.project.fileTree)
            .environmentObject(workspace.gitClient)
            .environmentObject(workspace.translator)
            .environmentObject(workspace.flow)
            .environmentObject(workspace.codeXRay)
            .environment(\.windowCommands, workspace)
    }
}

struct WorkspaceWindow: View {
    @Environment(\.appFontScale) private var appFontScale
    @Environment(\.openWindow) private var openWindow
    let windowSessionID: UUID
    @ObservedObject var workspaceManager: WorkspaceManager
    @EnvironmentObject private var tabs: TabsController
    @EnvironmentObject private var layout: PanelLayout
    @EnvironmentObject private var chrome: WindowChrome
    @EnvironmentObject private var requests: WindowRequests
    @EnvironmentObject private var fileTree: WorkspaceFileTreeStore
    @EnvironmentObject private var git: GitClient
    @StateObject private var changeReview = ProjectChangeReview()
    @State private var showFolderPicker = false
    /// Project Cycle Time summary, opened from the top bar (DEC-002, DEC-006).
    @State private var showCycleTime = false
    /// NSWindow hosting this view — lets open-URL notifications target only the
    /// active window instead of racing across all ContentView instances. Held weakly: this state lives in the window's own
    /// view graph, so a strong reference kept a closed window, its view graph and its workspace alive (BUG-138).
    @State private var hostWindowRef = WeakWindowRef()
    private var hostWindow: NSWindow? { hostWindowRef.window }
    /// Finder name of the open folder, for the window title; nil without a folder.
    @State private var workspaceFolderName: String?
    /// Project color identity of the open project folder; nil without one (feature-2, DEC-012).
    @State private var projectKey: String?
    @ObservedObject private var projectColors = ProjectColorStore.shared
    /// The layout presets of the Layout menu (`AR-33`).
    @ObservedObject private var layouts = LayoutCatalog.shared
    @ObservedObject private var transparencyStore = ProjectTransparencyStore.shared
    private var workspaceTransparency: Double { transparencyStore.value(for: workspaceManager.projectFolder) }
    @State private var sessionAttached = false
    @State private var restorationComplete = false
    @State private var lastFilesTab: UUID?
    @State private var welcomeShufflePick = WelcomeBackdrop.randomPick()
    @AppStorage(Setting.openTerminalLinksInApp) private var openTerminalLinksInApp: Bool

    var body: some View {
        WindowThemeHost(theme: workspaceManager.theme) { windowContent }
    }

    /// The palette of this window, for the parts of this view that draw with it (its children read it from the environment).
    private var palette: AppPalette {
        let transparency = ambientWelcomeScene == nil ? workspaceTransparency : max(0.52, workspaceTransparency)
        return AppPalette(workspaceManager.theme.palette.model, workspaceTransparency: transparency)
    }

    private var ambientWelcomeScene: WelcomeBackdrop? {
        guard chrome.showCenter, tabs.activeTab == nil else { return nil }
        let scene = layout.welcomeBackdrop.scene(pick: welcomeShufflePick)
        return scene.ambientDescription == nil ? nil : scene
    }

    private var windowContent: some View {
        VStack(spacing: 0) {
            workspaceHeader
            if let projectKey { ProjectColorBand(color: projectColors.color(forKey: projectKey)) }
            if let saveError = tabs.lastSaveError {
                HStack(spacing: 8) {
                    Image(systemName: "exclamationmark.triangle.fill")
                        .foregroundColor(.orange)
                    Text(saveError)
                        .uiFont(size: 12)
                        .lineLimit(2)
                    Spacer(minLength: 8)
                    Button("Dismiss") {
                        tabs.lastSaveError = nil
                    }
                    .buttonStyle(.borderless)
                }
                .padding(.horizontal, 12)
                .padding(.vertical, 6)
                .background(palette.bgActive)
            }
            GeometryReader { geometry in
                let compact = geometry.size.width < 1280 * max(1, appFontScale)
                let terminalMinimum = min(500, max(300, geometry.size.width - 700))
                ZStack(alignment: .bottomTrailing) {
                if ambientWelcomeScene == nil && workspaceTransparency > 0 {
                    WorkspaceBackdrop(root: fileTree.rootNode?.url, backdrop: layout.welcomeBackdrop,
                                      store: workspaceManager.flow.features)
                }
                HSplitView {
                    if chrome.showFileTree {
                        navigationPane
                            .frame(minWidth: compact ? 160 : LeftPanelWidth.range.lowerBound,
                                   idealWidth: compact ? 190 : LeftPanelWidth.standard,
                                   maxWidth: compact ? 240 : .infinity)
                            .background { if !compact { LeftPanelWidthKeeper(state: workspaceManager.windowUI) } }
                    }
                    if chrome.showCenter {
                        workspaceCenter.frame(minWidth: 400, idealWidth: 500)
                    }
                    if chrome.terminalVisible {
                        rightPane.frame(minWidth: terminalMinimum, idealWidth: max(500, terminalMinimum))
                            .background(RightPanelWidthKeeper(centerVisible: chrome.showCenter, state: workspaceManager.windowUI))
                    }
                }
                .environment(\.palette, palette)
                if chrome.agentsVisible {
                    FloatingAgentsView(workspaceManager: workspaceManager, available: geometry.size)
                }
                }
                .onAppear {
                    chrome.compactLayout = compact
                }
                .onChange(of: compact) { value in
                    chrome.compactLayout = value
                }
            }
        }
        .background {
            if let scene = ambientWelcomeScene {
                WorkspaceBackdrop(root: nil, backdrop: scene, store: workspaceManager.flow.features)
                    .clipped()
            }
        }
        .onDrop(of: [UTType.fileURL], isTargeted: nil) { providers in
            handleFileDrop(providers)
        }
        .onReceive(NotificationCenter.default.publisher(for: .exportPDFRequested)) { notification in
            if notification.isFor(workspaceManager) { exportPDF() }
        }
        .onChange(of: tabs.activeTabIndex) { index in
            guard tabs.openTabs.indices.contains(index) else { return }
            let tab = tabs.openTabs[index]
            switch tab.kind {
            case .file, .image, .pdf, .archive, .tool, .terminal, .browser, .data, .prototype, .uiStudio, .cockpit:
                lastFilesTab = tab.id
                layout.workspaceArea = .files
                if case .file = tab.kind,
                   let feature = workspaceManager.flow.features.locate(tab.url)?.feature {
                    workspaceManager.flow.showFeatureContext(feature.slug)
                }
            case .architecture, .insight:
                layout.workspaceArea = .projectMap
            case .github(let item):
                layout.workspaceArea = .files
                switch item {
                case .issue: layout.gitSection = .issues
                case .pullRequest: layout.gitSection = .pullRequests
                case .run: layout.gitSection = .actions
                }
            }
            chrome.showCenter = true
        }
        // NOTE: Do NOT use .onOpenURL — it causes SwiftUI to intercept
        // folder URLs, preventing application:open: from receiving them.
        .focusedSceneValue(\.workspaceManager, workspaceManager)
        .focusedSceneValue(\.workspaceHasFolder, fileTree.rootNode != nil)
        .fileImporter(isPresented: $showFolderPicker, allowedContentTypes: [.folder]) { result in
            if case .success(let url) = result {
                workspaceManager.openFolder(url)
            }
        }
        .onReceive(NotificationCenter.default.publisher(for: .showFolderPicker)) { _ in
            guard isActiveWindow else { return }
            showFolderPicker = true
        }
        .overlay(alignment: .bottomTrailing) { AIToolJobsBanner(jobs: workspaceManager.aiJobs) }
        .sheet(item: $requests.pdfBookSelection) { selection in
            BookPDFExportView(selection: selection, project: workspaceManager.aiProject,
                              drafts: workspaceManager.pdfBookDrafts, database: workspaceManager.semanticDatabase)
        }
        .sheet(isPresented: graphCreatorSheetBinding) {
            GraphCreatorSheet(
                workspaceManager: workspaceManager,
                isPresented: graphCreatorSheetBinding,
                preselectedType: requests.pendingGraphCreatorType ?? "architecture"
            )
        }
        .sheet(isPresented: $requests.showPrototypeCreator) {
            PrototypeCreatorSheet(workspaceManager: workspaceManager, prototypes: workspaceManager.toolTabs.prototypes, isPresented: $requests.showPrototypeCreator,
                                  mode: requests.prototypeCreatorMode)
        }
        .sheet(isPresented: Binding(get: { requests.doneRequest != nil },
                                    set: { if !$0 { requests.doneRequest = nil } })) {
            if let url = requests.doneRequest {
                DefinitionOfDoneSheet(root: workspaceManager.projectFolder, feature: url, launch: workspaceManager.flow.launchOptions(for: url),
                                      onStart: { done in workspaceManager.flow.startImplementation(url, done: done) },
                                      onPrepareCockpit: { done in workspaceManager.prepareCockpitImplementation(url, done: done) },
                                      previewLink: workspaceManager.flow.previewToReview(for: url)?.link,
                                      onOpenPreview: { workspaceManager.flow.openPreview(of: url) })
            }
        }
        .sheet(isPresented: $chrome.showGlobalSearch) {
            SharedSearchView()
                .environmentObject(workspaceManager)
                .windowThemed(workspaceManager.theme)
        }
        .sheet(isPresented: $requests.operationConsoleVisible) {
            if let store = workspaceManager.projectOperations {
                ProjectOperationConsole(store: store)
            }
        }
        .sheet(item: $requests.operationEditRequest) { request in
            if let store = workspaceManager.projectOperations {
                let nodes = workspaceManager.codeXRay.architecture.snapshot?.view("deployment")?.nodes
                    .filter { $0.kind != "root" && $0.kind != "moduleRef" }
                    .map { ProjectOperation.Node(id: $0.id, name: $0.name) } ?? []
                ProjectOperationEditor(store: store, request: request, deploymentNodes: nodes)
            }
        }
        .sheet(item: $requests.intake) { request in
            IntakeSheet(request: request, flow: workspaceManager.flow, research: workspaceManager.research, codeXRay: workspaceManager.codeXRay)
        }
        .sheet(item: $requests.newProject) { request in
            NewProjectSheet(request: request, workspaceManager: workspaceManager)
        }
        .sheet(isPresented: $requests.gitHubPublishRequested) {
            if let root = fileTree.rootNode?.url {
                GitHubPublishSheet(root: root, workspaceManager: workspaceManager)
            } else {
                VStack(spacing: 10) {
                    Text("Open a folder first, then publish it to GitHub.")
                    Button("Close") { requests.gitHubPublishRequested = false }.keyboardShortcut(.defaultAction)
                }
                .padding(20)
            }
        }
        // One for the whole window: `@WindowStorage` in any view below reads this window's own values.
        .environmentObject(workspaceManager.windowUI)
        .environment(\.openDictationSettings, { [weak workspaceManager] in
            Task { @MainActor in DDESettingsWindow.show(workspace: workspaceManager) }
        })
        .navigationTitle(WindowTitle.text(version: MarkViewApp.version, folderName: workspaceFolderName))
        .background(WindowAccessor(window: $hostWindowRef))
        .onChange(of: fileTree.rootNode?.url) { _ in updateWindowIdentity() }
        .task(id: fileTree.rootNode?.url) {
            await changeReview.open(fileTree.rootNode?.url)
            while !Task.isCancelled {
                do { try await Task.sleep(nanoseconds: 120_000_000_000) }
                catch { break }
                await changeReview.refresh()
            }
        }
        .onChange(of: workspaceManager.project.rootOpenedAsFolder) { _ in updateWindowIdentity() }
        // Finder "Open With" / Quick Action: requests wait in
        // MarkViewApp.pendingOpenURLs until the active window takes them.
        // Drain on every moment this window may have become eligible — a new
        // request, its NSWindow becoming known (cold launch: the request
        // arrives before WindowAccessor resolves), or the window becoming key.
        .onReceive(NotificationCenter.default.publisher(for: .openInActiveWindow)) { _ in
            drainPendingOpens(trigger: "request")
        }
        .onChange(of: hostWindowRef) { ref in
            if let window = ref.window { workspaceManager.theme.attach(window) }
            updateWindowIdentity()
            attachWindowSession()
        }
        .onReceive(NotificationCenter.default.publisher(for: NSWindow.didBecomeKeyNotification)) { note in
            guard let window = note.object as? NSWindow, window === hostWindow else { return }
            drainPendingOpens(trigger: "didBecomeKey")
        }
        .onAppear {
            // Pending folder from the explicit Open Folder → new window flow
            if let url = MarkViewApp.pendingFolderURL {
                MarkViewApp.pendingFolderURL = nil
                WorkspaceManager.debugLog("onAppear: opening \(url.path)")
                workspaceManager.openFolder(url)
            }
            // File › New Project… from a window with a folder: this new window takes it.
            if MarkViewApp.pendingNewProject {
                MarkViewApp.pendingNewProject = false
                requests.newProject = NewProjectRequest()
            }
        }
    }

    private var workspaceHeader: some View {
        GeometryReader { geometry in
            let compact = geometry.size.width < 1100 * max(1, appFontScale)
            let controlWidth = toolbarIconWidth
            HStack(spacing: 5) {
                HStack(spacing: 1) {
                    headerButton("sidebar.leading", help: "Navigation (⌘1)", width: controlWidth,
                                 selected: chrome.showFileTree) { chrome.toggleNavigation() }
                    headerButton("rectangle", help: "Workspace content", width: controlWidth,
                                 selected: chrome.showCenter) { chrome.toggleCenter() }
                    headerButton("sidebar.trailing", help: "Right panel (⌘2)", width: controlWidth,
                                 selected: chrome.terminalVisible) { chrome.toggleRightPanel() }
                    layoutMenu.frame(width: controlWidth, height: controlWidth)
                }
                .background(RoundedRectangle(cornerRadius: 7).fill(palette.bgActive.opacity(0.5)))
                headerDivider
                HStack(spacing: 6) {
                    if let projectKey {
                        ProjectColorButton(store: projectColors, projectKey: projectKey)
                            .buttonStyle(.plain)
                            .frame(width: 22 * min(1.5, max(1, appFontScale)))
                    }
                    Text(workspaceFolderName ?? "MarkView")
                        .uiFont(size: 12, weight: .semibold)
                        .lineLimit(1).truncationMode(.middle)
                        .frame(maxWidth: compact ? 100 : 160, alignment: .leading)
                        .help(WindowTitle.text(version: MarkViewApp.version, folderName: workspaceFolderName))
                        .accessibilityLabel("\(workspaceFolderName.map { "Project: \($0), " } ?? "")MarkView version \(MarkViewApp.version)")
                }
                .padding(.horizontal, 10).frame(height: controlWidth)
                .fixedSize(horizontal: true, vertical: false)
                .background(palette.bgActive).cornerRadius(7)
                AgentUsageBar()
                Spacer(minLength: 4)
                HStack(spacing: 1) {
                    headerButton("viewfinder", help: "X-Ray (⌘4)", width: controlWidth,
                                 selected: layout.workspaceArea == .projectMap) { activate(.projectMap) }
                        .disabled(fileTree.rootNode == nil)
                    headerButton("checklist", help: "Tasks", width: controlWidth,
                                 selected: layout.workspaceArea == .work) { activate(.work) }
                        .disabled(fileTree.rootNode == nil)
                    toolButtons(.primary)
                    headerButton("square.on.square.dashed", help: "New Prototype…", width: controlWidth,
                                 selected: { if case .prototype? = tabs.activeTab?.kind { return true } else { return false } }()) {
                        workspaceManager.toolTabs.prototypes.openCreator(mode: .requirements)
                    }.disabled(fileTree.rootNode == nil)
                    browserMenu.frame(width: controlWidth, height: controlWidth)
                    toolButtons(.afterBrowser)
                    headerButton("terminal", help: "Agents (⌘3)", width: controlWidth,
                                 selected: chrome.agentsVisible) { workspaceManager.toggleAIConsole() }
                    projectMenu.frame(width: controlWidth, height: controlWidth)
                }
                .background(RoundedRectangle(cornerRadius: 7).fill(palette.bgActive.opacity(0.5)))
                headerButton("magnifyingglass", help: "Search project (⌘⇧K)", width: controlWidth) {
                    chrome.showGlobalSearch = true
                }
                newMenu.frame(width: controlWidth, height: controlWidth)
                AIToolbarMenu(workspaceManager: workspaceManager, compact: compact)
                    .frame(maxWidth: compact ? controlWidth : 200)
                headerButton("paintpalette", help: "Theme (⇧⌘T)", width: controlWidth) {
                    workspaceManager.theme.showsPicker.toggle()
                }
                .themePicker(workspaceManager.theme, project: workspaceManager.projectFolder)
            }
            .padding(.leading, 12)
            .padding(.trailing, 12)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
        .frame(height: min(70, 44 * max(1, appFontScale)))
        .background(palette.bgSidebar)
        .overlay(alignment: .bottom) { Divider() }
        .sheet(isPresented: $showCycleTime, onDismiss: { requests.cycleTimeItem = nil }) {
            CycleTimeSheet(store: workspaceManager.flow.features, focus: requests.cycleTimeItem, open: { item in
                showCycleTime = false
                if item.kind == .feature {
                    workspaceManager.flow.showFeature(item.issue, stage: .explore)
                } else if let bug = workspaceManager.flow.features.bugs.first(where: { $0.key == item.issue }) {
                    workspaceManager.openFile(bug.url)
                }
            }, close: { showCycleTime = false })
        }
        .onChange(of: requests.cycleTimeItem) { item in if item != nil { showCycleTime = true } }
    }

    private var headerDivider: some View {
        Rectangle()
            .fill(palette.border)
            .frame(width: 1, height: 22 * min(1.5, max(1, appFontScale)))
            .padding(.horizontal, 3)
    }

    private var toolbarIconWidth: CGFloat { 28 * min(1.5, max(1, appFontScale)) }

    /// `selected`: the tab or panel this button stands for is what the window shows now. `open`: its tab is open in the background.
    private func toolbarIcon(_ symbol: String, width: CGFloat, selected: Bool = false, open: Bool = false) -> some View {
        Image(systemName: symbol)
            .uiFont(size: 14)
            .foregroundColor(selected || open ? palette.blue : palette.text)
            .frame(width: width, height: width)
            .background(selected ? palette.bgActive : Color.clear)
            .overlay(alignment: .bottom) {
                if open && !selected { Circle().fill(palette.blue).frame(width: 4, height: 4).padding(.bottom, 2) }
            }
            .cornerRadius(6)
            .contentShape(Rectangle())
    }

    private func headerButton(_ symbol: String, help: String, width: CGFloat,
                              selected: Bool = false, open: Bool = false, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            toolbarIcon(symbol, width: width, selected: selected, open: open)
        }
        .buttonStyle(.plain)
        .help(open && !selected ? help + " (open)" : help)
        .accessibilityLabel(help)
        .accessibilityValue(selected ? "current" : (open ? "open" : ""))
    }

    /// How a tab shows on its button: not open, open in the background, or the tab the centre shows now. A tab that is the window's
    /// active one but is hidden behind Tasks, the project map or a closed centre panel is only open.
    private enum TabMark { case closed, open, current }

    private func tabMark(_ matches: (TabKind) -> Bool) -> TabMark {
        guard tabs.openTabs.contains(where: { matches($0.kind) }) else { return .closed }
        if let active = tabs.activeTab, matches(active.kind),
           chrome.showCenter, layout.workspaceArea == .files { return .current }
        return .open
    }

    /// The button of a tab that exists once per window: it stays marked while the tab is open, so the person does not have to click to find out.
    private func tabButton(_ symbol: String, help: String, width: CGFloat, matches: (TabKind) -> Bool,
                           action: @escaping () -> Void) -> some View {
        let mark = tabMark(matches)
        return headerButton(symbol, help: help, width: width, selected: mark == .current, open: mark == .open, action: action)
    }

    /// The buttons of the tools registered for `slot` of the toolbar (`ToolRegistry`).
    private func toolButtons(_ slot: ToolbarSlot) -> some View {
        ForEach(ToolRegistry.shared.toolbarTools(slot)) { tool in
            tabButton(tool.icon, help: tool.help, width: toolbarIconWidth, matches: { $0.toolID == tool.id }) {
                workspaceManager.openTool(tool.id)
            }.disabled(fileTree.rootNode == nil)
        }
    }

    /// The layout presets (`AR-33`, `DEC-002`): chosen by hand, applied to this window only.
    private var layoutMenu: some View {
        Menu {
            LayoutMenuItems(library: layouts.library, enabled: workspaceManager.rootNode != nil,
                            apply: { workspaceManager.applyLayoutPreset($0) }, reload: { layouts.startReload() })
        } label: {
            toolbarIcon("rectangle.3.group", width: toolbarIconWidth)
        }
        .menuStyle(.borderlessButton)
        .tint(palette.text)
        .menuIndicator(.hidden)
        .help("Layout: arrange the panels of this window")
        .accessibilityLabel("Layout")
    }

    /// Less frequent window tools, kept alongside the direct project buttons.
    private var projectMenu: some View {
        ProjectToolsMenu(
            workspaceManager: workspaceManager,
            fileTree: fileTree,
            tint: palette.text,
            onShowCycleTime: { showCycleTime = true },
            onOpenSettings: { DDESettingsWindow.show(workspace: workspaceManager) }
        ) {
            toolbarIcon("ellipsis", width: toolbarIconWidth)
        }
    }

    private var browserMenu: some View {
        let selected: Bool = { if case .browser? = tabs.activeTab?.kind { return true } else { return false } }()
        return Menu {
            Button("Preview Web App (⌘6)") { workspaceManager.browser.previewWebApp() }
                .disabled(fileTree.rootNode == nil)
            Button("New Browser Tab (⌘5)") { workspaceManager.browser.open(nil) }
            Divider()
            Toggle("Open Terminal Links in MarkView", isOn: $openTerminalLinksInApp)
                .help("Pages that Claude Code, Codex or dev servers open from MarkView's terminals show in the browser tab instead of the default browser (new terminals)")
            MCPServicesMenuContent(
                isAgentRunning: { workspaceManager.terminals.hasRunningSession(for: $0) },
                onRestartAgent: { workspaceManager.terminals.restartRunningSessions(for: $0) },
                onOpenSettings: { DDESettingsWindow.show(workspace: workspaceManager) },
                prompts: workspaceManager.prompts
            )
            Button("Connect Agents to MarkView…") { AgentBrowserRegistration.connectInteractively(prompts: workspaceManager.prompts) }
                .help("Let Claude Code, Codex, Copilot, Cline and Antigravity drive these browser tabs even when started by hand in a MarkView terminal")
        } label: {
            toolbarIcon("globe", width: toolbarIconWidth, selected: selected)
        }
        .menuStyle(.borderlessButton)
        .tint(selected ? palette.blue : palette.text)
        .menuIndicator(.hidden)
        .help("Preview the project's web app on localhost, or open a browser tab")
        .accessibilityLabel("Browser and web app preview")
    }

    private var newMenu: some View {
        Menu {
            ForEach(IntakeKind.allCases) { kind in
                Button(kind.title + "…") { requests.intake = IntakeRequest(kind: kind) }
            }
            if let url = tabs.activeTab?.url, tabs.activeTab?.isFileBacked == true {
                Section("From the open document (\(url.lastPathComponent))") {
                    ForEach(IntakeKind.allCases) { kind in
                        Button(kind.title + " from It…") { workspaceManager.flow.startIntake(kind, fromDocument: url) }
                    }
                    Button("Implement It with AI") { workspaceManager.flow.implementWithAI(url) }
                }
            }
        } label: {
            toolbarIcon("plus.square", width: toolbarIconWidth)
        }
        .menuStyle(.borderlessButton)
        .tint(palette.text)
        .menuIndicator(.hidden)
        .help("New feature, new bug, or research something in the project")
        .accessibilityLabel("New project item")
        .disabled(fileTree.rootNode == nil)
    }

    @ViewBuilder
    private var navigationPane: some View {
        LeftPanelView()
            .environmentObject(workspaceManager)
    }

    private var rightPane: some View {
        VStack(spacing: 0) {
            TOCView(layout: layout, terminals: workspaceManager.terminals)
            if fileTree.rootNode != nil {
                Divider()
                ProjectChangeReviewBar(review: changeReview)
                    .environmentObject(workspaceManager)
            }
        }
    }

    private var workspaceCenter: some View {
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
                let activeTab = tabs.openTabs[tabs.activeTabIndex]
                let editorVisible: Bool = {
                    switch activeTab.kind {
                    case .file, .data, .architecture, .insight: return true
                    default: return false
                    }
                }()
                ZStack {
                    EditorView(research: workspaceManager.research, insight: workspaceManager.insight, taskBag: workspaceManager.taskBag,
                               audit: workspaceManager.toolTabs.audit)
                        .opacity(editorVisible ? 1 : 0)
                        .allowsHitTesting(editorVisible)
                        .accessibilityHidden(!editorVisible)
                    if case .terminal(let id) = activeTab.kind,
                       let session = workspaceManager.terminals.tabTerminal(id) {
                        TerminalTabView(session: session)
                    } else if case .image = activeTab.kind {
                        ImageViewerView(url: activeTab.url)
                            .id(activeTab.id)
                    } else if case .pdf(let reader) = activeTab.kind {
                        PDFReaderView(url: activeTab.url, reader: reader, citationHost: workspaceManager.pdfCitations)
                            .id(activeTab.id)
                    } else if let tool = activeTab.kind.toolID {
                        ToolTabViews.view(for: tool, context: .init(workspace: workspaceManager, tab: activeTab, changeReview: changeReview))
                            .id(activeTab.id)
                    } else if case .archive = activeTab.kind {
                        ArchiveTabView(url: activeTab.url)
                            .id(activeTab.id)
                    } else if case .browser(let session) = activeTab.kind {
                        BrowserTabView(session: session, browser: workspaceManager.browser)
                            .environmentObject(workspaceManager)
                            .id(activeTab.id)
                    } else if case .prototype(let session) = activeTab.kind {
                        PrototypeStudioView(session: session, terminals: workspaceManager.terminals, browser: workspaceManager.browser)
                            .id(activeTab.id)
                    } else if case .github(let item) = activeTab.kind {
                        GitHubTabView(item: item)
                            .environmentObject(workspaceManager)
                            .id(activeTab.id)
                    }
                }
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

    private func activate(_ area: WorkspaceArea) {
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

    /// Title, proxy icon and project color follow the workspace root: every way of opening,
    /// restoring or closing a folder changes `rootNode`.
    private func updateWindowIdentity() {
        let root = fileTree.rootNode?.url
        workspaceFolderName = root.map(WindowTitle.folderName(of:))
        hostWindow?.titleVisibility = .hidden
        hostWindow?.titlebarAppearsTransparent = true
        hostWindow?.styleMask.insert(.fullSizeContentView)
        hostWindow?.isMovableByWindowBackground = true
        hostWindow?.representedURL = root
        projectKey = workspaceManager.projectFolder.map(ProjectColor.projectKey(for:))
        // Agents driving MarkView see every window, also one with nothing open yet.
        workspaceManager.hostWindow = hostWindow
        if hostWindow != nil { workspaceManager.browser.register() }
    }

    private func attachWindowSession() {
        guard let window = hostWindow, !sessionAttached else { return }
        sessionAttached = true
        workspaceManager.taskBag.store(Task { @MainActor in
            // The controller keeps this action for every window it opens later: it captures the action only, not this view and
            // its window (BUG-138).
            await WindowSessionController.shared.attach(id: windowSessionID, window: window, workspace: workspaceManager) { [openWindow] id in
                openWindow(id: WindowSessionController.sceneID, value: id)
            }
            restorationComplete = true
            drainPendingOpens(trigger: "restorationComplete")
        }, for: "attach-session")
    }

    /// True when this view's window should receive "open in active window"
    /// requests: the key window, or the frontmost visible window while the app
    /// is still activating and no window is key yet.
    private var isActiveWindow: Bool {
        guard let hostWindow else { return false }
        if let key = NSApp.keyWindow { return hostWindow === key }
        let frontmost = NSApp.orderedWindows.first { $0.isVisible && !$0.className.contains("Panel") }
        return hostWindow === frontmost
    }

    /// Open all queued external requests in this window if it is the active one.
    /// The queue is emptied before opening, so exactly one window takes them.
    private func drainPendingOpens(trigger: String) {
        guard restorationComplete, !MarkViewApp.pendingOpenURLs.isEmpty, isActiveWindow else { return }
        let urls = MarkViewApp.pendingOpenURLs
        MarkViewApp.pendingOpenURLs.removeAll()
        WorkspaceManager.debugLog("openInActiveWindow (\(trigger), window empty: \(workspaceManager.isBlank)): opening \(urls.map(\.path))")
        // Plain files on their own are shown as documents, without the file tree and the agents panel: in this window when
        // it is empty, else in a window of their own, so a project window keeps its panels. A request with a folder in
        // it, and a window that cannot open another one yet, open as before.
        let files = urls.filter { !isFolder($0) }
        if files.count == urls.count {
            if workspaceManager.isBlank {
                workspaceManager.openDocumentsOnly(files)
                return
            }
            if WindowSessionController.shared.openDocumentWindow(files: files) { return }
        }
        for url in urls { openURL(url) }
    }

    private func isFolder(_ url: URL) -> Bool {
        (try? url.resourceValues(forKeys: [.isDirectoryKey]).isDirectory) ?? false
    }

    private func openURL(_ url: URL) {
        if isFolder(url) { workspaceManager.openFolder(url) } else { workspaceManager.openFile(url) }
    }

    private var graphCreatorSheetBinding: Binding<Bool> {
        Binding(
            get: { requests.pendingGraphCreatorType != nil },
            set: { isPresented in
                if !isPresented {
                    workspaceManager.dismissGraphCreator()
                }
            }
        )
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
            if fileTree.rootNode != nil {
                HandoffStartList(store: workspaceManager.flow.features)
                    .frame(maxWidth: 700)
            } else {
                ProjectDraftList(drafts: ProjectDraftStore.shared) { id in
                    requests.newProject = NewProjectRequest(resume: id)
                }
                if !workspaceManager.project.recentProjects.isEmpty {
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
            }
        }
    }

    private func performWelcomeAction(_ id: WelcomeActionID) {
        switch id {
        case .terminal: workspaceManager.showAIConsole()
        case .newFeature:
            requests.intake = IntakeRequest(kind: .feature)
            layout.workspaceArea = .work
        case .quickFeature:
            requests.intake = IntakeRequest(kind: .quickFeature)
            layout.workspaceArea = .work
        case .newBug:
            requests.intake = IntakeRequest(kind: .bug)
            layout.workspaceArea = .work
        case .understand: requests.intake = IntakeRequest(kind: .understand)
        case .research: workspaceManager.flow.newResearch()
        case .tool(let tool): workspaceManager.openTool(tool)
        case .tasks: activate(.work)
        case .xray: workspaceManager.codeXRay.openArchitecture()
        case .search: chrome.showGlobalSearch = true
        case .files: activate(.files)
        case .openFile: openFile()
        case .browser: _ = workspaceManager.browser.open(nil)
        case .openFolder: openFolder()
        case .newProject: requests.newProject = NewProjectRequest()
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

    private func exportPDF() {
        guard tabs.activeTabIndex >= 0,
              tabs.activeTabIndex < tabs.openTabs.count else { return }

        let activeTab = tabs.openTabs[tabs.activeTabIndex]
        let fileName = activeTab.url.deletingPathExtension().lastPathComponent + ".pdf"
        NotificationCenter.default.post(.performPDFExport, for: workspaceManager, object: fileName)
    }

    private func handleFileDrop(_ providers: [NSItemProvider]) -> Bool {
        for provider in providers {
            provider.loadItem(forTypeIdentifier: UTType.fileURL.identifier, options: nil) { data, _ in
                guard let data = data as? Data,
                      let path = String(data: data, encoding: .utf8),
                      let url = URL(string: path) else { return }

                DispatchQueue.main.async {
                    let isDir = (try? url.resourceValues(forKeys: [.isDirectoryKey]).isDirectory) ?? false
                    if isDir {
                        workspaceManager.openFolder(url)
                    } else if FileType.isOpenable(url) {
                        workspaceManager.openFile(url)
                    }
                }
            }
        }
        return true
    }
}

/// Captures the NSWindow hosting a SwiftUI view, so open-URL notifications can
/// be filtered to the active window instead of racing across all instances.
/// Menu entries shown under the workspace toolbar's "More project tools" ellipsis menu:
/// Diagrams (Graph Creator), Prototype, Analysis, Project Cycle Time, and DDE Settings.
@MainActor
enum ProjectToolsMenuContent {
    struct ActionItem: Identifiable {
        let id: String
        let title: String
        let disabled: Bool
        let perform: () -> Void
    }

    struct Submenu: Identifiable {
        enum Entry: Identifiable {
            case action(ActionItem)
            case submenu(Submenu)
            case message(id: String, text: String)

            var id: String {
                switch self {
                case .action(let item): return item.id
                case .submenu(let menu): return menu.id
                case .message(let id, _): return id
                }
            }
        }

        let id: String
        let title: String
        let disabled: Bool
        let entries: [Entry]
    }

    struct Sections {
        let submenus: [Submenu]
        let utilities: [ActionItem]
    }

    static func build(
        workspaceManager: WorkspaceManager,
        fileTree: WorkspaceFileTreeStore,
        onShowCycleTime: @escaping () -> Void,
        onOpenSettings: @escaping () -> Void
    ) -> Sections {
        let hasFolder = fileTree.rootNode != nil
        let savedPrototypes = workspaceManager.toolTabs.prototypes.saved()
        let openPrototypeEntries: [Submenu.Entry] = savedPrototypes.isEmpty
            ? [.message(id: "prototype.empty", text: "No prototypes in this project yet")]
            : savedPrototypes.map { prototype in
                .action(ActionItem(id: "prototype.open.\(prototype.slug)", title: prototype.label, disabled: false) {
                    workspaceManager.toolTabs.prototypes.openSaved(prototype.slug)
                })
            }

        let submenus: [Submenu] = [
            Submenu(id: "diagrams", title: "Diagrams", disabled: false, entries: [
                .action(ActionItem(id: "diagrams.architecture", title: "System Architecture", disabled: false) {
                    workspaceManager.runAITool(named: "architecture")
                }),
                .action(ActionItem(id: "diagrams.dataflow", title: "Data Flow", disabled: false) {
                    workspaceManager.runAITool(named: "dataflow")
                }),
                .action(ActionItem(id: "diagrams.pipeline", title: "Pipeline", disabled: false) {
                    workspaceManager.runAITool(named: "pipeline")
                }),
                .action(ActionItem(id: "diagrams.deployment", title: "Deployment", disabled: false) {
                    workspaceManager.runAITool(named: "deployment")
                }),
                .action(ActionItem(id: "diagrams.sequence", title: "Sequence", disabled: false) {
                    workspaceManager.runAITool(named: "sequence")
                }),
                .action(ActionItem(id: "diagrams.er", title: "Entity-Relationship", disabled: false) {
                    workspaceManager.runAITool(named: "er")
                })
            ]),
            Submenu(id: "prototype", title: "Prototype", disabled: false, entries: [
                .action(ActionItem(id: "prototype.new", title: "New Prototype…", disabled: !hasFolder) {
                    workspaceManager.toolTabs.prototypes.openCreator(mode: .requirements)
                }),
                // Existing code opens as the real application in UI Studio, not as a reconstruction (DEC-002, DEC-005).
                .action(ActionItem(id: "prototype.uiStudio", title: "UI Studio (Existing Code)", disabled: !hasFolder) {
                    workspaceManager.openTool(.uiStudio)
                }),
                .submenu(Submenu(
                    id: "prototype.open",
                    title: "Open Prototype (\(savedPrototypes.count))",
                    disabled: !hasFolder || savedPrototypes.isEmpty,
                    entries: openPrototypeEntries
                ))
            ]),
            Submenu(id: "analysis", title: "Analysis", disabled: false, entries: [
                .action(ActionItem(id: "analysis.critic", title: "Constructive Critic", disabled: false) {
                    workspaceManager.runAITool(named: "critic")
                }),
                // Superseded by New Research, which saves a report (DEC-010).
                .action(ActionItem(id: "analysis.research", title: "Deep Research…", disabled: false) {
                    workspaceManager.flow.newResearch()
                }),
                .action(ActionItem(id: "analysis.audit", title: "Codebase Audit", disabled: false) {
                    workspaceManager.runAITool(named: "audit")
                }),
                .action(ActionItem(id: "analysis.codemap", title: "Code Structure Map", disabled: false) {
                    workspaceManager.runAITool(named: "codemap")
                }),
                .action(ActionItem(id: "analysis.insight", title: "Recursive Insight", disabled: !hasFolder || !fileTree.hasMarkdownFiles) {
                    workspaceManager.insight.start()
                })
            ])
        ]

        let utilities: [ActionItem] = [
            ActionItem(id: "project.cycleTime", title: "Project Cycle Time…", disabled: !hasFolder, perform: onShowCycleTime),
            ActionItem(id: "project.settings", title: "DDE Settings…", disabled: false, perform: onOpenSettings)
        ]

        return Sections(submenus: submenus, utilities: utilities)
    }
}

/// Toolbar ellipsis menu ("More project tools") hosting Diagrams, Prototype, Analysis, Project Cycle Time, and DDE Settings.
struct ProjectToolsMenu<Label: View>: View {
    @ObservedObject var workspaceManager: WorkspaceManager
    @ObservedObject var fileTree: WorkspaceFileTreeStore
    let tint: Color
    let onShowCycleTime: () -> Void
    let onOpenSettings: () -> Void
    @ViewBuilder let label: () -> Label

    var body: some View {
        let sections = ProjectToolsMenuContent.build(
            workspaceManager: workspaceManager,
            fileTree: fileTree,
            onShowCycleTime: onShowCycleTime,
            onOpenSettings: onOpenSettings
        )
        Menu {
            ForEach(sections.submenus) { submenu in
                renderSubmenu(submenu)
            }
            Divider()
            ForEach(sections.utilities) { item in
                Button(item.title, action: item.perform)
                    .disabled(item.disabled)
            }
        } label: {
            label()
        }
        .menuStyle(.borderlessButton)
        .tint(tint)
        .menuIndicator(.hidden)
        .help("More project tools")
        .accessibilityLabel("More project tools")
    }

    private func renderSubmenu(_ submenu: ProjectToolsMenuContent.Submenu) -> some View {
        Menu(submenu.title) {
            ForEach(submenu.entries) { entry in
                switch entry {
                case .action(let item):
                    Button(item.title, action: item.perform)
                        .disabled(item.disabled)
                case .submenu(let nested):
                    Menu(nested.title) {
                        ForEach(nested.entries) { nestedEntry in
                            switch nestedEntry {
                            case .action(let item):
                                Button(item.title, action: item.perform)
                                    .disabled(item.disabled)
                            case .submenu:
                                EmptyView()
                            case .message(_, let text):
                                Text(text)
                            }
                        }
                    }
                    .disabled(nested.disabled)
                case .message(_, let text):
                    Text(text)
                }
            }
        }
        .disabled(submenu.disabled)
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

/// A window seen by the view it hosts, without keeping it alive (BUG-138).
private struct WeakWindowRef: Equatable {
    weak var window: NSWindow?
    static func == (lhs: Self, rhs: Self) -> Bool { lhs.window === rhs.window }
}

private struct WindowAccessor: NSViewRepresentable {
    @Binding var window: WeakWindowRef

    func makeNSView(context: Context) -> NSView {
        let view = NSView()
        DispatchQueue.main.async { self.window = WeakWindowRef(window: view.window) }
        return view
    }

    func updateNSView(_ nsView: NSView, context: Context) {
        DispatchQueue.main.async { self.window = WeakWindowRef(window: nsView.window) }
    }
}

#Preview {
    ContentView()
}

/// A resizable surface over the workspace, independent of the right panel.
private struct FloatingAgentsView: View {
    @ObservedObject var workspaceManager: WorkspaceManager
    @ObservedObject private var state: WindowUIState
    let available: CGSize
    @State private var resizeTranslation = CGSize.zero
    @State private var moveTranslation = CGSize.zero
    @State private var minimized = false
    @State private var maximized = false
    @Environment(\.palette) private var palette
    @Environment(\.appFontScale) private var fontScale

    init(workspaceManager: WorkspaceManager, available: CGSize) {
        self.workspaceManager = workspaceManager
        self.state = workspaceManager.windowUI
        self.available = available
    }

    var body: some View {
        let savedWidth = CGFloat(state.value(Setting.agentsWidth))
        let savedHeight = CGFloat(state.value(Setting.agentsHeight))
        let baseWidth = min(max(280, savedWidth), available.width)
        let baseHeight = min(max(180, savedHeight), available.height)
        let savedX = max(0, CGFloat(state.value(Setting.agentsOffsetX)))
        let savedY = max(0, CGFloat(state.value(Setting.agentsOffsetY)))
        let baseX = min(savedX, max(0, available.width - baseWidth))
        let baseY = min(savedY, max(0, available.height - baseHeight))
        let normalWidth = min(available.width - baseX, max(min(280, available.width), baseWidth - resizeTranslation.width))
        let normalHeight = min(available.height - baseY, max(min(180, available.height), baseHeight - resizeTranslation.height))
        let headerHeight = 26 * min(1.5, max(1, fontScale))
        let width = maximized ? available.width : normalWidth
        let height = maximized ? available.height : (minimized ? min(headerHeight, available.height) : normalHeight)
        let x = maximized ? 0 : min(max(0, available.width - width), max(0, baseX - moveTranslation.width))
        let y = maximized ? 0 : min(max(0, available.height - height), max(0, baseY - moveTranslation.height))
        return ModuleExplorerView(terminals: workspaceManager.terminals)
            .accessibilityHidden(minimized)
            .allowsHitTesting(!minimized)
            .opacity(minimized ? 0 : 1)
            .frame(width: max(0, width), height: max(0, height), alignment: .top)
            .clipped()
            .background(palette.bg)
            .overlay(alignment: .top) {
                HStack(spacing: 0) {
                    Image(systemName: "arrow.up.left.and.arrow.down.right")
                        .uiFont(size: 11, weight: .semibold)
                        .foregroundColor(palette.textDim.opacity(minimized || maximized ? 0.4 : 1))
                        .frame(width: 30, height: headerHeight)
                        .background(palette.bg)
                        .overlay {
                            AgentsDragHandle(
                                onChanged: { if !minimized && !maximized { resizeTranslation = $0 } },
                                onEnded: { translation in
                                    guard !minimized && !maximized else { return }
                                    state.set(Double(min(available.width - baseX, max(min(280, available.width), baseWidth - translation.width))), for: Setting.agentsWidth)
                                    state.set(Double(min(available.height - baseY, max(min(180, available.height), baseHeight - translation.height))), for: Setting.agentsHeight)
                                    resizeTranslation = .zero
                                })
                        }
                        .help("Drag to resize Agents")
                    Group {
                        if minimized {
                            MinimizedAgentStatus(monitor: workspaceManager.terminals.activity)
                        } else {
                            Color.clear
                        }
                    }
                        .frame(maxWidth: .infinity, minHeight: headerHeight, maxHeight: headerHeight, alignment: .leading)
                        .overlay {
                            AgentsDragHandle(
                                onChanged: { if !maximized { moveTranslation = $0 } },
                                onEnded: { translation in
                                    guard !maximized else { return }
                                    state.set(Double(min(max(0, available.width - width), max(0, baseX - translation.width))), for: Setting.agentsOffsetX)
                                    state.set(Double(min(max(0, available.height - height), max(0, baseY - translation.height))), for: Setting.agentsOffsetY)
                                    moveTranslation = .zero
                                },
                                onDoubleClick: toggleMinimized)
                        }
                        .help("Drag to move Agents")
                    headerControl(minimized ? "arrow.up.left.and.arrow.down.right" : "minus",
                                  help: minimized ? "Restore Agents" : "Minimize Agents",
                                  height: headerHeight, action: toggleMinimized)
                    headerControl(maximized ? "arrow.down.right.and.arrow.up.left" : "arrow.up.left.and.arrow.down.right", help: maximized ? "Restore Agents size" : "Maximize Agents", height: headerHeight) {
                        minimized = false
                        maximized.toggle()
                    }
                    headerControl("xmark", help: "Hide Agents", height: headerHeight) {
                        workspaceManager.chrome.agentsVisible = false
                    }
                }
            }
            .overlay(Rectangle().stroke(palette.border, lineWidth: 1).allowsHitTesting(false))
            .shadow(color: .black.opacity(0.3), radius: 12, x: -3, y: -3)
            .offset(x: -x, y: -y)
    }

    private func toggleMinimized() {
        if maximized { maximized = false }
        if !minimized { NSApp.keyWindow?.makeFirstResponder(nil) }
        minimized.toggle()
    }

    private func headerControl(_ symbol: String, help: String, height: CGFloat, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: symbol).uiFont(size: 10, weight: .bold)
                .foregroundColor(palette.textDim).frame(width: 28, height: height)
        }
        .buttonStyle(.plain)
        .help(help)
        .accessibilityLabel(help)
    }
}

/// The workspace allows background window dragging. Claim the panel's handles at AppKit
/// hit testing so a mouse-down there starts a panel interaction over any workspace content.
private struct AgentsDragHandle: NSViewRepresentable {
    let onChanged: (CGSize) -> Void
    let onEnded: (CGSize) -> Void
    var onDoubleClick: (() -> Void)? = nil

    func makeNSView(context: Context) -> HandleView { HandleView() }

    func updateNSView(_ view: HandleView, context: Context) {
        view.onChanged = onChanged
        view.onEnded = onEnded
        view.onDoubleClick = onDoubleClick
    }

    final class HandleView: NSView {
        var onChanged: ((CGSize) -> Void)?
        var onEnded: ((CGSize) -> Void)?
        var onDoubleClick: (() -> Void)?
        private var start: NSPoint?
        private var didDrag = false

        override var mouseDownCanMoveWindow: Bool { false }

        override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

        override func mouseDown(with event: NSEvent) {
            start = event.locationInWindow
            didDrag = false
        }

        override func mouseDragged(with event: NSEvent) {
            guard let start else { return }
            didDrag = true
            onChanged?(translation(from: start, to: event.locationInWindow))
        }

        override func mouseUp(with event: NSEvent) {
            guard let start else { return }
            self.start = nil
            if didDrag {
                onEnded?(translation(from: start, to: event.locationInWindow))
            } else if event.clickCount == 2 {
                onDoubleClick?()
            }
        }

        private func translation(from start: NSPoint, to end: NSPoint) -> CGSize {
            // Window coordinates stay fixed as the handle moves. SwiftUI's y-axis points down.
            CGSize(width: end.x - start.x, height: start.y - end.y)
        }
    }
}

/// Keep the same activity previously shown in the workspace toolbar visible while Agents is collapsed.
private struct MinimizedAgentStatus: View {
    @Environment(\.palette) private var palette
    @ObservedObject var monitor: AgentActivityMonitor

    var body: some View {
        HStack(spacing: 6) {
            Text("Agents").uiFont(size: 11, weight: .semibold).foregroundColor(palette.text)
            if let entry = monitor.headline {
                AgentStatusDot(state: entry.activity.state)
                Text(entry.name + ": " + entry.activity.text + (monitor.othersWorking > 0 ? "  +\(monitor.othersWorking)" : ""))
                    .uiFont(size: 10, weight: .medium)
                    .foregroundColor(entry.activity.state == .idle ? palette.textDim : palette.text)
                    .lineLimit(1).truncationMode(.tail)
                    .help(entry.activity.summary)
            }
            Spacer(minLength: 0)
        }
        .padding(.leading, 6)
        .accessibilityElement(children: .combine)
    }
}
