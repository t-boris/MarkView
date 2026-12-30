import Foundation

// MARK: Pausing, stopping, retrying and recovering a run
extension CockpitRun {
    /// Marks that MarkView closed while this run was unfinished so resuming requires explicit owner confirmation (DEC-032).
    mutating func markAppClosed(at now: Date = Date()) {
        guard isUnfinished else { return }
        interruptedByAppClose = true
        if status == .running {
            prepareAfterRestart(reason: "MarkView closed while this step was running. Resuming requires your explicit decision.", appClosed: true, now: now)
        } else {
            pauseHandoff = CockpitPauseHandoff.make(for: self)
        }
    }

    mutating func retryPrerequisite() -> Bool {
        guard status == .paused, currentIndex != nil, approval?.permits(plan) == true,
              currentMembers.contains(where: { plan.steps[$0].isPrerequisite && steps[$0].status == .failed }) else { return false }
        return retryFailedStep()
    }

    /// Retries the failed step on which the run paused (prerequisite or regular); in a group, every member that failed, as the
    /// workflow runs them again (REQ-003).
    mutating func retryFailedStep() -> Bool {
        guard status == .paused, currentIndex != nil, approval?.permits(plan) == true else { return false }
        let failed = currentMembers.filter { steps[$0].status == .failed }
        guard !failed.isEmpty else { return false }
        for index in failed { steps[index].status = .running }
        waitingReason = ""; neededInput = nil; recoveryAttempts = nil; pauseHandoff = nil; interruptedByAppClose = nil; status = .running
        return true
    }

    /// Pausing requests a safe boundary; an in-flight agent must actually stop before its executor calls this.
    mutating func pauseAtBoundary(reason: String, now: Date = Date()) {
        guard status == .running else { return }
        for index in currentMembers where steps[index].status == .running { steps[index].status = .waiting }
        status = .paused; waitingReason = reason
        log(.paused, step: currentIndex, reason.isEmpty ? "The run was paused." : reason, at: now)
    }

    mutating func resumeAtBoundary(now: Date = Date()) -> Bool {
        guard status == .paused, let index = currentIndex, steps.indices.contains(index),
              steps[index].status == .waiting, approval?.permits(plan) == true else { return false }
        for member in currentMembers where steps[member].status == .waiting { steps[member].status = .running }
        status = .running; waitingReason = ""
        log(.resumed, step: index, "The run was resumed.", at: now, signal: true)
        return true
    }

    /// Whether the run waits on its failed last step: no step follows it. Such a stop can be left to the owner by ending the run
    /// (`finishLeavingLastStep`).
    var stoppedOnLastStep: Bool { isPausedOnFailedStep && currentIndex == steps.count - 1 }

    /// The run ends at its last step, which is left to the owner (BUG-196). A step in the middle of the plan is parked by taking it
    /// out, and the run goes on; nothing follows the last step and no step may take its place, so leaving it ends the run as
    /// finished. The step stays in the plan as it ended, with its report: that is the run's last word on its criteria. What it
    /// still needs waits for the owner in the conversation's `waiting` list, where the caller put it. False when the run does not
    /// stand on its failed last step.
    mutating func finishLeavingLastStep(now: Date = Date()) -> Bool {
        guard stoppedOnLastStep, let index = currentIndex else { return false }
        let title = plan.steps.indices.contains(index) ? plan.steps[index].title : ""
        currentIndex = nil
        status = .finished
        waitingReason = ""
        neededInput = nil
        recoveryAttempts = nil
        pendingRevision = nil
        pauseHandoff = nil
        interruptedByAppClose = nil
        pendingWriteApproval = nil
        log(.finished, step: nil, "Finished; the last step waits for the owner: \(title).", at: now)
        return true
    }

    /// A stop ends the run where it is: a step still running is interrupted, so the run can go on from it later (BUG-143). A stop keeps
    /// the reason of a step interrupted before (a limit that was reached), which the person needs to read afterwards.
    mutating func stop(now: Date = Date()) {
        if status != .stopped { log(.stopped, step: currentIndex, "The run was stopped.", at: now) }
        status = .stopped
        if interruptStoppedMembers(now: now) { return }
        if currentMembers.contains(where: { steps[$0].status == .interrupted }) { return }
        waitingReason = ""
    }

    static let stoppedStepReason = "The run stopped while this step was running, so its changes may be incomplete."

    /// Interrupts the members of a stopped run that are still marked running, and says whether there was one. A stop does it itself;
    /// a run stopped before BUG-143 was saved with its step running, and it is settled when it loads.
    @discardableResult
    mutating func interruptStoppedMembers(now: Date = Date()) -> Bool {
        guard status == .stopped else { return false }
        let running = currentMembers.filter { steps[$0].status == .running }
        for index in running {
            steps[index].status = .interrupted
            steps[index].endedAt = now
        }
        if !running.isEmpty { waitingReason = Self.stoppedStepReason }
        return !running.isEmpty
    }

    /// The person ends a saved run that no longer runs anywhere (its worker ended with the app), so the project is free for a new one.
    mutating func end(now: Date = Date()) {
        guard isUnfinished else { return }
        for index in currentMembers where steps[index].status == .running { steps[index].status = .interrupted }
        status = .stopped
        log(.stopped, step: currentIndex, "Ended by you.", at: now)
    }

    static let genericInterruptionReason = "The previous step was interrupted; its outcome is unknown. Separately detached background processes may still be running."

    /// A process recovered after the app exited must not run by itself. An in-flight step may
    /// have had partial effects, so its outcome remains unknown until recovery is decided.
    /// `reason` replaces the standard text when the step was stopped on purpose or failed with a known error.
    /// `appClosed` is true when triggered by MarkView closing or reloading a running run on launch (DEC-032).
    mutating func prepareAfterRestart(reason: String? = nil, appClosed: Bool = true, now: Date = Date()) {
        guard status == .running else { return }
        let trimmedReason = reason?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        for index in currentMembers where steps[index].status == .running {
            steps[index].status = .interrupted
            steps[index].endedAt = now
            if !trimmedReason.isEmpty, steps[index].detail.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                steps[index].detail = trimmedReason
            }
        }
        status = .paused
        if appClosed { interruptedByAppClose = true }
        waitingReason = trimmedReason.isEmpty ? Self.genericInterruptionReason : trimmedReason
        pauseHandoff = CockpitPauseHandoff.make(for: self)
        log(.paused, step: currentIndex, waitingReason, at: now)
    }
}
