import Foundation
import MarkViewCore

/// The figures of several attempts added up.
private struct CockpitTelemetrySum {
    /// The different steps the attempts belong to.
    var stepCount: Int
    var seconds: Double
    var usage: CockpitUsage

    init(_ items: [CockpitRunTelemetry.AttemptFigures]) {
        stepCount = Set(items.map(\.attempt.stepID)).count
        seconds = items.reduce(0) { $0 + $1.seconds }
        usage = items.reduce(into: CockpitUsage()) { $0.add($1.usage) }
    }
}

/// The bugs and the fixes each step named first, in the order the run heard of them. A bug counts once in the run, for the step
/// that named it first: a later step that fixes or verifies it names it again in its own reports.
private struct CockpitFirstNamed {
    private(set) var bugs: [UUID: Int] = [:]
    private(set) var fixes: [UUID: Int] = [:]

    init(run: CockpitRun) {
        var seenBugs = Set<String>()
        var seenFixes = Set<String>()
        let reported = run.allResults.map { ($0.stepID, $0.progress) } + run.steps.map { ($0.stepID, $0.progress) }
        for (step, progress) in reported {
            guard let progress else { continue }
            for bug in progress.bugs where seenBugs.insert(bug).inserted { bugs[step, default: 0] += 1 }
            for fix in progress.fixes where seenFixes.insert(fix).inserted { fixes[step, default: 0] += 1 }
        }
    }
}

/// What a Cockpit run spent and did: requests, tokens, time and activity counts, in total and by type of work (the
/// usage ledger's `UsageWork`), by agent and by step. Every figure is a sum over the run's attempts
/// (`CockpitAttemptRecord`), so a retry, a restart or a change of the plan can only add to it (BUG-200). The totals of
/// requests and tokens also hold what MarkView's own calls made for the run used (`calls`): the supervisor and the planner.
struct CockpitRunTelemetry: Equatable, Sendable {
    enum Metric: String, CaseIterable, Identifiable, Sendable {
        case tokens = "Tokens"
        case requests = "Requests"
        case time = "Time"
        var id: String { rawValue }
    }

    /// One attempt with what it used.
    struct AttemptFigures: Equatable, Identifiable, Sendable {
        var attempt: CockpitAttemptRecord
        /// Seconds its agent worked.
        var seconds: Double
        var usage: CockpitUsage
        var id: UUID { attempt.id }
    }

    struct CategoryBreakdown: Equatable, Identifiable, Sendable {
        /// Nil for the steps nobody stated a category for.
        var category: UsageWork?
        var stepCount: Int
        var durationSeconds: Double
        var requests: Int
        var tokens: Int
        var timeShare: Double
        var tokenShare: Double
        var requestShare: Double
        var id: String { category?.rawValue ?? "" }

        func share(for metric: Metric) -> Double {
            switch metric {
            case .time: return timeShare
            case .tokens: return tokenShare
            case .requests: return requestShare
            }
        }
    }

    struct AgentBreakdown: Equatable, Identifiable, Sendable {
        var agent: String
        /// The different steps the agent worked on.
        var stepCount: Int
        var durationSeconds: Double
        var requests: Int
        var tokens: Int
        var hasTokenLogs: Bool
        var id: String { agent }
    }

    /// The requests of the steps' agents.
    var modelRequests: Int
    var supervisorQuestions: Int
    /// What the supervisor's and the planner's calls made for the run used, as the usage ledger has them.
    var calls: CockpitRunCalls
    var totalRequests: Int { modelRequests + calls.usage.requests }
    var totalTokens: Int
    var inputTokens: Int
    var outputTokens: Int
    var cachedTokens: Int
    var totalDurationSeconds: Double
    var totalAttempts: Int
    var totalRecoveryAttempts: Int
    var totalProgressReports: Int
    var totalRefusals: Int
    var totalBugsFiled: Int
    var totalFixesConfirmed: Int
    var delegatedSubstitutions: Int
    var verifiedUnattendedCompletion: Bool
    var pausesResolvedByRetryAlone: Int
    var hasAnyTokenData: Bool
    var untrackedAgents: [String]
    var byCategory: [CategoryBreakdown]
    var byAgent: [AgentBreakdown]
    var byStep: [UUID: CockpitStepTelemetry]
    /// Every attempt of the run, oldest first.
    var attempts: [AttemptFigures]

    /// The run's figures at `now`. `ledger` is what the usage ledger holds of the run beyond the figures saved in it: what the
    /// attempts without a saved figure (the running ones) used so far and what MarkView's own calls made for the run used
    /// (`CockpitLedgerQuestion.read`).
    static func build(
        run: CockpitRun,
        live: Bool,
        now: Date,
        ledger: CockpitLedgerFigures = CockpitLedgerFigures(),
        logSupportedAgents: Set<String> = Self.defaultLogSupportedAgents
    ) -> CockpitRunTelemetry {
        let measurement = CockpitAttemptMeasurement(run: run, live: live, now: now, unsaved: ledger.attempts)
        let figures = (run.attempts ?? []).map(measurement.figures)
        let total = CockpitTelemetrySum(figures)
        let own = ledger.calls.usage
        let named = CockpitFirstNamed(run: run)
        let reliability = CockpitReliabilityMetrics.summarize(run)
        let bySteps = Dictionary(grouping: figures, by: \.attempt.stepID)
        func count(_ counter: KeyPath<CockpitAttemptRecord, Int?>) -> Int { figures.reduce(0) { $0 + ($1.attempt[keyPath: counter] ?? 0) } }

        return CockpitRunTelemetry(
            modelRequests: total.usage.requests,
            supervisorQuestions: count(\.supervisorQuestions),
            calls: ledger.calls,
            totalTokens: total.usage.tokens + own.tokens,
            inputTokens: total.usage.input + own.input,
            outputTokens: total.usage.output + own.output,
            cachedTokens: total.usage.cached + own.cached,
            totalDurationSeconds: total.seconds,
            totalAttempts: figures.filter { $0.attempt.recoveryAttempt == nil }.count,
            totalRecoveryAttempts: figures.filter { $0.attempt.recoveryAttempt != nil }.count,
            totalProgressReports: count(\.progressReports),
            totalRefusals: count(\.refusals),
            totalBugsFiled: named.bugs.values.reduce(0, +),
            totalFixesConfirmed: named.fixes.values.reduce(0, +),
            delegatedSubstitutions: run.substitutions?.count ?? 0,
            verifiedUnattendedCompletion: reliability.isVerifiedUnattendedCompletion,
            pausesResolvedByRetryAlone: reliability.pausesResolvedByRetryAlone,
            hasAnyTokenData: total.usage.tokens + own.tokens > 0 || total.usage.requests + own.requests > 0,
            untrackedAgents: Set(figures.map(\.attempt.agent)).subtracting(logSupportedAgents).sorted(),
            byCategory: categoryBreakdowns(figures, of: total),
            byAgent: agentBreakdowns(figures, logSupportedAgents: logSupportedAgents),
            byStep: bySteps.reduce(into: [:]) { result, entry in
                result[entry.key] = CockpitStepTelemetry(stepID: entry.key, attempts: entry.value,
                                                         bugs: named.bugs[entry.key] ?? 0, fixes: named.fixes[entry.key] ?? 0,
                                                         logSupportedAgents: logSupportedAgents)
            },
            attempts: figures
        )
    }

    private static func categoryBreakdowns(_ figures: [AttemptFigures], of total: CockpitTelemetrySum) -> [CategoryBreakdown] {
        let grouped = Dictionary(grouping: figures, by: \.attempt.category)
        // The work with no stated category comes last, as a row of its own.
        let categories: [UsageWork?] = UsageWork.planned + [nil]
        return categories.compactMap { category in
            guard let items = grouped[category] else { return nil }
            let sum = CockpitTelemetrySum(items)
            return CategoryBreakdown(
                category: category,
                stepCount: sum.stepCount,
                durationSeconds: sum.seconds,
                requests: sum.usage.requests,
                tokens: sum.usage.tokens,
                timeShare: total.seconds > 0 ? sum.seconds / total.seconds : 0,
                tokenShare: total.usage.tokens > 0 ? Double(sum.usage.tokens) / Double(total.usage.tokens) : 0,
                requestShare: total.usage.requests > 0 ? Double(sum.usage.requests) / Double(total.usage.requests) : 0
            )
        }
    }

    /// Each agent with what its own attempts used: a step two agents worked on counts for both, each with its own part.
    private static func agentBreakdowns(_ figures: [AttemptFigures], logSupportedAgents: Set<String>) -> [AgentBreakdown] {
        let grouped = Dictionary(grouping: figures, by: \.attempt.agent)
        return grouped.keys.sorted().map { agent in
            let sum = CockpitTelemetrySum(grouped[agent] ?? [])
            return AgentBreakdown(
                agent: agent,
                stepCount: sum.stepCount,
                durationSeconds: sum.seconds,
                requests: sum.usage.requests,
                tokens: sum.usage.tokens,
                hasTokenLogs: logSupportedAgents.contains(agent)
            )
        }
    }

    static func formatTokens(_ count: Int) -> String {
        if count >= 1_000_000 {
            return String(format: "%.2fM", Double(count) / 1_000_000)
        }
        if count >= 10_000 {
            return String(format: "%.1fK", Double(count) / 1_000)
        }
        if count >= 1_000 {
            return String(format: "%.2fK", Double(count) / 1_000)
        }
        return "\(count)"
    }
}
