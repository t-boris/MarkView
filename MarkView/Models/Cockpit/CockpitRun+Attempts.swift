import Foundation

/// One time a step's agent ran: from the moment the host began the step to the moment it ended it, whatever started it (the plan
/// reaching the step, a retry, a recovery, continuing after a stop, a changed plan, another agent) and whatever ended it.
///
/// The run keeps every attempt and its statistics are their sum, so nothing a restart does can take a figure away, and each
/// figure names who spent it (BUG-200). A step's record has one time window that every new attempt writes again; it says where
/// the step stands, never what the step cost.
struct CockpitAttemptRecord: Codable, Equatable, Sendable, Identifiable {
    var id = UUID()
    var stepID: UUID
    /// Who did the work, as the plan said when the attempt began: a later change of the plan does not rename it.
    var agent: String
    var model: String?
    /// The category stated for the step then; nil when nobody stated one.
    var category: CockpitWorkCategory?
    /// 1...N for a bounded recovery of a failed prerequisite; nil for the step's own work.
    var recoveryAttempt: Int?
    var startedAt: Date
    /// Nil while the attempt runs.
    var endedAt: Date?
    /// Seconds inside the attempt its agent waited for the person's answer: no work.
    var waitedSeconds: Double?
    /// The sessions of the agent's own program during the attempt, as that program names them: its calls are counted by them.
    var sessions: [String]?
    /// What those sessions used inside the attempt, measured when it ended, so the figure outlives the program's logs. Nil while
    /// the attempt runs and when it ended without the app; it is then read from the logs.
    var usage: CockpitUsage?
    /// What happened during the attempt, counted as it happened: the run's timeline and its log of questions keep only their
    /// latest entries, so nothing is counted from them.
    var progressReports: Int?
    var refusals: Int?
    var supervisorQuestions: Int?

    /// Seconds the agent worked: up to `now` for an attempt that still runs.
    func workedSeconds(until now: Date) -> Double {
        max(0, (endedAt ?? now).timeIntervalSince(startedAt) - (waitedSeconds ?? 0))
    }
}

/// How an attempt ended, as the host measured it.
struct CockpitAttemptEnd {
    /// What the attempt's sessions used; nil when it could not be measured.
    var usage: CockpitUsage?
    var waitedSeconds: Double = 0
    /// Every session the host saw the agent's program name during the attempt.
    var sessions: [String] = []
}

// MARK: The run's attempts
extension CockpitRun {
    /// The agent of step `stepID` begins to work, in the attempt the host names `id`. An attempt of the step that nobody ended
    /// ends here.
    mutating func beginAttempt(_ id: UUID = UUID(), of stepID: UUID, agent: String, recoveryAttempt: Int? = nil, now: Date = Date()) {
        endAttempt(of: stepID, CockpitAttemptEnd(), now: now)
        let step = plan.steps.first { $0.id == stepID }
        // The model belongs to the agent the plan names; when the plan in the record names another one, it is not this attempt's.
        let model = step.flatMap { $0.agent == agent ? $0.chosenModel : nil }
        attempts = (attempts ?? []) + [CockpitAttemptRecord(id: id, stepID: stepID, agent: agent, model: model,
                                                            category: step.flatMap { CockpitWorkCategory.stated(for: $0) },
                                                            recoveryAttempt: recoveryAttempt, startedAt: now)]
    }

    /// The attempt of step `stepID` that runs now.
    func openAttempt(of stepID: UUID) -> CockpitAttemptRecord? {
        openAttemptIndex(of: stepID).flatMap { attempts?[$0] }
    }

    /// The agent of step `stepID` stopped working.
    mutating func endAttempt(of stepID: UUID, _ end: CockpitAttemptEnd, now: Date = Date()) {
        guard let index = openAttemptIndex(of: stepID), var attempt = attempts?[index] else { return }
        attempt.endedAt = max(now, attempt.startedAt)
        attempt.usage = end.usage
        if end.waitedSeconds > 0 { attempt.waitedSeconds = (attempt.waitedSeconds ?? 0) + end.waitedSeconds }
        let unseen = end.sessions.filter { !(attempt.sessions ?? []).contains($0) }
        if !unseen.isEmpty { attempt.sessions = (attempt.sessions ?? []) + unseen }
        attempts?[index] = attempt
    }

    /// The program of the agent of attempt `id` names its session. The attempt is named, not its step: the note is saved while
    /// the step goes on, and the step's next attempt has another agent program with sessions of its own.
    mutating func noteSession(_ session: String, ofAttempt id: UUID) {
        guard !session.isEmpty, let index = attempts?.firstIndex(where: { $0.id == id }), var attempt = attempts?[index],
              !(attempt.sessions ?? []).contains(session) else { return }
        attempt.sessions = (attempt.sessions ?? []) + [session]
        attempts?[index] = attempt
    }

    /// What a closed attempt's sessions used, measured after it ended (an attempt that ended without the app).
    mutating func setUsage(_ usage: CockpitUsage, ofAttempt id: UUID) {
        guard let index = attempts?.firstIndex(where: { $0.id == id && $0.endedAt != nil && $0.usage == nil }) else { return }
        attempts?[index].usage = usage
    }

    /// The closed attempts whose usage was never measured although their sessions are known.
    var unmeasuredAttempts: [CockpitAttemptRecord] {
        (attempts ?? []).filter { $0.endedAt != nil && $0.usage == nil && !($0.sessions ?? []).isEmpty }
    }

    /// Counts one event of the running attempt of step `stepID` (nil: the current step).
    mutating func count(_ counter: WritableKeyPath<CockpitAttemptRecord, Int?>, of stepID: UUID?) {
        let id = stepID ?? currentIndex.flatMap { steps.indices.contains($0) ? steps[$0].stepID : nil }
        guard let id, let index = openAttemptIndex(of: id), var attempt = attempts?[index] else { return }
        attempt[keyPath: counter] = (attempt[keyPath: counter] ?? 0) + 1
        attempts?[index] = attempt
    }

    private func openAttemptIndex(of stepID: UUID) -> Int? {
        attempts?.lastIndex { $0.stepID == stepID && $0.endedAt == nil }
    }

    /// A run that is read from its file runs nowhere. An attempt left open (the app closed while it ran) ended when the run last
    /// showed a sign of life, `now`. A run saved before attempts were kept gets them from what it saved.
    mutating func settleAttempts(now: Date) {
        if attempts == nil {
            attempts = attemptsOfARunSavedWithoutThem(now: now)
            stepTelemetry = nil
        }
        attempts = attempts?.map { attempt in
            guard attempt.endedAt == nil else { return attempt }
            var ended = attempt
            ended.endedAt = max(now, attempt.startedAt)
            return ended
        }
    }

    /// One attempt for each step that ran or has a saved snapshot, with the figures as they were saved: the window of the step's
    /// last attempt and a snapshot counted from every session of its assistant. They cannot be made exact afterwards.
    private func attemptsOfARunSavedWithoutThem(now: Date) -> [CockpitAttemptRecord] {
        let snapshots = stepTelemetry ?? [:]
        let planned = plan.steps.map(\.id)
        let removed = snapshots.values.map(\.stepID).filter { !planned.contains($0) }.sorted { $0.uuidString < $1.uuidString }
        let counted = CockpitEventCounts(run: self)
        return (planned + removed).compactMap { id in
            let record = steps.first { $0.stepID == id }
            let saved = snapshots[id.uuidString]
            guard record?.startedAt != nil || saved != nil else { return nil }
            let step = plan.steps.first { $0.id == id }
            let start = record?.startedAt ?? began ?? now
            let end = record?.endedAt ?? (record?.startedAt == nil ? start.addingTimeInterval(saved?.durationSeconds ?? 0) : max(now, start))
            // The snapshot kept the longest window the step ever had; the record keeps only the last one.
            let seconds = max(end.timeIntervalSince(start), saved?.durationSeconds ?? 0)
            return CockpitAttemptRecord(
                stepID: id, agent: saved?.agent ?? step?.agent ?? "", model: saved?.model ?? step?.chosenModel,
                category: saved?.category ?? step.flatMap { CockpitWorkCategory.stated(for: $0) },
                startedAt: end.addingTimeInterval(-seconds), endedAt: end,
                usage: saved.map(CockpitUsage.init(saved:)),
                progressReports: saved?.progressReports ?? counted.reports[id.uuidString],
                refusals: saved?.refusals ?? counted.refusals[id.uuidString],
                supervisorQuestions: saved?.supervisorQuestions ?? counted.questions[id.uuidString])
        }
    }
}

/// What a run's timeline and log of questions still hold for each step: the only count a run saved without attempts has.
private struct CockpitEventCounts {
    var reports: [String: Int] = [:]
    var refusals: [String: Int] = [:]
    var questions: [String: Int] = [:]

    init(run: CockpitRun) {
        for event in run.events ?? [] {
            guard let step = event.stepID else { continue }
            if event.kind == .report { reports[step, default: 0] += 1 }
            if event.kind == .refusal { refusals[step, default: 0] += 1 }
        }
        for exchange in run.exchanges ?? [] { questions[exchange.stepID, default: 0] += 1 }
    }
}
