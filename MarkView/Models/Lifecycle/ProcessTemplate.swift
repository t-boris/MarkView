import Foundation

// MARK: - Process templates

/// The general templates a project starts a process of its own from (BUG-108): a process is a rule variant with its own
/// transitions. A template is only a starting point: the project keeps its own copy and changes it freely, so editing the project's
/// process never touches the template, and the Settings window holds nothing but these templates.
enum ProcessTemplate: String, CaseIterable, Identifiable, Sendable {
    case quickFeature = "quick-feature"
    case standardTransitions = "standard-transitions"
    case fromScratch = "from-scratch"

    var id: String { rawValue }

    /// The id the Quick Feature intake looks for: a project that has a process with it gives its quick features that process.
    static let quickFeatureID = "quick-feature"

    var title: String {
        switch self {
        case .quickFeature: return "Quick feature"
        case .standardTransitions: return "Copy of the standard transitions"
        case .fromScratch: return "From scratch"
        }
    }

    var summary: String {
        switch self {
        case .quickFeature:
            return "A small feature without the specification stages: it goes to Ready, is implemented straight on the default branch and is accepted by a person or an AI with evidence."
        case .standardTransitions:
            return "The transitions of the type as they are now, with the delivery rules of its default process, to change one step at a time."
        case .fromScratch:
            return "Only a start and a completion, the least a process needs; every other step is added by hand."
        }
    }

    /// Quick feature is a way to work on a feature; the others suit both types.
    func applies(to kind: IssueKind) -> Bool { self != .quickFeature || kind == .feature }

    /// A new process of `kind` made from this template, on top of the statuses the project's type has now.
    func variant(kind: IssueKind, id: String, in workflow: ProjectWorkflow) -> RuleVariant {
        let definition = workflow.lifecycle(kind)
        switch self {
        case .quickFeature:
            return RuleVariant(id: id, name: title, kind: kind, start: .agentOrNote, integration: .directToMain, checks: false,
                               summary: "A small feature: no specification stages, committed straight to the default branch.",
                               rules: Self.transitions(definition, quick: true))
        case .standardTransitions:
            let base = workflow.resolvedVariant(kind, assigned: nil)
            return RuleVariant(id: id, name: "Copy of " + (base?.name ?? "standard"), kind: kind, start: base?.start ?? .agentSession,
                               integration: base?.integration ?? .directToMain, checks: base?.checks ?? false,
                               delivery: base?.delivery ?? .none, acceptance: base?.acceptance ?? .aiWithEvidence,
                               summary: "Starts as a copy of the standard transitions; change what differs.",
                               rules: definition.rules)
        case .fromScratch:
            return RuleVariant(id: id, name: "New process", kind: kind, integration: .directToMain, checks: false,
                               summary: "A process built from nothing: add the steps it needs.",
                               rules: Self.transitions(definition, quick: false))
        }
    }

    /// Transitions built from the roles of the type's statuses, so they fit a project that renamed or added statuses: a start from
    /// every not-started status, a completion that needs delivery evidence, and, for a quick feature, the rest of a short path.
    static func transitions(_ definition: IssueLifecycleDefinition, quick: Bool) -> [LifecycleRule] {
        let waiting = definition.statuses(with: .notStarted).map(\.id)
        let completed = definition.statuses(with: .completed).map(\.id)
        guard let active = definition.statuses(with: .active).first?.id, let done = completed.first, !waiting.isEmpty else { return [] }
        let everyone: [LifecycleActorKind: [LifecycleCondition]] = [.human: [.startEvidence], .ai: [.startEvidence], .system: [.startEvidence]]
        var rules: [LifecycleRule] = []
        // A quick feature skips the specification: any not-started status goes straight to the last one (Ready).
        if quick, let ready = waiting.last, waiting.count > 1 {
            rules.append(LifecycleRule(from: Set(waiting).subtracting([ready]), to: ready, kind: .spec, needs: [.human: [], .ai: [], .system: []]))
        }
        rules.append(LifecycleRule(from: Set(waiting), to: active, kind: .start, needs: everyone))
        if quick, let ready = waiting.last {
            rules.append(LifecycleRule(from: [active], to: ready, kind: .rollback, needs: [.human: [.reason], .system: []]))
        }
        rules.append(LifecycleRule(from: Set(waiting).union([active]), to: done, kind: .completion,
                                   needs: [.human: [.deliveryEvidence], .ai: [.deliveryEvidence], .system: [.deliveryEvidence]]))
        if quick {
            if completed.count > 1 {
                rules.append(LifecycleRule(from: [done], to: completed[1], kind: .acceptance, needs: [.human: [], .ai: [.acceptanceEvidence]]))
            }
            rules.append(LifecycleRule(from: Set(completed), to: active, kind: .reopen,
                                       needs: [.human: [.reason], .ai: [.regressionEvidence], .system: [.regressionEvidence]]))
            if let cancelled = definition.statuses(with: .cancelled).first?.id {
                let open = Set(definition.statusIDs).subtracting([cancelled])
                rules.append(LifecycleRule(from: open, to: cancelled, kind: .cancellation, needs: [.human: [], .ai: []]))
                if let ready = waiting.last {
                    rules.append(LifecycleRule(from: [cancelled], to: ready, kind: .reopen, needs: [.human: [.reason]]))
                }
            }
        }
        return rules
    }
}
