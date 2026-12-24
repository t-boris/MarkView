import Foundation
#if canImport(MarkViewCore)
import MarkViewCore
#endif

/// Questions about the loaded change.
extension ChangeReviewStore {
    /// Ask the AI about the loaded change — the whole of it, or one file — with the
    /// analysis and the diff as context. The answer streams into the chat.
    func askPR(question: String, path: String?, root: URL, db: SemanticDatabase?) {
        let question = question.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let overlay = prOverlay, !question.isEmpty else { return }
        let entry = ChatEntry(source: overlay.source.id, index: overlay.chat.count)
        prOverlay?.chat.append(PRChat(question: question, path: path, answer: "", pending: true))
        host.bump()
        let request = chatRequest(question: question, path: path, about: overlay)
        tasks.store(Task { [self] in
            await streamAnswer(request, into: entry, db: db)
        }, for: "ask:\(entry.index)")
    }

    private func chatRequest(question: String, path: String?, about overlay: PROverlay) -> CLICompletion.Request {
        var context = "Change: \(overlay.source.title)\n"
        if let a = overlay.analysis {
            context += "Architectural review: \(a.summary)\nRisks:\n" + a.risks.map { "- " + $0 }.joined(separator: "\n") + "\n"
        }
        let earlier = overlay.chat.suffix(4).map { "Q: \($0.question)\nA: \($0.answer)" }.joined(separator: "\n\n")
        if !earlier.isEmpty { context += "\nEarlier questions:\n" + earlier + "\n" }
        let diff = path.flatMap { path in prFileDiffs[path].map { "Diff of \(path):\n" + $0 } } ?? prDiffText
        let clipped = ChangeDiff.clipped(diff, to: 120_000)
        var request = CLICompletion.Request(
            project: host.project,
            prompt: context + "\n```diff\n" + clipped + "\n```\n\nQuestion: " + question,
            systemPrompt: """
            You are a senior engineer and architect answering a reviewer's question about a pull request. Answer \
            directly and concretely from the diff: name files, functions and lines; say when the diff does not \
            show enough to be sure. Short paragraphs or a few bullets; plain text, no headings.
            """ + "\n\n" + ActionOutputLanguage.explanationLine())
        request.model = request.xrayModel
        request.effort = "low"
        request.timeout = 300
        return request
    }

    private func streamAnswer(_ request: CLICompletion.Request, into entry: ChatEntry, db: SemanticDatabase?) async {
        let streamed = StreamedText()
        do {
            let (answer, result) = try await AIOperation<CLICompletion.Request, String>.text(name: "xray-pr-question").execute(request, onDelta: { [weak self] text in
                Task { @MainActor in self?.receive(text, into: streamed, of: entry) }
            })
            result.record(in: db)
            updateChat(entry) { $0.answer = answer.isEmpty ? streamed.value : answer }
        } catch is CancellationError {
            // `reset` ended it: the chat is not this task's any more.
            return
        } catch {
            updateChat(entry) { $0.answer = "Failed: \(error.localizedDescription)" }
        }
        updateChat(entry) { $0.pending = false }
        host.bump()
    }

    private func receive(_ delta: String, into streamed: StreamedText, of entry: ChatEntry) {
        guard isShown(entry) else { return }
        streamed.value += delta
        prOverlay?.chat[entry.index].answer = streamed.value
        tasks.coalesce(key: "ask-refresh:\(entry.index)") { self.host.bump() }
    }

    /// Whether the change the question was asked about is still the one shown.
    private func isShown(_ entry: ChatEntry) -> Bool {
        prOverlay?.source.id == entry.source && entry.index < (prOverlay?.chat.count ?? 0)
    }

    private func updateChat(_ entry: ChatEntry, _ change: (inout PRChat) -> Void) {
        guard isShown(entry), var chat = prOverlay?.chat[entry.index] else { return }
        change(&chat)
        prOverlay?.chat[entry.index] = chat
    }
}

/// One question in the chat of the change `source`.
private struct ChatEntry: Sendable {
    let source: String
    let index: Int
}
