import Foundation

// MARK: - Recovery, post-verification, and interruption continuation

extension CockpitSession {
    // MARK: Post-verification and step recovery

    /// Evaluates the final verification step against the authoritative completion verifier before acknowledging it to Temporal,
    /// routing missing evidence, authorized repair paths, or owner write approvals cleanly (DEC-038, REQ-001).
    func handleFinalVerificationOutcome(_ reply: inout CockpitHostReply, task: CockpitHostTask, reviewed: ReviewedExecution, stepID: UUID) async {
        guard let stepIndex = reviewed.plan.steps.firstIndex(where: { $0.id == stepID }),
              let runRecord = execution?.record else { return }
        let step = reviewed.plan.steps[stepIndex]
        let preview = runRecord.previewingStepResult(
            stepID: stepID,
            passed: reply.result.passed,
            detail: reply.result.detail,
            build: reply.result.build,
            scenarioID: reply.result.scenarioID,
            qaRunID: reply.result.qaRunID,
            progress: reply.result.progress,
            neededInput: reply.result.neededInput,
            recoveryAttempt: nil,
            failureCause: reply.result.failureCause
        )
        let verdict = CockpitCompletionVerifier.evaluate(preview)
        if verdict.status == .succeeded && reply.result.passed {
            execution?.setPendingWriteApproval(nil)
            return
        }
        applyPostVerificationDecision(
            &reply,
            preview: preview,
            finalStep: step,
            stepIndex: stepIndex,
            verdict: verdict,
            task: task,
            reviewed: reviewed,
            attemptsUsed: execution?.record?.recoveryAttempts ?? 0
        )
    }

    private func applyPostVerificationDecision(
        _ reply: inout CockpitHostReply,
        preview: CockpitRun,
        finalStep: CockpitStep,
        stepIndex: Int,
        verdict: CockpitCompletionVerdict,
        task: CockpitHostTask,
        reviewed: ReviewedExecution,
        attemptsUsed: Int
    ) {
        let liveCuts = execution?.liveCuts ?? CockpitLiveSwitches()
        let tried = execution?.triedRemedies(forStep: task.step.id) ?? []
        let decision = CockpitCompletionVerifier.planPostVerification(
            run: preview,
            finalStep: finalStep,
            verdict: verdict,
            failureDetail: reply.result.detail,
            neededInput: reply.result.neededInput,
            failureCause: reply.result.failureCause,
            liveSwitches: liveCuts,
            attemptsUsed: attemptsUsed,
            maxAttempts: CockpitStepRecovery.maxAllowedAttempts,
            triedRemedies: tried,
            remainingTimeSeconds: execution?.remainingTimeSeconds(),
            remainingFixCycles: execution?.remainingFixCycles()
        )
        let passedCount = preview.steps.prefix(stepIndex).filter { $0.status == .passed }.count
        let isManaged = reviewed.plan.feature != nil
        let originallyPassed = reply.result.passed

        func appendVerifierSummary(_ summaryText: String) {
            var lines: [String] = []
            let trimmedSummary = summaryText.trimmingCharacters(in: .whitespacesAndNewlines)
            if !trimmedSummary.isEmpty && !reply.result.detail.contains(trimmedSummary) {
                lines.append(trimmedSummary)
            }
            let remaining = verdict.remainingItems
                .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
                .filter { !$0.isEmpty && !reply.result.detail.contains($0) }
            if !remaining.isEmpty {
                lines.append("Remaining items:\n" + remaining.map { "- \($0)" }.joined(separator: "\n"))
            }
            guard !lines.isEmpty else { return }
            let separator = reply.result.detail.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? "" : "\n\n"
            reply.result.detail += separator + lines.joined(separator: "\n")
        }

        switch decision {
        case .verified:
            return

        case .gatherFreshEvidence(let assignment, _, let reason):
            reply.result.passed = false
            reply.result.nextRecoveryAssignment = assignment
            reply.result.nextRecoveryReadOnly = true
            reply.result.pauseForOwner = nil
            appendVerifierSummary(reason)

        case .invokeAuthorizedRepair(let assignment, _, let reason):
            reply.result.passed = false
            reply.result.nextRecoveryAssignment = assignment
            reply.result.nextRecoveryReadOnly = false
            reply.result.pauseForOwner = nil
            appendVerifierSummary(reason)

        case .requestOwnerWriteApproval(let proposedAction, let missingCriteria, let reason):
            reply.result.passed = false
            reply.result.nextRecoveryAssignment = nil
            reply.result.nextRecoveryReadOnly = nil
            reply.result.pauseForOwner = true
            reply.result.neededInput = proposedAction
            appendVerifierSummary(reason)
            let request = CockpitPendingWriteApproval(
                stepID: finalStep.id,
                missingCriteria: missingCriteria,
                proposedAction: proposedAction,
                reason: reason
            )
            execution?.setPendingWriteApproval(request)
            let handoff = CockpitPauseHandoff.makeForPendingWrite(
                stepID: finalStep.id,
                stepNumber: stepIndex + 1,
                stepTitle: finalStep.title,
                missingCriteria: missingCriteria,
                proposedAction: proposedAction,
                reason: reason,
                triedActions: [],
                preservedPassedSteps: passedCount
            )
            execution?.setPauseHandoff(handoff)

        case .pauseForOwner(let cause, let neededAction, let externalAuth):
            reply.result.passed = false
            reply.result.nextRecoveryAssignment = nil
            reply.result.nextRecoveryReadOnly = nil
            reply.result.pauseForOwner = true
            if reply.result.neededInput?.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ?? true {
                reply.result.neededInput = neededAction
            }
            if originallyPassed {
                appendVerifierSummary(verdict.summary)
            }
            let recommended: [CockpitPauseHandoff.ActionKind]
            switch cause {
            case .externalAuthorization:
                recommended = isManaged ? [.retryStep, .continueFromEvidence, .openPlanForReview] : [.supplyInputAndRetry, .retryStep, .openPlanForReview]
            case .controlBlocked, .planChangeNeeded, .limitReached:
                recommended = [.openPlanForReview, .retryStep, .endRun]
            case .needsApproval:
                recommended = isManaged ? [.approveStep, .openPlanForReview, .endRun] : [.openPlanForReview, .retryStep, .endRun]
            case .reconciliationUnknown:
                recommended = isManaged ? [.continueFromEvidence, .openPlanForReview, .endRun] : [.retryStep, .openPlanForReview, .endRun]
            case .needsInput:
                recommended = isManaged ? [.supplyInputAndRetry, .retryStep, .continueFromEvidence] : [.supplyInputAndRetry, .retryStep, .openPlanForReview]
            default:
                recommended = isManaged ? [.retryStep, .continueFromEvidence, .openPlanForReview] : [.retryStep, .openPlanForReview]
            }
            let summary: String = {
                if !originallyPassed {
                    let first = CockpitText.firstLine(reply.result.detail)
                    if !first.isEmpty { return first }
                }
                if !verdict.summary.isEmpty { return verdict.summary }
                return "\(finalStep.title) could not verify completion."
            }()
            let handoff = CockpitPauseHandoff(
                stepID: finalStep.id,
                stepNumber: stepIndex + 1,
                stepTitle: finalStep.title,
                cause: cause,
                causeSummary: summary,
                triedActions: [],
                neededAction: neededAction,
                externalAuthorizationRequired: externalAuth,
                recommendedActions: recommended,
                preservedPassedSteps: passedCount
            )
            execution?.setPauseHandoff(handoff)
        }
    }

    /// Diagnoses a pausing step failure or failed recovery attempt to choose an alternate authorized remedy,
    /// apply a validated delegated substitution, or persist an actionable pause handoff (REQ-002, REQ-003).
    func handleStepFailure(_ reply: inout CockpitHostReply, task: CockpitHostTask, reviewed: ReviewedExecution, stepID: UUID) async {
        guard let stepIndex = reviewed.plan.steps.firstIndex(where: { $0.id == stepID }) else { return }
        let step = reviewed.plan.steps[stepIndex]
        if stepIndex == reviewed.plan.steps.count - 1 && task.recoveryAttempt != nil {
            if let runRecord = execution?.record {
                let preview = runRecord.previewingStepResult(
                    stepID: stepID,
                    passed: reply.result.passed,
                    detail: reply.result.detail,
                    build: reply.result.build,
                    scenarioID: reply.result.scenarioID,
                    qaRunID: reply.result.qaRunID,
                    progress: reply.result.progress,
                    neededInput: reply.result.neededInput,
                    recoveryAttempt: task.recoveryAttempt,
                    failureCause: reply.result.failureCause
                )
                let verdict = CockpitCompletionVerifier.evaluate(preview)
                applyPostVerificationDecision(
                    &reply,
                    preview: preview,
                    finalStep: step,
                    stepIndex: stepIndex,
                    verdict: verdict,
                    task: task,
                    reviewed: reviewed,
                    attemptsUsed: task.recoveryAttempt ?? 0
                )
            }
            return
        }
        guard step.isPrerequisite || task.recoveryAttempt != nil else { return }

        let tried = execution?.triedRemedies(forStep: task.step.id) ?? []
        let priorFailureDetails = (execution?.record?.allResults ?? [])
            .filter { $0.stepID == stepID && !$0.passed }
            .map(\.detail)
        let attemptsUsed = task.recoveryAttempt ?? (execution?.record?.recoveryAttempts ?? 0)
        let maxAttempts = step.recovery?.boundedAttempts ?? CockpitStepRecovery.maxAllowedAttempts
        let liveCuts = execution?.liveCuts ?? CockpitLiveSwitches()
        let currentApproval = execution?.record?.approval
        let fullAccessArgs = Dictionary(uniqueKeysWithValues: CLITool.allCases.map { ($0.displayName, $0.fullAccessArgs) })

        let decision = CockpitRecoveryPlanner.diagnose(
            step: step,
            plan: reviewed.plan,
            failureDetail: reply.result.detail,
            neededInput: reply.result.neededInput,
            liveSwitches: liveCuts,
            attemptsUsed: attemptsUsed,
            maxAttempts: maxAttempts,
            triedRemedies: tried,
            remainingTimeSeconds: execution?.remainingTimeSeconds(),
            remainingFixCycles: execution?.remainingFixCycles(),
            availableAgents: agents.map(\.name),
            agentFullAccessArgs: fullAccessArgs,
            delegatedSubstitutions: currentApproval?.delegatedSubstitutions ?? false,
            usedSubstitutions: execution?.record?.substitutions?.count ?? 0,
            substitutionLimit: currentApproval?.substitutionLimit ?? CockpitSubstitutionDelegation.defaultLimit,
            failureCause: reply.result.failureCause,
            priorFailureDetails: priorFailureDetails
        )

        let passedCount = execution?.record?.steps.filter { $0.status == .passed }.count ?? 0
        let isManaged = reviewed.plan.feature != nil

        switch decision {
        case .tryRemedy(let assignment, _):
            // Let a configured primary recovery run on attempt 1 when it hasn't been tried yet;
            // otherwise direct Temporal to try the alternate evidence-supported remedy.
            if task.recoveryAttempt == nil,
               let primary = step.recovery?.trimmedAssignment, !primary.isEmpty,
               !tried.contains(primary) {
                reply.result.nextRecoveryAssignment = primary
                reply.result.pauseForOwner = nil
                return
            }
            reply.result.nextRecoveryAssignment = assignment
            reply.result.pauseForOwner = nil

        case .proposeSubstitution(let reason):
            guard let execution, let runRecord = execution.record, let approval = runRecord.approval else {
                reply.result.pauseForOwner = true
                reply.result.nextRecoveryAssignment = nil
                return
            }
            let evidenceText: String = {
                let first = CockpitText.firstLine(reply.result.detail)
                return first.isEmpty ? "Step \(stepIndex + 1) (\(step.title)) failed." : first
            }()
            let altAgent = agents.first { $0.name != step.agent && !$0.permissions.isEmpty }
            if let altAgent {
                let candidate = CockpitRecoveryPlanner.substituteAgent(in: reviewed.plan, stepIndex: stepIndex, newAgent: altAgent.name)
                let env = await probeFeasibilityEnvironment(for: candidate)
                let validation = CockpitSubstitutionValidator.validate(
                    candidate: candidate,
                    replacing: reviewed.plan,
                    approval: approval,
                    liveSwitches: liveCuts,
                    usedSubstitutions: runRecord.substitutions?.count ?? 0,
                    fromStepIndex: stepIndex,
                    reason: reason,
                    evidence: evidenceText,
                    environment: env
                )
                switch validation {
                case .success(let newApproval):
                    do {
                        let newFingerprint = try CockpitTemporalPlan(candidate).fingerprint
                        let subRecord = CockpitSubstitutionRecord(
                            at: Date(),
                            replacedStepIDs: [step.id],
                            replacedStepTitles: [step.title],
                            newStepIDs: [candidate.steps[stepIndex].id],
                            newStepTitles: [candidate.steps[stepIndex].title],
                            reason: reason,
                            evidence: evidenceText,
                            fromStepIndex: stepIndex,
                            priorFingerprint: task.planFingerprint,
                            newFingerprint: newFingerprint
                        )
                        reviewedExecutions[newFingerprint] = ReviewedExecution(plan: candidate, productionConfirmed: newApproval.productionConfirmed)
                        try await execution.applyDelegatedSubstitution(
                            subRecord,
                            plan: candidate,
                            approval: newApproval,
                            step: stepIndex,
                            explanation: "Applied delegated substitution from step \(stepIndex + 1): \(reason)"
                        )
                        return
                    } catch {
                        reply.result.pauseForOwner = true
                        reply.result.nextRecoveryAssignment = nil
                        let handoff = CockpitPauseHandoff(
                            stepID: stepID,
                            stepNumber: stepIndex + 1,
                            stepTitle: step.title,
                            cause: .planChangeNeeded,
                            causeSummary: "Delegated substitution could not be applied: \(error.localizedDescription)",
                            triedActions: [],
                            neededAction: "Open the remaining plan to review and approve a replacement step, then continue.",
                            externalAuthorizationRequired: false,
                            recommendedActions: [.openPlanForReview, .retryStep, .endRun],
                            preservedPassedSteps: passedCount
                        )
                        execution.setPauseHandoff(handoff)
                        return
                    }
                case .failure(let rejection):
                    reply.result.pauseForOwner = true
                    reply.result.nextRecoveryAssignment = nil
                    let handoff = CockpitPauseHandoff(
                        stepID: stepID,
                        stepNumber: stepIndex + 1,
                        stepTitle: step.title,
                        cause: .planChangeNeeded,
                        causeSummary: "Owner approval required: \(rejection.localizedDescription)",
                        triedActions: [],
                        neededAction: "Open the remaining plan to review and approve the proposed change.",
                        externalAuthorizationRequired: false,
                        recommendedActions: [.openPlanForReview, .retryStep, .endRun],
                        preservedPassedSteps: passedCount
                    )
                    execution.setPauseHandoff(handoff)
                    return
                }
            }
            reply.result.pauseForOwner = true
            reply.result.nextRecoveryAssignment = nil
            let handoff = CockpitPauseHandoff(
                stepID: stepID,
                stepNumber: stepIndex + 1,
                stepTitle: step.title,
                cause: .planChangeNeeded,
                causeSummary: "Owner approval required: \(reason)",
                triedActions: [],
                neededAction: "Open the remaining plan to revise or replace \(step.title), then continue.",
                externalAuthorizationRequired: false,
                recommendedActions: [.openPlanForReview, .retryStep, .endRun],
                preservedPassedSteps: passedCount
            )
            execution.setPauseHandoff(handoff)

        case .pauseForOwner(let cause, let neededAction, let externalAuth):
            reply.result.pauseForOwner = true
            reply.result.nextRecoveryAssignment = nil
            reply.result.nextRecoveryReadOnly = nil
            if reply.result.neededInput?.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ?? true {
                reply.result.neededInput = neededAction
            }
            let recommended: [CockpitPauseHandoff.ActionKind]
            switch cause {
            case .externalAuthorization:
                recommended = isManaged ? [.retryStep, .continueFromEvidence, .openPlanForReview] : [.supplyInputAndRetry, .retryStep, .openPlanForReview]
            case .controlBlocked, .planChangeNeeded, .limitReached:
                recommended = [.openPlanForReview, .retryStep, .endRun]
            case .needsInput:
                recommended = isManaged ? [.supplyInputAndRetry, .retryStep, .continueFromEvidence] : [.supplyInputAndRetry, .retryStep, .openPlanForReview]
            default:
                recommended = isManaged ? [.retryStep, .continueFromEvidence, .openPlanForReview] : [.retryStep, .openPlanForReview]
            }
            let summary = CockpitText.firstLine(reply.result.detail)
            let handoff = CockpitPauseHandoff(
                stepID: stepID,
                stepNumber: stepIndex + 1,
                stepTitle: step.title,
                cause: cause,
                causeSummary: summary.isEmpty ? "\(step.title) could not proceed." : summary,
                triedActions: [],
                neededAction: neededAction,
                externalAuthorizationRequired: externalAuth,
                recommendedActions: recommended,
                preservedPassedSteps: passedCount
            )
            execution?.setPauseHandoff(handoff)
        }
    }

    // MARK: Interruption reconciliation

    /// Reconciles an unexpected interruption while MarkView remains open (DEC-032, REQ-004 AC #3–#8).
    func reconcileInterruptedRun(_ run: CockpitRun) async {
        guard !closingProject,
              run.interruptedByAppClose != true,
              reconcilingRunID != run.id else { return }
        reconcilingRunID = run.id
        defer { reconcilingRunID = nil }

        guard let stepIndex = run.currentMembers.first(where: { run.steps[$0].status == .interrupted }) ?? run.currentIndex,
              run.plan.steps.indices.contains(stepIndex) else { return }
        let step = run.plan.steps[stepIndex]
        let stepIDString = step.id.uuidString

        let activeExec = (self.execution?.runID == run.id) ? self.execution : nil
        let beforeSnapshot = activeExec?.preStepSnapshot(forStep: stepIDString)
        let preStepDelivery = activeExec?.preStepDelivery(forStep: stepIDString)
        let hadSideEffects = activeExec?.hadSideEffects(forStep: stepIDString) ?? false
        let remainingTime = activeExec?.remainingTimeSeconds()
        let remainingCycles = activeExec?.remainingFixCycles()

        let recordedDelegates = run.managed?.delegates ?? []
        let aliveDelegates = await Task.detached { CockpitDelegateWatch.alive(recordedDelegates) }.value
        guard !closingProject, !Task.isCancelled else { return }

        let checkoutRoot: URL
        let delivery: CockpitDeliveryEvidence?
        if let feature = run.plan.feature {
            let worktreePath = run.managed?.worktreePath ?? feature.worktreePath
            let probed = await CockpitDeliveryProbe.probe(root: root, branch: feature.branch, worktreePath: worktreePath, targetEnvironment: run.plan.controls.deployment)
            delivery = probed
            checkoutRoot = probed.checkoutPath.map { URL(fileURLWithPath: $0).standardizedFileURL } ?? root
        } else {
            delivery = nil
            checkoutRoot = root
        }
        guard !closingProject, !Task.isCancelled else { return }

        let afterSnapshot = await CockpitAgentAttempt.snapshot(of: checkoutRoot)
        guard !closingProject, !Task.isCancelled else { return }

        let outcome = CockpitReconciliation.reconcile(
            step: step,
            stepIndex: stepIndex,
            run: run,
            beforeSnapshot: beforeSnapshot,
            afterSnapshot: afterSnapshot,
            delivery: delivery,
            preStepDelivery: preStepDelivery,
            aliveDelegates: aliveDelegates,
            hadSideEffectToolCalls: hadSideEffects
        )
        let decision = CockpitReconciliation.decide(
            outcome: outcome,
            run: run,
            stepIndex: stepIndex,
            appClosed: false,
            approval: run.approval,
            remainingTimeSeconds: remainingTime,
            remainingFixCycles: remainingCycles,
            reconciliationRetriesUsed: run.reconciliationRetriesUsed ?? 0
        )

        switch decision {
        case .autoContinueCompleted(let nextIndex, let evidence, let build):
            if let activeExec, activeExec.isActive {
                try? await activeExec.control("stop")
                for _ in 0..<100 where activeExec.isActive { try? await Task.sleep(nanoseconds: 100_000_000) }
                if activeExec.isActive { activeExec.shutdown(appClosing: false) }
            }
            guard !closingProject, !Task.isCancelled else { return }
            let root = self.root
            var latest = (try? await Task.detached { try CockpitRunStore.load(run.id, root: root) }.value) ?? run
            guard latest.interruptedByAppClose != true, let approval = latest.approval, approval.permits(latest.plan) else { return }
            if let delivery {
                latest.updateManaged({ CockpitManagedRun.applyObservedDelivery(delivery, to: &$0) }, event: Self.observedDeliverySummary(delivery))
            }
            let continuation = CockpitContinuationPlan.make(run: latest, delivery: delivery)
            let explanation = "Reconciled interrupted step \(stepIndex + 1) (\(step.title)) as completed: \(evidence). \(continuation.explanation)"
            if nextIndex >= latest.plan.steps.count {
                if latest.creditVerifiedInterruptedStep(stepID: step.id, evidence: evidence, build: build, nextIndex: nextIndex, explanation: explanation) {
                    let finished = latest
                    try? await Task.detached { try CockpitRunStore.save(finished, root: root) }.value
                    self.execution = nil
                    CockpitAdmission.release(root: self.root, owner: self)
                    self.screen = .saved(finished.id)
                    self.loadRuns()
                }
                return
            }
            self.evidenceNote = continuation.preservedSteps + continuation.invalidatedSteps
            self.launch(
                plan: latest.plan,
                approval: approval,
                index: nextIndex,
                recovering: latest,
                productionConfirmed: approval.productionConfirmed,
                recoveryMode: .verifiedCompleted(stepID: step.id, evidence: evidence, build: build, explanation: explanation)
            )

        case .autoContinueRetry(let retryIndex, let evidence):
            if let activeExec, activeExec.isActive {
                try? await activeExec.control("stop")
                for _ in 0..<100 where activeExec.isActive { try? await Task.sleep(nanoseconds: 100_000_000) }
                if activeExec.isActive { activeExec.shutdown(appClosing: false) }
            }
            guard !closingProject, !Task.isCancelled else { return }
            let root = self.root
            var latest = (try? await Task.detached { try CockpitRunStore.load(run.id, root: root) }.value) ?? run
            guard latest.interruptedByAppClose != true, let approval = latest.approval, approval.permits(latest.plan),
                  latest.plan.steps.indices.contains(retryIndex) else { return }
            if let delivery {
                latest.updateManaged({ CockpitManagedRun.applyObservedDelivery(delivery, to: &$0) }, event: Self.observedDeliverySummary(delivery))
            }
            let continuation = CockpitContinuationPlan.make(run: latest, delivery: delivery)
            let explanation = "Verified no side effects from interruption (\(evidence)); retrying step \(retryIndex + 1) (\(step.title)). \(continuation.explanation)"
            self.evidenceNote = continuation.preservedSteps + continuation.invalidatedSteps
            self.launch(
                plan: latest.plan,
                approval: approval,
                index: retryIndex,
                recovering: latest,
                productionConfirmed: approval.productionConfirmed,
                recoveryMode: .verifiedCleanRetry(evidence: evidence, explanation: explanation)
            )

        case .requireOwnerDecision(let reason, let outcome):
            let isManaged = run.plan.feature != nil
            let underlying = run.waitingReason.trimmingCharacters(in: .whitespacesAndNewlines)
            let hasSpecificUnderlying = !underlying.isEmpty
                && underlying != CockpitRun.genericInterruptionReason
                && !reason.localizedCaseInsensitiveContains(underlying)
            let summary = hasSpecificUnderlying ? "\(underlying) (\(reason))" : reason
            let handoff = CockpitPauseHandoff(
                stepID: step.id,
                stepNumber: stepIndex + 1,
                stepTitle: step.title,
                cause: .reconciliationUnknown,
                causeSummary: summary,
                triedActions: [outcome.summary],
                neededAction: isManaged
                    ? "Inspect the reconciliation evidence and choose whether to continue from evidence or adjust the remaining plan."
                    : "Retry step \(stepIndex + 1), skip to the next step, edit the remaining plan, or end this run.",
                externalAuthorizationRequired: false,
                recommendedActions: isManaged ? [.continueFromEvidence, .openPlanForReview, .endRun] : [.retryStep, .openPlanForReview, .endRun],
                preservedPassedSteps: run.steps.filter { $0.status == .passed }.count
            )
            if let activeExec {
                activeExec.setPauseHandoff(handoff)
            } else {
                let root = self.root
                let runID = run.id
                try? await Task.detached {
                    var saved = try CockpitRunStore.load(runID, root: root)
                    saved.setPauseHandoff(handoff)
                    try CockpitRunStore.save(saved, root: root)
                }.value
                self.loadRuns()
            }
        }
    }

    // MARK: Post-verification owner write approval

    /// Approves a newly discovered write action requested after final verification and resumes the same run
    /// with its history and completed steps preserved (DEC-038, REQ-001).
    func approvePendingWriteAndResume(_ run: CockpitRun) {
        guard let pending = run.pendingWriteApproval, pending.approved == nil,
              !revisingExecution, !startingExecution else { return }
        let finalIndex = run.plan.steps.firstIndex(where: { $0.id == pending.stepID }) ?? (run.plan.steps.count - 1)
        guard run.plan.steps.indices.contains(finalIndex) else { return }
        let revised = CockpitCompletionVerifier.revisedPlanForApprovedWrite(
            plan: run.plan,
            approvedWrite: pending,
            finalStepIndex: finalIndex
        )
        let prodConfirmed = run.approval?.productionConfirmed ?? false
        guard let approval = CockpitApproval(
            plan: revised,
            productionConfirmed: prodConfirmed,
            delegatedSubstitutions: run.approval?.delegatedSubstitutions ?? false,
            substitutionLimit: run.approval?.substitutionLimit ?? CockpitSubstitutionDelegation.defaultLimit,
            startingStep: finalIndex,
            blockersConfirmed: run.approval?.blockersConfirmed ?? false,
            disclosedBlockers: run.approval?.disclosedBlockers ?? []
        ) else {
            error = "The approved write step could not be added to this plan."
            return
        }
        if let execution = self.execution, execution.runID == run.id, execution.isActive, execution.state?.status == "paused" {
            guard let fingerprint = try? CockpitTemporalPlan(revised).fingerprint else { return }
            reviewedExecutions[fingerprint] = ReviewedExecution(plan: revised, productionConfirmed: prodConfirmed)
            pendingPlan = revised
            revisingExecution = true
            error = nil
            tasks.store(Task { [weak self] in
                do {
                    await execution.decidePendingWriteApproval(approved: true)
                    try await execution.replan(revised, approval: approval, step: finalIndex)
                    self?.screen = .live
                } catch {
                    self?.error = error.localizedDescription
                    if execution.record?.pendingRevision == nil { self?.pendingPlan = nil }
                }
                self?.revisingExecution = false
            }, for: "approve-write-resume")
        } else {
            error = nil
            startBlocker = nil
            let root = self.root
            let runID = run.id
            let proposedAction = pending.proposedAction
            tasks.store(Task { [weak self] in
                guard let self else { return }
                await self.stopActiveExecutionIfMatching(runID)
                guard !self.closingProject, !Task.isCancelled else { return }
                let latest = (try? await Task.detached { try CockpitRunStore.load(runID, root: root) }.value) ?? run
                guard latest.pendingWriteApproval?.approved == nil else { return }
                self.launch(
                    plan: revised,
                    approval: approval,
                    index: finalIndex,
                    recovering: latest,
                    productionConfirmed: prodConfirmed,
                    recoveryMode: .approvedWrite(actionSummary: proposedAction)
                )
            }, for: "approve-write-resume")
        }
    }

    /// Declines a proposed post-verification write action and keeps the run paused so the owner can revise the plan or end it (DEC-038).
    func declinePendingWrite(_ run: CockpitRun) {
        guard let pending = run.pendingWriteApproval, pending.approved == nil else { return }
        error = nil
        let proposedSummary = CockpitText.firstLine(pending.proposedAction)
        let declinedNotice = proposedSummary.isEmpty
            ? "You declined the proposed write action. Open the plan to revise the remaining steps or end this run."
            : "You declined the proposed write action (\(proposedSummary)). Open the plan to revise the remaining steps or end this run."
        if let execution = self.execution, execution.runID == run.id, execution.isActive {
            tasks.store(Task { [weak self] in
                await execution.decidePendingWriteApproval(approved: false)
                guard self != nil else { return }
                let updated = execution.record ?? run
                var handoff = updated.pauseHandoff ?? CockpitPauseHandoff.make(for: updated)
                handoff.recommendedActions = handoff.recommendedActions.filter { $0 != .approveWriteAction }
                if handoff.recommendedActions.isEmpty {
                    handoff.recommendedActions = [.openPlanForReview, .endRun]
                }
                handoff.neededAction = declinedNotice
                execution.setPauseHandoff(handoff)
            }, for: "decline-write")
        } else {
            let root = self.root
            let runID = run.id
            tasks.store(Task { [weak self] in
                do {
                    try await Task.detached {
                        var saved = try CockpitRunStore.load(runID, root: root)
                        saved.decidePendingWriteApproval(approved: false)
                        saved.setPauseHandoff(nil)
                        var handoff = CockpitPauseHandoff.make(for: saved)
                        handoff.recommendedActions = [.openPlanForReview, .endRun]
                        handoff.neededAction = declinedNotice
                        saved.setPauseHandoff(handoff)
                        try CockpitRunStore.save(saved, root: root)
                    }.value
                } catch {
                    self?.error = "The run could not be updated: \(error.localizedDescription)"
                }
                self?.loadRuns()
            }, for: "decline-write")
        }
    }

    // MARK: Interrupted-run continuation

    /// Stops an active execution matching `runID`, waiting briefly for its worker to exit before forcing local shutdown.
    private func stopActiveExecutionIfMatching(_ runID: UUID) async {
        guard let activeExec = self.execution, activeExec.runID == runID, activeExec.isActive else { return }
        try? await activeExec.control("stop")
        for _ in 0..<100 where activeExec.isActive {
            try? await Task.sleep(nanoseconds: 100_000_000)
        }
        if activeExec.isActive {
            activeExec.shutdown(appClosing: false)
        }
        CockpitAdmission.release(root: self.root, owner: self)
    }

    /// Stops an interrupted run's waiting worker (if still active) and immediately relaunches from the interrupted step
    /// or the next step after it, preserving previously passed steps. A stopped run goes on from the step its stop interrupted (BUG-143).
    func retryInterruptedStep(_ run: CockpitRun, skipToNext: Bool = false) {
        guard run.plan.feature == nil, !startingExecution else { return }
        let interrupted = run.currentMembers.first(where: { run.steps[$0].status == .interrupted })
        guard run.isUnfinished || interrupted != nil, let interruptedIndex = interrupted ?? run.currentIndex,
              run.plan.steps.indices.contains(interruptedIndex) else { return }
        let group = run.plan.group(containing: interruptedIndex)
        let targetIndex = skipToNext ? group.upperBound : group.lowerBound
        guard run.plan.steps.indices.contains(targetIndex) else {
            error = "There is no remaining step after step \(interruptedIndex + 1). End the run or edit the plan."
            return
        }
        error = nil
        startBlocker = nil
        let root = root
        tasks.store(Task { [weak self] in
            guard let self else { return }
            await self.stopActiveExecutionIfMatching(run.id)
            guard !self.closingProject, !Task.isCancelled else { return }
            let latest = (try? await Task.detached { try CockpitRunStore.load(run.id, root: root) }.value) ?? run
            let productionConfirmed = latest.approval?.productionConfirmed ?? false
            guard let approval = latest.approval ?? CockpitApproval(plan: latest.plan, productionConfirmed: productionConfirmed),
                  approval.permits(latest.plan) else {
                self.error = "This plan needs to be reviewed before continuing. Opening the plan editor."
                self.prepareRecovery(latest)
                return
            }
            if !skipToNext,
               latest.plan.steps.indices.contains(targetIndex),
               let scenarioID = latest.plan.steps[targetIndex].qaScenarioID,
               !scenarioID.isEmpty,
               let preflightProblem = await CockpitQAAttempt.preflightCheck(
                root: root,
                plan: latest.plan,
                scenarioID: scenarioID,
                productionConfirmed: approval.productionConfirmed
               ) {
                self.error = preflightProblem
                self.prepareRecovery(latest)
                return
            }
            self.launch(plan: latest.plan, approval: approval, index: targetIndex, recovering: latest,
                        productionConfirmed: approval.productionConfirmed)
        }, for: "retry-interrupted:" + run.id.uuidString)
    }

    /// Stops an interrupted run's waiting worker (if active) and opens the Plan screen directly in recovery mode
    /// so the owner can edit steps and approve continuation without manually hunting for Stop first.
    func stopAndPrepareRecovery(_ run: CockpitRun, usePending: Bool = false) {
        guard run.plan.feature == nil else { openPlanForRun(run); return }
        error = nil
        startBlocker = nil
        let root = root
        tasks.store(Task { [weak self] in
            guard let self else { return }
            await self.stopActiveExecutionIfMatching(run.id)
            guard !self.closingProject, !Task.isCancelled else { return }
            let latest = (try? await Task.detached { try CockpitRunStore.load(run.id, root: root) }.value) ?? run
            self.loadRuns()
            self.prepareRecovery(latest, usePending: usePending)
        }, for: "stop-prepare-recovery:" + run.id.uuidString)
    }

    /// Stops an active live run (if still alive, e.g. waiting in `interrupted`) and ends it cleanly.
    func stopAndEndRun(_ run: CockpitRun) {
        guard run.isUnfinished else { return }
        error = nil
        startBlocker = nil
        let root = root
        tasks.store(Task { [weak self] in
            guard let self else { return }
            await self.stopActiveExecutionIfMatching(run.id)
            guard !self.closingProject, !Task.isCancelled else { return }
            do {
                try await Task.detached {
                    var saved = try CockpitRunStore.load(run.id, root: root)
                    saved.end()
                    try CockpitRunStore.save(saved, root: root)
                }.value
                self.startBlocker = nil
                self.execution = nil
                self.screen = .saved(run.id)
            } catch {
                self.error = "The run could not be ended: \(error.localizedDescription)"
            }
            self.loadRuns()
        }, for: "stop-end-run:" + run.id.uuidString)
    }

    /// Stops the live interrupted execution and immediately continues it using the newly reviewed plan and chosen starting step.
    func continueInterruptedFromPlan(at index: Int, reviewed: CockpitPlan, productionConfirmed: Bool,
                                     delegatedSubstitutions: Bool = false, blockersConfirmed: Bool = false) {
        guard !startingExecution,
              let liveRun = execution?.record,
              execution?.state?.status == "interrupted",
              liveRun.plan.feature == nil,
              (try? preparedPlan(startingAt: index)) == reviewed,
              reviewed.steps.indices.contains(index) else { return }
        let matching = matchingFeasibility(for: reviewed, startingAt: index, productionConfirmed: productionConfirmed)
        if let matching, matching.isBlocked(startingAt: index, blockersConfirmed: blockersConfirmed) {
            let first = matching.mandatoryBlockers.first
            let detail = first.map { "\($0.missingPrerequisite): \($0.reason)" } ?? "Resolve the mandatory pre-launch blockers before continuing."
            error = index > 0
                ? "Cannot continue from step \(index + 1): \(detail) Resolve the blocker or confirm proceeding despite the disclosed blockers."
                : "Cannot continue from step 1 while a mandatory blocker is unresolved: \(detail)"
            return
        }
        guard let approval = CockpitApproval(plan: reviewed, productionConfirmed: productionConfirmed,
                                             delegatedSubstitutions: delegatedSubstitutions,
                                             feasibility: matching, startingStep: index,
                                             blockersConfirmed: blockersConfirmed) else {
            error = reviewed.approvalBlockers(productionConfirmed: productionConfirmed).first?.message
                ?? "The plan could not be approved."
            return
        }
        error = nil
        startBlocker = nil
        let root = root
        let runID = liveRun.id
        tasks.store(Task { [weak self] in
            guard let self else { return }
            await self.stopActiveExecutionIfMatching(runID)
            guard !self.closingProject, !Task.isCancelled else { return }
            let latest = (try? await Task.detached { try CockpitRunStore.load(runID, root: root) }.value) ?? liveRun
            self.launch(plan: reviewed, approval: approval, index: index, recovering: latest,
                        productionConfirmed: productionConfirmed)
        }, for: "continue-interrupted-plan:" + runID.uuidString)
    }
}
