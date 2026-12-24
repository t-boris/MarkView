import Foundation

/// What one attempt of a step ended with, and what the workflow decided about it.
struct CockpitStepOutcome {
    var passed: Bool
    var detail: String
    var build: String
    var scenarioID: String? = nil
    var qaRunID: String? = nil
    var progress: CockpitProgress? = nil
    var neededInput: String? = nil
    /// 1...N for an authorized bounded recovery attempt.
    var recoveryAttempt: Int? = nil
    var continuedAfterFailure = false
    var nextRecoveryPlanned = false
    var failureCause: CockpitFailureCause? = nil
    var pauseForOwner = false

    /// The needed input without surrounding space, or nil when it says nothing.
    var statedNeededInput: String? {
        let trimmed = neededInput?.trimmingCharacters(in: .whitespacesAndNewlines)
        return (trimmed?.isEmpty ?? true) ? nil : trimmed
    }
}

extension CockpitStepOutcome {
    /// What the host answered for a step. `recoveryAttempt` is the attempt it answered for.
    init(_ result: CockpitHostResult, recoveryAttempt: Int?) {
        self.init(passed: result.passed, detail: result.detail, build: result.build, scenarioID: result.scenarioID,
                  qaRunID: result.qaRunID, progress: result.progress, neededInput: result.neededInput,
                  recoveryAttempt: recoveryAttempt,
                  continuedAfterFailure: result.continuedAfterFailure == true,
                  nextRecoveryPlanned: result.plansNextRecovery,
                  failureCause: result.failureCause,
                  pauseForOwner: result.pauseForOwner == true)
    }
}

// MARK: The result of a step

extension CockpitRun {
    /// Step `stepID` of the running steps ended. A step on its own is `completeCurrent`. A member of a group is recorded at once, and
    /// when it was the last one running the group ends: the members' results join the run in plan order, a failed prerequisite pauses
    /// the run (Retry runs the failed members again), and otherwise the run goes on after the group (REQ-003).
    mutating func complete(stepID: UUID, _ outcome: CockpitStepOutcome, now: Date = Date()) -> Bool {
        guard status == .running, let first = currentIndex, steps.indices.contains(first) else { return false }
        guard isAtGroup else {
            guard steps[first].stepID == stepID else { return false }
            return completeCurrent(outcome, now: now)
        }
        let members = currentMembers
        guard outcome.recoveryAttempt == nil, let index = members.first(where: { steps[$0].stepID == stepID }),
              steps[index].status == .running else { return false }
        recordMember(at: index, outcome, now: now)
        if !members.contains(where: { steps[$0].status == .running }) { endGroup(members, at: now) }
        return true
    }

    /// Keeps the result of one member of the running group until the whole group has ended.
    private mutating func recordMember(at index: Int, _ outcome: CockpitStepOutcome, now: Date) {
        let goesOn = !outcome.passed && outcome.continuedAfterFailure && !plan.steps[index].isPrerequisite
        groupResults = (groupResults ?? []) + [StepResult(plan: plan, stepID: steps[index].stepID, passed: outcome.passed,
            detail: outcome.detail, build: outcome.build, scenarioID: outcome.scenarioID, qaRunID: outcome.qaRunID,
            progress: outcome.progress, neededInput: outcome.statedNeededInput,
            continuedAfterFailure: goesOn ? true : nil, failureCause: outcome.failureCause)]
        steps[index].status = outcome.passed ? .passed : .failed
        steps[index].detail = outcome.detail
        steps[index].endedAt = now
        log(outcome.passed ? .stepPassed : .stepFailed, step: index, CockpitText.firstLine(outcome.detail), at: now, signal: true)
    }

    private mutating func endGroup(_ members: Range<Int>, at now: Date) {
        let ended = (groupResults ?? []).sorted { a, b in
            (plan.steps.firstIndex { $0.id == a.stepID } ?? 0) < (plan.steps.firstIndex { $0.id == b.stepID } ?? 0)
        }
        results.append(contentsOf: ended)
        groupResults = nil
        stepSignals = nil
        if let failed = members.first(where: { steps[$0].status == .failed && plan.steps[$0].isPrerequisite }) {
            status = .paused
            waitingReason = steps[failed].detail
            neededInput = ended.last { $0.stepID == steps[failed].stepID }?.neededInput
            pauseHandoff = CockpitPauseHandoff.make(for: self)
            return
        }
        recoveryAttempts = nil
        neededInput = nil
        advance(after: members.upperBound - 1, at: now)
    }

    /// A failed prerequisite never advances; if bounded recovery is authorized in the approved plan it stays running until recovery
    /// finishes, otherwise the run pauses so the user can respond, revise the plan, or retry. A failed step that is not a prerequisite
    /// pauses too, unless the workflow went on past it (`continuedAfterFailure`, BUG-130): then the failure is recorded and the next
    /// step begins.
    mutating func completeCurrent(_ outcome: CockpitStepOutcome, now: Date = Date()) -> Bool {
        guard status == .running, let index = currentIndex, steps.indices.contains(index), steps[index].status == .running else { return false }
        let keptNeeded = neededInputToKeep(outcome, at: index)
        let goesOn = runGoesOn(after: outcome, at: index)
        results.append(StepResult(plan: plan, stepID: steps[index].stepID, passed: outcome.passed, detail: outcome.detail,
                                  build: outcome.build, scenarioID: outcome.scenarioID, qaRunID: outcome.qaRunID,
                                  progress: outcome.progress, neededInput: keptNeeded, recoveryAttempt: outcome.recoveryAttempt,
                                  continuedAfterFailure: goesOn ? true : nil, failureCause: outcome.failureCause))
        if let attempt = outcome.recoveryAttempt {
            recordRecoveryAttempt(attempt, outcome, neededInput: keptNeeded, now: now)
        } else if goesOn {
            goOnPastFailure(at: index, detail: outcome.detail, now: now)
        } else if !outcome.passed {
            if !outcome.pauseForOwner, startRecovery(at: index, outcome, neededInput: keptNeeded, now: now) { return true }
            pauseOnFailedStep(index, detail: outcome.detail, neededInput: keptNeeded, now: now)
            log(.stepFailed, step: index, CockpitText.firstLine(outcome.detail), at: now, signal: true)
        } else {
            recordPass(at: index, detail: outcome.detail, now: now)
        }
        return true
    }

    /// A CI step that failed where Cockpit may not repair it (Fix bugs is off) hands over the control to change, not only the
    /// agent's own words (BUG-129).
    private func neededInputToKeep(_ outcome: CockpitStepOutcome, at index: Int) -> String? {
        let stated = outcome.statedNeededInput
        guard !outcome.passed, plan.steps.indices.contains(index), plan.steps[index].verifiesCI,
              !plan.allowsRepair(by: switches ?? CockpitLiveSwitches()) else { return stated }
        return "CI did not pass, and Fix bugs is off, so Cockpit may not change source to repair it. Turn on Fix bugs (Open Plan) and retry this step."
            + (stated.map { " The agent reported: \($0)" } ?? "")
    }

    /// Only the workflow lets a run go on after a failure, and never after a prerequisite, a recovery attempt,
    /// an explicit owner pause, or a final-step post-verification recovery.
    private func runGoesOn(after outcome: CockpitStepOutcome, at index: Int) -> Bool {
        guard !outcome.passed, !outcome.pauseForOwner, outcome.continuedAfterFailure, outcome.recoveryAttempt == nil,
              plan.steps.indices.contains(index), !plan.steps[index].isPrerequisite else { return false }
        return !(index == steps.count - 1 && outcome.nextRecoveryPlanned)
    }

    private mutating func recordRecoveryAttempt(_ attempt: Int, _ outcome: CockpitStepOutcome, neededInput keptNeeded: String?, now: Date) {
        guard let index = currentIndex else { return }
        let detail = outcome.detail
        recoveryAttempts = attempt
        steps[index].detail = detail
        if outcome.passed {
            let isPrerequisite = plan.steps.indices.contains(index) && plan.steps[index].isPrerequisite
            let target = (index == steps.count - 1 && !isPrerequisite) ? "final verification" : "prerequisite"
            log(.recovered, step: index, "Recovery attempt \(attempt) passed; re-checking \(target).", at: now, signal: true)
        } else if !outcome.pauseForOwner, outcome.nextRecoveryPlanned, pendingRevision == nil {
            // New evidence supports a different authorized remedy within remaining limits (REQ-002 AC #1).
            if let keptNeeded { neededInput = keptNeeded }
            log(.recovered, step: index, "Recovery attempt \(attempt) failed; trying an alternate authorized remedy: " + CockpitText.firstLine(detail), at: now, signal: true)
        } else {
            pauseOnFailedStep(index, detail: detail, neededInput: keptNeeded ?? neededInput, now: now)
            log(.stepFailed, step: index, "Recovery attempt \(attempt) failed: " + CockpitText.firstLine(detail), at: now, signal: true)
        }
    }

    private mutating func goOnPastFailure(at index: Int, detail: String, now: Date) {
        steps[index].status = .failed
        steps[index].detail = detail
        steps[index].endedAt = now
        neededInput = nil
        let next = index + 1 < steps.count ? " The run goes on with step \(index + 2)." : ""
        log(.stepFailed, step: index, CockpitText.firstLine(detail) + next, at: now, signal: true)
        advance(after: index, at: now)
    }

    /// Leaves the step running for the workflow's recovery, when the failed step is one that recovery may run for.
    private mutating func startRecovery(at index: Int, _ outcome: CockpitStepOutcome, neededInput keptNeeded: String?, now: Date) -> Bool {
        let stepPlan = plan.steps.indices.contains(index) ? plan.steps[index] : nil
        let isFinalStep = index == steps.count - 1
        let used = recoveryAttempts ?? 0
        let hasConfiguredRecovery = (stepPlan?.recovery?.isConfigured == true) && used < (stepPlan?.recovery?.boundedAttempts ?? 0)
        let allowsRecovery = (stepPlan?.isPrerequisite == true && (hasConfiguredRecovery || outcome.nextRecoveryPlanned))
            || (isFinalStep && outcome.nextRecoveryPlanned)
        guard allowsRecovery, pendingRevision == nil else { return false }
        steps[index].detail = outcome.detail
        neededInput = keptNeeded
        let maxAttempts = stepPlan?.recovery?.boundedAttempts ?? CockpitStepRecovery.maxAllowedAttempts
        let label = (isFinalStep && stepPlan?.isPrerequisite != true) ? "Final verification" : "Prerequisite"
        log(.stepFailed, step: index, "\(label) failed; attempting recovery (\(used + 1) of \(maxAttempts)): " + CockpitText.firstLine(outcome.detail), at: now, signal: true)
        return true
    }

    private mutating func pauseOnFailedStep(_ index: Int, detail: String, neededInput needed: String?, now: Date) {
        steps[index].status = .failed
        steps[index].detail = detail
        steps[index].endedAt = now
        status = .paused
        waitingReason = detail
        neededInput = needed
        pauseHandoff = CockpitPauseHandoff.make(for: self)
    }

    private mutating func recordPass(at index: Int, detail: String, now: Date) {
        steps[index].status = .passed
        steps[index].detail = detail
        steps[index].endedAt = now
        recoveryAttempts = nil
        neededInput = nil
        pauseHandoff = nil
        if index == steps.count - 1 { pendingWriteApproval = nil }
        log(.stepPassed, step: index, CockpitText.firstLine(detail), at: now, signal: true)
        advance(after: index, at: now)
    }

    /// The step after `index` begins, or the run finishes and says which steps failed on the way.
    private mutating func advance(after index: Int, at now: Date) {
        if index + 1 < steps.count {
            currentIndex = index + 1
            beginMembers(from: index + 1, at: now)
            return
        }
        currentIndex = nil; status = .finished
        let failed = failedStepTitles
        log(.finished, step: nil, failed.isEmpty ? "Every step passed."
            : "Finished; \(failed.count) \(failed.count == 1 ? "step" : "steps") failed: " + failed.joined(separator: "; ") + ".", at: now)
    }

    /// Returns a non-mutating copy with the given step result applied so completion verification can be evaluated
    /// before acknowledging the final step to Temporal (DEC-038, REQ-001).
    func previewingStepResult(stepID: UUID, _ outcome: CockpitStepOutcome) -> CockpitRun {
        var copy = self
        copy.results.append(StepResult(
            plan: plan,
            stepID: stepID,
            passed: outcome.passed,
            detail: outcome.detail,
            build: outcome.build,
            scenarioID: outcome.scenarioID,
            qaRunID: outcome.qaRunID,
            progress: outcome.progress,
            neededInput: outcome.neededInput,
            recoveryAttempt: outcome.recoveryAttempt,
            failureCause: outcome.failureCause
        ))
        if let idx = copy.steps.firstIndex(where: { $0.stepID == stepID }) {
            copy.steps[idx].status = outcome.passed ? .passed : .failed
            copy.steps[idx].detail = outcome.detail
            if let progress = outcome.progress { copy.steps[idx].progress = progress }
        }
        return copy
    }

    /// Persists measured resource telemetry for one step so completed runs retain their token/request/category breakdown.
    mutating func recordStepTelemetry(_ telemetry: CockpitStepTelemetry) {
        var map = stepTelemetry ?? [:]
        map[telemetry.stepID.uuidString] = telemetry
        stepTelemetry = map
    }
}
