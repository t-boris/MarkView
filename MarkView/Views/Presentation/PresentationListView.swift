import SwiftUI
#if canImport(MarkViewCore)
import MarkViewCore
#endif

/// The entry point: the presentations saved in the project, the way to add one, and each one's name and removal
/// (interactive-project-presentation, REQ-001, REQ-005).
struct PresentationListView: View {
    @Environment(\.palette) private var palette
    @ObservedObject var host: PresentationsHost
    /// The presentation being renamed, and the name being typed for it.
    @State private var renaming: String?
    @State private var draft = ""
    /// The presentation the reader asked to delete, until they confirm or cancel.
    @State private var deleting: Presentation?
    @FocusState private var nameHasFocus: Bool

    var body: some View {
        VStack(spacing: 0) {
            HStack {
                Text("Project presentations").uiFont(size: 13, weight: .semibold).foregroundColor(palette.textBright)
                Spacer()
                Button("+ New presentation") { host.createPresentation() }
                    .buttonStyle(PresentationButtonStyle(kind: .primary))
                    .disabled(host.creating != nil)
                    .accessibilityLabel("New presentation")
            }
            .presentationBar(palette, minHeight: 44)
            Divider().overlay(palette.border)
            Group {
                if host.presentations.isEmpty && host.creating == nil {
                    empty
                } else {
                    ScrollView {
                        VStack(alignment: .leading, spacing: 10) {
                            if let creating = host.creating { creatingCard(creating) }
                            ForEach(host.presentations) { card($0) }
                            if let added = host.added.flatMap(host.presentation), host.presentations.count > 1 {
                                hint("“\(added.name)” was added. The earlier presentations are unchanged — nothing was replaced.")
                            }
                            hint("Opening a presentation does not generate anything. “New presentation” always adds a new one "
                                 + "with its own name and its own decks; decks are never reused between presentations.")
                            hint("Saved in the project folder, excluded from version control. Only on this Mac — not shared with "
                                 + "teammates.")
                        }
                        .frame(maxWidth: 680, alignment: .leading)
                        .padding(22)
                        .frame(maxWidth: .infinity)
                    }
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .background(palette.bgSidebar)
            Divider().overlay(palette.border)
            Text(host.presentations.isEmpty ? "Nothing saved in this project yet" : "Saved in this project · only on this Mac")
                .uiFont(size: 13).foregroundColor(palette.textDim)
                .frame(maxWidth: .infinity)
                .presentationBar(palette)
        }
        .confirmationDialog(deleting.map { "Delete “\($0.name)”?" } ?? "", isPresented: isConfirmingDelete, presenting: deleting) { doomed in
            Button("Delete", role: .destructive) { host.delete(doomed.id) }
            Button("Cancel", role: .cancel) {}
        } message: { doomed in
            Text(Self.deletionWarning(doomed))
        }
    }

    private var isConfirmingDelete: Binding<Bool> {
        Binding(get: { deleting != nil }, set: { if !$0 { deleting = nil } })
    }

    /// What deleting removes, in the words of the confirmation.
    static func deletionWarning(_ presentation: Presentation) -> String {
        let count = presentation.decks.count
        return "Its \(count == 1 ? "deck" : "\(count) decks") and generated pictures are removed from the project folder. "
            + "This cannot be undone. The other presentations are not touched."
    }

    private var empty: some View {
        VStack(spacing: 0) {
            Image(systemName: "rectangle.on.rectangle").font(.system(size: 40)).foregroundColor(palette.accent)
            Text("No presentations yet").uiFont(size: 20, weight: .bold).foregroundColor(palette.textBright)
                .padding(.top, 10).padding(.bottom, 8)
            Text("Generate a tour of this project from its code and documentation. It opens with the project's purpose and one "
                 + "end-to-end user scenario, written for a new team member.")
                .uiFont(size: 14).foregroundColor(palette.text).multilineTextAlignment(.center).lineSpacing(4)
                .padding(.bottom, 16)
            Button("New presentation") { host.createPresentation() }
                .buttonStyle(PresentationButtonStyle(kind: .primary))
                .accessibilityLabel("New presentation from the empty list")
            Text("Generation starts right away. Project content is sent to the selected provider (\(host.providerName)); files "
                 + "ignored by .gitignore and secret-like files (keys, .env, credentials) are never sent.")
                .uiFont(size: 12).foregroundColor(palette.textDim).multilineTextAlignment(.center)
                .padding(.top, 14)
        }
        .frame(maxWidth: 460)
        .padding(20)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private func hint(_ text: String) -> some View {
        Text(text).uiFont(size: 12).foregroundColor(palette.textDim).fixedSize(horizontal: false, vertical: true)
            .padding(.horizontal, 2)
    }

    private func creatingCard(_ creating: PresentationsHost.Creating) -> some View {
        Button { host.showCreation() } label: {
            HStack(spacing: 14) {
                ProgressView().controlSize(.small).frame(width: 26)
                VStack(alignment: .leading, spacing: 3) {
                    Text(creating.name).uiFont(size: 14, weight: .semibold).foregroundColor(palette.textBright)
                    Text("Generating the overview… not saved yet").uiFont(size: 12).foregroundColor(palette.textDim)
                }
                Spacer()
            }
            .cardShape(palette)
        }
        .buttonStyle(.plain)
        .accessibilityLabel("Show \(creating.name) being generated")
    }

    // MARK: A saved presentation

    private func card(_ presentation: Presentation) -> some View {
        HStack(spacing: 14) {
            if renaming == presentation.id {
                Image(systemName: "rectangle.on.rectangle").font(.system(size: 20)).foregroundColor(palette.accent).frame(width: 26)
                nameEditor(presentation)
            } else {
                Button { host.open(presentation.id) } label: { summary(presentation) }
                    .buttonStyle(.plain)
                    .accessibilityLabel("Open \(presentation.name)")
                iconButton("pencil", label: "Rename \(presentation.name)") { beginRenaming(presentation) }
                iconButton("trash", label: "Delete \(presentation.name)") { deleting = presentation }
            }
        }
        .cardShape(palette)
    }

    private func summary(_ presentation: Presentation) -> some View {
        HStack(spacing: 14) {
            Image(systemName: "rectangle.on.rectangle").font(.system(size: 20)).foregroundColor(palette.accent).frame(width: 26)
            VStack(alignment: .leading, spacing: 3) {
                Text(presentation.name).uiFont(size: 14, weight: .semibold).foregroundColor(palette.textBright).lineLimit(1)
                Text(Self.summary(presentation)).uiFont(size: 12).foregroundColor(palette.textDim).lineLimit(1)
                Text("You stopped at: " + Self.place(host.path(of: presentation), in: presentation))
                    .uiFont(size: 12).foregroundColor(palette.green).lineLimit(1)
            }
            Spacer(minLength: 8)
            if host.added == presentation.id {
                Text("NEW").uiFont(size: 10).kerning(0.4)
                    .padding(.horizontal, 7).padding(.vertical, 1)
                    .foregroundColor(palette.onAccent).background(palette.accent).clipShape(Capsule())
            }
            Text("Open ›").uiFont(size: 13, weight: .semibold).foregroundColor(palette.accent)
        }
        .contentShape(Rectangle())
    }

    private func iconButton(_ icon: String, label: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: icon).font(.system(size: 12)).foregroundColor(palette.textDim)
                .frame(width: 26, height: 26)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .help(label)
        .accessibilityLabel(label)
    }

    private func nameEditor(_ presentation: Presentation) -> some View {
        HStack(spacing: 8) {
            TextField("Name", text: $draft)
                .textFieldStyle(.roundedBorder)
                .uiFont(size: 13)
                .focused($nameHasFocus)
                .onSubmit { commitName(of: presentation) }
                .onExitCommand { renaming = nil }
                .accessibilityLabel("Name of the presentation")
            Button("Save") { commitName(of: presentation) }
                .buttonStyle(PresentationButtonStyle(kind: .primary))
                .disabled(draft.trimmingCharacters(in: .whitespaces).isEmpty)
                .accessibilityLabel("Save name")
            Button("Cancel") { renaming = nil }
                .buttonStyle(PresentationButtonStyle())
                .accessibilityLabel("Cancel renaming")
        }
    }

    private func beginRenaming(_ presentation: Presentation) {
        draft = presentation.name
        renaming = presentation.id
        nameHasFocus = true
    }

    /// A name the host refuses (another presentation has it) leaves the field open, with the reason above the list.
    private func commitName(of presentation: Presentation) {
        if host.rename(presentation.id, to: draft) { renaming = nil }
    }

    static func summary(_ presentation: Presentation) -> String {
        let count = presentation.decks.count
        return "\(count) \(count == 1 ? "deck" : "decks") · " + presentation.decks.map(\.title).joined(separator: ", ")
    }

    /// The reader's path in words: each deck with the slide the reader is on.
    static func place(_ path: [ReaderStep], in presentation: Presentation) -> String {
        path.compactMap { step in
            presentation.deck(step.deckID).map { "\($0.title) \(step.slide + 1)/\($0.slides.count)" }
        }.joined(separator: " › ")
    }
}

private extension View {
    func cardShape(_ palette: AppPalette) -> some View {
        self.padding(.horizontal, 16).padding(.vertical, 12)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(palette.bgInput)
            .clipShape(RoundedRectangle(cornerRadius: 8))
            .overlay(RoundedRectangle(cornerRadius: 8).stroke(palette.border, lineWidth: 1))
            .shadow(color: .black.opacity(0.05), radius: 2, y: 1)
            .contentShape(RoundedRectangle(cornerRadius: 8))
    }
}
