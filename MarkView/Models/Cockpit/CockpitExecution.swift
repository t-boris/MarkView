import Foundation
#if canImport(MarkViewCore)
import MarkViewCore
#endif

struct CockpitExecutionState: Decodable, Equatable {
    var status: String
    var current: Int
    var reason: String
    var neededInput: String?
    var recoveryAttempts: Int?
    var fingerprint: String
    var pendingFingerprint: String
    var results: [CockpitHostEntry]
}

/// Owns the worker and host connection for a single reviewed execution.
@MainActor
final class CockpitExecution: ObservableObject {
    enum Failure: LocalizedError {
        case alreadyRunning, approval, unavailable, prerequisiteRequired(String)
        var errorDescription: String? {
            switch self {
            case .alreadyRunning: return "An execution is already active."
            case .approval: return "The exact plan and selected starting step must be approved."
            case .unavailable: return "The execution is unavailable."
            case .prerequisiteRequired(let message): return message
            }
        }
    }

    enum RecoveryMode: Equatable, Sendable {
        case normal
        case managed(explanation: String?)
        case verifiedCompleted(stepID: UUID, evidence: String, build: String, explanation: String)
        case verifiedCleanRetry(evidence: String, explanation: String)
        case approvedWrite(actionSummary: String)
    }

    private struct PendingSubstitution {
        var record: CockpitSubstitutionRecord
        var plan: CockpitPlan
        var approval: CockpitApproval
        var step: Int
        var fingerprint: String
        var explanation: String
    }

    @Published private(set) var state: CockpitExecutionState?
    @Published private(set) var error: String?
    private let service: CockpitService
    private let root: URL
    private let handler: @Sendable (CockpitHostTask) async -> CockpitHostReply
    private var bridge: CockpitHostBridge?
    private var worker: CockpitChild?
    private var endpoint: CockpitEndpoint?
    private var workflowID = ""
    private var queue = ""
    private var poll: Task<Void, Never>?
    private var starting = false
    private var shutdownRequested = false
    private var userRequestedStopOrPause = false
    private var unexpectedInterruptionNotified = false
    private var mutatingRecord = false
    private var preStepSnapshots: [String: CockpitStepAudit.Snapshot] = [:]
    private var preStepDeliveries: [String: CockpitDeliveryEvidence] = [:]
    private var stepSideEffectFlags: [String: Bool] = [:]
    private var triedRemediesByStep: [String: [String]] = [:]
    private var pendingSubstitution: PendingSubstitution?
    /// Fired once when an unexpected interruption occurs while MarkView remains open (not user pause/stop, shutdown, or limit).
    private let onUnexpectedInterruption: (@MainActor (CockpitRun) -> Void)?
    /// The run as saved: the timeline, the steps' times and results. Published, so the run screen follows it.
    @Published private(set) var record: CockpitRun? { didSet { supervisorLog = record?.exchanges ?? [] } }
    /// The coordinator's status as last put on the timeline, so a pause or a resume is logged once.
    private var loggedStatus: String?
    /// The last time a running step's agent called a MarkView tool: a sign of life too small to save each time, for the run and for
    /// each step (a group's members are quiet each on their own, REQ-004).
    private var lastActivity: Date?
    private(set) var stepActivity: [UUID: Date] = [:]
    /// What the supervisor answered the step agents in this run, for the run view.
    @Published private(set) var supervisorLog: [CockpitSupervisorExchange] = []
    /// Set when a limit stopped the running step, so the run's pause says why; shown while the run is open.
    @Published private(set) var limitNotice: String?
    /// What the person has switched off during this run (DEC-028). The gate and the supervisor read it on every call, so a cut bites at
    /// once; the run's record keeps it too, so it survives a restart. It can only remove what the approved plan allows.
    @Published private(set) var liveCuts = CockpitLiveSwitches()
    /// What the person told the supervisor during this run, newest last; the supervisor and the next step's briefing read it.
    @Published private(set) var liveNotes: [CockpitCuratorNote] = []
    private var limitReason: String?
    /// One time-limit watch per running step (REQ-006); each sleeps until the run's time would run out.
    private var limitWatches: [UUID: Task<Void, Never>] = [:]
    /// The saves and the stop of a step this run starts without making its caller wait (a lever, a note, a refusal, a limit): they end
    /// with `shutdown()`, and none is started after it.
    private let background = TaskBag()
    /// The running steps (a group's members run at once): when each began (monotonic seconds) and what it has used of the fix cycle
    /// limit. `busySince` is when the first of them began: a group adds its wall-clock time to the run, not the sum (DEC-003).
    private var stepClocks: [UUID: TimeInterval] = [:]
    private var meters: [UUID: CockpitStepMeter] = [:]
    private var busySince: TimeInterval?
    var isActive: Bool { starting || worker != nil }
    var runID: UUID? { record?.id }
    /// When the run last showed a sign of life: a report, a question, a refused or an allowed MarkView call. What "no report for N minutes" counts from.
    var lastSignal: Date? { [record?.lastSignal, lastActivity].compactMap { $0 }.max() }
    func stepStatus(_ id: UUID) -> String? { record?.steps.first(where: { $0.stepID == id })?.status.rawValue }

    init(root: URL, service: CockpitService,
         onUnexpectedInterruption: (@MainActor (CockpitRun) -> Void)? = nil,
         handler: @escaping @Sendable (CockpitHostTask) async -> CockpitHostReply) {
        self.root = root
        self.service = service
        self.onUnexpectedInterruption = onUnexpectedInterruption
        self.handler = handler
    }

    func start(plan: CockpitPlan, approval: CockpitApproval, step: Int, recovering: CockpitRun? = nil,
               recoveryMode: RecoveryMode = .normal) async throws {
        try Task.checkCancellation()
        guard !starting, worker == nil else { throw Failure.alreadyRunning }
        let allowFinishedIndex: Bool
        if case .verifiedCompleted = recoveryMode { allowFinishedIndex = step == plan.steps.count } else { allowFinishedIndex = false }
        guard approval.permits(plan), plan.steps.indices.contains(step) || allowFinishedIndex else { throw Failure.approval }
        starting = true
        shutdownRequested = false
        userRequestedStopOrPause = false
        unexpectedInterruptionNotified = false
        preStepSnapshots = [:]
        preStepDeliveries = [:]
        stepSideEffectFlags = [:]
        triedRemediesByStep = [:]
        pendingSubstitution = nil
        defer { starting = false }
        var initial = recovering ?? CockpitRun(plan: plan)
        switch recoveryMode {
        case .verifiedCompleted(let stepID, let evidence, let build, let explanation):
            guard recovering != nil,
                  initial.creditVerifiedInterruptedStep(stepID: stepID, evidence: evidence, build: build, nextIndex: step, explanation: explanation) else {
                throw Failure.approval
            }
            if initial.status == .finished {
                try await save(initial)
                record = initial
                liveCuts = initial.switches ?? CockpitLiveSwitches()
                liveNotes = initial.notes ?? []
                error = nil
                return
            }
        case .verifiedCleanRetry(let evidence, let explanation):
            guard recovering != nil,
                  initial.retryVerifiedCleanInterruptedStep(at: step, evidence: evidence, explanation: explanation) else {
                throw Failure.approval
            }
        case .managed(let explanation):
            guard recovering != nil, initial.plan.feature != nil, initial.plan == plan,
                  initial.continueManaged(at: step, explanation: explanation) else {
                throw Failure.approval
            }
        case .approvedWrite(let actionSummary):
            guard recovering != nil,
                  initial.resumeWithApprovedWrite(plan: plan, approval: approval, at: step, actionSummary: actionSummary) else {
                throw Failure.approval
            }
        case .normal:
            if let recovering, recovering.plan.feature != nil, recovering.plan == plan {
                // A managed run continues its own approved plan from the step evidence selected (DEC-027).
                guard initial.continueManaged(at: step) else { throw Failure.approval }
            } else if recovering != nil {
                guard initial.continueAfterInterruption(plan: plan, approval: approval, at: step) else { throw Failure.approval }
            } else {
                guard initial.start(approval: approval, at: step) else { throw Failure.approval }
            }
        }
        let temporalPlan = try CockpitTemporalPlan(plan, prior: recovering == nil ? [] : initial.results)
        try await save(initial)
        record = initial
        liveCuts = initial.switches ?? CockpitLiveSwitches()
        liveNotes = initial.notes ?? []
        state = nil
        loggedStatus = "running"; lastActivity = nil
        limitNotice = nil; limitReason = nil
        workflowID = "cockpit-" + UUID().uuidString.lowercased()
        queue = "cockpit-" + UUID().uuidString.lowercased()
        var approvalMayHaveBeenSent = false
        do {
            try Task.checkCancellation()
            let handler = self.handler
            let bridge = try CockpitHostBridge { [weak self] task in
                await self?.retryBegan(task)
                if let blocked = await self?.stepBegan(task) {
                    return CockpitHostReply(result: CockpitHostResult(passed: false, detail: "", build: ""), error: blocked)
                }
                var reply = await handler(task)
                await self?.stepEnded(task)
                guard reply.error.isEmpty else { return reply }
                // The workflow said before the step whether the run goes on after its failure; the record follows it (BUG-130).
                let hasNextRecovery = !(reply.result.nextRecoveryAssignment?.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ?? true)
                if !reply.result.passed, task.continuesAfterFailure == true, reply.result.pauseForOwner != true, !hasNextRecovery {
                    reply.result.continuedAfterFailure = true
                }
                guard let self, let stepID = UUID(uuidString: task.step.id) else {
                    return CockpitHostReply(result: reply.result, error: "The step result could not be saved.")
                }
                do {
                    try await self.saveHostResult(reply.result, stepID: stepID, planFingerprint: task.planFingerprint, recoveryAttempt: task.recoveryAttempt)
                    return reply
                } catch {
                    return CockpitHostReply(result: reply.result, error: "The step result could not be saved; execution was interrupted.")
                }
            }
            self.bridge = bridge
            endpoint = try await service.start()
            guard !shutdownRequested, !Task.isCancelled else { throw CancellationError() }
            worker = try await service.worker(socket: bridge.path, queue: queue)
            guard !shutdownRequested, !Task.isCancelled else { throw CancellationError() }
            _ = try await request("start", plan: temporalPlan)
            guard !shutdownRequested, !Task.isCancelled else { throw CancellationError() }
            approvalMayHaveBeenSent = true
            // A group continued after an interruption keeps the members that passed (REQ-006).
            let kept = initial.keptMembers
            _ = try await request("approve", approval: CockpitTemporalApproval(fingerprint: temporalPlan.fingerprint, step: step,
                                                                                 kept: kept.isEmpty ? nil : kept))
            guard !shutdownRequested, !Task.isCancelled else { throw CancellationError() }
            error = nil
            poll = Task { [weak self] in
                while !Task.isCancelled, let self {
                    guard self.worker?.isRunning == true else {
                        let message = "The local worker stopped; the current step may have been interrupted."
                        self.error = message
                        if var current = self.record, current.status == .running {
                            current.prepareAfterRestart(reason: message, appClosed: self.shutdownRequested)
                            try? await self.save(current)
                            self.record = current
                            self.notifyUnexpectedInterruptionIfNeeded(current)
                        }
                        self.releaseWorker()
                        return
                    }
                    do {
                        let data = try await self.request("state")
                        let state = try JSONDecoder().decode(CockpitExecutionState.self, from: data)
                        guard try await self.record(state) else {
                            try? await Task.sleep(nanoseconds: 200_000_000)
                            continue
                        }
                        if self.state != state { self.state = state }
                        if state.status == "stopped" || state.status == "finished" { self.releaseWorker(); return }
                    } catch {
                        self.error = error.localizedDescription
                    }
                    try? await Task.sleep(nanoseconds: 2_000_000_000)
                }
            }
        } catch {
            if var record {
                if approvalMayHaveBeenSent { record.prepareAfterRestart(appClosed: shutdownRequested) }
                else if let recovering { record = recovering }
                else { record.stop() }
                try? await save(record)
                self.record = record
            }
            releaseWorker()
            throw error
        }
    }

    func control(_ command: String) async throws {
        guard ["pause", "stop", "retry"].contains(command), worker != nil else { throw Failure.unavailable }
        if command == "pause" || command == "stop" {
            userRequestedStopOrPause = true
        } else if command == "retry" {
            userRequestedStopOrPause = false
            unexpectedInterruptionNotified = false
        }
        _ = try await request("control", command: command)
    }

    // MARK: - Reconciliation & Recovery Helpers

    func recordBeforeSnapshot(_ snapshot: CockpitStepAudit.Snapshot, forStep id: String) {
        preStepSnapshots[id] = snapshot
        stepSideEffectFlags[id] = false
    }

    func recordPreStepDelivery(_ delivery: CockpitDeliveryEvidence, forStep id: String) {
        preStepDeliveries[id] = delivery
    }

    func recordStepSideEffects(_ hadSideEffects: Bool, forStep id: String) {
        stepSideEffectFlags[id] = (stepSideEffectFlags[id] ?? false) || hadSideEffects
    }

    func triedRemedies(forStep id: String) -> [String] {
        triedRemediesByStep[id] ?? []
    }

    func recordTriedRemedy(_ assignment: String, forStep id: String) {
        let trimmed = assignment.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        var existing = triedRemediesByStep[id] ?? []
        if !existing.contains(trimmed) {
            existing.append(trimmed)
            triedRemediesByStep[id] = existing
        }
    }

    func preStepSnapshot(forStep id: String) -> CockpitStepAudit.Snapshot? {
        preStepSnapshots[id]
    }

    func preStepDelivery(forStep id: String) -> CockpitDeliveryEvidence? {
        preStepDeliveries[id]
    }

    func hadSideEffects(forStep id: String) -> Bool {
        stepSideEffectFlags[id] ?? false
    }

    func remainingTimeSeconds() -> Double? {
        guard let minutes = record?.plan.controls.timeLimitMinutes else { return nil }
        return CockpitStepMeter.remainingSeconds(limitMinutes: minutes, used: usedSeconds)
    }

    func remainingFixCycles() -> Int? {
        guard let limit = record?.plan.controls.fixCycleLimit else { return nil }
        return limit - usedFixCycles
    }

    func setPauseHandoff(_ handoff: CockpitPauseHandoff) {
        if !mutatingRecord, var current = record {
            current.setPauseHandoff(handoff)
            record = current
        }
        saveInBackground({ $0.setPauseHandoff(handoff) }, failure: "The pause handoff could not be saved")
    }

    func setPendingWriteApproval(_ request: CockpitPendingWriteApproval?) {
        if !mutatingRecord, var current = record {
            current.setPendingWriteApproval(request)
            record = current
        }
        saveInBackground({ $0.setPendingWriteApproval(request) }, failure: "The pending write approval could not be saved")
    }

    func decidePendingWriteApproval(approved: Bool) async {
        await updateRecord({ $0.decidePendingWriteApproval(approved: approved) }, failure: "The write approval decision could not be saved")
    }

    /// Applies an authorized delegated substitution at a safe step boundary and signals Temporal to adopt it via `replan`.
    func applyDelegatedSubstitution(_ substitution: CockpitSubstitutionRecord, plan: CockpitPlan, approval: CockpitApproval,
                                    step: Int, explanation: String) async throws {
        guard worker?.isRunning == true, approval.permits(plan), plan.steps.indices.contains(step) else { throw Failure.unavailable }
        let deadline = Date().addingTimeInterval(30)
        while mutatingRecord, Date() < deadline {
            try Task.checkCancellation()
            try await Task.sleep(nanoseconds: 50_000_000)
        }
        guard !mutatingRecord, var next = record else { throw Failure.unavailable }
        mutatingRecord = true
        defer { mutatingRecord = false }
        let current = try CockpitTemporalPlan(next.plan)
        let updated = try CockpitTemporalPlan(plan)
        guard updated.fingerprint != current.fingerprint else { throw Failure.approval }

        if stepClocks.isEmpty {
            // Safe boundary: no in-flight step waiting for `saveHostResult` on `current.fingerprint`.
            guard !shutdownRequested, !Task.isCancelled else { throw CancellationError() }
            _ = try await request("replan", revision: CockpitTemporalRevision(expectedFingerprint: current.fingerprint, plan: updated, step: step))
            guard next.applyDelegatedSubstitution(substitution, plan: plan, approval: approval, at: step, explanation: explanation) else {
                throw Failure.approval
            }
            try await save(next)
            record = next
        } else {
            // Current step is finishing and `saveHostResult` will still validate `current.fingerprint`.
            // Queue the revision and apply the substitution record as soon as Temporal adopts it at the step boundary.
            guard next.queueRevision(plan: plan, approval: approval, at: step, fingerprint: updated.fingerprint) else {
                throw Failure.approval
            }
            try await save(next)
            record = next
            pendingSubstitution = PendingSubstitution(
                record: substitution,
                plan: plan,
                approval: approval,
                step: step,
                fingerprint: updated.fingerprint,
                explanation: explanation
            )
            do {
                guard !shutdownRequested, !Task.isCancelled else { throw CancellationError() }
                _ = try await request("replan", revision: CockpitTemporalRevision(expectedFingerprint: current.fingerprint, plan: updated, step: step))
            } catch {
                pendingSubstitution = nil
                if var rollback = record {
                    rollback.discardPendingRevision(reason: error.localizedDescription)
                    try? await save(rollback)
                    record = rollback
                }
                throw error
            }
        }
    }

    private func notifyUnexpectedInterruptionIfNeeded(_ savedRecord: CockpitRun) {
        guard !unexpectedInterruptionNotified,
              !shutdownRequested,
              !userRequestedStopOrPause,
              limitReason == nil,
              savedRecord.interruptedByAppClose != true else { return }
        unexpectedInterruptionNotified = true
        onUnexpectedInterruption?(savedRecord)
    }

    func saveProgress(_ progress: CockpitProgress, stepID: UUID, planFingerprint: String) async throws {
        noteReportedFixes(progress, stepID: stepID)
        try await waitForRecord(planFingerprint: planFingerprint)
        mutatingRecord = true
        defer { mutatingRecord = false }
        guard var next = record, (try CockpitTemporalPlan(next.plan).fingerprint) == planFingerprint,
              next.recordProgress(progress, stepID: stepID) else { throw Failure.unavailable }
        do { try await save(next); record = next }
        catch {
            _ = try? await request("control", command: "pause")
            throw error
        }
    }

    /// Persist a finished step before acknowledging it to Temporal, so no later step can
    /// begin while its predecessor's known result exists only in workflow memory.
    func saveHostResult(_ result: CockpitHostResult, stepID: UUID, planFingerprint: String, recoveryAttempt: Int? = nil) async throws {
        try await waitForRecord(planFingerprint: planFingerprint)
        mutatingRecord = true
        defer { mutatingRecord = false }
        let nextRecoveryPlanned = !(result.nextRecoveryAssignment?.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ?? true)
        guard var next = record, (try CockpitTemporalPlan(next.plan).fingerprint) == planFingerprint,
              next.complete(stepID: stepID, passed: result.passed, detail: result.detail, build: result.build,
                            scenarioID: result.scenarioID, qaRunID: result.qaRunID, progress: result.progress,
                            neededInput: result.neededInput, recoveryAttempt: recoveryAttempt ?? result.recoveryAttempt,
                            continuedAfterFailure: result.continuedAfterFailure == true,
                            nextRecoveryPlanned: nextRecoveryPlanned,
                            failureCause: result.failureCause,
                            pauseForOwner: result.pauseForOwner == true) else { throw Failure.unavailable }
        if let stepIndex = next.plan.steps.firstIndex(where: { $0.id == stepID }) {
            let stepRecord = next.steps.indices.contains(stepIndex) ? next.steps[stepIndex] : nil
            let telemetry = CockpitRunTelemetry.snapshotStep(step: next.plan.steps[stepIndex], record: stepRecord, run: next)
            next.recordStepTelemetry(telemetry)
        }
        try await save(next)
        record = next
    }

    private func waitForRecord(planFingerprint: String) async throws {
        let deadline = Date().addingTimeInterval(30)
        while true {
            try Task.checkCancellation()
            guard Date() < deadline, !shutdownRequested, worker?.isRunning == true else { throw Failure.unavailable }
            if !mutatingRecord, let record {
                let current = try CockpitTemporalPlan(record.plan).fingerprint
                if current == planFingerprint { break }
                if record.pendingRevision?.fingerprint != planFingerprint { throw Failure.unavailable }
            }
            try await Task.sleep(nanoseconds: 200_000_000)
        }
    }

    func replan(_ plan: CockpitPlan, approval: CockpitApproval, step: Int) async throws {
        guard !mutatingRecord, worker?.isRunning == true, let state, ["running", "paused"].contains(state.status), var next = record,
              approval.permits(plan), plan.steps.indices.contains(step) else { throw Failure.unavailable }
        mutatingRecord = true
        defer { mutatingRecord = false }
        let current = try CockpitTemporalPlan(next.plan)
        let updated = try CockpitTemporalPlan(plan)
        guard current.fingerprint == state.fingerprint, updated.fingerprint != current.fingerprint else { throw Failure.approval }
        if let blocker = next.revisionPrerequisiteBlocker(plan: plan, startingAt: step) {
            throw Failure.prerequisiteRequired(blocker)
        }
        if let pending = next.pendingRevision {
            guard pending.plan == plan, pending.approval == approval, pending.step == step, pending.fingerprint == updated.fingerprint else { throw Failure.unavailable }
        } else {
            guard next.queueRevision(plan: plan, approval: approval, at: step, fingerprint: updated.fingerprint) else { throw Failure.approval }
            try await save(next)
            record = next
        }
        guard !shutdownRequested, !Task.isCancelled else { throw CancellationError() }
        do {
            _ = try await request("replan", revision: CockpitTemporalRevision(expectedFingerprint: current.fingerprint, plan: updated, step: step))
        } catch {
            await withdrawUndeliveredRevision(updated.fingerprint)
            throw error
        }
    }

    /// A replan request failed. The revision stays pending only when the coordinator's state shows it has it anyway (the signal
    /// arrived and only the answer was lost); otherwise it is withdrawn, so that it does not hold back every later revision (BUG-142).
    private func withdrawUndeliveredRevision(_ fingerprint: String) async {
        do {
            let state = try JSONDecoder().decode(CockpitExecutionState.self, from: try await request("state"))
            if state.pendingFingerprint == fingerprint || state.fingerprint == fingerprint { return }
        } catch {
            // The coordinator cannot be asked either, so nothing shows that it has the revision.
            AppLog.store.notice("The coordinator's state is unavailable after a failed replan: \(error.localizedDescription, privacy: .public)")
        }
        guard var next = record, next.withdrawRevision(fingerprint: fingerprint) else { return }
        do {
            try await save(next)
            record = next
        } catch {
            AppLog.store.error("An approved revision the coordinator did not get could not be withdrawn: \(error.localizedDescription, privacy: .public)")
        }
    }

    // MARK: - Limits

    /// Seconds the run's agents have worked, including the steps that are running now; a group counts once, by the clock (DEC-003).
    var usedSeconds: Double {
        (record?.activeSeconds ?? 0) + (busySince.map { ProcessInfo.processInfo.systemUptime - $0 } ?? 0)
    }

    /// Fix cycles the run has used, including the running steps'.
    var usedFixCycles: Int { (record?.fixCyclesUsed ?? 0) + meters.values.reduce(0) { $0 + $1.stepCycles } }

    /// The coordinator runs a failed step again (Retry) or immediately adopts an approved revision: keep the record in sync before
    /// the step finishes so `saveHostResult` finds the running step under the matching plan fingerprint.
    private func retryBegan(_ task: CockpitHostTask) async {
        guard let record else { return }
        if let pendingSub = pendingSubstitution, pendingSub.fingerprint == task.planFingerprint {
            pendingSubstitution = nil
            await updateRecord({
                _ = $0.applyDelegatedSubstitution(pendingSub.record, plan: pendingSub.plan, approval: pendingSub.approval,
                                                  at: pendingSub.step, explanation: pendingSub.explanation)
            }, failure: "The delegated substitution could not be saved")
            return
        }
        if record.pendingRevision?.fingerprint == task.planFingerprint {
            await updateRecord({ _ = $0.applyRevision(fingerprint: task.planFingerprint) }, failure: "The approved revision could not be saved")
            return
        }
        // In a group the first retried member to arrive retries every failed member, as the workflow runs them again.
        guard let currentFingerprint = try? CockpitTemporalPlan(record.plan).fingerprint, currentFingerprint == task.planFingerprint,
              let id = UUID(uuidString: task.step.id), record.status == .paused,
              record.currentMembers.contains(where: { record.steps[$0].stepID == id && record.steps[$0].status == .failed }) else { return }
        await updateRecord({ _ = $0.retryFailedStep() }, failure: "The retried step could not be saved")
    }

    /// A step is about to run. Returns the reason when it must not (the run's time is already used up); otherwise starts its clock
    /// and a watch that pauses the step when the time limit is reached. Pausing is the cancel the person's own Pause uses.
    /// Each running step has its own watch over the run's time, which the members of a group share (DEC-003).
    private func stepBegan(_ task: CockpitHostTask) -> String? {
        guard let id = UUID(uuidString: task.step.id) else { return nil }
        let controls = CockpitControls(storedJSON: task.controls)
        let now = ProcessInfo.processInfo.systemUptime
        if let minutes = controls.timeLimitMinutes,
           let remaining = CockpitStepMeter.remainingSeconds(limitMinutes: minutes, used: usedSeconds) {
            guard remaining > 0 else {
                let text = Self.timeNotice(minutes)
                limitReason = text; limitNotice = text
                saveInBackground({ $0.noteLimit(text) }, failure: "The limit notice could not be saved")
                return text
            }
            limitWatches[id]?.cancel()
            limitWatches[id] = Task { [weak self] in
                try? await Task.sleep(nanoseconds: UInt64(remaining * 1_000_000_000))
                guard !Task.isCancelled else { return }
                await self?.stopStep(reason: Self.timeNotice(minutes))
            }
        }
        meters[id] = CockpitStepMeter(cycleLimit: controls.fixCycleLimit, cyclesBefore: record?.fixCyclesUsed ?? 0)
        stepClocks[id] = now
        if busySince == nil { busySince = now }
        return nil
    }

    /// A step has ended, whatever the way: its fix cycles are added to the run and saved, and when no other step still runs, the time
    /// since the first of them began (a group's wall-clock time, DEC-003).
    private func stepEnded(_ task: CockpitHostTask) async {
        guard let id = UUID(uuidString: task.step.id), stepClocks.removeValue(forKey: id) != nil else { return }
        limitWatches.removeValue(forKey: id)?.cancel()
        let cycles = meters.removeValue(forKey: id)?.stepCycles ?? 0
        stepActivity[id] = nil
        var seconds = 0.0
        if stepClocks.isEmpty, let since = busySince {
            seconds = ProcessInfo.processInfo.systemUptime - since
            busySince = nil
        }
        // A fresh task: a step that was cancelled (a limit pause) must still be recorded, and a cancelled task would not wait for the record.
        // task: awaited in place, on purpose: it does not inherit the cancellation of this step, and this call waits for it
        await Task { await addUsage(seconds: seconds, fixCycles: cycles) }.value
    }

    private func addUsage(seconds: Double, fixCycles: Int) async {
        await updateRecord({ $0.addUsage(seconds: seconds, fixCycles: fixCycles) }, failure: "The time and fix cycles this step used could not be saved")
    }

    /// A managed run's own state changed (a decision, a finding, an external completion, a process); saved with the run.
    func updateManaged(_ change: @escaping (inout CockpitManagedState) -> Void, event: String? = nil) async {
        await updateRecord({ $0.updateManaged(change, event: event) }, failure: "The run's delivery state could not be saved")
    }

    /// One question of a step agent and the supervisor's answer join the run's log.
    func recordExchange(_ exchange: CockpitSupervisorExchange) async {
        await updateRecord({ $0.addExchange(exchange) }, failure: "A supervisor answer could not be saved")
    }

    /// The person moved a lever. The change applies at once (the gate asks for `liveCuts` on every call) and is saved with the run.
    func setLiveCuts(_ cuts: CockpitLiveSwitches) {
        guard isActive, cuts != liveCuts else { return }
        liveCuts = cuts
        saveInBackground({ $0.setSwitches(self.liveCuts) }, failure: "A lever could not be saved")
    }

    /// The person sent the supervisor a note. It is heard from the next answer on and is in the briefing of the next step; the running
    /// agent is not interrupted.
    func sendNote(_ text: String) {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard isActive, !trimmed.isEmpty else { return }
        let note = CockpitCuratorNote(at: Date(), text: trimmed)
        liveNotes = CockpitCuratorNote.appending(note, to: liveNotes)
        saveInBackground({ $0.addNote(note) }, failure: "A note could not be saved")
    }

    /// The person's conversation with the supervisor changed (talk-to-the-supervisor-of-a-paused-cockpit). `responses` are the person's
    /// direct responses to the failed step, the decisions given to its next attempt: the save is awaited, so the retried step and the
    /// supervisor both hear them at once.
    func changeConversation(_ change: @escaping (inout CockpitConversation) -> Void, responses: [CockpitCuratorNote] = []) async {
        guard isActive else { return }
        for note in responses { liveNotes = CockpitCuratorNote.appending(note, to: liveNotes) }
        await updateRecord({ run in
            run.changeConversation(change)
            for note in responses { run.addNote(note) }
        }, failure: "The conversation with the supervisor could not be saved")
    }

    /// Starts `work` for this run and keeps its task, so that `shutdown()` ends it. Nothing starts once the shutdown was asked for. Each
    /// start has a key of its own: the pieces of work do not replace one another (a limit stop that is running must not be cancelled by
    /// the note that follows it).
    private func startInBackground(_ work: @escaping @MainActor (CockpitExecution) async -> Void) {
        guard !shutdownRequested else { return }
        background.store(Task { await work(self) }, for: UUID().uuidString)
    }

    /// Saves a change to the run without making the caller wait, after the saves already in flight (`updateRecord`).
    private func saveInBackground(_ change: @escaping (inout CockpitRun) -> Void, failure: String) {
        startInBackground { await $0.updateRecord(change, failure: failure) }
    }

    /// Changes the saved run once no other change is in flight, waiting a little for it. A caller that is cancelled while it waits
    /// gives the change up: a cancelled `Task.sleep` returns at once, so waiting on would spin on the main actor.
    private func updateRecord(_ change: (inout CockpitRun) -> Void, failure: String) async {
        let give = Date().addingTimeInterval(30)
        while mutatingRecord, Date() < give {
            guard !Task.isCancelled else { return }
            try? await Task.sleep(nanoseconds: 50_000_000)
        }
        guard !mutatingRecord, var next = record else { return }
        mutatingRecord = true
        defer { mutatingRecord = false }
        change(&next)
        do { try await save(next); record = next }
        catch { self.error = "\(failure): \(error.localizedDescription)" }
    }

    /// The gate saw a call of step `stepID`'s agent: a sign of life, and a refusal goes on the timeline.
    func noteGate(tool: String, refusal: String?, stepID: UUID? = nil) {
        let now = Date()
        lastActivity = now
        if let stepID, stepClocks[stepID] != nil { stepActivity[stepID] = now }
        guard let refusal else { return }
        saveInBackground({ $0.noteRefusal("\(tool) refused: \(refusal)", stepID: stepID) }, failure: "A refusal could not be saved")
    }

    /// Step `stepID`'s agent was asked in its terminal for a report after `quiet` seconds without a call.
    func noteReminder(quiet: TimeInterval, stepID: UUID? = nil) {
        saveInBackground({ $0.noteReminder(minutes: Int(quiet / 60), stepID: stepID) }, failure: "A reminder could not be saved")
    }

    /// The gate saw step `stepID`'s agent move a bug into fixing: `count` such moves in that step.
    func noteFixCycles(fromGate count: Int, stepID: UUID) {
        meters[stepID]?.noteGate(cycles: count)
        checkCycleLimit()
    }

    /// A progress report that lists a fix not seen before in its step is a pass with a fix: one fix cycle.
    private func noteReportedFixes(_ progress: CockpitProgress, stepID: UUID) {
        guard stepClocks[stepID] != nil else { return }
        meters[stepID]?.noteReport(pass: progress.passNumber, fixes: progress.fixes)
        checkCycleLimit()
    }

    /// The limit counts the cycles of every running step: a group's members share it.
    private func checkCycleLimit() {
        guard let limit = meters.values.compactMap(\.cycleLimit).first, !stepClocks.isEmpty, usedFixCycles > limit else { return }
        let text = "Fix cycle limit reached: \(limit) cycle\(limit == 1 ? "" : "s") allowed and another one started. "
            + "Raise the limit, propose the plan again and continue from the interrupted step."
        startInBackground { await $0.stopStep(reason: text) }
    }

    private func stopStep(reason: String) async {
        guard limitReason == nil, worker != nil else { return }
        limitReason = reason; limitNotice = reason
        await updateRecord({ $0.noteLimit(reason) }, failure: "The limit notice could not be saved")
        _ = try? await request("control", command: "pause")
    }

    private static func timeNotice(_ minutes: Int) -> String {
        "Time limit reached: the agents of this run have worked the \(minutes) minutes allowed. "
            + "Raise the limit, propose the plan again and continue from the interrupted step."
    }

    /// Closing a project must disconnect the host and stop its worker immediately.
    func shutdown(appClosing: Bool = true) {
        shutdownRequested = true
        if appClosing, var current = record, current.isUnfinished {
            current.markAppClosed()
            record = current
            try? CockpitRunStore.save(current, root: root)
        }
        poll?.cancel(); poll = nil
        limitWatches.values.forEach { $0.cancel() }; limitWatches = [:]
        background.cancelAll()
        releaseWorker()
    }

    private func request(_ action: String, plan: CockpitTemporalPlan? = nil, approval: CockpitTemporalApproval? = nil, command: String? = nil, revision: CockpitTemporalRevision? = nil) async throws -> Data {
        guard let endpoint else { throw Failure.unavailable }
        return try await service.request(CockpitTemporalRequest(address: endpoint.address, queue: queue, workflowID: workflowID,
            action: action, plan: plan, approval: approval, command: command, tls: endpoint.tls, revision: revision))
    }

    private func releaseWorker() {
        worker?.stop(); worker = nil
        bridge?.stop(); bridge = nil
    }

    private func save(_ record: CockpitRun) async throws {
        let root = root
        try await Task.detached { try CockpitRunStore.save(record, root: root) }.value
    }

    private func record(_ state: CockpitExecutionState) async throws -> Bool {
        guard !mutatingRecord else { return false }
        mutatingRecord = true
        defer { mutatingRecord = false }
        guard var next = record else { throw Failure.unavailable }
        if state.results.count < next.results.count {
            if state.status == "interrupted" { next.prepareAfterRestart(reason: interruptionReason(from: state), appClosed: shutdownRequested) }
            else if state.status == "stopped" { next.stop() }
            else { return false }
            try await save(next)
            record = next
            if state.status == "interrupted" { notifyUnexpectedInterruptionIfNeeded(next) }
            return true
        }
        // The run's own status follows only at a step's end; a pause or a resume the coordinator made goes on the timeline here.
        var seenStatus: String?
        if ["running", "paused"].contains(state.status), state.status != loggedStatus {
            if loggedStatus != nil { next.notePauseState(paused: state.status == "paused", reason: limitReason ?? state.reason) }
            seenStatus = state.status
        }
        for entry in state.results.dropFirst(next.results.count) {
            let current = try CockpitTemporalPlan(next.plan).fingerprint
            if let fingerprint = entry.planFingerprint, !fingerprint.isEmpty, fingerprint != current {
                if let pendingSub = pendingSubstitution, pendingSub.fingerprint == fingerprint {
                    pendingSubstitution = nil
                    guard next.applyDelegatedSubstitution(pendingSub.record, plan: pendingSub.plan, approval: pendingSub.approval,
                                                          at: pendingSub.step, explanation: pendingSub.explanation) else { throw Failure.unavailable }
                } else {
                    guard next.applyRevision(fingerprint: fingerprint) else { throw Failure.unavailable }
                }
            }
            if next.status == .paused { _ = next.retryFailedStep() }
            guard let stepID = UUID(uuidString: entry.stepID) else { throw Failure.unavailable }
            // A member of a group whose result the app saved before the rest of its group ended is in the record already.
            if next.groupResults?.contains(where: { $0.stepID == stepID }) == true { continue }
            let nextRecoveryPlanned = !(entry.result.nextRecoveryAssignment?.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ?? true)
            guard next.complete(stepID: stepID, passed: entry.result.passed, detail: entry.result.detail, build: entry.result.build,
                                scenarioID: entry.result.scenarioID, qaRunID: entry.result.qaRunID, progress: entry.result.progress,
                                neededInput: entry.result.neededInput, recoveryAttempt: entry.result.recoveryAttempt,
                                continuedAfterFailure: entry.result.continuedAfterFailure == true,
                                nextRecoveryPlanned: nextRecoveryPlanned,
                                failureCause: entry.result.failureCause,
                                pauseForOwner: entry.result.pauseForOwner == true) else { throw Failure.unavailable }
        }
        if state.fingerprint != (try CockpitTemporalPlan(next.plan).fingerprint) {
            if let pendingSub = pendingSubstitution, pendingSub.fingerprint == state.fingerprint {
                pendingSubstitution = nil
                guard next.applyDelegatedSubstitution(pendingSub.record, plan: pendingSub.plan, approval: pendingSub.approval,
                                                      at: pendingSub.step, explanation: pendingSub.explanation) else { throw Failure.unavailable }
            } else {
                guard next.applyRevision(fingerprint: state.fingerprint) else { throw Failure.unavailable }
            }
        } else if state.pendingFingerprint.isEmpty, next.pendingRevision != nil, next.isPausedOnFailedStep {
            // The coordinator dropped it: it bypassed a failed prerequisite, or it starts after a step that failed while it waited.
            pendingSubstitution = nil
            next.discardPendingRevision(reason: state.reason)
        }
        if state.status == "interrupted" { next.prepareAfterRestart(reason: interruptionReason(from: state), appClosed: shutdownRequested) }
        if state.status == "stopped" { next.stop() }
        if ["finished", "stopped"].contains(state.status), next.pendingRevision != nil {
            pendingSubstitution = nil
            next.discardPendingRevision(reason: "The run ended before the approved changes were applied.")
        }
        if next != record {
            do { try await save(next) }
            catch {
                // Do not continue unrecorded work when durable history cannot be written.
                _ = try? await request("control", command: "pause")
                throw error
            }
            record = next
        }
        if state.status == "interrupted" { notifyUnexpectedInterruptionIfNeeded(next) }
        if let seenStatus { loggedStatus = seenStatus }
        return true
    }

    private func interruptionReason(from state: CockpitExecutionState) -> String? {
        if let limitReason, !limitReason.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            return limitReason
        }
        let cleaned = Self.humanReadableReason(state.reason)
        return cleaned.isEmpty ? nil : cleaned
    }

    /// Strips internal Temporal activity wrapper prefixes (for example
    /// `activity error (type: cockpit.run-step, ...): host: <message>`) so users see the real cause directly.
    static func humanReadableReason(_ raw: String) -> String {
        var text = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty else { return "" }
        if let hostRange = text.range(of: ": host: ") {
            text = String(text[hostRange.upperBound...]).trimmingCharacters(in: .whitespacesAndNewlines)
        } else if text.hasPrefix("activity error ("), let colonRange = text.range(of: "): ") {
            text = String(text[colonRange.upperBound...]).trimmingCharacters(in: .whitespacesAndNewlines)
            if text.hasPrefix("host: ") {
                text = String(text.dropFirst("host: ".count)).trimmingCharacters(in: .whitespacesAndNewlines)
            }
        }
        return text
    }
}
