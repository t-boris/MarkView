import Foundation

/// Choosing the next recovery remedy from the step's configured strategies and the built-in repairs (DEC-039).
extension CockpitRecoveryPlanner {
    typealias Remedy = (assignment: String, reason: String)

    static func evidenceSupportedRemedy(for request: CockpitRecoveryRequest) -> Remedy? {
        let evidence = CockpitFreshEvidence(failure: request.failure)

        // 1. Evaluate ALL untried configured alternate remedies and pick the highest-scoring one
        //    supported by genuinely NEW evidence obtained after earlier failures (DEC-039).
        let tried = request.attempts.normalizedTried
        let untriedAlternates = request.configuredAlternates.filter { !tried.contains($0) }
        if let alternate = bestSupportedAlternate(untriedAlternates, evidence: evidence, failure: request.failure) {
            return (alternate, "Trying configured alternate recovery strategy supported by new failure evidence.")
        }

        // When explicit untried alternates are configured and none are supported by new evidence,
        // do not fall through to synthetic remedies after prior failures (DEC-039).
        if !untriedAlternates.isEmpty {
            return firstAttemptRemedy(request)
        }

        // 2. Evidence-driven built-in remedies when repair is authorized.
        if request.allowsRepair, let repair = builtInRepair(request, evidence: evidence) {
            return repair
        }

        // 3. Initial failure fallback to configured primary recovery if not yet tried.
        return primaryRemedy(request)
    }

    private static func mentionsLint(_ text: String) -> Bool {
        let lower = text.lowercased()
        return lower.contains("lint") || lower.contains("swiftlint") || lower.contains("architecture")
    }

    private static func bestSupportedAlternate(_ alternates: [String], evidence: CockpitFreshEvidence, failure: CockpitFailureReport) -> String? {
        let priorsMentionLint = failure.priorDetails.contains(where: mentionsLint)
        var best: (assignment: String, score: Int)?
        for alternate in alternates {
            var score = evidence.novelMatchCount(in: alternate)
            if failure.cause == .lintFailure && !evidence.isExactRepeatOfPrior
                && mentionsLint(alternate) && (!priorsMentionLint || !evidence.novelTokens.isEmpty) {
                score = max(score, 1)
            }
            if score > (best?.score ?? 0) {
                best = (alternate, score)
            }
        }
        return best?.assignment
    }

    // A step that names its cause is believed: a report that says the evidence is missing, or the tests fail, and mentions that
    // lint passes is not a lint failure. Only an untyped failure is read from its words.
    private static func isLintSignal(_ failure: CockpitFailureReport) -> Bool {
        if failure.cause == .lintFailure { return true }
        guard failure.cause == nil || failure.cause == .other else { return false }
        let combined = failure.combinedText.lowercased()
        return combined.contains("lint") || combined.contains("swiftlint") || combined.contains("architecture-lint")
    }

    private static func firstAttemptRemedy(_ request: CockpitRecoveryRequest) -> Remedy? {
        guard request.isFirstAttempt else { return nil }
        if isLintSignal(request.failure) && request.allowsRepair, let lintRemedy = builtInLintRemedy(request) {
            return lintRemedy
        }
        return primaryRemedy(request)
    }

    private static func primaryRemedy(_ request: CockpitRecoveryRequest) -> Remedy? {
        guard request.isFirstAttempt,
              let primary = request.step.recovery?.trimmedAssignment,
              !primary.isEmpty,
              !request.attempts.normalizedTried.contains(primary) else { return nil }
        return (primary, "Trying configured primary recovery strategy for \(request.step.title).")
    }

    private static func builtInRepair(_ request: CockpitRecoveryRequest, evidence: CockpitFreshEvidence) -> Remedy? {
        let canReuse = request.failure.priorDetails.isEmpty || evidence.hasNewEvidence

        // Targeted lint repair (for CI steps or any authorized repairable step).
        if isLintSignal(request.failure),
           request.step.verifiesCI || request.effectiveControls.fixBugs || request.plan.feature != nil,
           canReuse,
           let lintRemedy = builtInLintRemedy(request) {
            return lintRemedy
        }
        if request.step.verifiesCI {
            if let transient = transientCIRemedy(request, canReuse: canReuse) { return transient }
            if let alternate = alternateCIRemedy(request, evidence: evidence) { return alternate }
        }
        return buildOrTestRemedy(request, canReuse: canReuse)
    }

    private static func transientCIRemedy(_ request: CockpitRecoveryRequest, canReuse: Bool) -> Remedy? {
        let combined = request.failure.combinedText.lowercased()
        let isTransientSignal = request.failure.cause == .transientFailure
            || ["timeout", "flaky", "cancelled", "pending"].contains { combined.contains($0) }
        guard isTransientSignal && canReuse else { return nil }
        let assignment = "The previous CI check failed due to a transient timeout or cancellation. Inspect `gh pr checks` and `gh run list`, rerun only failed workflow jobs with `gh run rerun --failed` if no code defect is present, or apply a minimal fix on the feature branch if a real defect is found."
        guard !request.attempts.normalizedTried.contains(assignment) else { return nil }
        return (assignment, "New failure evidence indicates a transient CI timeout or cancelled job; attempting targeted rerun/recheck.")
    }

    private static func alternateCIRemedy(_ request: CockpitRecoveryRequest, evidence: CockpitFreshEvidence) -> Remedy? {
        let failureDetail = request.failure.detail
        guard !failureDetail.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty && evidence.hasNewEvidence else { return nil }
        let assignment = "The previous recovery attempt failed with new evidence: \(CockpitText.firstLine(failureDetail)). Re-read the full failing job logs with `gh run view --log-failed`, diagnose the root cause differently from the prior attempt, apply a minimal verified fix on the feature branch, run the affected test locally, commit, and push."
        guard !request.attempts.normalizedTried.contains(assignment) else { return nil }
        return (assignment, "Applying an alternate root-cause CI repair informed by the latest failure output.")
    }

    private static func buildOrTestRemedy(_ request: CockpitRecoveryRequest, canReuse: Bool) -> Remedy? {
        let cause = request.failure.cause
        let isTypedBuildOrTest = cause == .testFailure || cause == .buildFailure
        let combined = request.failure.combinedText.lowercased()
        let isSignal = isTypedBuildOrTest || ["test", "build", "compile"].contains { combined.contains($0) }
        guard request.effectiveControls.fixBugs,
              request.step.isPrerequisite || isTypedBuildOrTest,
              isSignal,
              canReuse else { return nil }
        let failureDetail = request.failure.detail
        let assignment = "Diagnose the build or test failure reported in priorResults (\(CockpitText.firstLine(failureDetail))), apply a minimal fix within the approved goal and controls, verify locally, and report the evidence."
        guard !request.attempts.normalizedTried.contains(assignment) else { return nil }
        return (assignment, "Failure evidence points to a repairable build or test error within approved Fix bugs controls.")
    }

    private static func builtInLintRemedy(_ request: CockpitRecoveryRequest) -> Remedy? {
        let normalizedTried = request.attempts.normalizedTried
        if request.step.verifiesCI {
            let assignment = "The previous CI repair did not resolve the lint failure. Run the project's lint scripts locally, fix every reported lint violation on the feature branch (never on main), commit, push, and report the new head commit."
            guard !normalizedTried.contains(assignment) else { return nil }
            return (assignment, "Failure evidence indicates a lint violation; running targeted lint diagnosis and repair.")
        }
        let summary = CockpitText.firstLine(request.failure.detail)
        let detailNote = summary.isEmpty ? "" : " (\(summary))"
        let assignment = "Diagnose and repair the reported lint failure\(detailNote) within the approved goal and controls, verify lint locally, and report the evidence."
        guard !normalizedTried.contains(assignment) else { return nil }
        return (assignment, "Failure evidence indicates a repairable lint violation within approved repair controls.")
    }
}
