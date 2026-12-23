import Foundation

// A managed implementation run (agent-aware-implementation-runs, DEC-027, DEC-029, DEC-030): a Cockpit plan for one feature whose
// implementation steps the planner writes and whose delivery steps MarkView adds from the Definition of Done the person reviewed.
// What the run does next follows evidence: a step whose completion the checkout, GitHub or the run's own results already support is
// skipped, a scheduled "Ask me" action waits for the person, and merge and release wait while a confirmed review finding is
// unresolved for the revision to be delivered. Everything here is a value or a pure function; the probes and the agents live elsewhere.

enum CockpitManagedRun {
    /// Whether a step's agent may change source and commit: the steps that write or deliver the change (DEC-036), and the bounded
    /// recovery attempt of any step, which is the repair its verification then checks again (DEC-037), unless `readOnlyRecovery`
    /// keeps the recovery read-only (DEC-038). A verification step may not, whatever Fix bugs says (BUG-132).
    static func changeRule(for kind: CockpitStepKind, recoveryAttempt: Int?, readOnlyRecovery: Bool = false) -> CockpitStepAudit.ChangeRule {
        if readOnlyRecovery { return .forbidden }
        return !kind.isVerification || recoveryAttempt != nil ? .allowed : .forbidden
    }

    /// Where a managed run starts or resumes: the first step whose completion current evidence does not support, with the reasons the
    /// steps before it are skipped (DEC-027, over Cockpit DEC-016). An uncertain step is not skipped: it stays pending.
    static func firstUnsupported(plan: CockpitPlan, results: [CockpitRun.StepResult], managed: CockpitManagedState,
                                 delivery: CockpitDeliveryEvidence) -> (index: Int, skipped: [String]) {
        guard let feature = plan.feature else { return (0, []) }
        let evidence = CockpitSupportEvidence(results: results, managed: managed, delivery: delivery)
        var skipped: [String] = []
        for (index, step) in plan.steps.enumerated() {
            guard case .supported(let reason) = support(for: step, in: plan.steps, feature: feature, evidence: evidence) else {
                return (index, skipped)
            }
            skipped.append("\(index + 1). \(step.title): \(reason)")
        }
        return (plan.steps.count, skipped)
    }

    /// Whether a review that passed in this run still stands when the run comes to its step again (a continued run starts at an
    /// earlier step): it does while no implementation step has run since. Its findings are then fixed and verified one by one; a
    /// second full review of the same work reports new findings each time, so the run would never reach delivery.
    static func reviewStands(_ step: CockpitStep, plan: [CockpitStep], results: [CockpitRun.StepResult]) -> Bool {
        guard step.kind == .review, let reviewed = results.lastIndex(where: { $0.stepID == step.id && $0.passed && $0.recoveryAttempt == nil }) else { return false }
        let work = Set(plan.filter { ($0.kind ?? .work) == .work }.map(\.id))
        return !results[(reviewed + 1)...].contains { work.contains($0.stepID) }
    }

    /// Whether a delivery step held back only by checks made before a source change sends the run back to re-verification by
    /// itself (DEC-040): every finding is fixed or accepted, and the run has not gone back for this step before. The second
    /// block of the same step waits for the person, so a run whose source keeps changing cannot circle.
    static func returnsToVerification(_ blocking: [CockpitReviewFinding], step: CockpitStep, revision: String?, sameSource: Set<String>,
                                      managed: CockpitManagedState) -> Bool {
        !blocking.isEmpty && blocking.allSatisfy { $0.isStale(at: revision, sameSource: sameSource) }
            && managed.returnedToVerification?.contains(step.id.uuidString) != true
    }

    /// What the gate of a merge or release says when review findings hold it back, and whether only a new check is missing.
    /// `returnsByItself`: the run goes back to re-verification without the person (`returnsToVerification`).
    static func blockedByFindings(_ blocking: [CockpitReviewFinding], step: CockpitStep, revision: String?, sameSource: Set<String>,
                                  returnsByItself: Bool = false) -> CockpitHostResult {
        let short = String((revision ?? "unknown").prefix(9))
        let stale = blocking.allSatisfy { $0.isStale(at: revision, sameSource: sameSource) }
        let list = blocking.prefix(40).map { "- \($0.id) \($0.title) (violates \($0.basis == .criterion ? "acceptance criterion" : "project rule"): \($0.reference))" }
            + (blocking.count > 40 ? ["- and \(blocking.count - 40) more"] : [])
        var result = CockpitHostResult(passed: false, detail: "", build: "")
        if stale {
            result.detail = "\(step.title) waits: the source changed after the review findings were verified, so \(blocking.count) of them have no check at revision \(short):\n"
                + list.joined(separator: "\n")
            result.neededInput = returnsByItself
                ? "Nothing: Cockpit runs the tests and Verify the changes again at \(short) by itself, without a new review, and then comes back to \(step.title)."
                : "Continue the run: Cockpit runs the tests and Verify the changes again at \(short), without a new review, and then comes back to \(step.title)."
        } else {
            result.detail = "\(step.title) is blocked by review findings without a verified fix or an accepted risk for revision \(short):\n" + list.joined(separator: "\n")
            result.neededInput = "Continue the run so that Fix the review findings and Verify the changes again handle them, or accept the risk of a finding against an acceptance criterion."
        }
        // No repair attempt of the delivery step can verify a finding: the run pauses at once instead of spending them.
        result.failureCause = .controlBlocked
        result.pauseForOwner = true
        return result
    }

    // MARK: Delivery status

    struct DeliveryLine: Equatable, Identifiable {
        enum State: Equatable { case done(String), external(String), declined(blocking: Bool), blocked(String), running, pending }
        var stepID: UUID
        var title: String
        var state: State
        var environmentVerification: CockpitEnvironmentVerificationEvidence? = nil
        var id: UUID { stepID }
    }

    /// Which delivery steps completed and which are pending or blocked (REQ-004 partial delivery).
    static func deliveryStatus(_ run: CockpitRun) -> [DeliveryLine] {
        guard let feature = run.plan.feature else { return [] }
        let managed = run.managed ?? CockpitManagedState()
        let verified = qualifiedEnvironmentVerification(of: managed, run: run)
        return run.plan.steps.enumerated().compactMap { index, step in
            guard (step.kind ?? .work).isDelivery, step.kind != .final else { return nil }
            let record = run.steps.indices.contains(index) ? run.steps[index] : nil
            return DeliveryLine(
                stepID: step.id,
                title: step.title,
                state: lineState(step, record: record, feature: feature, managed: managed),
                environmentVerification: step.kind == .release ? verified : nil
            )
        }
    }

    private static func qualifiedEnvironmentVerification(of managed: CockpitManagedState,
                                                         run: CockpitRun) -> CockpitEnvironmentVerificationEvidence? {
        guard let evidence = managed.environmentVerification,
              evidence.applies(toTarget: run.plan.controls.deployment, deliveryRevision: managed.observedDeliveryRevision) else {
            return nil
        }
        return evidence
    }

    private static func lineState(_ step: CockpitStep, record: CockpitRun.StepRecord?, feature: CockpitFeatureContext,
                                  managed: CockpitManagedState) -> DeliveryLine.State {
        if let external = managed.external.last(where: { $0.stepID == step.id }) { return .external(external.evidence) }
        if managed.decision(for: step.id)?.approved == false {
            return .declined(blocking: step.doneItem.map(feature.mandatory.contains) ?? false)
        }
        return recordedState(record)
    }

    private static func recordedState(_ record: CockpitRun.StepRecord?) -> DeliveryLine.State {
        let detail = CockpitText.firstLine(record?.detail ?? "")
        switch record?.status {
        case .passed: return .done(detail)
        case .running: return .running
        case .failed, .interrupted: return .blocked(detail.isEmpty ? "Interrupted." : detail)
        default: return .pending
        }
    }

    /// Applies newly probed delivery observations to `state`, replacing any stale environment verification evidence.
    static func applyObservedDelivery(_ delivery: CockpitDeliveryEvidence, to state: inout CockpitManagedState) {
        if let path = delivery.checkoutPath, !path.isEmpty { state.worktreePath = path }
        if let branch = delivery.currentBranch, !branch.isEmpty { state.observedBranch = branch }
        if let head = delivery.head, !head.isEmpty { state.observedHead = head }
        state.observedDeliveryRevision = delivery.deliveryRevision
        state.environmentVerification = delivery.environmentVerification
    }

    /// True when newly probed delivery observations differ from what is already stored in `previous`.
    static func observedDeliveryChanged(from previous: CockpitManagedState?, to delivery: CockpitDeliveryEvidence) -> Bool {
        previous?.worktreePath != delivery.checkoutPath
            || previous?.observedBranch != delivery.currentBranch
            || previous?.observedHead != delivery.head
            || previous?.observedDeliveryRevision != delivery.deliveryRevision
            || previous?.environmentVerification != delivery.environmentVerification
    }

    /// A managed run reports success only when the stated criteria are met and every mandatory and required delivery action is done.
    static func deliveryComplete(_ run: CockpitRun) -> Bool {
        guard let feature = run.plan.feature else { return true }
        for line in deliveryStatus(run) {
            switch line.state {
            case .done, .external: continue
            case .declined(let blocking):
                let step = run.plan.steps.first { $0.id == line.stepID }
                let required = step?.doneItem.flatMap { feature.done.mode(of: $0) } == .require
                if blocking || required { return false }
            default: return false
            }
        }
        return true
    }

    // MARK: Reports of a step

    /// What a step's report says it delegated, judged in every plan: delegation the step was not allowed, or delegated work left
    /// outstanding, fails it (REQ-002).
    static func checkDelegates(_ result: inout CockpitHostResult, allowed: Bool) {
        let delegated = result.delegates ?? []
        if !delegated.isEmpty, !allowed {
            result.passed = false
            result.detail += "\n\nThe step delegated work although delegation was not allowed for it:\n" + delegated.map { "- " + $0.work }.joined(separator: "\n")
        }
        let outstanding = delegated.filter { $0.outcome == .outstanding }
        if !outstanding.isEmpty {
            result.passed = false
            result.detail += "\n\nDelegated work is still outstanding, so the step cannot succeed:\n" + outstanding.map { "- " + $0.work }.joined(separator: "\n")
        }
    }

    /// What a managed step's report changes in the run: findings of a review, checks of a fix or re-verification, the revision it
    /// passed at.
    static func absorb(_ result: inout CockpitHostResult, step: CockpitStep, revision: String?, managed: inout CockpitManagedState) {
        let kind = step.kind ?? .work
        let revision = revision ?? ""
        if kind == .review, let reported = result.findings { managed.addFindings(reported, revision: revision) }
        if kind == .fix || kind == .reverify, let checks = result.findingChecks {
            // A check of the re-verification counts for its finding whether or not the whole step passed: a long list of findings
            // may arrive in several reports, and a later attempt then checks only the rest.
            managed.apply(checks, revision: revision, verified: kind == .reverify)
        }
        if kind == .reverify, result.passed {
            let unchecked = managed.findings.filter { $0.state != .accepted && $0.verifiedRevision != revision && $0.state != .open }
            if !unchecked.isEmpty {
                result.passed = false
                result.detail += "\n\nThese findings were not checked at the current revision: " + unchecked.map(\.id).joined(separator: ", ")
            }
        }
        if result.passed, !revision.isEmpty { managed.revisions[step.id.uuidString] = revision }
    }
}
