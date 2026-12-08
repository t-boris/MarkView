import Foundation

/// High-level work category for Cockpit run telemetry so the owner can see where time, requests, and tokens go
/// (design/planning vs coding vs testing/QA vs review vs fixes vs delivery).
enum CockpitWorkCategory: String, Codable, Equatable, Hashable, CaseIterable, Sendable, Identifiable {
    case design
    case coding
    case testing
    case review
    case fixing
    case delivery

    var id: String { rawValue }

    var label: String {
        switch self {
        case .design: return "Design & Planning"
        case .coding: return "Coding"
        case .testing: return "Testing & QA"
        case .review: return "Review"
        case .fixing: return "Fixes & Recovery"
        case .delivery: return "Delivery & Release"
        }
    }

    var shortLabel: String {
        switch self {
        case .design: return "Design"
        case .coding: return "Coding"
        case .testing: return "Testing"
        case .review: return "Review"
        case .fixing: return "Fixes"
        case .delivery: return "Delivery"
        }
    }

    var icon: String {
        switch self {
        case .design: return "pencil.and.ruler"
        case .coding: return "chevron.left.forwardslash.chevron.right"
        case .testing: return "checkmark.shield"
        case .review: return "eye"
        case .fixing: return "wrench.and.screwdriver"
        case .delivery: return "shippingbox"
        }
    }

    /// Classifies a Cockpit step into a work category using its managed kind, QA link, and title/assignment intent.
    static func classify(_ step: CockpitStep) -> CockpitWorkCategory {
        if let kind = step.kind {
            switch kind {
            case .review: return .review
            case .fix: return .fixing
            case .tests, .reverify: return .testing
            case .branch, .version, .pullRequest, .checks, .merge, .release, .checklist, .final: return .delivery
            case .work: break
            }
        }
        if step.qaScenarioID != nil { return .testing }

        let title = step.title.lowercased()
        let combined = "\(title)\n\(step.assignment.lowercased())"

        if matches(title, ["design", "architect", "spec", "plan", "prototype", "ux", "ui studio", "inventory", "research", "analysis",
                           "дизайн", "архитектур", "специфик", "планир", "прототип", "инвентариз", "исследован", "анализ", "ревизи"]) {
            return .design
        }
        if matches(title, ["review", "audit", "ревью", "аудит"]) {
            return .review
        }
        if matches(title, ["fix", "repair", "bugfix", "hotfix", "recover", "исправ", "почин", "баг"]) {
            return .fixing
        }
        if matches(title, ["test", "qa", "verify", "verification", "тест", "проверк", "верификац"]) {
            return .testing
        }
        if matches(title, ["deploy", "release", "merge", "pull request", "publish", "bump version", "ci ", "ci is",
                           "деплой", "релиз", "мёрдж", "мердж", "выкат", "верси"]) {
            return .delivery
        }
        if matches(combined, ["architecture design", "design specification", "ui prototype", "инвентаризация фич", "дизайн-система"]) {
            return .design
        }
        return .coding
    }

    private static func matches(_ text: String, _ keywords: [String]) -> Bool {
        keywords.contains { text.contains($0) }
    }
}

/// Measured telemetry for one step, persisted on `CockpitRun` when a step completes so historical runs retain
/// their exact requests, token counts, cost, duration, and category even after local CLI logs rotate.
struct CockpitStepTelemetry: Codable, Equatable, Sendable {
    var stepID: UUID
    var category: CockpitWorkCategory
    var agent: String
    var model: String?
    var durationSeconds: Double
    var requests: Int
    var tokens: Int
    var inputTokens: Int
    var outputTokens: Int
    var cachedTokens: Int
    var costUSD: Double?
    var hasTokenLogs: Bool
    var attempts: Int
    var recoveryAttempts: Int
    var supervisorQuestions: Int
    var progressReports: Int
    var refusals: Int
    var bugsFiled: Int
    var fixesConfirmed: Int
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
        var category: CockpitWorkCategory
        var stepCount: Int
        var durationSeconds: Double
        var requests: Int
        var tokens: Int
        var costUSD: Double?
        var timeShare: Double
        var tokenShare: Double
        var requestShare: Double
        var id: CockpitWorkCategory { category }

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
        let events = run.events ?? []
        let exchanges = run.exchanges ?? []
        let allResults = run.allResults
        let persisted = run.stepTelemetry ?? [:]

        var stepMap: [UUID: CockpitStepTelemetry] = [:]
        var categorySteps: [CockpitWorkCategory: [CockpitStepTelemetry]] = [:]
        var agentSteps: [String: [CockpitStepTelemetry]] = [:]
        var untracked = Set<String>()

        for (index, step) in run.plan.steps.enumerated() {
            let record = run.steps.indices.contains(index) ? run.steps[index] : nil
            let stepIDString = step.id.uuidString
            let category = CockpitWorkCategory.classify(step)
            let hasLogs = logSupportedAgents.contains(step.agent)
            if !hasLogs { untracked.insert(step.agent) }

            let stepResults = allResults.filter { $0.stepID == step.id }
            let attempts = stepResults.filter { $0.recoveryAttempt == nil }.count
            let recoveries = stepResults.filter { $0.recoveryAttempt != nil }.count
            let questions = exchanges.filter { $0.stepID == stepIDString }.count
            let reports = events.filter { $0.stepID == stepIDString && $0.kind == .report }.count
            let refusals = events.filter { $0.stepID == stepIDString && $0.kind == .refusal }.count

            var bugSet = Set<String>()
            var fixSet = Set<String>()
            for res in stepResults {
                bugSet.formUnion(res.progress?.bugs ?? [])
                fixSet.formUnion(res.progress?.fixes ?? [])
            }
            if let liveProg = record?.progress {
                bugSet.formUnion(liveProg.bugs)
                fixSet.formUnion(liveProg.fixes)
            }

            // Duration: use live wall clock while running, else recorded [startedAt, endedAt], else persisted snapshot.
            let isRunningNow = live && record?.status == .running
            let computedDuration: Double = {
                if let start = record?.startedAt {
                    let end = isRunningNow ? now : (record?.endedAt ?? run.lastKnownActivity ?? start)
                    return max(0, end.timeIntervalSince(start))
                }
                return persisted[stepIDString]?.durationSeconds ?? 0
            }()

            // Token/request metrics: prefer live window scan while running (or when not yet persisted),
            // otherwise keep the persisted snapshot (or max with live scan if logs are still on disk).
            let saved = persisted[stepIDString]
            let measuredLive: (requests: Int, tokens: Int, input: Int, output: Int, cached: Int, cost: Double?)? = {
                guard let start = record?.startedAt else { return nil }
                let end = isRunningNow ? now : (record?.endedAt ?? now)
                let agentEvents = (eventsByAgent[step.agent] ?? []).filter { $0.date >= start && $0.date <= end }
                guard !agentEvents.isEmpty else { return nil }
                return Self.summarize(agentEvents)
            }()

            let requests: Int
            let tokens: Int
            let inputTokens: Int
            let outputTokens: Int
            let cachedTokens: Int
            let costUSD: Double?

            if isRunningNow, let liveMetrics = measuredLive {
                // Accumulate with any prior attempt saved for the same step, or take live window directly.
                requests = max(saved?.requests ?? 0, liveMetrics.requests)
                tokens = max(saved?.tokens ?? 0, liveMetrics.tokens)
                inputTokens = max(saved?.inputTokens ?? 0, liveMetrics.input)
                outputTokens = max(saved?.outputTokens ?? 0, liveMetrics.output)
                cachedTokens = max(saved?.cachedTokens ?? 0, liveMetrics.cached)
                costUSD = liveMetrics.cost ?? saved?.costUSD
            } else if let saved {
                requests = max(saved.requests, measuredLive?.requests ?? 0)
                tokens = max(saved.tokens, measuredLive?.tokens ?? 0)
                inputTokens = max(saved.inputTokens, measuredLive?.input ?? 0)
                outputTokens = max(saved.outputTokens, measuredLive?.output ?? 0)
                cachedTokens = max(saved.cachedTokens, measuredLive?.cached ?? 0)
                costUSD = saved.costUSD ?? measuredLive?.cost
            } else if let liveMetrics = measuredLive {
                requests = liveMetrics.requests
                tokens = liveMetrics.tokens
                inputTokens = liveMetrics.input
                outputTokens = liveMetrics.output
                cachedTokens = liveMetrics.cached
                costUSD = liveMetrics.cost
            } else {
                requests = 0
                tokens = 0
                inputTokens = 0
                outputTokens = 0
                cachedTokens = 0
                costUSD = nil
            }

            let telemetry = CockpitStepTelemetry(
                stepID: step.id,
                category: category,
                agent: step.agent,
                model: step.chosenModel,
                durationSeconds: computedDuration,
                requests: requests,
                tokens: tokens,
                inputTokens: inputTokens,
                outputTokens: outputTokens,
                cachedTokens: cachedTokens,
                costUSD: costUSD,
                hasTokenLogs: hasLogs,
                attempts: max(attempts, isRunningNow ? 1 : 0),
                recoveryAttempts: recoveries,
                supervisorQuestions: questions,
                progressReports: reports,
                refusals: refusals,
                bugsFiled: bugSet.count,
                fixesConfirmed: fixSet.count
            )
            stepMap[step.id] = telemetry
            categorySteps[category, default: []].append(telemetry)
            agentSteps[step.agent, default: []].append(telemetry)
        }

        let allStepTelemetry = Array(stepMap.values)
        let modelRequests = allStepTelemetry.reduce(0) { $0 + $1.requests }
        let totalTokens = allStepTelemetry.reduce(0) { $0 + $1.tokens }
        let inputTokens = allStepTelemetry.reduce(0) { $0 + $1.inputTokens }
        let outputTokens = allStepTelemetry.reduce(0) { $0 + $1.outputTokens }
        let cachedTokens = allStepTelemetry.reduce(0) { $0 + $1.cachedTokens }
        let costs = allStepTelemetry.compactMap(\.costUSD)
        let totalCostUSD = costs.isEmpty ? nil : costs.reduce(0, +)
        let totalDuration = allStepTelemetry.reduce(0.0) { $0 + $1.durationSeconds }
        let totalAttempts = allStepTelemetry.reduce(0) { $0 + $1.attempts }
        let totalRecoveries = allStepTelemetry.reduce(0) { $0 + $1.recoveryAttempts }
        let totalReports = events.filter { $0.kind == .report }.count
        let totalRefusals = events.filter { $0.kind == .refusal }.count
        let totalBugs = allStepTelemetry.reduce(0) { $0 + $1.bugsFiled }
        let totalFixes = allStepTelemetry.reduce(0) { $0 + $1.fixesConfirmed }

        let byCategory: [CategoryBreakdown] = CockpitWorkCategory.allCases.compactMap { category in
            guard let items = categorySteps[category], !items.isEmpty else { return nil }
            let dur = items.reduce(0.0) { $0 + $1.durationSeconds }
            let req = items.reduce(0) { $0 + $1.requests }
            let tok = items.reduce(0) { $0 + $1.tokens }
            let catCosts = items.compactMap(\.costUSD)
            let cost = catCosts.isEmpty ? nil : catCosts.reduce(0, +)
            return CategoryBreakdown(
                category: category,
                stepCount: items.count,
                durationSeconds: dur,
                requests: req,
                tokens: tok,
                costUSD: cost,
                timeShare: totalDuration > 0 ? dur / totalDuration : 0,
                tokenShare: totalTokens > 0 ? Double(tok) / Double(totalTokens) : 0,
                requestShare: modelRequests > 0 ? Double(req) / Double(modelRequests) : 0
            )
        }

        let byAgent: [AgentBreakdown] = agentSteps.keys.sorted().compactMap { agentName in
            guard let items = agentSteps[agentName], !items.isEmpty else { return nil }
            let dur = items.reduce(0.0) { $0 + $1.durationSeconds }
            let req = items.reduce(0) { $0 + $1.requests }
            let tok = items.reduce(0) { $0 + $1.tokens }
            let aCosts = items.compactMap(\.costUSD)
            let cost = aCosts.isEmpty ? nil : aCosts.reduce(0, +)
            return AgentBreakdown(
                agent: agentName,
                stepCount: items.count,
                durationSeconds: dur,
                requests: req,
                tokens: tok,
                costUSD: cost,
                hasTokenLogs: logSupportedAgents.contains(agentName)
            )
        }

        let reliability = CockpitReliabilityMetrics.summarize(run)

        return CockpitRunTelemetry(
            modelRequests: modelRequests,
            supervisorQuestions: exchanges.count,
            totalTokens: totalTokens,
            inputTokens: inputTokens,
            outputTokens: outputTokens,
            cachedTokens: cachedTokens,
            totalCostUSD: totalCostUSD,
            totalDurationSeconds: totalDuration,
            totalAttempts: totalAttempts,
            totalRecoveryAttempts: totalRecoveries,
            totalProgressReports: totalReports,
            totalRefusals: totalRefusals,
            totalBugsFiled: totalBugs,
            totalFixesConfirmed: totalFixes,
            delegatedSubstitutions: run.substitutions?.count ?? 0,
            verifiedUnattendedCompletion: reliability.isVerifiedUnattendedCompletion,
            pausesResolvedByRetryAlone: reliability.pausesResolvedByRetryAlone,
            hasAnyTokenData: totalTokens > 0 || modelRequests > 0,
            untrackedAgents: untracked.sorted(),
            byCategory: byCategory,
            byAgent: byAgent,
            byStep: stepMap
        )
    }

    /// Captures a single completed step's telemetry snapshot from `AgentUsageTracker` on the main actor.
    @MainActor
    static func snapshotStep(
        step: CockpitStep,
        record: CockpitRun.StepRecord?,
        run: CockpitRun,
        now: Date = Date()
    ) -> CockpitStepTelemetry {
        let start = record?.startedAt ?? now
        let duration = max(0, now.timeIntervalSince(start))
        let tool = CLITool.allCases.first { $0.displayName == step.agent }
        let hasLogs = tool?.hasLocalLogs ?? false
        let events = tool.map { AgentUsageTracker.shared.localEvents(for: $0, from: start, to: now) } ?? []
        let summary = summarize(events)
        let stepIDString = step.id.uuidString
        let stepResults = run.allResults.filter { $0.stepID == step.id }
        var bugSet = Set<String>()
        var fixSet = Set<String>()
        for res in stepResults {
            bugSet.formUnion(res.progress?.bugs ?? [])
            fixSet.formUnion(res.progress?.fixes ?? [])
        }
        if let prog = record?.progress {
            bugSet.formUnion(prog.bugs)
            fixSet.formUnion(prog.fixes)
        }
        let prior = run.stepTelemetry?[stepIDString]
        return CockpitStepTelemetry(
            stepID: step.id,
            category: CockpitWorkCategory.classify(step),
            agent: step.agent,
            model: step.chosenModel,
            durationSeconds: max(prior?.durationSeconds ?? 0, duration),
            requests: max(prior?.requests ?? 0, summary.requests),
            tokens: max(prior?.tokens ?? 0, summary.tokens),
            inputTokens: max(prior?.inputTokens ?? 0, summary.input),
            outputTokens: max(prior?.outputTokens ?? 0, summary.output),
            cachedTokens: max(prior?.cachedTokens ?? 0, summary.cached),
            costUSD: summary.cost ?? prior?.costUSD,
            hasTokenLogs: hasLogs,
            attempts: stepResults.filter { $0.recoveryAttempt == nil }.count,
            recoveryAttempts: stepResults.filter { $0.recoveryAttempt != nil }.count,
            supervisorQuestions: (run.exchanges ?? []).filter { $0.stepID == stepIDString }.count,
            progressReports: (run.events ?? []).filter { $0.stepID == stepIDString && $0.kind == .report }.count,
            refusals: (run.events ?? []).filter { $0.stepID == stepIDString && $0.kind == .refusal }.count,
            bugsFiled: bugSet.count,
            fixesConfirmed: fixSet.count
        )
    }

    /// Collects live local usage events for every agent used by `run` from `AgentUsageTracker.shared`.
    @MainActor
    static func liveEventsByAgent(for run: CockpitRun, now: Date) -> [String: [UsageEvent]] {
        let start = run.began ?? now.addingTimeInterval(-3_600)
        var result: [String: [UsageEvent]] = [:]
        let names = Set(run.plan.steps.map(\.agent))
        for name in names {
            guard let tool = CLITool.allCases.first(where: { $0.displayName == name }), tool.hasLocalLogs else { continue }
            result[name] = AgentUsageTracker.shared.localEvents(for: tool, from: start, to: now)
        }
        return result
    }

    static var defaultLogSupportedAgents: Set<String> {
        Set(CLITool.allCases.filter(\.hasLocalLogs).map(\.displayName))
    }

    static func summarize(_ events: [UsageEvent]) -> (requests: Int, tokens: Int, input: Int, output: Int, cached: Int, cost: Double?) {
        var tokens = 0
        var input = 0
        var output = 0
        var cached = 0
        var costSum = 0.0
        var hasCost = false
        for ev in events {
            tokens += ev.tokens
            input += ev.inputTokens ?? 0
            output += ev.outputTokens ?? 0
            cached += ev.cachedTokens ?? 0
            if let cost = ev.costUSD {
                costSum += cost
                hasCost = true
            }
        }
        return (events.count, tokens, input, output, cached, hasCost ? costSum : nil)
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

/// Reliability outcome summary for a single Cockpit run (REQ-001, I-5):
/// whether the run achieved verified completion without owner intervention,
/// how many times it paused for the owner, and how many pauses were resolved by retry alone.
struct CockpitRunReliabilitySummary: Equatable, Sendable {
    var isVerifiedUnattendedCompletion: Bool
    var ownerPauseCount: Int
    var pausesResolvedByRetryAlone: Int
}

/// Aggregated evaluation metrics across a set of Cockpit runs (REQ-001 AC #10, I-5).
struct CockpitReliabilityMetrics: Equatable, Sendable {
    var totalRuns: Int
    var finishedRuns: Int
    var verifiedCompletions: Int
    var verifiedUnattendedCompletions: Int
    var verifiedUnattendedRate: Double
    var totalOwnerPauses: Int
    var pausesResolvedByRetryAlone: Int
    var retryOnlyPauseRate: Double

    private static let ownerManagedEventPrefixes = [
        "You approved ",
        "You declined ",
        "You accepted the risk",
        "Owner approved ",
        "Owner declined "
    ]

    private static let stepResponseNotePrefix = "Response for failed step:"
    private static let continuedAfterFailureMarker = " The run goes on with step "
    private static let recoveryAttemptStartPrefixes = [
        "Prerequisite failed; attempting recovery (",
        "Final verification failed; attempting recovery ("
    ]
    private static let recoveryAttemptFailedPrefix = "Recovery attempt "

    private struct PauseEpisode {
        var startIndex: Int
        var pauseAt: Date
        var stepIDs: Set<String>
        var absorbedIndices: Set<Int>
    }

    static func summarize(_ run: CockpitRun) -> CockpitRunReliabilitySummary {
        let events = run.events ?? []
        let notes = run.notes ?? []
        let decisions = run.managed?.decisions ?? []
        let findings = run.managed?.findings ?? []

        let isVerifiedCompletion = run.status == .finished && run.completionVerdict.status == .succeeded
        let hadOwnerIntervention = detectedOwnerIntervention(
            run: run,
            events: events,
            notes: notes,
            decisions: decisions,
            findings: findings
        )
        let isVerifiedUnattendedCompletion = isVerifiedCompletion && !hadOwnerIntervention

        let episodes = detectPauseEpisodes(run: run, events: events)
        var ownerPauseCount = episodes.count
        if run.status == .paused {
            ownerPauseCount = max(ownerPauseCount, 1)
        }

        let pausesResolvedByRetryAlone = countPausesResolvedByRetryAlone(
            episodes: episodes,
            events: events,
            notes: notes,
            decisions: decisions,
            findings: findings
        )

        return CockpitRunReliabilitySummary(
            isVerifiedUnattendedCompletion: isVerifiedUnattendedCompletion,
            ownerPauseCount: ownerPauseCount,
            pausesResolvedByRetryAlone: pausesResolvedByRetryAlone
        )
    }

    static func evaluate(_ runs: [CockpitRun]) -> CockpitReliabilityMetrics {
        let totalRuns = runs.count
        var finishedRuns = 0
        var verifiedCompletions = 0
        var verifiedUnattendedCompletions = 0
        var totalOwnerPauses = 0
        var pausesResolvedByRetryAlone = 0

        for run in runs {
            if run.status == .finished {
                finishedRuns += 1
                if run.completionVerdict.status == .succeeded {
                    verifiedCompletions += 1
                }
            }
            let summary = summarize(run)
            if summary.isVerifiedUnattendedCompletion {
                verifiedUnattendedCompletions += 1
            }
            totalOwnerPauses += summary.ownerPauseCount
            pausesResolvedByRetryAlone += summary.pausesResolvedByRetryAlone
        }

        let verifiedUnattendedRate = totalRuns > 0
            ? Double(verifiedUnattendedCompletions) / Double(totalRuns)
            : 0
        let retryOnlyPauseRate = totalOwnerPauses > 0
            ? Double(pausesResolvedByRetryAlone) / Double(totalOwnerPauses)
            : 0

        return CockpitReliabilityMetrics(
            totalRuns: totalRuns,
            finishedRuns: finishedRuns,
            verifiedCompletions: verifiedCompletions,
            verifiedUnattendedCompletions: verifiedUnattendedCompletions,
            verifiedUnattendedRate: verifiedUnattendedRate,
            totalOwnerPauses: totalOwnerPauses,
            pausesResolvedByRetryAlone: pausesResolvedByRetryAlone,
            retryOnlyPauseRate: retryOnlyPauseRate
        )
    }

    static func compare(
        baseline: CockpitReliabilityMetrics,
        candidate: CockpitReliabilityMetrics
    ) -> CockpitReliabilityComparison {
        let verifiedUnattendedDelta = candidate.verifiedUnattendedCompletions - baseline.verifiedUnattendedCompletions
        let verifiedUnattendedRateDelta = candidate.verifiedUnattendedRate - baseline.verifiedUnattendedRate
        let retryOnlyPausesDelta = candidate.pausesResolvedByRetryAlone - baseline.pausesResolvedByRetryAlone
        let retryOnlyPauseRateDelta = candidate.retryOnlyPauseRate - baseline.retryOnlyPauseRate
        let improved = verifiedUnattendedDelta >= 0
            && retryOnlyPausesDelta <= 0
            && (verifiedUnattendedDelta > 0 || retryOnlyPausesDelta < 0)

        return CockpitReliabilityComparison(
            baseline: baseline,
            candidate: candidate,
            verifiedUnattendedDelta: verifiedUnattendedDelta,
            verifiedUnattendedRateDelta: verifiedUnattendedRateDelta,
            retryOnlyPausesDelta: retryOnlyPausesDelta,
            retryOnlyPauseRateDelta: retryOnlyPauseRateDelta,
            improved: improved
        )
    }

    private static func isOwnerManagedEvent(_ event: CockpitRunEvent) -> Bool {
        guard event.kind == .managed else { return false }
        return ownerManagedEventPrefixes.contains { event.text.hasPrefix($0) }
    }

    private static func isStepResponseEvent(_ event: CockpitRunEvent) -> Bool {
        event.kind == .note && event.text.hasPrefix(stepResponseNotePrefix)
    }

    private static func isOwnerChangeEvent(_ event: CockpitRunEvent) -> Bool {
        switch event.kind {
        case .revised, .switched:
            return true
        case .note:
            return isStepResponseEvent(event)
        case .managed:
            return isOwnerManagedEvent(event)
        default:
            return false
        }
    }

    private static func detectedOwnerIntervention(
        run: CockpitRun,
        events: [CockpitRunEvent],
        notes: [CockpitCuratorNote],
        decisions: [CockpitGateDecision],
        findings: [CockpitReviewFinding]
    ) -> Bool {
        let hasInterventionEvent = events.contains { event in
            switch event.kind {
            case .paused, .resumed, .revised:
                return true
            case .note:
                return isStepResponseEvent(event)
            case .managed:
                return isOwnerManagedEvent(event)
            default:
                return false
            }
        }
        if hasInterventionEvent { return true }

        if notes.contains(where: { $0.kind == .stepResponse }) {
            return true
        }

        let began = run.began
        if decisions.contains(where: { decision in
            guard let began else { return true }
            return decision.at >= began
        }) {
            return true
        }

        if findings.contains(where: { $0.acceptance != nil }) {
            return true
        }

        if run.pendingWriteApproval?.approved != nil {
            return true
        }

        return false
    }

    private static func detectPauseEpisodes(
        run: CockpitRun,
        events: [CockpitRunEvent]
    ) -> [PauseEpisode] {
        var nonRecoveryFailureResults: [String: [CockpitRun.StepResult]] = [:]
        for result in run.allResults where !result.passed && result.recoveryAttempt == nil {
            nonRecoveryFailureResults[result.stepID.uuidString, default: []].append(result)
        }

        var nonRecoveryStepFailedIndices: [String: [Int]] = [:]
        for (index, event) in events.enumerated()
        where event.kind == .stepFailed && !event.text.hasPrefix(recoveryAttemptFailedPrefix) {
            if let stepID = event.stepID {
                nonRecoveryStepFailedIndices[stepID, default: []].append(index)
            }
        }

        var parallelGroupByStepID: [String: Int] = [:]
        for (groupIndex, range) in run.plan.parallelGroups.enumerated() {
            for stepIndex in range where run.plan.steps.indices.contains(stepIndex) {
                parallelGroupByStepID[run.plan.steps[stepIndex].id.uuidString] = groupIndex
            }
        }

        func isSameParallelGroup(_ lhs: String?, _ rhs: String?) -> Bool {
            guard let lhs, let rhs,
                  let leftGroup = parallelGroupByStepID[lhs],
                  let rightGroup = parallelGroupByStepID[rhs] else {
                return false
            }
            return leftGroup == rightGroup
        }

        func isContinuedAfterFailure(at index: Int) -> Bool {
            let event = events[index]
            guard event.kind == .stepFailed else { return false }
            if event.text.contains(continuedAfterFailureMarker) { return true }
            if event.text.hasPrefix(recoveryAttemptFailedPrefix) { return false }
            if recoveryAttemptStartPrefixes.contains(where: { event.text.hasPrefix($0) }) { return false }
            guard let stepID = event.stepID,
                  let failures = nonRecoveryFailureResults[stepID], !failures.isEmpty else {
                return false
            }
            let indices = nonRecoveryStepFailedIndices[stepID] ?? []
            if failures.count == indices.count, let ordinal = indices.firstIndex(of: index) {
                return failures[ordinal].continuedAfterFailure == true
            }
            if failures.allSatisfy({ $0.continuedAfterFailure == true }) {
                return true
            }
            return failures.contains { result in
                guard result.continuedAfterFailure == true else { return false }
                let firstLine = CockpitText.firstLine(result.detail)
                return !firstLine.isEmpty && (event.text == firstLine || event.text.hasPrefix(firstLine))
            }
        }

        func didStepFailedPauseRun(at index: Int) -> Bool {
            let event = events[index]
            guard event.kind == .stepFailed else { return false }
            if recoveryAttemptStartPrefixes.contains(where: { event.text.hasPrefix($0) }) { return false }
            if isContinuedAfterFailure(at: index) { return false }

            let stepID = event.stepID
            for nextIndex in (index + 1)..<events.count {
                let next = events[nextIndex]
                let isExactSameStep = stepID == nil || next.stepID == nil || next.stepID == stepID
                let sameGroup = isSameParallelGroup(stepID, next.stepID)
                switch next.kind {
                case .recovered:
                    if isExactSameStep { return false }
                case .substituted, .stepStarted, .finished:
                    return false
                case .stepPassed:
                    if isExactSameStep { return false }
                case .stepFailed:
                    if sameGroup && next.stepID != stepID { continue }
                    return false
                case .paused:
                    if isExactSameStep || sameGroup { return true }
                    return false
                case .resumed, .revised, .stopped:
                    return true
                default:
                    break
                }
            }

            if run.status == .paused {
                guard let stepID else { return true }
                let members = run.currentMembers
                if members.isEmpty { return true }
                return members.contains { run.steps[$0].stepID.uuidString == stepID }
            }
            return false
        }

        var episodes: [PauseEpisode] = []
        var consumedIndices = Set<Int>()

        for index in events.indices {
            if consumedIndices.contains(index) { continue }
            let event = events[index]

            if event.kind == .paused {
                let stepIDs: Set<String> = event.stepID.map { [$0] } ?? []
                episodes.append(PauseEpisode(
                    startIndex: index,
                    pauseAt: event.at,
                    stepIDs: stepIDs,
                    absorbedIndices: []
                ))
                continue
            }

            guard event.kind == .stepFailed, didStepFailedPauseRun(at: index) else { continue }

            var stepIDs: Set<String> = event.stepID.map { [$0] } ?? []
            var absorbed = Set<Int>()

            coalesceLoop: for nextIndex in (index + 1)..<events.count {
                let next = events[nextIndex]
                switch next.kind {
                case .stepStarted, .resumed, .revised, .stopped, .recovered, .substituted, .finished:
                    break coalesceLoop
                case .stepPassed:
                    if event.stepID == nil || next.stepID == nil || next.stepID == event.stepID {
                        break coalesceLoop
                    }
                case .paused:
                    let matchesSameStep = event.stepID == nil
                        || next.stepID == nil
                        || next.stepID == event.stepID
                        || (next.stepID.map { stepIDs.contains($0) } ?? false)
                        || isSameParallelGroup(event.stepID, next.stepID)
                    if matchesSameStep {
                        absorbed.insert(nextIndex)
                        consumedIndices.insert(nextIndex)
                    } else {
                        break coalesceLoop
                    }
                case .stepFailed:
                    if let nextStepID = next.stepID,
                       !stepIDs.contains(nextStepID),
                       isSameParallelGroup(event.stepID, nextStepID),
                       didStepFailedPauseRun(at: nextIndex) {
                        stepIDs.insert(nextStepID)
                        absorbed.insert(nextIndex)
                        consumedIndices.insert(nextIndex)
                    } else {
                        break coalesceLoop
                    }
                default:
                    break
                }
            }

            episodes.append(PauseEpisode(
                startIndex: index,
                pauseAt: event.at,
                stepIDs: stepIDs,
                absorbedIndices: absorbed
            ))
        }

        return episodes
    }

    private static func countPausesResolvedByRetryAlone(
        episodes: [PauseEpisode],
        events: [CockpitRunEvent],
        notes: [CockpitCuratorNote],
        decisions: [CockpitGateDecision],
        findings: [CockpitReviewFinding]
    ) -> Int {
        guard !episodes.isEmpty else { return 0 }

        let loggedStepResponseDates = Set(events.filter(isStepResponseEvent).map(\.at))
        let loggedOwnerManagedDates = Set(events.filter(isOwnerManagedEvent).map(\.at))
        let stepResponseNotes = notes.filter { $0.kind == .stepResponse }
        let acceptances = findings.compactMap(\.acceptance)

        func hasUnloggedOwnerRecord(from pauseAt: Date, to endAt: Date) -> Bool {
            if stepResponseNotes.contains(where: { note in
                !loggedStepResponseDates.contains(note.at) && note.at >= pauseAt && note.at <= endAt
            }) {
                return true
            }
            if decisions.contains(where: { decision in
                !loggedOwnerManagedDates.contains(decision.at) && decision.at >= pauseAt && decision.at <= endAt
            }) {
                return true
            }
            if acceptances.contains(where: { acceptance in
                !loggedOwnerManagedDates.contains(acceptance.at) && acceptance.at >= pauseAt && acceptance.at <= endAt
            }) {
                return true
            }
            return false
        }

        var retryOnlyCount = 0

        for (episodeIndex, episode) in episodes.enumerated() {
            let bound = episodeIndex + 1 < episodes.count ? episodes[episodeIndex + 1].startIndex : events.count

            var hadOwnerChangeBeforeResume = false
            var resumeIndex: Int? = nil

            for index in (episode.startIndex + 1)..<bound {
                if episode.absorbedIndices.contains(index) { continue }
                let event = events[index]
                if isOwnerChangeEvent(event) {
                    hadOwnerChangeBeforeResume = true
                    break
                }
                if event.kind == .stopped {
                    break
                }
                if event.kind == .resumed {
                    resumeIndex = index
                    break
                }
            }

            guard !hadOwnerChangeBeforeResume, let resumeIdx = resumeIndex else { continue }
            let resumeEvent = events[resumeIdx]
            if hasUnloggedOwnerRecord(from: episode.pauseAt, to: resumeEvent.at) {
                continue
            }

            var remainingStepIDs = episode.stepIDs
            if remainingStepIDs.isEmpty, let resumedStepID = resumeEvent.stepID {
                remainingStepIDs = [resumedStepID]
            }

            var resolvedByRetryAlone = false
            var finalPassedAt: Date? = nil

            outcomeLoop: for index in (resumeIdx + 1)..<bound {
                let event = events[index]
                if isOwnerChangeEvent(event) {
                    resolvedByRetryAlone = false
                    finalPassedAt = nil
                    break outcomeLoop
                }
                switch event.kind {
                case .paused, .stopped:
                    resolvedByRetryAlone = false
                    finalPassedAt = nil
                    break outcomeLoop
                case .stepFailed:
                    let matchesTarget = remainingStepIDs.isEmpty
                        || event.stepID == nil
                        || (event.stepID.map { remainingStepIDs.contains($0) } ?? false)
                    if matchesTarget {
                        resolvedByRetryAlone = false
                        finalPassedAt = nil
                        break outcomeLoop
                    }
                case .stepPassed:
                    if remainingStepIDs.isEmpty || event.stepID == nil {
                        resolvedByRetryAlone = true
                        finalPassedAt = event.at
                        break outcomeLoop
                    }
                    if let stepID = event.stepID, remainingStepIDs.contains(stepID) {
                        remainingStepIDs.remove(stepID)
                        if remainingStepIDs.isEmpty {
                            resolvedByRetryAlone = true
                            finalPassedAt = event.at
                            break outcomeLoop
                        }
                    }
                default:
                    break
                }
            }

            if resolvedByRetryAlone,
               let passedAt = finalPassedAt,
               !hasUnloggedOwnerRecord(from: episode.pauseAt, to: passedAt) {
                retryOnlyCount += 1
            }
        }

        return retryOnlyCount
    }
}

/// Comparison of candidate reliability metrics against a baseline across equivalent scenarios (I-5).
struct CockpitReliabilityComparison: Equatable, Sendable {
    var baseline: CockpitReliabilityMetrics
    var candidate: CockpitReliabilityMetrics
    var verifiedUnattendedDelta: Int
    var verifiedUnattendedRateDelta: Double
    var retryOnlyPausesDelta: Int
    var retryOnlyPauseRateDelta: Double
    var improved: Bool
}
