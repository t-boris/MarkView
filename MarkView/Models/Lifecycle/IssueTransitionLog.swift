import Foundation
#if canImport(MarkViewCore)
import MarkViewCore
#endif

// The durable side of the lifecycle (issue-lifecycle-management, plan I-2): the transition history and operation journal
// of a project (DEC-014) and the one service that applies a decided transition around the stored status. Foundation only
// (with IssueLifecycle.swift), so tools/tests/issue-lifecycle-tests.sh compiles it on its own.
//
// One operation is: a `begin` record (the journal), the status written with a compare-and-set, an `applied` record.
// A request repeated with the same command id returns its first outcome; a request that saw an older status is stale; an
// operation that stopped between its writes is found by `recoverPending` and finished or closed, never left as a success.

/// How the rules let a request through: on what basis, and which conditions a person's override bypassed (nil: no override).
struct TransitionRuling {
    var basis: TransitionBasis
    var bypassed: [LifecycleCondition]?
}

/// The workflow revision and rule variant a record is decided under, when they are not the request's own.
struct ProcessStamp {
    var workflowRevision: Int
    var variant: String?
}

/// Serial: one transition at a time per project in this process. Another process or window is guarded by the
/// compare-and-set on the stored status.
// unchecked Sendable: every stored property is a `let` (the store protocols and the clock are not declared Sendable); `lock` serializes each transition.
final class IssueTransitionService: @unchecked Sendable {
    let storage: TransitionStorage
    let statuses: LifecycleStatusStore
    let now: () -> Date
    let lock = NSRecursiveLock()

    init(storage: TransitionStorage, statuses: LifecycleStatusStore, now: @escaping () -> Date = Date.init) {
        self.storage = storage
        self.statuses = statuses
        self.now = now
    }

    func records() -> [TransitionRecord] { (try? storage.load()) ?? [] }

    func history(_ kind: IssueKind, _ issue: String, reportPath: String? = nil) -> IssueHistory {
        lock.lock(); defer { lock.unlock() }
        return makeHistory(kind, issue, reportPath: reportPath, all: records())
    }

    func makeHistory(_ kind: IssueKind, _ issue: String, reportPath: String?, all: [TransitionRecord]) -> IssueHistory {
        let includeLegacy = reportPath.map { statuses.isDefaultReport(kind: kind, issue: issue, reportPath: $0) } ?? true
        return IssueHistory(kind: kind, issue: issue, reportPath: reportPath, includeLegacy: includeLegacy, all: all)
    }

    // MARK: Applying

    func apply(_ request: TransitionRequest) -> ApplyResult {
        lock.lock(); defer { lock.unlock() }
        // An operation of an earlier run that stopped half way is closed first, against the status as it is now.
        if !records().filter({ $0.phase == .begin }).isEmpty { recoverPending() }
        let history: IssueHistory
        do {
            history = makeHistory(request.kind, request.issue, reportPath: request.reportPath, all: try storage.load())
        } catch {
            return .failed("the lifecycle history could not be read (\(error.localizedDescription))")
        }
        if let first = history.answered(command: request.command) { return .duplicate(first) }

        guard let current = statuses.status(kind: request.kind, issue: request.issue, reportPath: request.reportPath) else {
            return .failed("\(request.issue) does not exist.")
        }
        if isOutdated(request, current: current, history: history) {
            return recordRejected(request, history, current: current, rejection: nil)
        }

        switch LifecyclePolicy.decide(request) {
        case .noChange:
            return .unchanged
        case .rejected(let rejection):
            return recordRejected(request, history, current: current, rejection: rejection)
        case .allowed(let basis):
            return perform(request, TransitionRuling(basis: basis))
        case .overridden(let basis, let bypassed):
            return perform(request, TransitionRuling(basis: basis, bypassed: bypassed))
        }
    }

    /// The request was based on a status that is no longer stored, or on an observation older than the state the history
    /// already holds, which must not overwrite it (REQ-005 criterion 2).
    private func isOutdated(_ request: TransitionRequest, current: String, history: IssueHistory) -> Bool {
        if LifecycleVocabulary.normalize(current) != LifecycleVocabulary.normalize(request.from) { return true }
        guard let observed = request.observedAt, let last = history.lastChange else { return false }
        return observed < last.at
    }

    private func recordRejected(_ request: TransitionRequest, _ history: IssueHistory, current: String, rejection: Rejection?) -> ApplyResult {
        let message = rejection?.message ?? "stale: the stored status is \"\(current)\""
        let record = TransitionRecord(phase: .rejected, command: request.command, kind: request.kind, issue: request.issue,
                                      from: request.from, to: request.to, actor: request.actor, at: now(), reason: request.reason,
                                      missing: rejection?.missing ?? [], message: message,
                                      workflowRevision: request.workflow.revision, variant: request.variant.id,
                                      reportPath: request.reportPath)
        // MarkView's own observers ask again at every poll: a refusal identical to the last one is not recorded again.
        let repeated = request.actor.kind == .system && history.records.last.map { last in
            last.phase == .rejected && last.to == record.to && last.from == record.from && last.message == record.message
                && last.actor.name == record.actor.name
        } == true
        if !repeated { try? storage.append(record) }
        if let rejection { return .rejected(rejection) }
        return .stale(current: current)
    }

    /// Writes an allowed transition: the journal, the status, the record. `stamp` replaces the request's own revision and variant.
    func perform(_ request: TransitionRequest, _ ruling: TransitionRuling, stamp: ProcessStamp? = nil) -> ApplyResult {
        let operation = UUID()
        let basis = ruling.basis
        let override = ruling.bypassed != nil
        let evidence = override ? [] : request.evidence.lines(for: basis.met)
        func record(_ phase: TransitionRecord.Phase, message: String? = nil) -> TransitionRecord {
            TransitionRecord(id: operation, phase: phase, command: request.command, kind: request.kind, issue: request.issue,
                             from: LifecycleVocabulary.normalize(request.from), to: LifecycleVocabulary.normalize(request.to),
                             actor: request.actor, at: now(), reason: request.trimmedReason.isEmpty ? nil : request.trimmedReason,
                             transitionKind: basis.kind, override: override, bypassed: ruling.bypassed ?? [], evidence: evidence, message: message,
                             workflowRevision: stamp?.workflowRevision ?? request.workflow.revision,
                             variant: stamp?.variant ?? request.variant.id,
                             reportPath: request.reportPath)
        }
        let begin = record(.begin)
        do { try storage.append(begin) } catch {
            return .failed("the lifecycle history could not be written (\(error.localizedDescription))")
        }
        let written: Bool
        do {
            written = try statuses.compareAndSet(kind: request.kind, issue: request.issue, reportPath: request.reportPath,
                                                 expected: request.from, to: begin.to)
        } catch {
            closeAborted(record(.aborted, message: "the status could not be written (\(error.localizedDescription))"))
            return .failed("the status could not be written (\(error.localizedDescription))")
        }
        guard written else {
            closeAborted(record(.aborted, message: "the stored status changed meanwhile"))
            return .stale(current: statuses.status(kind: request.kind, issue: request.issue, reportPath: request.reportPath) ?? "")
        }
        let applied = record(.applied)
        do { try storage.append(applied) } catch {
            return .unrecorded(operation: operation, message: error.localizedDescription)
        }
        return .applied(applied)
    }

    /// Closes the journal of an operation that changed nothing. When even this cannot be written, the begin record stays open and
    /// `recoverPending` closes it at the next apply or start.
    private func closeAborted(_ record: TransitionRecord) {
        do { try storage.append(record) } catch {
            AppLog.store.error("The aborted transition could not be recorded; it stays pending: \(error.localizedDescription)")
        }
    }

    // MARK: Recovery and external edits

    enum Recovery: Equatable, Sendable {
        case finished(TransitionRecord)
        case aborted(TransitionRecord)
        /// The status is neither the one before nor the one after: someone else changed it.
        case conflicting(TransitionRecord)
    }

    /// Looks at every operation that began and never closed (after a crash, a full disk, a quit) and closes it against the
    /// status as it is now. Safe to run any number of times.
    @discardableResult
    func recoverPending() -> [Recovery] {
        lock.lock(); defer { lock.unlock() }
        guard let all = try? storage.load() else { return [] }
        let closed = Set(all.filter { [.applied, .recovered, .aborted].contains($0.phase) }.map(\.id))
        return all.filter { $0.phase == .begin && !closed.contains($0.id) }.compactMap(close)
    }

    /// Closes one unfinished operation according to the status as it is now; nil when the closing record cannot be written.
    private func close(_ pending: TransitionRecord) -> Recovery? {
        let current = LifecycleVocabulary.normalize(statuses.status(kind: pending.kind, issue: pending.issue, reportPath: pending.reportPath) ?? "")
        var closing = pending
        closing.at = now()
        let recovery: (TransitionRecord) -> Recovery
        if current == pending.to {
            closing.phase = .recovered
            closing.message = "finished after an interruption"
            recovery = Recovery.finished
        } else if current == pending.from {
            closing.phase = .aborted
            closing.message = "interrupted before the status was written"
            recovery = Recovery.aborted
        } else {
            closing.phase = .aborted
            closing.message = "the status is now \"\(current)\", changed by someone else"
            recovery = Recovery.conflicting
        }
        return (try? storage.append(closing)) != nil ? recovery(closing) : nil
    }

    /// Whether the file says the issue has `status` right now. A caller that works from a copy loaded a moment ago must not
    /// record that copy as a fact: another thread may have changed the status since, and the record would be a false edit.
    private func isStored(_ kind: IssueKind, _ issue: String, _ status: String, reportPath: String? = nil) -> Bool {
        statuses.status(kind: kind, issue: issue, reportPath: reportPath).map(LifecycleVocabulary.normalize) == LifecycleVocabulary.normalize(status)
    }

    /// Records the status of an issue seen for the first time, so that a later difference can be told from a first look.
    @discardableResult
    func recordBaseline(_ kind: IssueKind, _ issue: String, reportPath: String? = nil, status: String,
                        actor: LifecycleActor = .system("MarkView")) -> Bool {
        lock.lock(); defer { lock.unlock() }
        guard isStored(kind, issue, status, reportPath: reportPath) else { return false }
        guard makeHistory(kind, issue, reportPath: reportPath, all: records()).changes.isEmpty else { return false }
        let scope = reportPath ?? issue
        let record = TransitionRecord(phase: .baseline, command: "baseline:\(kind.rawValue):\(scope)", kind: kind, issue: issue,
                                      from: "", to: LifecycleVocabulary.normalize(status), actor: actor, at: now(), verified: true,
                                      reportPath: reportPath)
        return (try? storage.append(record)) != nil
    }

    /// Records that the stored status is not the one the history ends with and no operation is pending (DEC-015).
    @discardableResult
    func recordExternalEdit(_ kind: IssueKind, _ issue: String, reportPath: String? = nil, from: String, to: String) -> TransitionRecord? {
        lock.lock(); defer { lock.unlock() }
        let history = makeHistory(kind, issue, reportPath: reportPath, all: records())
        guard history.pending.isEmpty, let expected = history.expectedStatus, isStored(kind, issue, to, reportPath: reportPath),
              LifecycleVocabulary.normalize(expected) == LifecycleVocabulary.normalize(from),
              LifecycleVocabulary.normalize(from) != LifecycleVocabulary.normalize(to) else { return nil }
        let scope = reportPath ?? issue
        let record = TransitionRecord(phase: .external, command: "external:\(kind.rawValue):\(scope):\(LifecycleVocabulary.normalize(from)):\(LifecycleVocabulary.normalize(to)):\(history.records.count)",
                                      kind: kind, issue: issue, from: LifecycleVocabulary.normalize(from), to: LifecycleVocabulary.normalize(to),
                                      actor: LifecycleActor(kind: .system, name: "external edit"), at: now(),
                                      message: "The status was changed outside MarkView; the lifecycle conditions were not checked.", verified: false,
                                      reportPath: reportPath)
        return (try? storage.append(record)) != nil ? record : nil
    }

    /// Evidence now confirms the issue's current completed status.
    @discardableResult
    func recordConfirmation(_ kind: IssueKind, _ issue: String, reportPath: String? = nil, status: String, evidence: [String]) -> TransitionRecord? {
        lock.lock(); defer { lock.unlock() }
        let history = makeHistory(kind, issue, reportPath: reportPath, all: records())
        guard history.expectedStatus.map({ LifecycleVocabulary.normalize($0) == LifecycleVocabulary.normalize(status) }) == true else { return nil }
        let scope = reportPath ?? issue
        let record = TransitionRecord(phase: .confirmed, command: "confirm:\(kind.rawValue):\(scope):\(history.records.count)", kind: kind, issue: issue,
                                      from: LifecycleVocabulary.normalize(status), to: LifecycleVocabulary.normalize(status),
                                      actor: .system("MarkView evidence"), at: now(), transitionKind: .completion, evidence: evidence, verified: true,
                                      reportPath: reportPath)
        return (try? storage.append(record)) != nil ? record : nil
    }
}
