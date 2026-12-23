import Foundation

// MARK: Interruption reconciliation & automatic continuation (REQ-004, DEC-032)

/// Result of inspecting git, workspace snapshots, external delivery probes, and step evidence
/// after an interrupted operation with possible external effects (REQ-004 AC #3–#8).
enum CockpitReconciliationOutcome: Codable, Equatable, Sendable {
    /// Required evidence confirms the interrupted operation completed validly.
    case completedVerified(evidence: String, build: String?)
    /// Verified that the interrupted operation left no local or external effects and may be retried safely.
    case noEffectsVerified(evidence: String)
    /// Effects were observed or external state could not be confirmed; requires explicit owner decision.
    case unknown(evidence: String, effectsObserved: [String])

    var summary: String {
        switch self {
        case .completedVerified(let evidence, _): return "Verified completed: \(evidence)"
        case .noEffectsVerified(let evidence): return "Verified no side effects: \(evidence)"
        case .unknown(let evidence, let effects):
            let extra = effects.isEmpty ? "" : " Observed effects: " + effects.joined(separator: "; ")
            return "Outcome unknown: \(evidence)\(extra)"
        }
    }
}

/// Decision on whether Cockpit may automatically continue an interrupted run while MarkView remains open
/// or must pause for an explicit owner decision (DEC-032).
enum CockpitReconciliationDecision: Equatable, Sendable {
    /// Credit the interrupted step as completed and automatically continue at `nextIndex`.
    case autoContinueCompleted(nextIndex: Int, evidence: String, build: String)
    /// Repeat the interrupted step safely because no effects were left and limits allow retry.
    case autoContinueRetry(stepIndex: Int, evidence: String)
    /// Pause and require an explicit project owner decision.
    case requireOwnerDecision(reason: String, outcome: CockpitReconciliationOutcome)
}

/// The interrupted step and everything observed about it, before and after.
struct CockpitInterruption {
    var step: CockpitStep
    var stepIndex: Int
    var run: CockpitRun
    var beforeSnapshot: CockpitStepAudit.Snapshot?
    var afterSnapshot: CockpitStepAudit.Snapshot?
    var delivery: CockpitDeliveryEvidence?
    var preStepDelivery: CockpitDeliveryEvidence? = nil
    var aliveDelegates: [CockpitProcessRecord] = []
    var hadSideEffectToolCalls: Bool = false
}

/// The run an interrupted step would be resumed in, with the approval and limits that bound resuming it.
struct CockpitResumption {
    var run: CockpitRun
    var stepIndex: Int
    var appClosed: Bool
    var approval: CockpitApproval?
    var limits: CockpitRunLimits = CockpitRunLimits()
    var reconciliationRetriesUsed: Int = 0
    var maxReconciliationRetries: Int = CockpitReconciliation.defaultMaxRetries
}

enum CockpitReconciliation {
    static let defaultMaxRetries = 1

    /// Evaluates whether an interrupted step completed with valid evidence, left no effects, or has an unknown outcome.
    static func reconcile(_ interruption: CockpitInterruption) -> CockpitReconciliationOutcome {
        survivingProcessesOutcome(interruption.aliveDelegates)
            ?? deliveryOutcome(interruption)
            ?? finalStepOutcome(interruption)
            ?? cleanSlateOutcome(interruption)
    }

    /// 1. Surviving detached processes always make effects unknown.
    private static func survivingProcessesOutcome(_ delegates: [CockpitProcessRecord]) -> CockpitReconciliationOutcome? {
        guard !delegates.isEmpty else { return nil }
        return .unknown(
            evidence: "Surviving background processes remain active after the interruption.",
            effectsObserved: delegates.map { "\($0.command) (pid \($0.pid))" }
        )
    }

    /// 2. Managed external delivery step: check authoritative git/GitHub evidence first.
    private static func deliveryOutcome(_ interruption: CockpitInterruption) -> CockpitReconciliationOutcome? {
        let run = interruption.run
        let step = interruption.step
        guard let feature = run.plan.feature, let kind = step.kind, kind.isExternalDelivery else { return nil }
        guard let delivery = interruption.delivery else {
            return .unknown(evidence: "External delivery state could not be probed after the interruption.", effectsObserved: [])
        }
        let evidence = CockpitSupportEvidence(results: run.allResults, managed: run.managed ?? CockpitManagedState(), delivery: delivery)
        switch CockpitManagedRun.support(for: step, feature: feature, evidence: evidence) {
        case .supported(let evidence):
            return .completedVerified(evidence: evidence, build: delivery.head ?? "")
        case .uncertain(let reason):
            return .unknown(evidence: reason, effectsObserved: ["External service status could not be confirmed"])
        case .unsupported:
            // Check if external delivery state mutated partway (e.g., PR state changed, branch changed, release appeared).
            if let pre = interruption.preStepDelivery, pre != delivery {
                return .unknown(evidence: "External delivery state changed without completing \(step.title).", effectsObserved: deliveryChanges(from: pre, to: delivery))
            }
            if !delivery.github && kind != .branch {
                return .unknown(evidence: "GitHub could not be queried to confirm whether \(step.title) had external effects.", effectsObserved: [])
            }
            return nil
        }
    }

    private static func deliveryChanges(from pre: CockpitDeliveryEvidence, to delivery: CockpitDeliveryEvidence) -> [String] {
        var changes: [String] = []
        if pre.currentBranch != delivery.currentBranch { changes.append("branch changed from \(pre.currentBranch ?? "none") to \(delivery.currentBranch ?? "none")") }
        if pre.head != delivery.head { changes.append("HEAD moved") }
        if pre.pullRequest != delivery.pullRequest { changes.append("pull request state changed") }
        if pre.release != delivery.release { changes.append("release state changed") }
        return changes
    }

    /// 3. Final step with valid complete progress criteria already reported before interruption.
    private static func finalStepOutcome(_ interruption: CockpitInterruption) -> CockpitReconciliationOutcome? {
        let run = interruption.run
        let stepIndex = interruption.stepIndex
        guard stepIndex == run.plan.steps.count - 1,
              run.steps.indices.contains(stepIndex),
              let progress = run.steps[stepIndex].progress,
              CockpitOutcome.evaluate(criteria: run.plan.successCriteria, progress: progress) == .success else { return nil }
        return .completedVerified(evidence: "Every approved success criterion was verified with evidence before interruption.", build: interruption.delivery?.head ?? "")
    }

    /// 4. Clean-slate check: repeat ONLY if we can prove zero local and zero external effects.
    private static func cleanSlateOutcome(_ interruption: CockpitInterruption) -> CockpitReconciliationOutcome {
        let step = interruption.step
        guard let before = interruption.beforeSnapshot, let after = interruption.afterSnapshot,
              before.isGitRepository, after.isGitRepository else {
            return .unknown(
                evidence: "No complete workspace snapshot is available to verify whether the interrupted step left side effects.",
                effectsObserved: []
            )
        }
        let effects = observedEffects(before: before, after: after, hadSideEffectToolCalls: interruption.hadSideEffectToolCalls)
        if !effects.isEmpty {
            return .unknown(
                evidence: "The interrupted step (\(step.title)) left observable changes and did not report valid completion evidence.",
                effectsObserved: effects
            )
        }

        // If this step requires explicit Ask-me approval and isn't approved yet, don't auto-retry silently.
        if step.asksFirst == true && interruption.run.managed?.decision(for: step.id)?.approved != true {
            return .unknown(
                evidence: "\(step.title) requires explicit owner approval.",
                effectsObserved: []
            )
        }

        return .noEffectsVerified(evidence: "Workspace HEAD, files, QA scenarios, and external state are unchanged from before \(step.title) began.")
    }

    private static func observedEffects(
        before: CockpitStepAudit.Snapshot,
        after: CockpitStepAudit.Snapshot,
        hadSideEffectToolCalls: Bool
    ) -> [String] {
        var effects: [String] = []
        if before.head != after.head {
            effects.append("git HEAD moved from \(before.head?.prefix(9) ?? "none") to \(after.head?.prefix(9) ?? "none")")
        }
        let changedFiles = CockpitStepAudit.changedSources(before: before, after: after)
        let allChanged = Set(before.files.keys).union(after.files.keys).filter { before.files[$0] != after.files[$0] }.sorted()
        if !allChanged.isEmpty {
            let preview = (changedFiles.isEmpty ? allChanged : changedFiles).prefix(5).joined(separator: ", ")
            effects.append("modified files: \(preview)")
        }
        let addedScenarios = after.scenarios.subtracting(before.scenarios).sorted()
        if !addedScenarios.isEmpty {
            effects.append("created QA scenarios: \(addedScenarios.joined(separator: ", "))")
        }
        if hadSideEffectToolCalls {
            effects.append("step executed side-effecting MarkView or deployment tools before interruption")
        }
        return effects
    }

    /// Decides whether Cockpit can auto-continue while MarkView remains open or must pause for the owner (DEC-032).
    static func decide(outcome: CockpitReconciliationOutcome, resumption: CockpitResumption) -> CockpitReconciliationDecision {
        if let reason = ownerDecisionReason(outcome: outcome, resumption: resumption) {
            return .requireOwnerDecision(reason: reason, outcome: outcome)
        }
        return continuation(for: outcome, resumption: resumption)
    }

    /// Why nothing may continue automatically, whatever the outcome; nil when the outcome decides.
    private static func ownerDecisionReason(outcome: CockpitReconciliationOutcome, resumption: CockpitResumption) -> String? {
        // Hard rule (DEC-032, REQ-004 AC #8): if MarkView closed, ALWAYS require an explicit owner decision.
        if resumption.appClosed || resumption.run.interruptedByAppClose == true {
            return "MarkView closed while this run was active. Even with reconciliation evidence (\(outcome.summary)), resuming requires your explicit decision."
        }
        guard let approval = resumption.approval, approval.permits(resumption.run.plan) else {
            return "The run's current approval no longer matches the plan; explicit owner decision is required."
        }
        if resumption.limits.timeExhausted {
            return "The run reached its approved time limit and cannot continue automatically."
        }
        if resumption.limits.fixCyclesExhausted {
            return "The run reached its approved fix cycle limit and cannot continue automatically."
        }
        return nil
    }

    private static func continuation(for outcome: CockpitReconciliationOutcome, resumption: CockpitResumption) -> CockpitReconciliationDecision {
        let stepIndex = resumption.stepIndex
        switch outcome {
        case .completedVerified(let evidence, let build):
            return .autoContinueCompleted(nextIndex: stepIndex + 1, evidence: evidence, build: build ?? "")
        case .noEffectsVerified(let evidence):
            let used = resumption.reconciliationRetriesUsed
            let limit = resumption.maxReconciliationRetries
            guard used < limit else {
                return .requireOwnerDecision(
                    reason: "Automatic interruption retry limit reached (\(used) of \(limit)).",
                    outcome: outcome
                )
            }
            return .autoContinueRetry(stepIndex: stepIndex, evidence: evidence)
        case .unknown(let evidence, _):
            return .requireOwnerDecision(
                reason: "The interrupted step's outcome could not be verified (\(evidence)); explicit owner decision is required before continuing.",
                outcome: outcome
            )
        }
    }
}
