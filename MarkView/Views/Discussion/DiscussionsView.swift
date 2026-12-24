import SwiftUI

/// Discussions: ideas thought through before they are features. A question is answered as an Insight page; the
/// decisions and open questions it brings are kept beside the conversation and can be edited.
struct DiscussionsView: View {
    @Environment(\.palette) private var palette
    @EnvironmentObject private var tabs: TabsController
    let host: DiscussionsHost
    @ObservedObject var store: DiscussionStore
    @State private var creating = false
    @State private var newTitle = ""
    @State private var question = ""
    @FocusState private var questionFocused: Bool
    @State private var newItem = ""
    @State private var newKind: DiscussionItem.Kind = .question
    @State private var confirmDelete: Discussion?

    var body: some View {
        HStack(spacing: 0) {
            sidebar.frame(width: 214)
            Divider().background(palette.border)
            Group {
                if let discussion = store.selected {
                    detail(discussion).id(discussion.slug)
                } else {
                    emptyState
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
        .background(palette.bg)
        .alert("Delete this discussion?", isPresented: Binding(get: { confirmDelete != nil }, set: { if !$0 { confirmDelete = nil } })) {
            Button("Delete", role: .destructive) { if let d = confirmDelete { store.delete(d.slug) }; confirmDelete = nil }
            Button("Cancel", role: .cancel) { confirmDelete = nil }
        } message: {
            Text("\"\(confirmDelete?.title ?? "")\" and its answers are removed from .dde/discussions.")
        }
    }

    // MARK: Sidebar

    private var sidebar: some View {
        VStack(spacing: 0) {
            sidebarHeader
            if creating {
                newDiscussionRow
            }
            Divider().background(palette.border)
            discussionList
        }
        .background(palette.bgSidebar)
    }

    private var discussionList: some View {
        ScrollView {
            LazyVStack(alignment: .leading, spacing: 0) {
                ForEach(store.discussions) { discussion in discussionRow(discussion) }
            }
        }
    }

    private var sidebarHeader: some View {
        HStack(spacing: 6) {
            Text("DISCUSSIONS").uiFont(size: 10, weight: .semibold).foregroundColor(palette.textDim)
            Spacer()
            Button { creating.toggle() } label: { Image(systemName: "plus") }.help("Start a discussion")
        }
        .buttonStyle(.plain).foregroundColor(palette.textDim).padding(.horizontal, 10).padding(.vertical, 8)
    }

    private var newDiscussionRow: some View {
        HStack(spacing: 6) {
            TextField("What do you want to think through?", text: $newTitle)
                .textFieldStyle(.roundedBorder).uiFont(size: 11)
                .onSubmit(create)
            Button("Start", action: create).controlSize(.small).disabled(newTitle.trimmingCharacters(in: .whitespaces).isEmpty)
        }.padding(.horizontal, 10).padding(.bottom, 8)
    }

    private func discussionRow(_ discussion: Discussion) -> some View {
        Button { store.selectedSlug = discussion.slug } label: {
            discussionLabel(discussion)
        }
        .buttonStyle(.plain)
        .contextMenu { Button("Delete…", role: .destructive) { confirmDelete = discussion } }
    }

    private func discussionLabel(_ discussion: Discussion) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(discussion.title).uiFont(size: 12, weight: .medium).foregroundColor(palette.text).lineLimit(2)
            Text("\(discussion.turns.count) questions · \(discussion.items(.question).count) open")
                .uiFont(size: 10).foregroundColor(palette.textDim)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.horizontal, 10).padding(.vertical, 7)
        .background(store.selectedSlug == discussion.slug ? palette.bgActive : Color.clear)
        .contentShape(Rectangle())
    }

    private func create() {
        if store.create(title: newTitle) != nil { newTitle = ""; creating = false }
    }

    private var emptyState: some View {
        VStack(spacing: 10) {
            Image(systemName: "bubble.left.and.text.bubble.right").font(.system(size: 34)).foregroundColor(palette.textDim)
            Text("Think an idea through before it is a feature").uiFont(size: 15, weight: .semibold).foregroundColor(palette.text)
            Text("Talk to the assistant about the whole project, a folder or a file, by typing or by voice. It answers in the form the question needs (text, a table, a diagram) and keeps the decisions and open questions, so the idea can later become a feature or a list of tasks.")
                .uiFont(size: 12).foregroundColor(palette.textDim).multilineTextAlignment(.center).frame(maxWidth: 420)
            Button("Start a discussion") { creating = true }.buttonStyle(.borderedProminent)
        }.padding(30)
    }

    // MARK: Detail

    private func detail(_ discussion: Discussion) -> some View {
        HStack(spacing: 0) {
            VStack(spacing: 0) {
                HStack(spacing: 10) {
                    Text(discussion.title).uiFont(size: 15, weight: .semibold).foregroundColor(palette.text).lineLimit(1)
                    Spacer()
                    scopeMenu(discussion)
                }
                .padding(.horizontal, 16).padding(.vertical, 8)
                Divider().background(palette.border)
                DiscussionThreadView(turns: discussion.turns, live: store.asking == discussion.slug ? store.live : nil)
                Divider().background(palette.border)
                composer(discussion)
            }
            .frame(maxWidth: .infinity)
            Divider().background(palette.border)
            itemsPane(discussion).frame(width: 270)
        }
    }

    private func scopeMenu(_ discussion: Discussion) -> some View {
        Menu {
            Button("Whole project") { store.setScope(discussion.slug, to: nil) }
            if let tab = tabs.activeTab, case .file = tab.kind, tab.url.isFileURL, FileManager.default.fileExists(atPath: tab.url.path) {
                Button("This document: \(tab.url.lastPathComponent)") { store.setScope(discussion.slug, to: scopePath(tab.url)) }
            }
            Button("Choose a file or folder…") {
                let panel = NSOpenPanel()
                panel.canChooseFiles = true
                panel.canChooseDirectories = true
                panel.allowsMultipleSelection = false
                panel.directoryURL = store.root
                if panel.runModal() == .OK, let url = panel.url { store.setScope(discussion.slug, to: scopePath(url)) }
            }
        } label: {
            Label("About: \(discussion.scopeLabel)", systemImage: (discussion.scope ?? "").isEmpty ? "folder" : "scope")
        }
        .menuStyle(.borderlessButton).fixedSize()
        .help("What this conversation is about: the whole project, one file or one folder")
    }

    /// A path inside the project is kept relative to it, so the discussion survives a moved project folder.
    private func scopePath(_ url: URL) -> String {
        guard let root = store.root?.standardizedFileURL.path else { return url.path }
        let path = url.standardizedFileURL.path
        return path.hasPrefix(root + "/") ? String(path.dropFirst(root.count + 1)) : path
    }

    private func composer(_ discussion: Discussion) -> some View {
        DictationInput(text: $question, isFocused: { questionFocused }, resetOn: discussion.slug) { voice in
            VStack(alignment: .leading, spacing: 6) {
                if let error = store.lastError {
                    Text(error).uiFont(size: 11).foregroundColor(.red).textSelection(.enabled)
                }
                questionRow(discussion, voice: voice)
                voice.status
            }
            .padding(12)
            .onChange(of: discussion.slug) { _ in question = "" }
        }
    }

    private func questionRow(_ discussion: Discussion, voice: DictationParts) -> some View {
        HStack(alignment: .bottom, spacing: 8) {
            TextField("Ask, or press the microphone and talk…", text: $question, axis: .vertical)
                .textFieldStyle(.plain).uiFont(size: 12).lineLimit(1...6)
                .focused($questionFocused)
                .onSubmit { send(discussion) }
                .disabled(store.asking != nil)
            voice.mic()
            if store.asking == discussion.slug {
                stopButton
            } else {
                sendButton(discussion)
            }
        }
        .padding(8).background(palette.bgInput).cornerRadius(8)
    }

    private var stopButton: some View {
        Button { host.stop() } label: { Image(systemName: "stop.circle.fill").uiFont(size: 18).foregroundColor(palette.orange) }
            .buttonStyle(.plain).help("Stop the answer")
    }

    private func sendButton(_ discussion: Discussion) -> some View {
        Button { send(discussion) } label: { Image(systemName: "arrow.up.circle.fill").uiFont(size: 18).foregroundColor(palette.blue) }
            .buttonStyle(.plain).disabled(question.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || store.asking != nil)
            .help("Send (↩)")
    }

    private func send(_ discussion: Discussion) {
        let text = question.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty, store.asking == nil else { return }
        question = ""
        host.ask(discussion.slug, question: text)
    }

    // MARK: Decisions and open questions

    private func itemsPane(_ discussion: Discussion) -> some View {
        VStack(spacing: 0) {
            Text("WHERE THIS STANDS").uiFont(size: 10, weight: .semibold).foregroundColor(palette.textDim)
                .frame(maxWidth: .infinity, alignment: .leading).padding(.horizontal, 12).padding(.vertical, 10)
            Divider().background(palette.border)
            ScrollView {
                itemsList(discussion)
            }
            Divider().background(palette.border)
            addByHandRow(discussion)
        }
        .background(palette.bgSidebar)
    }

    private func itemsList(_ discussion: Discussion) -> some View {
        VStack(alignment: .leading, spacing: 14) {
            ForEach([DiscussionItem.Kind.decision, .question, .rejected], id: \.self) { kind in
                itemsSection(discussion, kind)
            }
        }.padding(12)
    }

    private func itemsSection(_ discussion: Discussion, _ kind: DiscussionItem.Kind) -> some View {
        let items = discussion.items(kind)
        return VStack(alignment: .leading, spacing: 6) {
            Text("\(kind.title.uppercased()) (\(items.count))").uiFont(size: 9, weight: .semibold).foregroundColor(palette.textDim)
            if items.isEmpty { Text("Nothing yet").uiFont(size: 11).foregroundColor(palette.textDim) }
            ForEach(items) { item in itemRow(discussion, item) }
        }
    }

    private func addByHandRow(_ discussion: Discussion) -> some View {
        HStack(spacing: 6) {
            Picker("", selection: $newKind) {
                ForEach(DiscussionItem.Kind.allCases, id: \.self) { Text($0.title).tag($0) }
            }.labelsHidden().frame(width: 104).controlSize(.small)
            TextField("Add by hand", text: $newItem).textFieldStyle(.roundedBorder).uiFont(size: 11).onSubmit { addItem(discussion) }
        }.padding(10)
    }

    private func itemRow(_ discussion: Discussion, _ item: DiscussionItem) -> some View {
        HStack(alignment: .top, spacing: 6) {
            Image(systemName: item.kind == .decision ? "checkmark.circle.fill" : item.kind == .question ? "questionmark.circle" : "xmark.circle")
                .foregroundColor(item.kind == .decision ? palette.green : item.kind == .question ? palette.yellow : palette.textDim)
                .font(.system(size: 12))
            Text(item.text).uiFont(size: 11).foregroundColor(palette.text).textSelection(.enabled)
                .frame(maxWidth: .infinity, alignment: .leading)
            itemMenu(discussion, item)
        }
    }

    private func itemMenu(_ discussion: Discussion, _ item: DiscussionItem) -> some View {
        Menu {
            ForEach(DiscussionItem.Kind.allCases.filter { $0 != item.kind }, id: \.self) { kind in
                Button("Mark as \(kind.title.lowercased())") { store.move(discussion.slug, item: item.id, to: kind) }
            }
            Divider()
            Button("Remove", role: .destructive) { store.remove(discussion.slug, item: item.id) }
        } label: { Image(systemName: "ellipsis") }
        .menuStyle(.borderlessButton).menuIndicator(.hidden).frame(width: 18)
    }

    private func addItem(_ discussion: Discussion) {
        store.addItem(discussion.slug, kind: newKind, text: newItem)
        newItem = ""
    }
}
