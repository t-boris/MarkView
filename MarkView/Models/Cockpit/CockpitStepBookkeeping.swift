import Foundation

/// What was observed around each step of an execution, for reconciling a step that was interrupted or failed.
struct CockpitStepEvidenceLog {
    private(set) var snapshots: [String: CockpitStepAudit.Snapshot] = [:]
    private(set) var deliveries: [String: CockpitDeliveryEvidence] = [:]
    private(set) var sideEffects: [String: Bool] = [:]
    private(set) var triedRemedies: [String: [String]] = [:]

    mutating func noteSnapshot(_ snapshot: CockpitStepAudit.Snapshot, forStep id: String) {
        snapshots[id] = snapshot
        sideEffects[id] = false
    }

    mutating func noteDelivery(_ delivery: CockpitDeliveryEvidence, forStep id: String) {
        deliveries[id] = delivery
    }

    mutating func noteSideEffects(_ hadSideEffects: Bool, forStep id: String) {
        sideEffects[id] = (sideEffects[id] ?? false) || hadSideEffects
    }

    mutating func noteTriedRemedy(_ assignment: String, forStep id: String) {
        let trimmed = assignment.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        var existing = triedRemedies[id] ?? []
        if !existing.contains(trimmed) {
            existing.append(trimmed)
            triedRemedies[id] = existing
        }
    }
}

/// The attempt a running step is in: its identity in the run's record and the sessions its agent's program has named.
struct CockpitRunningAttempt: Equatable {
    let id = UUID()
    var sessions: [String] = []
}

/// The running steps of an execution (a group's members run at once): when each began (monotonic seconds) and what it has used of
/// the fix cycle limit. A group adds its wall-clock time to the run, not the sum (DEC-003).
struct CockpitStepClocks {
    /// What ending a running step gives back.
    struct Ended {
        /// The busy time of the run when the step was the last one running; 0 otherwise.
        var seconds: Double
        var fixCycles: Int
        /// Seconds the step waited for the person's answer.
        var waited: Double
        var attempt: CockpitRunningAttempt
    }

    private var started: [UUID: TimeInterval] = [:]
    private var attempts: [UUID: CockpitRunningAttempt] = [:]
    private var meters: [UUID: CockpitStepMeter] = [:]
    /// The running steps that wait for the person's answer, and since when: a wait is no work, so it does not count against the
    /// time limit or as time of the step's attempt.
    private var waitingSince: [UUID: TimeInterval] = [:]
    /// Seconds each running step has waited before.
    private var waited: [UUID: Double] = [:]
    /// Seconds worked before the last time every running step waited, and since when at least one of them works again.
    private var busyBefore = 0.0
    private var busySince: TimeInterval?
    /// Each running step's last tool call.
    private(set) var activity: [UUID: Date] = [:]

    var isIdle: Bool { started.isEmpty }
    func isRunning(_ id: UUID) -> Bool { started[id] != nil }
    /// Whether a running step works now.
    var isBusy: Bool { busySince != nil }
    func busySeconds(at now: TimeInterval) -> Double { busyBefore + (busySince.map { now - $0 } ?? 0) }
    /// Fix cycles of the running steps, and the limit they share.
    var cycles: Int { meters.values.reduce(0) { $0 + $1.stepCycles } }
    var cycleLimit: Int? { meters.values.compactMap(\.cycleLimit).first }

    /// A step begins to run; returns the identity of this attempt of it.
    @discardableResult
    mutating func begin(_ id: UUID, cycleLimit: Int?, cyclesBefore: Int, at now: TimeInterval) -> UUID {
        meters[id] = CockpitStepMeter(cycleLimit: cycleLimit, cyclesBefore: cyclesBefore)
        started[id] = now
        if busySince == nil { busySince = now }
        let attempt = CockpitRunningAttempt()
        attempts[id] = attempt
        return attempt.id
    }

    /// The program of running step `id`'s agent names its session; returns the attempt it belongs to when the session is new.
    mutating func noteSession(_ session: String, of id: UUID) -> UUID? {
        guard !session.isEmpty, var attempt = attempts[id], !attempt.sessions.contains(session) else { return nil }
        attempt.sessions.append(session)
        attempts[id] = attempt
        return attempt.id
    }

    /// Ends a running step. nil when the step was not running.
    mutating func end(_ id: UUID, at now: TimeInterval) -> Ended? {
        guard started.removeValue(forKey: id) != nil, let attempt = attempts.removeValue(forKey: id) else { return nil }
        let cycles = meters.removeValue(forKey: id)?.stepCycles ?? 0
        activity[id] = nil
        let waitedHere = (waited.removeValue(forKey: id) ?? 0) + (waitingSince.removeValue(forKey: id).map { now - $0 } ?? 0)
        guard started.isEmpty else {
            restWhenAllWait(at: now)
            return Ended(seconds: 0, fixCycles: cycles, waited: waitedHere, attempt: attempt)
        }
        let seconds = busySeconds(at: now)
        (busyBefore, busySince) = (0, nil)
        return Ended(seconds: seconds, fixCycles: cycles, waited: waitedHere, attempt: attempt)
    }

    /// The step's agent waits for the person's answer from now on, or has it.
    mutating func setWaiting(_ waits: Bool, _ id: UUID, at now: TimeInterval) {
        guard isRunning(id) else { return }
        if waits {
            if waitingSince[id] == nil { waitingSince[id] = now }
            restWhenAllWait(at: now)
        } else if let since = waitingSince.removeValue(forKey: id) {
            waited[id, default: 0] += now - since
            if busySince == nil { busySince = now }
        }
    }

    private mutating func restWhenAllWait(at now: TimeInterval) {
        guard let since = busySince, Set(waitingSince.keys).isSuperset(of: started.keys) else { return }
        busyBefore += now - since
        busySince = nil
    }

    mutating func noteActivity(_ id: UUID, at date: Date) {
        if isRunning(id) { activity[id] = date }
    }

    mutating func noteGate(cycles count: Int, stepID: UUID) { meters[stepID]?.noteGate(cycles: count) }
    mutating func noteReport(pass: Int, fixes: [String], stepID: UUID) { meters[stepID]?.noteReport(pass: pass, fixes: fixes) }
}
