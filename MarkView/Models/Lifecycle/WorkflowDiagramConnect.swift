import Foundation

// MARK: - What an arrow drawn between two states means

extension WorkflowDiagram {
    /// What a lane is called for a person: the role says what the code needs, the title what the states mean (REQ-002). A waiting
    /// lane that holds several states joined by stage changes is where work is prepared (specified, shaped) before it starts.
    static func laneTitle(_ role: LifecycleRole, statuses: [WorkflowStatus], rules: [LifecycleRule]) -> String {
        switch role {
        case .notStarted:
            let waiting = Set(statuses.filter { $0.role == .notStarted }.map(\.id))
            let joined = rules.contains { $0.kind == .spec && waiting.contains($0.to) && !$0.from.isDisjoint(with: waiting) }
            return waiting.count >= 3 && joined ? "Backlog & specification" : "To do"
        case .active: return "In progress"
        case .completed: return "Done"
        case .cancelled: return "Cancelled"
        }
    }

    /// The kind of transition a person means by an arrow from `source` to `target`, from the roles of the two statuses and, between
    /// two completed ones, from their order (implemented → verified is acceptance, verified → implemented reopens).
    static func inferredKind(from source: WorkflowStatus, to target: WorkflowStatus, statuses: [WorkflowStatus]) -> TransitionKind {
        switch (source.role, target.role) {
        case (_, .cancelled): return source.role == .cancelled ? .spec : .cancellation
        case (.cancelled, _): return .reopen
        case (.completed, .completed):
            let order = statuses.map(\.id)
            return (order.firstIndex(of: target.id) ?? 0) > (order.firstIndex(of: source.id) ?? 0) ? .acceptance : .reopen
        case (.completed, _): return .reopen
        case (_, .completed): return .completion
        case (.notStarted, .active): return .start
        case (.active, .notStarted): return .rollback
        default: return .spec
        }
    }

    /// What a new arrow of `kind` asks for by default: a person may make the step, with the evidence its kind needs.
    static func defaultNeeds(for kind: TransitionKind) -> [LifecycleActorKind: [LifecycleCondition]] {
        switch kind {
        case .start: return [.human: [.startEvidence]]
        case .completion: return [.human: [.deliveryEvidence]]
        case .reopen, .rollback: return [.human: [.reason]]
        default: return [.human: []]
        }
    }

    /// Adds the arrow a person drew from `source` to `target`. A step of the same kind into the same target already has a rule: the
    /// source joins it (the arrow now starts there too); otherwise a rule is added. Returns the index of the rule that holds the
    /// arrow, or nil when it is no arrow (the same state, or a status the type does not have).
    @discardableResult
    static func connect(_ source: String, _ target: String, statuses: [WorkflowStatus], rules: inout [LifecycleRule]) -> Int? {
        guard source != target,
              let from = statuses.first(where: { $0.id == source }), let to = statuses.first(where: { $0.id == target }) else { return nil }
        let kind = inferredKind(from: from, to: to, statuses: statuses)
        if let index = rules.firstIndex(where: { $0.to == target && $0.kind == kind }) {
            rules[index].from.insert(source)
            return index
        }
        rules.append(LifecycleRule(from: [source], to: target, kind: kind, needs: defaultNeeds(for: kind)))
        return rules.count - 1
    }
}

extension TransitionKind {
    /// The name the editor shows for a kind of step.
    var editorTitle: String {
        switch self {
        case .spec: return "Stage change"
        case .start: return "Start"
        case .completion: return "Completion"
        case .acceptance: return "Acceptance"
        case .reopen: return "Reopening"
        case .rollback: return "Step back"
        case .cancellation: return "Cancellation"
        default: return rawValue
        }
    }
}
