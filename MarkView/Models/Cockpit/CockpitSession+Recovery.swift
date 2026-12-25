import Foundation
import MarkViewCore

// MARK: - Interrupted-run continuation

extension CockpitSession {
    // MARK: Interrupted-run continuation

    /// Stops an active execution matching `runID`, waiting briefly for its worker to exit before forcing local shutdown.
    func stopActiveExecutionIfMatching(_ runID: UUID) async {
        guard let activeExec = self.execution, activeExec.runID == runID, activeExec.isActive else { return }
        await stopWorker(of: activeExec)
        CockpitAdmission.release(root: self.root, owner: self)
    }

    func stopWorker(of activeExec: CockpitExecution) async {
        do {
            try await activeExec.control("stop")
        } catch {
            // The wait below ends with a local shutdown when the worker is still active.
            AppLog.app.notice("Cockpit worker did not take the stop: \(error.localizedDescription, privacy: .private)")
        }
        for _ in 0..<100 where activeExec.isActive {
            try? await Task.sleep(nanoseconds: 100_000_000)
        }
        if activeExec.isActive {
            activeExec.shutdown(appClosing: false)
        }
    }

    /// Stops an interrupted run's waiting worker (if still active) and immediately relaunches from the interrupted step
    /// or the next step after it, preserving previously passed steps. A stopped run goes on from the step its stop interrupted (BUG-143).
    func retryInterruptedStep(_ run: CockpitRun, skipToNext: Bool = false) {
        guard run.plan.feature == nil, !startingExecution,
              let interruptedIndex = Self.retryableStep(of: run) else { return }
        let group = run.plan.group(containing: interruptedIndex)
        let targetIndex = skipToNext ? group.upperBound : group.lowerBound
        guard run.plan.steps.indices.contains(targetIndex) else {
            error = "There is no remaining step after step \(interruptedIndex + 1). End the run or edit the plan."
            return
        }
        error = nil
        startBlocker = nil
        tasks.store(Task { [weak self] in
            await self?.relaunchInterrupted(run, at: targetIndex, checkingQA: !skipToNext)
        }, for: "retry-interrupted:" + run.id.uuidString)
    }

    private static func retryableStep(of run: CockpitRun) -> Int? {
        let interrupted = run.currentMembers.first(where: { run.steps[$0].status == .interrupted })
        guard run.isUnfinished || interrupted != nil, let index = interrupted ?? run.currentIndex,
              run.plan.steps.indices.contains(index) else { return nil }
        return index
    }

    private func relaunchInterrupted(_ run: CockpitRun, at targetIndex: Int, checkingQA: Bool) async {
        let root = root
        await stopActiveExecutionIfMatching(run.id)
        guard !closingProject, !Task.isCancelled else { return }
        let latest = (try? await Task.detached { try CockpitRunStore.load(run.id, root: root) }.value) ?? run
        let productionConfirmed = latest.approval?.productionConfirmed ?? false
        guard let approval = latest.approval ?? CockpitApproval(plan: latest.plan, productionConfirmed: productionConfirmed),
              approval.permits(latest.plan) else {
            error = "This plan needs to be reviewed before continuing. Opening the plan editor."
            prepareRecovery(latest)
            return
        }
        if checkingQA, let problem = await qaProblem(latest, at: targetIndex, productionConfirmed: approval.productionConfirmed) {
            error = problem
            prepareRecovery(latest)
            return
        }
        if let problem = Self.agentToolsProblem(for: latest.plan, startingAt: targetIndex) {
            startBlocker = problem
            return
        }
        launch(CockpitLaunchOrder(plan: latest.plan, approval: approval, index: targetIndex, recovering: latest,
                                  productionConfirmed: approval.productionConfirmed))
    }

    /// Why the QA scenario of the step to run again cannot run, when it has one.
    private func qaProblem(_ run: CockpitRun, at index: Int, productionConfirmed: Bool) async -> String? {
        guard run.plan.steps.indices.contains(index), let scenarioID = run.plan.steps[index].qaScenarioID,
              !scenarioID.isEmpty else { return nil }
        return await CockpitQAAttempt.preflightCheck(root: root, plan: run.plan, scenarioID: scenarioID,
                                                     productionConfirmed: productionConfirmed)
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
        guard let approval = CockpitApproval(
            plan: reviewed, productionConfirmed: productionConfirmed,
            delegation: CockpitSubstitutionDelegation(allowed: delegatedSubstitutions),
            review: CockpitLaunchReview(startingStep: index, blockersConfirmed: blockersConfirmed, feasibility: matching)) else {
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
            self.launch(CockpitLaunchOrder(plan: reviewed, approval: approval, index: index, recovering: latest,
                                           productionConfirmed: productionConfirmed))
        }, for: "continue-interrupted-plan:" + runID.uuidString)
    }
}
