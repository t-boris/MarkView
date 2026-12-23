import SwiftUI
import MarkViewCore

/// Files: what the views show (places, filters, listings, the Tree search), built from the window's state.
extension FileTreeView {
    // MARK: Model glue

    /// The project folder and the linked folders: the places of the Workspace level.
    var roots: [FileBrowserRoot] {
        guard let project = projectRootURL else { return [] }
        return [FileBrowserRoot(url: project, name: project.lastPathComponent, linkedID: nil)]
            + projectContext.linkedFolders.map { FileBrowserRoot(url: $0.url, name: $0.name, linkedID: $0.id) }
    }

    var filter: FileBrowserFilter {
        FileBrowserFilter(query: searchText, showHidden: preferences.showHidden,
                          hideIgnored: preferences.hideIgnored && git.isGitRepo, category: preferences.category)
    }

    var source: FileBrowserSource {
        let repository = git.isGitRepo ? git.workingDirectory : nil
        let linkedPaths = projectContext.linkedFolders.map { $0.url.standardizedFileURL.path }
        return FileBrowserSource(roots: roots, filter: filter, sort: fileTree.sortOrder, hasViewer: { FileType.hasViewer($0) },
                                 isIgnored: Self.ignoredLookup(root: repository, status: git.repoStatus, linkedPaths: linkedPaths))
    }

    /// Git's ignore list for the project (REQ-001), a value the browser can use off the main thread. Linked folders have no data of
    /// the project's repository; without a repository nothing is ignored.
    private nonisolated static func ignoredLookup(root: URL?, status: GitRepoStatus, linkedPaths: [String]) -> @Sendable (URL, Bool) -> Bool {
        guard let root else { return { _, _ in false } }
        let prefix = root.standardizedFileURL.path + "/"
        return { url, isDirectory in
            let path = url.standardizedFileURL.path
            guard path.hasPrefix(prefix), !linkedPaths.contains(where: { path == $0 || path.hasPrefix($0 + "/") }) else { return false }
            return status.decoration(of: String(path.dropFirst(prefix.count)), isDirectory: isDirectory).state == .ignored
        }
    }

    var sortBinding: Binding<FileTreeSortOrder> {
        Binding(get: { fileTree.sortOrder }, set: { fileTree.sortOrder = $0 })
    }

    /// Where Icon and List views are.
    var location: FileBrowserLocation {
        guard let project = projectRootURL, !atWorkspace else { return .workspace }
        return .folder(currentDirectory ?? project)
    }

    func go(_ target: FileBrowserLocation) {
        switch target {
        case .workspace:
            atWorkspace = true
            currentDirectory = nil
        case .folder(let url):
            atWorkspace = false
            let isProject = projectRootURL.map { FileBrowser.key($0) == FileBrowser.key(url) } ?? false
            currentDirectory = isProject ? nil : url
        }
    }

    /// The folder that New File here, dropping on empty space and Move to… start from: the folder being
    /// browsed; in Tree view the folder last clicked (the folder of the file last clicked), else the project
    /// folder. nil on the Workspace level, where nothing can be created (DEC-009).
    var destination: URL? {
        switch mode {
        case .tree:
            // The folder last clicked, unless it was renamed, moved or trashed since.
            if let anchor = treeAnchor, FileManager.default.fileExists(atPath: anchor.path) { return anchor }
            return projectRootURL
        case .icon, .list:
            if case .folder(let url) = location { return url }
            return nil
        }
    }

    /// Disk listings are built once per relevant state change, away from SwiftUI's render pass.
    var directoryEntries: [FileBrowserEntry] { cachedDirectoryEntries }

    var isTreeSearch: Bool {
        mode == .tree && !searchText.trimmingCharacters(in: .whitespaces).isEmpty
    }

    var treeRows: [FileBrowserRow] {
        if isTreeSearch { return cachedSearchRows }
        return cachedTreeRows
    }

    var listingKey: String {
        let rootIdentity = fileTree.rootNode.map { String(describing: ObjectIdentifier($0)) } ?? ""
        let directory = currentDirectory?.standardizedFileURL.path ?? ""
        let sort = fileTree.sortOrder
        return [searchKey, rootIdentity, directory, String(atWorkspace), mode.rawValue,
                String(describing: sort.field), String(sort.ascending), expanded.sorted().joined(separator: "|")].joined(separator: "#")
    }

    var listingMonitorKey: String {
        [projectContext.searchRootsKey, currentDirectory?.path ?? "", String(atWorkspace), mode.rawValue,
         String(isTreeSearch), expanded.sorted().joined(separator: "|")].joined(separator: "#")
    }

    /// The folders on screen: a change directly inside one of them redraws the list.
    private var watchedDirectories: Set<String> {
        if mode == .tree {
            return Set(expanded.map { URL(fileURLWithPath: $0).standardizedFileURL.resolvingSymlinksInPath().path })
        } else if case .folder(let directory) = location {
            return [directory.standardizedFileURL.resolvingSymlinksInPath().path]
        } else {
            return Set(roots.map { $0.url.standardizedFileURL.resolvingSymlinksInPath().path })
        }
    }

    func installListingMonitors() {
        let watched = watchedDirectories
        let searchAll = isTreeSearch
        listingMonitors = roots.map { root in
            ProjectChangeMonitor(root: root.url, includeGenerated: true, shouldInclude: { path in
                searchAll || watched.contains(path) || watched.contains(URL(fileURLWithPath: path).deletingLastPathComponent().path)
            }) {
                // task: the monitor calls back off the main actor; this hops onto it and replaces `listingRefresh`, the debounced refresh, which is cancelled when the tree disappears
                Task { @MainActor in scheduleListingRefresh() }
            }
        }
    }

    /// Changes on disk redraw the list once, a second after the last one.
    private func scheduleListingRefresh() {
        listingRefresh?.cancel()
        listingRefresh = Task { @MainActor in
            try? await Task.sleep(nanoseconds: 1_000_000_000)
            guard !Task.isCancelled else { return }
            listVersion += 1
        }
    }

    func refreshSearchRows() async {
        guard let result = searchResult else { cachedSearchRows = []; return }
        let snapshot = source
        let worker = Task.detached(priority: .userInitiated) { FileBrowser.searchRows(result, source: snapshot) }
        let rows = await withTaskCancellationHandler(operation: { await worker.value }, onCancel: { worker.cancel() })
        guard !Task.isCancelled else { return }
        cachedSearchRows = rows
        selection.keep(only: selectableURLs)
    }

    func refreshListings() async {
        let snapshot = source, place = location, selectedMode = mode, openFolders = expanded
        let worker = Task.detached(priority: .userInitiated) { () -> ([FileBrowserEntry], [FileBrowserRow]) in
            if selectedMode == .tree { return ([], FileBrowser.treeRows(source: snapshot, expanded: openFolders)) }
            switch place {
            case .workspace: return (FileBrowser.workspaceEntries(source: snapshot, applyQuery: true), [])
            case .folder(let url): return (FileBrowser.listing(of: url, source: snapshot, applyQuery: true), [])
            }
        }
        let result = await withTaskCancellationHandler(operation: { await worker.value }, onCancel: { worker.cancel() })
        guard !Task.isCancelled else { return }
        cachedDirectoryEntries = result.0
        cachedTreeRows = result.1
        selection.keep(only: selectableURLs)
    }

    /// What a click, a range selection and the actions on a selection see, in display order.
    var selectableEntries: [FileBrowserEntry] { mode == .tree ? treeRows.map(\.entry) : directoryEntries }
    var selectableURLs: [URL] { selectableEntries.map(\.url) }

    func linkedFolder(of entry: FileBrowserEntry) -> LinkedFolder? {
        guard let id = entry.root?.linkedID else { return nil }
        return projectContext.linkedFolders.first { $0.id == id }
    }

    /// The path shown in the breadcrumb strip: where Icon and List views are; in Tree view the folder that
    /// new items go to.
    var crumbLocation: FileBrowserLocation {
        mode == .tree ? (destination.map { .folder($0) } ?? .workspace) : location
    }
    var breadcrumbs: [FileBrowserCrumb] { FileBrowser.crumbs(for: crumbLocation, roots: roots) }

    func open(_ crumb: FileBrowserCrumb) {
        if mode == .tree {
            if case .folder(let url) = crumb.location { treeAnchor = url } else { treeAnchor = nil }
        } else {
            go(crumb.location)
        }
    }

    /// Everything that restarts the walk of the disk behind a Tree search.
    var searchKey: String {
        [String(isTreeSearch), searchText, String(preferences.showHidden), String(preferences.hideIgnored),
         preferences.category.rawValue, projectContext.searchRootsKey, String(listVersion),
         String(preferences.hideIgnored ? git.repoStatus.entries.hashValue : 0)].joined(separator: "|")
    }

    /// The first time a project is shown, its folder is open in Tree view.
    func seedTree() {
        guard let project = projectRootURL else { return }
        let key = FileBrowser.key(project)
        guard seededRoot != key else { return }
        seededRoot = key
        expanded.insert(key)
    }

    /// Debounced, cancelled by the next keystroke, and run off the main actor (DEC-001).
    func runTreeSearch() async {
        guard isTreeSearch else {
            searchResult = nil
            isSearching = false
            return
        }
        isSearching = true
        do { try await Task.sleep(nanoseconds: 250_000_000) } catch { return }
        let result = await FileBrowser.searchInBackground(source: source)
        guard !Task.isCancelled else { return }
        searchResult = result
        isSearching = false
    }

    var searchNote: String? {
        guard isTreeSearch else { return nil }
        guard let result = searchResult else { return "Searching the workspace…" }
        var parts = [result.matches.isEmpty ? "No matches in the workspace"
                     : "\(result.matches.count) match\(result.matches.count == 1 ? "" : "es")"]
        if result.truncated { parts.append("more exist — refine the search") }
        if result.unreadableFolders > 0 {
            parts.append("\(result.unreadableFolders) folder\(result.unreadableFolders == 1 ? "" : "s") could not be read")
        }
        return parts.joined(separator: " · ")
    }
}
