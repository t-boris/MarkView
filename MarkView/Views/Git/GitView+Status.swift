import SwiftUI
import AppKit

// MARK: - Repository status

extension GitView {
    // MARK: - Repository status

    private var visibleGroups: [GitStatusGroup] {
        GitStatusGroup.allCases.filter { group in
            switch group {
            case .ignored: return git.showIgnored
            case .tracked: return git.showTracked
            default: return true
            }
        }
    }

    private func matches(_ path: String) -> Bool {
        filter.isEmpty || path.localizedCaseInsensitiveContains(filter)
    }

    private func paths(in group: GitStatusGroup) -> [String] {
        group == .tracked ? git.cleanTracked.filter(matches) : git.repoStatus.entries(in: group).map(\.path).filter(matches)
    }

    var changedFilesView: some View {
        VStack(spacing: 0) {
            statusSummary
            if showsCleanTree {
                cleanTreeRow
            } else {
                statusList
            }

            if let error = git.lastError {
                errorRow(error)
            }
        }
    }

    private var showsCleanTree: Bool {
        let clean = git.repoStatus.entries.allSatisfy { $0.special == .ignored }
        return clean && !git.showIgnored && !git.showTracked
    }

    private var cleanTreeRow: some View {
        HStack {
            Image(systemName: "checkmark.circle").uiFont(size: 10).foregroundColor(palette.green)
            Text("Working tree clean").uiFont(size: 10).foregroundColor(palette.textDim)
            Spacer()
        }.padding(.horizontal, 10).padding(.vertical, 6)
    }

    private var statusList: some View {
        ScrollView {
            LazyVStack(alignment: .leading, spacing: 1) {
                ForEach(visibleGroups) { group in groupSection(group) }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(listHeightReader)
        }
        .frame(minHeight: min(max(listHeight, 1), 260), maxHeight: .infinity)
    }

    private var listHeightReader: some View {
        GeometryReader { proxy in
            Color.clear.onAppear { listHeight = proxy.size.height }
                .onChange(of: proxy.size.height) { listHeight = $0 }
        }
    }

    private func errorRow(_ error: String) -> some View {
        HStack(alignment: .top, spacing: 4) {
            Image(systemName: "exclamationmark.triangle").uiFont(size: 9).foregroundColor(palette.red)
            Text(error).uiFont(size: 9).foregroundColor(palette.red).lineLimit(6)
                .textSelection(.enabled).fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: 0)
            Button(action: { git.lastError = nil }) {
                Image(systemName: "xmark").uiFont(size: 8).foregroundColor(palette.textDim)
            }.buttonStyle(.plain)
        }.padding(.horizontal, 10).padding(.vertical, 4).background(palette.red.opacity(0.1))
    }

    /// Counts per group, where the branch stands against its upstream, and what to list besides changes.
    private var statusSummary: some View {
        let status = git.repoStatus
        return VStack(alignment: .leading, spacing: 4) {
            countsRow(status)
            listOptionsRow(status)
            TextField("Filter paths", text: $filter).textFieldStyle(.plain).uiFont(size: 10)
                .padding(.horizontal, 6).padding(.vertical, 3).background(palette.bgInput).cornerRadius(4)
        }
        .padding(.horizontal, 10).padding(.vertical, 5)
    }

    private func countsRow(_ status: GitRepoStatus) -> some View {
        HStack(spacing: 8) {
            ForEach([GitStatusGroup.conflicts, .staged, .changes, .untracked], id: \.self) { group in
                groupCount(group, count: status.count(group))
            }
            Spacer(minLength: 0)
            upstreamLabel(status)
            if git.stashCount > 0 {
                Text("\(git.stashCount) stash").uiFont(size: 9).foregroundColor(palette.textDim)
            }
        }
    }

    @ViewBuilder
    private func groupCount(_ group: GitStatusGroup, count: Int) -> some View {
        if count > 0 || group != .conflicts {
            Text("\(count) \(group.rawValue.lowercased())").uiFont(size: 9, weight: .medium)
                .foregroundColor(count == 0 ? palette.textDim : color(for: group))
        }
    }

    @ViewBuilder
    private func upstreamLabel(_ status: GitRepoStatus) -> some View {
        if status.upstream != nil {
            Text("↑\(status.ahead) ↓\(status.behind)").uiFont(size: 9, weight: .medium, design: .monospaced)
                .foregroundColor(status.behind > 0 ? palette.orange : palette.textDim)
                .help(upstreamHelp(status))
        } else if !status.head.isEmpty {
            Text("no upstream").uiFont(size: 9).foregroundColor(palette.textDim)
        }
    }

    private func upstreamHelp(_ status: GitRepoStatus) -> String {
        status.behind > 0 ? "\(status.behind) commit(s) on \(status.upstream ?? "") not here yet: pull before pushing"
            : "Ahead of \(status.upstream ?? "") by \(status.ahead) commit(s)"
    }

    private func listOptionsRow(_ status: GitRepoStatus) -> some View {
        HStack(spacing: 8) {
            Toggle("Ignored", isOn: $git.showIgnored).toggleStyle(.checkbox)
                .help("List the paths Git ignores (.gitignore)")
            Toggle("Tracked", isOn: $git.showTracked).toggleStyle(.checkbox)
                .help("List the files Git tracks that have no change")
            Spacer(minLength: 0)
            if status.count(.changes) + status.count(.untracked) > 0 {
                Button("Stage All Changes") { git.stageAll() }.uiFont(size: 9).buttonStyle(.plain).foregroundColor(palette.blue)
            }
        }
        .uiFont(size: 9)
    }

    @ViewBuilder
    private func groupSection(_ group: GitStatusGroup) -> some View {
        let list = paths(in: group)
        if !list.isEmpty || (group == .ignored || group == .tracked) {
            groupHeader(group, list)
            if !list.isEmpty && hasBulkAction(group) {
                bulkStageRow(group, list)
            }
            if group == .conflicts && !list.isEmpty {
                conflictsRow
            }
            if !collapsed.contains(group) {
                groupRows(group, list)
            }
        }
    }

    private func groupHeader(_ group: GitStatusGroup, _ list: [String]) -> some View {
        Button(action: { toggleCollapsed(group) }) {
            HStack(spacing: 4) {
                Image(systemName: collapsed.contains(group) ? "chevron.right" : "chevron.down").uiFont(size: 8).frame(width: 10)
                Text("\(group.rawValue) (\(list.count))").uiFont(size: 10, weight: .bold)
                Spacer()
            }.foregroundColor(color(for: group))
        }
        .buttonStyle(.plain).padding(.horizontal, 10).padding(.top, 4)
        .help(help(for: group))
        .contextMenu { groupMenu(group, list) }
    }

    private func toggleCollapsed(_ group: GitStatusGroup) {
        if collapsed.contains(group) { collapsed.remove(group) } else { collapsed.insert(group) }
    }

    private func hasBulkAction(_ group: GitStatusGroup) -> Bool {
        group == .changes || group == .untracked || group == .staged
    }

    private func bulkStageRow(_ group: GitStatusGroup, _ list: [String]) -> some View {
        HStack {
            Spacer()
            Button(bulkStageTitle(group)) {
                if group == .staged { git.unstage(list) } else { git.stage(list) }
            }
            .buttonStyle(.plain).uiFont(size: 9, weight: .medium).foregroundColor(palette.blue)
            .disabled(git.isOperating || git.activity != nil)
        }.padding(.horizontal, 10)
    }

    private func bulkStageTitle(_ group: GitStatusGroup) -> String {
        let scope = filter.isEmpty ? "All" : "Filtered"
        return group == .staged ? "Unstage \(scope)" : "Stage \(scope)"
    }

    private var conflictsRow: some View {
        HStack(spacing: 6) {
            Button(action: { flow.resolveConflictsWithAI() }) {
                Label("Resolve with AI", systemImage: "sparkles").uiFont(size: 10, weight: .medium)
            }
            .buttonStyle(.borderedProminent).tint(palette.blue).controlSize(.small)
            .help("Hand the conflicted files to the assistant: it resolves and stages them, you review and commit")
            Text(git.operationInProgress.map { "\($0) in progress" } ?? "").uiFont(size: 9).foregroundColor(palette.textDim)
            Spacer(minLength: 0)
        }.padding(.horizontal, 10).padding(.vertical, 2)
    }

    private func groupRows(_ group: GitStatusGroup, _ list: [String]) -> some View {
        ForEach(entries(in: group, listed: list)) { entry in
            // The group is part of the identity: a file that moves between groups is a new row.
            fileRow(entry, group: group).id(group.rawValue + ":" + entry.path)
        }
    }

    private func entries(in group: GitStatusGroup, listed list: [String]) -> [GitStatusEntry] {
        group == .tracked ? list.map { GitStatusEntry(path: $0) } : git.repoStatus.entries(in: group).filter { matches($0.path) }
    }

    @ViewBuilder
    private func groupMenu(_ group: GitStatusGroup, _ list: [String]) -> some View {
        switch group {
        case .changes, .untracked:
            Button("Stage All \(group.rawValue)") { git.stage(list) }
            Button("Commit All \(group.rawValue)…") { commitPaths(list) }
        case .staged:
            Button("Unstage All") { git.unstage(list) }
        default:
            EmptyView()
        }
    }

    private func help(for group: GitStatusGroup) -> String {
        switch group {
        case .conflicts: return "Unmerged paths: fix them, then stage to mark them resolved"
        case .staged: return "In the index: part of the next commit"
        case .changes: return "Tracked files changed in the work tree, not staged"
        case .untracked: return "New files Git does not track yet"
        case .ignored: return "Paths matched by .gitignore (a directory counts as one entry)"
        case .tracked: return "Files Git tracks that have no change"
        }
    }

    private func color(for group: GitStatusGroup) -> Color {
        switch group {
        case .conflicts: return palette.red
        case .staged: return palette.green
        case .changes: return palette.orange
        case .untracked: return palette.blue
        case .ignored, .tracked: return palette.textDim
        }
    }

    private func color(for state: GitFileState) -> Color {
        switch state {
        case .modified, .typeChanged: return palette.orange
        case .added, .copied: return palette.green
        case .deleted, .conflicted: return palette.red
        case .renamed: return palette.blue
        case .untracked: return palette.blue
        case .ignored, .tracked: return palette.textDim
        }
    }

    private func fileRow(_ entry: GitStatusEntry, group: GitStatusGroup) -> some View {
        let selection = group.rawValue + ":" + entry.path
        return HStack(spacing: 6) {
            stageToggle(entry.path, group: group)
            stateLetter(entry, group: group)
            pathButton(entry, group: group, selection: selection)

            Spacer(minLength: 0)

            if !entry.isDirectory && entry.state(in: group) != .deleted && group != .conflicts || group == .conflicts {
                openButton(entry.path)
            }
            if group == .changes {
                discardButton(entry.path)
            }
        }
        .padding(.horizontal, 10).padding(.vertical, 3)
        .background(selectedFile == selection ? palette.bgActive : Color.clear)
        .contentShape(Rectangle())
        .contextMenu { rowMenu(entry, group: group) }
    }

    @ViewBuilder
    private func stageToggle(_ path: String, group: GitStatusGroup) -> some View {
        switch group {
        case .staged:
            Button(action: { git.unstageFile(path) }) {
                Image(systemName: "checkmark.square.fill").uiFont(size: 10).foregroundColor(palette.green)
            }.buttonStyle(.plain).help("Unstage")
        case .changes, .untracked, .conflicts:
            Button(action: { git.stageFile(path) }) {
                Image(systemName: "square").uiFont(size: 10).foregroundColor(palette.textDim)
            }.buttonStyle(.plain).help(group == .conflicts ? "Mark as resolved (stage)" : "Stage")
        case .ignored, .tracked:
            Color.clear.frame(width: 10, height: 10)
        }
    }

    private func stateLetter(_ entry: GitStatusEntry, group: GitStatusGroup) -> some View {
        let state = group == .tracked ? .tracked : entry.state(in: group) ?? .tracked
        return Text(state.letter).uiFont(size: 9, weight: .bold, design: .monospaced)
            .foregroundColor(color(for: state)).frame(width: 12).help(state.title)
    }

    private func pathButton(_ entry: GitStatusEntry, group: GitStatusGroup, selection: String) -> some View {
        let dim = group == .ignored || group == .tracked
        return Button(action: { select(entry, group: group, selection: selection) }) {
            Text(entry.origin.map { "\($0) → \(entry.path)" } ?? entry.path)
                .uiFont(size: 10).foregroundColor(dim ? palette.textDim : palette.text)
                .italic(group == .ignored).lineLimit(1).truncationMode(.middle)
        }.buttonStyle(.plain)
    }

    /// Selects a row: a changed file shows its diff, another file opens.
    private func select(_ entry: GitStatusEntry, group: GitStatusGroup, selection: String) {
        selectedFile = selection
        diffText = ""
        if group == .staged || group == .changes || (group == .untracked && !entry.isDirectory) {
            diffRequest = DiffRequest(selection: selection, path: entry.path, staged: group == .staged, untracked: group == .untracked)
        } else if !entry.isDirectory {
            openFile(entry.path)
        }
    }

    private func openButton(_ path: String) -> some View {
        Button(action: { openFile(path) }) {
            Image(systemName: "doc.text").uiFont(size: 8).foregroundColor(palette.blue)
        }.buttonStyle(.plain).help("Open")
    }

    private func discardButton(_ path: String) -> some View {
        Button(action: { git.discardChanges(path) }) {
            Image(systemName: "arrow.uturn.backward").uiFont(size: 8).foregroundColor(palette.red)
        }.buttonStyle(.plain).help("Discard changes in the work tree")
    }

    // MARK: - Context menu

    @ViewBuilder
    private func rowMenu(_ entry: GitStatusEntry, group: GitStatusGroup) -> some View {
        groupActions(entry, group: group)
        fileActions(entry, group: group)
    }

    @ViewBuilder
    private func groupActions(_ entry: GitStatusEntry, group: GitStatusGroup) -> some View {
        let path = entry.path
        let isDirectory = entry.isDirectory
        switch group {
        case .untracked:
            Button("Stage (Track)") { git.stage([path]) }
            Button("Commit This \(isDirectory ? "Folder" : "File")…") { commitPaths([path]) }
            Button("Add to .gitignore") { git.startIgnore(path, isDirectory: isDirectory) }
        case .changes:
            Button("Stage") { git.stage([path]) }
            Button("Commit This File…") { commitPaths([path]) }
            Button("Discard Changes", role: .destructive) { git.discardChanges(path) }
            Divider()
            Button("Stop Tracking (Keep File)") { git.untrack(path) }
            Button("Add to .gitignore") { git.startIgnore(path, isDirectory: isDirectory) }
        case .staged:
            Button("Unstage") { git.unstage([path]) }
            Button("Commit This File…") { commitPaths([path]) }
            Divider()
            Button("Stop Tracking (Keep File)") { git.untrack(path) }
            Button("Add to .gitignore") { git.startIgnore(path, isDirectory: isDirectory) }
        case .conflicts:
            Button("Mark as Resolved (Stage)") { git.stage([path]) }
            Button("Take Ours") { git.startResolve(path, taking: "ours") }
            Button("Take Theirs") { git.startResolve(path, taking: "theirs") }
        case .tracked:
            Button("Stop Tracking (Keep File)") { git.untrack(path) }
            Button("Add to .gitignore") { git.startIgnore(path, isDirectory: isDirectory) }
        case .ignored:
            Text("Ignored by .gitignore")
        }
    }

    @ViewBuilder
    private func fileActions(_ entry: GitStatusEntry, group: GitStatusGroup) -> some View {
        let path = entry.path
        Divider()
        if !entry.isDirectory && entry.state(in: group) != .deleted {
            Button("Open") { openFile(path) }
        }
        Button("Show in Finder") {
            if let root = git.workingDirectory { NSWorkspace.shared.activateFileViewerSelecting([root.appendingPathComponent(path)]) }
        }
        Button("Copy Relative Path") { copy(path) }
        Button("Copy Full Path") { if let root = git.workingDirectory { copy(root.appendingPathComponent(path).path) } }
        if group == .untracked || group == .ignored {
            Divider()
            Button("Move to Trash", role: .destructive) { trash(path) }
        }
    }

    private func copy(_ text: String) {
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(text, forType: .string)
    }

    private func trash(_ path: String) {
        guard let root = git.workingDirectory else { return }
        do {
            try FileManager.default.trashItem(at: root.appendingPathComponent(path), resultingItemURL: nil)
        } catch {
            git.lastError = "Couldn't move to the Trash: \(error.localizedDescription)"
        }
        git.startRefresh()
    }

    /// Ask for a message, then stage and commit just these paths.
    private func commitPaths(_ paths: [String]) {
        let alert = NSAlert()
        alert.messageText = "Commit \(paths.count == 1 ? paths[0] : "\(paths.count) paths")"
        alert.informativeText = "Only this will be committed; other staged changes stay as they are."
        let input = NSTextField(frame: NSRect(x: 0, y: 0, width: 320, height: 24))
        input.placeholderString = "Commit message"
        input.stringValue = commitMessage
        alert.accessoryView = input
        alert.addButton(withTitle: "Commit")
        alert.addButton(withTitle: "Cancel")
        alert.window.initialFirstResponder = input
        guard alert.runModal() == .alertFirstButtonReturn else { return }
        let message = input.stringValue.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !message.isEmpty else { return }
        git.startCommit(message: message, paths: paths)
    }
}
