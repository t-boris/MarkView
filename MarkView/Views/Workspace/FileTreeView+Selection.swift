import SwiftUI
import MarkViewCore

/// Files: several rows at once, and what a click does.
extension FileTreeView {
    // MARK: - Selection (several rows at once)

    var selectedBackground: Color { palette.accent.opacity(0.3) }

    /// The selected rows in list order; the project folder and the linked folders are never moved or trashed from here.
    var selectedItems: [URL] {
        let entries = selectableEntries
        let places = Set(entries.filter { $0.root != nil }.map(\.url))
        return withoutNested(selection.ordered(entries.map(\.url)).filter { !places.contains($0) })
    }

    /// In Tree view a folder and rows under it can both be selected; trashing, moving or zipping both would act on
    /// the descendants twice (and fail on paths that no longer exist), so only the outermost items stay.
    func withoutNested(_ urls: [URL]) -> [URL] {
        let keys = urls.map(FileBrowser.key)
        return zip(urls, keys).filter { _, key in !keys.contains { $0 != key && key.hasPrefix($0 + "/") } }.map(\.0)
    }

    /// A right-click on a row of a multiple selection acts on the whole selection.
    func isPartOfSelection(_ url: URL) -> Bool { selection.count > 1 && selection.contains(url) }

    /// Click: select it, then act: a folder is entered (Icons, List) or opened/closed (Tree), a file with a viewer
    /// opens, a file without one only stays selected (DEC-005). ⌘-click adds or removes the row, ⇧-click selects
    /// the range from the last click; neither opens anything.
    func click(_ entry: FileBrowserEntry) {
        // The modifiers of the click itself.
        let flags = NSApp.currentEvent?.modifierFlags ?? NSEvent.modifierFlags
        let kind: ListSelection<URL>.Click = flags.contains(.command) ? .toggle : flags.contains(.shift) ? .range : .plain
        selection.click(entry.url, kind, in: selectableURLs)
        listFocused = true
        guard kind == .plain else { return }
        switch mode {
        case .icon, .list:
            if entry.isDirectory { go(.folder(entry.url)) } else { openFile(entry) }
        case .tree:
            if entry.isDirectory {
                treeAnchor = entry.url
                // The folders of a search result stay open: the search shows the way to the matches.
                guard !isTreeSearch else { return }
                if expanded.contains(entry.key) { expanded.remove(entry.key) } else { expanded.insert(entry.key) }
            } else {
                treeAnchor = entry.url.deletingLastPathComponent()
                openFile(entry)
            }
        }
    }

    private func openFile(_ entry: FileBrowserEntry) {
        if entry.hasViewer { window?.openFile(entry.url) }
    }

    /// Bottom bar while several rows are selected.
    var selectionBar: some View {
        HStack(spacing: 8) {
            Text("\(selection.count) selected").uiFont(size: 10, weight: .semibold).foregroundColor(palette.text)
            Spacer()
            Button { window?.presentPDFBook(withoutNested(selection.ordered(selectableURLs))) } label: { Image(systemName: "book.closed").uiFont(size: 11) }
                .buttonStyle(.plain).foregroundColor(palette.textDim).help("Export selected files and folders as a PDF book")
            Button { moveAsking(selectedItems) } label: { Image(systemName: "folder").uiFont(size: 11) }
                .buttonStyle(.plain).foregroundColor(palette.textDim).help("Move to…").disabled(selectedItems.isEmpty)
            Button { trash(selectedItems) } label: { Image(systemName: "trash").uiFont(size: 11) }
                .buttonStyle(.plain).foregroundColor(palette.red).help("Move to Trash (⌫)").disabled(selectedItems.isEmpty)
            Menu { selectionMenu } label: { Image(systemName: "ellipsis.circle").uiFont(size: 11) }
                .menuStyle(.borderlessButton).menuIndicator(.hidden).fixedSize().help("More actions")
            Button { selection.clear() } label: { Image(systemName: "xmark").uiFont(size: 9, weight: .semibold) }
                .buttonStyle(.plain).foregroundColor(palette.textDim).help("Clear the selection")
        }
        .padding(.horizontal, 10).padding(.vertical, 6)
        .background(palette.bgActive)
    }
}
