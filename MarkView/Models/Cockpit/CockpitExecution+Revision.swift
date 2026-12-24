import Foundation
#if canImport(MarkViewCore)
import MarkViewCore
#endif

/// Changing the plan of a run that is going: an approved revision or a delegated substitution.
extension CockpitExecution {
    /// Applies an authorized delegated substitution at a safe step boundary and signals Temporal to adopt it via `replan`.
    func applyDelegatedSubstitution(_ substitution: CockpitSubstitutionRecord, plan: CockpitPlan, approval: CockpitApproval,
                                    step: Int, explanation: String) async throws {
        guard worker?.isRunning == true, approval.permits(plan), plan.steps.indices.contains(step) else { throw Failure.unavailable }
        try await waitForSaves()
        guard !mutatingRecord, let next = record else { throw Failure.unavailable }
        mutatingRecord = true
        defer { mutatingRecord = false }
        let current = try CockpitTemporalPlan(next.plan)
        let updated = try CockpitTemporalPlan(plan)
        guard updated.fingerprint != current.fingerprint else { throw Failure.approval }
        let change = PendingSubstitution(record: substitution, plan: plan, approval: approval, step: step,
                                         fingerprint: updated.fingerprint, explanation: explanation)
        let revision = CockpitTemporalRevision(expectedFingerprint: current.fingerprint, plan: updated, step: step)
        if clocks.isIdle {
            // Safe boundary: no in-flight step waiting for `saveHostResult` on `current.fingerprint`.
            try await substituteNow(change, revision: revision, in: next)
        } else {
            try await substituteAtBoundary(change, revision: revision, in: next)
        }
    }

    private func waitForSaves() async throws {
        let deadline = Date().addingTimeInterval(30)
        while mutatingRecord, Date() < deadline {
            try Task.checkCancellation()
            try await Task.sleep(nanoseconds: 50_000_000)
        }
    }

    private func substituteNow(_ change: PendingSubstitution, revision: CockpitTemporalRevision, in run: CockpitRun) async throws {
        var next = run
        guard !shutdownRequested, !Task.isCancelled else { throw CancellationError() }
        _ = try await request("replan", revision: revision)
        guard next.apply(change) else { throw Failure.approval }
        try await save(next)
        record = next
    }

    /// The current step is finishing and `saveHostResult` will still validate the current fingerprint: queues the revision and
    /// applies the substitution record as soon as Temporal adopts it at the step boundary.
    private func substituteAtBoundary(_ change: PendingSubstitution, revision: CockpitTemporalRevision, in run: CockpitRun) async throws {
        var next = run
        guard next.queueRevision(plan: change.plan, approval: change.approval, at: change.step, fingerprint: change.fingerprint) else {
            throw Failure.approval
        }
        try await save(next)
        record = next
        pendingSubstitution = change
        do {
            guard !shutdownRequested, !Task.isCancelled else { throw CancellationError() }
            _ = try await request("replan", revision: revision)
        } catch {
            pendingSubstitution = nil
            await rollBackRevision(reason: error.localizedDescription)
            throw error
        }
    }

    private func rollBackRevision(reason: String) async {
        guard var rollback = record else { return }
        rollback.discardPendingRevision(reason: reason)
        do {
            try await save(rollback)
        } catch {
            // The failed replan is what the caller gets; the run on screen no longer holds the revision.
            AppLog.store.error("The withdrawn substitution could not be saved: \(error.localizedDescription)")
        }
        record = rollback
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
}
