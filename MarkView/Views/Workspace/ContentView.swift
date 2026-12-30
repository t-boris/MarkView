import SwiftUI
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
    @Environment(\.appFontScale) var appFontScale
    @Environment(\.openWindow) var openWindow
    let windowSessionID: UUID
    @ObservedObject var workspaceManager: WorkspaceManager
    @EnvironmentObject var tabs: TabsController
    @EnvironmentObject var layout: PanelLayout
    @EnvironmentObject var chrome: WindowChrome
    @EnvironmentObject var requests: WindowRequests
    @EnvironmentObject var fileTree: WorkspaceFileTreeStore
    @EnvironmentObject var git: GitClient
    @StateObject var changeReview = ProjectChangeReview()
    @State var showFolderPicker = false
    /// Project Cycle Time summary, opened from the top bar (DEC-002, DEC-006).
    @State var showCycleTime = false
    /// NSWindow hosting this view — lets open-URL notifications target only the
    /// active window instead of racing across all ContentView instances. Held weakly: this state lives in the window's own
    /// view graph, so a strong reference kept a closed window, its view graph and its workspace alive (BUG-138).
    @State var hostWindowRef = WeakWindowRef()
    var hostWindow: NSWindow? { hostWindowRef.window }
    /// Finder name of the open folder, for the window title; nil without a folder.
    @State var workspaceFolderName: String?
    /// Project color identity of the open project folder; nil without one (feature-2, DEC-012).
    @State var projectKey: String?
    @ObservedObject var projectColors = ProjectColorStore.shared
    /// The layout presets of the Layout menu (`AR-33`).
    @ObservedObject var layouts = LayoutCatalog.shared
    @ObservedObject var transparencyStore = ProjectTransparencyStore.shared
    var workspaceTransparency: Double { transparencyStore.value(for: workspaceManager.projectFolder) }
    @State var sessionAttached = false
    @State var restorationComplete = false
    @State var lastFilesTab: UUID?
    @State var welcomeShufflePick = WelcomeBackdrop.randomPick()
    @AppStorage(Setting.openTerminalLinksInApp) var openTerminalLinksInApp: Bool

    var body: some View {
        WindowThemeHost(theme: workspaceManager.theme) { windowContent }
    }

    /// The palette of this window, for the parts of this view that draw with it (its children read it from the environment).
    var palette: AppPalette {
        let transparency = ambientWelcomeScene == nil ? workspaceTransparency : max(0.52, workspaceTransparency)
        return AppPalette(workspaceManager.theme.palette.model, workspaceTransparency: transparency)
    }

    var ambientWelcomeScene: WelcomeBackdrop? {
        guard chrome.showCenter, tabs.activeTab == nil else { return nil }
        let scene = layout.welcomeBackdrop.scene(pick: welcomeShufflePick)
        return scene.ambientDescription == nil ? nil : scene
    }
    private var windowContent: some View {
        takingOpenRequests(carryingWindowIdentity(presentingProjectSheets(presentingDocumentSheets(followingWorkspace(windowLayout)))))
    }

    /// The top bar, the warnings under it and the panes, over the window's backdrop.
    private var windowLayout: some View {
        VStack(spacing: 0) {
            workspaceHeader
            if let projectKey { ProjectColorBand(color: projectColors.color(forKey: projectKey)) }
            IntakeMakingsStrip(flow: workspaceManager.flow)
            if let saveError = tabs.lastSaveError {
                saveErrorBanner(saveError)
            }
            GeometryReader { geometry in
                workspaceSurface(geometry.size)
                    .overlay(alignment: .topTrailing) {
                        AssistantNoticesOverlay(project: questionsProject, height: geometry.size.height).environment(\.palette, palette)
                    }
            }
            AssistantStatusLines(project: questionsProject)
        }
        .background {
            if let scene = ambientWelcomeScene {
                WorkspaceBackdrop(root: nil, backdrop: scene, store: workspaceManager.flow.features)
                    .clipped()
            }
        }
    }

    /// The window's project as the questions of assistants name it.
    var questionsProject: String? { AssistantQuestions.key(of: fileTree.rootNode?.url) }

    private func saveErrorBanner(_ saveError: String) -> some View {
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

    private func workspaceSurface(_ size: CGSize) -> some View {
        let compact = size.width < 1280 * max(1, appFontScale)
        return ZStack(alignment: .bottomTrailing) {
            if ambientWelcomeScene == nil && workspaceTransparency > 0 {
                WorkspaceBackdrop(root: fileTree.rootNode?.url, backdrop: layout.welcomeBackdrop,
                                  store: workspaceManager.flow.features)
            }
            splitPanes(width: size.width, compact: compact)
                .environment(\.palette, palette)
            if chrome.agentsVisible {
                FloatingAgentsView(workspaceManager: workspaceManager, available: size)
            }
        }
        .onAppear {
            chrome.compactLayout = compact
        }
        .onChange(of: compact) { value in
            chrome.compactLayout = value
        }
    }

    private func splitPanes(width: CGFloat, compact: Bool) -> some View {
        let terminalMinimum = min(500, max(300, width - 700))
        return HSplitView {
            if chrome.showFileTree {
                sizedNavigationPane(compact: compact)
            }
            if chrome.showCenter {
                workspaceCenter.frame(minWidth: 400, idealWidth: 500)
            }
            if chrome.terminalVisible {
                rightPane.frame(minWidth: terminalMinimum, idealWidth: max(500, terminalMinimum))
                    .background(RightPanelWidthKeeper(centerVisible: chrome.showCenter, state: workspaceManager.windowUI))
            }
        }
    }

    private func sizedNavigationPane(compact: Bool) -> some View {
        navigationPane
            .frame(minWidth: compact ? 160 : LeftPanelWidth.range.lowerBound,
                   idealWidth: compact ? 190 : LeftPanelWidth.standard,
                   maxWidth: compact ? 240 : .infinity)
            .background { if !compact { LeftPanelWidthKeeper(state: workspaceManager.windowUI) } }
    }
}

#Preview {
    ContentView()
}
