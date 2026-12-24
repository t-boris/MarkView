import Foundation

/// What the root fields of one request are resolved with.
private struct StudioGraphQLRun {
    var variables: [String: StudioJSON]
    var fragments: [String: [StudioGraphQLSelection]]
    /// A scenario override makes the lists and records of the request empty.
    var empty = false
}

/// A write the state refused, as the `errors` entry that answers the field.
private struct StudioGraphQLWriteFailure: Error {
    var error: StudioJSON
}

/// One root field with the operation that answers it: its arguments and what they name.
private struct StudioGraphQLCall {
    let field: StudioGraphQLField
    let operation: StudioGraphQLOperation
    let run: StudioGraphQLRun
    let arguments: [String: StudioJSON]
    let entityName: String
    let entity: StudioEntity?
    let type: String
    let idField: String

    init(field: StudioGraphQLField, operation: StudioGraphQLOperation, run: StudioGraphQLRun, spec: StudioEnvironmentSpec) {
        self.field = field
        self.operation = operation
        self.run = run
        arguments = StudioGraphQLExecutor.arguments(field, variables: run.variables)
        entityName = operation.entity ?? ""
        entity = spec.entity(entityName)
        type = operation.typeName ?? StudioGraphQLExecutor.typeName(entity: entityName.isEmpty ? field.name : entityName)
        idField = entity?.idField ?? "id"
    }

    /// The fields a create or an update is given.
    var input: StudioJSON {
        for name in [operation.inputArgument, "input", "data", "object", "record", "values", "_set", "set", "patch", "changes"].compactMap({ $0 }) {
            if let value = arguments[name], value.objectValue != nil || value.arrayValue != nil { return value }
        }
        return .object(arguments)
    }

    var wantedID: String? {
        let name = operation.idArgument ?? "id"
        let found = arguments[name] ?? arguments["where"]?[idField] ?? arguments["pk_columns"]?[idField] ?? input[idField] ?? arguments[idField]
        return found?.identityKey
    }

    /// A record with the related records the operation includes.
    func attached(_ record: StudioJSON, from state: [String: [StudioJSON]]) -> StudioJSON {
        guard let includes = operation.include, var fields = record.objectValue, let id = record[idField]?.identityKey else { return record }
        for include in includes {
            fields[include.field] = .array((state[include.entity] ?? []).filter { $0[include.foreignKey]?.identityKey == id })
        }
        return .object(fields)
    }

    func failure(_ response: StudioSimResponse) -> StudioGraphQLWriteFailure {
        let body = response.body.flatMap { StudioJSON(text: $0) }
        let message = body?["error"]?.stringValue ?? body?["errors"]?.arrayValue?.compactMap(\.stringValue).joined(separator: "; ")
        return StudioGraphQLWriteFailure(error: StudioGraphQLExecutor.error(
            message ?? "The simulated write failed (\(response.status))", path: [field.responseKey],
            code: response.status == 404 ? "NOT_FOUND" : "BAD_USER_INPUT"))
    }

    var missingID: StudioGraphQLWriteFailure {
        failure(.json(404, .object(["error": .string("\(entityName): no id was given")])))
    }
}

extension StudioSimulator {
    /// The usable GraphQL operations of the endpoint `url` names.
    func graphQLOperations(at url: URL) -> [StudioGraphQLOperation] {
        let origin = StudioChannelRoute.origin(of: url)
        return (spec.graphQL ?? []).filter { operation in
            guard operation.isUsable else { return false }
            let (ruleOrigin, path) = StudioRoute.split(StudioChannelRoute.httpPattern(operation.path))
            if let ruleOrigin { guard ruleOrigin == origin else { return false } } else if appOrigin != nil, origin != appOrigin { return false }
            return StudioRoute.match(pattern: path, path: url.path.isEmpty ? "/" : url.path) != nil
        }
    }

    /// The contract of the GraphQL fields nobody answers yet: `GRAPHQL /graphql query posts,users`.
    static func graphQLContract(url: URL, kind: StudioGraphQLOperation.Kind, fields: [String], appOrigin: String?) -> String {
        StudioRoute.contractKey(method: "GRAPHQL", url: url, appOrigin: appOrigin) + " \(kind.rawValue) " + Set(fields).sorted().joined(separator: ",")
    }

    /// Answers a GraphQL request from the state (REQ-015): every root field by its operation rule, writes applied like a
    /// REST rule's, `{data}` and `{errors}` as a GraphQL server answers them. A field without a rule makes the request unknown.
    mutating func handleGraphQL(_ read: Result<StudioGraphQLRequest, StudioGraphQLParser.Failure>, request: StudioHTTPRequest) -> StudioSimOutcome {
        let graphQL: StudioGraphQLRequest
        switch read {
        case .failure(let failure): return unreadableGraphQL(failure)
        case .success(let value): graphQL = value
        }
        let kind = graphQL.operation.kind
        let endpoint = StudioRoute.contractKey(method: "GRAPHQL", url: request.url, appOrigin: appOrigin)
        if kind == .subscription {
            return .unsupported(contract: endpoint + " subscription",
                                reason: "GraphQL subscriptions over HTTP (they are simulated over graphql-ws WebSockets)")
        }
        let fields = graphQL.rootFields
        let operations = graphQLOperations(at: request.url).filter { $0.kind == kind }
        let missing = fields.map(\.name).filter { name in !name.hasPrefix("__") && !operations.contains { $0.field == name } }
        if !missing.isEmpty { return .unknown(contract: Self.graphQLContract(url: request.url, kind: kind, fields: missing, appOrigin: appOrigin)) }
        let used = fields.compactMap { field in operations.first { $0.field == field.name } }
        let ruleID = used.map(\.id).joined(separator: ",")
        if let overridden = overriddenGraphQL(used, rule: ruleID) { return overridden }
        let empty = scenario.overrides.contains { override in override.empty == true && used.contains { $0.id == override.ruleId } }
        let run = StudioGraphQLRun(variables: graphQL.resolvedVariables, fragments: graphQL.document.fragments, empty: empty)
        var response = StudioSimResponse.json(200, graphQLBody(fields, operations: operations, kind: kind, run: run))
        if let delay = scenario.overrides.first(where: { override in used.contains { $0.id == override.ruleId } })?.delayMs {
            response.delayMs = max(0, delay)
        }
        return .respond(response, rule: ruleID)
    }

    private func unreadableGraphQL(_ failure: StudioGraphQLParser.Failure) -> StudioSimOutcome {
        let status = failure.code == "PERSISTED_QUERY_NOT_FOUND" ? 200 : 400
        return .respond(.json(status, .object(["errors": .array([StudioGraphQLExecutor.error(failure.message, code: failure.code)])])),
                        rule: "graphql")
    }

    /// The answer a scenario override puts in place of the operations': never, or an error status. Nil: none does.
    private func overriddenGraphQL(_ used: [StudioGraphQLOperation], rule ruleID: String) -> StudioSimOutcome? {
        guard let override = scenario.overrides.first(where: { override in used.contains { $0.id == override.ruleId } }) else { return nil }
        if override.hang == true { return .respond(StudioSimResponse(status: 200, body: nil, hang: true), rule: ruleID) }
        guard let status = override.status else { return nil }
        var response = StudioSimResponse.json(status, override.body ?? .object([
            "errors": .array([StudioGraphQLExecutor.error("Simulated error \(status)")]), "data": .null,
        ]))
        response.delayMs = max(0, override.delayMs ?? 0)
        return .respond(response, rule: ruleID)
    }

    /// `{data}`, and `{errors}` when a field failed, for the root fields in order.
    private mutating func graphQLBody(_ fields: [StudioGraphQLField], operations: [StudioGraphQLOperation],
                                      kind: StudioGraphQLOperation.Kind, run: StudioGraphQLRun) -> StudioJSON {
        var data: [String: StudioJSON] = [:]
        var errors: [StudioJSON] = []
        for field in fields {
            if field.name == "__typename" {
                data[field.responseKey] = .string(kind == .mutation ? "Mutation" : "Query")
                continue
            }
            if field.name.hasPrefix("__") {
                data[field.responseKey] = .null
                errors.append(StudioGraphQLExecutor.error("Introspection (\(field.name)) is not simulated by MarkView UI Studio",
                                                          path: [field.responseKey]))
                continue
            }
            guard let operation = operations.first(where: { $0.field == field.name }) else { continue }
            data[field.responseKey] = resolve(field, operation, in: run, errors: &errors)
        }
        var body: [String: StudioJSON] = ["data": .object(data)]
        if !errors.isEmpty { body["errors"] = .array(errors) }
        return .object(body)
    }

    /// One root field's value. Writes go through `perform`, so they validate and change the state exactly like REST writes.
    private mutating func resolve(_ field: StudioGraphQLField, _ operation: StudioGraphQLOperation, in run: StudioGraphQLRun,
                          errors: inout [StudioJSON]) -> StudioJSON {
        let call = StudioGraphQLCall(field: field, operation: operation, run: run, spec: spec)
        do {
            switch operation.action {
            case .respond:
                return shaped(StudioChannelTemplate.fill(operation.response ?? .null, ["args": .object(call.arguments)]), for: call)
            case .list: return resolveList(call)
            case .get: return resolveGet(call)
            case .create: return try resolveCreate(call)
            case .update: return try resolveUpdate(call)
            case .delete: return try resolveDelete(call)
            }
        } catch {
            let refused = (error as? StudioGraphQLWriteFailure)?.error
            errors.append(refused ?? StudioGraphQLExecutor.error(error.localizedDescription, path: [field.responseKey]))
            return .null
        }
    }

    /// `value` shaped by the field's selection set against the state as it is now.
    private func shaped(_ value: StudioJSON, for call: StudioGraphQLCall, typeSuffix: String = "", wrapper: Bool = false) -> StudioJSON {
        let entity = wrapper || !call.entityName.isEmpty ? call.entityName : nil
        let context = StudioGraphQLExecutor.Context(spec: spec, state: state, fragments: call.run.fragments, variables: call.run.variables)
        return StudioGraphQLExecutor.project(value, call.field.selections,
                                             as: StudioGraphQLExecutor.Shape(type: call.type + typeSuffix, entity: entity, wrapper: wrapper),
                                             context: context)
    }

    private func resolveList(_ call: StudioGraphQLCall) -> StudioJSON {
        let records = call.run.empty ? [] : (state[call.entityName] ?? []).map { call.attached($0, from: state) }
        let (page, total, start) = StudioGraphQLExecutor.list(records, arguments: call.arguments, entity: call.entity)
        if call.operation.connection == true {
            return shaped(StudioGraphQLExecutor.connection(page, total: total, start: start, entity: call.entity), for: call,
                          typeSuffix: "Connection")
        }
        if let envelope = call.operation.envelope {
            let wrapped = StudioJSON.object([envelope: .array(page), "total": .number(Double(total)), "totalCount": .number(Double(total)),
                                             "count": .number(Double(total))])
            return shaped(wrapped, for: call, wrapper: true)
        }
        return shaped(.array(page), for: call)
    }

    private func resolveGet(_ call: StudioGraphQLCall) -> StudioJSON {
        guard !call.run.empty, let id = call.wantedID,
              let record = (state[call.entityName] ?? []).first(where: { $0[call.idField]?.identityKey == id }) else { return .null }
        return shaped(call.attached(record, from: state), for: call)
    }

    private mutating func resolveCreate(_ call: StudioGraphQLCall) throws -> StudioJSON {
        let given = call.input
        let items = given.arrayValue ?? [given]
        var created: [StudioJSON] = []
        for item in items {
            let response = perform(.create, entity: call.entityName, id: nil, fields: item)
            guard (200..<300).contains(response.status), let record = response.body.flatMap({ StudioJSON(text: $0) }) else {
                throw call.failure(response)
            }
            created.append(record)
        }
        if call.field.selections.isEmpty { return given.arrayValue == nil ? (created.first?[call.idField] ?? .null) : .bool(true) }
        return shaped(given.arrayValue == nil ? created[0] : .array(created), for: call)
    }

    private mutating func resolveUpdate(_ call: StudioGraphQLCall) throws -> StudioJSON {
        guard let id = call.wantedID else { throw call.missingID }
        var changes = call.input.objectValue ?? [:]
        changes[call.idField] = nil
        let response = perform(.update, entity: call.entityName, id: id, fields: .object(changes))
        guard (200..<300).contains(response.status), let record = response.body.flatMap({ StudioJSON(text: $0) }) else {
            throw call.failure(response)
        }
        return call.field.selections.isEmpty ? (record[call.idField] ?? .null) : shaped(record, for: call)
    }

    private mutating func resolveDelete(_ call: StudioGraphQLCall) throws -> StudioJSON {
        guard let id = call.wantedID else { throw call.missingID }
        let before = (state[call.entityName] ?? []).first { $0[call.idField]?.identityKey == id }
        let response = perform(.delete, entity: call.entityName, id: id, fields: .object([:]))
        guard (200..<300).contains(response.status) else { throw call.failure(response) }
        return call.field.selections.isEmpty ? .bool(true) : shaped(before ?? .null, for: call)
    }
}
