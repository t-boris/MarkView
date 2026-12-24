import AppKit
import SwiftUI

/// The review conversation on the right of the preview and the field where the next request is written.
extension PrototypeStudioView {
    // MARK: Conversation

    var conversation: some View {
        VStack(spacing: 0) {
            messageLog
            Divider().background(palette.border)
            composer
        }
        .background(palette.bgSidebar)
    }

    private var messageLog: some View {
        ScrollViewReader { proxy in
            ScrollView {
                messageColumn
            }
            .onChange(of: session.messages.count) { _ in scrollToLastMessage(proxy) }
        }
    }

    private func scrollToLastMessage(_ proxy: ScrollViewProxy) {
        if let last = session.messages.last { withAnimation { proxy.scrollTo(last.id, anchor: .bottom) } }
    }

    private var messageColumn: some View {
        VStack(alignment: .leading, spacing: 10) {
            ForEach(session.messages) { message in
                bubble(message).id(message.id)
            }
            if session.isBusy && session.hasSite {
                PrototypeProgressView(session: session, maxLogHeight: 150).id("stage")
            }
        }
        .padding(12)
    }

    private func bubble(_ message: PrototypeSession.Message) -> some View {
        let color: Color = message.role == .user ? palette.bgActive : message.role == .error ? palette.red.opacity(0.18) : palette.bg
        return VStack(alignment: .leading, spacing: 6) {
            Text(message.text)
                .uiFont(size: 11).foregroundColor(palette.text)
                .textSelection(.enabled)
            if let request = message.retry {
                retryButtons(request)
            }
            if !message.images.isEmpty {
                imageStrip(message.images)
            }
        }
        .padding(8)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(RoundedRectangle(cornerRadius: 6).fill(color))
    }

    private func retryButtons(_ request: PrototypeSession.Request) -> some View {
        HStack(spacing: 8) {
            Button("Retry") { session.retry(request) }.disabled(session.isBusy)
            Button("Edit in the field") { session.edit(request) }
        }
        .controlSize(.small)
    }

    private func imageStrip(_ images: [NSImage]) -> some View {
        HStack(spacing: 4) {
            ForEach(Array(images.enumerated()), id: \.offset) { _, image in
                Image(nsImage: image).resizable().scaledToFit().frame(maxWidth: 90, maxHeight: 60)
                    .clipShape(RoundedRectangle(cornerRadius: 3))
            }
        }
    }

    // MARK: Composer

    private var composer: some View {
        DictationInput(text: $draft, isFocused: { draftFocused }) { voice in
            composerColumn(voice)
                .padding(10)
                .onChange(of: session.restoredDraft) { text in
                    guard let text else { return }
                    draft = text
                    session.restoredDraft = nil
                    draftFocused = true
                }
        }
    }

    private func composerColumn(_ voice: DictationParts) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            targetRow
            if let pick = session.pick {
                pickDetails(pick)
            } else if session.pickMode {
                Text("Click an element in the preview.").uiFont(size: 10).foregroundColor(palette.blue)
            }
            ImageAttachmentStrip(attachments: $session.attachments)
            requestField(voice)
            voice.status
            sendRow
        }
    }

    /// What the next request is about (REQ-008): the whole prototype unless a screen or a component is chosen here, or an element is pointed at.
    private var targetRow: some View {
        HStack(spacing: 6) {
            targetMenu
            targetSummary
            Spacer()
        }
    }

    private var targetMenu: some View {
        Menu {
            targetMenuItems
        } label: {
            Label(session.target.map { "\($0.kind): \($0.name)" } ?? (session.pick == nil ? "About: whole prototype" : "About: the pointed-at element"),
                  systemImage: "scope")
        }
        .menuStyle(.borderlessButton).fixedSize().controlSize(.small)
        .disabled(!session.hasSite || session.isBusy)
        .help("Choose what your next request is about: the whole prototype, one screen or one source component. Point at an element in the preview to aim it at that element.")
    }

    @ViewBuilder
    private var targetMenuItems: some View {
        Button("Whole prototype") { session.target = nil; session.pick = nil }
        targetSection("Screens", session.screenTargets, id: \.name) { $0.name }
        targetSection("Components", session.componentTargets, id: \.detail) { $0.name + "  ·  " + ($0.detail ?? "") }
    }

    @ViewBuilder
    private func targetSection<ID: Hashable>(_ title: String, _ targets: [PrototypeAI.Target], id: KeyPath<PrototypeAI.Target, ID>,
                                             label: @escaping (PrototypeAI.Target) -> String) -> some View {
        if !targets.isEmpty {
            Section(title) {
                ForEach(targets, id: id) { item in targetButton(item, title: label(item)) }
            }
        }
    }

    private func targetButton(_ target: PrototypeAI.Target, title: String) -> some View {
        Button(title) { session.target = target }
    }

    @ViewBuilder
    private var targetSummary: some View {
        if let target = session.target {
            if let detail = target.detail {
                Text(detail).uiFont(size: 10, design: .monospaced).foregroundColor(palette.textDim).lineLimit(1).help(detail)
            }
            Button { session.target = nil } label: { Image(systemName: "xmark.circle.fill") }
                .buttonStyle(.plain).foregroundColor(palette.textDim).help("Aim the request at the whole prototype again")
        }
    }

    /// The pointed-at element: what it is, its source component and what the assistant gets of it.
    @ViewBuilder
    private func pickDetails(_ pick: PrototypeAI.Pick) -> some View {
        pickCard(pick)
        pickedComponent(pick)
        Picker("", selection: $pickScreenshot) {
            Text("HTML").tag(false)
            Text("HTML + screenshot").tag(true)
        }
        .pickerStyle(.segmented).labelsHidden().controlSize(.small)
        .help("What the assistant gets about the pointed-at element")
        if pickScreenshot, let shot = session.pickShot, let image = NSImage(data: shot) {
            Image(nsImage: image).resizable().scaledToFit().frame(maxHeight: 60)
                .clipShape(RoundedRectangle(cornerRadius: 3))
        }
    }

    private func pickCard(_ pick: PrototypeAI.Pick) -> some View {
        HStack(spacing: 6) {
            Image(systemName: "scope").foregroundColor(palette.blue)
            Text(pick.text.isEmpty ? pick.selector : "“\(pick.text.prefix(40))” · \(pick.tag)")
                .uiFont(size: 10).foregroundColor(palette.text).lineLimit(1)
            Spacer()
            Button { session.pick = nil } label: { Image(systemName: "xmark.circle.fill") }
                .buttonStyle(.plain).foregroundColor(palette.textDim)
        }
        .padding(6).background(RoundedRectangle(cornerRadius: 5).fill(palette.selection.opacity(0.5)))
    }

    @ViewBuilder
    private func pickedComponent(_ pick: PrototypeAI.Pick) -> some View {
        if let component = pick.component, !component.isEmpty {
            // The element or its nearest marked ancestor reproduces this source file (REQ-007).
            VStack(alignment: .leading, spacing: 4) {
                HStack(spacing: 4) {
                    Text("Component:").uiFont(size: 10).foregroundColor(palette.textDim)
                    Text(component).uiFont(size: 10, design: .monospaced).foregroundColor(palette.text).lineLimit(1)
                        .help(component)
                }
                componentActions(component)
            }
            .padding(6).background(RoundedRectangle(cornerRadius: 5).fill(palette.bgInput.opacity(0.6)))
        } else if session.manifest.mode == .code {
            Text("No source component is recorded for this element.").uiFont(size: 10).foregroundColor(palette.textDim)
        }
    }

    private func requestField(_ voice: DictationParts) -> some View {
        HStack(alignment: .top, spacing: 6) {
            TextEditor(text: $draft)
                .uiFont(size: 12)
                .frame(height: 70)
                .scrollContentBackground(.hidden)
                .focused($draftFocused)
                .padding(4).background(RoundedRectangle(cornerRadius: 5).fill(palette.bgInput))
                .disabled(!session.hasSite || session.isBusy)
                .takesImageAttachments($session.attachments, text: $draft)
            ImageAttachmentMenu(attachments: $session.attachments)
                .disabled(!session.hasSite || session.isBusy)
            voice.mic()
                .padding(.top, 2)
        }
    }

    private var sendRow: some View {
        HStack {
            Button {
                session.approveAndExport()
            } label: { Label("Approve & export", systemImage: "checkmark.seal") }
            .controlSize(.small).disabled(!session.hasSite || session.isBusy)
            .help("Write SPEC.md and pack the prototype, the specification and the review history into a zip")
            if let archive = session.archive {
                Button { NSWorkspace.shared.activateFileViewerSelecting([archive]) } label: {
                    Label("Show zip", systemImage: "archivebox")
                }
                .controlSize(.small)
            }
            Spacer()
            Button("Send") { submit() }
                .keyboardShortcut(.return, modifiers: .command)
                .disabled((draft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty && session.attachments.isEmpty)
                          || session.isBusy || !session.hasSite)
        }
    }

    private func submit() {
        session.send(draft, withScreenshot: pickScreenshot)
        draft = ""
    }
}
