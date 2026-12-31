import Foundation

// The calls of an assistant's session, read from the log the assistant itself keeps. Each assistant's own format turns the
// lines of its log into `SessionLogEvent`s; `SessionLogFold` turns the events into the entries of the usage ledger. The fold
// knows no assistant: what a line means is the format's business, what a call counts is decided here once for all of them.

/// What a turn of a session did, as its log states it. The type of work of a turn nobody declared one for is read from these.
public enum SessionTurnFact: String, Codable, Hashable, Sendable, CaseIterable {
    /// A file was written or edited, by a tool that does only that.
    case changedFiles
    /// The web was searched, or a page was fetched from it.
    case searchedWeb
    /// Something was run or called whose effect the log does not state: a shell command, a tool of an MCP server.
    case acted
    /// Files were read or searched, by a tool that only reads.
    case read
}

extension UsageWork {
    /// The types of work a turn can show by what it did, from the one that shows least: each fact of a turn can only move
    /// it further along.
    private static let shown: [UsageWork] = [.conversation, .analysis, .notStated, .research, .coding]

    /// The type of work of a turn nobody declared one for, from what the turn did. A turn that only ran commands is not
    /// stated: the log does not say whether a command read or changed anything, and nothing is guessed from its text.
    public init(doing facts: Set<SessionTurnFact>) {
        if facts.contains(.changedFiles) {
            self = .coding
        } else if facts.contains(.searchedWeb) {
            self = .research
        } else if facts.contains(.acted) {
            self = .notStated
        } else if facts.contains(.read) {
            self = .analysis
        } else {
            self = .conversation
        }
    }

    /// The types a turn shows before it shows this one; empty for a type no turn shows by itself.
    public var shownLess: [UsageWork] {
        Self.shown.firstIndex(of: self).map { Array(Self.shown[..<$0]) } ?? []
    }
}

/// One line of a model call in a session log. A log may write one call on several lines: they carry the same `key`.
public struct SessionLogCall: Hashable, Sendable {
    /// What makes the call one call within its assistant: the ids its log gives it.
    public var key: String
    /// The conversation inside the log the call belongs to: "" for the session's own, the id of a subagent for its own.
    public var thread: String
    public var at: Date
    /// The turn the line names; nil when it is the turn its thread is in.
    public var turn: String?
    /// The session, folder, model and effort the line names; nil for what the log states once for the lines after it.
    public var session: String?
    public var folder: String?
    public var model: String?
    public var effort: String?
    public var tokens: UsageTokens
    /// What the call asked to be done.
    public var did: Set<SessionTurnFact>
    /// A subagent of the session made the call, not the session's own conversation.
    public var subagent: Bool

    public init(key: String, thread: String = "", at: Date, turn: String? = nil, session: String? = nil, folder: String? = nil,
                model: String? = nil, effort: String? = nil, tokens: UsageTokens, did: Set<SessionTurnFact> = [], subagent: Bool = false) {
        self.key = key
        self.thread = thread
        self.at = at
        self.turn = turn
        self.session = session
        self.folder = folder
        self.model = model
        self.effort = effort
        self.tokens = tokens
        self.did = did
        self.subagent = subagent
    }
}

/// What the time was that a thread stood before it goes on, as its log states it.
public enum SessionPause: Hashable, Sendable {
    /// A tool the assistant ran without asking the person: the assistant's work, when its call asked for a tool with an effect.
    case tool
    /// A tool that says how long it ran: that much of the time is the assistant's work.
    case ran(seconds: Double)
    /// The person was asked and answered here: the time is waiting for the person.
    case person
    /// The log does not say: the time is nobody's.
    case unknown
}

/// What a line of a session log says, as far as the account of usage needs it.
public enum SessionLogEvent: Hashable, Sendable {
    /// The session the log is of, and the folder it runs in.
    case session(id: String?, folder: String?)
    /// What the calls after this line run with, in a log whose call lines do not say it themselves.
    case settings(model: String?, effort: String?, folder: String?)
    /// A turn begins in `thread`: a prompt of the person, or the task a subagent is given.
    case turn(id: String, thread: String, at: Date)
    /// `thread` goes on in its running turn: a tool it had asked for ended, or it stood still. A call after it is timed from
    /// here, and `after` says whose the time before it was.
    case resumed(thread: String, at: Date, after: SessionPause)
    case call(SessionLogCall)
    /// What the running turn of `thread` did, stated outside a call line.
    case did(SessionTurnFact, thread: String)
}

/// What the reader of a log file has to remember between two readings of it.
public struct SessionLogState: Codable, Hashable, Sendable {
    public var session: String?
    public var folder: String?
    public var model: String?
    public var effort: String?
    public var threads: [String: Thread] = [:]

    public struct Thread: Codable, Hashable, Sendable {
        /// When the thread's latest event was (seconds since 1970); nil before its first.
        public var last: Double?
        /// The running turn; "" before the first one.
        public var turn = ""
        /// What the running turn did so far.
        public var facts: Set<SessionTurnFact> = []
        /// The call whose lines are being read.
        public var call: Call?
        /// Seconds the thread's tools ran since its latest call: the next call counts them as its work.
        public var ran = 0.0
        /// Seconds the thread waited for the person since its latest call: the next call counts them as waited.
        public var waited = 0.0

        public init() {}
    }

    public struct Call: Codable, Hashable, Sendable {
        public var key: String
        public var started: Double
        /// The event the call followed; nil for a call nothing in the log precedes.
        public var since: Double?
        /// Seconds the tools before the call ran, and seconds the thread waited for the person before it.
        public var ran = 0.0
        public var waited = 0.0
        /// The call asked for a tool with an effect or a reading (not only for one that manages the conversation).
        public var asked = false
    }

    public init() {}
}

/// Turns the events of one log file, in the order of its lines, into entries of the usage ledger.
///
/// - A call is one entry, whatever number of lines it is written on; its figures are the largest its lines state (an early
///   line of a call may state fewer tokens than its last one).
/// - A call's time is the model's own (from the event before it in its thread: the prompt of its turn, the end of a tool it
///   had asked for, the call before it; to its last line) and the time the tools before it ran, as far as the log states that
///   they ran without the person (`SessionPause`). The time the person took to answer a question or to allow a tool is the
///   call's `waited`. Where a log does not say whose the time was, it is nobody's: a command that ran for an hour cannot be
///   told from one that waited an hour for the person's permission. A subagent is a thread of its own, so its time is counted
///   once, in it: the thread that waits for it does not count that wait.
/// - A call's type of work is its turn's: what the turn did, as far as it has been read. A later call can raise the type of
///   the whole turn (`drain` names such turns).
/// - A call a subagent made is marked as that part of the session (`subagent`).
///
/// The entries are filed as sessions nobody started from MarkView, under their own folder; the reader re-files those MarkView
/// knows more about.
public struct SessionLogFold: Sendable {
    /// The operation every call of a session is recorded under.
    public static let operation = "session"
    /// The part of that operation the calls of a session's subagents are.
    public static let subagent = "subagent"

    public let assistant: String
    public private(set) var state: SessionLogState
    private var order: [String] = []
    private var found: [String: UsageEntry] = [:]
    private var raised: [UsageTurnWork] = []

    public init(assistant: String, state: SessionLogState = SessionLogState()) {
        self.assistant = assistant
        self.state = state
    }

    public mutating func take(_ event: SessionLogEvent) {
        switch event {
        case .session(let id, let folder):
            state.session = id ?? state.session
            state.folder = folder ?? state.folder
        case .settings(let model, let effort, let folder):
            state.model = model ?? state.model
            state.effort = effort ?? state.effort
            state.folder = folder ?? state.folder
        case .turn(let id, let name, let at):
            var thread = state.threads[name] ?? SessionLogState.Thread()
            (thread.turn, thread.facts, thread.call, thread.last) = (id, [], nil, at.timeIntervalSince1970)
            (thread.ran, thread.waited) = (0, 0)
            state.threads[name] = thread
        case .resumed(let name, let at, let pause):
            var thread = state.threads[name] ?? SessionLogState.Thread()
            let moment = at.timeIntervalSince1970
            let stood = thread.last.map { max(0, moment - $0) } ?? 0
            switch pause {
            case .tool: if thread.call?.asked == true { thread.ran += stood }
            case .ran(let seconds): thread.ran += min(max(0, seconds), stood)
            case .person: thread.waited += stood
            case .unknown: break
            }
            thread.last = max(thread.last ?? moment, moment)
            state.threads[name] = thread
        case .did(let fact, let name):
            var thread = state.threads[name] ?? SessionLogState.Thread()
            note([fact], in: &thread)
            state.threads[name] = thread
        case .call(let line):
            take(line)
        }
    }

    /// The calls read since the last time, in the order they began, and the turns whose type of work rose meanwhile.
    public mutating func drain() -> (entries: [UsageEntry], turns: [UsageTurnWork]) {
        defer { (order, found, raised) = ([], [:], []) }
        return (order.compactMap { found[$0] }, raised)
    }

    private mutating func take(_ line: SessionLogCall) {
        var thread = state.threads[line.thread] ?? SessionLogState.Thread()
        let at = line.at.timeIntervalSince1970
        if let named = line.turn, named != thread.turn { (thread.turn, thread.facts) = (named, []) }
        if let session = line.session, !session.isEmpty { state.session = session }
        if thread.call?.key != line.key {
            thread.call = SessionLogState.Call(key: line.key, started: at, since: thread.last, ran: thread.ran, waited: thread.waited)
            (thread.ran, thread.waited) = (0, 0)
        }
        if !line.did.isEmpty { thread.call?.asked = true }
        thread.last = max(thread.last ?? at, at)
        note(line.did, in: &thread)
        state.threads[line.thread] = thread
        guard let call = thread.call else { return }

        let key = assistant + ":" + line.key
        let folder = line.folder ?? state.folder ?? ""
        var entry = found[key] ?? UsageEntry(
            key: key, started: Date(timeIntervalSince1970: call.started), seconds: 0, project: folder, operation: Self.operation,
            work: .conversation, assistant: assistant, model: "", tokens: UsageTokens(), source: .outside,
            session: state.session ?? "", turn: thread.turn, folder: folder)
        if found[key] == nil { order.append(key) }
        entry.seconds = max(entry.seconds, call.ran + (call.since.map { max(0, at - $0) } ?? 0))
        entry.waited = max(entry.waited, call.waited)
        entry.tokens.raise(to: line.tokens)
        entry.work = UsageWork(doing: thread.facts)
        if line.subagent { entry.detail = Self.subagent }
        if let model = line.model ?? state.model, !model.isEmpty { entry.model = model }
        if let effort = line.effort ?? state.effort, !effort.isEmpty { entry.effort = effort }
        found[key] = entry
    }

    /// Adds what a turn did; a turn whose type of work rises by it is named to `drain`, so its earlier calls follow.
    private mutating func note(_ facts: Set<SessionTurnFact>, in thread: inout SessionLogState.Thread) {
        let before = UsageWork(doing: thread.facts)
        thread.facts.formUnion(facts)
        let work = UsageWork(doing: thread.facts)
        guard work != before, !thread.turn.isEmpty, let session = state.session, !session.isEmpty else { return }
        raised.removeAll { $0.session == session && $0.turn == thread.turn }
        raised.append(UsageTurnWork(assistant: assistant, session: session, turn: thread.turn, work: work))
    }
}
