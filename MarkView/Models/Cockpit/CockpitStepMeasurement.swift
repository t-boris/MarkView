import Foundation
#if canImport(MarkViewCore)
import MarkViewCore
#endif

/// The requests, tokens and cost of some model calls.
struct CockpitUsage: Codable, Equatable, Sendable {
    var requests = 0
    var tokens = 0
    var input = 0
    var output = 0
    var cached = 0
    /// Nil when no call recorded a cost.
    var cost: Double?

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
        cost = saved.costUSD
    }

    mutating func add(_ other: CockpitUsage) {
        requests += other.requests
        tokens += other.tokens
        input += other.input
        output += other.output
        cached += other.cached
        if let otherCost = other.cost { cost = (cost ?? 0) + otherCost }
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

/// The attempts of a run that no figure is saved for: they run, or they ended without the app. What they used so far is
/// read from the usage ledger, which the reader of the assistants' logs keeps current. A view reads it again when this
/// value changes.
struct CockpitUnsavedUsage: Equatable, Sendable {
    struct Attempt: Equatable, Sendable {
        var id: UUID
        var agent: String
        var sessions: [String]
        var start: Date
        /// Nil while the attempt runs.
        var end: Date?
    }

    var attempts: [Attempt]
    /// The state of the ledger the figures are read from (`SessionUsageIntake.version`).
    var version: Int

    init(run: CockpitRun, version: Int) {
        attempts = (run.attempts ?? []).filter { $0.usage == nil && !($0.sessions ?? []).isEmpty }.map {
            Attempt(id: $0.id, agent: $0.agent, sessions: $0.sessions ?? [], start: $0.startedAt, end: $0.endedAt)
        }
        self.version = version
    }

    /// The figures by attempt; none for an attempt of an assistant that keeps no logs.
    func read(from ledger: UsageLedger = AssistantUsage.ledger) async -> [UUID: CockpitUsage] {
        let attempts = attempts
        guard !attempts.isEmpty else { return [:] }
        return await Task.detached {
            attempts.reduce(into: [:]) { figures, attempt in
                guard let tool = CLITool.allCases.first(where: { $0.displayName == attempt.agent }), tool.hasLocalLogs else { return }
                figures[attempt.id] = CockpitUsage.recorded(tool: tool, sessions: attempt.sessions, from: attempt.start, to: attempt.end,
                                                            in: ledger)
            }
        }.value
    }
}

/// The moment a run's attempts are measured at, and what the ones without a saved figure used so far.
struct CockpitAttemptMeasurement {
    var run: CockpitRun
    /// Whether the run works now: an attempt without an end is then measured up to `now`.
    var live: Bool
    var now: Date
    /// By attempt (`CockpitUnsavedUsage.read`).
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
