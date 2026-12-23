import Foundation

// MARK: Completion verification (REQ-005, DEC-030)

/// Authoritative verification verdict for a finished run (REQ-005, DEC-030).
/// Reports success only when evidence supports every approved completion criterion, mandatory check,
/// and required delivery action, AND verifies that any recorded failure affecting completion has been resolved.
struct CockpitCompletionVerdict: Equatable, Sendable {
    enum Status: String, Equatable, Sendable {
        case succeeded
        case incomplete
        case failed
    }

    struct FailureRecord: Equatable, Sendable {
        var stepID: UUID
        var stepNumber: Int?
        var stepTitle: String
        var detail: String
        var resolutionEvidence: String?

        /// "Step 3: Run tests — first line of the failure".
        var label: String {
            "\(stepNumber.map { "Step \($0): " } ?? "")\(stepTitle)\(detail.isEmpty ? "" : " — \(detail)")"
        }
    }

    var status: Status
    var criteriaOutcome: CockpitOutcome
    var unmetCriteria: [String]
    var missingEvidence: [String]
    var unresolvedFailures: [FailureRecord]
    var resolvedFailures: [FailureRecord]
    var incompleteDelivery: [String]
    var delegatedSubstitutionCount: Int
    var summary: String
    var remainingItems: [String]
}

/// Everything found missing or resolved in a finished run, from which the verdict follows.
private struct CockpitCompletionGaps {
    var criteriaOutcome: CockpitOutcome
    var unmetCriteria: [String] = []
    var missingEvidence: [String] = []
    var unresolved: [CockpitCompletionVerdict.FailureRecord] = []
    var resolved: [CockpitCompletionVerdict.FailureRecord] = []
    var missingMandatoryChecks: [String] = []
    var incompleteDelivery: [String] = []

    var remainingItems: [String] {
        unresolved.map { "Unresolved failure in \($0.label)" }
            + unmetCriteria
            + missingEvidence
            + missingMandatoryChecks
            + incompleteDelivery
    }

    private var hasFailed: Bool { !unresolved.isEmpty || criteriaOutcome == .blocked }

    private var isIncomplete: Bool {
        criteriaOutcome == .unverified
            || [incompleteDelivery, missingMandatoryChecks, missingEvidence, unmetCriteria].contains { !$0.isEmpty }
    }

    var status: CockpitCompletionVerdict.Status {
        if hasFailed { return .failed }
        return isIncomplete ? .incomplete : .succeeded
    }

    var summary: String {
        switch status {
        case .failed:
            return "Finished with \(unresolved.count) unresolved \(unresolved.count == 1 ? "failure" : "failures")."
        case .incomplete:
            let count = remainingItems.count
            return "Finished incomplete: \(count) required \(count == 1 ? "item remains" : "items remain")."
        case .succeeded:
            return successSummary
        }
    }

    private var successSummary: String {
        guard !resolved.isEmpty else { return "Success against the stated criteria." }
        return "Success against the stated criteria (\(resolved.count) earlier \(resolved.count == 1 ? "failure" : "failures") recovered and verified)."
    }
}

enum CockpitCompletionVerifier {
    static func evaluate(_ run: CockpitRun) -> CockpitCompletionVerdict {
        let finalProgress = run.steps.last?.progress ?? run.allResults.last(where: { $0.progress != nil })?.progress
        var gaps = CockpitCompletionGaps(criteriaOutcome: CockpitOutcome.evaluate(criteria: run.plan.successCriteria, progress: finalProgress))
        collectCriteriaGaps(of: run, progress: finalProgress, into: &gaps)
        collectFailures(of: run, into: &gaps)
        collectPrerequisiteGaps(of: run, into: &gaps)
        gaps.incompleteDelivery = incompleteDelivery(of: run)

        return CockpitCompletionVerdict(
            status: gaps.status,
            criteriaOutcome: gaps.criteriaOutcome,
            unmetCriteria: gaps.unmetCriteria,
            missingEvidence: gaps.missingEvidence,
            unresolvedFailures: gaps.unresolved,
            resolvedFailures: gaps.resolved,
            incompleteDelivery: gaps.incompleteDelivery,
            delegatedSubstitutionCount: run.substitutions?.count ?? 0,
            summary: gaps.summary,
            remainingItems: gaps.remainingItems
        )
    }

    private static func collectCriteriaGaps(of run: CockpitRun, progress: CockpitProgress?, into gaps: inout CockpitCompletionGaps) {
        guard let progress else {
            gaps.missingEvidence.append("Final verification did not report structured criteriaResults.")
            return
        }
        let byName = Dictionary(uniqueKeysWithValues: (progress.criteriaResults ?? []).map { ($0.criterion, $0) })
        for criterion in run.plan.successCriteria {
            guard let result = byName[criterion] else {
                gaps.missingEvidence.append("Missing verification evidence for criterion: \(criterion)")
                continue
            }
            if !result.met {
                gaps.unmetCriteria.append("Unmet criterion: \(criterion)")
            } else if result.evidence.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                gaps.missingEvidence.append("Empty evidence for criterion: \(criterion)")
            }
        }
        for blocker in progress.blockers where !blocker.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            gaps.unmetCriteria.append("Open blocker: \(blocker)")
        }
    }

    /// Analyzes every recorded non-recovery failure and checks whether later verification confirmed it resolved.
    private static func collectFailures(of run: CockpitRun, into gaps: inout CockpitCompletionGaps) {
        let allResults = run.allResults
        var seenFailedStepIDs = Set<UUID>()
        // A step the supervisor parked for the owner (taken out of the plan, kept in what waits for them) is not a failure of the run:
        // it waits for the owner (cockpit-runs-to-the-end-the-supervisor-decides, REQ-006).
        let planned = Set(run.plan.steps.map(\.id))
        let parked = Set((run.conversation?.waiting ?? []).compactMap { $0.step?.id }.filter { !planned.contains($0) })

        for (resultOffset, entry) in allResults.enumerated() where !entry.passed && entry.recoveryAttempt == nil && entry.interrupted != true {
            guard !parked.contains(entry.stepID), seenFailedStepIDs.insert(entry.stepID).inserted else { continue }
            let failure = recordedFailure(entry, laterResults: Array(allResults.dropFirst(resultOffset + 1)), run: run)
            let resolution = resolutionEvidence(of: failure, run: run, criteriaOutcome: gaps.criteriaOutcome)
            let record = CockpitCompletionVerdict.FailureRecord(
                stepID: entry.stepID,
                stepNumber: failure.stepNumber,
                stepTitle: failure.stepTitle,
                detail: CockpitText.firstLine(entry.detail),
                resolutionEvidence: resolution
            )
            if resolution != nil {
                gaps.resolved.append(record)
            } else {
                gaps.unresolved.append(record)
            }
        }
    }

    private static func recordedFailure(_ entry: CockpitRun.StepResult, laterResults: [CockpitRun.StepResult], run: CockpitRun) -> CockpitRecordedFailure {
        let stepIndex = run.plan.steps.firstIndex { $0.id == entry.stepID }
        let stepTitle = stepIndex.map { run.plan.steps[$0].title }
            ?? entry.plan.steps.first(where: { $0.id == entry.stepID })?.title
            ?? "Step"
        return CockpitRecordedFailure(result: entry, stepTitle: stepTitle, stepNumber: stepIndex.map { $0 + 1 }, laterResults: laterResults)
    }

    /// Mandatory prerequisites in the active plan that never passed (unless replaced by a verified substitution).
    private static func collectPrerequisiteGaps(of run: CockpitRun, into gaps: inout CockpitCompletionGaps) {
        for (index, step) in run.plan.steps.enumerated() where step.isPrerequisite {
            let status = run.steps.indices.contains(index) ? run.steps[index].status : .waiting
            if status == .failed || status == .interrupted {
                if !gaps.unresolved.contains(where: { $0.stepID == step.id }) {
                    gaps.unresolved.append(CockpitCompletionVerdict.FailureRecord(
                        stepID: step.id, stepNumber: index + 1, stepTitle: step.title,
                        detail: CockpitText.firstLine(run.steps[index].detail), resolutionEvidence: nil
                    ))
                }
            } else if status == .waiting {
                gaps.missingMandatoryChecks.append("Mandatory prerequisite not run: Step \(index + 1) (\(step.title))")
            }
        }
    }

    private static func incompleteDelivery(of run: CockpitRun) -> [String] {
        guard run.plan.feature != nil else { return [] }
        return CockpitManagedRun.deliveryStatus(run).compactMap { deliveryGap($0, in: run) } + reviewGaps(of: run)
    }

    private static func deliveryGap(_ line: CockpitManagedRun.DeliveryLine, in run: CockpitRun) -> String? {
        switch line.state {
        case .done, .external:
            return nil
        case .declined(let blocking):
            let step = run.plan.steps.first { $0.id == line.stepID }
            let required = step?.doneItem.flatMap { run.plan.feature?.done.mode(of: $0) } == .require
            return blocking || required ? "Required delivery step declined: \(line.title)" : nil
        case .blocked(let reason):
            return "Delivery step blocked (\(line.title)): \(reason)"
        case .running, .pending:
            return "Delivery step not completed: \(line.title)"
        }
    }

    private static func reviewGaps(of run: CockpitRun) -> [String] {
        guard let managed = run.managed else { return [] }
        let latestHead = run.plan.steps.reversed().compactMap { managed.revisions[$0.id.uuidString] }.first
        return managed.blockingFindings(at: latestHead).map { "Unresolved review finding \($0.id): \($0.title)" }
    }
}
