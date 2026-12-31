import Foundation
import MarkViewCore

// MARK: - Performing a step

extension CockpitSession {
    /// One agent attempt per step: its own terminal, one-use ticket and watchdog, so the members of a group never share them (REQ-004).
    /// Fix cycles, gate calls and progress are counted for the step they come from.
    private func makeAttempt(for task: CockpitHostTask, assistants: any AssistantProviding) -> CockpitAgentAttempt {
        let stepID = UUID(uuidString: task.step.id), fingerprint = task.planFingerprint
        return CockpitAgentAttempt(assistants: assistants, root: root, inputs: attemptInputs(step: stepID),
                                   events: attemptEvents(for: task, stepID: stepID, fingerprint: fingerprint))
    }

    /// What every attempt reads of the run while its step works. The supervisor's answers to the step's agent are calls made
    /// for the run and that step.
    private func attemptInputs(step: UUID?) -> CockpitAttemptInputs {
        let made = execution?.runID.map { UsageTask.cockpit(run: $0.uuidString, step: step?.uuidString ?? "") }
        return CockpitAttemptInputs(
            askSupervisor: { [root] prompt, tool, model in
                let supervising = AIOperation<CLICompletion.Request, CockpitSupervisor.Answer>(
                    .cockpitSupervisor,
                    parse: { result in
                        guard let answer = CockpitSupervisor.parse(result.structured) else { throw CockpitSupervisor.Failure.unusable }
                        return answer
                    })
                return try await supervising.execute(CLICompletion.Request(project: root, prompt: prompt,
                    systemPrompt: CockpitSupervisor.systemPrompt, jsonSchema: CockpitSupervisor.schema, readableFolder: root).with {
                        $0.timeout = CockpitSupervisor.timeoutSeconds
                        $0.toolOverride = tool
                        $0.model = model
                        $0.effort = "medium"
                        $0.task = made
                    }).output
            },
            liveCuts: { [weak self] in self?.execution?.liveCuts ?? CockpitLiveSwitches() },
            liveNotes: { [weak self] in self?.execution?.liveNotes ?? [] },
            findings: { [weak self] in (self?.execution?.record?.managed ?? CockpitManagedState()).findingsList() })
    }

    /// Where an attempt's reports go: the execution of the run, under the step they come from.
    private func attemptEvents(for task: CockpitHostTask, stepID: UUID?, fingerprint: String) -> CockpitAttemptEvents {
        CockpitAttemptEvents(
            onFixCycle: { [weak self] count in if let stepID { self?.execution?.noteFixCycles(fromGate: count, stepID: stepID) } },
            onGate: { [weak self] tool, refusal in self?.execution?.noteGate(tool: tool, refusal: refusal, stepID: stepID) },
            onReminder: { [weak self] quiet in self?.execution?.noteReminder(quiet: quiet, stepID: stepID) },
            onSession: { [weak self] session in if let stepID { self?.execution?.noteSession(session, stepID: stepID) } },
            onWaiting: { [weak self] waits in if let stepID { self?.execution?.noteWaiting(waits, stepID: stepID) } },
            onExchange: { [weak self] exchange in
                // task: records one exchange on the execution, which owns its own end
                Task { await self?.execution?.recordExchange(exchange) }
            },
            onProgress: { [weak self] progress in
                guard let self, let stepID else { throw CancellationError() }
                try await self.publishProgress(progress, stepID: stepID, fingerprint: fingerprint)
            },
            onSurvivors: { [weak self] survivors in
                guard let execution = self?.execution else { return }
                let step = task.step.id
                // task: one save on the execution, which owns its own end; each step replaces only its own processes
                Task { await execution.updateManaged({ $0.setDelegates(survivors, of: step, group: task.groupMembers) },
                                                      event: survivors.isEmpty ? nil : "\(survivors.count) process(es) of the step are still running.") }
            },
            onBeforeSnapshot: { [weak self] snapshot in
                self?.execution?.recordBeforeSnapshot(snapshot, forStep: task.step.id)
            },
            onTerminalStarted: { [weak self] terminalID in
                if let stepID { self?.activeStepTerminals[stepID] = terminalID }
                self?.lastStartedTerminalID = terminalID
                if let self, let stepID {
                    TerminalSessionUsage.shared.file(terminalID, as: .cockpitStep(stepID, of: self.execution?.record?.plan,
                                                                                 run: self.execution?.runID, project: AssistantUsage.project(self.root)))
                }
            },
            onStepEnded: { [weak self] _, hadSideEffects in
                if let stepID { self?.activeStepTerminals.removeValue(forKey: stepID) }
                self?.execution?.recordStepSideEffects(hadSideEffects, forStep: task.step.id)
            })
    }

    /// One step of the run, as its workflow asks for it: the checks before the agent, the agent's attempt, and what MarkView
    /// does with the result.
    func perform(_ task: CockpitHostTask, audits: CockpitGroupAudit) async -> CockpitHostReply {
        guard let reviewed = reviewedExecutions[task.planFingerprint], let workspace, let stepID = UUID(uuidString: task.step.id) else {
            return Self.refusedStep("The step's approved plan is unavailable.")
        }
        if let paused = await disclosedBlockerPause(task, reviewed: reviewed, stepID: stepID) { return paused }
        let group = audits.member(for: task)
        // A member that ends without reaching its group's "after" picture gives it up, so the rest of the group does not wait for it.
        defer { group?.abandon() }
        if let unable = await stepCannotBegin(task, reviewed: reviewed, stepID: stepID, inGroup: group != nil) { return unable }
        let attempt = makeAttempt(for: task, assistants: workspace.assistants)
        attempt.group = group
        if let early = await prepare(attempt, for: task, reviewed: reviewed, stepID: stepID) { return early }
        // The members of a group change nothing, whatever the controls say (REQ-005).
        if group != nil { attempt.changes = .group }
        var result = await attempt.run(task)
        await settle(&result, of: attempt, task: task, reviewed: reviewed, stepID: stepID)
        return result
    }

    /// Opens the step's progress and checks what its QA scenario needs; the reply when either fails.
    private func stepCannotBegin(_ task: CockpitHostTask, reviewed: ReviewedExecution, stepID: UUID, inGroup: Bool) async -> CockpitHostReply? {
        guard await openStepProgress(task, stepID: stepID, inGroup: inGroup) else { return Self.refusedStep("Progress could not be saved.") }
        return await qaPreflightProblem(task, reviewed: reviewed).map(Self.refusedStep)
    }

    /// The step of a managed plan that `stepID` names; nil for a plan made outside Build.
    private static func managedStep(_ stepID: UUID, in plan: CockpitPlan) -> CockpitStep? {
        plan.feature != nil ? plan.steps.first { $0.id == stepID } : nil
    }

    /// Tells the attempt what it may do. For a managed step, the reply of a gate that ends the step before its agent runs.
    private func prepare(_ attempt: CockpitAgentAttempt, for task: CockpitHostTask, reviewed: ReviewedExecution,
                         stepID: UUID) async -> CockpitHostReply? {
        brief(attempt, for: task, reviewed: reviewed, stepID: stepID)
        if let feature = reviewed.plan.feature, let step = Self.managedStep(stepID, in: reviewed.plan) {
            if let early = await managedGate(step: step, feature: feature, plan: reviewed.plan) { return early }
            await briefManaged(attempt, for: task, step: step, feature: feature, plan: reviewed.plan)
        } else {
            applyPlainChangeRule(attempt, for: task, step: reviewed.plan.steps.first { $0.id == stepID }, plan: reviewed.plan)
        }
        return nil
    }

    /// What MarkView does with the attempt's answer before the workflow gets it.
    private func settle(_ result: inout CockpitHostReply, of attempt: CockpitAgentAttempt, task: CockpitHostTask,
                        reviewed: ReviewedExecution, stepID: UUID) async {
        if task.recoveryAttempt != nil {
            execution?.recordTriedRemedy(task.step.assignment, forStep: task.step.id)
        }
        guard result.error.isEmpty else { return }
        CockpitManagedRun.checkDelegates(&result.result, allowed: attempt.delegation != nil)
        if let step = Self.managedStep(stepID, in: reviewed.plan) { await absorbManagedResult(&result, step: step, plan: reviewed.plan) }
        if result.error.isEmpty, result.result.passed, task.recoveryAttempt == nil, let id = task.step.qaScenarioID, !id.isEmpty {
            result = await verifyScenario(id, previous: result, task: task, reviewed: reviewed, stepID: stepID)
        }
        if result.error.isEmpty { await followUpOutcome(&result, task: task, reviewed: reviewed, stepID: stepID) }
    }

    /// A step that ends before its agent runs, with the reason the person reads.
    nonisolated static func refusedStep(_ reason: String) -> CockpitHostReply {
        CockpitHostReply(result: CockpitHostResult(passed: false, detail: "", build: ""), error: reason)
    }

    /// REQ-001 AC #11: If starting from a selected step with disclosed pre-launch blockers, re-check when reaching that step.
    /// The pause while one is still unresolved, else nil.
    private func disclosedBlockerPause(_ task: CockpitHostTask, reviewed: ReviewedExecution, stepID: UUID) async -> CockpitHostReply? {
        guard task.recoveryAttempt == nil,
              let runRecord = execution?.record,
              let disclosed = runRecord.disclosedBlockers?.filter({ $0.stepID == stepID }),
              !disclosed.isEmpty,
              let stepIndex = reviewed.plan.steps.firstIndex(where: { $0.id == stepID }) else { return nil }
        let env = await probeFeasibilityEnvironment(for: reviewed.plan)
        let cuts = execution?.liveCuts ?? CockpitLiveSwitches()
        let report = CockpitFeasibility.evaluate(
            plan: reviewed.plan,
            startingAt: stepIndex,
            environment: env,
            choices: CockpitOwnerChoices(cuts: cuts, productionConfirmed: reviewed.productionConfirmed)
        )
        let unresolved = report.blockers(for: stepID)
        guard !unresolved.isEmpty else { return nil }
        let summary = unresolved.map { "\($0.missingPrerequisite): \($0.reason)" }.joined(separator: "\n")
        let needed = unresolved.compactMap(\.alternative).first
            ?? "Resolve \(unresolved[0].missingPrerequisite) and retry \(task.step.title)."
        let handoff = CockpitPauseHandoff(
            stepID: stepID,
            stepNumber: stepIndex + 1,
            stepTitle: task.step.title,
            cause: .disclosedBlocker,
            causeSummary: "Reached a pre-launch disclosed blocker that is still unresolved: \(unresolved[0].reason)",
            triedActions: [],
            neededAction: needed,
            externalAuthorizationRequired: unresolved.contains { $0.kind == .missingAccount || $0.kind == .missingApproval },
            recommendedActions: [.openPlanForReview, .retryStep, .endRun],
            preservedPassedSteps: runRecord.steps.filter { $0.status == .passed }.count
        )
        execution?.setPauseHandoff(handoff)
        return CockpitHostReply(
            result: CockpitHostResult(
                passed: false,
                detail: "Paused at disclosed pre-launch blocker for \(task.step.title):\n\(summary)",
                build: "",
                neededInput: needed
            ),
            error: ""
        )
    }

    /// The run's progress as the step begins; false when it could not be saved.
    private func openStepProgress(_ task: CockpitHostTask, stepID: UUID, inGroup: Bool) async -> Bool {
        // A step on its own carries on the run's progress; a group's members start from their own.
        let base = !inGroup ? currentProgress : CockpitProgress(passNumber: 1, activity: task.step.title, scenarioCoverage: [], bugs: [], fixes: [],
                                                                 latestChange: "", blockers: [], buildLogPath: nil)
        guard var progress = base else { return true }
        progress.activity = task.step.title
        progress.blockers = []
        progress.criteriaResults = nil
        do { try await publishProgress(progress, stepID: stepID, fingerprint: task.planFingerprint) }
        catch {
            AppLog.store.error("The progress of a starting Cockpit step could not be saved: \(error.localizedDescription)")
            return false
        }
        return true
    }

    private func qaPreflightProblem(_ task: CockpitHostTask, reviewed: ReviewedExecution) async -> String? {
        guard task.recoveryAttempt == nil, let scenarioID = task.step.qaScenarioID, !scenarioID.isEmpty else { return nil }
        return await CockpitQAAttempt.preflightCheck(
            root: root,
            plan: reviewed.plan,
            scenarioID: scenarioID,
            productionConfirmed: reviewed.productionConfirmed
        )
    }

    /// Whether the step only verifies: the final verification, or a read-only recovery after it.
    private static func isReadOnlyStep(_ task: CockpitHostTask) -> Bool {
        (task.isFinalStep == true && task.recoveryAttempt == nil) || task.recoveryReadOnly == true
    }

    /// What the attempt is told about the run it belongs to.
    private func brief(_ attempt: CockpitAgentAttempt, for task: CockpitHostTask, reviewed: ReviewedExecution, stepID: UUID) {
        attempt.stepModel = reviewed.plan.steps.first { $0.id == stepID }?.chosenModel
        attempt.stepNumber = reviewed.plan.steps.firstIndex { $0.id == stepID }.map { $0 + 1 }
        attempt.planOutline = reviewed.plan.steps.map { "\($0.title) (\($0.agent))" }
        attempt.supervisorTool = CLITool.allCases.first { $0.displayName == reviewed.plan.controls.supervisorAgent }
        attempt.supervisorModel = reviewed.plan.controls.supervisorModel
        attempt.runStartedAt = execution?.record?.began
        if let rec = execution?.record {
            attempt.ownerSkippedSteps = rec.plan.steps.enumerated().compactMap { idx, step in
                guard rec.steps.indices.contains(idx), rec.steps[idx].status == .skipped else { return nil }
                return "Step \(idx + 1): \(step.title)"
            }
        }
        attempt.readOnly = Self.isReadOnlyStep(task)
        attempt.delegation = reviewed.plan.delegation(forStep: task.step.id)
    }

    private func briefManaged(_ attempt: CockpitAgentAttempt, for task: CockpitHostTask, step: CockpitStep,
                              feature: CockpitFeatureContext, plan: CockpitPlan) async {
        let worktreePath = execution?.record?.managed?.worktreePath ?? feature.worktreePath
        attempt.checkoutRoot = await CockpitDeliveryProbe.resolveCheckout(root: root, branch: feature.branch, approvedWorktreePath: worktreePath)
        let envEvidence = execution?.record?.managed?.environmentVerification.flatMap {
            $0.applies(toTarget: effectiveDeploymentTarget(for: plan), deliveryRevision: execution?.record?.managed?.observedDeliveryRevision) ? $0 : nil
        }
        attempt.managedBrief = Self.managedBrief(step, branch: feature.branch, repairing: task.recoveryAttempt != nil, readOnlyRecovery: task.recoveryReadOnly == true, environmentVerification: envEvidence)
        attempt.changes = CockpitManagedRun.changeRule(for: step.kind ?? .work, recoveryAttempt: task.recoveryAttempt, readOnlyRecovery: task.recoveryReadOnly == true)
        markImplementationStarted(feature: feature, agent: step.agent)
    }

    /// What a step of a plan made outside Build may change, when the controls alone do not decide it.
    private func applyPlainChangeRule(_ attempt: CockpitAgentAttempt, for task: CockpitHostTask, step: CockpitStep?, plan: CockpitPlan) {
        if Self.isReadOnlyStep(task) {
            attempt.changes = .forbidden
        } else if step?.ownerApprovedWrite == true {
            attempt.changes = .allowed
        } else if task.recoveryAttempt != nil && task.recoveryReadOnly != true && plan.allowsRepair(by: execution?.liveCuts ?? CockpitLiveSwitches()) {
            attempt.changes = .allowed
        }
    }

    /// Takes a managed step's findings and observed revision into the run; after a release, reads the delivery back.
    private func absorbManagedResult(_ result: inout CockpitHostReply, step: CockpitStep, plan: CockpitPlan) async {
        let worktreePath = execution?.record?.managed?.worktreePath ?? plan.feature?.worktreePath
        let revision = await CockpitDeliveryProbe.head(root: root, branch: plan.feature?.branch, worktreePath: worktreePath)
        // Read and changed in one save: two reviews of a group that end together each add their own findings (REQ-008).
        var absorbed = result.result
        var reported = 0
        await execution?.updateManaged({ state in
            let before = state.findings.count
            CockpitManagedRun.absorb(&absorbed, step: step, revision: revision, managed: &state)
            reported = state.findings.count - before
            if let revision, !revision.isEmpty { state.observedHead = revision }
        })
        if reported > 0 { await execution?.updateManaged({ _ in }, event: "The review reported \(reported) finding(s).") }
        result.result = absorbed
        if step.kind == .release, result.result.passed, let feature = plan.feature {
            let delivery = await CockpitDeliveryProbe.probe(root: root, branch: feature.branch, worktreePath: worktreePath, targetEnvironment: effectiveDeploymentTarget(for: plan))
            await recordObservedDelivery(delivery, on: execution)
        }
    }

    private func verifyScenario(_ id: String, previous: CockpitHostReply, task: CockpitHostTask, reviewed: ReviewedExecution,
                                stepID: UUID) async -> CockpitHostReply {
        guard let workspace else { return previous }
        let fingerprint = task.planFingerprint
        let qa = CockpitQAAttempt(workspace: workspace, root: root, plan: reviewed.plan, productionConfirmed: reviewed.productionConfirmed) { [weak self] activity, coverage, blockers in
            guard let self, var progress = self.currentProgress else { return }
            progress.activity = activity
            progress.scenarioCoverage = progress.scenarioCoverage.filter { !$0.hasPrefix(id + "/") } + coverage
            progress.blockers = blockers
            try await self.publishProgress(progress, stepID: stepID, fingerprint: fingerprint)
        }
        return await qa.run(scenarioID: id, previous: previous)
    }

    private func followUpOutcome(_ result: inout CockpitHostReply, task: CockpitHostTask, reviewed: ReviewedExecution, stepID: UUID) async {
        let pausesOnFailure = task.continuesAfterFailure != true || task.recoveryAttempt != nil
        if task.isFinalStep == true && task.recoveryAttempt == nil {
            if await handOver(result, task: task, reviewed: reviewed, stepID: stepID) { return }
            await handleFinalVerificationOutcome(&result, task: task, reviewed: reviewed, stepID: stepID)
        } else if !result.result.passed && pausesOnFailure {
            await handleStepFailure(&result, task: task, reviewed: reviewed, stepID: stepID)
        } else {
            // A step the run goes on after: nothing to recover, but another agent can still do it (BUG-199).
            _ = await handOver(result, task: task, reviewed: reviewed, stepID: stepID)
        }
    }

    /// The latest report of any running step is the run's current progress; it is saved with the step it comes from.
    private func publishProgress(_ progress: CockpitProgress, stepID: UUID, fingerprint: String) async throws {
        currentProgress = progress
        guard let execution else { throw CockpitExecution.Failure.unavailable }
        try await execution.saveProgress(progress, stepID: stepID, planFingerprint: fingerprint)
    }
}
