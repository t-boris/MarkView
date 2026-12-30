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

    /// The state below is changed only by the run's own methods, in this file and the `CockpitRun+` extensions.
    var plan: CockpitPlan
    var status: Status = .awaitingApproval
    var steps: [StepRecord]
    var results: [StepResult] = []
    var currentIndex: Int?
    var waitingReason = ""
    var approval: CockpitApproval?
    var pendingRevision: Revision?
    /// Seconds the run's agents have worked, across interruptions: what the time limit is measured against. Absent in older runs.
    var activeSeconds: Double? = nil
    /// Fix cycles the run's steps have used: what the fix cycle limit is measured against. Absent in older runs.
    var fixCyclesUsed: Int? = nil
    /// What the supervisor answered the agents, the latest `CockpitSupervisor.logLimit`. Absent in older runs.
    var exchanges: [CockpitSupervisorExchange]? = nil
    /// When the run was approved and started; absent in older runs.
    private(set) var startedAt: Date? = nil
    /// The last time the run showed a sign of life: a step began, the agent reported, asked or was refused. What "no report for N minutes" counts from.
    var lastSignal: Date? = nil
    /// What happened, the latest `CockpitRunEvent.capacity`. Absent in older runs.
    var events: [CockpitRunEvent]? = nil
    /// What the person switched off on the run screen while the run was going (DEC-028). Absent in older runs and until a lever is used.
    var switches: CockpitLiveSwitches? = nil
    /// The controls as the person left them: those approved at the start, narrowed by the levers moved while the run went.
    var liveControls: CockpitControls { plan.controls.narrowed(by: switches ?? CockpitLiveSwitches()) }
    /// What the person told the supervisor, the latest `CockpitCuratorNote.capacity`. Absent in older runs.
    var notes: [CockpitCuratorNote]? = nil
    /// The decisions, review findings, external completions and surviving processes of a managed implementation run; nil otherwise.
    var managed: CockpitManagedState? = nil
    /// Specific input or decision needed from the person while paused on a failed step; absent in older runs.
    var neededInput: String? = nil
    /// Bounded recovery attempts already run for the current prerequisite failure; absent when none have run.
    var recoveryAttempts: Int? = nil
    /// The results of the members of the running group that have ended while others still run. They join `results` in plan order
    /// when the last member ends, as the workflow records them (REQ-003); after an interruption the passed ones are kept (REQ-006).
    /// Absent outside a group and in older runs.
    var groupResults: [StepResult]? = nil
    /// The last sign of life of each step that ran in a group (`CockpitStep.id.uuidString`): what its own quiet time counts from
    /// (REQ-004). Absent in older runs and in runs without groups.
    var stepSignals: [String: Date]? = nil
    /// Equivalent step substitutions applied automatically under explicit plan-approval delegation (DEC-027, REQ-002).
    var substitutions: [CockpitSubstitutionRecord]? = nil
    /// Known mandatory blockers disclosed and explicitly confirmed when starting from a selected step (DEC-031, REQ-001).
    private(set) var disclosedBlockers: [CockpitFeasibilityIssue]? = nil
    /// True when the run was interrupted because MarkView closed; requires explicit owner decision to resume (DEC-032, REQ-004).
    var interruptedByAppClose: Bool? = nil
    /// Structured actionable pause handoff when waiting on the owner (REQ-003).
    var pauseHandoff: CockpitPauseHandoff? = nil
    /// Number of automatic clean-slate interruption retries performed while MarkView remained open (DEC-032).
    var reconciliationRetriesUsed: Int? = nil
    /// Explanation of the last evidence-based continuation point selected (REQ-004 AC #2).
    var continuationExplanation: String? = nil
    /// Every time a step's agent ran, oldest first; the run's statistics are their sum (`CockpitAttemptRecord`). The list only
    /// grows: a change of the plan keeps the attempts of the steps it changes or removes. Nil in a run saved before BUG-200 until
    /// it is read (`settleAttempts`).
    var attempts: [CockpitAttemptRecord]? = nil
    /// What a run saved before BUG-200 measured per step, keyed by the step's UUID string. Read once, into `attempts`; never written.
    var stepTelemetry: [String: CockpitStepTelemetry]? = nil
    /// Pending owner approval for a newly discovered write action required to satisfy final verification criteria (DEC-038, REQ-001).
    var pendingWriteApproval: CockpitPendingWriteApproval? = nil
    /// The person's conversation with the supervisor while the run waited for them (talk-to-the-supervisor-of-a-paused-cockpit).
    /// Absent in older runs.
    var conversation: CockpitConversation? = nil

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
    mutating func log(_ kind: CockpitRunEvent.Kind, stepID: String?, _ text: String = "", at now: Date, signal: Bool = false) {
        events = CockpitRunEvent.appending(CockpitRunEvent(at: now, kind: kind, stepID: stepID, text: text), to: events ?? [])
        if signal { noteSignal(of: stepID, at: now) }
    }

    /// A sign of life of the run, and of the step it belongs to when that step runs in a group.
    mutating func noteSignal(of stepID: String?, at now: Date) {
        lastSignal = now
        guard let stepID, isAtGroup, currentMembers.contains(where: { steps[$0].stepID.uuidString == stepID }) else { return }
        var signals = stepSignals ?? [:]
        signals[stepID] = now
        stepSignals = signals
    }

    mutating func log(_ kind: CockpitRunEvent.Kind, step index: Int?, _ text: String = "", at now: Date, signal: Bool = false) {
        log(kind, stepID: index.flatMap { steps.indices.contains($0) ? steps[$0].stepID.uuidString : nil }, text, at: now, signal: signal)
    }

    /// The steps that start when the run reaches step `index` begin now: `index` and the rest of its group (REQ-003). A member that
    /// already passed (kept after an interruption) does not run again.
    mutating func beginMembers(from index: Int, at now: Date) {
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
        // A run started by this version keeps its attempts from the first one; one started again keeps those it has.
        if attempts == nil { attempts = [] }
        log(.started, step: nil, Self.startMessage(approval: approval, at: index), at: now)
        beginMembers(from: index, at: now)
        return true
    }

    /// The timeline's line for a start: where it began and what the person confirmed or delegated with it.
    private static func startMessage(approval: CockpitApproval, at index: Int) -> String {
        let opening = index == 0 ? "The run was approved and started" : "The run was approved and started at step \(index + 1)"
        let confirmed = approval.blockersConfirmed && !approval.disclosedBlockers.isEmpty
            ? " (proceeding with \(approval.disclosedBlockers.count) disclosed blocker(s) confirmed)."
            : "."
        let delegated = approval.delegatedSubstitutions ? " Equivalent step substitutions delegated." : ""
        return opening + confirmed + delegated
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

    /// Whether the run still holds the project: approved and started, and neither stopped nor finished (REQ-001).
    var isUnfinished: Bool { status == .running || status == .paused }
}
