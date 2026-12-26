import Foundation

// The records of the lifecycle journal that are not transitions a request asked for: variant assignments, evidence notes,
// status replacements of a changed workflow and GitHub outcomes (feature-3).

/// The rule variant an item is given, what it had before and under which workflow revision.
struct VariantAssignment {
    var variant: String
    var previous: String?
    var reason: String?
    var workflowRevision: Int
}

/// What a person or an AI says happened: work started by hand, or a delivery event.
struct EvidenceNote {
    var kind: TransitionRecord.HumanEvidenceKind
    var text: String
    var event: String?
    var variant: String?
    var workflowRevision: Int?
}

/// The move out of a status the workflow no longer has.
struct StatusReplacement {
    var from: String
    var to: String
    var reason: String
    var workflowRevision: Int
    var variant: String?
}

/// How a GitHub close or reopen of one target ended.
struct GitHubWriteReport {
    var target: String
    var outcome: GitHubWriteOutcome
    var message: String
}

extension IssueTransitionService {
    // MARK: Workflow records (feature-3)

    /// Assigns a rule variant to an item (DEC-019, DEC-024). Nothing is written when the item already has that variant.
    @discardableResult
    func recordAssignment(_ kind: IssueKind, _ issue: String, reportPath: String? = nil, _ assignment: VariantAssignment,
                          actor: LifecycleActor) -> TransitionRecord? {
        lock.lock(); defer { lock.unlock() }
        let history = makeHistory(kind, issue, reportPath: reportPath, all: records())
        if history.assignedVariant == assignment.variant { return nil }
        let scope = reportPath ?? issue
        let record = TransitionRecord(phase: .assignment, command: "assign:\(kind.rawValue):\(scope):\(history.records.count)", kind: kind, issue: issue,
                                      from: assignment.previous ?? "", to: assignment.variant, actor: actor, at: now(),
                                      reason: assignment.reason?.isEmpty == true ? nil : assignment.reason,
                                      workflowRevision: assignment.workflowRevision, variant: assignment.variant,
                                      reportPath: reportPath)
        return (try? storage.append(record)) != nil ? record : nil
    }

    /// Gives every listed item that has no variant yet the one `variantFor` names for its type, reading the journal once (the adoption
    /// of a workflow assigns every existing item, DEC-024). Returns true when every item has a variant afterwards.
    @discardableResult
    func recordInitialAssignments(_ items: [(kind: IssueKind, issue: String)], variantFor: (IssueKind) -> String, actor: LifecycleActor,
                                  reason: String, workflowRevision: Int) -> Bool {
        recordInitialAssignments(items.map { (kind: $0.kind, issue: $0.issue, reportPath: nil) }, variantFor: variantFor,
                                 actor: actor, reason: reason, workflowRevision: workflowRevision)
    }

    @discardableResult
    func recordInitialAssignments(_ items: [(kind: IssueKind, issue: String, reportPath: String?)], variantFor: (IssueKind) -> String,
                                  actor: LifecycleActor, reason: String, workflowRevision: Int) -> Bool {
        lock.lock(); defer { lock.unlock() }
        let all = records()
        var complete = true
        for item in items {
            let history = makeHistory(item.kind, item.issue, reportPath: item.reportPath, all: all)
            guard history.assignedVariant == nil else { continue }
            let variant = variantFor(item.kind)
            let scope = item.reportPath ?? item.issue
            let record = TransitionRecord(phase: .assignment, command: "assign:\(item.kind.rawValue):\(scope):\(history.records.count)", kind: item.kind,
                                          issue: item.issue, from: "", to: variant, actor: actor, at: now(), reason: reason,
                                          workflowRevision: workflowRevision, variant: variant, reportPath: item.reportPath)
            if (try? storage.append(record)) == nil { complete = false }
        }
        return complete
    }

    /// A person's note that manual work has started, or that a delivery event happened (REQ-004, DEC-018).
    @discardableResult
    func recordHumanEvidence(_ kind: IssueKind, _ issue: String, reportPath: String? = nil, _ note: EvidenceNote,
                             actor: LifecycleActor) -> TransitionRecord? {
        guard actor.kind == .human else { return nil }
        return appendEvidence(kind, issue, reportPath: reportPath, note, actor: actor)
    }

    /// An AI's confirmation of a delivery event, with the text of what it verified. Whether the process lets an AI confirm is decided
    /// before this (`FeatureStore.confirmDelivery`) and again when the record is read (`IssueHistory.deliveryConfirmation`). A start
    /// note stays a person's: only the delivery kind is open to an AI.
    func recordAIDeliveryConfirmation(_ kind: IssueKind, _ issue: String, reportPath: String? = nil, _ note: EvidenceNote,
                                      actor: LifecycleActor) -> TransitionRecord? {
        guard actor.kind == .ai, note.kind == .delivery else { return nil }
        return appendEvidence(kind, issue, reportPath: reportPath, note, actor: actor)
    }

    private func appendEvidence(_ kind: IssueKind, _ issue: String, reportPath: String?, _ note: EvidenceNote,
                                actor: LifecycleActor) -> TransitionRecord? {
        let text = note.text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty else { return nil }
        lock.lock(); defer { lock.unlock() }
        let history = makeHistory(kind, issue, reportPath: reportPath, all: records())
        let scope = reportPath ?? issue
        let command = "evidence:\(note.kind.rawValue):\(kind.rawValue):\(scope):\(history.records.count)"
        let record = TransitionRecord(phase: .evidence, command: command, kind: kind, issue: issue, actor: actor, at: now(), reason: text,
                                      target: note.event, workflowRevision: note.workflowRevision, variant: note.variant,
                                      humanEvidence: note.kind, reportPath: reportPath)
        return (try? storage.append(record)) != nil ? record : nil
    }

    /// Moves an item out of a status the workflow no longer has, into the one a person chose (Q-009, DEC-021). It is a transition of
    /// its own kind: it is neither an override nor delivery evidence, and the earlier history stays as it was.
    func applyReplacement(_ kind: IssueKind, _ issue: String, reportPath: String? = nil, _ replacement: StatusReplacement,
                          actor: LifecycleActor) -> ApplyResult {
        lock.lock(); defer { lock.unlock() }
        guard actor.kind == .human else { return .failed("Only a person replaces a status.") }
        guard let current = statuses.status(kind: kind, issue: issue, reportPath: reportPath) else { return .failed("\(issue) does not exist.") }
        let from = LifecycleVocabulary.normalize(replacement.from)
        guard LifecycleVocabulary.normalize(current) == from else { return .stale(current: current) }
        let scope = reportPath ?? issue
        let command = "replace:\(kind.rawValue):\(scope):\(from):\(LifecycleVocabulary.normalize(replacement.to)):\(replacement.workflowRevision)"
        let request = TransitionRequest(command: command, kind: kind, issue: issue, from: replacement.from, to: replacement.to,
                                        actor: actor, reason: replacement.reason, reportPath: reportPath)
        if let first = makeHistory(kind, issue, reportPath: reportPath, all: records()).answered(command: request.command) { return .duplicate(first) }
        return perform(request, TransitionRuling(basis: TransitionBasis(kind: .replacement, met: [])),
                       stamp: ProcessStamp(workflowRevision: replacement.workflowRevision, variant: replacement.variant))
    }

    /// The outcome of a GitHub close or reopen for an issue (REQ-004 criterion 4).
    @discardableResult
    func recordGitHub(_ kind: IssueKind, _ issue: String, write: GitHubWriteReport,
                      actor: LifecycleActor = .system("GitHub sync")) -> TransitionRecord? {
        lock.lock(); defer { lock.unlock() }
        let record = TransitionRecord(phase: .github, command: "github:\(UUID().uuidString)", kind: kind, issue: issue, actor: actor, at: now(),
                                      message: write.message, target: write.target, githubOutcome: write.outcome)
        return (try? storage.append(record)) != nil ? record : nil
    }
}
