import Foundation
import MarkViewCore

// MARK: - Interruption reconciliation

/// What was observed about an interrupted step, gathered before deciding how the run goes on.
private struct CockpitInterruptionObservation {
    let execution: CockpitExecution?
    let delivery: CockpitDeliveryEvidence?
    let outcome: CockpitReconciliationOutcome
    let limits: CockpitRunLimits
}

/// The interrupted step of a run.
private struct CockpitInterruptedStep {
    let run: CockpitRun
    let index: Int
    let step: CockpitStep
}

extension CockpitSession {
    /// Reconciles an unexpected interruption while MarkView remains open (DEC-032, REQ-004 AC #3–#8).
    func reconcileInterruptedRun(_ run: CockpitRun) async {
        guard !closingProject,
              run.interruptedByAppClose != true,
              reconcilingRunID != run.id else { return }
        reconcilingRunID = run.id
        defer { reconcilingRunID = nil }

        guard let stepIndex = run.currentMembers.first(where: { run.steps[$0].status == .interrupted }) ?? run.currentIndex,
              run.plan.steps.indices.contains(stepIndex) else { return }
        let interrupted = CockpitInterruptedStep(run: run, index: stepIndex, step: run.plan.steps[stepIndex])
        guard let observed = await observe(interrupted) else { return }
        let decision = CockpitReconciliation.decide(outcome: observed.outcome, resumption: CockpitResumption(
            run: run,
            stepIndex: stepIndex,
            appClosed: false,
            approval: run.approval,
            limits: observed.limits,
            reconciliationRetriesUsed: run.reconciliationRetriesUsed ?? 0
        ))

        switch decision {
        case .autoContinueCompleted(let nextIndex, let evidence, let build):
            guard let latest = await latestAfterStopping(run, observed: observed),
                  let approval = latest.approval, approval.permits(latest.plan) else { return }
            await continueAfterVerifiedCompletion(
                latest, approval: approval, nextIndex: nextIndex,
                completion: CockpitVerifiedCompletion(stepID: interrupted.step.id, evidence: evidence, build: build,
                                                      explanation: "Reconciled interrupted step \(stepIndex + 1) (\(interrupted.step.title)) as completed: \(evidence)."),
                delivery: observed.delivery)

        case .autoContinueRetry(let retryIndex, let evidence):
            guard let latest = await latestAfterStopping(run, observed: observed),
                  let approval = latest.approval, approval.permits(latest.plan),
                  latest.plan.steps.indices.contains(retryIndex) else { return }
            retryAfterCleanInterruption(latest, approval: approval,
                                        continuation: CockpitContinuationPlan.make(run: latest, delivery: observed.delivery),
                                        retry: (retryIndex, evidence))

        case .requireOwnerDecision(let reason, let outcome):
            let handoff = Self.reconciliationHandoff(for: interrupted, reason: reason, outcome: outcome)
            await handOff(handoff, run: run, execution: observed.execution)
        }
    }

    /// Looks at the step's side effects, the delivery state and surviving processes. Nil when the window closes meanwhile.
    private func observe(_ interrupted: CockpitInterruptedStep) async -> CockpitInterruptionObservation? {
        let run = interrupted.run
        let stepIDString = interrupted.step.id.uuidString
        let activeExec = (self.execution?.runID == run.id) ? self.execution : nil
        let beforeSnapshot = activeExec?.preStepSnapshot(forStep: stepIDString)
        let preStepDelivery = activeExec?.preStepDelivery(forStep: stepIDString)
        let hadSideEffects = activeExec?.hadSideEffects(forStep: stepIDString) ?? false
        let limits = CockpitRunLimits(remainingTimeSeconds: activeExec?.remainingTimeSeconds(),
                                      remainingFixCycles: activeExec?.remainingFixCycles())

        let recordedDelegates = run.managed?.delegates ?? []
        let aliveDelegates = await Task.detached { CockpitDelegateWatch.alive(recordedDelegates) }.value
        guard !closingProject, !Task.isCancelled else { return nil }

        var checkoutRoot: URL = root
        var delivery: CockpitDeliveryEvidence?
        if let feature = run.plan.feature {
            let probed = await CockpitDeliveryProbe.probe(root: root, feature: feature, managed: run.managed, targetEnvironment: run.plan.controls.deployment)
            delivery = probed
            checkoutRoot = probed.checkoutPath.map { URL(fileURLWithPath: $0).standardizedFileURL } ?? root
        }
        guard !closingProject, !Task.isCancelled else { return nil }

        let afterSnapshot = await CockpitAgentAttempt.snapshot(of: checkoutRoot)
        guard !closingProject, !Task.isCancelled else { return nil }

        let outcome = CockpitReconciliation.reconcile(CockpitInterruption(
            step: interrupted.step,
            stepIndex: interrupted.index,
            run: run,
            beforeSnapshot: beforeSnapshot,
            afterSnapshot: afterSnapshot,
            delivery: delivery,
            preStepDelivery: preStepDelivery,
            aliveDelegates: aliveDelegates,
            hadSideEffectToolCalls: hadSideEffects
        ))
        return CockpitInterruptionObservation(execution: activeExec, delivery: delivery, outcome: outcome, limits: limits)
    }

    /// Stops the interrupted worker and reads the run again, with the observed delivery applied. Nil when the run may not
    /// continue by itself.
    private func latestAfterStopping(_ run: CockpitRun, observed: CockpitInterruptionObservation) async -> CockpitRun? {
        if let activeExec = observed.execution, activeExec.isActive { await stopWorker(of: activeExec) }
        guard !closingProject, !Task.isCancelled else { return nil }
        let root = self.root
        var latest = (try? await Task.detached { try CockpitRunStore.load(run.id, root: root) }.value) ?? run
        guard latest.interruptedByAppClose != true, let approval = latest.approval, approval.permits(latest.plan) else { return nil }
        if let delivery = observed.delivery {
            latest.updateManaged({ CockpitManagedRun.applyObservedDelivery(delivery, to: &$0) }, event: Self.observedDeliverySummary(delivery))
        }
        return latest
    }

    private func continueAfterVerifiedCompletion(_ latest: CockpitRun, approval: CockpitApproval, nextIndex: Int,
                                                 completion: CockpitVerifiedCompletion, delivery: CockpitDeliveryEvidence?) async {
        var latest = latest
        let continuation = CockpitContinuationPlan.make(run: latest, delivery: delivery)
        var completion = completion
        completion.explanation += " \(continuation.explanation)"
        if nextIndex >= latest.plan.steps.count {
            if latest.creditVerifiedInterruptedStep(completion, nextIndex: nextIndex) { await closeCredited(latest) }
            return
        }
        self.evidenceNote = continuation.preservedSteps + continuation.invalidatedSteps
        self.launch(CockpitLaunchOrder(
            plan: latest.plan,
            approval: approval,
            index: nextIndex,
            recovering: latest,
            productionConfirmed: approval.productionConfirmed,
            recoveryMode: .verifiedCompleted(stepID: completion.stepID, evidence: completion.evidence, build: completion.build,
                                             explanation: completion.explanation)
        ))
    }

    /// The credited step was the last one: the finished run is saved and the window lets go of it.
    private func closeCredited(_ finished: CockpitRun) async {
        let root = self.root
        do {
            try await Task.detached { try CockpitRunStore.save(finished, root: root) }.value
        } catch {
            AppLog.app.error("Cockpit could not save a run finished by reconciliation: \(error.localizedDescription, privacy: .private)")
        }
        self.execution = nil
        CockpitAdmission.release(root: self.root, owner: self)
        self.screen = .saved(finished.id)
        self.loadRuns()
    }

    private func retryAfterCleanInterruption(_ latest: CockpitRun, approval: CockpitApproval, continuation: CockpitContinuationPlan,
                                             retry: (index: Int, evidence: String)) {
        let title = latest.plan.steps[retry.index].title
        let explanation = "Verified no side effects from interruption (\(retry.evidence)); retrying step \(retry.index + 1) (\(title)). \(continuation.explanation)"
        self.evidenceNote = continuation.preservedSteps + continuation.invalidatedSteps
        self.launch(CockpitLaunchOrder(
            plan: latest.plan,
            approval: approval,
            index: retry.index,
            recovering: latest,
            productionConfirmed: approval.productionConfirmed,
            recoveryMode: .verifiedCleanRetry(evidence: retry.evidence, explanation: explanation)
        ))
    }

    private static func reconciliationHandoff(for interrupted: CockpitInterruptedStep, reason: String,
                                              outcome: CockpitReconciliationOutcome) -> CockpitPauseHandoff {
        let run = interrupted.run
        let stepIndex = interrupted.index
        let isManaged = run.plan.feature != nil
        let underlying = run.waitingReason.trimmingCharacters(in: .whitespacesAndNewlines)
        let hasSpecificUnderlying = !underlying.isEmpty
            && underlying != CockpitRun.genericInterruptionReason
            && !reason.localizedCaseInsensitiveContains(underlying)
        let summary = hasSpecificUnderlying ? "\(underlying) (\(reason))" : reason
        return CockpitPauseHandoff(
            stepID: interrupted.step.id,
            stepNumber: stepIndex + 1,
            stepTitle: interrupted.step.title,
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
    }

    private func handOff(_ handoff: CockpitPauseHandoff, run: CockpitRun, execution activeExec: CockpitExecution?) async {
        if let activeExec {
            activeExec.setPauseHandoff(handoff)
            return
        }
        let root = self.root
        let runID = run.id
        do {
            try await Task.detached {
                var saved = try CockpitRunStore.load(runID, root: root)
                saved.setPauseHandoff(handoff)
                try CockpitRunStore.save(saved, root: root)
            }.value
        } catch {
            AppLog.app.error("Cockpit could not save the pause of an interrupted run: \(error.localizedDescription, privacy: .private)")
        }
        self.loadRuns()
    }
}
