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

enum CockpitReconciliation {
    static let defaultMaxRetries = 1

    /// Evaluates whether an interrupted step completed with valid evidence, left no effects, or has an unknown outcome.
    static func reconcile(
        step: CockpitStep,
        stepIndex: Int,
        run: CockpitRun,
        beforeSnapshot: CockpitStepAudit.Snapshot?,
        afterSnapshot: CockpitStepAudit.Snapshot?,
        delivery: CockpitDeliveryEvidence?,
        preStepDelivery: CockpitDeliveryEvidence? = nil,
        aliveDelegates: [CockpitProcessRecord] = [],
        hadSideEffectToolCalls: Bool = false
    ) -> CockpitReconciliationOutcome {
        // 1. Surviving detached processes always make effects unknown.
        if !aliveDelegates.isEmpty {
            let names = aliveDelegates.map { "\($0.command) (pid \($0.pid))" }
            return .unknown(
                evidence: "Surviving background processes remain active after the interruption.",
                effectsObserved: names
            )
        }

        // 2. Managed external delivery step: check authoritative git/GitHub evidence first.
        if let feature = run.plan.feature, let kind = step.kind, kind.isExternalDelivery {
            guard let delivery else {
                return .unknown(evidence: "External delivery state could not be probed after the interruption.", effectsObserved: [])
            }
            switch CockpitManagedRun.support(for: step, feature: feature, results: run.allResults, managed: run.managed ?? CockpitManagedState(), delivery: delivery) {
            case .supported(let evidence):
                return .completedVerified(evidence: evidence, build: delivery.head ?? "")
            case .uncertain(let reason):
                return .unknown(evidence: reason, effectsObserved: ["External service status could not be confirmed"])
            case .unsupported:
                // Check if external delivery state mutated partway (e.g., PR state changed, branch changed, release appeared).
                if let pre = preStepDelivery, pre != delivery {
                    var changes: [String] = []
                    if pre.currentBranch != delivery.currentBranch { changes.append("branch changed from \(pre.currentBranch ?? "none") to \(delivery.currentBranch ?? "none")") }
                    if pre.head != delivery.head { changes.append("HEAD moved") }
                    if pre.pullRequest != delivery.pullRequest { changes.append("pull request state changed") }
                    if pre.release != delivery.release { changes.append("release state changed") }
                    return .unknown(evidence: "External delivery state changed without completing \(step.title).", effectsObserved: changes)
                }
                if !delivery.github && kind != .branch {
                    return .unknown(evidence: "GitHub could not be queried to confirm whether \(step.title) had external effects.", effectsObserved: [])
                }
            }
        }

        // 3. Final step with valid complete progress criteria already reported before interruption.
        let isFinalStep = stepIndex == run.plan.steps.count - 1
        if isFinalStep,
           run.steps.indices.contains(stepIndex),
           let progress = run.steps[stepIndex].progress,
           CockpitOutcome.evaluate(criteria: run.plan.successCriteria, progress: progress) == .success {
            return .completedVerified(evidence: "Every approved success criterion was verified with evidence before interruption.", build: delivery?.head ?? "")
        }

        // 4. Clean-slate check: repeat ONLY if we can prove zero local and zero external effects.
        guard let before = beforeSnapshot, let after = afterSnapshot, before.isGitRepository, after.isGitRepository else {
            return .unknown(
                evidence: "No complete workspace snapshot is available to verify whether the interrupted step left side effects.",
                effectsObserved: []
            )
        }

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

        if !effects.isEmpty {
            return .unknown(
                evidence: "The interrupted step (\(step.title)) left observable changes and did not report valid completion evidence.",
                effectsObserved: effects
            )
        }

        // If this step requires explicit Ask-me approval and isn't approved yet, don't auto-retry silently.
        if step.asksFirst == true && run.managed?.decision(for: step.id)?.approved != true {
            return .unknown(
                evidence: "\(step.title) requires explicit owner approval.",
                effectsObserved: []
            )
        }

        return .noEffectsVerified(evidence: "Workspace HEAD, files, QA scenarios, and external state are unchanged from before \(step.title) began.")
    }

    /// Decides whether Cockpit can auto-continue while MarkView remains open or must pause for the owner (DEC-032).
    static func decide(
        outcome: CockpitReconciliationOutcome,
        run: CockpitRun,
        stepIndex: Int,
        appClosed: Bool,
        approval: CockpitApproval?,
        remainingTimeSeconds: Double? = nil,
        remainingFixCycles: Int? = nil,
        reconciliationRetriesUsed: Int = 0,
        maxReconciliationRetries: Int = CockpitReconciliation.defaultMaxRetries
    ) -> CockpitReconciliationDecision {
        // Hard rule (DEC-032, REQ-004 AC #8): if MarkView closed, ALWAYS require an explicit owner decision.
        if appClosed || run.interruptedByAppClose == true {
            return .requireOwnerDecision(
                reason: "MarkView closed while this run was active. Even with reconciliation evidence (\(outcome.summary)), resuming requires your explicit decision.",
                outcome: outcome
            )
        }

        guard let approval, approval.permits(run.plan) else {
            return .requireOwnerDecision(
                reason: "The run's current approval no longer matches the plan; explicit owner decision is required.",
                outcome: outcome
            )
        }

        if let remaining = remainingTimeSeconds, remaining <= 0 {
            return .requireOwnerDecision(
                reason: "The run reached its approved time limit and cannot continue automatically.",
                outcome: outcome
            )
        }
        if let remaining = remainingFixCycles, remaining <= 0 {
            return .requireOwnerDecision(
                reason: "The run reached its approved fix cycle limit and cannot continue automatically.",
                outcome: outcome
            )
        }

        switch outcome {
        case .completedVerified(let evidence, let build):
            return .autoContinueCompleted(nextIndex: stepIndex + 1, evidence: evidence, build: build ?? "")
        case .noEffectsVerified(let evidence):
            guard reconciliationRetriesUsed < maxReconciliationRetries else {
                return .requireOwnerDecision(
                    reason: "Automatic interruption retry limit reached (\(reconciliationRetriesUsed) of \(maxReconciliationRetries)).",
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
            let managed = run.managed ?? CockpitManagedState()
            var preserved: [String] = []
            var invalidated: [String] = []
            var selectedIndex = run.plan.steps.count
            var stopReason = "All steps are supported by current evidence."

            // The person approved the run to start at a later step: the steps before it were supported by evidence then, and this
            // run holds no result of theirs to judge them by. It never goes back before its approved start.
            let approvedStart = run.approval?.startingStep ?? 0
            for (index, step) in run.plan.steps.enumerated() {
                let ranHere = run.allResults.contains { $0.stepID == step.id }
                let support: CockpitStepSupport = index < approvedStart && !ranHere
                    ? .supported("Before step \(approvedStart + 1), where the run was approved to start.")
                    : CockpitManagedRun.support(for: step, in: run.plan.steps, feature: feature, results: run.allResults, managed: managed, delivery: delivery)
                switch support {
                case .supported(let reason):
                    if selectedIndex == run.plan.steps.count {
                        preserved.append("Step \(index + 1) (\(step.title)): \(reason)")
                    }
                case .unsupported:
                    let previouslyPassed = run.allResults.last { $0.stepID == step.id && $0.recoveryAttempt == nil }?.passed == true
                    if previouslyPassed {
                        let rev = managed.revisions[step.id.uuidString].map { String($0.prefix(9)) } ?? "earlier revision"
                        let head = delivery.head.map { String($0.prefix(9)) } ?? "current HEAD"
                        invalidated.append("Step \(index + 1) (\(step.title)): rechecking because recorded evidence (\(rev)) no longer matches \(head).")
                    }
                    if selectedIndex == run.plan.steps.count {
                        selectedIndex = index
                        stopReason = previouslyPassed
                            ? "Step \(index + 1) (\(step.title)) needs re-verification at the current revision."
                            : "Step \(index + 1) (\(step.title)) lacks valid completion evidence."
                    }
                case .uncertain(let reason):
                    if selectedIndex == run.plan.steps.count {
                        selectedIndex = index
                        stopReason = "Step \(index + 1) (\(step.title)): \(reason)"
                    }
                }
            }

            let location: String = {
                var parts: [String] = []
                if let path = delivery.checkoutPath, !path.isEmpty { parts.append("checkout \(path)") }
                if let branch = delivery.currentBranch, !branch.isEmpty { parts.append("branch \(branch)") }
                if let head = delivery.head, !head.isEmpty { parts.append("HEAD \(String(head.prefix(9)))") }
                return parts.isEmpty ? "" : " Evaluated against " + parts.joined(separator: ", ") + "."
            }()

            let header = selectedIndex < run.plan.steps.count
                ? "Continuing from step \(selectedIndex + 1) (\(run.plan.steps[selectedIndex].title)): \(stopReason)\(location)"
                : "All steps have valid evidence.\(location)"

            let detail = ([header] + (preserved.isEmpty ? [] : ["Preserved \(preserved.count) supported step(s)."]) + invalidated)
                .joined(separator: " ")

            return CockpitContinuationPlan(
                continuationIndex: selectedIndex,
                preservedSteps: preserved,
                invalidatedSteps: invalidated,
                observedCheckoutPath: delivery.checkoutPath,
                observedBranch: delivery.currentBranch,
                observedHead: delivery.head,
                explanation: detail
            )
        }

        // Ordinary (non-managed) run: find the first step lacking a valid passing non-recovery result in this run.
        var preserved: [String] = []
        var invalidated: [String] = []
        var selectedIndex = run.plan.steps.count
        for (index, step) in run.plan.steps.enumerated() {
            let latest = run.allResults.last { $0.stepID == step.id && $0.recoveryAttempt == nil }
            let passed = latest?.passed == true && latest?.interrupted != true
            if passed && selectedIndex == run.plan.steps.count {
                let buildSuffix = (latest?.build.isEmpty == false) ? " (build \(latest!.build))" : ""
                preserved.append("Step \(index + 1) (\(step.title)): passed in this run\(buildSuffix).")
            } else {
                if selectedIndex == run.plan.steps.count {
                    selectedIndex = index
                } else if passed {
                    invalidated.append("Step \(index + 1) (\(step.title)): will be rechecked after earlier step \(selectedIndex + 1).")
                }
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

// MARK: Post-verification continuation & owner-approved write (REQ-001, DEC-038)

/// Pending owner approval required before Cockpit may execute any new write action discovered
/// after final verification (DEC-038, REQ-001).
struct CockpitPendingWriteApproval: Codable, Equatable, Sendable {
    var id: UUID = UUID()
    var stepID: UUID
    var missingCriteria: [String]
    var proposedAction: String
    var reason: String
    var requestedAt: Date = Date()
    var approvedAt: Date? = nil
    var approved: Bool? = nil
}

/// Next action chosen when final verification finishes with missing evidence, unmet criteria,
/// or unresolved failures (DEC-038, REQ-001).
enum CockpitPostVerificationDecision: Equatable, Sendable {
    /// Every approved criterion, mandatory check, and delivery requirement is verified.
    case verified
    /// Gather fresh evidence using strictly read-only operations, then recheck final verification.
    case gatherFreshEvidence(assignment: String, criteria: [String], reason: String)
    /// Invoke an already-authorized repair path from the approved plan (such as CI recovery under DEC-037),
    /// then recheck final verification in the same run.
    case invokeAuthorizedRepair(assignment: String, sourceStepID: UUID?, reason: String)
    /// A new write action outside already-authorized repair paths is required; pause and obtain explicit owner approval first (DEC-038).
    case requestOwnerWriteApproval(proposedAction: String, missingCriteria: [String], reason: String)
    /// Cannot continue automatically (exhausted limits, external authentication, unknown side effects, declined mandatory step); produce actionable handoff.
    case pauseForOwner(cause: CockpitPauseHandoff.Cause, neededAction: String, externalAuthorization: Bool)
}

enum CockpitCompletionVerifier {
    static func evaluate(_ run: CockpitRun) -> CockpitCompletionVerdict {
        let allResults = run.allResults
        let finalProgress = run.steps.last?.progress ?? allResults.last(where: { $0.progress != nil })?.progress
        let criteriaOutcome = CockpitOutcome.evaluate(criteria: run.plan.successCriteria, progress: finalProgress)

        var unmetCriteria: [String] = []
        var missingEvidence: [String] = []
        if let progress = finalProgress {
            let byName = Dictionary(uniqueKeysWithValues: (progress.criteriaResults ?? []).map { ($0.criterion, $0) })
            for criterion in run.plan.successCriteria {
                guard let result = byName[criterion] else {
                    missingEvidence.append("Missing verification evidence for criterion: \(criterion)")
                    continue
                }
                if !result.met {
                    unmetCriteria.append("Unmet criterion: \(criterion)")
                } else if result.evidence.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                    missingEvidence.append("Empty evidence for criterion: \(criterion)")
                }
            }
            for blocker in progress.blockers where !blocker.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                unmetCriteria.append("Open blocker: \(blocker)")
            }
        } else {
            missingEvidence.append("Final verification did not report structured criteriaResults.")
        }

        // Analyze every recorded non-recovery failure and check whether later verification confirmed it resolved.
        var unresolved: [CockpitCompletionVerdict.FailureRecord] = []
        var resolved: [CockpitCompletionVerdict.FailureRecord] = []
        var seenFailedStepIDs = Set<UUID>()
        // A step the supervisor parked for the owner (taken out of the plan, kept in what waits for them) is not a failure of the run:
        // it waits for the owner (cockpit-runs-to-the-end-the-supervisor-decides, REQ-006).
        let planned = Set(run.plan.steps.map(\.id))
        let parked = Set((run.conversation?.waiting ?? []).compactMap { $0.step?.id }.filter { !planned.contains($0) })

        for (resultOffset, entry) in allResults.enumerated() where !entry.passed && entry.recoveryAttempt == nil && entry.interrupted != true {
            guard !parked.contains(entry.stepID), seenFailedStepIDs.insert(entry.stepID).inserted else { continue }
            let stepIndex = run.plan.steps.firstIndex { $0.id == entry.stepID }
            let stepTitle = stepIndex.map { run.plan.steps[$0].title }
                ?? entry.plan.steps.first(where: { $0.id == entry.stepID })?.title
                ?? "Step"
            let stepNumber = stepIndex.map { $0 + 1 }
            let laterResults = Array(allResults.dropFirst(resultOffset + 1))

            if let resolution = resolutionEvidence(for: entry, stepTitle: stepTitle, stepNumber: stepNumber, laterResults: laterResults, run: run, criteriaOutcome: criteriaOutcome) {
                resolved.append(CockpitCompletionVerdict.FailureRecord(
                    stepID: entry.stepID,
                    stepNumber: stepNumber,
                    stepTitle: stepTitle,
                    detail: CockpitText.firstLine(entry.detail),
                    resolutionEvidence: resolution
                ))
            } else {
                unresolved.append(CockpitCompletionVerdict.FailureRecord(
                    stepID: entry.stepID,
                    stepNumber: stepNumber,
                    stepTitle: stepTitle,
                    detail: CockpitText.firstLine(entry.detail),
                    resolutionEvidence: nil
                ))
            }
        }

        // Check mandatory prerequisites in the active plan that never passed (unless replaced by a verified substitution).
        var missingMandatoryChecks: [String] = []
        for (index, step) in run.plan.steps.enumerated() where step.isPrerequisite {
            let status = run.steps.indices.contains(index) ? run.steps[index].status : .waiting
            if status == .failed || status == .interrupted {
                if !unresolved.contains(where: { $0.stepID == step.id }) {
                    unresolved.append(CockpitCompletionVerdict.FailureRecord(
                        stepID: step.id, stepNumber: index + 1, stepTitle: step.title,
                        detail: CockpitText.firstLine(run.steps[index].detail), resolutionEvidence: nil
                    ))
                }
            } else if status == .waiting {
                missingMandatoryChecks.append("Mandatory prerequisite not run: Step \(index + 1) (\(step.title))")
            }
        }

        // Check managed delivery completeness.
        var incompleteDelivery: [String] = []
        if run.plan.feature != nil {
            for line in CockpitManagedRun.deliveryStatus(run) {
                switch line.state {
                case .done, .external: continue
                case .declined(let blocking):
                    let step = run.plan.steps.first { $0.id == line.stepID }
                    let required = step?.doneItem.flatMap { run.plan.feature?.done.mode(of: $0) } == .require
                    if blocking || required {
                        incompleteDelivery.append("Required delivery step declined: \(line.title)")
                    }
                case .blocked(let reason):
                    incompleteDelivery.append("Delivery step blocked (\(line.title)): \(reason)")
                case .running, .pending:
                    incompleteDelivery.append("Delivery step not completed: \(line.title)")
                }
            }
            if let managed = run.managed {
                let latestHead = run.plan.steps.reversed().compactMap { managed.revisions[$0.id.uuidString] }.first
                let blocking = managed.blockingFindings(at: latestHead)
                for finding in blocking {
                    incompleteDelivery.append("Unresolved review finding \(finding.id): \(finding.title)")
                }
            }
        }

        let substitutionCount = run.substitutions?.count ?? 0
        let remainingItems = unresolved.map { "Unresolved failure in \($0.stepNumber.map { "Step \($0): " } ?? "")\($0.stepTitle)\($0.detail.isEmpty ? "" : " — \($0.detail)")" }
            + unmetCriteria
            + missingEvidence
            + missingMandatoryChecks
            + incompleteDelivery

        let status: CockpitCompletionVerdict.Status
        let summary: String
        if !unresolved.isEmpty || criteriaOutcome == .blocked {
            status = .failed
            summary = "Finished with \(unresolved.count) unresolved \(unresolved.count == 1 ? "failure" : "failures")."
        } else if criteriaOutcome == .unverified || !incompleteDelivery.isEmpty || !missingMandatoryChecks.isEmpty || !missingEvidence.isEmpty || !unmetCriteria.isEmpty {
            status = .incomplete
            summary = "Finished incomplete: \(remainingItems.count) required \(remainingItems.count == 1 ? "item remains" : "items remain")."
        } else {
            status = .succeeded
            if !resolved.isEmpty {
                summary = "Success against the stated criteria (\(resolved.count) earlier \(resolved.count == 1 ? "failure" : "failures") recovered and verified)."
            } else {
                summary = "Success against the stated criteria."
            }
        }

        return CockpitCompletionVerdict(
            status: status,
            criteriaOutcome: criteriaOutcome,
            unmetCriteria: unmetCriteria,
            missingEvidence: missingEvidence,
            unresolvedFailures: unresolved,
            resolvedFailures: resolved,
            incompleteDelivery: incompleteDelivery,
            delegatedSubstitutionCount: substitutionCount,
            summary: summary,
            remainingItems: remainingItems
        )
    }

    private static func resolutionEvidence(
        for failed: CockpitRun.StepResult,
        stepTitle: String,
        stepNumber: Int?,
        laterResults: [CockpitRun.StepResult],
        run: CockpitRun,
        criteriaOutcome: CockpitOutcome
    ) -> String? {
        // 1. Same step subsequently passed (e.g., after prerequisite recovery or retry).
        if let passed = laterResults.last(where: { $0.stepID == failed.stepID && $0.passed && $0.recoveryAttempt == nil }) {
            let line = CockpitText.firstLine(passed.detail)
            return line.isEmpty ? "Step passed on re-verification." : "Passed on re-verification: \(line)"
        }

        // 2. Step was replaced by a delegated substitution and every replacement step passed afterwards.
        if let substitution = (run.substitutions ?? []).last(where: { $0.replacedStepIDs.contains(failed.stepID) }),
           !substitution.newStepIDs.isEmpty {
            let allReplacementPassed = substitution.newStepIDs.allSatisfy { newID in
                laterResults.contains { $0.stepID == newID && $0.passed && $0.recoveryAttempt == nil }
            }
            if allReplacementPassed {
                return "Resolved via delegated substitution (\(substitution.reason)); replacement step(s) passed."
            }
        }

        // 3. Same QA scenario passed in a later step.
        if let scenarioID = failed.scenarioID, !scenarioID.isEmpty,
           laterResults.contains(where: { $0.scenarioID == scenarioID && $0.passed && $0.recoveryAttempt == nil }) {
            return "QA scenario \(scenarioID) passed on re-verification."
        }

        // 4. Non-prerequisite failure where independent work continued, then later verification explicitly confirmed resolution (DEC-030).
        if failed.continuedAfterFailure == true, criteriaOutcome == .success {
            let needles = [
                failed.stepID.uuidString.lowercased(),
                stepTitle.lowercased(),
                stepNumber.map { "step \($0)" }
            ].compactMap { $0 }
            let failedBugs = Set((failed.progress?.bugs ?? []).map { $0.lowercased() })

            for later in laterResults where later.passed && later.recoveryAttempt == nil {
                if let resolvedTags = later.progress?.resolvedFailures, !resolvedTags.isEmpty {
                    let matched = resolvedTags.first { tag in
                        let lower = tag.lowercased().trimmingCharacters(in: .whitespacesAndNewlines)
                        return lower == "all"
                            || needles.contains { lower.contains($0) || $0.contains(lower) }
                            || failedBugs.contains { lower.contains($0) }
                    }
                    if let matched {
                        return "Verified resolved in later step: \(matched)"
                    }
                }
                if !failedBugs.isEmpty {
                    let laterFixes = Set((later.progress?.fixes ?? []).map { $0.lowercased() })
                    if failedBugs.isSubset(of: laterFixes) {
                        return "All bugs filed by the failed step (\(failedBugs.sorted().joined(separator: ", "))) were confirmed fixed and criteria verified."
                    }
                }
            }

            // Managed run: if a later `.reverify` or `.final` passed with zero open blocking findings.
            if run.plan.feature != nil,
               let managed = run.managed,
               managed.findings.allSatisfy({ $0.state != .open }),
               laterResults.contains(where: { r in
                   r.passed && r.recoveryAttempt == nil && run.plan.steps.first(where: { $0.id == r.stepID })?.kind == .final
               }) {
                return "Managed re-verification and final verification confirmed all findings resolved."
            }
        }

        return nil
    }

    // MARK: Post-verification planning & owner-approved write revision (REQ-001, DEC-038)

    static func planPostVerification(
        run: CockpitRun,
        finalStep: CockpitStep,
        verdict: CockpitCompletionVerdict,
        failureDetail: String,
        neededInput: String?,
        failureCause: CockpitFailureCause? = nil,
        liveSwitches: CockpitLiveSwitches = CockpitLiveSwitches(),
        attemptsUsed: Int,
        maxAttempts: Int = CockpitStepRecovery.maxAllowedAttempts,
        triedRemedies: [String] = [],
        remainingTimeSeconds: Double? = nil,
        remainingFixCycles: Int? = nil
    ) -> CockpitPostVerificationDecision {
        // 1. Every criterion, mandatory check, and delivery obligation is verified.
        if verdict.status == .succeeded {
            return .verified
        }

        // 2. Hard limits (AC 8).
        if let remaining = remainingTimeSeconds, remaining <= 0 {
            return .pauseForOwner(
                cause: .limitReached,
                neededAction: "The run reached its time limit with \(verdict.remainingItems.count) remaining item(s). Raise the time limit in Plan or review the completed work.",
                externalAuthorization: false
            )
        }
        if let remaining = remainingFixCycles, remaining <= 0 {
            return .pauseForOwner(
                cause: .limitReached,
                neededAction: "The run reached its fix cycle limit with \(verdict.remainingItems.count) remaining item(s). Raise the fix cycle limit in Plan or review the current state.",
                externalAuthorization: false
            )
        }

        let explicitNeed = neededInput?.trimmingCharacters(in: .whitespacesAndNewlines)
        let hasExplicitNeed = (explicitNeed?.isEmpty == false)
        let combinedText = [failureDetail, neededInput ?? ""].joined(separator: "\n")

        // 3. Typed failureCause & authentication / unknown side effects (ACs 3, 4, 8).
        switch failureCause {
        case .authenticationRequired:
            return .pauseForOwner(
                cause: .externalAuthorization,
                neededAction: CockpitRecoveryPlanner.specificAuthenticationRequest(
                    step: finalStep,
                    failureDetail: failureDetail,
                    neededInput: neededInput
                ),
                externalAuthorization: true
            )
        case .unknownSideEffects:
            let need = hasExplicitNeed
                ? explicitNeed!
                : "Inspect the workspace and external state for \(finalStep.title) to confirm what changed, then choose how to continue."
            return .pauseForOwner(
                cause: .reconciliationUnknown,
                neededAction: need,
                externalAuthorization: false
            )
        case .controlBlocked:
            let need = hasExplicitNeed
                ? explicitNeed!
                : "Open the remaining plan to adjust effective controls or revise \(finalStep.title), then retry."
            return .pauseForOwner(
                cause: .controlBlocked,
                neededAction: need,
                externalAuthorization: false
            )
        case .approvalRequired:
            if run.steps.contains(where: { $0.status == .interrupted }) {
                return .pauseForOwner(
                    cause: .reconciliationUnknown,
                    neededAction: "An earlier step was interrupted with unknown side effects. Review the reconciliation evidence before continuing.",
                    externalAuthorization: false
                )
            }
            let criteria = extractActionableRemainingCriteria(from: verdict, excludingStepID: finalStep.id, includeMissingEvidenceFallback: true)
            let proposedAction: String = {
                if hasExplicitNeed {
                    return explicitNeed!
                }
                if !criteria.isEmpty {
                    return "Perform a targeted write/repair step to resolve the remaining criteria (\(criteria.joined(separator: "; "))), then rerun read-only final verification."
                }
                let firstLine = CockpitText.firstLine(failureDetail)
                if !firstLine.isEmpty {
                    return firstLine
                }
                return "Perform the required write/repair action for \(finalStep.title), then rerun read-only final verification."
            }()
            return .requestOwnerWriteApproval(
                proposedAction: proposedAction,
                missingCriteria: criteria,
                reason: "Final verification reported that a new write action requires explicit owner approval before proceeding."
            )
        case .none, .other, .needsInput:
            if CockpitRecoveryPlanner.requiresExternalAuthorization(combinedText) {
                return .pauseForOwner(
                    cause: .externalAuthorization,
                    neededAction: CockpitRecoveryPlanner.specificAuthenticationRequest(
                        step: finalStep,
                        failureDetail: failureDetail,
                        neededInput: neededInput
                    ),
                    externalAuthorization: true
                )
            }
        case .lintFailure, .testFailure, .buildFailure, .ciFailure, .transientFailure, .missingEvidence:
            // Explicitly repairable or evidence-gathering causes must never be misclassified as external auth.
            break
        }

        if run.steps.contains(where: { $0.status == .interrupted }) {
            return .pauseForOwner(
                cause: .reconciliationUnknown,
                neededAction: "An earlier step was interrupted with unknown side effects. Review the reconciliation evidence before continuing.",
                externalAuthorization: false
            )
        }

        // 4. Declined mandatory delivery step (cannot recover without owner approval).
        if verdict.incompleteDelivery.contains(where: { $0.hasPrefix("Required delivery step declined:") }) {
            return .pauseForOwner(
                cause: .needsApproval,
                neededAction: "Approve the declined required delivery step or update the checklist before continuing.",
                externalAuthorization: false
            )
        }

        // 5. Post-verification recovery budget.
        if attemptsUsed >= maxAttempts {
            return .pauseForOwner(
                cause: .limitReached,
                neededAction: "Post-verification recovery reached its attempt limit (\(attemptsUsed) of \(maxAttempts)). Remaining items: \(verdict.remainingItems.joined(separator: "; ")).",
                externalAuthorization: false
            )
        }

        // 6. Normalize tried remedies.
        let normalizedTried = Set(
            triedRemedies
                .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
                .filter { !$0.isEmpty }
        )

        // 7. Gather fresh evidence (strictly read-only, AC 6, DEC-038).
        let priorUnresolvedFailures = verdict.unresolvedFailures.filter { $0.stepID != finalStep.id }
        if (!verdict.missingEvidence.isEmpty || failureCause == .missingEvidence)
            && verdict.unmetCriteria.isEmpty
            && priorUnresolvedFailures.isEmpty
            && verdict.incompleteDelivery.isEmpty
            && failureCause?.isRepairableCodeOrCI != true {
            let missingCriteria = extractMissingEvidenceCriteria(from: verdict, plan: run.plan)
            let criteriaList = missingCriteria.isEmpty
                ? "all stated success criteria"
                : missingCriteria.joined(separator: "; ")
            let assignment = "Gather fresh read-only verification evidence for the missing success criteria without editing any source files, committing, filing bugs, or deploying: \(criteriaList). Inspect the workspace, git history, test/CI logs, and priorResults, then report the concrete evidence in detail so final verification can recheck each criterion."
            if !normalizedTried.contains(assignment.trimmingCharacters(in: .whitespacesAndNewlines)) {
                return .gatherFreshEvidence(
                    assignment: assignment,
                    criteria: missingCriteria,
                    reason: "Final verification left recoverable missing evidence; gathering fresh read-only evidence before rechecking."
                )
            }
        }

        // 8. Invoke an already-authorized repair path (AC 6, DEC-038, DEC-037).
        // 8a. Authorized CI recovery.
        if let ciStep = run.plan.steps.first(where: { $0.verifiesCI && $0.recovery?.isConfigured == true }),
           let ciRecovery = ciStep.recovery,
           run.plan.allowsRepair(by: liveSwitches) {
            let ciGapTexts = [failureDetail] + verdict.unmetCriteria + verdict.missingEvidence + verdict.incompleteDelivery
            let isCIGap = failureCause == .ciFailure
                || failureCause == .lintFailure
                || verdict.unresolvedFailures.contains(where: { $0.stepID == ciStep.id })
                // A typed cause is believed: only an untyped failure is read from its words (a report that the criteria are unmet and
                // that CI and lint pass is not a CI failure).
                || (failureCause == nil || failureCause == .other) && ciGapTexts.contains(where: { referencesCIOrChecks($0, ciStepTitle: ciStep.title) })
            if isCIGap {
                let primary = ciRecovery.trimmedAssignment
                if !normalizedTried.contains(primary) {
                    return .invokeAuthorizedRepair(
                        assignment: primary,
                        sourceStepID: ciStep.id,
                        reason: "Final verification found a recoverable CI gap covered by the run's authorized CI recovery path."
                    )
                }
                let combinedGapDetail = ([failureDetail] + verdict.remainingItems)
                    .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
                    .filter { !$0.isEmpty }
                    .joined(separator: "\n")
                let diagnosis = CockpitRecoveryPlanner.diagnose(
                    step: ciStep,
                    plan: run.plan,
                    failureDetail: combinedGapDetail,
                    neededInput: neededInput,
                    liveSwitches: liveSwitches,
                    attemptsUsed: attemptsUsed,
                    maxAttempts: maxAttempts,
                    triedRemedies: triedRemedies,
                    remainingTimeSeconds: remainingTimeSeconds,
                    remainingFixCycles: remainingFixCycles,
                    failureCause: failureCause
                )
                if case .tryRemedy(let altAssignment, let reason) = diagnosis {
                    let trimmedAlt = altAssignment.trimmingCharacters(in: .whitespacesAndNewlines)
                    if !trimmedAlt.isEmpty && !normalizedTried.contains(trimmedAlt) {
                        return .invokeAuthorizedRepair(
                            assignment: altAssignment,
                            sourceStepID: ciStep.id,
                            reason: reason
                        )
                    }
                }
            }
        }

        // 8b. Other already-authorized step recovery in the approved plan.
        let effective = run.plan.controls.narrowed(by: liveSwitches)
        for failure in verdict.unresolvedFailures {
            guard let matchingStep = run.plan.steps.first(where: { $0.id == failure.stepID }),
                  let recovery = matchingStep.recovery,
                  recovery.isConfigured else {
                continue
            }
            if matchingStep.verifiesCI && !run.plan.allowsRepair(by: liveSwitches) {
                continue
            }
            let recoveryLower = recovery.trimmedAssignment.lowercased()
            if !effective.fileBugs && recoveryLower.contains("markview_create_bug") {
                continue
            }
            if CockpitStepPolicy.isDeploymentDisabled(effective.deployment) && recoveryLower.contains("markview_deployments_run") {
                continue
            }
            if !normalizedTried.contains(recovery.trimmedAssignment) {
                return .invokeAuthorizedRepair(
                    assignment: recovery.trimmedAssignment,
                    sourceStepID: matchingStep.id,
                    reason: "Final verification found unresolved failure in \(matchingStep.title) with an already-authorized recovery path."
                )
            }
        }

        // 9. New write action requires explicit owner approval (AC 7, DEC-038).
        if !verdict.unmetCriteria.isEmpty || !verdict.unresolvedFailures.isEmpty || !verdict.incompleteDelivery.isEmpty {
            let missingCriteria = extractActionableRemainingCriteria(from: verdict, excludingStepID: finalStep.id, includeMissingEvidenceFallback: false)
            if !missingCriteria.isEmpty {
                let proposedAction = "Perform a targeted write/repair step to resolve the remaining criteria (\(missingCriteria.joined(separator: "; "))), then rerun read-only final verification."
                let reason = "Final verification found remaining criteria that require a new write action outside the run's already-authorized recovery paths. Owner approval is required before writing."
                return .requestOwnerWriteApproval(
                    proposedAction: proposedAction,
                    missingCriteria: missingCriteria,
                    reason: reason
                )
            }
        }

        // 10. Fallback actionable pause naming remaining items.
        let remainingSummary = verdict.remainingItems
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty }
            .joined(separator: "; ")
        let neededAction: String = {
            if let explicit = explicitNeed, !explicit.isEmpty {
                if !remainingSummary.isEmpty && !explicit.contains(remainingSummary) {
                    return "\(explicit) Remaining items: \(remainingSummary)."
                }
                return explicit
            }
            if !remainingSummary.isEmpty {
                return "Review the remaining verification items before continuing: \(remainingSummary)."
            }
            return "Review the final verification outcome for \(finalStep.title) before continuing."
        }()
        return .pauseForOwner(
            cause: .prerequisiteFailed,
            neededAction: neededAction,
            externalAuthorization: false
        )
    }

    static func revisedPlanForApprovedWrite(
        plan: CockpitPlan,
        approvedWrite: CockpitPendingWriteApproval,
        finalStepIndex: Int
    ) -> CockpitPlan {
        var copy = plan
        guard copy.steps.indices.contains(finalStepIndex) else { return copy }
        let implementer = plan.steps.first(where: { $0.kind == .work })?.agent ?? plan.steps[finalStepIndex].agent
        let assignment = "Owner-approved write action after final verification.\n\nAction: \(approvedWrite.proposedAction)\nMissing criteria to satisfy:\n"
            + approvedWrite.missingCriteria.map { "- \($0)" }.joined(separator: "\n")
            + "\n\nApply only the approved changes within the run's goal, verify locally, and report evidence so read-only final verification can recheck every criterion."
        let repairStep = CockpitStep(
            title: "Owner-approved repair for missing criteria",
            agent: implementer,
            assignment: assignment,
            completionCondition: "The approved write action is completed with evidence so final verification can recheck the missing criteria.",
            isPrerequisite: true,
            kind: plan.feature != nil ? .fix : nil,
            ownerApprovedWrite: true
        )
        copy.steps.insert(repairStep, at: finalStepIndex)
        copy.normalizeGroups()
        return copy
    }

    private static func extractMissingEvidenceCriteria(
        from verdict: CockpitCompletionVerdict,
        plan: CockpitPlan
    ) -> [String] {
        let prefixes = [
            "Missing verification evidence for criterion: ",
            "Empty evidence for criterion: "
        ]
        var cleaned: [String] = []
        for item in verdict.missingEvidence {
            var value = item
            for prefix in prefixes where value.hasPrefix(prefix) {
                value = String(value.dropFirst(prefix.count))
                break
            }
            let trimmed = value.trimmingCharacters(in: .whitespacesAndNewlines)
            if !trimmed.isEmpty && !cleaned.contains(trimmed) {
                cleaned.append(trimmed)
            }
        }
        if cleaned.isEmpty {
            let fallback = verdict.remainingItems
                .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
                .filter { !$0.isEmpty }
            if !fallback.isEmpty {
                return fallback
            }
            return plan.successCriteria
                .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
                .filter { !$0.isEmpty }
        }
        return cleaned
    }

    private static func extractActionableRemainingCriteria(
        from verdict: CockpitCompletionVerdict,
        excludingStepID: UUID? = nil,
        includeMissingEvidenceFallback: Bool
    ) -> [String] {
        var items: [String] = []
        func appendUnique(_ raw: String) {
            let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
            if !trimmed.isEmpty && !items.contains(trimmed) {
                items.append(trimmed)
            }
        }

        for entry in verdict.unmetCriteria {
            if entry.hasPrefix("Unmet criterion: ") {
                appendUnique(String(entry.dropFirst("Unmet criterion: ".count)))
            } else {
                appendUnique(entry)
            }
        }
        for failure in verdict.unresolvedFailures where failure.stepID != excludingStepID {
            let prefix = failure.stepNumber.map { "Step \($0): " } ?? ""
            let suffix = failure.detail.isEmpty ? "" : " — \(failure.detail)"
            appendUnique("\(prefix)\(failure.stepTitle)\(suffix)")
        }
        for delivery in verdict.incompleteDelivery {
            appendUnique(delivery)
        }
        if items.isEmpty {
            for failure in verdict.unresolvedFailures where failure.stepID == excludingStepID {
                let prefix = failure.stepNumber.map { "Step \($0): " } ?? ""
                let suffix = failure.detail.isEmpty ? "" : " — \(failure.detail)"
                appendUnique("\(prefix)\(failure.stepTitle)\(suffix)")
            }
        }
        if items.isEmpty && includeMissingEvidenceFallback {
            for entry in verdict.missingEvidence {
                var value = entry
                for prefix in ["Missing verification evidence for criterion: ", "Empty evidence for criterion: "] where value.hasPrefix(prefix) {
                    value = String(value.dropFirst(prefix.count))
                    break
                }
                appendUnique(value)
            }
        }
        if items.isEmpty {
            for entry in verdict.remainingItems {
                appendUnique(entry)
            }
        }
        return items
    }

    private static func referencesCIOrChecks(_ text: String, ciStepTitle: String) -> Bool {
        let lower = text.lowercased()
        guard !lower.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return false }
        let words = Set(lower.split(whereSeparator: { !$0.isLetter && !$0.isNumber }).map(String.init))
        let titleLower = ciStepTitle.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        if !titleLower.isEmpty {
            if titleLower.count >= 4 {
                if lower.contains(titleLower) { return true }
            } else if words.contains(titleLower) {
                return true
            }
        }
        let exactWords: Set<String> = [
            "ci", "checks", "lint", "linter", "linting", "swiftlint", "workflow", "workflows", "pipeline", "pipelines"
        ]
        if !words.isDisjoint(with: exactWords) {
            return true
        }
        let phrases = [
            "continuous integration",
            "github actions",
            "status check",
            "pull request check",
            "pr check",
            "ci check",
            "architecture-lint",
            "build check",
            "failing check",
            "failed check",
            "check failed"
        ]
        return phrases.contains { lower.contains($0) }
    }
}
