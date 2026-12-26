import SwiftUI

/// Discussions: ideas thought through before they are features. Users can convene a panel of expert participants
/// (Architect, Business Analyst, Marketer, Project Manager, etc.) who respond visual-first with diagrams, charts,
/// figures, or inline slide decks, while tracking decisions and open questions.
struct DiscussionsView: View {
    /// Opens a file a link of an answer names.
    var openFile: (URL, Int?) -> Void = { _, _ in }
    @Environment(\.palette) private var palette
    @EnvironmentObject private var tabs: TabsController
    let host: DiscussionsHost
    @ObservedObject var store: DiscussionStore
    @State private var creating = false
    @State private var newTitle = ""
    @State private var selectedParticipants: [DiscussionParticipant] = []
    @State private var newVisualFirst = true
    @State private var customName = ""
    @State private var customSpecialty = ""
    @State private var editingPanel = false
    @State private var targetParticipantID: String?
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
                if creating {
                    newDiscussionPane
                } else if let discussion = store.selected {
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
            Button { beginCreating() } label: { Image(systemName: "plus") }.help("Start a discussion")
        }
        .buttonStyle(.plain).foregroundColor(palette.textDim).padding(.horizontal, 10).padding(.vertical, 8)
    }

    private func beginCreating() {
        newTitle = ""
        selectedParticipants = []
        newVisualFirst = true
        customName = ""
        customSpecialty = ""
        creating = true
    }

    private func discussionRow(_ discussion: Discussion) -> some View {
        Button {
            creating = false
            store.selectedSlug = discussion.slug
        } label: {
            discussionLabel(discussion)
        }
        .buttonStyle(.plain)
        .contextMenu { Button("Delete…", role: .destructive) { confirmDelete = discussion } }
    }

    private func discussionLabel(_ discussion: Discussion) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(discussion.title).uiFont(size: 12, weight: .medium).foregroundColor(palette.text).lineLimit(2)
            if !discussion.participants.isEmpty {
                Text(discussion.participants.map(\.name).joined(separator: ", "))
                    .uiFont(size: 10).foregroundColor(palette.accent).lineLimit(1)
            }
            Text("\(discussion.turns.count) questions · \(discussion.items(.question).count) open")
                .uiFont(size: 10).foregroundColor(palette.textDim)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.horizontal, 10).padding(.vertical, 7)
        .background(!creating && store.selectedSlug == discussion.slug ? palette.bgActive : Color.clear)
        .contentShape(Rectangle())
    }

    private func create() {
        if store.create(title: newTitle, participants: selectedParticipants, visualFirst: newVisualFirst) != nil {
            newTitle = ""
            selectedParticipants = []
            creating = false
        }
    }

    private var emptyState: some View {
        VStack(spacing: 10) {
            Image(systemName: "bubble.left.and.text.bubble.right").font(.system(size: 34)).foregroundColor(palette.textDim)
            Text("Think an idea through before it is a feature").uiFont(size: 15, weight: .semibold).foregroundColor(palette.text)
            Text("Convene expert participants — Architect, Business Analyst, Marketer, Project Manager, and more — or ask the assistant directly. Responses lead with diagrams, charts, drawings, or slide decks and track decisions and open questions.")
                .uiFont(size: 12).foregroundColor(palette.textDim).multilineTextAlignment(.center).frame(maxWidth: 460)
            Button("Start a discussion") { beginCreating() }.buttonStyle(.borderedProminent)
        }.padding(30)
    }

    // MARK: Creation Pane

    private var newDiscussionPane: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                HStack {
                    Text("Start a discussion").uiFont(size: 16, weight: .semibold).foregroundColor(palette.text)
                    Spacer()
                    Button("Cancel") { creating = false }.buttonStyle(.plain).foregroundColor(palette.textDim)
                }

                VStack(alignment: .leading, spacing: 6) {
                    Text("TOPIC").uiFont(size: 10, weight: .semibold).foregroundColor(palette.textDim)
                    TextField("What do you want to think through?", text: $newTitle)
                        .textFieldStyle(.roundedBorder).uiFont(size: 13)
                        .onSubmit(create)
                }

                VStack(alignment: .leading, spacing: 8) {
                    HStack {
                        Text("EXPERT PANEL").uiFont(size: 10, weight: .semibold).foregroundColor(palette.textDim)
                        Spacer()
                        Text(selectedParticipants.isEmpty
                             ? "None selected (general assistant)"
                             : "\(selectedParticipants.count) selected")
                            .uiFont(size: 11).foregroundColor(palette.textDim)
                    }
                    Text("Choose department leads to weigh in with distinct perspectives, or leave unselected for a single assistant.")
                        .uiFont(size: 11).foregroundColor(palette.textDim)
                    participantPickerGrid(selection: $selectedParticipants)
                    customParticipantAdder { participant in
                        selectedParticipants.append(participant)
                    }
                }

                Toggle(isOn: $newVisualFirst) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text("Visual-first responses").uiFont(size: 12, weight: .medium).foregroundColor(palette.text)
                        Text("Lead with diagrams, charts, SVG drawings, or inline slide decks followed by concise explanation.")
                            .uiFont(size: 11).foregroundColor(palette.textDim)
                    }
                }
                .toggleStyle(.checkbox)

                HStack {
                    Spacer()
                    Button("Cancel") { creating = false }
                    Button("Start", action: create)
                        .buttonStyle(.borderedProminent)
                        .disabled(newTitle.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                }
            }
            .padding(24)
            .frame(maxWidth: 720, alignment: .leading)
        }
    }

    private func participantPickerGrid(selection: Binding<[DiscussionParticipant]>) -> some View {
        let columns = [GridItem(.adaptive(minimum: 185), spacing: 8)]
        let customOnes = selection.wrappedValue.filter { p in !DiscussionParticipant.presets.contains(where: { $0.id == p.id }) }
        let all = DiscussionParticipant.presets + customOnes
        return LazyVGrid(columns: columns, alignment: .leading, spacing: 8) {
            ForEach(all) { participant in
                let active = selection.wrappedValue.contains(where: { $0.id == participant.id })
                let tint = participantColor(participant.color)
                Button {
                    if active {
                        selection.wrappedValue.removeAll { $0.id == participant.id }
                    } else {
                        selection.wrappedValue.append(participant)
                    }
                } label: {
                    HStack(alignment: .top, spacing: 8) {
                        Image(systemName: participant.symbol)
                            .font(.system(size: 13))
                            .foregroundColor(active ? tint : palette.textDim)
                            .frame(width: 18, height: 18)
                        VStack(alignment: .leading, spacing: 2) {
                            HStack(spacing: 4) {
                                Text(participant.name).uiFont(size: 12, weight: .semibold).foregroundColor(palette.text).lineLimit(1)
                                Spacer(minLength: 2)
                                if active {
                                    Image(systemName: "checkmark.circle.fill").font(.system(size: 12)).foregroundColor(tint)
                                }
                            }
                            Text(participant.specialty).uiFont(size: 10).foregroundColor(palette.textDim).lineLimit(2)
                        }
                    }
                    .padding(9)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(active ? tint.opacity(0.12) : palette.bgSidebar)
                    .overlay(RoundedRectangle(cornerRadius: 8).stroke(active ? tint : palette.border, lineWidth: 1))
                    .cornerRadius(8)
                }
                .buttonStyle(.plain)
            }
        }
    }

    private func customParticipantAdder(onAdd: @escaping (DiscussionParticipant) -> Void) -> some View {
        HStack(spacing: 6) {
            TextField("Custom role (e.g. CFO, DevRel)", text: $customName)
                .textFieldStyle(.roundedBorder).uiFont(size: 11).frame(maxWidth: 190)
            TextField("Focus / specialty", text: $customSpecialty)
                .textFieldStyle(.roundedBorder).uiFont(size: 11)
            Button("Add role") {
                let name = customName.trimmingCharacters(in: .whitespacesAndNewlines)
                guard !name.isEmpty else { return }
                onAdd(DiscussionParticipant.custom(name: name, specialty: customSpecialty))
                customName = ""
                customSpecialty = ""
            }
            .controlSize(.small)
            .disabled(customName.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
        }
    }

    private func participantColor(_ key: String) -> Color {
        switch key {
        case "blue": return palette.blue
        case "green": return palette.green
        case "purple": return palette.purple
        case "orange": return palette.orange
        case "cyan": return palette.cyan
        case "yellow": return palette.yellow
        case "red": return palette.red
        default: return palette.accent
        }
    }

    // MARK: Detail

    private func detail(_ discussion: Discussion) -> some View {
        HStack(spacing: 0) {
            VStack(spacing: 0) {
                VStack(alignment: .leading, spacing: 6) {
                    HStack(spacing: 10) {
                        Text(discussion.title).uiFont(size: 15, weight: .semibold).foregroundColor(palette.text).lineLimit(1)
                        Spacer()
                        visualFirstButton(discussion)
                        panelButton(discussion)
                        scopeMenu(discussion)
                    }
                    if !discussion.participants.isEmpty {
                        ScrollView(.horizontal, showsIndicators: false) {
                            HStack(spacing: 6) {
                                ForEach(discussion.participants) { participant in
                                    let tint = participantColor(participant.color)
                                    HStack(spacing: 4) {
                                        Image(systemName: participant.symbol).font(.system(size: 10))
                                        Text(participant.name).uiFont(size: 11, weight: .medium)
                                    }
                                    .foregroundColor(tint)
                                    .padding(.horizontal, 8).padding(.vertical, 3)
                                    .background(tint.opacity(0.12))
                                    .overlay(Capsule().stroke(tint.opacity(0.45), lineWidth: 1))
                                    .clipShape(Capsule())
                                    .help(participant.specialty)
                                }
                            }
                        }
                    }
                }
                .padding(.horizontal, 16).padding(.vertical, 8)
                Divider().background(palette.border)
                DiscussionThreadView(turns: discussion.turns,
                                     live: store.asking == discussion.slug ? store.live : nil,
                                     mediaFolder: store.mediaFolder(discussion.slug),
                                     root: store.root, openFile: openFile)
                Divider().background(palette.border)
                composer(discussion)
            }
            .frame(maxWidth: .infinity)
            Divider().background(palette.border)
            itemsPane(discussion).frame(width: 270)
        }
        .onChange(of: discussion.slug) { _ in targetParticipantID = nil }
        .onChange(of: discussion.participants) { participants in
            if let id = targetParticipantID, !participants.contains(where: { $0.id == id }) {
                targetParticipantID = nil
            }
        }
    }

    private func visualFirstButton(_ discussion: Discussion) -> some View {
        Button {
            store.setVisualFirst(discussion.slug, to: !discussion.visualFirst)
        } label: {
            Label("Visual-first", systemImage: discussion.visualFirst ? "sparkles.rectangle.stack.fill" : "sparkles.rectangle.stack")
                .uiFont(size: 11, weight: .medium)
                .foregroundColor(discussion.visualFirst ? palette.accent : palette.textDim)
                .padding(.horizontal, 8).padding(.vertical, 3)
                .background(discussion.visualFirst ? palette.accent.opacity(0.12) : Color.clear)
                .overlay(RoundedRectangle(cornerRadius: 6).stroke(discussion.visualFirst ? palette.accent.opacity(0.4) : palette.border, lineWidth: 1))
                .cornerRadius(6)
        }
        .buttonStyle(.plain)
        .help("Lead responses with diagrams, charts, SVG figures, or interactive slide decks")
    }

    private func panelButton(_ discussion: Discussion) -> some View {
        Button { editingPanel.toggle() } label: {
            Label(discussion.participants.isEmpty ? "Panel" : "Panel (\(discussion.participants.count))", systemImage: "person.2")
                .uiFont(size: 11, weight: .medium)
                .foregroundColor(palette.text)
                .padding(.horizontal, 8).padding(.vertical, 3)
                .overlay(RoundedRectangle(cornerRadius: 6).stroke(palette.border, lineWidth: 1))
                .cornerRadius(6)
        }
        .buttonStyle(.plain)
        .help("Choose expert participants for this discussion")
        .popover(isPresented: $editingPanel) {
            VStack(alignment: .leading, spacing: 10) {
                Text("Expert panel").uiFont(size: 13, weight: .semibold).foregroundColor(palette.text)
                participantPickerGrid(selection: Binding(
                    get: { discussion.participants },
                    set: { store.setParticipants(discussion.slug, to: $0) }
                ))
                customParticipantAdder { participant in
                    var updated = discussion.participants
                    updated.append(participant)
                    store.setParticipants(discussion.slug, to: updated)
                }
            }
            .padding(14)
            .frame(width: 440)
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
                if discussion.participants.count > 1 {
                    HStack(spacing: 6) {
                        Text("Address:").uiFont(size: 11).foregroundColor(palette.textDim)
                        Menu {
                            Button("All participants (\(discussion.participants.count))") { targetParticipantID = nil }
                            Divider()
                            ForEach(discussion.participants) { participant in
                                Button(participant.name) { targetParticipantID = participant.id }
                            }
                        } label: {
                            let label = discussion.participants.first(where: { $0.id == targetParticipantID })?.name
                                ?? "All participants (\(discussion.participants.count))"
                            Label(label, systemImage: "person.2.fill").uiFont(size: 11, weight: .medium)
                        }
                        .menuStyle(.borderlessButton).fixedSize()
                    }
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
        host.ask(discussion.slug, question: text, targetParticipantID: targetParticipantID)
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
