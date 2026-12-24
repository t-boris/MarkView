import Foundation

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
        if let notice = failureOnTheWay(from: before, to: after) { return notice }
        switch after.status {
        case .finished where before?.status != .finished:
            return finished(after)
        case .paused where before?.status == .running || before == nil:
            return paused(after, limitReached: limitReached)
        case .stopped where before?.status == .running:
            return halted(after, limitReached: limitReached, otherwise: (.stopped, "Cockpit run stopped"))
        default:
            return nil
        }
    }

    private static func about(_ run: CockpitRun, _ kind: Kind, _ title: String, _ body: String) -> CockpitNotice {
        CockpitNotice(kind: kind, title: title, body: String(body.prefix(200)), key: "\(run.id.uuidString)/\(kind.rawValue)/\(run.results.count)")
    }

    /// A step that failed while the run goes on is announced as it happens (REQ-008, BUG-130); a group adds several results at once.
    private static func failureOnTheWay(from before: CockpitRun?, to after: CockpitRun) -> CockpitNotice? {
        let known = before?.results.count ?? 0
        guard after.results.count > known,
              let last = after.results.dropFirst(known).first(where: { $0.continuedAfterFailure == true }),
              let index = after.plan.steps.firstIndex(where: { $0.id == last.stepID }) else { return nil }
        let goesOn = after.status == .finished ? "The run finished." : "The run goes on."
        return about(after, .stepFailed, "A Cockpit step failed", "\(after.plan.steps[index].title): \(CockpitText.firstLine(last.detail)) \(goesOn)")
    }

    private static func finished(_ run: CockpitRun) -> CockpitNotice {
        let name = run.plan.displayTitle
        let verdict = run.completionVerdict
        let hasFailure = !verdict.unresolvedFailures.isEmpty || !verdict.unmetCriteria.isEmpty || !verdict.incompleteDelivery.isEmpty
        // What the supervisor parked for the person waits for them in a finished run (REQ-006).
        let waiting = run.conversation?.waiting?.count ?? 0
        let waits = "\(waiting) \(waiting == 1 ? "item waits" : "items wait") for you"
        if !hasFailure {
            guard waiting > 0 else { return about(run, .finished, "Cockpit run finished", name) }
            return about(run, .finished, "Cockpit run finished \u{00B7} \(waits)", name)
        }
        let failedCount = verdict.unresolvedFailures.count
        // Criteria a parked step was to meet stay unmet until the owner does what it waits for: that is no failure of the run.
        if failedCount == 0, waiting > 0 { return about(run, .finished, "Cockpit run finished \u{00B7} \(waits)", "\(name): \(verdict.summary)") }
        let detail = failedCount > 0
            ? "\(name): \(failedCount) \(failedCount == 1 ? "step" : "steps") failed"
            : "\(name): \(verdict.summary)"
        return about(run, .finished, "Cockpit run finished with failures", waiting > 0 ? "\(detail); \(waits)" : detail)
    }

    private static func paused(_ run: CockpitRun, limitReached: Bool) -> CockpitNotice {
        if let index = run.currentMembers.first(where: { run.steps[$0].status == .failed }) {
            return about(run, .stepFailed, "A Cockpit step failed", "\(run.plan.steps[index].title): \(CockpitText.firstLine(run.steps[index].detail))")
        }
        return halted(run, limitReached: limitReached, otherwise: (.paused, "Cockpit run paused"))
    }

    /// A run that waits or stopped, said with its reason, or with its name when it has none. A reached limit is what is announced.
    private static func halted(_ run: CockpitRun, limitReached: Bool, otherwise: (kind: Kind, title: String)) -> CockpitNotice {
        let reason = CockpitText.firstLine(run.waitingReason)
        return about(run, limitReached ? .limit : otherwise.kind, limitReached ? "A Cockpit limit was reached" : otherwise.title,
                     reason.isEmpty ? run.plan.displayTitle : reason)
    }

    /// The warning for a step that has shown no sign of life for `minutes`: `step`, or the current step.
    static func silence(of run: CockpitRun, minutes: Int, step: Int? = nil) -> CockpitNotice? {
        guard run.status == .running, let index = step ?? run.currentIndex, run.plan.steps.indices.contains(index) else { return nil }
        return CockpitNotice(kind: .silent, title: "A Cockpit step has gone quiet",
                             body: "\(run.plan.steps[index].title): no report for \(minutes) min. It may be waiting for an answer in its terminal.",
                             key: "\(run.id.uuidString)/silent/\(run.plan.steps[index].id.uuidString)/\(run.results.count)")
    }
}

/// What the supervisor parked for the owner in a finished run, as the window's notice says it.
struct CockpitParkedItems: Equatable {
    let count: Int
    let summary: String

    /// nil for a run that is not finished or left nothing.
    init?(finished run: CockpitRun) {
        guard run.status == .finished, let waiting = run.conversation?.waiting, !waiting.isEmpty else { return nil }
        count = waiting.count
        let done = run.steps.filter { $0.status == .passed }.count
        summary = "\(run.plan.displayTitle) \u{00B7} \(done) of \(run.steps.count) steps done \u{00B7} \(waiting.count) parked by autopilot for the owner"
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
