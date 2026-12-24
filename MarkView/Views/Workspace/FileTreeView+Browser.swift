import SwiftUI
import MarkViewCore

/// Files: the list itself (List, Icons, Tree), the row that leads up, and "Reveal in File Tree".
extension FileTreeView {
    // MARK: Browser area

    var browserArea: some View {
        VStack(spacing: 0) {
            // Back button (if not at the top)
            if mode != .tree, let up = FileBrowser.parent(of: location, roots: roots) { backRow(up) }
            if let note = searchNote { noteBar(note) }

            ScrollView {
                content
            }
            .focusable()
            .focused($listFocused)
            .onDeleteCommand { trash(selectedItems) }
            .onChange(of: currentDirectory) { _ in selection.clear(); cachedDirectoryEntries = [] }
            .onChange(of: atWorkspace) { _ in selection.clear(); cachedDirectoryEntries = [] }
            .onChange(of: searchText) { _ in selection.keep(only: selectableURLs) }
            .frame(maxHeight: .infinity)
            .contentShape(Rectangle())
            .onDrop(of: [.fileURL], isTargeted: nil) { providers in dropOnEmptySpace(providers) }
            // Right-click on empty space: create in the folder being browsed.
            .contextMenu { emptySpaceMenu }
            .background(palette.bgSidebar)
            if selection.count > 1 { selectionBar }
            if let archiveBusy { archiveBar(archiveBusy) }
        }
    }

    private func dropOnEmptySpace(_ providers: [NSItemProvider]) -> Bool {
        guard let here = destination else { return false }
        return drop(providers, into: here)
    }

    @ViewBuilder private var emptySpaceMenu: some View {
        if let here = destination {
            Button("New File...") { createNewFile(in: here) }
            if git.isGitRepo { Button("New File (Ignored by Git)...") { createNewFile(in: here, ignored: true) } }
            Button("New Folder...") { createNewFolder(in: here) }
            Button("New Graph Diagram...") { window?.presentGraphCreator(in: here) }
            Divider()
        }
        Button("Link Folder…") { projectContext.chooseFoldersToLink() }
        if let here = destination {
            Button { window?.presentPDFBook([here]) } label: { Label("Export This Folder as PDF Book…", systemImage: "book.closed") }
        }
    }

    private func archiveBar(_ activity: String) -> some View {
        HStack(spacing: 6) {
            ProgressView().controlSize(.small).scaleEffect(0.6).frame(width: 12, height: 12)
            Text(activity).uiFont(size: 10).foregroundColor(palette.text)
            Spacer()
        }.padding(.horizontal, 10).padding(.vertical, 4).background(palette.bgActive)
    }

    @ViewBuilder var content: some View {
        switch mode {
        case .list: listContent
        case .icon: iconContent
        case .tree: treeContent
        }
    }

    @ViewBuilder private var listContent: some View {
        let entries = directoryEntries
        if entries.isEmpty {
            emptyNote
        } else {
            LazyVStack(alignment: .leading, spacing: 0) {
                ForEach(entries) { entry in entryRow(entry) }
            }
        }
    }

    @ViewBuilder private var iconContent: some View {
        let entries = directoryEntries
        if entries.isEmpty {
            emptyNote
        } else {
            LazyVGrid(columns: [GridItem(.adaptive(minimum: 74, maximum: 120), spacing: 4, alignment: .top)], spacing: 6) {
                ForEach(entries) { entry in iconCell(entry) }
            }
            .padding(8)
        }
    }

    @ViewBuilder private var treeContent: some View {
        let rows = treeRows
        if rows.isEmpty && !isSearching {
            emptyNote
        } else {
            LazyVStack(alignment: .leading, spacing: 0) {
                ForEach(rows) { row in entryRow(row.entry, tree: row) }
            }
        }
    }

    @ViewBuilder private func entryRow(_ entry: FileBrowserEntry, tree: FileBrowserRow? = nil) -> some View {
        if entry.isDirectory { folderRow(entry, tree: tree) } else { fileRow(entry, tree: tree) }
    }

    private var emptyNote: some View {
        Text(filter.isActive ? "Nothing matches the filters" : "This folder is empty")
            .uiFont(size: 11)
            .foregroundColor(palette.textDim)
            .frame(maxWidth: .infinity)
            .padding(.top, 24)
    }

    private func noteBar(_ text: String) -> some View {
        HStack(spacing: 6) {
            if isSearching { ProgressView().controlSize(.small).scaleEffect(0.6).frame(width: 12, height: 12) }
            Text(text).uiFont(size: 10).foregroundColor(palette.textDim).lineLimit(2)
            Spacer()
        }
        .padding(.horizontal, 10).padding(.vertical, 4)
        .background(palette.bgSidebar)
    }

    /// ".." row: the parent folder, or the Workspace level from the root of a place.
    private func backRow(_ up: FileBrowserLocation) -> some View {
        var upFolder: URL?
        if case .folder(let url) = up { upFolder = url }
        return VStack(spacing: 0) {
            HStack(spacing: 6) {
                Image(systemName: "arrow.left")
                    .uiFont(size: 10, weight: .semibold)
                    .foregroundColor(palette.blue)
                Text(upFolder == nil ? "Workspace" : "..")
                    .uiFont(size: 12, weight: .medium)
                    .foregroundColor(palette.blue)
                Spacer()
            }
            .padding(.horizontal, 10).padding(.vertical, 5)
            .contentShape(Rectangle())
            .onTapGesture { go(up) }
            .background(upFolder.map { dropTarget == $0 } == true ? palette.blue.opacity(0.25) : palette.bgSidebar)
            .onDrop(of: upFolder == nil ? [] : [.fileURL], isTargeted: upFolder.map(dropBinding)) { providers in
                guard let upFolder else { return false }
                return drop(providers, into: upFolder)
            }
            .accessibilityLabel(upFolder == nil ? "Up to the Workspace level" : "Up to the parent folder")
            .accessibilityAddTraits(.isButton)
            Divider().background(palette.border).opacity(0.5)
        }
    }

    /// "Reveal in File Tree": show the item's folder (Tree: open its ancestors), clear the name query, switch
    /// off only the filter choices that would hide it (DEC-008), scroll to the item and highlight it. An item
    /// not on disk (a terminal or X-Ray tab) shows its nearest existing folder.
    func reveal(with proxy: ScrollViewProxy) {
        guard let request = requests.fileTreeRevealRequest,
              let projectRoot = projectRootURL?.standardizedFileURL else { return }
        requests.fileTreeRevealRequest = nil
        let requested = request.standardizedFileURL
        // The project, or the linked folder, the item is in (Task 59).
        guard let root = projectContext.containerRoot(for: requested)?.standardizedFileURL else { return }
        let target = nearestExisting(requested, under: root)
        relaxFilters(toShow: target)
        searchText = ""
        revealedURL = target.path == projectRoot.path ? nil : target
        showLocation(of: target, projectRoot: projectRoot)
        guard target.path != projectRoot.path else { return }
        // After the list of the new folder is laid out.
        let id = FileBrowser.key(target)
        DispatchQueue.main.async {
            withAnimation(.easeInOut(duration: 0.2)) { proxy.scrollTo(id, anchor: .center) }
        }
    }

    private func nearestExisting(_ url: URL, under root: URL) -> URL {
        var target = url
        while target.path != root.path, !FileManager.default.fileExists(atPath: target.path) {
            target = target.deletingLastPathComponent()
        }
        return target
    }

    private func relaxFilters(toShow target: URL) {
        let relaxed = FileBrowser.relaxing(filter, toShow: target, source: source)
        preferences.showHidden = relaxed.showHidden
        preferences.hideIgnored = relaxed.hideIgnored
        preferences.category = relaxed.category
    }

    /// Opens what has to be open, or goes to the folder, for `target` to be listed.
    private func showLocation(of target: URL, projectRoot: URL) {
        let isPlace = roots.contains { $0.key == FileBrowser.key(target) }
        switch mode {
        case .tree:
            expanded.formUnion(FileBrowser.ancestors(of: target, roots: roots).map(FileBrowser.key))
            treeAnchor = isPlace ? target : target.deletingLastPathComponent()
        case .icon, .list:
            if target.path == projectRoot.path {
                go(.folder(projectRoot))
            } else if isPlace {
                // A linked folder's root is a row of the Workspace level.
                go(.workspace)
            } else {
                go(.folder(target.deletingLastPathComponent()))
            }
        }
    }
}
