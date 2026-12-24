import Foundation

/// A failed step result with the results that came after it.
struct CockpitRecordedFailure {
    var result: CockpitRun.StepResult
    var stepTitle: String
    var stepNumber: Int?
    var laterResults: [CockpitRun.StepResult]

    var laterPassedResults: [CockpitRun.StepResult] {
        laterResults.filter { $0.passed && $0.recoveryAttempt == nil }
    }
}

/// The evidence that a recorded failure no longer affects completion.
extension CockpitCompletionVerifier {
    static func resolutionEvidence(of failure: CockpitRecordedFailure, run: CockpitRun, criteriaOutcome: CockpitOutcome) -> String? {
        samePassEvidence(failure)
            ?? substitutionEvidence(failure, run: run)
            ?? scenarioEvidence(failure)
            ?? confirmedEvidence(failure, run: run, criteriaOutcome: criteriaOutcome)
    }

    /// 1. Same step subsequently passed (e.g., after prerequisite recovery or retry).
    private static func samePassEvidence(_ failure: CockpitRecordedFailure) -> String? {
        guard let passed = failure.laterPassedResults.last(where: { $0.stepID == failure.result.stepID }) else { return nil }
        let line = CockpitText.firstLine(passed.detail)
        return line.isEmpty ? "Step passed on re-verification." : "Passed on re-verification: \(line)"
    }

    /// 2. Step was replaced by a delegated substitution and every replacement step passed afterwards.
    private static func substitutionEvidence(_ failure: CockpitRecordedFailure, run: CockpitRun) -> String? {
        guard let substitution = (run.substitutions ?? []).last(where: { $0.replacedStepIDs.contains(failure.result.stepID) }),
              !substitution.newStepIDs.isEmpty else { return nil }
        let passed = failure.laterPassedResults
        let allReplacementPassed = substitution.newStepIDs.allSatisfy { newID in passed.contains { $0.stepID == newID } }
        return allReplacementPassed ? "Resolved via delegated substitution (\(substitution.reason)); replacement step(s) passed." : nil
    }

    /// 3. Same QA scenario passed in a later step.
    private static func scenarioEvidence(_ failure: CockpitRecordedFailure) -> String? {
        guard let scenarioID = failure.result.scenarioID, !scenarioID.isEmpty,
              failure.laterPassedResults.contains(where: { $0.scenarioID == scenarioID }) else { return nil }
        return "QA scenario \(scenarioID) passed on re-verification."
    }

    /// 4. Non-prerequisite failure where independent work continued, then later verification explicitly confirmed resolution (DEC-030).
    private static func confirmedEvidence(_ failure: CockpitRecordedFailure, run: CockpitRun, criteriaOutcome: CockpitOutcome) -> String? {
        guard failure.result.continuedAfterFailure == true, criteriaOutcome == .success else { return nil }
        let needles = [
            failure.result.stepID.uuidString.lowercased(),
            failure.stepTitle.lowercased(),
            failure.stepNumber.map { "step \($0)" }
        ].compactMap { $0 }
        let failedBugs = Set((failure.result.progress?.bugs ?? []).map { $0.lowercased() })

        for later in failure.laterPassedResults {
            if let matched = resolvedTag(in: later, needles: needles, failedBugs: failedBugs) {
                return "Verified resolved in later step: \(matched)"
            }
            if allFixed(failedBugs, by: later) {
                return "All bugs filed by the failed step (\(failedBugs.sorted().joined(separator: ", "))) were confirmed fixed and criteria verified."
            }
        }
        return managedReverificationEvidence(failure, run: run)
    }

    private static func resolvedTag(in later: CockpitRun.StepResult, needles: [String], failedBugs: Set<String>) -> String? {
        later.progress?.resolvedFailures?.first { tag in
            let lower = tag.lowercased().trimmingCharacters(in: .whitespacesAndNewlines)
            return lower == "all"
                || needles.contains { lower.contains($0) || $0.contains(lower) }
                || failedBugs.contains { lower.contains($0) }
        }
    }

    private static func allFixed(_ failedBugs: Set<String>, by later: CockpitRun.StepResult) -> Bool {
        !failedBugs.isEmpty && failedBugs.isSubset(of: Set((later.progress?.fixes ?? []).map { $0.lowercased() }))
    }

    /// Managed run: a later `.reverify` or `.final` passed with zero open blocking findings.
    private static func managedReverificationEvidence(_ failure: CockpitRecordedFailure, run: CockpitRun) -> String? {
        guard run.plan.feature != nil,
              let managed = run.managed,
              managed.findings.allSatisfy({ $0.state != .open }),
              failure.laterPassedResults.contains(where: { result in
                  run.plan.steps.first(where: { $0.id == result.stepID })?.kind == .final
              }) else { return nil }
        return "Managed re-verification and final verification confirmed all findings resolved."
    }
}
