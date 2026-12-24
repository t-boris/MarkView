import Foundation

/// Who asks: a work of the app and the kind of place it runs in. MarkView makes it from how it launched the assistant; nothing the
/// assistant says changes it.
public struct AssistantAsker: Equatable, Sendable {
    public enum Kind: Equatable, Sendable {
        /// A one-shot call: no terminal, nobody sees it work.
        case background
        /// An assistant in a terminal the person can type into.
        case terminal
        /// The agent of a Cockpit step whose run has no supervisor to ask.
        case cockpitStep
    }

    /// The work: a call, a terminal or a step. What ends takes its pending questions with it.
    public let id: UUID
    public let kind: Kind
    /// The name the person knows the work by ("Audit", "Claude Code · Terminal 2").
    public let name: String
    /// The project folder whose window shows it; nil shows it in every window.
    public let project: String?

    public init(id: UUID, kind: Kind, name: String, project: String?) {
        self.id = id
        self.kind = kind
        self.name = name
        self.project = project
    }
}

/// A question as an assistant posts it.
public struct AssistantQuestionDraft: Equatable, Sendable {
    public static let textLimit = 2_000
    public static let optionLimit = 8

    public let text: String
    public let options: [String]
    public let recommendation: String?
    /// Only the person can decide it: no recommendation is taken for them and nothing ends the wait.
    public let ownerOnly: Bool

    public enum Problem: Error, Equatable, Sendable {
        case noText, tooLong, tooManyOptions, recommendationMissing
    }

    public init(text: String, options: [String] = [], recommendation: String? = nil, ownerOnly: Bool = false) {
        self.text = Self.trimmed(text)
        self.options = options.map(Self.trimmed).filter { !$0.isEmpty }
        let advice = Self.trimmed(recommendation ?? "")
        self.recommendation = advice.isEmpty ? nil : advice
        self.ownerOnly = ownerOnly
    }

    /// Why an asker of `kind` may not post it, or nil. A background call goes on by itself after a while, so it has to say with what.
    public func problem(for kind: AssistantAsker.Kind) -> Problem? {
        if text.isEmpty { return .noText }
        if ([text, recommendation ?? ""] + options).contains(where: { $0.count > Self.textLimit }) { return .tooLong }
        if options.count > Self.optionLimit { return .tooManyOptions }
        if kind == .background, !ownerOnly, recommendation == nil { return .recommendationMissing }
        return nil
    }

    private static func trimmed(_ text: String) -> String { text.trimmingCharacters(in: .whitespacesAndNewlines) }
}

/// What the asker gets back. An asker that is gone gets nothing.
public enum AssistantAnswer: Equatable, Sendable {
    case person(String, AssistantQuestion.Place)
    /// The asker's own recommendation, because nobody answered.
    case recommendation(String, AssistantQuestion.Cause)
    case none
}

/// One question and what became of it.
public struct AssistantQuestion: Equatable, Sendable, Identifiable {
    /// Where the person answered.
    public enum Place: Equatable, Sendable { case notification, conversation }
    /// Why a recommendation was taken.
    public enum Cause: Equatable, Sendable { case waited(TimeInterval), dismissed }

    public enum State: Equatable, Sendable {
        case pending
        case answered(String, Place)
        case assumed(String, Cause)
        case noAnswer
        /// The asker ended first; the reason is for the person.
        case stale(String)
    }

    public let id: UUID
    public let asker: AssistantAsker
    public let draft: AssistantQuestionDraft
    public let askedAt: Date
    /// When the asker goes on with its recommendation; nil when the question waits without a limit.
    public let deadline: Date?
    public internal(set) var state: State = .pending
    public internal(set) var settledAt: Date?

    public var isPending: Bool { state == .pending }

    /// What a dismissal does: the recommendation of a call that has one to go on with, else an explicit "no answer".
    public var takesRecommendation: Bool { asker.kind == .background && !draft.ownerOnly && draft.recommendation != nil }
}
