import Foundation

/// The requests, tokens and cost a span of an agent's local log holds.
struct CockpitUsage: Equatable, Sendable {
    var requests = 0
    var tokens = 0
    var input = 0
    var output = 0
    var cached = 0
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

    /// The figures of a step: what the logs show now against what was saved for it, whichever counts more. `preferMeasuredCost`
    /// takes the cost from the logs first, as while the step runs.
    static func resolved(measured: CockpitUsage?, saved: CockpitStepTelemetry?, preferMeasuredCost: Bool) -> CockpitUsage {
        var usage = measured ?? CockpitUsage()
        usage.requests = max(saved?.requests ?? 0, usage.requests)
        usage.tokens = max(saved?.tokens ?? 0, usage.tokens)
        usage.input = max(saved?.inputTokens ?? 0, usage.input)
        usage.output = max(saved?.outputTokens ?? 0, usage.output)
        usage.cached = max(saved?.cachedTokens ?? 0, usage.cached)
        usage.cost = preferMeasuredCost ? measured?.cost ?? saved?.costUSD : saved?.costUSD ?? measured?.cost
        return usage
    }
}

/// What the run's own record says happened in one step.
private struct CockpitStepActivity {
    var attempts: Int
    var recoveryAttempts: Int
    var supervisorQuestions: Int
    var progressReports: Int
    var refusals: Int
    var bugsFiled: Int
    var fixesConfirmed: Int

    init(step: CockpitStep, record: CockpitRun.StepRecord?, run: CockpitRun) {
        let stepID = step.id.uuidString
        let results = run.allResults.filter { $0.stepID == step.id }
        let events = (run.events ?? []).filter { $0.stepID == stepID }
        let progress = results.compactMap(\.progress) + [record?.progress].compactMap { $0 }
        attempts = results.filter { $0.recoveryAttempt == nil }.count
        recoveryAttempts = results.filter { $0.recoveryAttempt != nil }.count
        supervisorQuestions = (run.exchanges ?? []).filter { $0.stepID == stepID }.count
        progressReports = events.filter { $0.kind == .report }.count
        refusals = events.filter { $0.kind == .refusal }.count
        bugsFiled = Set(progress.flatMap(\.bugs)).count
        fixesConfirmed = Set(progress.flatMap(\.fixes)).count
    }
}

private extension CockpitStepTelemetry {
    init(step: CockpitStep, activity: CockpitStepActivity, usage: CockpitUsage, durationSeconds: Double, hasTokenLogs: Bool) {
        self.init(
            stepID: step.id,
            category: CockpitWorkCategory.stated(for: step),
            agent: step.agent,
            model: step.chosenModel,
            durationSeconds: durationSeconds,
            requests: usage.requests,
            tokens: usage.tokens,
            inputTokens: usage.input,
            outputTokens: usage.output,
            cachedTokens: usage.cached,
            costUSD: usage.cost,
            hasTokenLogs: hasTokenLogs,
            attempts: activity.attempts,
            recoveryAttempts: activity.recoveryAttempts,
            supervisorQuestions: activity.supervisorQuestions,
            progressReports: activity.progressReports,
            refusals: activity.refusals,
            bugsFiled: activity.bugsFiled,
            fixesConfirmed: activity.fixesConfirmed
        )
    }
}

/// The moment a run's steps are measured at, and the logs they are measured from.
struct CockpitStepMeasurement {
    var run: CockpitRun
    var live: Bool
    var now: Date
    /// `CLITool.displayName` to its local CLI `UsageEvent`s.
    var eventsByAgent: [String: [UsageEvent]]
    var logSupportedAgents: Set<String>

    /// The telemetry of the plan's step at `index`: live while it runs, else from the logs still on disk and the saved snapshot.
    func telemetry(of step: CockpitStep, at index: Int) -> CockpitStepTelemetry {
        let record = run.steps.indices.contains(index) ? run.steps[index] : nil
        let isRunningNow = live && record?.status == .running
        let saved = run.stepTelemetry?[step.id.uuidString]
        let logged = loggedUsage(of: step, record: record, isRunningNow: isRunningNow)
        let usage = CockpitUsage.resolved(measured: logged, saved: saved, preferMeasuredCost: isRunningNow && logged != nil)
        var activity = CockpitStepActivity(step: step, record: record, run: run)
        activity.attempts = max(activity.attempts, isRunningNow ? 1 : 0)
        return CockpitStepTelemetry(step: step, activity: activity, usage: usage,
                                    durationSeconds: duration(record: record, isRunningNow: isRunningNow, saved: saved),
                                    hasTokenLogs: logSupportedAgents.contains(step.agent))
    }

    /// Live wall clock while running, else recorded [startedAt, endedAt], else the persisted snapshot.
    private func duration(record: CockpitRun.StepRecord?, isRunningNow: Bool, saved: CockpitStepTelemetry?) -> Double {
        guard let start = record?.startedAt else { return saved?.durationSeconds ?? 0 }
        let end = isRunningNow ? now : (record?.endedAt ?? run.lastKnownActivity ?? start)
        return max(0, end.timeIntervalSince(start))
    }

    /// What the agent's log holds for the step's time window; nil when it holds nothing.
    private func loggedUsage(of step: CockpitStep, record: CockpitRun.StepRecord?, isRunningNow: Bool) -> CockpitUsage? {
        guard let start = record?.startedAt else { return nil }
        let end = isRunningNow ? now : (record?.endedAt ?? now)
        let events = (eventsByAgent[step.agent] ?? []).filter { $0.date >= start && $0.date <= end }
        return events.isEmpty ? nil : CockpitUsage(events: events)
    }
}

extension CockpitRunTelemetry {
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
        let events = tool.map { AgentUsageTracker.shared.localEvents(for: $0, from: start, to: now) } ?? []
        let prior = run.stepTelemetry?[step.id.uuidString]
        return CockpitStepTelemetry(step: step,
                                    activity: CockpitStepActivity(step: step, record: record, run: run),
                                    usage: .resolved(measured: CockpitUsage(events: events), saved: prior, preferMeasuredCost: true),
                                    durationSeconds: max(prior?.durationSeconds ?? 0, duration),
                                    hasTokenLogs: tool?.hasLocalLogs ?? false)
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
}
