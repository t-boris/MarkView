import Foundation

// The shared lifecycle rules of features and bugs (issue-lifecycle-management, plan I-1): who may move an
// issue from one status to another, on what evidence, and why a request is refused. UI, project MCP and
// MarkView's own workflows all ask one function, `LifecyclePolicy.decide` (IssueLifecyclePolicy.swift, REQ-001). Foundation only
// (with FeatureVocabulary.swift, IssueListing.swift and ProjectWorkflow.swift), so it compiles without the app.
//
// The statuses, the transitions and the conditions are the project's workflow (feature-3, ProjectWorkflow.swift); a request that
// names none is judged by the standard workflow, which is the feature's idea … archived and the bug's open, fixing, fixed, closed
// of before workflows existed (DEC-013, DEC-017). Nothing here writes a file; `IssueTransitionService` does that around a decision.

enum IssueKind: String, Codable, Sendable {
    case feature, bug
}

/// Who asks (DEC-011). Only a human gesture in the MarkView UI can force a transition.
enum LifecycleActorKind: String, Codable, Sendable {
    case human, ai, system
}

struct LifecycleActor: Codable, Equatable, Sendable {
    var kind: LifecycleActorKind
    /// For display: "Boris", "claude-code", "MarkView handoff".
    var name: String
    /// The agent session label, when the caller gave one.
    var session: String?

    init(kind: LifecycleActorKind, name: String, session: String? = nil) {
        self.kind = kind
        self.name = name
        self.session = session
    }

    static func human(_ name: String = "person") -> LifecycleActor { LifecycleActor(kind: .human, name: name) }
    static func ai(_ name: String = "AI", session: String? = nil) -> LifecycleActor { LifecycleActor(kind: .ai, name: name, session: session) }
    static func system(_ name: String) -> LifecycleActor { LifecycleActor(kind: .system, name: name) }
}

/// What a transition needs before it is allowed. A person may force a transition whose conditions are not met,
/// with a reason; the history then names the bypassed conditions (REQ-004).
enum LifecycleCondition: String, Codable, CaseIterable, Sendable {
    /// The issue was handed to an agent, or an AI session attached itself to it.
    case startEvidence = "start-evidence"
    /// Every associated work unit is merged, the required checks passed and a required release was delivered (DEC-007).
    case deliveryEvidence = "delivery-evidence"
    /// AI: verification text and (features) every acceptance criterion ticked (DEC-008).
    case acceptanceEvidence = "acceptance-evidence"
    /// A linked bug report names this issue in `regression_of` (DEC-009).
    case regressionEvidence = "regression-evidence"
    /// A duplicate, an invalid report or an "already fixed" finding for a bug closed without a fix.
    case cancellationEvidence = "cancellation-evidence"
    /// A non-empty reason written by the person.
    case reason
    /// The pair of statuses is not in the lifecycle table at all.
    case listedTransition = "listed-transition"
    /// The rule variant of the item lets only a person accept (feature-3, DEC-027).
    case humanAcceptance = "human-acceptance"
    /// A feature that changes the UI: its overview links to an HTML preview stored with the feature, and the link opens
    /// (feature required-html-previews-for-ui-features). Never listed in a rule: the policy adds it to every step to Ready and
    /// every start of a feature whose preview evidence says one is required.
    case htmlPreview = "html-preview"

    var title: String {
        switch self {
        case .startEvidence: return "start evidence (the issue was handed to an agent or a session attached to it)"
        case .deliveryEvidence: return "delivery evidence (all work merged, checks passed, required release published)"
        case .acceptanceEvidence: return "acceptance evidence (verification text and every acceptance criterion ticked)"
        case .regressionEvidence: return "regression evidence (a bug report with regression_of naming this issue)"
        case .cancellationEvidence: return "cancellation evidence (duplicate, invalid or already fixed)"
        case .reason: return "a reason"
        case .listedTransition: return "a transition that exists in the lifecycle table"
        case .humanAcceptance: return "a person's acceptance (this rule variant lets only a person accept)"
        case .htmlPreview: return "a working HTML preview (a UI feature's overview links to an HTML file stored with the feature)"
        }
    }
}

extension LifecycleCondition {
    /// A short name for a person: "delivery evidence", "a reason".
    var words: String {
        switch self {
        case .startEvidence: return "start evidence"
        case .deliveryEvidence: return "delivery evidence"
        case .acceptanceEvidence: return "acceptance evidence"
        case .regressionEvidence: return "regression evidence"
        case .cancellationEvidence: return "cancellation evidence"
        case .reason: return "a reason"
        case .listedTransition: return "a listed transition"
        case .humanAcceptance: return "a person's acceptance"
        case .htmlPreview: return "a working HTML preview"
        }
    }
}

/// What kind of step a transition is. Completion and cancellation are told apart so that closing a bug
/// as a duplicate never counts as verified completion (DEC-010, DEC-013).
enum TransitionKind: String, Codable, CaseIterable, Sendable {
    case spec           // moves between the specification stages
    case start          // implementing / fixing
    case completion     // implemented / fixed on delivery evidence
    case acceptance     // verified / closed after a fix
    case cancellation   // archived before completion, a bug closed without a fix
    case archive        // archived after completion
    case reopen         // a completed issue back to unfinished work
    case rollback       // unfinished work back to an earlier stage
    case unlisted       // forced; not in the table
    case replacement    // a person replaced a status that the workflow no longer has (feature-3, DEC-021, DEC-029)
}

// MARK: - Evidence the policy reads

enum StartEvidence: Codable, Equatable, Sendable {
    /// MarkView sent the issue to an agent and the agent accepted it.
    case handoff(tool: String, at: Date)
    /// An AI session declared itself to be working on the issue through project MCP.
    case attached(session: String, at: Date)
    /// A person's note says that manual work has started (REQ-004). Counts only where the rule variant allows it.
    case note(text: String, by: String, at: Date)

    var summary: String {
        switch self {
        case .handoff(let tool, _): return "handed to \(tool)"
        case .attached(let session, _): return "session \(session) attached"
        case .note(let text, let by, _): return "note by \(by): \(text)"
        }
    }
}

/// The verdict of the delivery evidence (merge, checks, release) at the time of the request. Missing,
/// unavailable, stale or ambiguous evidence is never a pass (REQ-005).
enum DeliveryVerdict: Codable, Equatable, Sendable {
    case complete(summary: [String])
    case incomplete(missing: [String])
    case unknown(reasons: [String])

    var isComplete: Bool { if case .complete = self { return true } else { return false } }

    var lines: [String] {
        switch self {
        case .complete(let summary): return summary
        case .incomplete(let missing): return missing
        case .unknown(let reasons): return reasons
        }
    }

    var label: String {
        switch self {
        case .complete: return "complete"
        case .incomplete: return "incomplete"
        case .unknown: return "unknown"
        }
    }

    static let notCollected = DeliveryVerdict.unknown(reasons: ["Delivery evidence was not collected."])
}

struct AcceptanceEvidence: Codable, Equatable, Sendable {
    /// What was verified and how, written by the caller.
    var text: String
    /// Features: every acceptance criterion of the active requirements is ticked. Bugs have none (true).
    var criteriaAllTicked: Bool

    init(text: String, criteriaAllTicked: Bool) {
        self.text = text
        self.criteriaAllTicked = criteriaAllTicked
    }
}

enum RegressionEvidence: Codable, Equatable, Sendable {
    /// A bug report with `regression_of` naming the issue, not closed as invalid or duplicate.
    case bug(id: String)
}

enum CancellationEvidence: Codable, Equatable, Sendable {
    case duplicate(of: String)
    case invalid(String)
    /// The bug validity check found the bug already fixed on the default branch. It closes the bug, but it is a finding of a model
    /// about the code, not delivery evidence, so it is a cancellation and not verified completion.
    case alreadyFixed(String)

    /// The evidence line the history keeps.
    var line: String {
        switch self {
        case .duplicate(let id): return "duplicate of " + id
        case .invalid(let text): return "invalid: " + text
        case .alreadyFixed(let text): return "already fixed: " + text
        }
    }
}

/// What a feature's HTML preview looks like at the time of a request (`FeaturePreview.evidence`).
enum PreviewEvidence: Equatable, Sendable {
    /// No preview is needed, and why: no UI change, a UI Studio feature, or ready before the rule (DEC-003, DEC-006).
    case notRequired(String)
    /// The overview link opens a local HTML file of the feature.
    case working(link: String)
    /// A preview is required and the link is missing or does not open; the text names the problem.
    case broken(String)

    var isRequired: Bool { if case .notRequired = self { return false } else { return true } }

    /// What is wrong with a required preview; nil when nothing is.
    var problem: String? { if case .broken(let problem) = self { return problem } else { return nil } }
}

struct LifecycleEvidence: Equatable, Sendable {
    var start: StartEvidence?
    var delivery: DeliveryVerdict = .notCollected
    var acceptance: AcceptanceEvidence?
    var regression: RegressionEvidence?
    var cancellation: CancellationEvidence?
    /// A feature's HTML preview; nil for a bug and where nobody looked (then the policy asks for none).
    var preview: PreviewEvidence?

    static let none = LifecycleEvidence()

    /// The evidence lines the history keeps with an applied transition.
    func lines(for met: [LifecycleCondition]) -> [String] {
        let byCondition: [(LifecycleCondition, [String])] = [
            (.startEvidence, startLines), (.deliveryEvidence, delivery.lines.map { "delivery: " + $0 }),
            (.acceptanceEvidence, acceptanceLines), (.regressionEvidence, regressionLines),
            (.htmlPreview, previewLines), (.cancellationEvidence, cancellationLines),
        ]
        return byCondition.filter { met.contains($0.0) }.flatMap(\.1)
    }

    private var startLines: [String] { start.map { ["start: " + $0.summary] } ?? [] }
    private var acceptanceLines: [String] { acceptance.map { ["acceptance: " + $0.text] } ?? [] }
    private var cancellationLines: [String] { cancellation.map { [$0.line] } ?? [] }

    private var regressionLines: [String] {
        guard case .bug(let id)? = regression else { return [] }
        return ["regression: " + id]
    }

    private var previewLines: [String] {
        guard case .working(let link)? = preview else { return [] }
        return ["preview: " + link]
    }
}

// MARK: - Request and decision

struct TransitionRequest: Sendable {
    /// Idempotency key: a request repeated with the same key returns its first outcome (REQ-005).
    var command: String = UUID().uuidString
    var kind: IssueKind
    /// Feature slug or bug key ("BUG-012").
    var issue: String
    /// The status the requester saw. A different stored status makes the request stale.
    var from: String
    var to: String
    var actor: LifecycleActor
    var reason: String?
    /// The person's override. Honoured for a human only, and only with a reason.
    var force: Bool = false
    var evidence: LifecycleEvidence = .none
    var at: Date = Date()
    /// When the facts behind an automatic request were observed; older than the latest applied change → stale.
    var observedAt: Date?
    /// The project's workflow the request is judged by (DEC-020: always the current one) and the rule variant assigned to the item;
    /// nil means the default variant of its type.
    var workflow: ProjectWorkflow = .standard
    var variantID: String?
    /// Workspace-relative file path of a bug report, when known, so reports sharing a visible ID stay independent.
    var reportPath: String? = nil

    var trimmedReason: String { (reason ?? "").trimmingCharacters(in: .whitespacesAndNewlines) }
}

struct Rejection: Equatable, Codable, Sendable {
    var missing: [LifecycleCondition]
    var message: String
    var hints: [String]
}

struct TransitionBasis: Equatable, Sendable {
    var kind: TransitionKind
    /// Conditions that were required and met.
    var met: [LifecycleCondition]
}

enum TransitionDecision: Equatable, Sendable {
    case noChange
    case allowed(TransitionBasis)
    case overridden(TransitionBasis, bypassed: [LifecycleCondition])
    case rejected(Rejection)
}

extension ProjectWorkflow {
    /// The variant of the built-in standard workflow, which every type of work item has.
    static func standardVariant(_ kind: IssueKind) -> RuleVariant {
        guard let variant = standard.resolvedVariant(kind, assigned: nil) else {
            preconditionFailure("The built-in standard workflow has a variant for every type of work item.")
        }
        return variant
    }
}

// MARK: - Vocabulary helpers

/// The statuses of a work-item type, read from the project's workflow (the standard one when none is given).
enum LifecycleVocabulary {
    static func statuses(_ kind: IssueKind, in workflow: ProjectWorkflow = .standard) -> [String] {
        workflow.lifecycle(kind).statusIDs
    }

    /// Lower-case, hyphenated: " In Progress " → "in-progress".
    static func normalize(_ status: String) -> String { IssueStatus.normalize(status) }

    static func isKnown(_ kind: IssueKind, _ status: String, in workflow: ProjectWorkflow = .standard) -> Bool {
        workflow.lifecycle(kind).isKnown(status)
    }

    /// The role of a status; nil for a status the workflow does not have.
    static func role(_ kind: IssueKind, _ status: String, in workflow: ProjectWorkflow = .standard) -> LifecycleRole? {
        workflow.role(kind, status)
    }

    /// Implementation completed (and possibly accepted) by status alone; whether the evidence backs it is
    /// `IssueCompletion`'s question.
    static func isCompletedStatus(_ kind: IssueKind, _ status: String, in workflow: ProjectWorkflow = .standard) -> Bool {
        workflow.isCompleted(kind, status)
    }

    /// Work that is under way.
    static func isActiveStatus(_ kind: IssueKind, _ status: String, in workflow: ProjectWorkflow = .standard) -> Bool {
        workflow.isActive(kind, status)
    }
}

extension TransitionRequest {
    /// The rule variant the request is judged by: the item's assigned one, else the default of its type.
    var variant: RuleVariant {
        workflow.resolvedVariant(kind, assigned: variantID) ?? ProjectWorkflow.standardVariant(kind)
    }
}
