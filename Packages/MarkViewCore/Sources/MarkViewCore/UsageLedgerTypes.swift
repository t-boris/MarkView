import Foundation

/// What kind of work an assistant call is. The kind is declared by whoever makes the call (the operation of a MarkView feature,
/// the category of a Cockpit step, the hand-off of a feature or a bug); it is never read from the text of a name.
public enum UsageWork: String, CaseIterable, Sendable, Codable {
    case planning, design, coding, testing, review, fixing, delivery, analysis, research, documents, conversation
    /// Nobody declared a kind for the call.
    case notStated = "none"

    public var title: String {
        switch self {
        case .planning: return "Requirements and planning"
        case .design: return "Design"
        case .coding: return "Coding"
        case .testing: return "Testing"
        case .review: return "Review"
        case .fixing: return "Fixing"
        case .delivery: return "Delivery"
        case .analysis: return "Code analysis"
        case .research: return "Research"
        case .documents: return "Documents"
        case .conversation: return "Conversation"
        case .notStated: return "Not stated"
        }
    }

    /// One word, where a row or a picker has no room for the title.
    public var shortTitle: String {
        switch self {
        case .planning: return "Planning"
        case .analysis: return "Analysis"
        default: return title
        }
    }

    /// The types somebody can state ahead for a piece of work (the planner of a Cockpit run for a step): every type but a
    /// conversation, which is no planned work, and "not stated".
    public static let planned: [UsageWork] = [.planning, .design, .analysis, .research, .coding, .testing, .review, .fixing, .documents, .delivery]
}

extension UsageWork: Identifiable {
    public var id: String { rawValue }
}

/// Where a call was started from.
public enum UsageSource: String, CaseIterable, Sendable, Codable {
    /// One call a MarkView feature made and read the answer of.
    case call
    /// A session in an AI terminal tab MarkView opened.
    case terminal
    /// A session of a Cockpit step.
    case cockpit
    /// A session nobody started from MarkView, in a project's folder.
    case outside

    public var title: String {
        switch self {
        case .call: return "MarkView feature"
        case .terminal: return "AI terminal"
        case .cockpit: return "Cockpit step"
        case .outside: return "Outside MarkView"
        }
    }
}

/// How the run of a call ended, whatever its answer was worth.
public enum UsageOutcome: String, Sendable, Codable {
    case ok, failed, timeout, cancelled
}

/// What the feature that asked made of the answer.
public enum UsageAcceptance: String, Sendable, Codable {
    case accepted
    /// Not accepted and asked again.
    case repairNeeded = "repair_needed"
    /// Not accepted, and nothing was asked after it.
    case rejected
}

/// What a call was made for: a feature, a bug, a Cockpit run (and its step), a QA run.
public struct UsageTask: Hashable, Sendable, Codable {
    public var kind: String
    public var id: String
    /// A part of the task: the step of a Cockpit run.
    public var part: String

    public init(kind: String, id: String, part: String = "") {
        self.kind = kind
        self.id = id
        self.part = part
    }

    /// The task as one value of a breakdown: "feature:checkout-redesign".
    public var key: String { kind + ":" + id }

    /// The task a breakdown value names; nil for the value of calls with no task ("").
    public init?(key: String) {
        guard let colon = key.firstIndex(of: ":"), colon != key.startIndex else { return nil }
        self.init(kind: String(key[..<colon]), id: String(key[key.index(after: colon)...]))
    }

    /// The kinds of task MarkView has, as they are stored.
    public enum Kind {
        public static let feature = "feature"
        public static let bug = "bug"
        public static let cockpit = "cockpit"
        public static let qa = "qa"
    }

    /// A feature, by its slug.
    public static func feature(_ slug: String) -> UsageTask { UsageTask(kind: Kind.feature, id: slug) }
    /// A bug, by its id ("BUG-12").
    public static func bug(_ id: String) -> UsageTask { UsageTask(kind: Kind.bug, id: id) }
    /// A Cockpit run, and the step of it a call was made for.
    public static func cockpit(run: String, step: String = "") -> UsageTask { UsageTask(kind: Kind.cockpit, id: run, part: step) }
    /// A QA scenario, and the run of it a call was made in.
    public static func qa(scenario: String, run: String = "") -> UsageTask { UsageTask(kind: Kind.qa, id: scenario, part: run) }
}

/// The tokens of a call. `input` is every input token: new ones, those written to the cache and those read from it.
public struct UsageTokens: Hashable, Sendable {
    public var input: Int
    /// Read from the cache; nil when the assistant did not say.
    public var cacheRead: Int?
    /// Written to the cache; nil when the assistant did not say.
    public var cacheWrite: Int?
    public var output: Int

    public init(input: Int = 0, cacheRead: Int? = nil, cacheWrite: Int? = nil, output: Int = 0) {
        self.input = input
        self.cacheRead = cacheRead
        self.cacheWrite = cacheWrite
        self.output = output
    }

    public var total: Int { input + output }

    /// Adds the tokens of another call. A part nobody reported stays unreported.
    public mutating func add(_ other: UsageTokens) {
        input += other.input
        output += other.output
        if let read = other.cacheRead { cacheRead = (cacheRead ?? 0) + read }
        if let written = other.cacheWrite { cacheWrite = (cacheWrite ?? 0) + written }
    }

    /// Takes each figure of a later report of the same call when it is larger: a report made while the call was still
    /// running never lowers one.
    public mutating func raise(to other: UsageTokens) {
        input = max(input, other.input)
        output = max(output, other.output)
        if let read = other.cacheRead { cacheRead = max(cacheRead ?? 0, read) }
        if let written = other.cacheWrite { cacheWrite = max(cacheWrite ?? 0, written) }
    }
}

/// One model call (or one run of an assistant's CLI), as the ledger keeps it. It holds no prompt and no answer.
public struct UsageEntry: Hashable, Sendable {
    /// What makes the call one call: read twice, it is still one entry.
    public var key: String
    /// A run that used more than one model has an entry for each: the entry of a further model names the key of the run's own
    /// entry here. It adds that model's tokens and nothing else: no call, no request and no time. "" for a run's own entry.
    public var run: String
    public var started: Date
    /// How long the assistant worked on it.
    public var seconds: Double
    /// How long it waited for an answer of the person; not part of `seconds`.
    public var waited: Double
    /// The project's folder; "" outside any project.
    public var project: String
    /// The operation's id (`AssistantOperation`), or the kind of session.
    public var operation: String
    /// What the call is about within its operation: a chapter, an environment, a slug. Never a prompt.
    public var detail: String
    public var work: UsageWork
    public var task: UsageTask?
    public var assistant: String
    /// The model the run reported or was asked for; "" when it ran on the assistant's own default and did not say which.
    public var model: String
    public var effort: String
    public var tokens: UsageTokens
    /// The model requests the entry stands for: 1 for a call read from a session, what a one-shot run reported otherwise.
    public var requests: Int
    public var outcome: UsageOutcome
    public var acceptance: UsageAcceptance?
    public var source: UsageSource
    /// The assistant's own session id; "" for a call that kept none.
    public var session: String
    /// The turn of its session the call answers (one prompt of the person, or the task a subagent was given), as the session's
    /// log names it; "" for a one-shot call and for a call the log puts in no turn.
    public var turn: String
    /// The folder the session ran in, as its log says; "" for a one-shot call. A session nobody started from MarkView is
    /// counted for the project that folder is, or lies in.
    public var folder: String

    public init(key: String, started: Date, seconds: Double, waited: Double = 0, project: String, operation: String, detail: String = "",
                work: UsageWork, task: UsageTask? = nil, assistant: String, model: String, effort: String = "", tokens: UsageTokens,
                requests: Int = 1, outcome: UsageOutcome = .ok, acceptance: UsageAcceptance? = nil, source: UsageSource,
                session: String = "", run: String = "", turn: String = "", folder: String = "") {
        self.key = key
        self.run = run
        self.started = started
        self.seconds = seconds
        self.waited = waited
        self.project = project
        self.operation = operation
        self.detail = detail
        self.work = work
        self.task = task
        self.assistant = assistant
        self.model = model
        self.effort = effort
        self.tokens = tokens
        self.requests = requests
        self.outcome = outcome
        self.acceptance = acceptance
        self.source = source
        self.session = session
        self.turn = turn
        self.folder = folder
    }
}

/// How far a log file of an assistant was read, and what its reader has to know to go on from there.
public struct UsageLogMark: Hashable, Sendable {
    public var path: String
    /// The bytes of the file that were read.
    public var offset: UInt64
    /// The reader's own state at that place, as it wrote it.
    public var state: String

    public init(path: String, offset: UInt64, state: String) {
        self.path = path
        self.offset = offset
        self.state = state
    }
}

/// The type of work a turn of a session turned out to be, once its calls showed what the turn did.
public struct UsageTurnWork: Hashable, Sendable {
    public var assistant: String
    public var session: String
    public var turn: String
    public var work: UsageWork

    public init(assistant: String, session: String, turn: String, work: UsageWork) {
        self.assistant = assistant
        self.session = session
        self.turn = turn
        self.work = work
    }
}

/// Which project a session that nobody started from MarkView is counted for.
public enum UsageFolders {
    /// The innermost of `projects` that `folder` is or lies in; the folder itself when it lies in none of them.
    public static func project(of folder: String, among projects: some Sequence<String>) -> String {
        var found = ""
        for project in projects where project.count > found.count && contains(project, folder) { found = project }
        return found.isEmpty ? folder : found
    }

    private static func contains(_ project: String, _ folder: String) -> Bool {
        guard !project.isEmpty, project != "/" else { return false }
        return folder == project || folder.hasPrefix(project.hasSuffix("/") ? project : project + "/")
    }
}

/// What MarkView knows about a session of an assistant from some moment on: who started it and what for. A session nobody
/// told the ledger about is one started outside MarkView.
public struct UsageAttribution: Hashable, Sendable {
    public var assistant: String
    public var session: String
    /// The calls of the session started at or after it are filed under this.
    public var since: Date
    public var project: String
    public var source: UsageSource
    public var task: UsageTask?
    /// The type of work somebody declared for the session (the category of a Cockpit step, the hand-off of a bug); nil leaves
    /// each call the type its own turn shows.
    public var work: UsageWork?
    /// The one-shot call of MarkView the session is kept for; nil for a session of a terminal.
    public var call: UsageSessionCall?

    public init(assistant: String, session: String, since: Date, project: String, source: UsageSource, task: UsageTask? = nil,
                work: UsageWork? = nil, call: UsageSessionCall? = nil) {
        self.assistant = assistant
        self.session = session
        self.since = since
        self.project = project
        self.source = source
        self.task = task
        self.work = work
        self.call = call
    }
}

/// A one-shot call of MarkView whose run keeps a session on disk while it runs. The run reports what its own conversation
/// used, and the call's entry holds that; what the subagents it started used is in no report, only in the session's logs.
/// Those calls are entries of their own, parts of the call (`UsageEntry.run`), under its operation.
public struct UsageSessionCall: Hashable, Sendable {
    /// The key of the call's entry.
    public var key: String
    public var operation: String
    public var detail: String

    public init(key: String, operation: String, detail: String = "") {
        self.key = key
        self.operation = operation
        self.detail = detail
    }
}

/// What a breakdown groups by, and what a filter matches. The task of an entry is the one it counts for: the task it was
/// filed under, or the task that one was made for (`UsageLedger.file(_:of:under:)`).
public enum UsageDimension: String, CaseIterable, Sendable {
    case work, project, task, model, assistant, operation, source, session
}

/// Which entries a figure is summed over.
public struct UsageFilter: Hashable, Sendable {
    /// Entries started at or after it.
    public var from: Date?
    /// Entries started before it.
    public var to: Date?
    /// Exact values of dimensions; a task is its `UsageTask.key`, "" the entries with no task. A task matches its own entries
    /// and those of the tasks made for it.
    public var matching: [UsageDimension: String]
    public var only: Kind?

    public enum Kind: String, Sendable {
        /// Calls whose answer was not accepted (asked again or rejected).
        case notAccepted
        /// Calls whose run failed, timed out or was cancelled.
        case failed
        /// Sessions: everything that is not a one-shot call.
        case sessions
    }

    public init(from: Date? = nil, to: Date? = nil, matching: [UsageDimension: String] = [:], only: Kind? = nil) {
        self.from = from
        self.to = to
        self.matching = matching
        self.only = only
    }
}

/// The sum of a set of entries.
public struct UsageSum: Hashable, Sendable {
    public var input = 0
    /// Of `input`, read from the cache, in the entries that say so.
    public var cacheRead = 0
    /// Of `input`, written to the cache, in the entries that say so.
    public var cacheWrite = 0
    public var output = 0
    public var requests = 0
    /// Calls: the entries that stand for themselves, not those a run adds for a further model.
    public var entries = 0
    public var seconds = 0.0
    public var waited = 0.0
    /// Calls whose answer was not accepted, and the tokens they used.
    public var notAccepted = 0
    public var notAcceptedTokens = 0
    /// Calls whose run did not end well, and the tokens they had used.
    public var failed = 0
    public var failedTokens = 0

    public init() {}

    public var tokens: Int { input + output }
    /// Input that was neither read from the cache nor written to it, as far as the entries say.
    public var newInput: Int { max(0, input - cacheRead - cacheWrite) }

    public mutating func add(_ other: UsageSum) {
        input += other.input; cacheRead += other.cacheRead; cacheWrite += other.cacheWrite; output += other.output
        requests += other.requests; entries += other.entries; seconds += other.seconds; waited += other.waited
        notAccepted += other.notAccepted; notAcceptedTokens += other.notAcceptedTokens
        failed += other.failed; failedTokens += other.failedTokens
    }
}

/// A group of a breakdown: the value of its dimension and what its entries add up to.
public struct UsageGroup: Hashable, Sendable {
    public var key: String
    /// The value of the outer dimension the group lies in, when the groups were asked for within one.
    public var within: String?
    public var sum: UsageSum

    public init(key: String, within: String? = nil, sum: UsageSum) {
        self.key = key
        self.within = within
        self.sum = sum
    }
}

/// One session of an assistant in one project, among a set of entries: a chat in a tab, the agent of a Cockpit step, a
/// session somebody started in a terminal of their own. A session that worked in two projects is a chat in each.
public struct UsageChat: Hashable, Sendable, Identifiable {
    public var assistant: String
    public var session: String
    public var project: String
    /// Where its latest calls were started from.
    public var source: UsageSource
    /// Its first and its last call among the entries.
    public var first: Date
    public var last: Date
    /// The type of work most of its tokens went to.
    public var work: UsageWork
    public var sum: UsageSum

    public var id: String { assistant + ":" + session + ":" + project }

    public init(assistant: String, session: String, project: String, source: UsageSource, first: Date, last: Date, work: UsageWork,
                sum: UsageSum) {
        self.assistant = assistant
        self.session = session
        self.project = project
        self.source = source
        self.first = first
        self.last = last
        self.work = work
        self.sum = sum
    }
}

/// A group of a breakdown on one local day.
public struct UsageDayGroup: Hashable, Sendable {
    /// The day as "2026-12-30", in the time zone of this Mac.
    public var day: String
    public var key: String
    /// The value of the outer dimension the group lies in, when the groups were asked for within one.
    public var within: String?
    public var sum: UsageSum

    public init(day: String, key: String, within: String? = nil, sum: UsageSum) {
        self.day = day
        self.key = key
        self.within = within
        self.sum = sum
    }
}
