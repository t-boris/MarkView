import SwiftUI
import MarkViewCore

/// Files: the context menus of a folder, a file and a multiple selection.
extension FileTreeView {
    // MARK: Context menus

    @ViewBuilder func folderMenu(_ entry: FileBrowserEntry) -> some View {
        if isPartOfSelection(entry.url) {
            selectionMenu
        } else {
            singleFolderMenu(entry)
        }
    }

    @ViewBuilder private func singleFolderMenu(_ entry: FileBrowserEntry) -> some View {
        let url = entry.url
        let linked = linkedFolder(of: entry)
        let inProject = linked == nil && projectContext.linkedFolder(containing: url) == nil
        // The project folder and the linked folders are places: they are not renamed, moved or excluded from here.
        let isPlace = entry.root != nil
        if let linked {
            Button("Unlink Folder") { projectContext.unlinkFolder(linked.id) }
            Divider()
        } else if inProject {
            if !isPlace {
                exclusionItem(url)
                Divider()
            }
            folderAnalysisItems(url)
            Divider()
        }
        folderCreateItems(url)
        if git.isGitRepo && inProject && !isPlace {
            Divider()
            Button("Stage All in Folder") { stageAllInFolder(url) }
            Button("Add to .gitignore") { addToGitignore(url, isDirectory: true) }
        }
        Divider()
        Button("Compress to .zip") { compress([url]) }
        Divider()
        openElsewhereItems(url, terminalFolder: url)
        if linked == nil && !isPlace {
            Divider()
            changeItems(url)
        }
    }

    @ViewBuilder private func exclusionItem(_ url: URL) -> some View {
        if projectContext.isExcluded(url) {
            Button("Include Folder") { includeFolder(url) }
        } else {
            Button("Exclude Folder") { projectContext.excludeFolder(url) }
        }
    }

    private func includeFolder(_ url: URL) {
        guard let root = fileTree.rootNode?.url else { return }
        let rel = url.path.replacingOccurrences(of: root.path + "/", with: "")
        projectContext.includeFolder(rel)
    }

    @ViewBuilder private func folderAnalysisItems(_ url: URL) -> some View {
        Button { codeXRay.openXRay(for: url) } label: { Label("X-Ray", systemImage: "viewfinder") }
        Button { window?.startInsight(at: url) } label: { Label("Recursive Insight", systemImage: "sparkles") }
        Button { window?.discuss(about: url) } label: { Label("Discuss…", systemImage: "bubble.left.and.text.bubble.right") }
        Button { flow.startResearch(fromFolder: url) } label: { Label("New Research from This Folder…", systemImage: "books.vertical") }
    }

    @ViewBuilder private func folderCreateItems(_ url: URL) -> some View {
        Button("New File...") { createNewFile(in: url) }
        Button { window?.presentPDFBook([url]) } label: { Label("Export PDF Book…", systemImage: "book.closed") }
        if git.isGitRepo { Button("New File (Ignored by Git)...") { createNewFile(in: url, ignored: true) } }
        Button("New Folder...") { createNewFolder(in: url) }
        Button("New Graph Diagram...") { window?.presentGraphCreator(in: url) }
    }

    /// Terminals, Finder and the path, the same for a folder and a file.
    @ViewBuilder private func openElsewhereItems(_ url: URL, terminalFolder: URL) -> some View {
        Button { window?.openTerminal(in: terminalFolder) } label: { Label("Open Terminal Here", systemImage: "terminal") }
        Button("Show in Finder") { NSWorkspace.shared.selectFile(url.path, inFileViewerRootedAtPath: "") }
        Button("Open in Terminal.app") { openTerminal(at: terminalFolder) }
        Button("Copy Path") { copyToPasteboard(url.path) }
    }

    @ViewBuilder private func changeItems(_ url: URL) -> some View {
        Button("Rename…") { rename(url) }
        Button("Move to…") { moveAsking([url]) }
        Button("Move to Trash", role: .destructive) { trash([url]) }
    }

    private func copyToPasteboard(_ text: String) {
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(text, forType: .string)
    }

    /// A file without a viewer (DEC-005) gets Open with Default App and the actions that fit any file; the
    /// ones that read the file as a document (X-Ray, Discuss, Implement, PDF book) are left out.
    @ViewBuilder func fileMenu(_ entry: FileBrowserEntry, gitStatus gs: GitClient.GitFileStatus?, inProject: Bool) -> some View {
        if isPartOfSelection(entry.url) {
            selectionMenu
        } else {
            singleFileMenu(entry, gitStatus: gs, inProject: inProject)
        }
    }

    @ViewBuilder private func singleFileMenu(_ entry: FileBrowserEntry, gitStatus gs: GitClient.GitFileStatus?, inProject: Bool) -> some View {
        let url = entry.url
        if let gs { gitItems(gs) }
        if git.isGitRepo && inProject { Button("Add to .gitignore") { addToGitignore(url, isDirectory: false) } }
        if entry.isUnsupported {
            Button { NSWorkspace.shared.open(url) } label: { Label("Open with Default App", systemImage: "arrow.up.forward.app") }
        } else {
            documentItems(url, inProject: inProject)
        }
        Divider()
        if Archive.isArchive(url) {
            Button("Extract Here") { extractArchive(url, askFolder: false) }
            Button("Extract to…") { extractArchive(url, askFolder: true) }
        }
        Button("Compress to .zip") { compress([url]) }
        Divider()
        openElsewhereItems(url, terminalFolder: url.deletingLastPathComponent())
        Divider()
        changeItems(url)
    }

    @ViewBuilder private func gitItems(_ status: GitClient.GitFileStatus) -> some View {
        if status.isStaged {
            Button("Unstage") { git.unstageFile(status.file) }
        } else {
            Button("Stage") { git.stageFile(status.file) }
        }
        Button("Discard Changes") { git.discardChanges(status.file) }
        Divider()
    }

    /// What reads the file as a document.
    @ViewBuilder private func documentItems(_ url: URL, inProject: Bool) -> some View {
        if inProject { Button { codeXRay.openXRay(for: url) } label: { Label("X-Ray", systemImage: "viewfinder") } }
        if FileType.isHTML(url) {
            Button { window?.openHTML(url) } label: { Label("Open in Browser", systemImage: "safari") }
        }
        Button { window?.discuss(about: url) } label: { Label("Discuss This File…", systemImage: "bubble.left.and.text.bubble.right") }
        if FileType.markdownExtensions.contains(url.pathExtension.lowercased()) {
            Button { window?.startInsight(at: url) } label: { Label("Recursive Insight on This File", systemImage: "sparkles") }
        }
        Menu("New from This Document") {
            ForEach(IntakeKind.allCases) { kind in
                Button(kind.title + "…") { flow.startIntake(kind, fromDocument: url) }
            }
        }
        Button { flow.implementWithAI(url) } label: { Label("Implement with AI", systemImage: "hammer") }
        Button { window?.presentPDFBook([url]) } label: { Label("Export PDF Book…", systemImage: "book.closed") }
    }

    /// Actions on the whole selection (context menu of a selected row, the bar's menu).
    @ViewBuilder var selectionMenu: some View {
        let items = selectedItems
        let changed = items.compactMap { fileGitStatus($0) }
        Button { window?.presentPDFBook(withoutNested(selection.ordered(selectableURLs))) } label: { Label("Export PDF Book…", systemImage: "book.closed") }
        if !items.isEmpty { Button("Move \(items.count) Items to…") { moveAsking(items) } }
        if !changed.isEmpty { stagingItems(changed) }
        if !items.isEmpty {
            Divider()
            Button("Compress \(items.count) Items to .zip") { compress(items) }
            Divider()
            Button("Copy \(items.count) Paths") { copyToPasteboard(items.map(\.path).joined(separator: "\n")) }
            Divider()
            Button("Move \(items.count) Items to Trash", role: .destructive) { trash(items) }
        }
    }

    @ViewBuilder private func stagingItems(_ changed: [GitClient.GitFileStatus]) -> some View {
        Divider()
        if changed.contains(where: { !$0.isStaged }) {
            Button("Stage \(changed.filter { !$0.isStaged }.count)") { changed.filter { !$0.isStaged }.forEach { git.stageFile($0.file) } }
        }
        if changed.contains(where: \.isStaged) {
            Button("Unstage \(changed.filter(\.isStaged).count)") { changed.filter(\.isStaged).forEach { git.unstageFile($0.file) } }
        }
        Button("Discard Changes in \(changed.count)…") { discard(changed) }
    }
}
