import Foundation
#if canImport(MarkViewCore)
import MarkViewCore
#endif

/// The requests and tokens of some model calls.
struct CockpitUsage: Codable, Equatable, Sendable {
    var requests = 0
    var tokens = 0
    var input = 0
    var output = 0
    var cached = 0

    init() {}

    /// What entries of the usage ledger add up to: `input` is the input that was new to the model, `cached` what it read
    /// from its cache or wrote to it, and `tokens` all of it with the output.
    init(_ sum: UsageSum) {
        requests = sum.requests
        tokens = sum.tokens
        input = sum.newInput
        output = sum.output
        cached = sum.cacheRead + sum.cacheWrite
    }

    /// The figures a run saved for a step before its attempts were kept (BUG-200).
    init(saved: CockpitStepTelemetry) {
        requests = saved.requests
        tokens = saved.tokens
        input = saved.inputTokens
        output = saved.outputTokens
        cached = saved.cachedTokens
    }

    mutating func add(_ other: CockpitUsage) {
        requests += other.requests
        tokens += other.tokens
        input += other.input
        output += other.output
        cached += other.cached
    }

    /// What `sessions` of `tool` used from `start` up to `end` (nil: until now), as the usage ledger has it. A call of another
    /// session is somebody else's: every terminal of that assistant on this Mac works in the same minutes. It asks the
    /// ledger, so not on the main thread.
    static func recorded(tool: CLITool, sessions: [String], from start: Date, to end: Date?, in ledger: UsageLedger) -> CockpitUsage {
        Set(sessions).reduce(into: CockpitUsage()) { usage, session in
            let filter = UsageFilter(from: start, to: end, matching: [.assistant: tool.rawValue, .session: session])
            usage.add(CockpitUsage(ledger.total(filter)))
        }
    }

    /// What `sessions` of `agent` used in [`start`, `end`): the assistant's logs of that time are read into the usage ledger
    /// now, and the ledger is asked. Nil for an assistant that keeps no logs, for an attempt whose session was never seen, and
    /// when the logs cannot be read: then nothing is known, and nothing is guessed from the time alone.
    @MainActor
    static func measured(agent: String, sessions: [String], from start: Date, to end: Date, intake: SessionUsageIntake = .shared,
                         ledger: UsageLedger = AssistantUsage.ledger) async -> CockpitUsage? {
        guard !sessions.isEmpty, let tool = CLITool.allCases.first(where: { $0.displayName == agent }), tool.hasLocalLogs else { return nil }
        await intake.readNow(since: start)
        guard intake.problems[tool] == nil else { return nil }
        return await Task.detached { recorded(tool: tool, sessions: sessions, from: start, to: end, in: ledger) }.value
    }
}

/// What MarkView's own calls made for a run used: the supervisor's answers and decisions, and the planner's proposals of the
/// run's plan. They are one-shot calls the usage ledger files under the run; no attempt of a step holds them.
struct CockpitRunCalls: Equatable, Sendable {
    /// How many calls, how long they worked and what they used.
    struct Figure: Equatable, Sendable {
        var calls = 0
        var seconds = 0.0
        var usage = CockpitUsage()

        fileprivate mutating func add(_ sum: UsageSum) {
            calls += sum.entries
            seconds += sum.seconds
            usage.add(CockpitUsage(sum))
        }
    }

    var supervisor = Figure()
    var planner = Figure()
    /// Any other call MarkView made for the run.
    var other = Figure()

    var usage: CockpitUsage {
        [supervisor, planner, other].reduce(into: CockpitUsage()) { $0.add($1.usage) }
    }

    private static let supervising = Set([AssistantOperation.cockpitSupervisor, .cockpitSupervisorDecision,
                                          .cockpitSupervisorConversation].map(\.rawValue))

    /// The one-shot calls filed under `run` in `project`, by what they were. It asks the ledger, so not on the main thread.
    static func recorded(run: UUID, project: String, in ledger: UsageLedger) -> CockpitRunCalls {
        let filter = UsageFilter(matching: [.project: project, .task: UsageTask.cockpit(run: run.uuidString).key,
                                            .source: MarkViewCore.UsageSource.call.rawValue])
        return ledger.groups(filter, by: .operation).reduce(into: CockpitRunCalls()) { calls, group in
            if group.key == AssistantOperation.cockpitPlan.rawValue {
                calls.planner.add(group.sum)
            } else if supervising.contains(group.key) {
                calls.supervisor.add(group.sum)
            } else {
                calls.other.add(group.sum)
            }
        }
    }
}

/// What the usage ledger holds of a run beyond the figures saved in the run itself.
struct CockpitLedgerFigures: Equatable, Sendable {
    /// What the attempts no figure is saved for used so far, by attempt; none for an attempt of an assistant that keeps no
    /// logs.
    var attempts: [UUID: CockpitUsage] = [:]
    var calls = CockpitRunCalls()
}

/// What a run's screen asks the usage ledger for: the attempts no figure is saved for (they run, or they ended without the
/// app) and MarkView's own calls made for the run. The ledger is kept current by the reader of the assistants' logs and by
/// every call MarkView makes. A view reads it again when this value changes.
struct CockpitLedgerQuestion: Equatable, Sendable {
    struct Attempt: Equatable, Sendable {
        var id: UUID
        var agent: String
        var sessions: [String]
        var start: Date
        /// Nil while the attempt runs.
        var end: Date?
    }

    var run: UUID
    var project: String
    var attempts: [Attempt]
    /// The state of the ledger the figures are read from (`UsageLedgerChanges.version`).
    var version: Int

    init(run: CockpitRun, project: String, version: Int) {
        self.run = run.id
        self.project = project
        attempts = (run.attempts ?? []).filter { $0.usage == nil && !($0.sessions ?? []).isEmpty }.map {
            Attempt(id: $0.id, agent: $0.agent, sessions: $0.sessions ?? [], start: $0.startedAt, end: $0.endedAt)
        }
        self.version = version
    }

    func read(from ledger: UsageLedger = AssistantUsage.ledger) async -> CockpitLedgerFigures {
        let attempts = attempts, run = run, project = project
        return await Task.detached {
            var figures = CockpitLedgerFigures(calls: CockpitRunCalls.recorded(run: run, project: project, in: ledger))
            for attempt in attempts {
                guard let tool = CLITool.allCases.first(where: { $0.displayName == attempt.agent }), tool.hasLocalLogs else { continue }
                figures.attempts[attempt.id] = CockpitUsage.recorded(tool: tool, sessions: attempt.sessions, from: attempt.start,
                                                                     to: attempt.end, in: ledger)
            }
            return figures
        }.value
    }
}

/// The moment a run's attempts are measured at, and what the ones without a saved figure used so far.
struct CockpitAttemptMeasurement {
    var run: CockpitRun
    /// Whether the run works now: an attempt without an end is then measured up to `now`.
    var live: Bool
    var now: Date
    /// By attempt (`CockpitLedgerFigures.attempts`).
    var unsaved: [UUID: CockpitUsage]

    /// The figure saved when the attempt ended; for one that runs, or ended without the app, what the ledger holds of its own
    /// sessions.
    func figures(of attempt: CockpitAttemptRecord) -> CockpitRunTelemetry.AttemptFigures {
        let end = attempt.endedAt ?? (live ? now : run.lastKnownActivity ?? attempt.startedAt)
        return CockpitRunTelemetry.AttemptFigures(attempt: attempt, seconds: attempt.workedSeconds(until: end),
                                                  usage: attempt.usage ?? unsaved[attempt.id] ?? CockpitUsage())
    }
}

extension CockpitRunTelemetry {
    static var defaultLogSupportedAgents: Set<String> {
        Set(CLITool.allCases.filter(\.hasLocalLogs).map(\.displayName))
    }
}
