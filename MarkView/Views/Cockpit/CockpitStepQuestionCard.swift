import SwiftUI
#if canImport(MarkViewCore)
import MarkViewCore
#endif

/// The step's side of a question that waits for the person in a run without a supervisor: it can be answered here or in the
/// notification, and the first answer counts.
struct CockpitStepQuestionCard: View {
    @Environment(\.palette) private var palette
    @ObservedObject private var questions = AssistantQuestions.shared
    let run: CockpitRun
    @State private var reply = ""
    @FocusState private var focused: Bool

    var body: some View {
        ForEach(Array(run.plan.steps.enumerated()), id: \.element.id) { index, step in
            if let question = questions.pending(of: step.id) { card(question, number: index + 1) }
        }
    }

    private func card(_ question: AssistantQuestion, number: Int) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            said("Step \(number) asks \u{00B7} \(CockpitFormat.moment(question.askedAt))", tint: palette.blue) {
                Text(verbatim: question.draft.text).uiFont(size: 12).textSelection(.enabled).fixedSize(horizontal: false, vertical: true)
                ForEach(Array(question.draft.options.enumerated()), id: \.offset) { _, option in
                    Button { answer(question, option) } label: { Text(verbatim: option).lineLimit(3) }.buttonStyle(.bordered).controlSize(.small)
                }
            }
            said("Waiting for you", tint: palette.orange) {
                Text("The supervisor is off: the question went to you as a notification. Answer there or here; the step neither proceeds nor times out until you answer or dismiss it.")
                    .uiFont(size: 11).foregroundColor(palette.textDim).fixedSize(horizontal: false, vertical: true)
            }
            DictationInput(text: $reply, isFocused: { focused }, resetOn: question.id) { voice in
                HStack(spacing: 8) {
                    TextField("Reply to step \(number)\u{2026}", text: $reply).textFieldStyle(.roundedBorder).focused($focused)
                        .onSubmit { answer(question, reply) }
                    voice.mic(compact: true)
                    Button("Send") { answer(question, reply) }.disabled(reply.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                }
                voice.status
            }
        }
        .cockpitCard(outline: palette.orange)
    }

    private func answer(_ question: AssistantQuestion, _ text: String) {
        if questions.answer(question.id, with: text, in: .conversation) { reply = "" }
    }

    private func said<Content: View>(_ who: String, tint: Color, @ViewBuilder _ content: () -> Content) -> some View {
        VStack(alignment: .leading, spacing: 3) {
            Text(who).uiFont(size: 10).foregroundColor(palette.textDim)
            content()
        }
        .padding(.leading, 9).overlay(alignment: .leading) { Rectangle().fill(tint).frame(width: 2) }
    }
}
