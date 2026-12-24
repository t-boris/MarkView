import SwiftUI
#if canImport(MarkViewCore)
import MarkViewCore
#endif

/// The questions the assistant asks before it writes a scenario, and the answers to them.
extension QAGenerateSheet {
    var questionsComplete: Bool {
        discussion?.questions.allSatisfy { !(answers[$0.id] ?? "").trimmingCharacters(in: .whitespacesAndNewlines).isEmpty } ?? false
    }
    var discussionAnswers: [QAClarification] {
        history + (discussion?.questions.compactMap { question in
            let answer = (answers[question.id] ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
            return answer.isEmpty ? nil : QAClarification(question: question.question, answer: answer)
        } ?? [])
    }

    @ViewBuilder var discussionView: some View {
        if isDiscussing {
            HStack { ProgressView().controlSize(.small); Text("Asking QA questions…").uiFont(size: 11.5) }
        }
        if let discussion {
            Divider()
            Text("What we are checking").uiFont(size: 12, weight: .semibold)
            Text(discussion.understanding).uiFont(size: 11.5).textSelection(.enabled)
            if !discussion.overlooked.isEmpty { overlookedList(discussion.overlooked) }
            ForEach(discussion.questions) { question in questionCard(question) }
            if discussion.questions.isEmpty { Text("The key choices are clear. You can write the scenario.").uiFont(size: 11).foregroundColor(palette.green) }
        }
    }

    @ViewBuilder private func overlookedList(_ items: [String]) -> some View {
        Text("Worth considering").uiFont(size: 12, weight: .semibold)
        ForEach(Array(items.enumerated()), id: \.offset) { _, item in
            Text("• " + item).uiFont(size: 11.5).foregroundColor(palette.orange).fixedSize(horizontal: false, vertical: true)
        }
    }

    private func questionCard(_ question: QADiscovery.Question) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(question.question).uiFont(size: 12, weight: .semibold).fixedSize(horizontal: false, vertical: true)
            if !question.why.isEmpty { Text(question.why).uiFont(size: 10.5).foregroundColor(palette.textDim) }
            ForEach(Array(question.options.enumerated()), id: \.offset) { _, option in
                optionButton(option, for: question.id)
            }
            TextField("Your answer, or say you don't know", text: answerBinding(question.id), axis: .vertical)
                .textFieldStyle(.roundedBorder).lineLimit(1...4)
        }.padding(.vertical, 5)
    }

    private func optionButton(_ option: String, for id: String) -> some View {
        Button { answers[id] = option } label: {
            HStack(alignment: .top) {
                Image(systemName: answers[id] == option ? "checkmark.circle.fill" : "circle")
                Text(option).multilineTextAlignment(.leading).fixedSize(horizontal: false, vertical: true)
                Spacer(minLength: 0)
            }.uiFont(size: 11)
        }.buttonStyle(.bordered)
    }

    private func answerBinding(_ id: String) -> Binding<String> {
        Binding(get: { answers[id] ?? "" }, set: { answers[id] = $0 })
    }

    func askQuestions() {
        model.dismissFailure()
        problem = nil
        let request = makeRequest()
        let previousGoal = goal, previousKind = kind, previousApps = apps, previousPlayers = players
        let previousFiles = attachments, previousBase = baseID, previousAnswers = answers
        let token = UUID()
        discussionToken = token
        isDiscussing = true
        discussionTask = Task {
            defer { if discussionToken == token { isDiscussing = false } }
            do {
                let next = try await model.discuss(request)
                try Task.checkCancellation()
                guard discussionToken == token else { return }
                guard goal == previousGoal, kind == previousKind, apps == previousApps, players == previousPlayers,
                      attachments == previousFiles, baseID == previousBase, answers == previousAnswers else {
                    problem = "The proposal changed while the assistant was working. Ask questions again; your answers are kept."
                    return
                }
                history = request.clarifications
                discussion = next
                answers = [:]
            } catch is CancellationError { }
            catch { if discussionToken == token { problem = error.localizedDescription } }
        }
    }
}
