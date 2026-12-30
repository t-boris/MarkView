import Foundation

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

    init(events: [UsageEvent]) {
        requests = events.count
        for event in events {
            tokens += event.tokens
            input += event.inputTokens ?? 0
            output += event.outputTokens ?? 0
            cached += event.cachedTokens ?? 0
            if let eventCost = event.costUSD { cost = (cost ?? 0) + eventCost }
        }
    }

    /// The calls of `sessions` in [`start`, `end`]. A call that names no session, or another one, is somebody else's: every
    /// terminal of that assistant on this Mac writes into the same logs, in the same minutes.
    init(events: [UsageEvent], sessions: [String], from start: Date, to end: Date) {
        let own = Set(sessions)
        self.init(events: events.filter { event in
            event.date >= start && event.date <= end && event.session.map(own.contains) == true
        })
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

    /// What `sessions` of `agent` used in [`start`, `end`], read from the assistant's own logs now (by the app's one reader of
    /// them, off the main thread). Nil for an assistant that keeps no logs, for an attempt whose session was never seen, and
    /// when the logs cannot be read: then nothing is known, and nothing is guessed from the time alone.
    @MainActor
    static func measured(agent: String, sessions: [String], from start: Date, to end: Date) async -> CockpitUsage? {
        guard !sessions.isEmpty, let tool = CLITool.allCases.first(where: { $0.displayName == agent }),
              let events = await AgentUsageTracker.shared.readLocalEvents(for: tool, since: start) else { return nil }
        return CockpitUsage(events: events, sessions: sessions, from: start, to: end)
    }
}

/// The moment a run's attempts are measured at, and the logs the running ones are measured from.
struct CockpitAttemptMeasurement {
    var run: CockpitRun
    /// Whether the run works now: an attempt without an end is then measured up to `now`.
    var live: Bool
    var now: Date
    /// `CLITool.displayName` to that assistant's local `UsageEvent`s.
    var eventsByAgent: [String: [UsageEvent]]

    func figures(of attempt: CockpitAttemptRecord) -> CockpitRunTelemetry.AttemptFigures {
        let end = attempt.endedAt ?? (live ? now : run.lastKnownActivity ?? attempt.startedAt)
        return CockpitRunTelemetry.AttemptFigures(attempt: attempt, seconds: attempt.workedSeconds(until: end),
                                                  usage: usage(of: attempt, until: end))
    }

    /// The figure saved when the attempt ended; for one that runs, or ended without the app, what the logs hold of its own sessions.
    private func usage(of attempt: CockpitAttemptRecord, until end: Date) -> CockpitUsage {
        if let saved = attempt.usage { return saved }
        return CockpitUsage(events: eventsByAgent[attempt.agent] ?? [], sessions: attempt.sessions ?? [], from: attempt.startedAt, to: end)
    }
}

extension CockpitRunTelemetry {
    /// The local usage events of every assistant that worked in `run` or is planned to, from `AgentUsageTracker.shared`.
    @MainActor
    static func liveEventsByAgent(for run: CockpitRun, now: Date) -> [String: [UsageEvent]] {
        let start = run.began ?? now.addingTimeInterval(-3_600)
        var result: [String: [UsageEvent]] = [:]
        let names = Set(run.plan.steps.map(\.agent)).union((run.attempts ?? []).map(\.agent))
        for name in names {
            guard let tool = CLITool.allCases.first(where: { $0.displayName == name }), tool.hasLocalLogs else { continue }
            result[name] = AgentUsageTracker.shared.localEvents(for: tool, from: start, to: now)
        }
        return result
    }

    static var defaultLogSupportedAgents: Set<String> {
        Set(CLITool.allCases.filter(\.hasLocalLogs).map(\.displayName))
    }
}
