import Foundation
#if canImport(MarkViewCore)
import MarkViewCore
#endif

/// The questions that wait right now, kept only so that the next start can say that they are no longer relevant. None is ever asked
/// again. The question of a Cockpit step is kept without its words.
@MainActor
final class PendingQuestionsRecord {
    struct Item: Codable, Equatable {
        enum Kind: String, Codable { case background, terminal, cockpitStep }
        let name: String
        let kind: Kind
        let project: String?
        let text: String
        let askedAt: Date

        init(_ question: AssistantQuestion) {
            name = question.asker.name
            project = question.asker.project
            askedAt = question.askedAt
            switch question.asker.kind {
            case .background: (kind, text) = (.background, question.draft.text)
            case .terminal: (kind, text) = (.terminal, question.draft.text)
            case .cockpitStep: (kind, text) = (.cockpitStep, "The step's question was not kept.")
            }
        }

        var draft: AssistantQuestionDraft { AssistantQuestionDraft(text: text) }
        var asker: AssistantAsker {
            let kind: AssistantAsker.Kind
            switch self.kind {
            case .background: kind = .background
            case .terminal: kind = .terminal
            case .cockpitStep: kind = .cockpitStep
            }
            return AssistantAsker(id: UUID(), kind: kind, name: name, project: project)
        }
    }

    private let url: URL
    private let store = SchemaVersionedStore<[Item]>()
    private var kept: [Item] = []

    init(url: URL) { self.url = url }

    static var standard: PendingQuestionsRecord {
        let support = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        return PendingQuestionsRecord(url: support.appendingPathComponent("MarkView/pending-questions.json"))
    }

    /// What the last run of the app left, once: the file is empty afterwards.
    func take() -> [Item] {
        guard case .loaded(let items, _) = store.load(from: url) else { return [] }
        try? FileManager.default.removeItem(at: url)
        return items
    }

    func keep(_ questions: [AssistantQuestion]) {
        let items = questions.map(Item.init)
        guard items != kept else { return }
        kept = items
        do {
            if items.isEmpty {
                try FileManager.default.removeItem(at: url)
            } else {
                try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
                try store.save(items, to: url, permissions: 0o600)
            }
        } catch {
            AppLog.store.error("The record of waiting questions was not written: \(error.localizedDescription)")
        }
    }
}
