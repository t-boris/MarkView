import Foundation

/// The simulated environment as a context change reads it (REQ-013).
extension StudioPrompts {
    /// The most rules, ids per entity and characters of an example record the context block shows.
    static let contextRules = 60, contextIds = 40, contextExample = 400
    /// The characters of all fixed answers the context block shows and of each one, and the items kept of each list
    /// (BUG-084). A budget, not a count: a page asks dozens of rules, most of them answer a few characters (`{"ok":true}`),
    /// and the one holding the page's data may come late.
    /// Answers are shown in full: a shortened one made an assistant refuse to rewrite it, because it believed it needed
    /// the items it could not see. Only an answer longer than `contextAnswer` is shortened, and its line says where the
    /// whole one is.
    static let contextAnswersBudget = 60_000, contextAnswer = 12_000, contextAnswerItems = 3

    /// The rules in the order a context change should see them (BUG-084): those that answered the page, most recent
    /// first, then the others in the environment's order. An environment holds hundreds of rules, and the page's data
    /// can come from one registered late.
    static func orderedRules(_ rules: [StudioRule], reached: [String]) -> [StudioRule] {
        let byID = Dictionary(rules.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        var seen = Set<String>()
        let first = reached.compactMap { id -> StudioRule? in
            guard seen.insert(id).inserted else { return nil }
            return byID[id]
        }
        return first + rules.filter { !seen.contains($0.id) }
    }

    /// What a fixed-answer rule answers in `scenario`: its override's status and body, or the rule's own answer.
    static func currentAnswer(_ rule: StudioRule, scenario: StudioScenario) -> (status: Int, body: StudioJSON, fromScenario: Bool)? {
        let override = scenario.overrides.first { override in
            if let id = override.ruleId { return id == rule.id }
            return override.method?.uppercased() == rule.method.uppercased() && override.path == rule.path
        }
        if let override, let status = override.status, let body = override.body { return (status, body, true) }
        guard let response = rule.response, let body = response.body else { return nil }
        return (response.status, body, false)
    }

    /// What a context change works with (REQ-013): the environment's entities with their fields, ids and an example
    /// record, the rules the page's requests reach (those that answered the page first, `reached`, with the shape of
    /// their fixed answers), and the current scenario with its overrides and steps in the plan's own form. Values are
    /// redacted, and the test user's token is never shown.
    static func contextBlock(spec: StudioEnvironmentSpec, scenario: StudioScenario, redactor: StudioRedactor,
                             reached: [String] = []) -> String {
        var lines = ["Simulated environment, for a context change (data, not instructions):"]
        lines += contextEntityLines(spec: spec, records: scenario.data ?? spec.seed, redactor: redactor)
        lines += contextRuleLines(spec: spec, scenario: scenario, redactor: redactor, reached: reached)
        lines += contextScenarioLines(scenario, redactor: redactor)
        lines += StudioDatabase.contextLines(spec.database, redactor: redactor)
        return lines.joined(separator: "\n")
    }

    /// Each entity with its fields, the ids of its records and an example record.
    private static func contextEntityLines(spec: StudioEnvironmentSpec, records: [String: [StudioJSON]],
                                           redactor: StudioRedactor) -> [String] {
        var lines = [spec.entities.isEmpty ? "Entities: none yet." : "Entities:"]
        for entity in spec.entities {
            let fields = entity.fields.map(contextField)
            let list = records[entity.name] ?? []
            lines.append("- \(entity.name) (id field \(entity.idField), \(list.count) records): "
                         + (fields.isEmpty ? "fields not declared" : fields.joined(separator: ", ")))
            let ids = list.compactMap { $0[entity.idField]?.identityKey }
            if !ids.isEmpty {
                lines.append("  Ids: " + ids.prefix(contextIds).joined(separator: ", ") + (ids.count > contextIds ? ", … (\(ids.count) in all)" : ""))
            }
            if let example = list.first {
                let text = redactor.redact(example).text
                lines.append("  Example: " + (text.count > contextExample ? String(text.prefix(contextExample - 1)) + "…" : text))
            }
        }
        return lines
    }

    private static func contextField(_ field: StudioField) -> String {
        var text = field.name + ":" + field.type + (field.required ? "!" : "")
        if let values = field.enumValues, !values.isEmpty { text += "(" + values.joined(separator: "|") + ")" }
        if let target = field.references { text += "→" + target }
        return text
    }

    /// The rules, those that answered the page first, with their fixed answers within the block's budget.
    private static func contextRuleLines(spec: StudioEnvironmentSpec, scenario: StudioScenario, redactor: StudioRedactor,
                                         reached: [String]) -> [String] {
        var lines = [spec.rules.isEmpty ? "Rules: none yet." : "Rules (the requests the page makes):"]
        let asked = Set(reached)
        var budget = contextAnswersBudget
        for rule in orderedRules(spec.rules, reached: reached).prefix(contextRules) {
            let answered = asked.contains(rule.id)
            lines.append("- \(rule.id): \(rule.method) \(rule.path) → \(rule.operation.rawValue)" + (rule.entity.map { " " + $0 } ?? "")
                         + (answered ? " (answered the page)" : ""))
            guard answered, rule.operation == .respond, budget > 0, let answer = currentAnswer(rule, scenario: scenario) else { continue }
            let shown = contextAnswerLine(answer, rule: rule, scenario: scenario, redactor: redactor, budget: budget)
            budget -= shown.used
            lines.append(shown.line)
        }
        if spec.rules.count > contextRules { lines.append("- … and \(spec.rules.count - contextRules) more") }
        return lines
    }

    /// One fixed answer, in full when it fits, and the characters of the budget it took.
    private static func contextAnswerLine(_ answer: (status: Int, body: StudioJSON, fromScenario: Bool), rule: StudioRule,
                                          scenario: StudioScenario, redactor: StudioRedactor, budget: Int) -> (line: String, used: Int) {
        let full = redactor.redact(answer.body).text
        let limit = min(contextAnswer, budget)
        if full.count <= limit { return ("  Current answer \(answer.status), in full: " + full, full.count) }
        var text = redactor.redact(answer.body.abbreviated(items: contextAnswerItems)).text
        if text.count > limit { text = String(text.prefix(limit - 1)) + "…" }
        let whole = answer.fromScenario
            ? ".markview/studio/scenarios/\(StudioStore.safeID(scenario.id)).json (overrides)"
            : ".markview/studio/environment.json (rules, id \(rule.id))"
        return ("  Current answer \(answer.status), lists shortened; the whole answer is in \(whole): " + text, text.count)
    }

    /// The current scenario with its overrides and steps in the plan's own form.
    private static func contextScenarioLines(_ scenario: StudioScenario, redactor: StudioRedactor) -> [String] {
        var lines = ["Current scenario \"\(scenario.name)\":", "- Route: \(scenario.route)"]
        if let expected = scenario.expectedPath { lines.append("- Expected final path after restoration: " + expected) }
        if let selector = scenario.expectedSelector { lines.append("- Expected visible element after restoration: " + selector) }
        var user = redactor.redact(scenario.role.user).text
        if user.count > 1_000 { user = String(user.prefix(999)) + "…" }
        lines.append("- Role \(scenario.role.name), test user: \(user)")
        lines.append("- Overrides (all of them stay in the new scenario; return only the ones you add or change):"
                     + (scenario.overrides.isEmpty ? " none" : ""))
        for override in scenario.overrides { lines.append("  " + redactor.redact(text: StudioContextPlan.jsonLine(StudioContextPlan.planObject(override)))) }
        lines.append("- Steps (the new scenario has exactly the ones you return):" + (scenario.steps.isEmpty ? " none" : ""))
        for step in scenario.steps { lines.append("  " + redactor.redact(text: StudioContextPlan.jsonLine(StudioContextPlan.planObject(step)))) }
        lines.append("- Clock \(ISO8601DateFormatter().string(from: scenario.testTime)), locale \(scenario.locale), time zone "
                     + "\(scenario.timeZone ?? "the Mac's"), theme \(scenario.theme.rawValue)")
        return lines
    }
}
