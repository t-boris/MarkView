import Foundation

/// Persisted process state. The executor delivers step results; this value never runs an agent itself.
struct CockpitRun: Codable, Equatable {
    private(set) var id: UUID
    enum Status: String, Codable { case awaitingApproval, running, paused, stopped, finished }
    enum StepStatus: String, Codable { case waiting, running, interrupted, passed, failed, skipped }
    struct StepRecord: Codable, Equatable {
        var stepID: UUID
        var status: StepStatus = .waiting
        var detail: String = ""
        var progress: CockpitProgress? = nil
        /// When the step began and ended. Absent in runs saved before the timeline existed.
        var startedAt: Date? = nil
        var endedAt: Date? = nil
    }
    struct StepResult: Codable, Equatable {
        var plan: CockpitPlan
        var stepID: UUID
        var passed: Bool
        var detail: String
        var build: String
        var scenarioID: String? = nil
        var qaRunID: String? = nil
        var progress: CockpitProgress? = nil
        var interrupted: Bool? = nil
        /// Specific input or decision requested from the person when `passed` is false.
        var neededInput: String? = nil
        /// 1...N when this result came from an authorized bounded recovery attempt of a prerequisite.
        var recoveryAttempt: Int? = nil
        /// True when the step failed and the run went on to the next step (a step that is not a prerequisite, BUG-130).
        var continuedAfterFailure: Bool? = nil
        /// Optional typed failure cause reported by the tool or step so recovery routing does not guess from free text.
        var failureCause: CockpitFailureCause? = nil
    }
    struct Revision: Codable, Equatable {
        var plan: CockpitPlan
        var approval: CockpitApproval
        var step: Int
        var fingerprint: String
    }

    private(set) var plan: CockpitPlan
    private(set) var status: Status = .awaitingApproval
    private(set) var steps: [StepRecord]
    private(set) var results: [StepResult] = []
    private(set) var currentIndex: Int?
    private(set) var waitingReason = ""
    private(set) var approval: CockpitApproval?
    private(set) var pendingRevision: Revision?
    /// Seconds the run's agents have worked, across interruptions: what the time limit is measured against. Absent in older runs.
    private(set) var activeSeconds: Double? = nil
    /// Fix cycles the run's steps have used: what the fix cycle limit is measured against. Absent in older runs.
    private(set) var fixCyclesUsed: Int? = nil
    /// What the supervisor answered the agents, the latest `CockpitSupervisor.logLimit`. Absent in older runs.
    private(set) var exchanges: [CockpitSupervisorExchange]? = nil
    /// When the run was approved and started; absent in older runs.
    private(set) var startedAt: Date? = nil
    /// The last time the run showed a sign of life: a step began, the agent reported, asked or was refused. What "no report for N minutes" counts from.
    private(set) var lastSignal: Date? = nil
    /// What happened, the latest `CockpitRunEvent.capacity`. Absent in older runs.
    private(set) var events: [CockpitRunEvent]? = nil
    /// What the person switched off on the run screen while the run was going (DEC-028). Absent in older runs and until a lever is used.
    private(set) var switches: CockpitLiveSwitches? = nil
    /// The controls as the person left them: those approved at the start, narrowed by the levers moved while the run went.
    var liveControls: CockpitControls { plan.controls.narrowed(by: switches ?? CockpitLiveSwitches()) }
    /// What the person told the supervisor, the latest `CockpitCuratorNote.capacity`. Absent in older runs.
    private(set) var notes: [CockpitCuratorNote]? = nil
    /// The decisions, review findings, external completions and surviving processes of a managed implementation run; nil otherwise.
    private(set) var managed: CockpitManagedState? = nil
    /// Specific input or decision needed from the person while paused on a failed step; absent in older runs.
    private(set) var neededInput: String? = nil
    /// Bounded recovery attempts already run for the current prerequisite failure; absent when none have run.
    private(set) var recoveryAttempts: Int? = nil
    /// The results of the members of the running group that have ended while others still run. They join `results` in plan order
    /// when the last member ends, as the workflow records them (REQ-003); after an interruption the passed ones are kept (REQ-006).
    /// Absent outside a group and in older runs.
    private(set) var groupResults: [StepResult]? = nil
    /// The last sign of life of each step that ran in a group (`CockpitStep.id.uuidString`): what its own quiet time counts from
    /// (REQ-004). Absent in older runs and in runs without groups.
    private(set) var stepSignals: [String: Date]? = nil
    /// Equivalent step substitutions applied automatically under explicit plan-approval delegation (DEC-027, REQ-002).
    private(set) var substitutions: [CockpitSubstitutionRecord]? = nil
    /// Known mandatory blockers disclosed and explicitly confirmed when starting from a selected step (DEC-031, REQ-001).
    private(set) var disclosedBlockers: [CockpitFeasibilityIssue]? = nil
    /// True when the run was interrupted because MarkView closed; requires explicit owner decision to resume (DEC-032, REQ-004).
    private(set) var interruptedByAppClose: Bool? = nil
    /// Structured actionable pause handoff when waiting on the owner (REQ-003).
    private(set) var pauseHandoff: CockpitPauseHandoff? = nil
    /// Number of automatic clean-slate interruption retries performed while MarkView remained open (DEC-032).
    private(set) var reconciliationRetriesUsed: Int? = nil
    /// Explanation of the last evidence-based continuation point selected (REQ-004 AC #2).
    private(set) var continuationExplanation: String? = nil
    /// Persisted per-step resource telemetry (requests, tokens, cost, duration, work category) keyed by step UUID string.
    private(set) var stepTelemetry: [String: CockpitStepTelemetry]? = nil
    /// Pending owner approval for a newly discovered write action required to satisfy final verification criteria (DEC-038, REQ-001).
    private(set) var pendingWriteApproval: CockpitPendingWriteApproval? = nil
    /// The person's conversation with the supervisor while the run waited for them (talk-to-the-supervisor-of-a-paused-cockpit).
    /// Absent in older runs.
    private(set) var conversation: CockpitConversation? = nil

    /// The steps running now, or that the run stands at: the members of the current group from `currentIndex`, or the current step.
    var currentMembers: Range<Int> {
        guard let index = currentIndex, steps.indices.contains(index) else { return 0..<0 }
        let members = plan.members(from: index)
        return members.upperBound <= steps.count ? members : index..<(index + 1)
    }

    /// Whether the run stands at a group of steps that run at the same time.
    var isAtGroup: Bool { currentMembers.count > 1 }

    /// Every result of the run, with those of group members that ended before the rest of their group: what evidence reads.
    var allResults: [StepResult] { results + (groupResults ?? []) }

    /// Extracts the specific blocker or needed input for the failure banner: explicit `neededInput` first,
    /// then reported progress blockers, then a `"Blocker:"` clause in `detail`.
    static func blockerSummary(detail: String, neededInput: String?, progress: CockpitProgress?) -> String? {
        if let explicit = neededInput?.trimmingCharacters(in: .whitespacesAndNewlines), !explicit.isEmpty {
            return explicit
        }
        let blockers = (progress?.blockers ?? [])
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty }
        if !blockers.isEmpty { return blockers.joined(separator: "; ") }
        if let range = detail.range(of: "blocker:", options: .caseInsensitive) {
            var tail = String(detail[range.upperBound...]).trimmingCharacters(in: .whitespacesAndNewlines)
            if let newline = tail.firstIndex(of: "\n") { tail = String(tail[..<newline]).trimmingCharacters(in: .whitespaces) }
            for suffix in [" No project files changed", " No build/check"] {
                if let cut = tail.range(of: suffix, options: .caseInsensitive) {
                    tail = String(tail[..<cut.lowerBound]).trimmingCharacters(in: .whitespacesAndNewlines)
                }
            }
            if !tail.isEmpty { return tail }
        }
        return nil
    }

    /// What input or decision the currently failed step needs from the person, if known. In a group, the first member that failed.
    var failedStepNeededInput: String? {
        let index = isAtGroup ? currentMembers.first { steps[$0].status == .failed } ?? currentIndex : currentIndex
        let stepID = index.flatMap { steps.indices.contains($0) ? steps[$0].stepID : nil }
        let lastResult = stepID.flatMap { id in results.last { $0.stepID == id && !$0.passed } }
        let progress = index.flatMap { steps.indices.contains($0) ? steps[$0].progress : nil } ?? lastResult?.progress
        return Self.blockerSummary(detail: waitingReason, neededInput: neededInput ?? lastResult?.neededInput, progress: progress)
    }

    /// Paused on a step of the current group that failed (a prerequisite or not).
    var isPausedOnFailedStep: Bool {
        status == .paused && currentIndex != nil && currentMembers.contains { steps.indices.contains($0) && steps[$0].status == .failed }
    }

    /// True when the run is paused specifically because a prerequisite step failed.
    var isPausedOnFailedPrerequisite: Bool {
        guard status == .paused, currentIndex != nil else { return false }
        return currentMembers.contains { plan.steps.indices.contains($0) && steps[$0].status == .failed && plan.steps[$0].isPrerequisite }
    }

    /// True when a prerequisite step with `stepID` has a passing non-recovery result in this run.
    func hasPassedPrerequisite(stepID: UUID) -> Bool {
        results.contains { $0.stepID == stepID && $0.passed && $0.recoveryAttempt == nil }
    }

    /// Non-nil when starting a same-run revision at `index` would skip an unpassed prerequisite while paused on a failed prerequisite.
    func revisionPrerequisiteBlocker(plan candidate: CockpitPlan, startingAt index: Int) -> String? {
        guard isPausedOnFailedPrerequisite else { return nil }
        for prior in 0..<min(max(0, index), candidate.steps.count) where candidate.steps[prior].isPrerequisite {
            if !hasPassedPrerequisite(stepID: candidate.steps[prior].id) {
                let title = candidate.steps[prior].title
                return "Step \(prior + 1) (\u{201C}\(title)\u{201D}) is a prerequisite that has not passed yet. Start from step \(prior + 1) or earlier, or turn off its prerequisite requirement."
            }
        }
        return nil
    }

    /// When the run began, or its first event for a run saved before the start time was kept.
    var began: Date? { startedAt ?? events?.first?.at }
    /// The latest time anything is known to have happened in the run.
    var lastKnownActivity: Date? { [lastSignal, events?.last?.at].compactMap { $0 }.max() }

    init(plan: CockpitPlan) {
        id = UUID()
        self.plan = plan
        steps = plan.steps.map { StepRecord(stepID: $0.id) }
    }

    /// Adds one event to the timeline. `signal` marks it as a sign that the agent is alive.
    private mutating func log(_ kind: CockpitRunEvent.Kind, stepID: String?, _ text: String = "", at now: Date, signal: Bool = false) {
        events = CockpitRunEvent.appending(CockpitRunEvent(at: now, kind: kind, stepID: stepID, text: text), to: events ?? [])
        if signal { noteSignal(of: stepID, at: now) }
    }

    /// A sign of life of the run, and of the step it belongs to when that step runs in a group.
    private mutating func noteSignal(of stepID: String?, at now: Date) {
        lastSignal = now
        guard let stepID, isAtGroup, currentMembers.contains(where: { steps[$0].stepID.uuidString == stepID }) else { return }
        var signals = stepSignals ?? [:]
        signals[stepID] = now
        stepSignals = signals
    }

    private mutating func log(_ kind: CockpitRunEvent.Kind, step index: Int?, _ text: String = "", at now: Date, signal: Bool = false) {
        log(kind, stepID: index.flatMap { steps.indices.contains($0) ? steps[$0].stepID.uuidString : nil }, text, at: now, signal: signal)
    }

    /// The steps that start when the run reaches step `index` begin now: `index` and the rest of its group (REQ-003). A member that
    /// already passed (kept after an interruption) does not run again.
    private mutating func beginMembers(from index: Int, at now: Date) {
        guard steps.indices.contains(index) else { return }
        stepSignals = nil
        for member in plan.members(from: index) where steps.indices.contains(member) && steps[member].status != .passed {
            steps[member].status = .running
            began(member, at: now)
        }
    }

    /// Step `index` begins now.
    private mutating func began(_ index: Int, at now: Date) {
        guard steps.indices.contains(index) else { return }
        steps[index].startedAt = now
        steps[index].endedAt = nil
        let title = plan.steps.indices.contains(index) ? plan.steps[index].title : ""
        log(.stepStarted, step: index, "Step \(index + 1) of \(steps.count): \(title)", at: now, signal: true)
    }

    mutating func start(approval: CockpitApproval, at index: Int, now: Date = Date()) -> Bool {
        guard status == .awaitingApproval || status == .stopped || status == .finished,
              approval.permits(plan), steps.indices.contains(index) else { return false }
        self.approval = approval
        self.disclosedBlockers = approval.disclosedBlockers.isEmpty ? nil : approval.disclosedBlockers
        self.interruptedByAppClose = nil
        self.pauseHandoff = nil
        self.pendingWriteApproval = nil
        self.continuationExplanation = nil
        for i in steps.indices { steps[i] = StepRecord(stepID: plan.steps[i].id, status: i < index ? .skipped : .waiting) }
        currentIndex = index; waitingReason = ""; neededInput = nil; recoveryAttempts = nil; status = .running; groupResults = nil
        startedAt = now
        let confirmedSuffix = approval.blockersConfirmed && !approval.disclosedBlockers.isEmpty
            ? " (proceeding with \(approval.disclosedBlockers.count) disclosed blocker(s) confirmed)."
            : "."
        let delegatedSuffix = approval.delegatedSubstitutions ? " Equivalent step substitutions delegated." : ""
        log(.started, step: nil, (index == 0 ? "The run was approved and started" : "The run was approved and started at step \(index + 1)") + confirmedSuffix + delegatedSuffix, at: now)
        beginMembers(from: index, at: now)
        return true
    }

    /// Step `stepID` of the running steps ended. A step on its own is `completeCurrent`. A member of a group is recorded at once, and
    /// when it was the last one running the group ends: the members' results join the run in plan order, a failed prerequisite pauses
    /// the run (Retry runs the failed members again), and otherwise the run goes on after the group (REQ-003).
    mutating func complete(stepID: UUID, passed: Bool, detail: String, build: String, scenarioID: String? = nil, qaRunID: String? = nil,
                           progress: CockpitProgress? = nil, neededInput: String? = nil, recoveryAttempt: Int? = nil,
                           continuedAfterFailure: Bool = false, nextRecoveryPlanned: Bool = false,
                           failureCause: CockpitFailureCause? = nil, pauseForOwner: Bool = false, now: Date = Date()) -> Bool {
        guard status == .running, let first = currentIndex, steps.indices.contains(first) else { return false }
        guard isAtGroup else {
            guard steps[first].stepID == stepID else { return false }
            return completeCurrent(passed: passed, detail: detail, build: build, scenarioID: scenarioID, qaRunID: qaRunID, progress: progress,
                                   neededInput: neededInput, recoveryAttempt: recoveryAttempt, continuedAfterFailure: continuedAfterFailure,
                                   nextRecoveryPlanned: nextRecoveryPlanned, failureCause: failureCause, pauseForOwner: pauseForOwner, now: now)
        }
        let members = currentMembers
        guard recoveryAttempt == nil, let index = members.first(where: { steps[$0].stepID == stepID }), steps[index].status == .running else { return false }
        let needed = neededInput?.trimmingCharacters(in: .whitespacesAndNewlines)
        let goesOn = !passed && continuedAfterFailure && !plan.steps[index].isPrerequisite
        groupResults = (groupResults ?? []) + [StepResult(plan: plan, stepID: stepID, passed: passed, detail: detail, build: build,
            scenarioID: scenarioID, qaRunID: qaRunID, progress: progress, neededInput: (needed?.isEmpty ?? true) ? nil : needed,
            continuedAfterFailure: goesOn ? true : nil, failureCause: failureCause)]
        steps[index].status = passed ? .passed : .failed
        steps[index].detail = detail
        steps[index].endedAt = now
        log(passed ? .stepPassed : .stepFailed, step: index, CockpitText.firstLine(detail), at: now, signal: true)
        guard !members.contains(where: { steps[$0].status == .running }) else { return true }
        let ended = (groupResults ?? []).sorted { a, b in
            (plan.steps.firstIndex { $0.id == a.stepID } ?? 0) < (plan.steps.firstIndex { $0.id == b.stepID } ?? 0)
        }
        results.append(contentsOf: ended)
        groupResults = nil
        stepSignals = nil
        if let failed = members.first(where: { steps[$0].status == .failed && plan.steps[$0].isPrerequisite }) {
            status = .paused
            waitingReason = steps[failed].detail
            self.neededInput = ended.last { $0.stepID == steps[failed].stepID }?.neededInput
            pauseHandoff = CockpitPauseHandoff.make(for: self)
            return true
        }
        recoveryAttempts = nil
        self.neededInput = nil
        advance(after: members.upperBound - 1, at: now)
        return true
    }

    /// A failed prerequisite never advances; if bounded recovery is authorized in the approved plan it stays running until recovery
    /// finishes, otherwise the run pauses so the user can respond, revise the plan, or retry. A failed step that is not a prerequisite
    /// pauses too, unless the workflow went on past it (`continuedAfterFailure`, BUG-130): then the failure is recorded and the next
    /// step begins.
    mutating func completeCurrent(passed: Bool, detail: String, build: String, scenarioID: String? = nil, qaRunID: String? = nil, progress: CockpitProgress? = nil, neededInput: String? = nil, recoveryAttempt: Int? = nil, continuedAfterFailure: Bool = false, nextRecoveryPlanned: Bool = false, failureCause: CockpitFailureCause? = nil, pauseForOwner: Bool = false, now: Date = Date()) -> Bool {
        guard status == .running, let index = currentIndex, steps.indices.contains(index), steps[index].status == .running else { return false }
        let normalizedNeeded = neededInput?.trimmingCharacters(in: .whitespacesAndNewlines)
        var keptNeeded = (normalizedNeeded?.isEmpty ?? true) ? nil : normalizedNeeded
        // A CI step that failed where Cockpit may not repair it (Fix bugs is off) hands over the control to change, not only the
        // agent's own words (BUG-129).
        if !passed, plan.steps.indices.contains(index), plan.steps[index].verifiesCI, !plan.allowsRepair(by: switches ?? CockpitLiveSwitches()) {
            keptNeeded = "CI did not pass, and Fix bugs is off, so Cockpit may not change source to repair it. Turn on Fix bugs (Open Plan) and retry this step."
                + (keptNeeded.map { " The agent reported: \($0)" } ?? "")
        }
        let stepPlan = plan.steps.indices.contains(index) ? plan.steps[index] : nil
        let isFinalStep = index == steps.count - 1
        // Only the workflow lets a run go on after a failure, and never after a prerequisite, a recovery attempt,
        // an explicit owner pause, or a final-step post-verification recovery.
        let goesOn = !passed && !pauseForOwner && !(isFinalStep && nextRecoveryPlanned) && continuedAfterFailure && stepPlan.map { !$0.isPrerequisite } == true && recoveryAttempt == nil
        results.append(StepResult(plan: plan, stepID: steps[index].stepID, passed: passed, detail: detail, build: build,
                                  scenarioID: scenarioID, qaRunID: qaRunID, progress: progress,
                                  neededInput: keptNeeded, recoveryAttempt: recoveryAttempt,
                                  continuedAfterFailure: goesOn ? true : nil, failureCause: failureCause))
        if let attempt = recoveryAttempt {
            recoveryAttempts = attempt
            steps[index].detail = detail
            if passed {
                let target = (isFinalStep && stepPlan?.isPrerequisite != true) ? "final verification" : "prerequisite"
                log(.recovered, step: index, "Recovery attempt \(attempt) passed; re-checking \(target).", at: now, signal: true)
            } else if !pauseForOwner, nextRecoveryPlanned, pendingRevision == nil {
                // New evidence supports a different authorized remedy within remaining limits (REQ-002 AC #1).
                if let keptNeeded { self.neededInput = keptNeeded }
                log(.recovered, step: index, "Recovery attempt \(attempt) failed; trying an alternate authorized remedy: " + CockpitText.firstLine(detail), at: now, signal: true)
            } else {
                steps[index].status = .failed
                steps[index].endedAt = now
                status = .paused
                waitingReason = detail
                if let keptNeeded { self.neededInput = keptNeeded }
                pauseHandoff = CockpitPauseHandoff.make(for: self)
                log(.stepFailed, step: index, "Recovery attempt \(attempt) failed: " + CockpitText.firstLine(detail), at: now, signal: true)
            }
            return true
        }
        if goesOn {
            steps[index].status = .failed
            steps[index].detail = detail
            steps[index].endedAt = now
            self.neededInput = nil
            let next = index + 1 < steps.count ? " The run goes on with step \(index + 2)." : ""
            log(.stepFailed, step: index, CockpitText.firstLine(detail) + next, at: now, signal: true)
            advance(after: index, at: now)
        } else if !passed {
            if !pauseForOwner {
                let used = recoveryAttempts ?? 0
                let hasConfiguredRecovery = (stepPlan?.recovery?.isConfigured == true) && used < (stepPlan?.recovery?.boundedAttempts ?? 0)
                let allowsRecovery = (stepPlan?.isPrerequisite == true && (hasConfiguredRecovery || nextRecoveryPlanned))
                    || (isFinalStep && nextRecoveryPlanned)
                if allowsRecovery, pendingRevision == nil {
                    steps[index].detail = detail
                    self.neededInput = keptNeeded
                    let maxAttempts = stepPlan?.recovery?.boundedAttempts ?? CockpitStepRecovery.maxAllowedAttempts
                    let label = (isFinalStep && stepPlan?.isPrerequisite != true) ? "Final verification" : "Prerequisite"
                    log(.stepFailed, step: index, "\(label) failed; attempting recovery (\(used + 1) of \(maxAttempts)): " + CockpitText.firstLine(detail), at: now, signal: true)
                    return true
                }
            }
            steps[index].status = .failed
            steps[index].detail = detail
            steps[index].endedAt = now
            status = .paused
            waitingReason = detail
            self.neededInput = keptNeeded
            pauseHandoff = CockpitPauseHandoff.make(for: self)
            log(.stepFailed, step: index, CockpitText.firstLine(detail), at: now, signal: true)
        } else {
            steps[index].status = .passed
            steps[index].detail = detail
            steps[index].endedAt = now
            recoveryAttempts = nil
            self.neededInput = nil
            pauseHandoff = nil
            if isFinalStep { pendingWriteApproval = nil }
            log(.stepPassed, step: index, CockpitText.firstLine(detail), at: now, signal: true)
            advance(after: index, at: now)
        }
        return true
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

    /// Authoritative verification verdict for this run (REQ-005, DEC-030).
    var completionVerdict: CockpitCompletionVerdict { CockpitCompletionVerifier.evaluate(self) }

    /// Actionable pause handoff for the current paused/interrupted state (REQ-003).
    var effectivePauseHandoff: CockpitPauseHandoff { CockpitPauseHandoff.make(for: self) }

    /// The steps of this run that failed and that the run went on past, as "Step N: title", in order.
    var failedStepTitles: [String] {
        steps.indices.filter { steps[$0].status == .failed }.map { index in
            "Step \(index + 1): " + (plan.steps.indices.contains(index) ? plan.steps[index].title : "")
        }
    }

    mutating func setPauseHandoff(_ handoff: CockpitPauseHandoff?) {
        pauseHandoff = handoff
    }

    mutating func setPendingWriteApproval(_ request: CockpitPendingWriteApproval?, now: Date = Date()) {
        pendingWriteApproval = request
    }

    mutating func decidePendingWriteApproval(approved: Bool, now: Date = Date()) {
        guard var pending = pendingWriteApproval else { return }
        pending.approved = approved
        pending.approvedAt = now
        pendingWriteApproval = pending
        let message = approved
            ? "Owner approved new write action: \(CockpitText.firstLine(pending.proposedAction))"
            : "Owner declined proposed write action: \(CockpitText.firstLine(pending.proposedAction))"
        log(.managed, step: currentIndex, message, at: now)
    }

    /// Returns a non-mutating copy with the given step result applied so completion verification can be evaluated
    /// before acknowledging the final step to Temporal (DEC-038, REQ-001).
    func previewingStepResult(
        stepID: UUID,
        passed: Bool,
        detail: String,
        build: String,
        scenarioID: String? = nil,
        qaRunID: String? = nil,
        progress: CockpitProgress? = nil,
        neededInput: String? = nil,
        recoveryAttempt: Int? = nil,
        failureCause: CockpitFailureCause? = nil
    ) -> CockpitRun {
        var copy = self
        copy.results.append(StepResult(
            plan: plan,
            stepID: stepID,
            passed: passed,
            detail: detail,
            build: build,
            scenarioID: scenarioID,
            qaRunID: qaRunID,
            progress: progress,
            neededInput: neededInput,
            recoveryAttempt: recoveryAttempt,
            failureCause: failureCause
        ))
        if let idx = copy.steps.firstIndex(where: { $0.stepID == stepID }) {
            copy.steps[idx].status = passed ? .passed : .failed
            copy.steps[idx].detail = detail
            if let progress { copy.steps[idx].progress = progress }
        }
        return copy
    }

    /// Persists measured resource telemetry for one step so completed runs retain their token/request/category breakdown.
    mutating func recordStepTelemetry(_ telemetry: CockpitStepTelemetry) {
        var map = stepTelemetry ?? [:]
        map[telemetry.stepID.uuidString] = telemetry
        stepTelemetry = map
    }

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

    mutating func addExchange(_ exchange: CockpitSupervisorExchange) {
        exchanges = CockpitSupervisor.appending(exchange, to: exchanges ?? [])
        let outcome = exchange.failed ? "no answer" : (exchange.outOfScope ? "outside the plan: " : "") + exchange.answer
        log(.question, stepID: exchange.stepID, "Asked: \(exchange.question) — \(outcome)", at: exchange.asked, signal: true)
    }

    /// The person switched levers on the run screen. Each lever that changed goes on the timeline; nothing here widens the controls
    /// (`CockpitLiveSwitches` can only say "off").
    mutating func setSwitches(_ cuts: CockpitLiveSwitches, now: Date = Date()) {
        let before = switches ?? CockpitLiveSwitches()
        guard before != cuts else { return }
        switches = cuts.isEmpty ? nil : cuts
        for change in CockpitLiveSwitches.changes(from: before, to: cuts) {
            log(.switched, step: currentIndex, change.off ? "\(change.name) was switched off by you." : "\(change.name) was switched back on.", at: now)
        }
    }

    /// The person told the supervisor something, or responded directly to a failed step.
    /// The person's conversation with the supervisor changed: a message, an answer, a decision on a proposal, the decisions given to an
    /// attempt. It is not an event of the timeline; the conversation shows on the run's card.
    mutating func changeConversation(_ change: (inout CockpitConversation) -> Void) {
        let before = conversation ?? CockpitConversation()
        var next = before
        change(&next)
        // A decision the supervisor took in the owner's place is on the run's timeline too (REQ-001).
        let known = Set(before.messages.map(\.id))
        for message in next.messages where message.decidedForOwner == true && !known.contains(message.id) {
            let what = message.proposal?.summary ?? next.decided.first { !before.decided.contains($0) } ?? next.decided.last ?? ""
            log(.note, stepID: message.stepID?.uuidString, "The supervisor decided in your place" + (what.isEmpty ? "." : ": " + what), at: message.at)
        }
        conversation = next
    }

    mutating func addNote(_ note: CockpitCuratorNote) {
        guard !note.text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return }
        guard !(notes ?? []).contains(where: { $0.id == note.id }) else { return }
        notes = CockpitCuratorNote.appending(note, to: notes ?? [])
        let prefix = note.kind == .stepResponse ? "Response for failed step: " : "Note to the supervisor: "
        log(.note, step: currentIndex, prefix + CockpitSupervisor.clip(note.text, to: 120), at: note.at)
    }

    /// The gate refused a tool call of the step's agent. A refusal is also a sign that the agent is working. `stepID` names the step
    /// whose agent it was, which matters while a group runs; nil is the current step.
    mutating func noteRefusal(_ text: String, stepID: UUID? = nil, now: Date = Date()) {
        guard status == .running else { return }
        if let stepID, let index = currentMembers.first(where: { steps[$0].stepID == stepID }) {
            log(.refusal, step: index, text, at: now, signal: true)
        } else {
            log(.refusal, step: currentIndex, text, at: now, signal: true)
        }
    }

    /// The coordinator paused or resumed the run (the person's Pause, a limit). The run's own status follows only at a step's end,
    /// so this is what puts the pause on the timeline.
    /// Cockpit asked the agent of a step in its terminal for a report (DEC-041).
    mutating func noteReminder(minutes: Int, stepID: UUID? = nil, now: Date = Date()) {
        guard status == .running else { return }
        let index = stepID.flatMap { id in currentMembers.first { steps[$0].stepID == id } } ?? currentIndex
        log(.note, step: index, "No call to MarkView from the step's agent for \(minutes) minutes: Cockpit asked it in its terminal to report or to complete the step.", at: now)
    }

    mutating func notePauseState(paused: Bool, reason: String, now: Date = Date()) {
        // A failed step already paused the run and said why; only a pause the person or a limit caused is news.
        if paused && status == .paused { return }
        if paused {
            log(.paused, step: currentIndex, reason.isEmpty ? "The run was paused." : reason, at: now)
            return
        }
        // Retrying a failed prerequisite begins it again now, not when its result arrives; in a group, every member that failed.
        let failed = currentMembers.filter { steps[$0].status == .failed }
        if !failed.isEmpty {
            for index in failed {
                steps[index].startedAt = now; steps[index].endedAt = nil
                log(.resumed, step: index, failed.count > 1 ? "Retrying the step with the other failed members of its group." : "Retrying the step.", at: now, signal: true)
            }
        } else {
            log(.resumed, step: currentIndex, "The run was resumed.", at: now, signal: true)
        }
    }

    /// A limit stopped the running step.
    mutating func noteLimit(_ text: String, now: Date = Date()) {
        log(.limit, step: currentIndex, text, at: now)
    }

    /// The run showed a sign of life that is not worth an event of its own (the agent called a MarkView tool).
    mutating func noteSignal(at now: Date = Date()) {
        if lastSignal.map({ now > $0 }) ?? true { lastSignal = now }
    }

    mutating func addUsage(seconds: Double, fixCycles: Int) {
        activeSeconds = (activeSeconds ?? 0) + max(0, seconds)
        fixCyclesUsed = (fixCyclesUsed ?? 0) + max(0, fixCycles)
    }

    mutating func recordProgress(_ progress: CockpitProgress, stepID: UUID, now: Date = Date()) -> Bool {
        guard status == .running, currentIndex != nil,
              let index = currentMembers.first(where: { steps[$0].stepID == stepID }), steps[index].status == .running else { return false }
        let before = steps[index].progress
        steps[index].progress = progress
        noteSignal(of: stepID.uuidString, at: now)
        if before?.activity != progress.activity || before?.passNumber != progress.passNumber {
            log(.report, step: index, "Pass \(progress.passNumber): \(progress.activity)", at: now, signal: true)
        }
        for bug in progress.bugs where !(before?.bugs.contains(bug) ?? false) { log(.bug, step: index, "Filed \(bug)", at: now, signal: true) }
        for fix in progress.fixes where !(before?.fixes.contains(fix) ?? false) { log(.fix, step: index, "Confirmed fix \(fix)", at: now, signal: true) }
        for blocker in progress.blockers where !(before?.blockers.contains(blocker) ?? false) { log(.report, step: index, "Blocker: \(blocker)", at: now, signal: true) }
        return true
    }

    /// The user explicitly chose a starting point after reviewing an interrupted step's known evidence, or, on a run paused on a failed
    /// step that no window runs any more, retried it or accepted a change of the remaining plan (talk-to-the-supervisor-of-a-paused-cockpit).
    /// In a group, every interrupted member leaves a partial result; when the run continues at the same group of the same plan, the
    /// members that passed before the interruption are kept and do not run again (REQ-006).
    mutating func continueAfterInterruption(plan newPlan: CockpitPlan, approval: CockpitApproval, at index: Int, now: Date = Date()) -> Bool {
        let interrupted = currentMembers.filter { steps[$0].status == .interrupted }
        let failed = status == .paused ? currentMembers.filter { steps[$0].status == .failed } : []
        guard (status == .paused || status == .stopped), let oldIndex = currentIndex, steps.indices.contains(oldIndex),
              !interrupted.isEmpty || !failed.isEmpty,
              approval.permits(newPlan), newPlan.steps.indices.contains(index) else { return false }
        let kept = newPlan == plan ? Set(currentMembers.filter { steps[$0].status == .passed }.map { steps[$0].stepID }) : []
        recordInterruptedMembers()
        let before = steps
        plan = newPlan
        self.approval = approval
        steps = newPlan.steps.enumerated().map { offset, step in
            if offset >= index, kept.contains(step.id), let old = before.first(where: { $0.stepID == step.id }), newPlan.members(from: index).contains(offset) {
                return StepRecord(stepID: step.id, status: .passed, detail: old.detail, progress: old.progress, startedAt: old.startedAt, endedAt: old.endedAt)
            }
            if offset < index, before.indices.contains(offset), before[offset].stepID == step.id, before[offset].status == .passed {
                return before[offset]
            }
            return StepRecord(stepID: step.id, status: offset < index ? .skipped : .waiting)
        }
        currentIndex = index
        status = .running
        waitingReason = ""
        neededInput = nil
        recoveryAttempts = nil
        pendingRevision = nil
        pauseHandoff = nil
        interruptedByAppClose = nil
        pendingWriteApproval = nil
        log(.recovered, step: index, "Continuing from step \(index + 1) after " + (interrupted.isEmpty ? "the step failed." : "an interruption."), at: now)
        beginMembers(from: index, at: now)
        return true
    }

    /// The members of the current group that were kept from before an interruption: they passed and do not run again.
    var keptMembers: [String] {
        guard isAtGroup, status == .running else { return [] }
        return currentMembers.filter { steps[$0].status == .passed }.map { steps[$0].stepID.uuidString }
    }

    /// The results of an interrupted step or group join the run: the members that ended first, then a partial result for each member
    /// that was interrupted, in plan order.
    private mutating func recordInterruptedMembers() {
        let ended = groupResults ?? []
        groupResults = nil
        for index in currentMembers {
            if let result = ended.first(where: { $0.stepID == steps[index].stepID }) {
                results.append(result)
            } else if steps[index].status == .interrupted {
                let partial = steps[index]
                results.append(StepResult(plan: plan, stepID: partial.stepID, passed: false,
                                          detail: "Interrupted; effects may be incomplete. " + partial.detail, build: "",
                                          progress: partial.progress, interrupted: true))
            }
        }
    }

    /// A managed run (`plan.feature`) changes its own state: a decision, a finding, an external completion, a process. The timeline
    /// gets `event` when there is one.
    mutating func updateManaged(_ change: (inout CockpitManagedState) -> Void, event: String? = nil, now: Date = Date()) {
        guard plan.feature != nil else { return }
        var state = managed ?? CockpitManagedState()
        change(&state)
        managed = state
        if let event, !event.isEmpty { log(.managed, step: currentIndex, event, at: now) }
    }

    /// Whether the run still holds the project: approved and started, and neither stopped nor finished (REQ-001).
    var isUnfinished: Bool { status == .running || status == .paused }

    /// The person continues a managed run that paused on a failed or interrupted step, from the step evidence selected (DEC-027). The
    /// plan and its approval stay as they were; an interrupted step's partial result is kept, and so are the changes in the checkout.
    mutating func continueManaged(at index: Int, explanation: String? = nil, now: Date = Date()) -> Bool {
        guard plan.feature != nil, status == .paused || status == .stopped, let approval, approval.permits(plan),
              steps.indices.contains(index) else { return false }
        if currentIndex != nil { recordInterruptedMembers() }
        let before = steps
        steps = plan.steps.enumerated().map { offset, step in
            if offset < index { return StepRecord(stepID: step.id, status: before[offset].status == .passed ? .passed : .skipped, detail: before[offset].detail) }
            return StepRecord(stepID: step.id)
        }
        currentIndex = index
        status = .running
        waitingReason = ""
        neededInput = nil
        recoveryAttempts = nil
        pendingRevision = nil
        pauseHandoff = nil
        interruptedByAppClose = nil
        pendingWriteApproval = nil
        let message = (explanation?.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty == false)
            ? explanation!.trimmingCharacters(in: .whitespacesAndNewlines)
            : "Continuing from step \(index + 1), the first step current evidence does not support."
        continuationExplanation = message
        log(.recovered, step: index, message, at: now)
        beginMembers(from: index, at: now)
        return true
    }

    /// Credits an interrupted operation whose completion was verified by authoritative evidence while MarkView remained open,
    /// preserving all prior results and automatically continuing at `nextIndex` (REQ-004 AC #4–#5, DEC-032).
    mutating func creditVerifiedInterruptedStep(stepID: UUID, evidence: String, build: String, nextIndex: Int, explanation: String, now: Date = Date()) -> Bool {
        guard interruptedByAppClose != true, status == .paused || status == .stopped, let approval, approval.permits(plan) else { return false }
        guard let stepIdx = steps.firstIndex(where: { $0.stepID == stepID }) else { return false }
        results.append(StepResult(plan: plan, stepID: stepID, passed: true, detail: evidence, build: build, progress: steps[stepIdx].progress))
        steps[stepIdx].status = .passed
        steps[stepIdx].detail = evidence
        steps[stepIdx].endedAt = now
        groupResults = nil
        waitingReason = ""
        neededInput = nil
        recoveryAttempts = nil
        pendingRevision = nil
        pauseHandoff = nil
        continuationExplanation = explanation
        log(.recovered, step: stepIdx, "Verified interrupted step completed: \(CockpitText.firstLine(evidence))", at: now, signal: true)
        if steps.indices.contains(nextIndex) {
            for offset in steps.indices where offset >= nextIndex {
                steps[offset] = StepRecord(stepID: plan.steps[offset].id)
            }
            currentIndex = nextIndex
            status = .running
            beginMembers(from: nextIndex, at: now)
        } else {
            currentIndex = nil
            status = .finished
            let verdict = completionVerdict
            log(.finished, step: nil, verdict.summary, at: now)
        }
        return true
    }

    /// Automatically retries an interrupted step after verifying it left no local or external side effects while MarkView remained open (DEC-032).
    mutating func retryVerifiedCleanInterruptedStep(at index: Int, evidence: String, explanation: String, now: Date = Date()) -> Bool {
        guard interruptedByAppClose != true, status == .paused || status == .stopped, let approval, approval.permits(plan),
              steps.indices.contains(index) else { return false }
        if currentIndex != nil { recordInterruptedMembers() }
        let before = steps
        steps = plan.steps.enumerated().map { offset, step in
            if offset < index { return before[offset] }
            return StepRecord(stepID: step.id)
        }
        reconciliationRetriesUsed = (reconciliationRetriesUsed ?? 0) + 1
        currentIndex = index
        status = .running
        waitingReason = ""
        neededInput = nil
        recoveryAttempts = nil
        pendingRevision = nil
        pauseHandoff = nil
        continuationExplanation = explanation
        log(.recovered, step: index, "Verified no side effects from interruption (\(CockpitText.firstLine(evidence))); automatically retrying step \(index + 1).", at: now, signal: true)
        beginMembers(from: index, at: now)
        return true
    }

    /// Applies an equivalent step substitution at a safe step boundary under explicit plan-approval delegation (DEC-027, REQ-002, REQ-004).
    /// Prior results keep their original `plan` and `build` associations; supported steps before `index` are preserved.
    mutating func applyDelegatedSubstitution(_ record: CockpitSubstitutionRecord, plan newPlan: CockpitPlan, approval newApproval: CockpitApproval,
                                             at index: Int, explanation: String, now: Date = Date()) -> Bool {
        guard approval?.delegatedSubstitutions == true, newApproval.permits(newPlan), newPlan.steps.indices.contains(index) else { return false }
        let before = steps
        plan = newPlan
        approval = newApproval
        steps = newPlan.steps.enumerated().map { offset, step in
            if offset < index, let prior = before.first(where: { $0.stepID == step.id && $0.status == .passed }) {
                return prior
            }
            return StepRecord(stepID: step.id, status: offset < index ? .skipped : .waiting)
        }
        substitutions = (substitutions ?? []) + [record]
        currentIndex = index
        status = .running
        waitingReason = ""
        neededInput = nil
        recoveryAttempts = nil
        pendingRevision = nil
        groupResults = nil
        pauseHandoff = nil
        interruptedByAppClose = nil
        continuationExplanation = explanation
        log(.substituted, step: index, "Delegated substitution applied from step \(index + 1): \(record.reason)", at: now, signal: true)
        beginMembers(from: index, at: now)
        return true
    }

    /// The person ends a saved run that no longer runs anywhere (its worker ended with the app), so the project is free for a new one.
    mutating func end(now: Date = Date()) {
        guard isUnfinished else { return }
        for index in currentMembers where steps[index].status == .running { steps[index].status = .interrupted }
        status = .stopped
        log(.stopped, step: currentIndex, "Ended by you.", at: now)
    }

    mutating func discardPendingRevision(reason: String) {
        guard let revision = pendingRevision else { return }
        pendingRevision = nil
        waitingReason = reason
        // The proposal of the conversation this revision came from (the same first step and the same steps from there) was withdrawn
        // with it: the supervisor sees it as such. A revision from the plan screen matches none.
        let steps = revision.plan.steps.dropFirst(revision.step).map(\.id)
        changeConversation { conversation in
            guard let index = conversation.messages.lastIndex(where: { message in
                guard let proposal = message.proposal, proposal.outcome != .rejected else { return false }
                return proposal.from == revision.step && proposal.after.map(\.id) == steps
            }) else { return }
            conversation.messages[index].proposal?.withdrawn = true
        }
    }

    /// The coordinator did not get the approved revision: the replan request failed and its state does not show the revision. The
    /// run goes on, or stays paused, as before, and the person may approve changes again; a revision left pending here held back
    /// every later one (BUG-142).
    mutating func withdrawRevision(fingerprint: String) -> Bool {
        guard pendingRevision?.fingerprint == fingerprint else { return false }
        pendingRevision = nil
        return true
    }

    /// Record the person's approved revision before sending it to the coordinator.
    mutating func queueRevision(plan: CockpitPlan, approval: CockpitApproval, at index: Int, fingerprint: String) -> Bool {
        guard pendingRevision == nil, (status == .running || status == .paused), approval.permits(plan), plan.steps.indices.contains(index), !fingerprint.isEmpty,
              revisionPrerequisiteBlocker(plan: plan, startingAt: index) == nil else { return false }
        pendingRevision = Revision(plan: plan, approval: approval, step: index, fingerprint: fingerprint)
        return true
    }

    /// A coordinator may adopt a revision only at a boundary; prior results keep their original plans.
    mutating func applyRevision(fingerprint: String, now: Date = Date()) -> Bool {
        guard let revision = pendingRevision, revision.fingerprint == fingerprint, revision.approval.permits(revision.plan) else { return false }
        plan = revision.plan
        approval = revision.approval
        let before = steps
        steps = plan.steps.enumerated().map { offset, step in
            if offset < revision.step, let prior = before.first(where: { $0.stepID == step.id && $0.status == .passed }) {
                return prior
            }
            return StepRecord(stepID: step.id, status: offset < revision.step ? .skipped : .waiting)
        }
        currentIndex = revision.step
        status = .running
        waitingReason = ""
        neededInput = nil
        recoveryAttempts = nil
        pendingRevision = nil
        groupResults = nil
        pauseHandoff = nil
        pendingWriteApproval = nil
        log(.revised, step: revision.step, "The approved changes were applied from step \(revision.step + 1).", at: now)
        beginMembers(from: revision.step, at: now)
        return true
    }

    /// Resumes the same run (preserving run ID, history, completed steps, and evidence) after the owner
    /// explicitly approves a new write action discovered at final verification (DEC-038, REQ-001).
    mutating func resumeWithApprovedWrite(
        plan newPlan: CockpitPlan,
        approval newApproval: CockpitApproval,
        at index: Int,
        actionSummary: String,
        now: Date = Date()
    ) -> Bool {
        guard (status == .paused || status == .stopped), newApproval.permits(newPlan), newPlan.steps.indices.contains(index) else { return false }
        let before = steps
        plan = newPlan
        approval = newApproval
        steps = newPlan.steps.enumerated().map { offset, step in
            if offset < index, let prior = before.first(where: { $0.stepID == step.id && $0.status == .passed }) {
                return prior
            }
            return StepRecord(stepID: step.id, status: offset < index ? .skipped : .waiting)
        }
        currentIndex = index
        status = .running
        waitingReason = ""
        neededInput = nil
        recoveryAttempts = nil
        pendingRevision = nil
        groupResults = nil
        pauseHandoff = nil
        interruptedByAppClose = nil
        pendingWriteApproval = nil
        let preservedCount = steps.prefix(index).filter { $0.status == .passed }.count
        continuationExplanation = "Owner approved new write action; resuming same run at step \(index + 1) with \(preservedCount) completed step(s) preserved."
        log(.revised, step: index, "Owner approved new write action and resumed run at step \(index + 1): \(CockpitText.firstLine(actionSummary))", at: now)
        beginMembers(from: index, at: now)
        return true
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

/// One thing that happened in a run, for its timeline.
struct CockpitRunEvent: Codable, Equatable, Sendable {
    enum Kind: String, Codable, Sendable {
        case started, stepStarted, stepPassed, stepFailed, report, question, bug, fix, refusal, limit, paused, resumed, stopped, finished, recovered, revised, substituted, switched, note, managed
    }
    var at: Date
    var kind: Kind
    /// The step it belongs to (`CockpitStep.id.uuidString`), or nil for the run as a whole.
    var stepID: String?
    var text: String

    /// A run keeps its latest events, and each is a line, not a document.
    static let capacity = 1_000
    static let textLimit = 300

    static func appending(_ event: CockpitRunEvent, to events: [CockpitRunEvent]) -> [CockpitRunEvent] {
        var event = event
        if event.text.count > textLimit { event.text = String(event.text.prefix(textLimit - 1)) + "…" }
        let next = events + [event]
        return next.count > capacity ? Array(next.suffix(capacity)) : next
    }
}

// MARK: What the person is told, and when

extension CockpitRun {
    /// How long a running step may go without any sign of life before the person is warned.
    static let silenceThreshold: TimeInterval = 20 * 60

    /// How long a step's agent may stay without a call to MarkView and without a line in its terminal right after it was
    /// given the step. In 247 recorded steps the first call came after 23 s (median) and 96 s (95 %); the late ones (17
    /// minutes at most) had a terminal at work the whole time.
    static let startSilenceThreshold: TimeInterval = 3 * 60

    /// How long an agent that was asked in its terminal for a report may still make no call to MarkView (DEC-041). With the
    /// 20 minutes before the question that is 40: in 1,551 recorded gaps between an agent's calls inside a step, agents at
    /// work stayed without a call for 30 minutes at most (the one longer gap, 174 minutes, was an agent that waited).
    static let reminderAnswerThreshold: TimeInterval = 20 * 60

    /// How long the running step's agent has been quiet: since its last sign of life, or since the step began when it has shown none.
    /// nil when no step is running. `activity` is a sign of life that was too small to save (a MarkView tool call).
    /// While a group runs, each member is quiet since its own last sign of life (`stepActivity`: its MarkView tool calls), and the run
    /// is as quiet as its quietest member (REQ-004).
    func quietSeconds(now: Date, activity: Date? = nil, stepActivity: [UUID: Date] = [:]) -> TimeInterval? {
        quietestStep(now: now, activity: activity, stepActivity: stepActivity)?.seconds
    }

    /// The running step that has been quiet the longest, and for how long.
    func quietestStep(now: Date, activity: Date? = nil, stepActivity: [UUID: Date] = [:]) -> (index: Int, seconds: TimeInterval)? {
        guard status == .running, currentIndex != nil else { return nil }
        let group = isAtGroup
        var quietest: (index: Int, seconds: TimeInterval)?
        for index in currentMembers where steps[index].status == .running {
            let id = steps[index].stepID
            let signs = group ? [stepSignals?[id.uuidString], stepActivity[id], steps[index].startedAt]
                : [lastSignal, activity, stepActivity[id], steps[index].startedAt]
            guard let since = signs.compactMap({ $0 }).max() else { continue }
            let seconds = max(0, now.timeIntervalSince(since))
            if seconds > (quietest?.seconds ?? -1) { quietest = (index, seconds) }
        }
        return quietest
    }

    /// Whether the silence warning is due: a running step has been quiet longer than the threshold.
    func isSilent(now: Date, activity: Date? = nil, stepActivity: [UUID: Date] = [:], threshold: TimeInterval = CockpitRun.silenceThreshold) -> Bool {
        (quietSeconds(now: now, activity: activity, stepActivity: stepActivity) ?? 0) >= threshold
    }
}

/// A macOS notification about a run. `key` identifies the moment, so the same moment is announced once.
struct CockpitNotice: Equatable {
    enum Kind: String { case paused, stepFailed, limit, finished, stopped, silent }
    var kind: Kind
    var title: String
    var body: String
    var key: String

    /// What the person should hear when the run goes from `before` to `after`; nil when nothing needs their attention.
    /// A run seen for the first time (`before` nil) is announced only when it is already waiting for them.
    static func transition(from before: CockpitRun?, to after: CockpitRun, limitReached: Bool = false) -> CockpitNotice? {
        guard before?.status != after.status || before?.results.count != after.results.count else { return nil }
        let name = after.plan.displayTitle
        func notice(_ kind: Kind, _ title: String, _ body: String) -> CockpitNotice {
            CockpitNotice(kind: kind, title: title, body: String(body.prefix(200)), key: "\(after.id.uuidString)/\(kind.rawValue)/\(after.results.count)")
        }
        // A step that failed while the run goes on is announced as it happens (REQ-008, BUG-130); a group adds several results at once.
        if after.results.count > (before?.results.count ?? 0),
           let last = after.results.dropFirst(before?.results.count ?? 0).first(where: { $0.continuedAfterFailure == true }),
           let index = after.plan.steps.firstIndex(where: { $0.id == last.stepID }) {
            let goesOn = after.status == .finished ? "The run finished." : "The run goes on."
            return notice(.stepFailed, "A Cockpit step failed", "\(after.plan.steps[index].title): \(CockpitText.firstLine(last.detail)) \(goesOn)")
        }
        switch after.status {
        case .finished where before?.status != .finished:
            let verdict = after.completionVerdict
            let hasFailure = !verdict.unresolvedFailures.isEmpty || !verdict.unmetCriteria.isEmpty || !verdict.incompleteDelivery.isEmpty
            // What the supervisor parked for the person waits for them in a finished run (REQ-006).
            let waiting = after.conversation?.waiting?.count ?? 0
            let waits = "\(waiting) \(waiting == 1 ? "item waits" : "items wait") for you"
            if !hasFailure {
                guard waiting > 0 else { return notice(.finished, "Cockpit run finished", name) }
                return notice(.finished, "Cockpit run finished \u{00B7} \(waits)", name)
            }
            let failedCount = verdict.unresolvedFailures.count
            // Criteria a parked step was to meet stay unmet until the owner does what it waits for: that is no failure of the run.
            if failedCount == 0, waiting > 0 { return notice(.finished, "Cockpit run finished \u{00B7} \(waits)", "\(name): \(verdict.summary)") }
            let detail = failedCount > 0
                ? "\(name): \(failedCount) \(failedCount == 1 ? "step" : "steps") failed"
                : "\(name): \(verdict.summary)"
            return notice(.finished, "Cockpit run finished with failures", waiting > 0 ? "\(detail); \(waits)" : detail)
        case .paused where before?.status == .running || before == nil:
            if let index = after.currentMembers.first(where: { after.steps[$0].status == .failed }) {
                return notice(.stepFailed, "A Cockpit step failed", "\(after.plan.steps[index].title): \(CockpitText.firstLine(after.steps[index].detail))")
            }
            return notice(limitReached ? .limit : .paused, limitReached ? "A Cockpit limit was reached" : "Cockpit run paused", CockpitText.firstLine(after.waitingReason).isEmpty ? name : CockpitText.firstLine(after.waitingReason))
        case .stopped where before?.status == .running:
            return notice(limitReached ? .limit : .stopped, limitReached ? "A Cockpit limit was reached" : "Cockpit run stopped", CockpitText.firstLine(after.waitingReason).isEmpty ? name : CockpitText.firstLine(after.waitingReason))
        default:
            return nil
        }
    }

    /// The warning for a step that has shown no sign of life for `minutes`: `step`, or the current step.
    static func silence(of run: CockpitRun, minutes: Int, step: Int? = nil) -> CockpitNotice? {
        guard run.status == .running, let index = step ?? run.currentIndex, run.plan.steps.indices.contains(index) else { return nil }
        return CockpitNotice(kind: .silent, title: "A Cockpit step has gone quiet",
                             body: "\(run.plan.steps[index].title): no report for \(minutes) min. It may be waiting for an answer in its terminal.",
                             key: "\(run.id.uuidString)/silent/\(run.plan.steps[index].id.uuidString)/\(run.results.count)")
    }
}

// MARK: Where a note to the supervisor has got to

extension CockpitRun {
    /// What happened to a note since the person sent it: how many supervisor answers were written after it (each carried it), and the
    /// first step that began after it (its briefing carried it). Both zero/nil means it is still queued.
    struct NoteDelivery: Equatable {
        var answersAfter: Int
        var briefedStep: Int?
        var isQueued: Bool { answersAfter == 0 && briefedStep == nil }
    }

    func delivery(of note: CockpitCuratorNote) -> NoteDelivery {
        let answers = (exchanges ?? []).filter { $0.asked > note.at }.count
        var briefed: Int?
        if let began = (events ?? []).first(where: { $0.kind == .stepStarted && $0.at > note.at }),
           let id = began.stepID, let index = steps.firstIndex(where: { $0.stepID.uuidString == id }) {
            briefed = index + 1
        }
        return NoteDelivery(answersAfter: answers, briefedStep: briefed)
    }
}
