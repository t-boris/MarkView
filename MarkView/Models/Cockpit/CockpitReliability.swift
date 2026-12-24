import Foundation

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

        let episodes = CockpitPauseHistory(run: run, events: events).episodes()
        var ownerPauseCount = episodes.count
        if run.status == .paused {
            ownerPauseCount = max(ownerPauseCount, 1)
        }

        let pausesResolvedByRetryAlone = CockpitRetryOutcomes(events: events, notes: notes, decisions: decisions, findings: findings)
            .resolvedByRetryAlone(episodes)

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
                return event.isStepResponse
            case .managed:
                return event.isOwnerManaged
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
}

extension CockpitRunEvent {
    /// A line of a managed run that records something the owner did.
    var isOwnerManaged: Bool {
        guard kind == .managed else { return false }
        return ["You approved ", "You declined ", "You accepted the risk", "Owner approved ", "Owner declined "]
            .contains { text.hasPrefix($0) }
    }

    var isStepResponse: Bool {
        kind == .note && text.hasPrefix("Response for failed step:")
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
