import Foundation
#if canImport(MarkViewCore)
#endif

/// What happens to the steps of a run while it goes: limits, retries, the agents' calls and what the person says.
extension CockpitExecution {
    // MARK: - Reconciliation & Recovery Helpers

    func recordBeforeSnapshot(_ snapshot: CockpitStepAudit.Snapshot, forStep id: String) { stepEvidence.noteSnapshot(snapshot, forStep: id) }
    func recordPreStepDelivery(_ delivery: CockpitDeliveryEvidence, forStep id: String) { stepEvidence.noteDelivery(delivery, forStep: id) }
    func recordStepSideEffects(_ hadSideEffects: Bool, forStep id: String) { stepEvidence.noteSideEffects(hadSideEffects, forStep: id) }
    func triedRemedies(forStep id: String) -> [String] { stepEvidence.triedRemedies[id] ?? [] }
    func recordTriedRemedy(_ assignment: String, forStep id: String) { stepEvidence.noteTriedRemedy(assignment, forStep: id) }
    func preStepSnapshot(forStep id: String) -> CockpitStepAudit.Snapshot? { stepEvidence.snapshots[id] }
    func preStepDelivery(forStep id: String) -> CockpitDeliveryEvidence? { stepEvidence.deliveries[id] }
    func hadSideEffects(forStep id: String) -> Bool { stepEvidence.sideEffects[id] ?? false }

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

    // MARK: - Limits

    /// Seconds the run's agents have worked, including the steps that are running now; a group counts once, by the clock (DEC-003).
    var usedSeconds: Double { (record?.activeSeconds ?? 0) + clocks.busySeconds(at: ProcessInfo.processInfo.systemUptime) }

    /// Fix cycles the run has used, including the running steps'.
    var usedFixCycles: Int { (record?.fixCyclesUsed ?? 0) + clocks.cycles }

    /// The coordinator runs a failed step again (Retry), resumes a boundary-paused step (Resume), or immediately adopts an
    /// approved revision: keep the record in sync before the step finishes so `saveProgress` and `saveHostResult` find the
    /// running step under the matching plan fingerprint.
    func retryBegan(_ task: CockpitHostTask) async {
        if let pendingSub = pendingSubstitution, pendingSub.fingerprint == task.planFingerprint {
            pendingSubstitution = nil
            await updateRecord({ _ = $0.apply(pendingSub) }, failure: "The delegated substitution could not be saved")
            return
        }
        let stepID = UUID(uuidString: task.step.id)
        await updateRecord({ run in
            if run.pendingRevision?.fingerprint == task.planFingerprint {
                _ = run.applyRevision(fingerprint: task.planFingerprint)
                return
            }
            guard let currentFingerprint = try? CockpitTemporalPlan(run.plan).fingerprint,
                  currentFingerprint == task.planFingerprint,
                  let id = stepID, run.status == .paused else { return }
            if run.currentMembers.contains(where: { run.steps[$0].stepID == id && run.steps[$0].status == .failed }) {
                _ = run.retryFailedStep()
            } else if run.currentMembers.contains(where: { run.steps[$0].stepID == id && run.steps[$0].status == .waiting }) {
                _ = run.resumeAtBoundary()
            }
        }, failure: "The resumed step could not be saved")
    }

    /// A step is about to run. Returns the reason when it must not (the run's time is already used up); otherwise starts its clock
    /// and a watch that pauses the step when the time limit is reached. Pausing is the cancel the person's own Pause uses.
    /// Each running step has its own watch over the run's time, which the members of a group share (DEC-003).
    func stepBegan(_ task: CockpitHostTask) async -> String? {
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
            watchLimit(of: id, minutes: minutes, remaining: remaining)
        }
        let attempt = clocks.begin(id, cycleLimit: controls.fixCycleLimit, cyclesBefore: record?.fixCyclesUsed ?? 0, at: now)
        // Every time a step's agent runs passes here, whatever started it: the run keeps each as an attempt of its own (BUG-200).
        let began = Date()
        await updateRecord({ $0.beginAttempt(attempt, of: id, agent: task.step.agent, recoveryAttempt: task.recoveryAttempt, now: began) },
                           failure: "The start of the step's attempt could not be saved")
        return nil
    }

    private func watchLimit(of id: UUID, minutes: Int, remaining: Double) {
        limitWatches[id]?.cancel()
        limitWatches[id] = Task { [weak self] in
            try? await Task.sleep(nanoseconds: UInt64(max(0, remaining) * 1_000_000_000))
            guard !Task.isCancelled else { return }
            await self?.stopStep(reason: Self.timeNotice(minutes))
        }
    }

    /// Step `stepID` asked the person and waits, or has the answer. The run's time stands still while nothing in it works.
    func noteWaiting(_ waits: Bool, stepID: UUID) {
        clocks.setWaiting(waits, stepID, at: ProcessInfo.processInfo.systemUptime)
        if !clocks.isBusy {
            limitWatches.values.forEach { $0.cancel() }
            limitWatches = [:]
        } else if limitWatches.isEmpty, clocks.isRunning(stepID),
                  let minutes = record?.plan.controls.timeLimitMinutes, let remaining = remainingTimeSeconds() {
            watchLimit(of: stepID, minutes: minutes, remaining: remaining)
        }
    }

    /// A step has ended, whatever the way: its fix cycles are added to the run and saved, and when no other step still runs, the time
    /// since the first of them began (a group's wall-clock time, DEC-003). Its attempt ends with what its agent's sessions used.
    func stepEnded(_ task: CockpitHostTask) async {
        guard let id = UUID(uuidString: task.step.id),
              let used = clocks.end(id, at: ProcessInfo.processInfo.systemUptime) else { return }
        let ended = Date()
        limitWatches.removeValue(forKey: id)?.cancel()
        // A fresh task: a step that was cancelled (a limit pause) must still be recorded, and a cancelled task would not wait for the record.
        // task: awaited in place, on purpose: it does not inherit the cancellation of this step, and this call waits for it
        await Task {
            await addUsage(seconds: used.seconds, fixCycles: used.fixCycles)
            await endAttempt(of: id, used, at: ended)
        }.value
    }

    private func addUsage(seconds: Double, fixCycles: Int) async {
        await updateRecord({ $0.addUsage(seconds: seconds, fixCycles: fixCycles) }, failure: "The time and fix cycles this step used could not be saved")
    }

    /// Ends the running attempt of step `stepID` with what its agent's own sessions used, read from the assistant's logs now: the
    /// figure is saved with the run, so it outlives those logs.
    private func endAttempt(of stepID: UUID, _ used: CockpitStepClocks.Ended, at ended: Date) async {
        guard let open = record?.openAttempt(of: stepID) else { return }
        let sessions = used.attempt.sessions
        let usage = await CockpitUsage.measured(agent: open.agent, sessions: sessions, from: open.startedAt, to: ended)
        let end = CockpitAttemptEnd(usage: usage, waitedSeconds: used.waited, sessions: sessions)
        await updateRecord({ $0.endAttempt(of: stepID, end, now: ended) }, failure: "The end of the step's attempt could not be saved")
    }

    /// The program of running step `stepID`'s agent names its session: the calls of the step's attempt are counted by it. It is
    /// saved at once, so an attempt the app is closed under can still be measured.
    func noteSession(_ session: String, stepID: UUID) {
        guard let attempt = clocks.noteSession(session, of: stepID) else { return }
        saveInBackground({ $0.noteSession(session, ofAttempt: attempt) }, failure: "The session of the step's agent could not be saved")
    }

    /// Measures the attempts that ended without the app (it was closed while they ran) from their sessions' logs and saves the
    /// figures with the run. Called when the run goes on in this window.
    func measureAttemptsEndedWithoutTheApp() async {
        for attempt in record?.unmeasuredAttempts ?? [] {
            guard let end = attempt.endedAt,
                  let usage = await CockpitUsage.measured(agent: attempt.agent, sessions: attempt.sessions ?? [],
                                                          from: attempt.startedAt, to: end) else { continue }
            await updateRecord({ $0.setUsage(usage, ofAttempt: attempt.id) }, failure: "The usage of an earlier attempt could not be saved")
        }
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

    /// The gate saw a call of step `stepID`'s agent: a sign of life, and a refusal goes on the timeline.
    func noteGate(tool: String, refusal: String?, stepID: UUID? = nil) {
        let now = Date()
        lastActivity = now
        if let stepID { clocks.noteActivity(stepID, at: now) }
        guard let refusal else { return }
        saveInBackground({ $0.noteRefusal("\(tool) refused: \(refusal)", stepID: stepID) }, failure: "A refusal could not be saved")
    }

    /// Step `stepID`'s agent was asked in its terminal for a report after `quiet` seconds without a call.
    func noteReminder(quiet: TimeInterval, stepID: UUID? = nil) {
        saveInBackground({ $0.noteReminder(minutes: Int(quiet / 60), stepID: stepID) }, failure: "A reminder could not be saved")
    }

    /// The gate saw step `stepID`'s agent move a bug into fixing: `count` such moves in that step.
    func noteFixCycles(fromGate count: Int, stepID: UUID) {
        clocks.noteGate(cycles: count, stepID: stepID)
        checkCycleLimit()
    }

    /// A progress report that lists a fix not seen before in its step is a pass with a fix: one fix cycle.
    func noteReportedFixes(_ progress: CockpitProgress, stepID: UUID) {
        guard clocks.isRunning(stepID) else { return }
        clocks.noteReport(pass: progress.passNumber, fixes: progress.fixes, stepID: stepID)
        checkCycleLimit()
    }

    /// The limit counts the cycles of every running step: a group's members share it.
    private func checkCycleLimit() {
        guard let limit = clocks.cycleLimit, !clocks.isIdle, usedFixCycles > limit else { return }
        let text = "Fix cycle limit reached: \(limit) cycle\(limit == 1 ? "" : "s") allowed and another one started. "
            + "Raise the limit, propose the plan again and continue from the interrupted step."
        startInBackground { await $0.stopStep(reason: text) }
    }

    private func stopStep(reason: String) async {
        guard limitReason == nil, worker != nil else { return }
        limitReason = reason; limitNotice = reason
        await updateRecord({ $0.noteLimit(reason) }, failure: "The limit notice could not be saved")
        await requestPause()
    }

    private static func timeNotice(_ minutes: Int) -> String {
        "Time limit reached: the agents of this run have worked the \(minutes) minutes allowed. "
            + "Raise the limit, propose the plan again and continue from the interrupted step."
    }
}
