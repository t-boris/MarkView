import Foundation
#if canImport(MarkViewCore)
#endif

/// Keeping the saved run in step with what the coordinator and the host report.
extension CockpitExecution {
    func notifyUnexpectedInterruptionIfNeeded(_ savedRecord: CockpitRun) {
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
            await requestPause()
            throw error
        }
    }

    /// Persist a finished step before acknowledging it to Temporal, so no later step can
    /// begin while its predecessor's known result exists only in workflow memory.
    func saveHostResult(_ result: CockpitHostResult, stepID: UUID, planFingerprint: String, recoveryAttempt: Int? = nil) async throws {
        try await waitForRecord(planFingerprint: planFingerprint)
        mutatingRecord = true
        defer { mutatingRecord = false }
        guard var next = record, (try CockpitTemporalPlan(next.plan).fingerprint) == planFingerprint,
              next.complete(stepID: stepID, CockpitStepOutcome(result, recoveryAttempt: recoveryAttempt ?? result.recoveryAttempt))
        else { throw Failure.unavailable }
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

    /// Takes the coordinator's state into the saved run; false when it cannot be taken yet and must be read again.
    func follow(_ state: CockpitExecutionState) async throws -> Bool {
        guard !mutatingRecord else { return false }
        mutatingRecord = true
        defer { mutatingRecord = false }
        guard var next = record else { throw Failure.unavailable }
        if state.results.count < next.results.count { return try await followShorterHistory(state, run: next) }
        let seenStatus = notePause(of: state, in: &next)
        for entry in state.results.dropFirst(next.results.count) { try take(entry, into: &next) }
        try reconcileRevision(with: state, in: &next)
        close(&next, endedAs: state)
        if next != record {
            do { try await save(next) }
            catch {
                // Do not continue unrecorded work when durable history cannot be written.
                await requestPause()
                throw error
            }
            record = next
        }
        if state.status == "interrupted" { notifyUnexpectedInterruptionIfNeeded(next) }
        if let seenStatus { loggedStatus = seenStatus }
        return true
    }

    /// The coordinator knows fewer results than the run: only an interruption or a stop is taken from it.
    private func followShorterHistory(_ state: CockpitExecutionState, run: CockpitRun) async throws -> Bool {
        var next = run
        if state.status == "interrupted" { next.prepareAfterRestart(reason: interruptionReason(from: state), appClosed: shutdownRequested) }
        else if state.status == "stopped" { next.stop() }
        else { return false }
        try await save(next)
        record = next
        if state.status == "interrupted" { notifyUnexpectedInterruptionIfNeeded(next) }
        return true
    }

    /// The run's own status follows only at a step's end; a pause or a resume the coordinator made goes on the timeline here.
    /// Returns the status to remember as logged once the run is saved.
    private func notePause(of state: CockpitExecutionState, in run: inout CockpitRun) -> String? {
        guard ["running", "paused"].contains(state.status), state.status != loggedStatus else { return nil }
        if loggedStatus != nil { run.notePauseState(paused: state.status == "paused", reason: limitReason ?? state.reason) }
        return state.status
    }

    private func take(_ entry: CockpitHostEntry, into next: inout CockpitRun) throws {
        let current = try CockpitTemporalPlan(next.plan).fingerprint
        if let fingerprint = entry.planFingerprint, !fingerprint.isEmpty, fingerprint != current {
            try adoptRevision(fingerprint, in: &next)
        }
        if next.status == .paused, !next.retryFailedStep() { _ = next.resumeAtBoundary() }
        guard let stepID = UUID(uuidString: entry.stepID) else { throw Failure.unavailable }
        // A member of a group whose result the app saved before the rest of its group ended is in the record already.
        if next.groupResults?.contains(where: { $0.stepID == stepID }) == true { return }
        guard next.complete(stepID: stepID, CockpitStepOutcome(entry.result, recoveryAttempt: entry.result.recoveryAttempt)) else {
            throw Failure.unavailable
        }
    }

    /// The coordinator runs under the plan `fingerprint`: the queued substitution or the approved revision that made it applies.
    private func adoptRevision(_ fingerprint: String, in run: inout CockpitRun) throws {
        if let pending = pendingSubstitution, pending.fingerprint == fingerprint {
            pendingSubstitution = nil
            guard run.apply(pending) else { throw Failure.unavailable }
        } else {
            guard run.applyRevision(fingerprint: fingerprint) else { throw Failure.unavailable }
        }
    }

    private func reconcileRevision(with state: CockpitExecutionState, in next: inout CockpitRun) throws {
        if state.fingerprint != (try CockpitTemporalPlan(next.plan).fingerprint) {
            try adoptRevision(state.fingerprint, in: &next)
        } else if state.pendingFingerprint.isEmpty, next.pendingRevision != nil, next.isPausedOnFailedStep {
            // The coordinator dropped it: it bypassed a failed prerequisite, or it starts after a step that failed while it waited.
            pendingSubstitution = nil
            next.discardPendingRevision(reason: state.reason)
        }
    }

    private func close(_ next: inout CockpitRun, endedAs state: CockpitExecutionState) {
        if state.status == "interrupted" { next.prepareAfterRestart(reason: interruptionReason(from: state), appClosed: shutdownRequested) }
        if state.status == "stopped" { next.stop() }
        // The workflow ended at its failed last step, which was left to the owner (`control("finish")`): the record ends there too.
        // A run that finished by its last result is finished already, and this changes nothing.
        if state.status == "finished" { _ = next.finishLeavingLastStep() }
        if ["finished", "stopped"].contains(state.status), next.pendingRevision != nil {
            pendingSubstitution = nil
            next.discardPendingRevision(reason: "The run ended before the approved changes were applied.")
        }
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

extension CockpitRun {
    mutating func apply(_ change: CockpitExecution.PendingSubstitution) -> Bool {
        applyDelegatedSubstitution(CockpitDelegatedSubstitution(record: change.record, plan: change.plan, approval: change.approval,
                                                                step: change.step, explanation: change.explanation))
    }
}
