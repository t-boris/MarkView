import Foundation

/// One entry of the notification list.
public struct AssistantNotice: Equatable, Sendable, Identifiable {
    /// How a work ended.
    public enum Ending: Equatable, Sendable {
        case completed
        case failed(String)
        case cancelled
    }

    public enum Content: Equatable, Sendable {
        case question(AssistantQuestion)
        /// A background work that had asked or reported ended; the assumptions it went on with.
        case ended(Ending, assumptions: [String])
        /// A finished Cockpit run left items for the owner.
        case itemsWait(count: Int, run: UUID, summary: String)
    }

    public let id: UUID
    public let name: String
    public let project: String?
    public let date: Date
    public internal(set) var content: Content

    public var question: AssistantQuestion? {
        if case .question(let question) = content { return question }
        return nil
    }
    public var needsAnswer: Bool { question?.isPending == true }
    /// When it last changed: a settled question is news again.
    public var changedAt: Date { question?.settledAt ?? date }
}

/// The latest progress note of one background work.
public struct AssistantWorkStatus: Equatable, Sendable, Identifiable {
    public let id: UUID
    public let name: String
    public let project: String?
    public let startedAt: Date
    public internal(set) var note: String
    public internal(set) var notedAt: Date
}

/// The questions of assistants, the progress of background works and their ends: a value, so that every rule of who may answer what
/// and when is checked without an app. Nothing here is stored: a restart begins with an empty inbox and the
/// marks of the questions that waited when the app went (`lost`).
public struct AssistantInbox: Equatable, Sendable {
    /// How many settled notices are kept.
    public static let historyLimit = 100
    public static let noteLimit = 200

    /// Newest first.
    public private(set) var notices: [AssistantNotice] = []
    /// In the order the works posted their first note.
    public private(set) var statuses: [AssistantWorkStatus] = []
    private var working: [UUID: Working] = [:]

    private struct Working: Equatable, Sendable {
        let asker: AssistantAsker
        let startedAt: Date
        var spoke = false
        var assumptions: [String] = []
    }

    public init() {}

    // MARK: Questions

    /// Posts a question; throws why it cannot be asked. `wait` is how long a background question may stay without an answer.
    public mutating func ask(_ draft: AssistantQuestionDraft, by asker: AssistantAsker, wait: TimeInterval, now: Date) throws -> AssistantQuestion {
        if let problem = draft.problem(for: asker.kind) { throw problem }
        let limited = asker.kind == .background && !draft.ownerOnly
        let question = AssistantQuestion(id: UUID(), asker: asker, draft: draft, askedAt: now,
                                         deadline: limited ? now.addingTimeInterval(wait) : nil)
        working[asker.id]?.spoke = true
        insert(AssistantNotice(id: question.id, name: asker.name, project: asker.project, date: now, content: .question(question)))
        return question
    }

    public func question(_ id: UUID) -> AssistantQuestion? { notices.first { $0.id == id }?.question }

    /// The person's answer; nil when the question is settled already, so a second answer is never delivered.
    public mutating func answer(_ id: UUID, with text: String, in place: AssistantQuestion.Place, now: Date) -> AssistantAnswer? {
        let text = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty, settle(id, as: .answered(text, place), now: now) != nil else { return nil }
        return .person(text, place)
    }

    /// The person dismissed it.
    public mutating func dismiss(_ id: UUID, now: Date) -> AssistantAnswer? {
        guard let question = question(id), question.isPending else { return nil }
        if question.takesRecommendation { return assume(question, .dismissed, now: now) }
        return settle(id, as: .noAnswer, now: now).map { _ in .none }
    }

    /// The wait may be over: the recommendation, when it is and nobody answered.
    public mutating func expire(_ id: UUID, now: Date) -> AssistantAnswer? {
        guard let question = question(id), question.isPending, let deadline = question.deadline, now >= deadline else { return nil }
        return assume(question, .waited(deadline.timeIntervalSince(question.askedAt)), now: now)
    }

    /// The asker stopped waiting or ended: nothing is delivered and nobody can answer any more.
    @discardableResult
    public mutating func withdraw(_ id: UUID, reason: String, now: Date) -> Bool {
        settle(id, as: .stale(reason), now: now) != nil
    }

    /// Every pending question of an asker that ended, withdrawn; returns their ids.
    public mutating func withdrawAll(of asker: UUID, reason: String, now: Date) -> [UUID] {
        let pending = notices.compactMap(\.question).filter { $0.isPending && $0.asker.id == asker }.map(\.id)
        for id in pending { withdraw(id, reason: reason, now: now) }
        return pending
    }

    /// A question that waited when the app went: shown as no longer relevant. Its asker is gone, so nobody can answer it.
    public mutating func lost(_ draft: AssistantQuestionDraft, by asker: AssistantAsker, askedAt: Date, reason: String, now: Date) {
        var question = AssistantQuestion(id: UUID(), asker: asker, draft: draft, askedAt: askedAt, deadline: nil)
        question.state = .stale(reason)
        question.settledAt = now
        insert(AssistantNotice(id: question.id, name: asker.name, project: asker.project, date: askedAt, content: .question(question)))
    }

    private mutating func assume(_ question: AssistantQuestion, _ cause: AssistantQuestion.Cause, now: Date) -> AssistantAnswer? {
        guard let advice = question.draft.recommendation,
              settle(question.id, as: .assumed(advice, cause), now: now) != nil else { return nil }
        working[question.asker.id]?.assumptions.append(advice)
        return .recommendation(advice, cause)
    }

    private mutating func settle(_ id: UUID, as state: AssistantQuestion.State, now: Date) -> AssistantQuestion? {
        guard let index = notices.firstIndex(where: { $0.id == id }), var question = notices[index].question, question.isPending else { return nil }
        question.state = state
        question.settledAt = now
        notices[index].content = .question(question)
        return question
    }

    // MARK: Background works

    public mutating func begin(_ asker: AssistantAsker, now: Date) { working[asker.id] = Working(asker: asker, startedAt: now) }

    /// The work's latest note replaces the one before; false when the work is not running or the note is empty.
    @discardableResult
    public mutating func note(_ text: String, by id: UUID, now: Date) -> Bool {
        let line = text.split(whereSeparator: \.isWhitespace).joined(separator: " ")
        guard let work = working[id], !line.isEmpty else { return false }
        working[id]?.spoke = true
        let shown = String(line.prefix(Self.noteLimit))
        if let index = statuses.firstIndex(where: { $0.id == id }) {
            statuses[index].note = shown
            statuses[index].notedAt = now
        } else {
            statuses.append(AssistantWorkStatus(id: id, name: work.asker.name, project: work.asker.project, startedAt: work.startedAt,
                                                note: shown, notedAt: now))
        }
        return true
    }

    /// The assumptions a running work went on with.
    public func assumptions(of id: UUID) -> [String] { working[id]?.assumptions ?? [] }

    /// The work ended: its line goes, its pending questions are withdrawn (their ids are returned), and a work that had asked or
    /// reported leaves a notice. A work that did neither ends silently.
    public mutating func end(_ id: UUID, _ ending: AssistantNotice.Ending, now: Date) -> [UUID] {
        guard let work = working.removeValue(forKey: id) else { return [] }
        statuses.removeAll { $0.id == id }
        let withdrawn = withdrawAll(of: id, reason: Self.reason(work.asker.name, ending), now: now)
        if work.spoke {
            insert(AssistantNotice(id: UUID(), name: work.asker.name, project: work.asker.project, date: now,
                                   content: .ended(ending, assumptions: work.assumptions)))
        }
        return withdrawn
    }

    private static func reason(_ name: String, _ ending: AssistantNotice.Ending) -> String {
        switch ending {
        case .completed: return "\(name) ended"
        case .failed: return "\(name) failed"
        case .cancelled: return "\(name) was cancelled"
        }
    }

    // MARK: Cockpit

    /// A finished run left `count` items for its owner: one notice per run, however often it is said.
    public mutating func itemsWait(_ count: Int, run: UUID, name: String, project: String?, summary: String, now: Date) {
        guard count > 0, !notices.contains(where: { if case .itemsWait(_, run, _) = $0.content { return true } else { return false } }) else { return }
        insert(AssistantNotice(id: UUID(), name: name, project: project, date: now, content: .itemsWait(count: count, run: run, summary: summary)))
    }

    // MARK: What a window shows

    /// The notices of a window on `project`: questions to answer first, then the newest.
    public func list(for project: String?) -> [AssistantNotice] {
        let shown = notices.filter { $0.project == nil || $0.project == project }
        return shown.filter(\.needsAnswer) + shown.filter { !$0.needsAnswer }
    }

    public func statuses(for project: String?) -> [AssistantWorkStatus] {
        statuses.filter { $0.project == nil || $0.project == project }
    }

    private mutating func insert(_ notice: AssistantNotice) {
        notices.insert(notice, at: 0)
        var settled = 0
        notices.removeAll { item in
            guard !item.needsAnswer else { return false }
            settled += 1
            return settled > Self.historyLimit
        }
    }
}
