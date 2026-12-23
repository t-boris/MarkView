import Foundation

/// What a step of a managed run is judged by: the run's results and own state, and what git and GitHub say now.
struct CockpitSupportEvidence {
    var results: [CockpitRun.StepResult]
    var managed: CockpitManagedState
    var delivery: CockpitDeliveryEvidence
}

extension CockpitManagedRun {
    // MARK: Evidence

    /// Whether current evidence supports `step`'s completion: for steps in the checkout, a result of this run at the current revision;
    /// for delivery actions, what git and GitHub say.
    static func support(for step: CockpitStep, in plan: [CockpitStep] = [], feature: CockpitFeatureContext,
                        evidence: CockpitSupportEvidence) -> CockpitStepSupport {
        CockpitSupportCheck(step: step, plan: plan, feature: feature, evidence: evidence).support
    }
}

private struct CockpitSupportCheck {
    let step: CockpitStep
    let plan: [CockpitStep]
    let feature: CockpitFeatureContext
    let evidence: CockpitSupportEvidence

    private var results: [CockpitRun.StepResult] { evidence.results }
    private var managed: CockpitManagedState { evidence.managed }
    private var delivery: CockpitDeliveryEvidence { evidence.delivery }
    private var passed: Bool { results.last { $0.stepID == step.id }?.passed == true }
    private var passedAtHead: Bool { passed && isCurrent(managed.revisions[step.id.uuidString]) }
    /// Once the work is merged, a check of the branch gates nothing more: only an open finding still asks for work.
    private var merged: Bool { delivery.pullRequest?.state == "MERGED" }

    private func isCurrent(_ revision: String?) -> Bool {
        guard let revision, let head = delivery.head else { return false }
        return revision == head || delivery.sameSourceAsHead.contains(revision)
    }

    var support: CockpitStepSupport {
        let kind = step.kind ?? .work
        return kind.isExternalDelivery ? delivered(kind) : inCheckout(kind)
    }

    /// An action outside the checkout: what git and GitHub say (`CockpitStepKind.isExternalDelivery`).
    private func delivered(_ kind: CockpitStepKind) -> CockpitStepSupport {
        switch kind {
        case .branch: return branch
        case .pullRequest: return pullRequest
        case .checks: return checks
        case .merge: return merge
        default: return release
        }
    }

    /// A step in the checkout: the results of this run at the current revision.
    private func inCheckout(_ kind: CockpitStepKind) -> CockpitStepSupport {
        switch kind {
        case .checklist: return checklist
        case .tests: return tests
        case .reverify: return reverification
        case .final: return passedAtHead ? .supported("Passed at the current revision.") : .unsupported
        case .fix: return fixes
        default: return passedInRun
        }
    }

    private var passedInRun: CockpitStepSupport { passed ? .supported("Passed in this run.") : .unsupported }

    private var checklist: CockpitStepSupport {
        if managed.decision(for: step.id)?.approved == false { return .supported("Declined by you.") }
        return passedInRun
    }

    private var tests: CockpitStepSupport {
        if passedAtHead { return .supported("Passed at the current revision.") }
        // The re-verification runs the tests again, so its pass at the current revision stands for them.
        let reverified = plan.contains { later in
            later.kind == .reverify && results.last { $0.stepID == later.id }?.passed == true && isCurrent(managed.revisions[later.id.uuidString])
        }
        if reverified { return .supported("The re-verification ran the tests at the current revision.") }
        return passedBeforeMerge
    }

    private var reverification: CockpitStepSupport {
        passedAtHead ? .supported("Passed at the current revision.") : passedBeforeMerge
    }

    private var passedBeforeMerge: CockpitStepSupport {
        passed && merged ? .supported("Passed in this run; the work is merged.") : .unsupported
    }

    private var fixes: CockpitStepSupport {
        if managed.findings.contains(where: { $0.state == .open }) { return .unsupported }
        if !passed && results.contains(where: { $0.stepID == step.id }) { return .unsupported }
        return .supported(managed.findings.isEmpty ? "No review findings to fix." : "No open review finding.")
    }

    private var branch: CockpitStepSupport {
        guard let current = delivery.currentBranch, current == feature.branch else { return .unsupported }
        if let path = delivery.checkoutPath, !path.isEmpty {
            return .supported("The worktree (\(path)) is on \(feature.branch).")
        }
        return .supported("The checkout is on \(feature.branch).")
    }

    private var pullRequest: CockpitStepSupport {
        guard delivery.github else { return .uncertain("GitHub did not answer, so whether the pull request exists is unknown.") }
        guard let pr = delivery.pullRequest, pr.state != "CLOSED" else { return .unsupported }
        return .supported("Pull request #\(pr.number) exists: \(pr.url)")
    }

    private var checks: CockpitStepSupport {
        guard delivery.github else { return .uncertain("GitHub did not answer, so the checks are unknown.") }
        guard let pr = delivery.pullRequest, delivery.checks == .passed, pr.headSHA == delivery.head || pr.state == "MERGED" else { return .unsupported }
        return .supported("Every check of \(String(pr.headSHA.prefix(9))) passed (pull request #\(pr.number)).")
    }

    private var merge: CockpitStepSupport {
        guard delivery.github else { return .uncertain("GitHub did not answer, so whether the pull request is merged is unknown.") }
        guard let pr = delivery.pullRequest, pr.state == "MERGED" else { return .unsupported }
        return .supported("Pull request #\(pr.number) is merged" + (pr.mergeCommit.map { " as \(String($0.prefix(9)))." } ?? "."))
    }

    private var release: CockpitStepSupport {
        let envSuffix = delivery.environmentVerification.map { " " + $0.summary } ?? ""
        if let tag = delivery.release { return .supported("Release \(tag) contains the merged work.\(envSuffix)") }
        return passed ? .supported("Passed in this run.\(envSuffix)") : .unsupported
    }
}
