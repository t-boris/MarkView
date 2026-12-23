import Foundation

// MARK: Evidence-based continuation planning (REQ-004 AC #1 & #2)

/// Explains where a resumed run continues, which earlier results are preserved, and which were invalidated.
struct CockpitContinuationPlan: Equatable, Sendable {
    var continuationIndex: Int
    var preservedSteps: [String]
    var invalidatedSteps: [String]
    var observedCheckoutPath: String?
    var observedBranch: String?
    var observedHead: String?
    var explanation: String

    /// Computes the exact continuation step and explanation for a managed or ordinary run.
    static func make(run: CockpitRun, delivery: CockpitDeliveryEvidence? = nil) -> CockpitContinuationPlan {
        if let feature = run.plan.feature, let delivery {
            return managed(CockpitManagedContinuation(run: run, feature: feature, delivery: delivery))
        }
        return ordinary(run: run, delivery: delivery)
    }

    private static func managed(_ context: CockpitManagedContinuation) -> CockpitContinuationPlan {
        let run = context.run
        let delivery = context.delivery
        let scan = context.scanSteps()
        let selectedIndex = scan.selectedIndex
        let location = evaluatedAgainst(delivery)
        let header = selectedIndex < run.plan.steps.count
            ? "Continuing from step \(selectedIndex + 1) (\(run.plan.steps[selectedIndex].title)): \(scan.stopReason)\(location)"
            : "All steps have valid evidence.\(location)"
        let preservedNote = scan.preserved.isEmpty ? [] : ["Preserved \(scan.preserved.count) supported step(s)."]

        return CockpitContinuationPlan(
            continuationIndex: selectedIndex,
            preservedSteps: scan.preserved,
            invalidatedSteps: scan.invalidated,
            observedCheckoutPath: delivery.checkoutPath,
            observedBranch: delivery.currentBranch,
            observedHead: delivery.head,
            explanation: ([header] + preservedNote + scan.invalidated).joined(separator: " ")
        )
    }

    private static func evaluatedAgainst(_ delivery: CockpitDeliveryEvidence) -> String {
        var parts: [String] = []
        if let path = delivery.checkoutPath, !path.isEmpty { parts.append("checkout \(path)") }
        if let branch = delivery.currentBranch, !branch.isEmpty { parts.append("branch \(branch)") }
        if let head = delivery.head, !head.isEmpty { parts.append("HEAD \(String(head.prefix(9)))") }
        return parts.isEmpty ? "" : " Evaluated against " + parts.joined(separator: ", ") + "."
    }

    /// Ordinary (non-managed) run: find the first step lacking a valid passing non-recovery result in this run.
    private static func ordinary(run: CockpitRun, delivery: CockpitDeliveryEvidence?) -> CockpitContinuationPlan {
        var preserved: [String] = []
        var invalidated: [String] = []
        var selectedIndex = run.plan.steps.count
        for (index, step) in run.plan.steps.enumerated() {
            let latest = run.allResults.last { $0.stepID == step.id && $0.recoveryAttempt == nil }
            let passed = latest?.passed == true && latest?.interrupted != true
            if passed && selectedIndex == run.plan.steps.count {
                let build = latest?.build ?? ""
                let buildSuffix = build.isEmpty ? "" : " (build \(build))"
                preserved.append("Step \(index + 1) (\(step.title)): passed in this run\(buildSuffix).")
            } else if selectedIndex == run.plan.steps.count {
                selectedIndex = index
            } else if passed {
                invalidated.append("Step \(index + 1) (\(step.title)): will be rechecked after earlier step \(selectedIndex + 1).")
            }
        }
        let header = selectedIndex < run.plan.steps.count
            ? "Continuing from step \(selectedIndex + 1) (\(run.plan.steps[selectedIndex].title)), the first step lacking valid evidence. Preserved \(preserved.count) supported step(s)."
            : "All steps have valid evidence."
        return CockpitContinuationPlan(
            continuationIndex: selectedIndex,
            preservedSteps: preserved,
            invalidatedSteps: invalidated,
            observedCheckoutPath: delivery?.checkoutPath,
            observedBranch: delivery?.currentBranch,
            observedHead: delivery?.head,
            explanation: ([header] + invalidated).joined(separator: " ")
        )
    }
}

/// A managed run judged step by step against the current delivery evidence.
private struct CockpitManagedContinuation {
    let run: CockpitRun
    let feature: CockpitFeatureContext
    let delivery: CockpitDeliveryEvidence

    /// What the scan found: the supported steps before the first unsupported one, and where to continue.
    struct Scan {
        let stepCount: Int
        var preserved: [String] = []
        var invalidated: [String] = []
        var selectedIndex: Int
        var stopReason = "All steps are supported by current evidence."

        init(stepCount: Int) {
            self.stepCount = stepCount
            selectedIndex = stepCount
        }

        /// Whether no step has been selected to continue from yet.
        var isOpen: Bool { selectedIndex == stepCount }

        mutating func stop(at index: Int, reason: String) {
            guard isOpen else { return }
            selectedIndex = index
            stopReason = reason
        }
    }

    private var managed: CockpitManagedState { run.managed ?? CockpitManagedState() }

    func scanSteps() -> Scan {
        var scan = Scan(stepCount: run.plan.steps.count)
        for (index, step) in run.plan.steps.enumerated() {
            let name = "Step \(index + 1) (\(step.title))"
            switch support(of: step, at: index) {
            case .supported(let reason):
                if scan.isOpen {
                    scan.preserved.append("\(name): \(reason)")
                }
            case .unsupported:
                let previouslyPassed = run.allResults.last { $0.stepID == step.id && $0.recoveryAttempt == nil }?.passed == true
                if previouslyPassed {
                    scan.invalidated.append("\(name): rechecking because recorded evidence (\(recordedRevision(of: step))) no longer matches \(currentHead).")
                }
                scan.stop(at: index, reason: previouslyPassed
                    ? "\(name) needs re-verification at the current revision."
                    : "\(name) lacks valid completion evidence.")
            case .uncertain(let reason):
                scan.stop(at: index, reason: "\(name): \(reason)")
            }
        }
        return scan
    }

    // The person approved the run to start at a later step: the steps before it were supported by evidence then, and this
    // run holds no result of theirs to judge them by. It never goes back before its approved start.
    private func support(of step: CockpitStep, at index: Int) -> CockpitStepSupport {
        let approvedStart = run.approval?.startingStep ?? 0
        let ranHere = run.allResults.contains { $0.stepID == step.id }
        if index < approvedStart && !ranHere {
            return .supported("Before step \(approvedStart + 1), where the run was approved to start.")
        }
        let evidence = CockpitSupportEvidence(results: run.allResults, managed: managed, delivery: delivery)
        return CockpitManagedRun.support(for: step, in: run.plan.steps, feature: feature, evidence: evidence)
    }

    private func recordedRevision(of step: CockpitStep) -> String {
        managed.revisions[step.id.uuidString].map { String($0.prefix(9)) } ?? "earlier revision"
    }

    private var currentHead: String {
        delivery.head.map { String($0.prefix(9)) } ?? "current HEAD"
    }
}
