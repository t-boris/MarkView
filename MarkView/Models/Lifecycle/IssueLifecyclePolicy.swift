
// The decision of the lifecycle: the statuses, evidence and requests it reads are in IssueLifecycle.swift. Foundation only, so it
// compiles on its own with that file.

enum LifecyclePolicy {
    // MARK: Table

    static func rules(_ kind: IssueKind, in workflow: ProjectWorkflow = .standard) -> [LifecycleRule] { workflow.lifecycle(kind).rules }

    // MARK: Deciding

    /// The one decision function. A refusal changes nothing and says what is missing (REQ-001 criterion 3).
    static func decide(_ request: TransitionRequest) -> TransitionDecision {
        let kind = request.kind
        // The statuses of the type with the transitions of the process this item follows (BUG-108).
        let lifecycle = request.workflow.lifecycle(kind, variant: request.variantID)
        let from = LifecycleVocabulary.normalize(request.from)
        let to = LifecycleVocabulary.normalize(request.to)
        let vocabulary = lifecycle.statusIDs

        guard lifecycle.isKnown(to) else {
            return .rejected(Rejection(missing: [], message: "\"\(request.to)\" is not a \(kind.rawValue) status.",
                                       hints: ["A \(kind.rawValue) status is one of: \(vocabulary.joined(separator: ", "))."]))
        }
        if let refusal = forceRefusal(request) { return .rejected(refusal) }
        if from == to { return .noChange }

        // A status outside the vocabulary (a hand-written "done" or "in-progress") is unknown state: only a person moves it.
        guard lifecycle.isKnown(from) else {
            return unlisted(request, bypassed: [.listedTransition],
                            message: "The current status \"\(request.from.isEmpty ? "(none)" : request.from)\" is not a \(kind.rawValue) status, so no rule applies.")
        }

        let candidates = lifecycle.rules.filter { $0.to == to && $0.from.contains(from) }
        guard let first = candidates.first else {
            return unlisted(request, bypassed: [.listedTransition],
                            message: "\(kind.rawValue.capitalized) status \(from) → \(to) is not a lifecycle transition.")
        }

        // Several rules never overlap in the table; take the first that lets this actor in, else report on the first.
        let rule = candidates.first { $0.needs[request.actor.kind] != nil } ?? first
        return judge(request, by: rule, step: "\(from) → \(to)")
    }

    /// Why a forced request is not honoured; nil when it is not forced or the force is allowed.
    private static func forceRefusal(_ request: TransitionRequest) -> Rejection? {
        guard request.force else { return nil }
        if request.actor.kind != .human {
            return Rejection(missing: [], message: "Only a person in the MarkView window can force a status.",
                             hints: ["An AI or an automatic workflow follows the rules; ask the person to use the override in the Lifecycle section."])
        }
        if request.trimmedReason.isEmpty {
            return Rejection(missing: [.reason], message: "A forced status needs a reason.",
                             hints: ["Write why the status is set without the evidence."])
        }
        return nil
    }

    /// The decision under the one rule of the table that applies; `step` is "from → to" for the refusal texts.
    private static func judge(_ request: TransitionRequest, by rule: LifecycleRule, step: String) -> TransitionDecision {
        guard let listed = rule.needs[request.actor.kind] else {
            return forcedOrRefused(request, rule: rule, refusal: Rejection(
                missing: [.listedTransition], message: "\(who(request.actor)) may not change \(step) by the rules.",
                hints: actorHints(request.actor.kind, rule: rule)))
        }
        let required = effectiveNeeds(listed, rule: rule, request: request)

        var met: [LifecycleCondition] = []
        var unmet: [LifecycleCondition] = []
        for condition in required {
            if isMet(condition, request) { met.append(condition) } else { unmet.append(condition) }
        }
        if unmet.isEmpty {
            return .allowed(TransitionBasis(kind: outcomeKind(rule, request), met: met))
        }
        return forcedOrRefused(request, rule: rule, met: met, refusal: Rejection(
            missing: unmet, message: "\(step) needs " + unmet.map(\.title).joined(separator: " and ") + ".",
            hints: unmetHints(unmet, request)))
    }

    /// Whether the non-forced workflow rule applying to `request` requires a reason from its actor.
    static func requiresReason(_ request: TransitionRequest) -> Bool {
        let lifecycle = request.workflow.lifecycle(request.kind, variant: request.variantID)
        let from = LifecycleVocabulary.normalize(request.from)
        let to = LifecycleVocabulary.normalize(request.to)
        guard from != to, lifecycle.isKnown(from), lifecycle.isKnown(to) else { return false }
        let candidates = lifecycle.rules.filter { $0.to == to && $0.from.contains(from) }
        guard let rule = candidates.first(where: { $0.needs[request.actor.kind] != nil }),
              let listed = rule.needs[request.actor.kind] else { return false }
        return effectiveNeeds(listed, rule: rule, request: request).contains(.reason)
    }

    /// The conditions of a transition for one actor under the item's rule variant: where the variant lets only a person accept, an
    /// acceptance by anyone else needs a person's acceptance, which they cannot give (DEC-027).
    /// A feature that needs an HTML preview needs it on every step to Ready and on every start of implementation, whatever the
    /// rule lists (feature required-html-previews-for-ui-features).
    static func effectiveNeeds(_ listed: [LifecycleCondition], rule: LifecycleRule, request: TransitionRequest) -> [LifecycleCondition] {
        var needs = listed
        if rule.kind == .acceptance, request.variant.acceptance == .humanOnly, request.actor.kind != .human,
           !needs.contains(.humanAcceptance) { needs.append(.humanAcceptance) }
        if needsPreview(rule, request), !needs.contains(.htmlPreview) { needs.append(.htmlPreview) }
        return needs
    }

    /// The status a specification ends in before implementation starts: the last not-started status of the workflow (`ready`).
    static func readyStatus(_ kind: IssueKind, in workflow: ProjectWorkflow) -> String? {
        workflow.lifecycle(kind).statuses(with: .notStarted).last?.id
    }

    private static func needsPreview(_ rule: LifecycleRule, _ request: TransitionRequest) -> Bool {
        guard request.kind == .feature, request.evidence.preview?.isRequired == true else { return false }
        switch rule.kind {
        case .start: return true
        case .spec: return rule.to == readyStatus(.feature, in: request.workflow)
        default: return false
        }
    }

    private static func forcedOrRefused(_ request: TransitionRequest, rule: LifecycleRule, met: [LifecycleCondition] = [],
                                        refusal: Rejection) -> TransitionDecision {
        if request.force {
            return .overridden(TransitionBasis(kind: rule.kind, met: met), bypassed: refusal.missing)
        }
        return .rejected(refusal)
    }

    private static func unlisted(_ request: TransitionRequest, bypassed: [LifecycleCondition], message: String) -> TransitionDecision {
        if request.force { return .overridden(TransitionBasis(kind: .unlisted, met: []), bypassed: bypassed) }
        return .rejected(Rejection(missing: bypassed, message: message,
                                   hints: request.actor.kind == .human
                                       ? ["Use the override in the Lifecycle section and write a reason."]
                                       : ["Ask the person to change it in the MarkView window."]))
    }

    private static func who(_ actor: LifecycleActor) -> String {
        switch actor.kind {
        case .human: return "A person"
        case .ai: return "An AI session"
        case .system: return "MarkView"
        }
    }

    private static func actorHints(_ kind: LifecycleActorKind, rule: LifecycleRule) -> [String] {
        switch kind {
        case .human: return ["Use the override in the Lifecycle section and write a reason."]
        case .ai: return ["Ask the person; they can accept, reopen or force this in the MarkView window."]
        case .system: return ["This step is made by a person or an AI session."]
        }
    }

    private static func unmetHints(_ unmet: [LifecycleCondition], _ request: TransitionRequest) -> [String] {
        unmet.flatMap { conditionHints($0, request) }
    }

    private static func conditionHints(_ condition: LifecycleCondition, _ request: TransitionRequest) -> [String] {
        switch condition {
        case .startEvidence: return [startHint(request)]
        case .deliveryEvidence: return [deliveryHint(request.evidence.delivery)]
        case .acceptanceEvidence: return [acceptanceHint(request.kind)]
        case .regressionEvidence: return ["File a bug report with regression_of: \(request.issue); an AI reopens only on that."]
        case .cancellationEvidence: return ["A bug is closed without a fix as a duplicate (duplicate_of) or with the validity check's evidence."]
        case .reason: return ["Write a reason."]
        case .htmlPreview: return previewHints(request.evidence.preview)
        case .humanAcceptance:
            return ["The rule variant \"\(request.variant.name)\" lets only a person accept this work; ask the person to accept it in the MarkView window."]
        case .listedTransition: return []
        }
    }

    private static func startHint(_ request: TransitionRequest) -> String {
        "Start it from MarkView (Implement with AI / Fix with AI) or attach the session with markview_attach_issue."
            + (request.variant.start == .agentOrNote ? " This rule variant also accepts a person's note that manual work has started." : "")
    }

    private static func deliveryHint(_ delivery: DeliveryVerdict) -> String {
        let detail = delivery.lines.prefix(4).joined(separator: "; ")
        return "Delivery evidence is \(delivery.label)" + (detail.isEmpty ? "." : ": \(detail).")
    }

    private static func acceptanceHint(_ kind: IssueKind) -> String {
        kind == .feature
            ? "Pass evidence (what was verified) and tick every acceptance criterion of the active requirements first."
            : "Pass evidence: what was verified."
    }

    private static func previewHints(_ preview: PreviewEvidence?) -> [String] {
        let needed = "A feature that changes the UI needs an HTML preview stored in its folder and linked from its overview; "
            + "a feature with no visible change records ui_change: no and needs none."
        return [preview?.problem, needed].compactMap { $0 }
    }

    private static func isMet(_ condition: LifecycleCondition, _ request: TransitionRequest) -> Bool {
        let evidence = request.evidence
        switch condition {
        case .startEvidence: return startEvidenceCounts(request)
        case .deliveryEvidence: return evidence.delivery.isComplete
        case .acceptanceEvidence: return acceptanceCounts(request)
        case .regressionEvidence: return evidence.regression != nil
        case .cancellationEvidence: return evidence.cancellation != nil
        case .reason: return !request.trimmedReason.isEmpty
        case .listedTransition: return true
        case .humanAcceptance: return request.actor.kind == .human
        case .htmlPreview: return evidence.preview?.problem == nil
        }
    }

    private static func startEvidenceCounts(_ request: TransitionRequest) -> Bool {
        guard let start = request.evidence.start else { return false }
        if case .note = start { return request.variant.start == .agentOrNote }
        return true
    }

    private static func acceptanceCounts(_ request: TransitionRequest) -> Bool {
        guard let acceptance = request.evidence.acceptance else { return false }
        let text = acceptance.text.trimmingCharacters(in: .whitespacesAndNewlines)
        return !text.isEmpty && (request.kind == .bug || acceptance.criteriaAllTicked)
    }

    /// A close without a fix is a cancellation, whatever the finding (duplicate, invalid, withdrawn, already fixed on main): no
    /// merge, check or release backs it, so it is never verified completion (DEC-010, DEC-013); a cancellation step made from a
    /// completed status (a feature archived after completion) is an archive and keeps the completion.
    private static func outcomeKind(_ rule: LifecycleRule, _ request: TransitionRequest) -> TransitionKind {
        if rule.kind == .cancellation || rule.kind == .archive {
            return request.workflow.isCompleted(request.kind, request.from) ? .archive : .cancellation
        }
        return rule.kind
    }

    // MARK: What the next step needs (for the context an AI gets and for the Lifecycle section)

    struct NextStep: Equatable, Sendable {
        var to: String
        var kind: TransitionKind
        /// Needs of the asking actor; nil when that actor may not make the step by the rules.
        var needs: [LifecycleCondition]?
        /// Needs not met by the evidence at hand.
        var unmet: [LifecycleCondition]
    }

    /// The item whose next steps are asked about: where it stands, who asks and what evidence is at hand.
    struct StepQuery: Sendable {
        var kind: IssueKind
        var status: String
        var actor: LifecycleActorKind
        var evidence: LifecycleEvidence
        var workflow: ProjectWorkflow = .standard
        var variantID: String?
    }

    static func nextSteps(_ query: StepQuery) -> [NextStep] {
        let from = LifecycleVocabulary.normalize(query.status)
        let probe = TransitionRequest(kind: query.kind, issue: "", from: from, to: "", actor: LifecycleActor(kind: query.actor, name: ""),
                                      evidence: query.evidence, workflow: query.workflow, variantID: query.variantID)
        return query.workflow.lifecycle(query.kind, variant: query.variantID).rules.filter { $0.from.contains(from) }.map { rule in
            guard let listed = rule.needs[query.actor] else { return NextStep(to: rule.to, kind: rule.kind, needs: nil, unmet: []) }
            let needs = effectiveNeeds(listed, rule: rule, request: probe)
            return NextStep(to: rule.to, kind: rule.kind, needs: needs, unmet: needs.filter { !isMet($0, probe) })
        }
    }
}
