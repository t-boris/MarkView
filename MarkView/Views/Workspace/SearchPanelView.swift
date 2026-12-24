import SwiftUI
#if canImport(MarkViewCore)
import MarkViewCore
#endif

/// The Search tab of the right panel: the whole project (file names and the text of any file, plus the
/// names inside archives), or the meaning search of the Markdown documents.
struct WorkspaceSearchView: View {
    @Environment(\.palette) private var palette
    @WindowStorage(Setting.searchPanelMode) private var mode: String

    enum Mode: String, CaseIterable, Identifiable {
        case project = "Project"
        case documents = "Documents"
        var id: String { rawValue }
    }

    var body: some View {
        VStack(spacing: 0) {
            Picker("", selection: $mode) {
                ForEach(Mode.allCases) { Text($0.rawValue).tag($0.rawValue) }
            }
            .pickerStyle(.segmented).labelsHidden().controlSize(.small)
            .padding(.horizontal, 8).padding(.vertical, 6)
            .help("Project: filenames, searchable text, PDF and Word documents. Documents: indexed Markdown search.")
            Divider().background(palette.border)
            if mode == Mode.documents.rawValue {
                DocumentSearchView()
            } else {
                ProjectSearchPanel()
            }
        }
        .background(palette.bgSidebar)
    }
}

/// File names and contents of the project, found as you type (the index is the one ⌘⇧K uses).
struct ProjectSearchPanel: View {
    @Environment(\.palette) private var palette
    @EnvironmentObject private var project: ProjectContext
    @Environment(\.windowCommands) private var window
    @StateObject private var model = SharedSearchModel()

    var body: some View {
        VStack(spacing: 0) {
            searchField
            status
            if let error = model.error {
                Text(error).uiFont(size: 10).foregroundColor(palette.orange).padding(8).frame(maxWidth: .infinity, alignment: .leading)
            }
            results
        }
        .task(id: project.searchRootsKey) {
            await model.rebuild(root: project.rootNode?.url, linked: project.linkedFolders)
        }
    }

    private var searchField: some View {
        HStack(spacing: 6) {
            Image(systemName: "magnifyingglass").uiFont(size: 11).foregroundColor(palette.textDim)
            TextField("Search files and text…", text: $model.query)
                .textFieldStyle(.plain).uiFont(size: 11).foregroundColor(palette.text)
                .onChange(of: model.query) { _ in model.scheduleSearch() }
            if model.indexing { ProgressView().controlSize(.small).scaleEffect(0.6).frame(width: 12, height: 12) }
            if !model.query.isEmpty { clearButton }
            Button { model.startRebuild(root: project.rootNode?.url, linked: project.linkedFolders) } label: {
                Image(systemName: "arrow.clockwise").uiFont(size: 10).foregroundColor(palette.textDim)
            }.buttonStyle(.plain).help("Refresh the search index")
        }
        .padding(8).background(palette.bgInput)
    }

    private var clearButton: some View {
        Button { model.query = ""; model.startSearch() } label: {
            Image(systemName: "xmark.circle.fill").uiFont(size: 10).foregroundColor(palette.textDim)
        }.buttonStyle(.plain)
    }

    private var status: some View {
        HStack {
            if model.indexing {
                Text("Indexing · \(model.scanned) files scanned")
            } else if let date = model.indexedAt {
                Text("Index updated \(date.formatted(date: .omitted, time: .shortened)) · refresh for outside changes")
            } else {
                Text("Open a project to search it")
            }
            Spacer()
        }
        .uiFont(size: 9).foregroundColor(palette.textDim).padding(.horizontal, 8).padding(.vertical, 3)
    }

    @ViewBuilder private var results: some View {
        let files = model.results.filter { $0.scope == .file }
        let content = model.results.filter { $0.scope == .content }
        if model.query.trimmingCharacters(in: .whitespaces).isEmpty {
            placeholder("Search project and linked-folder names, text, PDF and Word documents, and archive entry names.")
        } else if files.isEmpty && content.isEmpty && !model.indexing {
            placeholder("No results")
        } else {
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 0) {
                    section("Files", files)
                    section("Text", content)
                }
            }
        }
    }

    /// A headed group of results; nothing when it is empty.
    @ViewBuilder private func section(_ title: String, _ found: [ProjectSearchResult]) -> some View {
        if !found.isEmpty {
            header("\(title) (\(found.count))")
            ForEach(found) { row($0) }
        }
    }

    private func open(_ result: ProjectSearchResult) {
        guard let window else { return }
        model.startOpen(result, root: project.rootNode?.url, linked: project.linkedFolders) { $0.show(in: window) }
    }

    private func placeholder(_ text: String) -> some View {
        VStack { Spacer(); Text(text).uiFont(size: 11).foregroundColor(palette.textDim).multilineTextAlignment(.center).padding(16); Spacer() }
            .frame(maxWidth: .infinity)
    }

    private func header(_ title: String) -> some View {
        Text(title.uppercased()).uiFont(size: 9, weight: .semibold).foregroundColor(palette.textDim)
            .padding(.horizontal, 10).padding(.top, 8).padding(.bottom, 2)
    }

    private func row(_ result: ProjectSearchResult) -> some View {
        let inArchive = result.path?.contains(ProjectSearchIndex.archiveSeparator) == true
        return Button { open(result) } label: {
            VStack(alignment: .leading, spacing: 1) {
                titleLine(result, inArchive: inArchive)
                if let snippet = result.snippet {
                    Text(snippet).uiFont(size: 10).foregroundColor(palette.text).lineLimit(2)
                }
                Text(result.path ?? "").uiFont(size: 9).foregroundColor(palette.textDim).lineLimit(1).truncationMode(.head)
            }
            .padding(.horizontal, 10).padding(.vertical, 3)
            .frame(maxWidth: .infinity, alignment: .leading)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }

    /// The kind of hit, the file and where in it.
    private func titleLine(_ result: ProjectSearchResult, inArchive: Bool) -> some View {
        HStack(spacing: 4) {
            Image(systemName: inArchive ? "archivebox" : result.scope == .file ? "doc" : "text.magnifyingglass")
                .uiFont(size: 9).foregroundColor(palette.blue)
            Text(result.title).uiFont(size: 11, weight: .medium).foregroundColor(palette.blue).lineLimit(1)
            if let page = result.page { Text("page \(page)").uiFont(size: 10).foregroundColor(palette.textDim) }
            else if let line = result.line { Text(":\(line)").uiFont(size: 10, design: .monospaced).foregroundColor(palette.textDim) }
        }
    }
}
