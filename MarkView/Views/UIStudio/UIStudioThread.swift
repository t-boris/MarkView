import SwiftUI

/// The conversation about the selected element: the earlier turns oldest first and the turn the assistant is answering.
struct UIStudioThread: View {
    @Environment(\.palette) private var palette
    @Environment(\.windowCommands) private var window
    @ObservedObject var session: StudioSession
    var showEvidence: () -> Void

    private static let threadEnd = "thread-end"

    /// The conversation: the questions and changes since the session opened or was cleared, oldest at the top, then the
    /// request being answered (BUG-075). It follows the newest turn.
    var body: some View {
        ScrollViewReader { proxy in
            ScrollView {
                turns
            }
            .onAppear { scrollToEnd(proxy, animated: false) }
            .onChange(of: threadPosition) { _ in scrollToEnd(proxy, animated: true) }
        }
    }

    private var turns: some View {
        LazyVStack(alignment: .leading, spacing: 8) {
            if session.conversation.isEmpty, session.pendingTurn == nil {
                Text("A new conversation. Ask a question, ask for other data or another state (\"fill it with random numbers\", "
                     + "\"show the error\"), or ask for a change to the interface: the assistant answers, makes a new scenario, or "
                     + "edits the code, and says which. It remembers the last turns, so a follow-up can refer to them. Earlier "
                     + "changes are in History, where they can be undone.")
                    .uiFont(size: 11).foregroundColor(palette.textDim).fixedSize(horizontal: false, vertical: true)
            }
            ForEach(session.conversation) { operation in
                turn(operation)
            }
            if let pending = session.pendingTurn {
                pendingTurn(pending)
            }
            Color.clear.frame(height: 1).id(Self.threadEnd)
        }
        .padding(10)
    }

    /// Changes when a request is sent, and when a turn is added, answered or replaced.
    private var threadPosition: String {
        let last = session.conversation.last
        return "\(session.conversation.count)|\(last?.id ?? "")|\(last?.status.rawValue ?? "")|\(session.pendingTurn?.started.timeIntervalSince1970 ?? 0)"
    }

    private func scrollToEnd(_ proxy: ScrollViewProxy, animated: Bool) {
        // After the new rows are laid out.
        DispatchQueue.main.async {
            if animated {
                withAnimation(.easeOut(duration: 0.2)) { proxy.scrollTo(Self.threadEnd, anchor: .bottom) }
            } else {
                proxy.scrollTo(Self.threadEnd, anchor: .bottom)
            }
        }
    }

    private func turn(_ operation: StudioOperation) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            UIStudioOperationRow(session: session, operation: operation, compact: true, openFile: { window?.openFile($0) },
                                 showEvidence: showEvidence)
            if operation.status == .clarification { clarification(operation) }
        }
        .padding(8)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(palette.bg).cornerRadius(6)
    }

    /// The request the assistant is working on: what was asked, about which element, what the assistant is doing, Stop.
    private func pendingTurn(_ turn: StudioSession.PendingTurn) -> some View {
        VStack(alignment: .leading, spacing: 5) {
            HStack(alignment: .top, spacing: 6) {
                Image(systemName: "paperplane").uiFont(size: 10)
                    .foregroundColor(palette.blue)
                Text(turn.request).uiFont(size: 11, weight: .semibold).foregroundColor(palette.text)
                    .fixedSize(horizontal: false, vertical: true).textSelection(.enabled)
                Spacer(minLength: 0)
            }
            if !turn.element.isEmpty {
                Text(turn.element).uiFont(size: 9, design: .monospaced).foregroundColor(palette.textDim).lineLimit(1).truncationMode(.middle)
            }
            StudioAttachmentThumbnails(root: session.root, paths: turn.attachments)
            HStack(spacing: 6) {
                ProgressView().controlSize(.small).scaleEffect(0.7).frame(width: 14, height: 14)
                TimelineView(.periodic(from: turn.started, by: 1)) { context in
                    let seconds = max(0, Int(context.date.timeIntervalSince(turn.started)))
                    Text((session.busyDetail.isEmpty ? (session.busy ?? "Working") : session.busyDetail)
                         + String(format: " · %d:%02d", seconds / 60, seconds % 60))
                        .uiFont(size: 10).foregroundColor(palette.textDim).lineLimit(1).truncationMode(.middle)
                }
                Spacer(minLength: 4)
                Button("Stop") { session.cancelWork() }.controlSize(.small).help("Stop the assistant")
            }
        }
        .padding(8)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(palette.bg).cornerRadius(6)
        .overlay(RoundedRectangle(cornerRadius: 6).stroke(palette.blue.opacity(0.4)))
    }

    /// The assistant's question in a clarification turn (its scope is on the turn's row), with the options as answers.
    private func clarification(_ operation: StudioOperation) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Label("The assistant asks before changing anything", systemImage: "questionmark.bubble").uiFont(size: 10, weight: .semibold)
                .foregroundColor(palette.yellow)
            Text(operation.question ?? "").uiFont(size: 11).foregroundColor(palette.text).fixedSize(horizontal: false, vertical: true)
                .textSelection(.enabled)
            ForEach(operation.options, id: \.self) { option in
                Button(option) { session.answerClarification(operation, choice: option) }
                    .controlSize(.small).disabled(session.busy != nil)
            }
            if session.conversation.last?.id == operation.id {
                Text("Or type the answer below and press Send.").uiFont(size: 10).foregroundColor(palette.textDim)
            }
        }
    }
}
