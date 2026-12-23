import SwiftUI

// MARK: - History

extension GitView {
    func historyView(wide: Bool) -> some View {
        Group {
            if wide {
                HSplitView {
                    historyList.frame(minWidth: 240, idealWidth: 320, maxWidth: 450)
                    historyDetail.frame(minWidth: 300, maxWidth: .infinity, maxHeight: .infinity)
                }
            } else {
                VStack(spacing: 0) {
                    historyList.frame(minHeight: 100, maxHeight: .infinity)
                    Divider().background(palette.border)
                    historyDetail.frame(maxHeight: .infinity)
                }
            }
        }
    }

    private struct GraphRow {
        let lane: Int
        let before: [String]
        let after: [String]
        let parents: [String]
    }

    private var historyGraph: [String: GraphRow] {
        var lanes: [String] = []
        var rows: [String: GraphRow] = [:]
        for commit in git.commitLog {
            if !lanes.contains(commit.hash) { lanes.append(commit.hash) }
            let before = lanes
            let lane = lanes.firstIndex(of: commit.hash) ?? 0
            lanes.remove(at: lane)
            for parent in commit.parents.reversed() where !lanes.contains(parent) {
                lanes.insert(parent, at: min(lane, lanes.count))
            }
            rows[commit.hash] = GraphRow(lane: lane, before: before, after: lanes, parents: commit.parents)
        }
        return rows
    }

    private func graph(_ row: GraphRow) -> some View {
        Canvas { context, size in
            context.stroke(graphLines(row, size: size), with: .color(palette.blue.opacity(0.7)), lineWidth: 1.4)
            let point = CGRect(x: graphX(row.lane) - 3, y: size.height / 2 - 3, width: 6, height: 6)
            context.fill(Path(ellipseIn: point), with: .color(palette.blue))
        }.frame(width: CGFloat(max(row.before.count, row.after.count)) * 12 + 4, height: 58)
    }

    private func graphX(_ lane: Int) -> CGFloat {
        let step: CGFloat = 12
        return CGFloat(lane) * step + 8
    }

    /// The lanes crossing one commit's row: the commit's edges to its parents and the lanes passing by.
    private func graphLines(_ row: GraphRow, size: CGSize) -> Path {
        var path = Path()
        for (index, hash) in row.before.enumerated() {
            let start = CGPoint(x: graphX(index), y: 0)
            if index == row.lane {
                path.move(to: start); path.addLine(to: CGPoint(x: graphX(index), y: size.height / 2))
                addParentEdges(of: row, to: &path, size: size)
            } else if let target = row.after.firstIndex(of: hash) {
                path.move(to: start); path.addLine(to: CGPoint(x: graphX(target), y: size.height))
            }
        }
        return path
    }

    private func addParentEdges(of row: GraphRow, to path: inout Path, size: CGSize) {
        for parent in row.parents {
            if let target = row.after.firstIndex(of: parent) {
                path.move(to: CGPoint(x: graphX(row.lane), y: size.height / 2))
                path.addLine(to: CGPoint(x: graphX(target), y: size.height))
            }
        }
    }

    private var historyList: some View {
        let graphRows = historyGraph
        return VStack(alignment: .leading, spacing: 0) {
            Text("\(git.commitLog.count) commits · all branches").uiFont(size: 9).foregroundColor(palette.textDim).padding(.horizontal, 8).padding(.top, 6)
            TextField("Filter commits", text: $historySearch).textFieldStyle(.roundedBorder).padding(8)
            ScrollView {
                commitList(graphRows)
            }
        }
    }

    private var filteredCommits: [GitClient.GitCommit] {
        git.commitLog.filter { historySearch.isEmpty ||
            $0.message.localizedCaseInsensitiveContains(historySearch) ||
            $0.author.localizedCaseInsensitiveContains(historySearch) ||
            $0.hash.localizedCaseInsensitiveContains(historySearch) ||
            $0.refs.localizedCaseInsensitiveContains(historySearch) }
    }

    private func commitList(_ graphRows: [String: GraphRow]) -> some View {
        LazyVStack(alignment: .leading, spacing: 0) {
            ForEach(filteredCommits) { commit in
                // The graph only fits the unfiltered log.
                commitRow(commit, graphRow: historySearch.isEmpty ? graphRows[commit.hash] : nil)
            }
            if git.hasMoreCommits {
                loadMoreButton
            }
        }
    }

    private var loadMoreButton: some View {
        Button(git.loadingHistory ? "Loading…" : "Load more commits") {
            git.startLoadMoreHistory()
        }.disabled(git.loadingHistory).padding(8)
    }

    private func commitRow(_ commit: GitClient.GitCommit, graphRow: GraphRow?) -> some View {
        Button {
            selectedCommit = commit
            selectedCommitFile = nil
            historyDiff = ""
        } label: {
            HStack(spacing: 6) {
                if let graphRow {
                    graph(graphRow)
                }
                commitSummary(commit)
            }
            .frame(height: 58)
            .padding(.horizontal, 6)
            .background(selectedCommit?.hash == commit.hash ? palette.bgActive : Color.clear)
            .contentShape(Rectangle())
        }.buttonStyle(.plain)
    }

    private func commitSummary(_ commit: GitClient.GitCommit) -> some View {
        VStack(alignment: .leading, spacing: 3) {
            Text(commit.message).uiFont(size: 11, weight: .medium).lineLimit(2)
            if !commit.refs.isEmpty {
                Text(commit.refs).uiFont(size: 9, weight: .medium)
                    .foregroundColor(palette.blue).lineLimit(2)
            }
            Text("\(commit.author) · \(commit.date) · \(commit.hash.prefix(7))")
                .uiFont(size: 9).foregroundColor(palette.textDim)
        }.frame(maxWidth: .infinity, alignment: .leading).padding(.vertical, 6)
    }

    @ViewBuilder private var historyDetail: some View {
        if let commit = selectedCommit {
            commitDetail(commit)
        } else {
            Text("Select a commit to see its files and changes")
                .uiFont(size: 11).foregroundColor(palette.textDim)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
    }

    private func commitDetail(_ commit: GitClient.GitCommit) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(commit.message).uiFont(size: 11, weight: .semibold).textSelection(.enabled)
            Text("\(commit.author) · \(commit.date) · \(commit.hash)")
                .uiFont(size: 9).foregroundColor(palette.textDim).textSelection(.enabled)
            Text("Files (\(commitFiles.count))").uiFont(size: 10, weight: .bold)
            commitFileList
            if selectedCommitFile != nil {
                commitDiffView
            }
            Spacer(minLength: 0)
        }.padding(8).frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .task(id: commit.hash) { await loadCommitFiles(commit.hash) }
        .task(id: selectedCommitFile) { await loadCommitDiff(commit.hash) }
    }

    private var commitFileList: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 0) {
                ForEach(commitFiles, id: \.self) { file in
                    commitFileButton(file)
                }
            }
        }.frame(minHeight: 50, idealHeight: 100, maxHeight: 140)
    }

    private func commitFileButton(_ file: String) -> some View {
        Button(file) { selectedCommitFile = file }
            .buttonStyle(.plain).uiFont(size: 10)
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(4)
            .background(selectedCommitFile == file ? palette.bgActive : Color.clear)
    }

    private var commitDiffView: some View {
        ScrollView([.horizontal, .vertical]) {
            Text(historyDiff.isEmpty ? "No text diff (this file may be binary)." : historyDiff)
                .uiFont(size: 10, design: .monospaced).textSelection(.enabled)
                .frame(maxWidth: .infinity, alignment: .leading).padding(6)
        }.frame(minHeight: 100, maxHeight: .infinity).background(palette.bg)
    }

    private func loadCommitFiles(_ hash: String) async {
        commitFiles = []
        let files = await git.commitFiles(hash)
        guard !Task.isCancelled else { return }
        commitFiles = files
        selectedCommitFile = files.first
    }

    private func loadCommitDiff(_ hash: String) async {
        guard let file = selectedCommitFile else { historyDiff = ""; return }
        historyDiff = "Loading…"
        let diff = await git.commitDiff(hash, file: file)
        guard !Task.isCancelled else { return }
        historyDiff = diff
    }
}
