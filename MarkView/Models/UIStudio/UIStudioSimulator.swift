import Foundation

/// The simulation engine (SIM-01…SIM-11): registered rules answer from one mutable state without calling a model.
/// It is a value: a write builds the next state and replaces the current one only when it succeeded (atomic writes).
struct StudioSimulator {
    private(set) var spec: StudioEnvironmentSpec
    private(set) var scenario: StudioScenario
    /// The current records by entity; the scenario's baseline is never changed by them.
    private(set) var state: [String: [StudioJSON]] = [:]
    /// Writes already applied, by idempotency key or request id, with the answer they got (SIM-09).
    private(set) var journal: [String: StudioSimResponse] = [:]
    /// Ids deleted in this generation, by entity: a new record never takes the id of a deleted one, as with a real database.
    private(set) var retiredIDs: [String: Set<String>] = [:]
    /// Bumped by every Reset; late results of an older generation must not change the state (SIM-10).
    private(set) var generation = 1
    var appOrigin: String?
    /// The built-in Supabase Auth of a project that uses Supabase (REQ-010); nil for other projects.
    var authMock: StudioAuthMock?

    init(spec: StudioEnvironmentSpec, scenario: StudioScenario, appOrigin: String? = nil) {
        self.spec = spec
        self.scenario = scenario
        self.appOrigin = appOrigin
        state = baseline
    }

    /// The scenario's own records, else the environment's seed.
    var baseline: [String: [StudioJSON]] { scenario.data ?? spec.seed }

    /// Back to the scenario's baseline: records, journal; a new generation (SIM-04).
    mutating func reset() {
        state = baseline
        journal = [:]
        retiredIDs = [:]
        generation += 1
    }

    /// Another scenario (or the same one, changed); always a Reset.
    mutating func activate(_ scenario: StudioScenario) {
        self.scenario = scenario
        reset()
    }

    /// The rule that answers `request`, the most specific first.
    func rule(for request: StudioHTTPRequest) -> (StudioRule, [String: String])? {
        let origin = request.url.scheme.flatMap { scheme in request.url.host.map { "\(scheme)://\($0)" + (request.url.port.map { ":\($0)" } ?? "") } }
        let candidates = spec.rules.compactMap { rule -> (StudioRule, [String: String])? in
            guard rule.method.uppercased() == request.method.uppercased() else { return nil }
            let (ruleOrigin, path) = StudioRoute.split(rule.path)
            if let ruleOrigin { guard ruleOrigin == origin else { return nil } } else if origin != appOrigin, appOrigin != nil { return nil }
            guard let parameters = StudioRoute.match(pattern: path, path: request.path) else { return nil }
            return (rule, parameters)
        }
        return candidates.max { StudioRoute.specificity($0.0.path) < StudioRoute.specificity($1.0.path) }
    }

    /// Answers `request` from the state; a write changes the state once.
    mutating func handle(_ request: StudioHTTPRequest) -> StudioSimOutcome {
        if let answer = authAnswer(request) { return answer }
        if let graphQL = StudioGraphQLRequest.read(request) { return graphQLAnswer(graphQL, request: request) }
        guard let (rule, parameters) = rule(for: request) else {
            return .unknown(contract: StudioRoute.contractKey(method: request.method, url: request.url, appOrigin: appOrigin))
        }
        let key = request.isWrite ? writeKey(request) : nil
        if let key, let recorded = journal[key] { return .respond(recorded, rule: rule.id) }

        let response = scenarioAnswer(rule, parameters: parameters, request: request)
        if let key, (200..<300).contains(response.status), !response.hang { journal[key] = response }
        return .respond(response, rule: rule.id)
    }

    /// The journal's key of a write: the client's own idempotency key, or the page runtime's id for the call (SIM-09).
    private func writeKey(_ request: StudioHTTPRequest) -> String { "write:" + (request.idempotencyKey ?? request.requestId) }

    /// GraphQL is answered by its operation rules over the same state (REQ-015); a mutation is applied once per request id.
    private mutating func graphQLAnswer(_ graphQL: Result<StudioGraphQLRequest, StudioGraphQLParser.Failure>, request: StudioHTTPRequest) -> StudioSimOutcome {
        let mutation = (try? graphQL.get())?.operation.kind == .mutation
        let key = mutation ? writeKey(request) : nil
        if let key, let recorded = journal[key] { return .respond(recorded, rule: "graphql") }
        let outcome = handleGraphQL(graphQL, request: request)
        if let key, case .respond(let response, _) = outcome, response.status == 200, !response.hang { journal[key] = response }
        return outcome
    }

    /// The rule's answer as the scenario shows it: overridden, delayed, and with the placeholders of a written answer filled in.
    private mutating func scenarioAnswer(_ rule: StudioRule, parameters: [String: String], request: StudioHTTPRequest) -> StudioSimResponse {
        let override = scenario.overrides.first { matches($0, rule: rule) }
        var response = response(for: rule, parameters: parameters, request: request, override: override)
        if rule.operation == .respond || rule.operation == .document || override != nil { response = withPlaceholders(response) }
        if let delay = override?.delayMs { response.delayMs = max(0, delay) }
        return response
    }

    /// The rule's answer, unless the scenario overrides it.
    private mutating func response(for rule: StudioRule, parameters: [String: String], request: StudioHTTPRequest,
                                   override: StudioOverride?) -> StudioSimResponse {
        if override?.hang == true { return StudioSimResponse(status: 200, body: nil, hang: true) }
        if let status = override?.status { return .json(status, override?.body ?? .object(["error": .string("Simulated error \(status)")])) }
        if override?.empty == true { return enveloped(emptyAnswer(rule), rule: rule) }
        return enveloped(applyToState(rule, parameters: parameters, request: request, seed: baseline), rule: rule)
    }

    /// Runs `rule` on the current records; a write is kept only when it succeeded.
    private mutating func applyToState(_ rule: StudioRule, parameters: [String: String], request: StudioHTTPRequest,
                                       seed: [String: [StudioJSON]]) -> StudioSimResponse {
        var application = StudioRuleApplication(rule: rule, parameters: parameters, request: request, spec: spec, role: scenario.role,
                                                seed: seed, state: state, retired: retiredIDs)
        let response = application.run()
        if (200..<300).contains(response.status) {
            state = application.state
            retiredIDs = application.retired
        }
        return response
    }

    private func matches(_ override: StudioOverride, rule: StudioRule) -> Bool {
        if let id = override.ruleId { return id == rule.id }
        guard let method = override.method, let path = override.path else { return false }
        return method.uppercased() == rule.method.uppercased() && path == rule.path
    }

    /// What the simulator generated from state, in the application's own envelope (DEC-015). A fixed answer, a document template and
    /// an override are written as the application sees them and are never wrapped.
    private func enveloped(_ response: StudioSimResponse, rule: StudioRule) -> StudioSimResponse {
        if rule.operation == .respond || (rule.operation == .document && rule.response != nil) { return response }
        guard let envelope = spec.envelope(forPath: rule.path) else { return response }
        return envelope.wrap(response, rule: rule)
    }

    private func emptyAnswer(_ rule: StudioRule) -> StudioSimResponse {
        switch rule.operation {
        case .list:
            return .json(200, rule.envelope.map { .object([$0: .array([])]) } ?? .array([]))
        case .get:
            return .json(404, .object(["error": .string("Not found")]))
        default:
            return .json(rule.status ?? 200, .object([:]))
        }
    }

    /// A write that does not come through a REST rule: a GraphQL mutation or a channel message (REQ-015). The operation a
    /// rule would run, validated and applied atomically to the state; returns the answer the rule would give.
    mutating func perform(_ operation: StudioRule.Operation, entity: String, id: String?, fields: StudioJSON) -> StudioSimResponse {
        let method = operation == .update ? "PATCH" : operation == .delete ? "DELETE" : "POST"
        let rule = StudioRule(id: "perform", method: method, path: "/", operation: operation, entity: entity)
        let request = StudioHTTPRequest(method: method, url: Self.performURL, body: fields.text,
                                        requestId: "perform")
        return applyToState(rule, parameters: id.map { ["id": $0] } ?? [:], request: request, seed: spec.seed)
    }

    /// The next id in the style of the existing ones: integers count on, other ids get `<entity>-<n>`. `retired` ids (of
    /// records deleted in this generation) are never given out again.
    static func nextID(_ records: [StudioJSON], idField: String, entity: String, retired: Set<String> = []) -> StudioJSON {
        let ids = records.compactMap { $0[idField] }
        if !ids.isEmpty, ids.allSatisfy({ $0.typeName == "integer" }) {
            let highest = (ids.compactMap(\.numberValue) + retired.compactMap(Double.init)).max() ?? 0
            return .number(highest + 1)
        }
        let base = entity.hasSuffix("s") ? String(entity.dropLast()) : entity
        var number = records.count + 1
        let taken = Set(ids.compactMap(\.identityKey)).union(retired)
        while taken.contains("\(base)-\(number)") { number += 1 }
        return .string("\(base)-\(number)")
    }

    /// The address of a write that no page request made; no rule is looked up by it.
    private static let performURL: URL = {
        guard let url = URL(string: "http://simulation.markview.invalid/") else {
            preconditionFailure("The simulation's own address is a constant that parses as a URL")
        }
        return url
    }()

    // MARK: Registration

    /// Adds validated rules, entities and records in one step (SIM-06, plan I-4): either everything is registered or nothing.
    /// Returns the problems; empty when the proposal was registered.
    @discardableResult
    mutating func register(_ proposal: StudioProposal) -> [String] {
        let problems = StudioValidator.problems(proposal: proposal, spec: spec, state: state)
        guard problems.isEmpty else { return problems }
        var nextSpec = spec
        var nextState = state
        for entity in proposal.entities {
            if let index = nextSpec.entities.firstIndex(where: { $0.name == entity.name }) {
                nextSpec.entities[index].fields = Self.merged(nextSpec.entities[index].fields, entity.fields)
            } else {
                nextSpec.entities.append(entity)
            }
        }
        for (name, records) in proposal.records {
            nextSpec.seed[name, default: []] += records
            nextState[name, default: []] += records
        }
        nextSpec.rules += proposal.rules
        if let channels = proposal.channels, !channels.isEmpty { nextSpec.channels = (nextSpec.channels ?? []) + channels }
        if let operations = proposal.graphQL, !operations.isEmpty { nextSpec.graphQL = (nextSpec.graphQL ?? []) + operations }
        if let envelopes = proposal.envelopes {
            // Looked at, even when the answer is "none": an empty list is kept, so the review of the environment never repeats.
            var kept = (nextSpec.envelopes ?? []).filter { old in !envelopes.contains { $0.prefix == old.prefix } }
            kept += envelopes
            nextSpec.envelopes = kept
        }
        nextSpec.updated = Date()
        spec = nextSpec
        state = nextState
        // The scenario's own baseline gains the new records too, so a Reset keeps them.
        if scenario.data != nil {
            for (name, records) in proposal.records { scenario.data?[name, default: []] += records }
        }
        return []
    }

    private static func merged(_ old: [StudioField], _ new: [StudioField]) -> [StudioField] {
        old + new.filter { field in !old.contains { $0.name == field.name } }
    }

    /// Replaces the environment (a saved spec was edited); the state is not touched until the next Reset.
    mutating func replaceSpec(_ spec: StudioEnvironmentSpec) { self.spec = spec }

    /// The scenario's test user got another role (REQ-014): the records stay, the next answers use the new user.
    mutating func replaceRole(_ role: StudioRole) { scenario.role = role }

    /// The current records as a scenario's baseline (Save snapshot, SIM-04); explicit, never automatic (CAP-01).
    func snapshot() -> [String: [StudioJSON]] { state }
}

/// What an agent proposes for an unknown request (or a whole environment): declarative rules, entities and records.
struct StudioProposal: Codable, Equatable, Sendable {
    var entities: [StudioEntity] = []
    var records: [String: [StudioJSON]] = [:]
    var rules: [StudioRule] = []
    /// WebSocket, server-sent event and Socket.IO channels (REQ-015). Optional, so proposals without them still decode.
    var channels: [StudioChannel]? = nil
    /// GraphQL operations (REQ-015).
    var graphQL: [StudioGraphQLOperation]? = nil
    /// How the application's transport wraps every answer (DEC-015); one per service, replacing the one with the same prefix.
    var envelopes: [StudioEnvelope]? = nil
    /// The request needs a dependency the simulation cannot serve.
    var unsupported = false
    var reason = ""
    var assumptions: [String] = []
}
