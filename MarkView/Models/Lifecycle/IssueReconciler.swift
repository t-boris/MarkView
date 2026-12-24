import Foundation

// Reconciles the stored status of one feature or bug with its transition history and the delivery evidence at hand
// (issue-lifecycle-management, REQ-005, DEC-009, DEC-015): what MarkView should record or ask next, and what a person
// should look at. Pure: it reads a snapshot and returns values; `IssueTransitionService` does the writing. Foundation
// only (with IssueCompletion.swift), so tools/tests/issue-lifecycle-tests.sh compiles it on its own.

/// A snapshot of one issue for the reconciler.
struct ReconcileInput: Equatable, Sendable {
    var kind: IssueKind
    /// Feature slug or bug key.
    var issue: String
    /// The status as the file says it now.
    var storedStatus: String
    var history: IssueHistory
    /// Delivery evidence collected now; nil when it was not collected. Unavailable or incomplete evidence never confirms.
    var delivery: DeliveryVerdict?
    /// A bug report with `regression_of` naming this issue, not closed as invalid or duplicate (DEC-009).
    var regressionBug: String?
    var workflow: ProjectWorkflow = .standard
}

/// One step the caller carries out through the transition service, in order.
enum ReconcileAction: Equatable, Sendable {
    /// First sight of the issue: record the status as the history's start (`recordBaseline`).
    case baseline(status: String)
    /// The stored status is not the one the history ends with: record the edit as unverified (`recordExternalEdit`).
    case externalEdit(from: String, to: String)
    /// Delivery evidence confirms a completed status that an override or an outside edit set (`recordConfirmation`).
    case confirm(status: String, evidence: [String])
    /// A regression bug names the completed issue: reopen it with regression evidence through the transition rules.
    case reopen(bug: String, from: String)
    /// An operation began and never closed: `recoverPending` first; nothing else is decided on a half-written state.
    case recoverPending
}

enum IssueReconciler {
    /// The completed status that work under way can reach on its own, when the delivery evidence is complete: a feature being
    /// implemented becomes implemented, a bug being fixed becomes fixed (REQ-002 criterion 2, DEC-007). Nothing else completes
    /// by itself: a start needs a hand-off, verified and closed need acceptance, and an issue that was never started has no work.
    static func completionTarget(kind: IssueKind, status: String, workflow: ProjectWorkflow = .standard, variantID: String? = nil) -> String? {
        workflow.lifecycle(kind, variant: variantID).completionTarget(from: status)
    }

    /// What to do about the issue now. Only `recoverPending` is returned while an operation is pending, only `baseline`
    /// while the issue has no history; the caller runs the pass again afterwards.
    static func actions(_ input: ReconcileInput) -> [ReconcileAction] {
        let history = input.history
        if !history.pending.isEmpty { return [.recoverPending] }
        let stored = LifecycleVocabulary.normalize(input.storedStatus)
        guard let expected = history.expectedStatus.map(LifecycleVocabulary.normalize) else { return [.baseline(status: stored)] }

        var out: [ReconcileAction] = []
        if stored != expected { out.append(.externalEdit(from: expected, to: stored)) }

        // What the issue is once the edit is on record, without today's delivery evidence.
        let subject = completionSubject(input, status: stored)
        let projected = IssueCompletion.analysis(subject, deliveryNow: nil, adoptExternalEdit: true).state

        // A confirmed regression (DEC-009) reopens a completed issue, once per regression bug. A completion that was
        // never a completion (cancelled) is not reopened, and confirming a completion that is reopened now is pointless.
        if let bug = input.regressionBug, LifecycleVocabulary.isCompletedStatus(input.kind, stored, in: input.workflow), !isCancelled(projected),
           !alreadyReopened(for: bug, in: history) {
            out.append(.reopen(bug: bug, from: stored))
            return out
        }

        // Evidence confirms an unproven completion only when it is complete: incomplete or unavailable evidence never does.
        if let delivery = input.delivery, delivery.isComplete, IssueCompletion.isCompletedOrArchived(input.kind, stored, in: input.workflow) {
            switch projected {
            case .overridden, .unverifiedEdit:
                out.append(.confirm(status: stored, evidence: IssueCompletion.deliveryLines(delivery)))
            default:
                break
            }
        }
        return out
    }

    /// What a person should look at. Nothing here changes a status: a failing check shows as a candidate and reopens
    /// nothing (Q-008, DEC-009), an outside edit stays listed until it is confirmed, accepted or restored (DEC-015).
    static func discrepancies(_ input: ReconcileInput) -> [Discrepancy] {
        let history = input.history
        if !history.pending.isEmpty { return [pendingDiscrepancy(input)] }
        // Never recorded: a baseline is taken first, there is nothing to compare yet.
        guard let expected = history.expectedStatus.map(LifecycleVocabulary.normalize) else { return [] }

        let stored = LifecycleVocabulary.normalize(input.storedStatus)
        let subject = completionSubject(input, status: stored)
        let projected = IssueCompletion.analysis(subject, deliveryNow: nil, adoptExternalEdit: true)
        let now = IssueCompletion.analysis(subject, deliveryNow: input.delivery, adoptExternalEdit: true)
        let confirmedNow = IssueCompletion.isVerified(now.state) && !IssueCompletion.isVerified(projected.state)

        var out: [Discrepancy] = []
        let edit = unresolvedEdit(input, stored: stored, expected: expected, confirmedNow: confirmedNow)
        if let edit { out.append(edit) }

        // A status outside the vocabulary has no rule to apply.
        if !stored.isEmpty, !LifecycleVocabulary.isKnown(input.kind, stored, in: input.workflow), edit == nil {
            out.append(Discrepancy(kind: .unverifiedEdit, message: "\(input.issue) has the status \"\(stored)\", which is not a \(input.kind.rawValue) status. No lifecycle rule applies to it; only a person can move it."))
        }

        // A completed status nothing backs.
        if let unbacked = unbackedCompletion(input, stored: stored, analyses: (now.state, projected.note), editListed: edit != nil) {
            out.append(unbacked)
        }

        // A verified completion whose evidence no longer holds: shown, never acted on.
        if IssueCompletion.isVerified(projected.state), let candidate = regressionCandidate(input, stored: stored) {
            out.append(candidate)
        }
        return out
    }

    private static func pendingDiscrepancy(_ input: ReconcileInput) -> Discrepancy {
        let pending = input.history.pending
        let listed = pending.map { "\($0.from) → \($0.to)" }.joined(separator: ", ")
        return Discrepancy(kind: .pendingOperation,
                           message: "\(input.issue) has \(pending.count) interrupted operation(s) (\(listed)). They are checked against the current status before anything is retried.")
    }

    /// An edit outside MarkView that nothing has resolved.
    private static func unresolvedEdit(_ input: ReconcileInput, stored: String, expected: String, confirmedNow: Bool) -> Discrepancy? {
        let unresolved = input.history.unresolvedExternal
        guard stored != expected || !unresolved.isEmpty, !confirmedNow else { return nil }
        let from = stored != expected ? expected : unresolved.first.map { LifecycleVocabulary.normalize($0.from) } ?? expected
        return Discrepancy(kind: .unverifiedEdit, message: "The status of \(input.issue) was changed outside MarkView from \(shown(from)) to \(shown(stored)). The lifecycle conditions were not checked, so the change is no proof. Confirm it with delivery evidence, restore the previous status, or accept it as an override with a reason.")
    }

    private static func unbackedCompletion(_ input: ReconcileInput, stored: String, analyses: (now: IssueCompletionState, note: String),
                                           editListed: Bool) -> Discrepancy? {
        let claim: String
        switch analyses.now {
        case .overridden: claim = "\(input.issue) is \(stored), but \(analyses.note)"
        case .unverifiedEdit where !editListed: claim = "\(input.issue) is \(stored) without delivery evidence: \(analyses.note)"
        default: return nil
        }
        return Discrepancy(kind: .completedWithoutEvidence, message: "\(claim). Delivery evidence: \(summary(input.delivery)).")
    }

    private static func regressionCandidate(_ input: ReconcileInput, stored: String) -> Discrepancy? {
        let message: String
        switch input.delivery {
        case .incomplete(let missing):
            message = "\(input.issue) is \(stored), but its delivery evidence no longer holds: \(joined(missing)). A failing check alone does not reopen it; a regression bug or a person does."
        case .unknown(let reasons):
            message = "\(input.issue) is \(stored), but its delivery evidence cannot be checked now: \(joined(reasons)). Nothing was changed."
        case .complete, nil:
            return nil
        }
        return Discrepancy(kind: .regressionCandidate, message: message)
    }

    // MARK: Helpers

    private static func completionSubject(_ input: ReconcileInput, status: String) -> IssueCompletion.Subject {
        IssueCompletion.Subject(kind: input.kind, status: status, history: input.history, workflow: input.workflow)
    }

    private static func isCancelled(_ state: IssueCompletionState) -> Bool {
        if case .cancelled = state { return true } else { return false }
    }

    /// A reopen made on this regression bug's evidence is already on record ("regression: BUG-123").
    private static func alreadyReopened(for bug: String, in history: IssueHistory) -> Bool {
        let line = "regression: \(bug)".lowercased()
        return history.records.contains { record in
            (record.phase == .applied || record.phase == .recovered) && record.transitionKind == .reopen
                && record.evidence.contains { $0.lowercased() == line }
        }
    }

    private static func shown(_ status: String) -> String { status.isEmpty ? "(none)" : status }

    private static func joined(_ lines: [String]) -> String {
        lines.isEmpty ? "no detail" : lines.joined(separator: "; ")
    }

    private static func summary(_ delivery: DeliveryVerdict?) -> String {
        guard let delivery else { return "not collected" }
        let detail = delivery.lines.isEmpty ? "" : ": \(delivery.lines.joined(separator: "; "))"
        return "\(delivery.label)\(detail)"
    }
}
