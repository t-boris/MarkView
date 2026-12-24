import SwiftUI
#if canImport(MarkViewCore)
import MarkViewCore
#endif

/// What the person has picked or typed for a question and not sent yet.
struct AssistantAnswerDraft: Equatable {
    var choice: String?
    var text = ""

    /// The typed answer goes before the picked option.
    var answer: String? {
        let typed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        return typed.isEmpty ? choice : typed
    }
}

/// The options of a question and the field for another answer. Everything the asker wrote is shown as plain text.
struct AssistantAnswerForm: View {
    @Environment(\.palette) private var palette
    let question: AssistantQuestion
    @Binding var draft: AssistantAnswerDraft
    let send: (String) -> Void
    let dismiss: () -> Void
    @FocusState private var focused: Bool

    private struct Choice: Identifiable {
        let id: Int
        let text: String
        let recommended: Bool
    }

    /// The options, after the recommendation when it is none of them.
    private var choices: [Choice] {
        let advice = question.draft.recommendation
        let options = question.draft.options
        let own = advice.map { options.contains($0) ? [] : [$0] } ?? []
        return (own + options).enumerated().map { Choice(id: $0.offset, text: $0.element, recommended: $0.element == advice) }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 5) {
            ForEach(choices) { row($0) }
            DictationInput(text: $draft.text, isFocused: { focused }, resetOn: question.id) { voice in
                HStack(spacing: 6) {
                    TextField(choices.isEmpty ? "Your answer\u{2026}" : "Another answer\u{2026}", text: $draft.text)
                        .textFieldStyle(.plain).uiFont(size: 11).foregroundColor(palette.text)
                        .focused($focused).onSubmit(submit)
                        .padding(.horizontal, 7).frame(minHeight: 22)
                        .background(RoundedRectangle(cornerRadius: 4).fill(palette.bgInput))
                        .overlay(RoundedRectangle(cornerRadius: 4).stroke(palette.border))
                    voice.mic(compact: true)
                    SmallButton(title: "Answer", prominent: true, action: submit).disabled(draft.answer == nil).opacity(draft.answer == nil ? 0.5 : 1)
                    SmallButton(title: "Dismiss", action: dismiss)
                }
                voice.status
            }
        }
    }

    private func submit() {
        if let answer = draft.answer { send(answer) }
    }

    private func row(_ choice: Choice) -> some View {
        let picked = draft.choice == choice.text
        return Button { draft.choice = picked ? nil : choice.text } label: {
            HStack(spacing: 7) {
                Image(systemName: picked ? "largecircle.fill.circle" : "circle").uiFont(size: 10).foregroundColor(picked ? palette.blue : palette.textDim)
                Text(verbatim: choice.text).uiFont(size: 11).foregroundColor(palette.text)
                    .multilineTextAlignment(.leading).fixedSize(horizontal: false, vertical: true)
                Spacer(minLength: 4)
                if choice.recommended {
                    Text("RECOMMENDED BY THE ASKER").uiFont(size: 8, weight: .medium).foregroundColor(palette.blue).fixedSize()
                }
            }
            .padding(.horizontal, 8).padding(.vertical, 5)
            .background(RoundedRectangle(cornerRadius: 5).fill(palette.bgInput))
            .overlay(RoundedRectangle(cornerRadius: 5).stroke(choice.recommended || picked ? palette.blue.opacity(0.6) : palette.border))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(choice.recommended ? "\(choice.text), recommended by the asker" : choice.text)
        .accessibilityAddTraits(picked ? .isSelected : [])
    }
}
