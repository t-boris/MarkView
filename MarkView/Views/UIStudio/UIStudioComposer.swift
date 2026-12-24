import SwiftUI

/// The request box under the conversation: a question or a change about the selected element or the whole page.
struct UIStudioComposer: View {
    @Environment(\.palette) private var palette
    @ObservedObject var session: StudioSession
    /// Held by the tab, so that the text stays while another inspector panel is shown.
    @Binding var draft: String
    @FocusState private var draftFocused: Bool

    var body: some View {
        DictationInput(text: $draft, isFocused: { draftFocused }) { voice in
            form(voice)
        }
    }

    private func form(_ voice: DictationParts) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            ImageAttachmentStrip(attachments: $session.attachments)
            TextEditor(text: $draft)
                .uiFont(size: 12).frame(height: 70)
                .scrollContentBackground(.hidden).background(palette.bgInput).cornerRadius(4)
                .focused($draftFocused)
                .takesImageAttachments($session.attachments, text: $draft)
            voice.status
            requestControls(voice)
        }
        .padding(8)
    }

    private func requestControls(_ voice: DictationParts) -> some View {
        HStack {
                Button("Clear") { session.clearConversation() }
                    .disabled(session.conversation.isEmpty || session.busy != nil)
                    .help("Start a new conversation: the thread empties and the assistant forgets it. Every change stays in History, where it can be undone")
                Text(session.selection == nil ? "About the whole page." : "About the selected element.")
                    .uiFont(size: 9).foregroundColor(palette.textDim)
                    .help("The assistant answers a question, makes a new scenario for a request about data or state, or edits the code, "
                          + "and the turn says which. A new scenario and a code change can both be undone.")
                Spacer()
                ImageAttachmentMenu(attachments: $session.attachments)
            voice.mic()
            Button("Send") { send() }
                .keyboardShortcut(.return, modifiers: [.command])
                .disabled(!canSend)
                .help("Send the request (⌘↩), with the images in the box. A question is answered and changes nothing; other data, a state, the "
                      + "route or the clock become a new scenario in the Scenario menu; a change to the interface edits the sources and "
                      + "MarkView verifies the rebuilt application")
        }
        .controlSize(.small)
    }

    private func send() {
        // Only a question of this conversation is answered; one from before Clear is not. With one request box, only
        // the latest turn's question is: a request sent after another turn is a request of its own (DEC-010).
        let images = session.attachments.items
        if let pending = session.conversation.last, pending.status == .clarification {
            session.answerClarification(pending, choice: draft, attachments: images)
        } else {
            session.change(draft, attachments: images)
        }
        draft = ""
        session.attachments.removeAll()
    }

    /// A request needs a text or at least one image.
    private var canSend: Bool {
        session.appURL != nil && session.busy == nil
            && (!draft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || !session.attachments.isEmpty)
    }
}
