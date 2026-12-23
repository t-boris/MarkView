import Foundation

// MARK: - Validation

/// Something that makes a workflow unusable or unsafe to save. A problem has a plain-language message for the editor.
struct WorkflowProblem: Equatable, Sendable {
    var message: String
}

extension ProjectWorkflow {
    private static let slugPattern = "^[a-z0-9]+(-[a-z0-9]+)*$"

    private static func isSlug(_ text: String) -> Bool { text.range(of: slugPattern, options: .regularExpression) != nil }

    private static func isBlank(_ text: String) -> Bool { text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }

    func validate() -> [WorkflowProblem] {
        let messages = headerProblems()
            + [IssueKind.feature, .bug].flatMap(lifecycleProblems)
            + variantProblems()
            + [IssueKind.feature, .bug].compactMap(defaultProblem)
        return messages.map { WorkflowProblem(message: $0) }
    }

    private func headerProblems() -> [String] {
        var problems: [String] = []
        if schema != Self.currentSchema { problems.append("The workflow schema \(schema) is not supported (this app reads \(Self.currentSchema)).") }
        if Self.isBlank(name) { problems.append("The workflow needs a name.") }
        return problems
    }

    /// The statuses of one type and the transitions of its table.
    private func lifecycleProblems(_ kind: IssueKind) -> [String] {
        let label = kind.rawValue
        let definition = lifecycle(kind)
        let ids = definition.statusIDs
        if ids.isEmpty { return ["The \(label) lifecycle has no statuses."] }
        var problems = definition.statuses.flatMap { Self.statusProblems($0, label: label) }
        if Set(ids).count != ids.count { problems.append("The \(label) statuses must have different ids.") }
        for role in [LifecycleRole.notStarted, .active, .completed] where definition.statuses(with: role).isEmpty {
            problems.append("The \(label) lifecycle needs a status with the role \"\(role.title)\".")
        }
        return problems + Self.transitionProblems(definition, label: label, kind: label)
    }

    private static func statusProblems(_ status: WorkflowStatus, label: String) -> [String] {
        var problems: [String] = []
        if status.id.isEmpty || status.id != IssueStatus.normalize(status.id) || !isSlug(status.id) {
            problems.append("The \(label) status \"\(status.id)\" must be lower-case words joined by hyphens.")
        }
        if isBlank(status.title) { problems.append("The \(label) status \(status.id) needs a title.") }
        return problems
    }

    private func variantProblems() -> [String] {
        let ids = variants.map(\.id)
        let duplicated = Set(ids).count != ids.count ? ["The rule variants must have different ids."] : []
        return duplicated + variants.flatMap(problems(of:))
    }

    private func problems(of variant: RuleVariant) -> [String] {
        var problems: [String] = []
        if !Self.isSlug(variant.id) {
            problems.append("The rule variant id \"\(variant.id)\" must be lower-case words joined by hyphens.")
        }
        if Self.isBlank(variant.name) { problems.append("The rule variant \(variant.id) needs a name.") }
        if case .humanConfirmed(let event) = variant.delivery, Self.isBlank(event) {
            problems.append("The rule variant \(variant.name) needs the name of the delivery event a person confirms.")
        }
        // A process with its own transitions is judged like a type: its steps use the statuses of its type.
        if let own = variant.rules {
            var definition = lifecycle(variant.kind)
            definition.rules = own
            problems += Self.transitionProblems(definition, label: "\u{201C}\(variant.name)\u{201D} process", kind: variant.kind.rawValue)
        }
        return problems
    }

    private func defaultProblem(_ kind: IssueKind) -> String? {
        let id = defaultVariantID(kind)
        if variants(for: kind).isEmpty { return "There must be at least one \(kind.rawValue) process." }
        if variant(id)?.kind != kind {
            return "“\(id)” is unavailable as the default process for new \(kind.rawValue)s. Choose a replacement in Processes."
        }
        return nil
    }

    /// The checks of one transition table: of a type, or of a process that has its own. `label` names the table in the messages and
    /// `kind` the type whose statuses the transitions use.
    private static func transitionProblems(_ definition: IssueLifecycleDefinition, label: String, kind: String) -> [String] {
        var seen = Set<String>()
        var problems: [String] = []
        for rule in definition.rules {
            problems += statusReferenceProblems(rule, in: definition, label: label, kind: kind)
            problems += eventProblems(rule, label: label, kind: kind)
            if !seen.insert(rule.id).inserted { problems.append("The \(label) transition \(rule.id) is listed twice.") }
            problems += roleProblems(rule, in: definition, label: label)
        }
        return problems + coverageProblems(definition, label: label)
    }

    private static func statusReferenceProblems(_ rule: LifecycleRule, in definition: IssueLifecycleDefinition, label: String,
                                                kind: String) -> [String] {
        var problems: [String] = []
        if rule.from.isEmpty { problems.append("A \(label) transition to \(rule.to) has no source status.") }
        for from in rule.from where !definition.isKnown(from) {
            problems.append("A \(label) transition starts at \(from), which is not a \(kind) status.")
        }
        if !definition.isKnown(rule.to) { problems.append("A \(label) transition ends at \(rule.to), which is not a \(kind) status.") }
        if rule.from.contains(rule.to) { problems.append("A \(label) transition from \(rule.to) to itself changes nothing.") }
        return problems
    }

    private static func eventProblems(_ rule: LifecycleRule, label: String, kind: String) -> [String] {
        guard let event = rule.event else { return [] }
        var problems: [String] = []
        if !event.isKnown {
            problems.append("The \(label) transition \(rule.id) names the event \u{201C}\(event.rawValue)\u{201D}, which this app does not know (known: \(RuleEvent.known.map(\.rawValue).joined(separator: ", "))).")
        }
        if rule.needs[.system] == nil {
            problems.append("The \(label) transition \(rule.id) happens on an event but does not let MarkView make the step: give it a system entry.")
        }
        if event == .investigationFinished, kind != IssueKind.bug.rawValue {
            problems.append("The event \u{201C}\(event.rawValue)\u{201D} exists only for bugs, so the \(label) transition \(rule.id) cannot use it.")
        }
        if event == .reviewPassed, kind != IssueKind.feature.rawValue {
            problems.append("The event \u{201C}\(event.rawValue)\u{201D} exists only for features, so the \(label) transition \(rule.id) cannot use it.")
        }
        return problems
    }

    /// What the kind of a transition demands of the roles at its ends and of the evidence it asks for.
    private static func roleProblems(_ rule: LifecycleRule, in definition: IssueLifecycleDefinition, label: String) -> [String] {
        switch rule.kind {
        case .start where definition.role(of: rule.to) != .active:
            return ["The \(label) start transition to \(rule.to) must end in a status with the role \"Active\"."]
        case .completion:
            return completionProblems(rule, in: definition, label: label)
        default:
            return []
        }
    }

    private static func completionProblems(_ rule: LifecycleRule, in definition: IssueLifecycleDefinition, label: String) -> [String] {
        var problems: [String] = []
        if definition.role(of: rule.to) != .completed {
            problems.append("The \(label) completion transition to \(rule.to) must end in a status with the role \"Completed\".")
        }
        if rule.from.contains(where: { definition.role(of: $0) == .completed }) {
            problems.append("The \(label) completion transition to \(rule.to) cannot start in a completed status.")
        }
        // A role alone never confirms delivery (DEC-023): whoever may complete the work needs delivery evidence for it.
        for (actor, conditions) in rule.needs where !conditions.contains(.deliveryEvidence) {
            problems.append("The \(label) completion transition to \(rule.to) must require delivery evidence from \(actor.rawValue == "ai" ? "AI" : actor.rawValue).")
        }
        return problems
    }

    /// The steps a table cannot do without.
    private static func coverageProblems(_ definition: IssueLifecycleDefinition, label: String) -> [String] {
        var problems: [String] = []
        if !definition.rules.contains(where: { $0.kind == .start }) { problems.append("The \(label) lifecycle needs a start transition.") }
        if !definition.rules.contains(where: { $0.kind == .completion }) { problems.append("The \(label) lifecycle needs a completion transition.") }
        if !definition.rules.contains(where: { $0.kind == .completion && $0.needs[.system] != nil && !$0.from.filter { definition.role(of: $0) == .active }.isEmpty }) {
            problems.append("The \(label) completion from an active status must be open to MarkView, so finished work is recorded as soon as its evidence is complete.")
        }
        return problems
    }
}
