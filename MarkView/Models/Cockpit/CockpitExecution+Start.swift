import Foundation
#if canImport(MarkViewCore)
import MarkViewCore
#endif

/// What one start of an execution was asked for: the reviewed plan, its approval, where to start and what it recovers.
private struct CockpitLaunch {
    var plan: CockpitPlan
    var approval: CockpitApproval
    var step: Int
    var recovering: CockpitRun?
    var mode: CockpitExecution.RecoveryMode

    /// Only a verified completion of the last step may start past the end of the plan.
    var permitsStep: Bool {
        if case .verifiedCompleted = mode, step == plan.steps.count { return true }
        return plan.steps.indices.contains(step)
    }

    /// The run as this start takes it up; throws when the recovery it names does not fit that run.
    func initialRun() throws -> CockpitRun {
        var run = recovering ?? CockpitRun(plan: plan)
        guard prepare(&run) else { throw CockpitExecution.Failure.approval }
        return run
    }

    private func prepare(_ run: inout CockpitRun) -> Bool {
        if case .normal = mode { return continueNormally(&run) }
        // Every other mode recovers a run.
        return recovering != nil && recover(&run)
    }

    private func recover(_ run: inout CockpitRun) -> Bool {
        switch mode {
        case .verifiedCompleted(let stepID, let evidence, let build, let explanation):
            return run.creditVerifiedInterruptedStep(CockpitVerifiedCompletion(stepID: stepID, evidence: evidence, build: build,
                                                                               explanation: explanation), nextIndex: step)
        case .verifiedCleanRetry(let evidence, let explanation):
            return run.retryVerifiedCleanInterruptedStep(at: step, evidence: evidence, explanation: explanation)
        case .managed(let explanation):
            return run.plan.feature != nil && run.plan == plan && run.continueManaged(at: step, explanation: explanation)
        case .approvedWrite(let actionSummary):
            return run.resumeWithApprovedWrite(plan: plan, approval: approval, at: step, actionSummary: actionSummary)
        case .normal:
            return continueNormally(&run)
        }
    }

    private func continueNormally(_ run: inout CockpitRun) -> Bool {
        guard let recovering else { return run.start(approval: approval, at: step) }
        // A managed run continues its own approved plan from the step evidence selected (DEC-027).
        if recovering.plan.feature != nil, recovering.plan == plan { return run.continueManaged(at: step) }
        return run.continueAfterInterruption(plan: plan, approval: approval, at: step)
    }
}

extension CockpitExecution {
    func start(plan: CockpitPlan, approval: CockpitApproval, step: Int, recovering: CockpitRun? = nil,
               recoveryMode: RecoveryMode = .normal) async throws {
        try Task.checkCancellation()
        guard !starting, worker == nil else { throw Failure.alreadyRunning }
        let launch = CockpitLaunch(plan: plan, approval: approval, step: step, recovering: recovering, mode: recoveryMode)
        guard approval.permits(plan), launch.permitsStep else { throw Failure.approval }
        starting = true
        resetForStart()
        defer { starting = false }
        let initial = try launch.initialRun()
        if case .verifiedCompleted = recoveryMode, initial.status == .finished {
            try await save(initial)
            adopt(initial)
            error = nil
            return
        }
        // The prior results are read from the run after the recovery was applied to it.
        let temporalPlan = try CockpitTemporalPlan(plan, prior: recovering == nil ? [] : initial.results)
        try await save(initial)
        adopt(initial)
        fileUnderItsFeature(initial)
        // A run taken up after the app was closed has attempts nobody measured; their sessions' logs are read while they exist.
        if recovering != nil { startInBackground { await $0.measureAttemptsEndedWithoutTheApp() } }
        prepareCoordinator()
        try await runOnCoordinator(temporalPlan, step: step, kept: initial.keptMembers, recovering: recovering)
    }

    /// What a run made for a feature uses is that feature's work: the usage ledger counts the run's steps and the calls made
    /// for it under the feature, on a feature's own screen and in every breakdown by task.
    private func fileUnderItsFeature(_ run: CockpitRun) {
        guard let feature = run.plan.feature else { return }
        AssistantUsage.ledger.file(.cockpit(run: run.id.uuidString), of: AssistantUsage.project(root), under: .feature(feature.slug))
    }

    private func resetForStart() {
        shutdownRequested = false
        userRequestedStopOrPause = false
        unexpectedInterruptionNotified = false
        stepEvidence = CockpitStepEvidenceLog()
        pendingSubstitution = nil
    }

    /// Takes the saved run as the one this execution shows.
    private func adopt(_ run: CockpitRun) {
        record = run
        liveCuts = run.switches ?? CockpitLiveSwitches()
        liveNotes = run.notes ?? []
    }

    private func prepareCoordinator() {
        state = nil
        loggedStatus = "running"; lastActivity = nil
        limitNotice = nil; limitReason = nil
        workflowID = "cockpit-" + UUID().uuidString.lowercased()
        queue = "cockpit-" + UUID().uuidString.lowercased()
    }

    /// Connects the host, starts the workflow, approves it and begins to watch it. `kept`: a group continued after an interruption
    /// keeps the members that passed (REQ-006).
    private func runOnCoordinator(_ plan: CockpitTemporalPlan, step: Int, kept: [String], recovering: CockpitRun?) async throws {
        var approvalMayHaveBeenSent = false
        do {
            try Task.checkCancellation()
            let bridge = try makeBridge()
            self.bridge = bridge
            try await startWorker(socket: bridge.path)
            try ensureStartContinues()
            _ = try await request("start", plan: plan)
            try ensureStartContinues()
            approvalMayHaveBeenSent = true
            _ = try await request("approve", approval: CockpitTemporalApproval(fingerprint: plan.fingerprint, step: step,
                                                                               kept: kept.isEmpty ? nil : kept))
            try ensureStartContinues()
            error = nil
            startPolling()
        } catch {
            await abandonStart(recovering: recovering, approvalMayHaveBeenSent: approvalMayHaveBeenSent)
            throw error
        }
    }

    private func ensureStartContinues() throws {
        guard !shutdownRequested, !Task.isCancelled else { throw CancellationError() }
    }

    private func abandonStart(recovering: CockpitRun?, approvalMayHaveBeenSent: Bool) async {
        if var run = record {
            if approvalMayHaveBeenSent { run.prepareAfterRestart(appClosed: shutdownRequested) }
            else if let recovering { run = recovering }
            else { run.stop() }
            do {
                try await save(run)
            } catch {
                // The start's own error is what the caller gets; the run on screen still shows how it ended.
                AppLog.store.error("The run of a failed start could not be saved: \(error.localizedDescription)")
            }
            record = run
        }
        releaseWorker()
    }

    // MARK: - The host's side of a step

    private func makeBridge() throws -> CockpitHostBridge {
        let handler = self.handler
        return try CockpitHostBridge { [weak self] task in
            await self?.retryBegan(task)
            if let blocked = await self?.stepBegan(task) {
                return CockpitHostReply(result: CockpitHostResult(passed: false, detail: "", build: ""), error: blocked)
            }
            var reply = await handler(task)
            await self?.stepEnded(task)
            guard reply.error.isEmpty else { return reply }
            reply.result.noteContinuation(of: task)
            guard let self else { return CockpitHostReply(result: reply.result, error: "The step result could not be saved.") }
            return await self.persisted(reply, of: task)
        }
    }

    /// The reply once its result is saved; one that says so when it could not be.
    private func persisted(_ reply: CockpitHostReply, of task: CockpitHostTask) async -> CockpitHostReply {
        guard let stepID = UUID(uuidString: task.step.id) else {
            return CockpitHostReply(result: reply.result, error: "The step result could not be saved.")
        }
        do {
            try await saveHostResult(reply.result, stepID: stepID, planFingerprint: task.planFingerprint, recoveryAttempt: task.recoveryAttempt)
            return reply
        } catch {
            return CockpitHostReply(result: reply.result, error: "The step result could not be saved; execution was interrupted.")
        }
    }

    // MARK: - Watching the coordinator

    private func startPolling() {
        poll = Task { [weak self] in
            while !Task.isCancelled, let self {
                guard let pause = await self.pollCoordinator() else { return }
                try? await Task.sleep(nanoseconds: pause)
            }
        }
    }

    /// One look at the coordinator: how long to wait before the next, or nil when there is nothing more to watch.
    private func pollCoordinator() async -> UInt64? {
        guard worker?.isRunning == true else {
            await noteWorkerStopped()
            return nil
        }
        do {
            let data = try await request("state")
            let state = try JSONDecoder().decode(CockpitExecutionState.self, from: data)
            guard try await follow(state) else { return 200_000_000 }
            if self.state != state { self.state = state }
            if state.status == "stopped" || state.status == "finished" { releaseWorker(); return nil }
        } catch {
            self.error = error.localizedDescription
        }
        return 2_000_000_000
    }

    private func noteWorkerStopped() async {
        let message = "The local worker stopped; the current step may have been interrupted."
        error = message
        if var current = record, current.status == .running {
            current.prepareAfterRestart(reason: message, appClosed: shutdownRequested)
            do {
                try await save(current)
            } catch {
                AppLog.store.error("The interrupted run could not be saved: \(error.localizedDescription)")
            }
            record = current
            notifyUnexpectedInterruptionIfNeeded(current)
        }
        releaseWorker()
    }
}

extension CockpitHostResult {
    /// Whether another authorized recovery of the step is planned after this result.
    var plansNextRecovery: Bool { !(nextRecoveryAssignment?.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ?? true) }

    /// The workflow said before the step whether the run goes on after its failure; the record follows it (BUG-130).
    fileprivate mutating func noteContinuation(of task: CockpitHostTask) {
        if !passed, task.continuesAfterFailure == true, pauseForOwner != true, !plansNextRecovery {
            continuedAfterFailure = true
        }
    }
}
