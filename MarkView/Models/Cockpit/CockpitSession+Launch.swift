import Foundation

/// One start of a run: the approved plan, the step it begins at and what it continues.
struct CockpitLaunchOrder {
    var plan: CockpitPlan
    var approval: CockpitApproval
    var index: Int
    var recovering: CockpitRun?
    var productionConfirmed: Bool
    var recoveryMode: CockpitExecution.RecoveryMode = .normal
    /// The usage ledger's keys of the planner's calls that made `plan`; none for a run that goes on with its own plan.
    var plannerCalls: [String] = []
}

/// What the person confirmed when they approved a plan or a revision of it.
struct CockpitConfirmation: Equatable {
    var productionConfirmed: Bool
    var delegatedSubstitutions = false
    var blockersConfirmed = false
}

// MARK: - Starting, following and revising a run

extension CockpitSession {
    /// Called only by the person's explicit approval in the cockpit.
    func start(at index: Int, reviewed: CockpitPlan, productionConfirmed: Bool,
               delegatedSubstitutions: Bool = false, blockersConfirmed: Bool = false) {
        guard !busy, !startingExecution, execution?.isActive != true, workspace != nil,
              (try? preparedPlan(startingAt: index)) == reviewed,
              reviewed.steps.indices.contains(index) else { return }
        let matching = matchingFeasibility(for: reviewed, startingAt: index, productionConfirmed: productionConfirmed)
        if let matching, matching.isBlocked(startingAt: index, blockersConfirmed: blockersConfirmed) {
            let first = matching.mandatoryBlockers.first
            let detail = first.map { "\($0.missingPrerequisite): \($0.reason)" } ?? "Resolve the mandatory pre-launch blockers before starting."
            error = index > 0
                ? "Cannot start from step \(index + 1): \(detail) Resolve the blocker or confirm proceeding despite the disclosed blockers."
                : "Cannot start from step 1 while a mandatory blocker is unresolved: \(detail)"
            return
        }
        guard let approval = CockpitApproval(plan: reviewed, productionConfirmed: productionConfirmed,
                                             delegation: CockpitSubstitutionDelegation(allowed: delegatedSubstitutions),
                                             review: CockpitLaunchReview(startingStep: index, blockersConfirmed: blockersConfirmed,
                                                                         feasibility: matching)) else {
            error = reviewed.approvalBlockers(productionConfirmed: productionConfirmed).first?.message
                ?? "The plan could not be approved."
            return
        }
        remember(reviewed.controls)
        noteApproved(reviewed)
        launch(CockpitLaunchOrder(plan: reviewed, approval: approval, index: index, recovering: recoveryRun,
                                  productionConfirmed: productionConfirmed, plannerCalls: plannerCalls(of: reviewed)))
    }

    /// Every start asks first whether the project has an unfinished run (REQ-001, REQ-002): the saved runs are read, then the project is
    /// reserved at once on the main actor, so a second window that asks at the same moment is refused. A refused start leaves the
    /// plan and its approval as they are and says which run blocks it; nothing starts by itself when that run ends.
    func launch(_ order: CockpitLaunchOrder, started: ((UUID) -> Void)? = nil) {
        startingExecution = true
        error = nil
        startBlocker = nil
        let root = root
        tasks.store(Task { [weak self] in
            let saved = await Task.detached { Result { try CockpitRunStore.loadAll(root: root) } }.value
            guard let self, !Task.isCancelled else { self?.startingExecution = false; return }
            guard case .success(let runs) = saved else {
                self.startBlocker = "The saved runs of this project could not be read, so whether one is unfinished is unknown."
                self.startingExecution = false
                return
            }
            let mine = self.execution?.isActive == true ? self.execution?.runID : nil
            if let blocker = CockpitAdmission.reserve(root: root, owner: self, title: order.plan.displayTitle,
                                                      saved: runs.filter { $0.id != mine }, continuing: order.recovering?.id) {
                self.startBlocker = blocker.message
                self.startingExecution = false
                if let id = blocker.runID, self.savedRuns.contains(where: { $0.id == id }) == false { self.loadRuns() }
                return
            }
            self.begin(order, started: started)
        }, for: "launch")
    }

    private func begin(_ order: CockpitLaunchOrder, started: ((UUID) -> Void)?) {
        guard workspace != nil, let fingerprint = try? CockpitTemporalPlan(order.plan).fingerprint else {
            startingExecution = false; CockpitAdmission.release(root: root, owner: self); return
        }
        reviewedExecutions = [fingerprint: ReviewedExecution(plan: order.plan, productionConfirmed: order.productionConfirmed)]
        pendingPlan = nil
        let execution = makeExecution(audits: CockpitGroupAudit(root: auditRoot(for: order)))
        loadedTerminalStatus = nil
        follow(execution)
        self.execution = execution
        observedRecord = nil
        notifier.requestAuthorization()
        watchSilence(execution)
        showStarting(order.plan)
        startWorkflow(execution, order: order, started: started)
    }

    /// The folder the members of a group are compared in: the run's or the feature's worktree when it exists, else the project.
    private func auditRoot(for order: CockpitLaunchOrder) -> URL {
        if let path = order.recovering?.managed?.worktreePath ?? order.plan.feature?.worktreePath,
           !path.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
           FileManager.default.fileExists(atPath: path) {
            return URL(fileURLWithPath: path).standardizedFileURL
        }
        return root
    }

    private func makeExecution(audits: CockpitGroupAudit) -> CockpitExecution {
        CockpitExecution(
            root: root,
            service: .forProject(root),
            onUnexpectedInterruption: { [weak self] interruptedRun in
                guard let self else { return }
                self.tasks.store(Task { [weak self] in
                    await self?.reconcileInterruptedRun(interruptedRun)
                }, for: "reconcile:" + interruptedRun.id.uuidString)
            }
        ) { [weak self] task in
            guard let self else { return Self.refusedStep("The cockpit was closed.") }
            return await self.perform(task, audits: audits)
        }
    }

    /// Brings every change of `execution` to this session.
    private func follow(_ execution: CockpitExecution) {
        executionChange = execution.objectWillChange.sink { [weak self, weak execution] _ in
            self?.objectWillChange.send()
            // task: lets the change land before it is observed, then ends; weak references only
            Task { @MainActor [weak self, weak execution] in
                await Task.yield()
                self?.executionChanged(execution)
            }
        }
    }

    private func executionChanged(_ execution: CockpitExecution?) {
        if let execution { observe(execution) }
        adoptRunningPlan(of: execution)
        settlePendingPlan(of: execution)
        noteRunEnded(execution)
    }

    private func adoptRunningPlan(of execution: CockpitExecution?) {
        guard let fingerprint = execution?.state?.fingerprint,
              let reviewed = reviewedExecutions[fingerprint], runningPlan != reviewed.plan else { return }
        runningPlan = reviewed.plan
        if pendingPlan == reviewed.plan { pendingPlan = nil }
    }

    /// A change that no longer waits in the workflow is not pending any more; one that the run ended before taking is reported.
    private func settlePendingPlan(of execution: CockpitExecution?) {
        if pendingPlan != nil, !revisingExecution,
           execution?.record?.pendingRevision == nil, (execution?.state?.pendingFingerprint ?? "").isEmpty {
            pendingPlan = nil
        }
        if let status = execution?.state?.status, ["finished", "stopped"].contains(status), pendingPlan != nil {
            error = "The run ended before the approved changes were applied."
            pendingPlan = nil
        }
    }

    private func noteRunEnded(_ execution: CockpitExecution?) {
        guard let status = execution?.state?.status,
              ["finished", "stopped", "interrupted"].contains(status), loadedTerminalStatus != status else { return }
        loadedTerminalStatus = status
        // A finished or stopped run no longer holds the project; an interrupted one does until it is stopped (REQ-001).
        if status != "interrupted" { CockpitAdmission.release(root: root, owner: self) }
        loadRuns()
    }

    private func showStarting(_ plan: CockpitPlan) {
        screen = .live
        runningPlan = plan
        currentProgress = CockpitProgress(passNumber: 1, activity: "Starting the selected step", scenarioCoverage: [], bugs: [], fixes: [], latestChange: "", blockers: [], buildLogPath: nil)
        startingExecution = true
        error = nil
    }

    private func startWorkflow(_ execution: CockpitExecution, order: CockpitLaunchOrder, started: ((UUID) -> Void)?) {
        executionTask = Task { [weak self] in
            do {
                try await execution.start(plan: order.plan, approval: order.approval, step: order.index, recovering: order.recovering,
                                          recoveryMode: order.recoveryMode)
                self?.recoveryRun = nil
                if let self, let id = execution.runID {
                    CockpitAdmission.note(root: self.root, owner: self, runID: id)
                    self.filePlanning(order.plannerCalls, under: id)
                    started?(id)
                }
            }
            catch {
                self?.error = error.localizedDescription
                if let self { CockpitAdmission.release(root: self.root, owner: self) }
            }
            self?.startingExecution = false
        }
    }

    func applyRevision(at index: Int, reviewed: CockpitPlan, productionConfirmed: Bool,
                       delegatedSubstitutions: Bool = false, blockersConfirmed: Bool = false) {
        guard (try? preparedPlan(startingAt: index)) == reviewed else { return }
        revise(at: index, reviewed: reviewed, confirmed: CockpitConfirmation(productionConfirmed: productionConfirmed,
               delegatedSubstitutions: delegatedSubstitutions, blockersConfirmed: blockersConfirmed))
    }

    /// Why a revision of `record` (a run of this project) from step `index` to `reviewed` may not go on, or the approval it gets: the
    /// mandatory feasibility blockers, the plan's own approval blockers and an unpassed prerequisite it would skip. "Review and approve
    /// changes" on the plan screen and Accept in the conversation with the supervisor both pass these checks.
    func revisionApproval(_ reviewed: CockpitPlan, at index: Int, record: CockpitRun?,
                          confirmed: CockpitConfirmation) -> Result<CockpitApproval, RevisionRefusal> {
        let productionConfirmed = confirmed.productionConfirmed, blockersConfirmed = confirmed.blockersConfirmed
        let matching = matchingFeasibility(for: reviewed, startingAt: index, productionConfirmed: productionConfirmed)
        if let matching, matching.isBlocked(startingAt: index, blockersConfirmed: blockersConfirmed) {
            let first = matching.mandatoryBlockers.first
            let detail = first.map { "\($0.missingPrerequisite): \($0.reason)" } ?? "Resolve the feasibility blockers before applying changes."
            return .failure(RevisionRefusal(message: index > 0
                ? "Cannot apply revision from step \(index + 1): \(detail) Resolve the blocker or confirm proceeding despite the disclosed blockers."
                : "Cannot apply revision from step 1 while a mandatory blocker is unresolved: \(detail)"))
        }
        guard let approval = CockpitApproval(plan: reviewed, productionConfirmed: productionConfirmed,
                                             delegation: CockpitSubstitutionDelegation(allowed: confirmed.delegatedSubstitutions),
                                             review: CockpitLaunchReview(startingStep: index, blockersConfirmed: blockersConfirmed,
                                                                         feasibility: matching)) else {
            return .failure(RevisionRefusal(message: reviewed.approvalBlockers(productionConfirmed: productionConfirmed).first?.message
                ?? "The revised plan could not be approved."))
        }
        if let blocker = record?.revisionPrerequisiteBlocker(plan: reviewed, startingAt: index) { return .failure(RevisionRefusal(message: blocker)) }
        return .success(approval)
    }

    struct RevisionRefusal: Error, Equatable { let message: String }

    /// Revises the run this window is running to `reviewed` from step `index`, once it passes `revisionApproval`; a run paused on a
    /// failed step goes on at once with the revised plan.
    /// Revises this window's run from step `index` to `reviewed`, in its workflow (a running run at the next step boundary). Returns
    /// why it did not start; `applied` runs once the workflow took the revision, and a failure there lands in `error`.
    @discardableResult
    func revise(at index: Int, reviewed: CockpitPlan, confirmed: CockpitConfirmation, applied: (() -> Void)? = nil) -> String? {
        guard !revisingExecution else { return "Another change is under way." }
        guard let execution, execution.isActive else { return "The run is no longer running in this window." }
        guard let fingerprint = try? CockpitTemporalPlan(reviewed).fingerprint else { return "The revised plan could not be prepared." }
        guard pendingPlan == nil || pendingPlan == reviewed else { return "Another change waits for the running step to end." }
        let approval: CockpitApproval
        switch revisionApproval(reviewed, at: index, record: execution.record, confirmed: confirmed) {
        case .failure(let refusal): error = refusal.message; return refusal.message
        case .success(let approved): approval = approved
        }
        remember(reviewed.controls)
        reviewedExecutions[fingerprint] = ReviewedExecution(plan: reviewed, productionConfirmed: confirmed.productionConfirmed)
        replan(execution, to: reviewed, approval: approval, from: index, applied: applied)
        return nil
    }

    private func replan(_ execution: CockpitExecution, to reviewed: CockpitPlan, approval: CockpitApproval, from index: Int,
                        applied: (() -> Void)?) {
        let wasPaused = execution.state?.status == "paused"
        let planning = plannerCalls(of: reviewed)
        pendingPlan = reviewed
        revisingExecution = true
        error = nil
        tasks.store(Task { [weak self] in
            do {
                try await execution.replan(reviewed, approval: approval, step: index)
                if let run = execution.runID { self?.filePlanning(planning, under: run) }
                if wasPaused { self?.screen = .live }
                applied?()
            } catch {
                self?.error = error.localizedDescription
                if execution.record?.pendingRevision == nil { self?.pendingPlan = nil }
            }
            self?.revisingExecution = false
        }, for: "replan")
    }

    func control(_ command: String) {
        guard let execution else { return }
        tasks.store(Task { [weak self] in
            do { try await execution.control(command) }
            catch { self?.error = error.localizedDescription }
        }, for: "control:" + UUID().uuidString)
    }

    func cancelExecutionStartup() {
        executionTask?.cancel()
        execution?.shutdown(appClosing: false)
    }
}
