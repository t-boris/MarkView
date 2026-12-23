import SwiftUI
import MarkViewCore

/// Files: how one folder or file looks, as a row or an icon cell, and how it is dragged.
extension FileTreeView {
    // MARK: - Formatting

    /// "now", "5m", "3h", "2d", "4w", "2025-03-01".
    private func shortDate(_ date: Date?) -> String {
        guard let date else { return "" }
        let seconds = Date().timeIntervalSince(date)
        switch seconds {
        case ..<60: return "now"
        case ..<3600: return "\(Int(seconds / 60))m"
        case ..<86_400: return "\(Int(seconds / 3600))h"
        case ..<(86_400 * 14): return "\(Int(seconds / 86_400))d"
        case ..<(86_400 * 60): return "\(Int(seconds / (86_400 * 7)))w"
        default:
            let f = DateFormatter(); f.dateFormat = "yyyy-MM-dd"
            return f.string(from: date)
        }
    }

    /// "512 B", "14 KB", "2.3 MB".
    private func sizeLabel(_ bytes: Int) -> some View {
        Text(ByteCountFormatter.string(fromByteCount: Int64(bytes), countStyle: .file))
            .uiFont(size: 9, design: .monospaced)
            .foregroundColor(palette.textDim)
            .lineLimit(1)
            .help("\(bytes.formatted()) bytes")
    }

    private func dateLabel(_ date: Date?) -> some View {
        Text(shortDate(date))
            .uiFont(size: 9, design: .monospaced)
            .foregroundColor(palette.textDim)
            .help(date.map { DateFormatter.localizedString(from: $0, dateStyle: .medium, timeStyle: .short) } ?? "")
    }


    // MARK: - Row Views

    /// Background of a row or cell: drop target, selection, or the item "Reveal in File Tree" showed.
    private func rowBackground(_ url: URL, isFolder: Bool) -> Color {
        if isFolder && dropTarget == url { return palette.blue.opacity(0.25) }
        if selection.contains(url) { return selectedBackground }
        if revealedURL == url { return palette.blue.opacity(0.18) }
        return Color.clear
    }

    /// The arrow in front of a Tree folder.
    private func disclosure(_ row: FileBrowserRow) -> some View {
        Image(systemName: row.isExpanded ? "chevron.down" : "chevron.right")
            .uiFont(size: 8, weight: .semibold)
            .foregroundColor(palette.textDim)
            .frame(width: 10)
            .opacity(row.isExpandable ? 1 : 0)
    }

    /// A folder's symbol and tint; a linked folder has its own symbol.
    private func folderSymbol(for entry: FileBrowserEntry, linked: LinkedFolder?) -> (String, Color) {
        (linked == nil ? "folder.fill" : "folder.fill.badge.gearshape",
         entry.isHidden ? palette.textDim : (entry.root?.isProject == true ? palette.blue : palette.yellow))
    }

    /// Excluded, ignored by Git, without a viewer, or (in a Tree search) not a match itself: drawn fainter.
    private func dimming(_ deco: GitDecoration, isExcluded: Bool = false, isUnsupported: Bool = false, isMatch: Bool? = nil) -> Double {
        if isExcluded { return 0.4 }
        if deco.state == .ignored { return 0.5 }
        if isUnsupported { return 0.7 }
        return isMatch == false ? 0.6 : 1
    }

    /// A folder row; `linked` marks a folder linked to the project (Task 59): shown with its
    /// location, unlinked from its menu, outside the project's own X-Ray, git and exclusions.
    /// `tree` is set in Tree view: the row is indented and has a disclosure arrow instead of the date.
    func folderRow(_ entry: FileBrowserEntry, tree: FileBrowserRow? = nil) -> some View {
        let url = entry.url
        let linked = linkedFolder(of: entry)
        let inProject = linked == nil && projectContext.linkedFolder(containing: url) == nil
        let deco = inProject ? gitDecoration(url, isDirectory: true) : GitDecoration()
        let (icon, color) = folderSymbol(for: entry, linked: linked)
        return HStack(spacing: 6) {
            if let tree { disclosure(tree) }
            Image(systemName: icon)
                .uiFont(size: 11)
                .foregroundColor(color)
            Text(entry.name)
                .uiFont(size: 11)
                .foregroundColor(palette.text)
                .lineLimit(1)
            if let linked { linkedLocation(linked) }
            Spacer()
            if tree == nil { dateLabel(entry.modified) }
            changesInside(deco)
            if tree == nil {
                Image(systemName: "chevron.right")
                    .uiFont(size: 9)
                    .foregroundColor(palette.textDim)
            }
        }
        .padding(.leading, CGFloat(tree?.depth ?? 0) * 14)
        .padding(.horizontal, 8).padding(.vertical, 3)
        .contentShape(Rectangle())
        .help(linked.map { "Linked folder: \($0.path)" } ?? "")
        .onTapGesture { click(entry) }
        .modifier(PlaceAwareDrag(isPlace: entry.root != nil, item: { dragItem(url) }))
        .background(rowBackground(url, isFolder: true))
        .onDrop(of: [.fileURL], isTargeted: dropBinding(url)) { providers in drop(providers, into: url) }
        .opacity(dimming(deco, isExcluded: projectContext.isExcluded(url), isMatch: tree?.isMatch))
        .contextMenu { folderMenu(entry) }
        .accessibilityElement(children: .combine)
        .accessibilityLabel("Folder \(entry.name)")
        .accessibilityValue(tree.map { $0.isExpanded ? "expanded" : "collapsed" } ?? "")
        .accessibilityAddTraits(.isButton)
    }

    /// Where a linked folder lives, after its name.
    @ViewBuilder private func linkedLocation(_ linked: LinkedFolder) -> some View {
        Image(systemName: "link").uiFont(size: 8).foregroundColor(palette.cyan)
        Text(linked.url.deletingLastPathComponent().path.replacingOccurrences(of: NSHomeDirectory(), with: "~"))
            .uiFont(size: 9).foregroundColor(palette.textDim).lineLimit(1).truncationMode(.head)
    }

    /// The count of changed files inside a folder.
    @ViewBuilder private func changesInside(_ deco: GitDecoration) -> some View {
        if deco.inside > 0, let state = deco.state {
            HStack(spacing: 2) {
                Circle().fill(gitColor(state)).frame(width: 6, height: 6)
                Text("\(deco.inside)").uiFont(size: 8, weight: .medium).foregroundColor(gitColor(state))
            }
            .help(deco.detail)
        }
    }

    func fileRow(_ entry: FileBrowserEntry, tree: FileBrowserRow? = nil) -> some View {
        let url = entry.url
        let inProject = projectContext.linkedFolder(containing: url) == nil
        let gitStatus = inProject ? fileGitStatus(url) : nil
        let deco = inProject ? gitDecoration(url, isDirectory: false) : GitDecoration()
        let (icon, color) = fileIcon(for: entry)
        return HStack(spacing: 4) {
            if tree != nil { Color.clear.frame(width: 10 + 6, height: 1) }
            Image(systemName: icon).uiFont(size: 11).foregroundColor(color).frame(width: 16)
            Text(url.lastPathComponent).uiFont(size: 11).foregroundColor(deco.state.map(gitColor) ?? palette.text).lineLimit(1)
            Spacer()
            if tree == nil { sizeAndDate(entry) }
            statusLetter(deco)
        }
        .opacity(dimming(deco, isUnsupported: entry.isUnsupported, isMatch: tree?.isMatch))
        .padding(.leading, CGFloat(tree?.depth ?? 0) * 14)
        .padding(.horizontal, 8).padding(.vertical, 2)
        .background(rowBackground(url, isFolder: false))
        .contentShape(Rectangle())
        .onTapGesture { click(entry) }
        .onDrag { dragItem(url) }
        .contextMenu { fileMenu(entry, gitStatus: gitStatus, inProject: inProject) }
        .help(entry.isUnsupported ? "MarkView has no viewer for this file. Right-click for Open with Default App." : "")
        .accessibilityElement(children: .combine)
        .accessibilityLabel(entry.isUnsupported ? "File \(entry.name), no viewer" : "File \(entry.name)")
        .accessibilityAddTraits(.isButton)
    }

    @ViewBuilder private func sizeAndDate(_ entry: FileBrowserEntry) -> some View {
        if let size = entry.size { sizeLabel(size) }
        dateLabel(entry.modified)
    }

    @ViewBuilder private func statusLetter(_ deco: GitDecoration) -> some View {
        if let state = deco.state, state != .ignored {
            Text(state.letter)
                .uiFont(size: 9, weight: deco.staged ? .heavy : .bold, design: .monospaced)
                .foregroundColor(gitColor(state))
                .frame(width: 12)
                .help(deco.detail)
        }
    }

    /// One cell of the Icons view.
    func iconCell(_ entry: FileBrowserEntry) -> some View {
        let url = entry.url
        let linked = linkedFolder(of: entry)
        let inProject = linked == nil && projectContext.linkedFolder(containing: url) == nil
        let deco = inProject ? gitDecoration(url, isDirectory: entry.isDirectory) : GitDecoration()
        let (icon, color): (String, Color) = entry.isDirectory ? folderSymbol(for: entry, linked: linked) : fileIcon(for: entry)
        return VStack(spacing: 3) {
            Image(systemName: icon).uiFont(size: 26).foregroundColor(color).frame(height: 32)
            Text(entry.name)
                .uiFont(size: 10)
                .foregroundColor(deco.state.map(gitColor) ?? palette.text)
                .lineLimit(2)
                .multilineTextAlignment(.center)
                .frame(maxWidth: .infinity)
        }
        .padding(.vertical, 6).padding(.horizontal, 3)
        .frame(maxWidth: .infinity)
        .background(RoundedRectangle(cornerRadius: 6).fill(rowBackground(url, isFolder: entry.isDirectory)))
        .contentShape(Rectangle())
        .opacity(dimming(deco, isExcluded: projectContext.isExcluded(url), isUnsupported: entry.isUnsupported))
        .help(cellHelp(entry, linked: linked))
        .onTapGesture { click(entry) }
        .modifier(PlaceAwareDrag(isPlace: entry.root != nil, item: { dragItem(url) }))
        .onDrop(of: entry.isDirectory ? [.fileURL] : [], isTargeted: dropBinding(url)) { providers in drop(providers, into: url) }
        .contextMenu { cellMenu(entry, inProject: inProject) }
        .accessibilityElement(children: .combine)
        .accessibilityLabel(entry.isDirectory ? "Folder \(entry.name)" : "File \(entry.name)")
        .accessibilityAddTraits(.isButton)
    }

    private func cellHelp(_ entry: FileBrowserEntry, linked: LinkedFolder?) -> String {
        if let linked { return "Linked folder: \(linked.path)" }
        return entry.isUnsupported ? "\(entry.name) — no viewer in MarkView" : entry.name
    }

    @ViewBuilder private func cellMenu(_ entry: FileBrowserEntry, inProject: Bool) -> some View {
        if entry.isDirectory {
            folderMenu(entry)
        } else {
            fileMenu(entry, gitStatus: inProject ? fileGitStatus(entry.url) : nil, inProject: inProject)
        }
    }

    /// The symbol and tint of each type of file that has a viewer.
    private static let typeIcons: [FileType: (String, KeyPath<AppPalette, Color>)] = [
        .json: ("curlybraces", \.green),
        .xml: ("chevron.left.forwardslash.chevron.right", \.orange),
        .yaml: ("list.bullet.indent", \.purple),
        .canvas: ("rectangle.3.group", \.yellow),
        .pdf: ("doc.richtext", \.orange),
        .markdown: ("doc.text", \.blue),
        .code: ("curlybraces.square", \.cyan),
        .table: ("tablecells", \.green),
        .parquet: ("square.stack.3d.up", \.purple),
        .sqlite: ("cylinder", \.yellow),
        .log: ("list.bullet.rectangle", \.textDim),
    ]

    private func fileIcon(for entry: FileBrowserEntry) -> (String, Color) {
        let url = entry.url
        // No viewer (DEC-005): a plain document, not one of the typed icons.
        if entry.isUnsupported { return ("doc", palette.textDim) }
        if Archive.isArchive(url) { return ("archivebox", palette.yellow) }
        guard let icon = Self.typeIcons[FileType.from(url: url)] else { return ("doc", palette.textDim) }
        return (icon.0, palette[keyPath: icon.1])
    }

    /// What Git says about a path of the project, for the icon, colour and count in its row.
    private func gitDecoration(_ url: URL, isDirectory: Bool) -> GitDecoration {
        guard git.isGitRepo, let root = git.workingDirectory else { return GitDecoration() }
        let prefix = root.standardizedFileURL.path + "/"
        let path = url.standardizedFileURL.path
        guard path.hasPrefix(prefix) else { return GitDecoration() }
        return git.repoStatus.decoration(of: String(path.dropFirst(prefix.count)), isDirectory: isDirectory)
    }

    private func gitColor(_ state: GitFileState) -> Color {
        switch state {
        case .modified, .typeChanged: return palette.orange
        case .added, .copied, .untracked: return palette.green
        case .deleted, .conflicted: return palette.red
        case .renamed: return palette.blue
        case .ignored, .tracked: return palette.textDim
        }
    }

    // MARK: - Drag and drop

    /// A dragged tree item: the file URL (moving within the tree, other apps) plus its
    /// path as text, as dragging it into the editor always provided.
    private func dragItem(_ url: URL) -> NSItemProvider {
        let item = NSItemProvider(object: url as NSURL)
        item.registerObject(url.path as NSString, visibility: .all)
        return item
    }

    func dropBinding(_ url: URL) -> Binding<Bool> {
        Binding(get: { dropTarget == url }, set: { dropTarget = $0 ? url : (dropTarget == url ? nil : dropTarget) })
    }
}


/// `onDrag` for everything except the places of the Workspace level: dragging the project folder or a linked folder
/// onto another place would copy the whole folder tree.
private struct PlaceAwareDrag: ViewModifier {
    let isPlace: Bool
    let item: () -> NSItemProvider

    @ViewBuilder func body(content: Content) -> some View {
        if isPlace { content } else { content.onDrag(item) }
    }
}
