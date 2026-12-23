import SwiftUI
import MarkViewCore

/// Files: the project folder and its linked folders in three views (Icons, List, Tree), with filters and an
/// explicit sort. The rules are in `FileBrowserModel.swift`; this view draws them and keeps the actions
/// (open, create, rename, move, trash, drag and drop, Git, archives).
struct FileTreeView: View {
    @Environment(\.palette) var palette
    @Environment(\.windowCommands) var window
    @EnvironmentObject var projectContext: ProjectContext
    @EnvironmentObject var flow: FeatureFlowCoordinator
    @EnvironmentObject var codeXRay: CodeAndXRayCoordinator
    @EnvironmentObject private var tabs: TabsController
    @EnvironmentObject var fileTree: WorkspaceFileTreeStore
    @EnvironmentObject var git: GitClient
    @EnvironmentObject var requests: WindowRequests
    @EnvironmentObject private var translator: DocumentTranslator
    /// The view and the filter choices of this window; they persist across restarts with its session (AC-5, DEC-008)
    /// and no other window follows them. The sort order persists in the file tree store.
    @WindowStorage(Setting.fileBrowserViewMode) private var storedMode: String
    @WindowStorage(Setting.fileBrowserShowHidden) private var storedShowHidden: Bool
    @WindowStorage(Setting.fileBrowserHideIgnored) private var storedHideIgnored: Bool
    @WindowStorage(Setting.fileBrowserCategory) private var storedCategory: String
    var preferences: FileBrowserPreferences {
        get {
            FileBrowserPreferences(mode: FileBrowserViewMode(rawValue: storedMode) ?? .list, showHidden: storedShowHidden,
                                   hideIgnored: storedHideIgnored, category: FileBrowserCategory(rawValue: storedCategory) ?? .all)
        }
        nonmutating set {
            storedMode = newValue.mode.rawValue
            storedShowHidden = newValue.showHidden
            storedHideIgnored = newValue.hideIgnored
            storedCategory = newValue.category.rawValue
        }
    }
    var preferencesBinding: Binding<FileBrowserPreferences> {
        Binding(get: { preferences }, set: { preferences = $0 })
    }
    /// The name query: the entries of the browsed folder in Icon and List views, the whole workspace in Tree.
    @State var searchText = ""
    /// The folder browsed in Icon and List views; nil is the project folder.
    @State var currentDirectory: URL?
    /// Icon and List views are on the Workspace level, above the project folder and its linked folders (DEC-009).
    @State var atWorkspace = false
    /// Tree view: the open folders (`FileBrowser.key`); the project folder starts open.
    @State var expanded = Set<String>()
    /// The project folder the tree was last opened for, so that it is opened once and a collapse sticks.
    @State var seededRoot: String?
    /// Tree view: the folder New File, dropping on empty space and Move to… start from (the folder last clicked).
    @State var treeAnchor: URL?
    /// Tree view with a query: what the walk of the disk found, and whether a walk is running.
    @State var searchResult: FileBrowserSearchResult?
    @State var isSearching = false
    /// Bumped after this view creates something, so the list (read from disk) redraws.
    @State var listVersion = 0
    @State var cachedDirectoryEntries: [FileBrowserEntry] = []
    @State var cachedTreeRows: [FileBrowserRow] = []
    @State var cachedSearchRows: [FileBrowserRow] = []
    @State var listingMonitors: [ProjectChangeMonitor] = []
    @State var listingRefresh: Task<Void, Never>?
    /// What this view started that is not file work of the window (the .gitignore line): it ends when the view goes away (`AR-19`).
    @State var tasks = TaskBag()
    /// Folder a drag is currently over (highlighted as the drop target).
    @State var dropTarget: URL?
    /// Row shown by "Reveal in File Tree" (highlighted until the next reveal).
    @State var revealedURL: URL?
    /// Rows selected with click, ⌘-click and ⇧-click, for actions on several at once.
    @State var selection = ListSelection<URL>()
    /// The list has keyboard focus: ⌫ moves the selection to the Trash.
    @FocusState var listFocused: Bool

    var mode: FileBrowserViewMode { preferences.mode }
    var projectRootURL: URL? { fileTree.rootNode?.url }
    /// What the window is working on in the background: a document being translated, else the folder being opened or indexed.
    private var backgroundProgress: String? { translator.progress ?? projectContext.indexingProgress }

    /// What an archive action in progress is doing ("Extracting photos.zip…").
    @State var archiveBusy: String?

    // MARK: Body

    var body: some View {
        ScrollViewReader { proxy in
            panel
                .background(palette.bgSidebar)
                .onChange(of: fileTree.rootNode?.url) { _ in resetBrowsingState() }
                .onChange(of: projectContext.linkedFolders) { _ in closeUnlinkedPlaces() }
                .task(id: listingMonitorKey) { installListingMonitors() }
                .task(id: listingKey) { await refreshListings() }
                .task(id: searchResult) { await refreshSearchRows() }
                .task(id: searchKey) { await runTreeSearch() }
                // The tree may have been hidden when the reveal was asked for.
                .onDisappear { listingRefresh?.cancel(); listingMonitors = [] }
                .onAppear {
                    seedTree()
                    reveal(with: proxy)
                }
                .onChange(of: requests.fileTreeRevealRequest) { _ in reveal(with: proxy) }
        }
    }

    var panel: some View {
        VStack(spacing: 0) {
            gitBar
            if projectRootURL != nil { breadcrumbBar }
            toolbar
            if projectRootURL != nil { controls }

            Divider().background(palette.border)

            if projectRootURL != nil {
                browserArea
            } else if let progress = backgroundProgress {
                openingPlaceholder(progress)
            } else {
                noFolderPlaceholder
            }

            // Progress bar
            if let progress = backgroundProgress { progressBar(progress) }
        }
    }

    /// Browsing state belongs to the previous folder.
    private func resetBrowsingState() {
        currentDirectory = nil
        atWorkspace = false
        cachedDirectoryEntries = []
        cachedTreeRows = []
        cachedSearchRows = []
        expanded = []
        seededRoot = nil
        seedTree()
        treeAnchor = nil
        searchText = ""
        revealedURL = nil
    }

    /// An unlinked folder cannot stay browsed or open.
    private func closeUnlinkedPlaces() {
        if let current = currentDirectory, projectContext.containerRoot(for: current) == nil { currentDirectory = nil }
        if let anchor = treeAnchor, projectContext.containerRoot(for: anchor) == nil { treeAnchor = nil }
        expanded = expanded.filter { key in roots.contains { key == $0.key || key.hasPrefix($0.key + "/") } }
    }
}

#Preview {
    let workspace = WorkspaceManager(prompts: AlertPrompts())
    FileTreeView().observingParts(of: workspace)
}
