import Foundation

// MARK: - Status store

/// The stored status of features and bugs (Markdown front matter in the app).
protocol LifecycleStatusStore: AnyObject {
    /// The stored status ("" when the file has none); nil when the issue does not exist.
    func status(kind: IssueKind, issue: String) -> String?
    /// Writes `to` only while the stored status is still `expected`. False: it changed meanwhile (nothing written).
    /// Throws when the file could not be written.
    func compareAndSet(kind: IssueKind, issue: String, expected: String, to: String) throws -> Bool
    /// File-aware lookup for bug reports sharing a displayed ID.
    func status(kind: IssueKind, issue: String, reportPath: String?) -> String?
    /// File-aware compare-and-set for bug reports sharing a displayed ID.
    func compareAndSet(kind: IssueKind, issue: String, reportPath: String?, expected: String, to: String) throws -> Bool
    /// Whether `reportPath` is the primary file `status(kind:issue:)` resolves to (and therefore inherits legacy records
    /// written before `reportPath` existed).
    func isDefaultReport(kind: IssueKind, issue: String, reportPath: String) -> Bool
}

extension LifecycleStatusStore {
    func status(kind: IssueKind, issue: String, reportPath: String?) -> String? {
        status(kind: kind, issue: issue)
    }

    func compareAndSet(kind: IssueKind, issue: String, reportPath: String?, expected: String, to: String) throws -> Bool {
        try compareAndSet(kind: kind, issue: issue, expected: expected, to: to)
    }

    func isDefaultReport(kind: IssueKind, issue: String, reportPath: String) -> Bool { true }
}

// MARK: - History view

/// The records of one issue, folded: a transition is its begin and its closing record together.
struct IssueHistory: Equatable, Sendable {
    let kind: IssueKind
    let issue: String
    /// Workspace-relative path of the bug report when scoped to a specific file; nil for feature or key-wide views.
    let reportPath: String?
    /// Records of this issue, oldest first.
    let records: [TransitionRecord]

    init(kind: IssueKind, issue: String, all: [TransitionRecord]) {
        self.init(kind: kind, issue: issue, reportPath: nil, includeLegacy: true, all: all)
    }

    init(kind: IssueKind, issue: String, reportPath: String?, includeLegacy: Bool = true, all: [TransitionRecord]) {
        self.kind = kind
        self.issue = issue
        let normalizedPath = Self.normalizePath(reportPath)
        self.reportPath = normalizedPath
        records = all.filter { record in
            guard record.kind == kind && record.issue == issue else { return false }
            guard let normalizedPath else { return true }
            guard let recordPath = Self.normalizePath(record.reportPath) else { return includeLegacy }
            return recordPath == normalizedPath
        }
    }

    private static func normalizePath(_ path: String?) -> String? {
        guard let path else { return nil }
        let trimmed = path.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.isEmpty ? nil : trimmed
    }

    /// Records that set the status, oldest first.
    var changes: [TransitionRecord] { records.filter(\.setsStatus) }

    /// Starting an issue may follow an existing fix; only reopening starts a new delivery round.
    var deliveryRoundStart: Date? { changes.last { $0.phase != .baseline && $0.transitionKind == .reopen }?.at }

    /// The status the history says the issue has now; nil with no history.
    var expectedStatus: String? { changes.last?.to }

    var lastChange: TransitionRecord? { changes.last }

    /// Operations that wrote a begin record and never closed.
    var pending: [TransitionRecord] {
        let closed = Set(records.filter { [.applied, .recovered, .aborted].contains($0.phase) }.map(\.id))
        return records.filter { $0.phase == .begin && !closed.contains($0.id) }
    }

    var rejections: [TransitionRecord] { records.filter { $0.phase == .rejected } }

    /// External edits that no later `confirmed` record or applied change has resolved.
    var unresolvedExternal: [TransitionRecord] {
        // The journal is append-only, so its order says what came later, whatever the clock did.
        guard let index = records.lastIndex(where: { $0.phase == .external }) else { return [] }
        let later = records[(index + 1)...]
        return later.contains { $0.phase == .confirmed || $0.phase == .applied || $0.phase == .recovered } ? [] : [records[index]]
    }

    /// The transition a command id already produced. A refused or aborted request is not an answer: asked again
    /// (the evidence may have changed) it is decided again.
    func answered(command: String) -> TransitionRecord? {
        records.last { $0.command == command && [.applied, .recovered].contains($0.phase) }
    }

    var githubOutcomes: [TransitionRecord] { records.filter { $0.phase == .github } }

    // MARK: Workflow records (feature-3)

    /// The rule variant a person or the adoption assigned last; nil when none was.
    var assignedVariant: String? { records.last { $0.phase == .assignment }?.to }

    /// A person's note that manual work has started, written after the last change of status and not yet used by a start
    /// (REQ-004). The note is the start evidence only for a variant that accepts it.
    var pendingStartNote: TransitionRecord? {
        let lastChange = records.lastIndex { $0.setsStatus && $0.phase != .baseline } ?? -1
        return records[(lastChange + 1)...].last { $0.phase == .evidence && $0.humanEvidence == .start }
    }

    /// A confirmation of `event` in the current round of work: after the last reopening, or ever when it was not reopened. A person's
    /// always counts; an AI's counts only when the process says so (`confirmer`), whatever the file holds, so a record written by
    /// hand under a process that wants a person does not complete anything. MarkView's own records never confirm.
    func deliveryConfirmation(event: String, confirmer: DeliveryConfirmer = .person) -> TransitionRecord? {
        let wanted = Self.normalizeEvent(event)
        let round = records.lastIndex { ($0.phase == .applied || $0.phase == .recovered) && $0.transitionKind == .reopen } ?? -1
        return records[(round + 1)...].last {
            $0.phase == .evidence && $0.humanEvidence == .delivery
                && Self.normalizeEvent($0.target ?? "") == wanted
                && ($0.actor.kind == .human || ($0.actor.kind == .ai && confirmer == .personOrAI))
        }
    }

    static func normalizeEvent(_ event: String) -> String {
        event.split(whereSeparator: { $0.isWhitespace }).joined(separator: " ").lowercased()
    }
}

// MARK: - The service

enum ApplyResult: Equatable, Sendable {
    /// The status changed and the transition is on record.
    case applied(TransitionRecord)
    /// Already in that status; nothing was written.
    case unchanged
    /// The command id was answered before; its first outcome is returned and nothing was written.
    case duplicate(TransitionRecord)
    case rejected(Rejection)
    /// The stored status is no longer what the requester saw, or the observation is older than the current state.
    case stale(current: String)
    /// Nothing was changed (the journal or the status could not be written).
    case failed(String)
    /// The status was written but its record was not; `recoverPending` closes the operation. Not a confirmed success.
    case unrecorded(operation: UUID, message: String)

    var isApplied: Bool { if case .applied = self { return true } else { return false } }

    /// The issue has the requested status now: the change was made, was already there, was made by an earlier answer to the same
    /// command, or was written and only its record is missing (the next start closes it). A caller that undoes work when a
    /// change fails must not do that for any of these.
    var reachedStatus: Bool {
        switch self {
        case .applied, .unchanged, .duplicate, .unrecorded: return true
        case .rejected, .stale, .failed: return false
        }
    }

    /// A line for a person or an AI.
    var explanation: String {
        switch self {
        case .applied(let record): return "\(record.issue) is now \(record.to)."
        case .unchanged: return "No change: the status is already as requested."
        case .duplicate(let record): return "This request was already handled (\(record.phase.rawValue) \(record.from) → \(record.to))."
        case .rejected(let rejection): return ([rejection.message] + rejection.hints).joined(separator: " ")
        case .stale(let current): return "The status is now \"\(current)\", not what the request was based on. Read it again and decide again."
        case .failed(let message): return "Nothing was changed: \(message)"
        case .unrecorded(_, let message): return "The status was written but the history could not record it (\(message)); it is finished at the next start."
        }
    }
}
