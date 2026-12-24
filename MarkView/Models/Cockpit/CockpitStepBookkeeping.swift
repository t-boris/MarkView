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

/// The running steps of an execution (a group's members run at once): when each began (monotonic seconds) and what it has used of
/// the fix cycle limit. A group adds its wall-clock time to the run, not the sum (DEC-003).
struct CockpitStepClocks {
    private var started: [UUID: TimeInterval] = [:]
    private var meters: [UUID: CockpitStepMeter] = [:]
    /// The running steps that wait for the person's answer: a wait is no work, so it does not count against the time limit.
    private var waiting: Set<UUID> = []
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

    mutating func begin(_ id: UUID, cycleLimit: Int?, cyclesBefore: Int, at now: TimeInterval) {
        meters[id] = CockpitStepMeter(cycleLimit: cycleLimit, cyclesBefore: cyclesBefore)
        started[id] = now
        if busySince == nil { busySince = now }
    }

    /// Ends a running step: its fix cycles, and the busy time when it was the last one running. nil when the step was not running.
    mutating func end(_ id: UUID, at now: TimeInterval) -> (seconds: Double, fixCycles: Int)? {
        guard started.removeValue(forKey: id) != nil else { return nil }
        let cycles = meters.removeValue(forKey: id)?.stepCycles ?? 0
        activity[id] = nil
        waiting.remove(id)
        guard started.isEmpty else {
            restWhenAllWait(at: now)
            return (0, cycles)
        }
        let seconds = busySeconds(at: now)
        (busyBefore, busySince) = (0, nil)
        return (seconds, cycles)
    }

    /// The step's agent waits for the person's answer from now on, or has it.
    mutating func setWaiting(_ waits: Bool, _ id: UUID, at now: TimeInterval) {
        guard isRunning(id) else { return }
        if waits {
            waiting.insert(id)
            restWhenAllWait(at: now)
        } else if waiting.remove(id) != nil, busySince == nil {
            busySince = now
        }
    }

    private mutating func restWhenAllWait(at now: TimeInterval) {
        guard let since = busySince, waiting.isSuperset(of: started.keys) else { return }
        busyBefore += now - since
        busySince = nil
    }

    mutating func noteActivity(_ id: UUID, at date: Date) {
        if isRunning(id) { activity[id] = date }
    }

    mutating func noteGate(cycles count: Int, stepID: UUID) { meters[stepID]?.noteGate(cycles: count) }
    mutating func noteReport(pass: Int, fixes: [String], stepID: UUID) { meters[stepID]?.noteReport(pass: pass, fixes: fixes) }
}
