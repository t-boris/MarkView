import Foundation

/// A context change proposed by the UI Studio assistant (REQ-013, DEC-009): what the view shows — the simulated records,
/// the test user, per-rule overrides (error, empty, loading, latency), the route, restoration steps that open a dialog or
/// fill a form, the clock, locale, time zone and theme — never the source code. It is read from the edit plan's `context`
/// object, where records, the user and bodies arrive as JSON text so that the schema stays strict for every assistant;
/// `StudioContextValidator` checks it against the environment before a new scenario is derived from the current one.
struct StudioContextPlan: Equatable {
    var name = ""
    var description = ""
    /// The in-app path to load; empty keeps the current route.
    var route = ""
    /// The path the restoration must reach, when the request names a page behind interactions.
    var expectedPath = ""
    /// A visible element of the destination, when the page's markup provides one.
    var expectedSelector = ""
    /// Records by entity that replace those entities' baseline records; nil keeps every record.
    var data: [String: [StudioJSON]]? = nil
    /// Records by entity added to those entities' records ("add test packages to every category"); nil adds none.
    var addedData: [String: [StudioJSON]]? = nil
    /// The role's test user; nil keeps it.
    var user: StudioJSON? = nil
    /// The overrides the plan adds or changes. Those of the current scenario that it does not name stay in the new one, so a
    /// long body (a whole option chain) survives every later change without the assistant copying it (BUG-087).
    var overrides: [StudioOverride] = []
    /// Rules, by id, whose current override the new scenario no longer has; only when the request asks for it.
    var dropOverrides: [String] = []
    /// The new scenario's restoration steps, all of them, in order.
    var steps: [StudioStep] = []
    var testTime: Date? = nil
    /// Empty keeps the current one (also `timeZone`).
    var locale = ""
    var timeZone = ""
    var theme: StudioScenario.Theme? = nil
    /// What the assistant could not do; reported in the turn, never faked.
    var unsupported: [String] = []
    /// What could not be read from the answer: JSON text that is not JSON, an unknown step action, a date that is not ISO 8601.
    var parseProblems: [String] = []
}

extension StudioContextPlan {
    /// The baseline records the plan leaves: `current` with the replaced entities' records, then the added records.
    func baseline(from current: [String: [StudioJSON]]) -> [String: [StudioJSON]] {
        var next = current
        for (name, list) in data ?? [:] { next[name] = list }
        for (name, list) in addedData ?? [:] { next[name, default: []] += list }
        return next
    }

    /// Whether the plan replaces or adds records.
    var changesRecords: Bool { !(data ?? [:]).isEmpty || !(addedData ?? [:]).isEmpty }

    /// The entities whose records the plan replaces or adds to.
    var recordEntities: Set<String> { Set((data ?? [:]).keys).union((addedData ?? [:]).keys) }

    /// The id of the rule an override changes: its `ruleId`, else the rule that serves its method and path.
    static func ruleKey(_ override: StudioOverride, spec: StudioEnvironmentSpec) -> String {
        if let id = override.ruleId { return id }
        if let method = override.method, let path = override.path,
           let rule = spec.rules.first(where: { $0.method.uppercased() == method.uppercased() && $0.path == path }) { return rule.id }
        return (override.method ?? "") + " " + (override.path ?? "")
    }

    /// The overrides of the new scenario: the current ones that stay (not replaced by an override of the same rule, not
    /// dropped), then the plan's own.
    func overrides(keeping current: [StudioOverride], spec: StudioEnvironmentSpec) -> [StudioOverride] {
        let replaced = Set(overrides.map { Self.ruleKey($0, spec: spec) }), dropped = Set(dropOverrides)
        let stay = current.filter {
            let key = Self.ruleKey($0, spec: spec)
            return !replaced.contains(key) && !dropped.contains(key)
        }
        return stay + overrides
    }

    /// An override in the plan's own form, for the prompt.
    static func planObject(_ override: StudioOverride) -> [String: Any] {
        ["ruleId": override.ruleId ?? "", "method": override.method ?? "", "path": override.path ?? "", "status": override.status ?? 0,
         "body": override.body?.text ?? "", "empty": override.empty ?? false, "hang": override.hang ?? false, "delayMs": override.delayMs ?? 0]
    }

    /// A restoration step in the plan's own form, for the prompt.
    static func planObject(_ step: StudioStep) -> [String: Any] {
        ["action": step.action.rawValue, "selector": step.selector ?? "", "text": step.text ?? "", "ms": step.ms ?? 0]
    }

    static func jsonLine(_ object: [String: Any]) -> String {
        guard let data = try? JSONSerialization.data(withJSONObject: object, options: [.sortedKeys, .withoutEscapingSlashes]) else { return "{}" }
        return String(decoding: data, as: UTF8.self)
    }
}

extension String {
    /// nil for an empty text, so that "not given" is one value.
    var nonEmpty: String? { isEmpty ? nil : self }
}

/// The checks of a context plan against the environment and the scenario it is derived from (REQ-013): records of the
/// environment's entities that pass its field checks (types, enumerations, references), overrides of rules that exist, and
/// steps that can be replayed. A plan with any problem is not applied at all, never half of it.
enum StudioContextValidator {
    static let maxSteps = 40, maxOverrides = 60, maxDelayMs = 60_000, maxWaitMs = 10_000, maxText = 2_000, maxUser = 20_000

    /// Everything wrong with `plan`; empty when it may be applied.
    static func problems(_ plan: StudioContextPlan, current: StudioScenario, spec: StudioEnvironmentSpec) -> [String] {
        var problems = plan.parseProblems
        if plan.changesRecords { problems += recordProblems(plan, current: current, spec: spec) }
        if let user = plan.user, user.text.count > maxUser { problems.append("The test user is too large (\(user.text.count) characters).") }
        problems += overrideProblems(plan.overrides, spec: spec)
        problems += stepProblems(plan.steps)
        if !plan.route.isEmpty, !isPath(plan.route) {
            problems.append("The route \"\(plan.route)\" is not an in-app path such as /bookings.")
        }
        if !plan.expectedPath.isEmpty, !isPath(plan.expectedPath) {
            problems.append("The expected path \"\(plan.expectedPath)\" is not an in-app path such as /bookings.")
        }
        if plan.expectedSelector.count > 500 || plan.expectedSelector.contains(where: \.isNewline) {
            problems.append("The expected element must be a CSS selector of at most 500 characters on one line.")
        }
        if !plan.locale.isEmpty, plan.locale.range(of: #"^[A-Za-z]{2,3}([-_][A-Za-z0-9]{2,8})*$"#, options: .regularExpression) == nil {
            problems.append("The locale \"\(plan.locale)\" is not a language tag such as de-DE.")
        }
        if !plan.timeZone.isEmpty, TimeZone(identifier: plan.timeZone) == nil {
            problems.append("The time zone \"\(plan.timeZone)\" is not a time zone identifier such as Europe/Berlin.")
        }
        return problems
    }

    /// Records must be of the environment's entities and pass its checks against the baseline they will form, with every id
    /// used once (added records next to the kept ones too); records the plan keeps must not be left pointing at replaced
    /// records that are gone.
    static func recordProblems(_ plan: StudioContextPlan, current: StudioScenario, spec: StudioEnvironmentSpec) -> [String] {
        var problems: [String] = []
        let baseline = current.data ?? spec.seed
        let next = plan.baseline(from: baseline)
        let count = next.values.reduce(0) { $0 + $1.count }
        if count > StudioValidator.maxRecords { problems.append("Too many records (\(count) > \(StudioValidator.maxRecords)).") }
        let known = spec.entities.map(\.name).sorted()
        for name in plan.recordEntities.sorted() {
            guard let entity = spec.entity(name) else {
                problems.append("Records for the unknown entity \(name); the environment's entities are "
                                + (known.isEmpty ? "none" : known.joined(separator: ", ")) + ".")
                continue
            }
            // Only the records the plan brings are checked; kept records of the entity were valid before.
            let brought = (plan.data?[name] ?? []) + (plan.addedData?[name] ?? [])
            for record in brought { problems += StudioValidator.problems(record: record, entity: entity, state: next, spec: spec) }
            problems += repeatedIDProblems(next[name] ?? [], entity: entity)
        }
        return problems + brokenReferenceProblems(replaced: Set((plan.data ?? [:]).keys), baseline: baseline, next: next, spec: spec)
    }

    private static func repeatedIDProblems(_ records: [StudioJSON], entity: StudioEntity) -> [String] {
        var problems: [String] = []
        var ids = Set<String>()
        for record in records {
            if let key = record[entity.idField]?.identityKey, !ids.insert(key).inserted { problems.append("\(entity.name): id \(key) is used twice") }
        }
        return problems
    }

    /// Problems that kept records did not have before and have now, because records they point at were replaced.
    private static func brokenReferenceProblems(replaced: Set<String>, baseline: [String: [StudioJSON]], next: [String: [StudioJSON]],
                                                spec: StudioEnvironmentSpec) -> [String] {
        var problems: [String] = []
        for entity in spec.entities where !replaced.contains(entity.name)
            && entity.fields.contains(where: { $0.references.map(replaced.contains) ?? false }) {
            let before = Set((baseline[entity.name] ?? []).flatMap { StudioValidator.problems(record: $0, entity: entity, state: baseline, spec: spec) })
            for record in next[entity.name] ?? [] {
                problems += StudioValidator.problems(record: record, entity: entity, state: next, spec: spec).filter { !before.contains($0) }
            }
        }
        return problems
    }

    /// The requests the overrides name by method and path although no rule serves them, once each. A scenario may legitimately name a
    /// request the page never made (it failed before it asked); the session prepares the rule for it instead of refusing the scenario.
    static func unservedRequests(_ overrides: [StudioOverride], spec: StudioEnvironmentSpec) -> [(method: String, path: String)] {
        var seen = Set<String>()
        var result: [(method: String, path: String)] = []
        for override in overrides where override.ruleId == nil {
            guard let method = override.method, let path = override.path, !method.isEmpty, !path.isEmpty else { continue }
            let served = spec.rules.contains { $0.method.uppercased() == method.uppercased() && $0.path == path }
            if !served, seen.insert("\(method.uppercased()) \(path)").inserted { result.append((method.uppercased(), path)) }
        }
        return result
    }

    /// An override names a rule that exists, once, and changes its answer.
    static func overrideProblems(_ overrides: [StudioOverride], spec: StudioEnvironmentSpec) -> [String] {
        var problems: [String] = []
        if overrides.count > maxOverrides { problems.append("Too many overrides (\(overrides.count) > \(maxOverrides)).") }
        let ruleList = spec.rules.prefix(20).map(\.id).joined(separator: ", ") + (spec.rules.count > 20 ? ", …" : "")
        var seen = Set<String>()
        for (index, override) in overrides.enumerated() {
            let label = "Override \(index + 1)"
            let named = namedRule(override, spec: spec, label: label, ruleList: ruleList.isEmpty ? "none" : ruleList)
            if let problem = named.problem { problems.append(problem) }
            if let rule = named.rule, !seen.insert(rule.id).inserted { problems.append("\(label): the rule \(rule.id) has two overrides.") }
            problems += answerProblems(override, rule: named.rule, label: label)
        }
        return problems
    }

    /// The rule an override names, by its id or by method and path, or why it names none.
    private static func namedRule(_ override: StudioOverride, spec: StudioEnvironmentSpec, label: String,
                                  ruleList: String) -> (rule: StudioRule?, problem: String?) {
        if let id = override.ruleId {
            let rule = spec.rules.first { $0.id == id }
            return (rule, rule == nil ? "\(label) names the rule \(id), which does not exist (rules: \(ruleList))." : nil)
        }
        if let method = override.method, let path = override.path {
            let rule = spec.rules.first { $0.method.uppercased() == method.uppercased() && $0.path == path }
            return (rule, rule == nil ? "\(label) names \(method) \(path), which no rule serves (rules: \(ruleList))." : nil)
        }
        return (nil, "\(label) names no rule: give its ruleId, or its method and path.")
    }

    /// What an override answers with: a real status, a body of the rule's shape, a bounded delay, and at least one change.
    private static func answerProblems(_ override: StudioOverride, rule: StudioRule?, label: String) -> [String] {
        var problems: [String] = []
        if let status = override.status, !(100...599).contains(status) { problems.append("\(label): \(status) is not an HTTP status.") }
        if let body = override.body { problems += bodyProblems(body, status: override.status, rule: rule, label: label) }
        if let delay = override.delayMs, !(0...maxDelayMs).contains(delay) {
            problems.append("\(label): delayMs must be between 0 and \(maxDelayMs).")
        }
        if changesNothing(override) { problems.append("\(label) changes nothing: give a status, empty, hang or delayMs.") }
        return problems
    }

    private static func changesNothing(_ override: StudioOverride) -> Bool {
        override.status == nil && override.body == nil && override.empty != true && override.hang != true && (override.delayMs ?? 0) == 0
    }

    private static func bodyProblems(_ body: StudioJSON, status: Int?, rule: StudioRule?, label: String) -> [String] {
        var problems: [String] = []
        if status == nil { problems.append("\(label): a body needs a status.") }
        if let rule, let status, (200..<300).contains(status) { problems += shapeProblems(body, rule: rule, label: label) }
        if body.text.contains(StudioJSON.shortenedNote) {
            problems.append("\(label): the body copies a shortened list (\"… more like these\"). Write every item of every list.")
        }
        return problems
    }

    /// Data the plan gives up on although the application can change it (BUG-084): an `unsupported` note that names a
    /// fixed-answer rule of the environment, by id or path, while the plan has no override of that rule. The session asks
    /// once more with these problems; on the second answer they no longer block, so an honest note is never lost.
    static func givenUpProblems(_ plan: StudioContextPlan, current: StudioScenario, spec: StudioEnvironmentSpec) -> [String] {
        let notes = plan.unsupported.joined(separator: "\n")
        guard !notes.isEmpty else { return [] }
        let overridden = Set(plan.overrides.compactMap(\.ruleId))
        return spec.rules.compactMap { rule in
            guard rule.operation == .respond, !overridden.contains(rule.id),
                  notes.contains(rule.id) || (rule.path.count > 8 && notes.contains(rule.path)),
                  StudioPrompts.currentAnswer(rule, scenario: current) != nil else { return nil }
            return "`unsupported` gives up on \(rule.id), but it answers with a fixed body that the prompt shows: change its data "
                + "with an override of \(rule.id) (`status` 200 and the whole new `body`, every key kept, every list written in full "
                + "with as many items as asked). Do not leave it in `unsupported`."
        }
    }

    /// A new successful body of a fixed-answer rule keeps the shape of the rule's answer (BUG-084): the same kind of value,
    /// and for an object every key the answer has, so the page finds what it reads. Values and list lengths may change.
    static func shapeProblems(_ body: StudioJSON, rule: StudioRule, label: String) -> [String] {
        guard rule.operation == .respond, let current = rule.response?.body,
              (200..<300).contains(rule.response?.status ?? 200) else { return [] }
        switch (current, body) {
        case (.object(let answer), .object(let new)):
            let missing = answer.keys.filter { new[$0] == nil }.sorted()
            guard !missing.isEmpty else { return [] }
            return ["\(label): the body of \(rule.id) leaves out keys of its current answer (\(missing.joined(separator: ", "))). "
                    + "Keep every key and change the values."]
        case (.object, _):
            return ["\(label): the body of \(rule.id) must be a JSON object, like its current answer."]
        case (.array, .array):
            return []
        case (.array, _):
            return ["\(label): the body of \(rule.id) must be a JSON list, like its current answer."]
        default:
            return []
        }
    }

    /// A step that acts on an element names it; a wait is bounded; a navigation stays in the application.
    static func stepProblems(_ steps: [StudioStep]) -> [String] {
        var problems: [String] = []
        if steps.count > maxSteps { problems.append("Too many steps (\(steps.count) > \(maxSteps)).") }
        for (index, step) in steps.enumerated() {
            let label = "Step \(index + 1) (\(step.action.rawValue))"
            if let text = step.text, text.count > maxText { problems.append("\(label): the text is too long.") }
            if let problem = actionProblem(step, label: label) { problems.append(problem) }
        }
        return problems
    }

    /// What the step's action is missing to be replayed.
    private static func actionProblem(_ step: StudioStep, label: String) -> String? {
        switch step.action {
        case .click, .type, .press:
            guard let selector = step.selector else { return "\(label) needs the CSS selector of an element." }
            if selector.count > 500 || selector.contains(where: \.isNewline) { return "\(label): \"\(selector.prefix(80))\" is not a CSS selector." }
        case .wait:
            if !(1...maxWaitMs).contains(step.ms ?? 0) { return "\(label) needs ms between 1 and \(maxWaitMs)." }
        case .navigate:
            if !isPath(step.text ?? "") { return "\(label) needs an in-app path such as /bookings in `text`." }
        }
        return nil
    }

    /// A path of the application: it starts with one slash and has no spaces or control characters.
    static func isPath(_ text: String) -> Bool {
        text.hasPrefix("/") && !text.hasPrefix("//") && text.count <= 2_000
            && !text.contains(where: { $0.isWhitespace || $0 == "\\" || $0.unicodeScalars.contains { CharacterSet.controlCharacters.contains($0) } })
    }

    /// What the plan cannot show although it is valid: records of an entity that no rule serves never reach the page.
    static func notes(_ plan: StudioContextPlan, spec: StudioEnvironmentSpec) -> [String] {
        plan.recordEntities.sorted().compactMap { name in
            guard spec.entity(name) != nil else { return nil }
            let served = spec.rules.contains { $0.entity == name || ($0.include ?? []).contains { $0.entity == name } }
            return served ? nil : "\(name): no simulation rule serves these records yet, so the page does not show them."
        }
    }
}
