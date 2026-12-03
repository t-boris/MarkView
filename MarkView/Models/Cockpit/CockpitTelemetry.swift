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
