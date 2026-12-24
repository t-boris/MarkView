import Foundation

// End-to-End QA (feature end-to-end-qa, REQ-001): reading and checking the scenario the AI wrote. Foundation only; checked by the
// app-hosted QA tests.

/// Reads one answer into a scenario and collects what is wrong with its shape.
struct QAAnswerReader {
    private let request: QAGenerationRequest
    private var scenario: QAScenario
    private var parseProblems: [String] = []

    init(request: QAGenerationRequest) {
        self.request = request
        let apps = request.apps.isEmpty ? [QAApp(id: "app", name: "Application")] : request.apps
        scenario = QAScenario(id: "", title: "", goal: request.goal, appKind: request.appKind, apps: apps, targets: request.targets, created: request.now, updated: request.now)
    }

    mutating func read(_ structured: Any?) -> QAGenerationResult {
        guard let root = structured as? [String: Any] else {
            parseProblems.append("The answer is not a scenario object.")
            return finish()
        }
        readOverview(root)
        readActors(root["actors"])
        readNodes(root["nodes"])
        readEdges(root["edges"])
        return finish()
    }

    private mutating func finish() -> QAGenerationResult {
        if scenario.title.isEmpty {
            scenario.title = String(request.goal.trimmingCharacters(in: .whitespacesAndNewlines).prefix(60))
            parseProblems.append("The scenario has no title.")
        }
        scenario.id = QAStore.newScenarioID(title: scenario.title, existing: request.existingIDs)
        if scenario.summary != nil { scenario.summarySource = QASummary.source(scenario) }
        let fixable = scenario.problems().filter { $0.kind != .noTarget && $0.kind != .incompleteTarget }
        return QAGenerationResult(scenario: scenario, parseProblems: parseProblems, problems: fixable)
    }

    // MARK: Values

    private static func text(_ value: Any?) -> String { (value as? String)?.trimmingCharacters(in: .whitespacesAndNewlines) ?? "" }
    private static func optionalText(_ value: Any?) -> String? { text(value).isEmpty ? nil : text(value) }
    private static func optionalNumber(_ value: Any?) -> Int? {
        let number = (value as? NSNumber)?.intValue ?? 0
        return number == 0 ? nil : number
    }

    /// The first `limit` items of a list; a longer list is a problem.
    private mutating func list(_ value: Any?, limit: Int, plural: String) -> [Any] {
        let items = (value as? [Any]) ?? []
        if items.count > limit { parseProblems.append("There are \(items.count) \(plural); at most \(limit) are allowed.") }
        return Array(items.prefix(limit))
    }

    private mutating func object(_ item: Any, _ name: String, _ index: Int) -> [String: Any]? {
        guard let object = item as? [String: Any] else {
            parseProblems.append("\(name) \(index + 1) is not an object.")
            return nil
        }
        return object
    }

    // MARK: Parts

    private mutating func readOverview(_ root: [String: Any]) {
        scenario.title = Self.text(root["title"])
        let summary = Self.text(root["summary"])
        scenario.summary = summary.isEmpty ? nil : String(summary.prefix(1400))
        scenario.clarifications = request.clarifications.isEmpty ? nil : request.clarifications
        let establish = Self.text(root["baselineEstablish"]), verify = Self.text(root["baselineVerify"])
        if !establish.isEmpty || !verify.isEmpty {
            scenario.baseline = QACondition(kind: .state, establish: establish, verify: verify, manual: root["baselineManual"] as? Bool == true ? true : nil)
        }
        scenario.start = Self.optionalText(root["start"])
    }

    private mutating func readActors(_ value: Any?) {
        for (index, item) in list(value, limit: QAGeneration.maxActors, plural: "actors").enumerated() {
            guard let item = object(item, "Actor", index) else { continue }
            let id = Self.text(item["id"])
            if !QAScenario.isValidID(id) { parseProblems.append("Actor \(index + 1) has the id \"\(id)\"; an id uses letters, digits, - and _.") }
            scenario.actors.append(QAActor(id: id, name: Self.optionalText(item["name"]) ?? id, app: Self.optionalText(item["app"]),
                                           createTestAccount: item["createTestAccount"] as? Bool == true))
        }
    }

    private mutating func readNodes(_ value: Any?) {
        for (index, item) in list(value, limit: QAGeneration.maxNodes, plural: "steps").enumerated() {
            guard let item = object(item, "Step", index), let node = node(item) else { continue }
            scenario.nodes.append(node)
        }
    }

    private mutating func node(_ item: [String: Any]) -> QANode? {
        let id = Self.text(item["id"])
        guard let kind = QANodeKind(rawValue: Self.text(item["kind"])) else {
            parseProblems.append("Step \(id): unknown kind \"\(Self.text(item["kind"]))\" (action, check, alternative or failure).")
            return nil
        }
        guard let changes = QADataChange(rawValue: Self.text(item["changesData"])) else {
            parseProblems.append("Step \(id): changesData must be yes, no or unknown.")
            return nil
        }
        var node = QANode(id: id, kind: kind, title: Self.text(item["title"]), detail: Self.text(item["detail"]),
                          actor: Self.optionalText(item["actor"]), app: Self.optionalText(item["app"]), changesData: changes)
        if let condition = condition(item, step: id) { node.condition = condition }
        if request.appKind == .api, let api = apiRequest(item, step: id) { node.api = api }
        return node
    }

    private mutating func condition(_ item: [String: Any], step id: String) -> QACondition? {
        let name = Self.text(item["conditionKind"])
        guard !name.isEmpty else { return nil }
        guard let kind = QAConditionKind(rawValue: name) else {
            parseProblems.append("Step \(id): unknown conditionKind \"\(name)\".")
            return nil
        }
        var condition = QACondition(kind: kind, establish: Self.text(item["conditionEstablish"]), verify: Self.text(item["conditionVerify"]),
                                    manual: item["conditionManual"] as? Bool == true ? true : nil)
        if let fault = fault(item, step: id) { condition.fault = fault }
        return condition
    }

    private mutating func fault(_ item: [String: Any], step id: String) -> QAFault? {
        let pattern = Self.text(item["faultUrlPattern"])
        guard !pattern.isEmpty else { return nil }
        guard let mode = QAFault.Mode(rawValue: Self.text(item["faultMode"])) else {
            parseProblems.append("Step \(id): faultMode must be fail, delay or status.")
            return nil
        }
        return QAFault(urlPattern: pattern, mode: mode, status: Self.optionalNumber(item["faultStatus"]),
                       milliseconds: Self.optionalNumber(item["faultMilliseconds"]),
                       method: Self.optionalText(item["faultMethod"])?.uppercased())
    }

    private mutating func apiRequest(_ item: [String: Any], step id: String) -> QAAPIRequest? {
        let source = Self.text(item["api"])
        guard !source.isEmpty else { return nil }
        do {
            return try JSONDecoder().decode(QAAPIRequest.self, from: Data(source.utf8))
        } catch {
            parseProblems.append("Step \(id): api must contain a complete QAAPIRequest JSON object.")
            return nil
        }
    }

    private mutating func readEdges(_ value: Any?) {
        for (index, item) in list(value, limit: QAGeneration.maxEdges, plural: "connections").enumerated() {
            guard let item = object(item, "Connection", index) else { continue }
            scenario.edges.append(QAEdge(from: Self.text(item["from"]), to: Self.text(item["to"]), label: Self.optionalText(item["label"])))
        }
    }
}
