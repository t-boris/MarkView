import Foundation

/// One run of a rule's operation over records of the simulation: what it reads and the records it may change. The caller keeps
/// the changed records only when the answer succeeded, so a write is atomic.
struct StudioRuleApplication {
    let rule: StudioRule
    let parameters: [String: String]
    let request: StudioHTTPRequest
    let spec: StudioEnvironmentSpec
    let role: StudioRole
    /// The records a `document` rule's reset goes back to.
    let seed: [String: [StudioJSON]]
    var state: [String: [StudioJSON]]
    var retired: [String: Set<String>]

    var entityName: String { rule.entity ?? "" }
    private var entity: StudioEntity { spec.entity(entityName) ?? StudioEntity(name: entityName) }
    var idField: String { entity.idField }
    private var records: [StudioJSON] { state[entityName] ?? [] }
    private var wantedID: String? {
        // A call that carries its arguments in the body (`agent.answer {accountId}`, an IPC invoke) names its record there: a rule with an
        // explicit `idParam` that the path does not have reads it from the body, then the query (DEC-015).
        parameters[rule.idParam ?? "id"] ?? rule.idParam.flatMap { request.jsonBody?.objectValue?[$0]?.identityKey ?? request.query[$0] }
            ?? parameters.values.first
    }
    private var notFound: StudioSimResponse {
        .json(404, .object(["error": .string("\(entityName) \(wantedID ?? "") was not found")]))
    }
    private var badBody: StudioSimResponse { .json(400, .object(["error": .string("The request body must be a JSON object")])) }

    mutating func run() -> StudioSimResponse {
        switch rule.operation {
        case .respond: return fixedAnswer()
        case .document: return StudioDocument.apply(&self)
        case .session: return sessionAnswer()
        case .list: return list()
        case .get: return get()
        case .create: return create()
        case .update: return update()
        case .delete: return delete()
        }
    }

    private func fixedAnswer() -> StudioSimResponse {
        let fixed = rule.response ?? StudioFixedResponse(status: 200, body: .object([:]))
        var response = StudioSimResponse.json(fixed.status, fixed.body)
        for (name, value) in fixed.headers ?? [:] { response.headers[name.lowercased()] = value }
        return response
    }

    private func sessionAnswer() -> StudioSimResponse {
        var user = role.user.objectValue ?? [:]
        user["token"] = .string(role.token)
        return .json(rule.status ?? 200, rule.envelope.map { .object([$0: .object(user)]) } ?? .object(user))
    }

    private func list() -> StudioSimResponse {
        let query = request.query
        let records = self.records, entity = self.entity
        var list = records
        // A filter is a field of the records. Paging parameters named as filters (`limit`, `offset`) matched no record and
        // emptied every list (BUG-078): they page the list instead.
        for name in rule.filters ?? [] where !StudioPaging.parameters.contains(name.lowercased()) && Self.hasField(name, entity, records) {
            guard let wanted = query[name] else { continue }
            list = list.filter { $0[name]?.identityKey == wanted }
        }
        list = StudioPaging.searchAndSort(list, query: query)
        list = StudioPaging.page(list, query: query)
        list = list.map { attach(to: $0) }
        return .json(rule.status ?? 200, rule.envelope.map { .object([$0: .array(list)]) } ?? .array(list))
    }

    private func get() -> StudioSimResponse {
        guard let wantedID, let record = records.first(where: { $0[idField]?.identityKey == wantedID }) else { return notFound }
        return .json(rule.status ?? 200, attach(to: record))
    }

    private mutating func create() -> StudioSimResponse {
        guard var fields = request.jsonBody?.objectValue else { return badBody }
        var records = self.records
        if fields[idField] == nil || fields[idField]?.isNull == true {
            fields[idField] = StudioSimulator.nextID(records, idField: idField, entity: entityName, retired: retired[entityName] ?? [])
        }
        if records.contains(where: { $0[idField]?.identityKey == fields[idField]?.identityKey }) {
            return .json(409, .object(["error": .string("\(entityName) \(fields[idField]?.identityKey ?? "") already exists")]))
        }
        let record = StudioJSON.object(fields)
        if let refusal = refusal(of: record) { return refusal }
        records.append(record)
        state[entityName] = records
        return .json(rule.status ?? 201, record)
    }

    private mutating func update() -> StudioSimResponse {
        var records = self.records
        guard let wantedID, let index = records.firstIndex(where: { $0[idField]?.identityKey == wantedID }) else { return notFound }
        guard let changes = request.jsonBody?.objectValue else { return badBody }
        var fields = request.method == "PUT" ? [idField: records[index][idField] ?? .string(wantedID)] : (records[index].objectValue ?? [:])
        for (name, value) in changes where name != idField { fields[name] = value }
        let record = StudioJSON.object(fields)
        if let refusal = refusal(of: record) { return refusal }
        records[index] = record
        state[entityName] = records
        return .json(rule.status ?? 200, record)
    }

    private mutating func delete() -> StudioSimResponse {
        var records = self.records
        guard let wantedID, let index = records.firstIndex(where: { $0[idField]?.identityKey == wantedID }) else { return notFound }
        if let removed = records[index][idField]?.identityKey { retired[entityName, default: []].insert(removed) }
        records.remove(at: index)
        state[entityName] = records
        let status = rule.status ?? 204
        return StudioSimResponse(status: status, body: status == 204 ? nil : StudioJSON.object([:]).text)
    }

    /// The answer to a record the entity's schema does not accept; nil when it does.
    private func refusal(of record: StudioJSON) -> StudioSimResponse? {
        let problems = StudioValidator.problems(record: record, entity: entity, state: state, spec: spec)
        return problems.isEmpty ? nil : .json(422, .object(["errors": .array(problems.map { .string($0) })]))
    }

    /// Whether `name` is a field of the entity's records: declared, or present in one of them (BUG-078).
    private static func hasField(_ name: String, _ entity: StudioEntity, _ records: [StudioJSON]) -> Bool {
        entity.fields.contains { $0.name == name } || records.contains { $0[name] != nil }
    }

    /// Related records read from the same state, so a detail and its list never disagree (AC-02).
    private func attach(to record: StudioJSON) -> StudioJSON {
        guard let includes = rule.include, !includes.isEmpty, var fields = record.objectValue,
              let id = record[idField]?.identityKey else { return record }
        for include in includes {
            fields[include.field] = .array((state[include.entity] ?? []).filter { $0[include.foreignKey]?.identityKey == id })
        }
        return .object(fields)
    }
}
