import Foundation

/// The figures of several steps added up.
private struct CockpitTelemetrySum {
    var stepCount: Int
    var durationSeconds: Double
    var requests: Int
    var tokens: Int
    var inputTokens: Int
    var outputTokens: Int
    var cachedTokens: Int
    /// nil when no step has a known cost.
    var costUSD: Double?
    var attempts: Int
    var recoveryAttempts: Int
    var bugsFiled: Int
    var fixesConfirmed: Int

    init(_ items: [CockpitStepTelemetry]) {
        stepCount = items.count
        durationSeconds = items.reduce(0.0) { $0 + $1.durationSeconds }
        requests = items.reduce(0) { $0 + $1.requests }
        tokens = items.reduce(0) { $0 + $1.tokens }
        inputTokens = items.reduce(0) { $0 + $1.inputTokens }
        outputTokens = items.reduce(0) { $0 + $1.outputTokens }
        cachedTokens = items.reduce(0) { $0 + $1.cachedTokens }
        let costs = items.compactMap(\.costUSD)
        costUSD = costs.isEmpty ? nil : costs.reduce(0, +)
        attempts = items.reduce(0) { $0 + $1.attempts }
        recoveryAttempts = items.reduce(0) { $0 + $1.recoveryAttempts }
        bugsFiled = items.reduce(0) { $0 + $1.bugsFiled }
        fixesConfirmed = items.reduce(0) { $0 + $1.fixesConfirmed }
    }
}

/// Live and historical resource telemetry for a single Cockpit run: requests, tokens, cost, activity counts,
/// and breakdowns by work category (Design, Coding, Testing, Review, Fixes, Delivery) and by agent.
struct CockpitRunTelemetry: Equatable, Sendable {
    enum Metric: String, CaseIterable, Identifiable, Sendable {
        case tokens = "Tokens"
        case requests = "Requests"
        case time = "Time"
        var id: String { rawValue }
    }

    struct CategoryBreakdown: Equatable, Identifiable, Sendable {
        /// Nil for the steps nobody stated a category for.
        var category: CockpitWorkCategory?
        var stepCount: Int
        var durationSeconds: Double
        var requests: Int
        var tokens: Int
        var costUSD: Double?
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
        var stepCount: Int
        var durationSeconds: Double
        var requests: Int
        var tokens: Int
        var costUSD: Double?
        var hasTokenLogs: Bool
        var id: String { agent }
    }

    var modelRequests: Int
    var supervisorQuestions: Int
    var totalRequests: Int { modelRequests + supervisorQuestions }
    var totalTokens: Int
    var inputTokens: Int
    var outputTokens: Int
    var cachedTokens: Int
    var totalCostUSD: Double?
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

    /// Computes live + persisted telemetry for `run`. `eventsByAgent` maps `CLITool.displayName` to local CLI `UsageEvent`s.
    static func build(
        run: CockpitRun,
        live: Bool,
        now: Date,
        eventsByAgent: [String: [UsageEvent]] = [:],
        logSupportedAgents: Set<String> = Self.defaultLogSupportedAgents
    ) -> CockpitRunTelemetry {
        let measurement = CockpitStepMeasurement(run: run, live: live, now: now, eventsByAgent: eventsByAgent,
                                                 logSupportedAgents: logSupportedAgents)
        let measured = run.plan.steps.enumerated().map { measurement.telemetry(of: $0.element, at: $0.offset) }
        let stepMap = Dictionary(measured.map { ($0.stepID, $0) }, uniquingKeysWith: { _, last in last })
        let total = CockpitTelemetrySum(Array(stepMap.values))
        let events = run.events ?? []
        let reliability = CockpitReliabilityMetrics.summarize(run)

        return CockpitRunTelemetry(
            modelRequests: total.requests,
            supervisorQuestions: (run.exchanges ?? []).count,
            totalTokens: total.tokens,
            inputTokens: total.inputTokens,
            outputTokens: total.outputTokens,
            cachedTokens: total.cachedTokens,
            totalCostUSD: total.costUSD,
            totalDurationSeconds: total.durationSeconds,
            totalAttempts: total.attempts,
            totalRecoveryAttempts: total.recoveryAttempts,
            totalProgressReports: events.filter { $0.kind == .report }.count,
            totalRefusals: events.filter { $0.kind == .refusal }.count,
            totalBugsFiled: total.bugsFiled,
            totalFixesConfirmed: total.fixesConfirmed,
            delegatedSubstitutions: run.substitutions?.count ?? 0,
            verifiedUnattendedCompletion: reliability.isVerifiedUnattendedCompletion,
            pausesResolvedByRetryAlone: reliability.pausesResolvedByRetryAlone,
            hasAnyTokenData: total.tokens > 0 || total.requests > 0,
            untrackedAgents: Set(measured.filter { !$0.hasTokenLogs }.map(\.agent)).sorted(),
            byCategory: categoryBreakdowns(measured, of: total),
            byAgent: agentBreakdowns(measured, logSupportedAgents: logSupportedAgents),
            byStep: stepMap
        )
    }

    private static func categoryBreakdowns(_ measured: [CockpitStepTelemetry], of total: CockpitTelemetrySum) -> [CategoryBreakdown] {
        let grouped = Dictionary(grouping: measured, by: \.category)
        // The steps with no stated category come last, as a row of their own.
        let categories: [CockpitWorkCategory?] = CockpitWorkCategory.allCases + [nil]
        return categories.compactMap { category in
            guard let items = grouped[category] else { return nil }
            let sum = CockpitTelemetrySum(items)
            return CategoryBreakdown(
                category: category,
                stepCount: sum.stepCount,
                durationSeconds: sum.durationSeconds,
                requests: sum.requests,
                tokens: sum.tokens,
                costUSD: sum.costUSD,
                timeShare: total.durationSeconds > 0 ? sum.durationSeconds / total.durationSeconds : 0,
                tokenShare: total.tokens > 0 ? Double(sum.tokens) / Double(total.tokens) : 0,
                requestShare: total.requests > 0 ? Double(sum.requests) / Double(total.requests) : 0
            )
        }
    }

    private static func agentBreakdowns(_ measured: [CockpitStepTelemetry], logSupportedAgents: Set<String>) -> [AgentBreakdown] {
        let grouped = Dictionary(grouping: measured, by: \.agent)
        return grouped.keys.sorted().map { agent in
            let sum = CockpitTelemetrySum(grouped[agent] ?? [])
            return AgentBreakdown(
                agent: agent,
                stepCount: sum.stepCount,
                durationSeconds: sum.durationSeconds,
                requests: sum.requests,
                tokens: sum.tokens,
                costUSD: sum.costUSD,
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

    static func formatCost(_ usd: Double?) -> String {
        guard let usd else { return "—" }
        if usd < 0.01 && usd > 0 { return "<$0.01" }
        return String(format: "$%.2f", usd)
    }
}
