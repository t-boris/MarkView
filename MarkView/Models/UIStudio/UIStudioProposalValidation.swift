import Foundation

/// Checks of a whole proposal against the environment it would join.
extension StudioValidator {
    /// Everything wrong with a proposal against the current environment and state; empty = it may be registered.
    static func problems(proposal: StudioProposal, spec: StudioEnvironmentSpec, state: [String: [StudioJSON]]) -> [String] {
        if proposal.unsupported { return ["The request needs a dependency UI Studio does not simulate: \(proposal.reason)"] }
        var problems: [String] = []
        if proposal.rules.isEmpty, (proposal.channels ?? []).isEmpty, (proposal.graphQL ?? []).isEmpty, proposal.envelopes == nil {
            problems.append("The proposal has no rule")
        }
        problems += envelopeProblems(proposal.envelopes ?? [])
        problems += limitProblems(proposal)
        var nextSpec = spec
        problems += entityProblems(proposal.entities, joining: &nextSpec)
        problems += ruleProblems(proposal.rules, spec: spec, nextSpec: nextSpec)
        problems += StudioChannelValidator.problems(channels: proposal.channels ?? [], operations: proposal.graphQL ?? [], spec: nextSpec,
                                                    registered: spec)
        problems += recordProblems(proposal.records, nextSpec: nextSpec, state: state)
        return problems
    }

    private static func envelopeProblems(_ envelopes: [StudioEnvelope]) -> [String] {
        var problems: [String] = []
        for envelope in envelopes {
            if !envelope.isUsable { problems.append("An envelope needs a prefix and a result key") }
            if !isPlainKey(envelope.resultKey) { problems.append("Envelope \(envelope.prefix): the result key \"\(envelope.resultKey)\" must be a plain name such as result or data") }
        }
        return problems
    }

    private static func limitProblems(_ proposal: StudioProposal) -> [String] {
        var problems: [String] = []
        if proposal.rules.count > maxRules { problems.append("Too many rules (\(proposal.rules.count) > \(maxRules))") }
        if proposal.entities.count > maxEntities { problems.append("Too many entities (\(proposal.entities.count) > \(maxEntities))") }
        let recordCount = proposal.records.values.reduce(0) { $0 + $1.count }
        if recordCount > maxRecords { problems.append("Too many records (\(recordCount) > \(maxRecords))") }
        let size = (try? JSONEncoder().encode(proposal).count) ?? 0
        if size > maxSize { problems.append("The proposal is too large (\(size) bytes)") }
        return problems
    }

    /// The proposed entities, merged into `nextSpec` for the checks that follow.
    private static func entityProblems(_ entities: [StudioEntity], joining nextSpec: inout StudioEnvironmentSpec) -> [String] {
        var problems: [String] = []
        for entity in entities {
            if entity.name.range(of: #"^[A-Za-z][A-Za-z0-9_-]{0,63}$"#, options: .regularExpression) == nil {
                problems.append("Entity name \"\(entity.name)\" is not a plain name")
            }
            for field in entity.fields where !types.contains(field.type) {
                problems.append("\(entity.name).\(field.name): unknown type \(field.type)")
            }
            problems += join(entity, into: &nextSpec)
        }
        return problems
    }

    /// Adds the entity, or its new fields to the registered one, whose id field it may not change.
    private static func join(_ entity: StudioEntity, into spec: inout StudioEnvironmentSpec) -> [String] {
        guard let index = spec.entities.firstIndex(where: { $0.name == entity.name }) else {
            spec.entities.append(entity)
            return []
        }
        let registered = spec.entities[index]
        spec.entities[index].fields += entity.fields.filter { field in !registered.fields.contains { $0.name == field.name } }
        return registered.idField == entity.idField ? []
            : ["\(entity.name): the id field differs from the registered entity (\(registered.idField))"]
    }

    private static func ruleProblems(_ rules: [StudioRule], spec: StudioEnvironmentSpec, nextSpec: StudioEnvironmentSpec) -> [String] {
        var problems: [String] = []
        var seen = Set(spec.rules.map { "\($0.method.uppercased()) \($0.path)" })
        var ids = Set(spec.rules.map(\.id))
        for rule in rules {
            let method = rule.method.uppercased()
            problems += shapeProblems(rule)
            if !seen.insert("\(method) \(rule.path)").inserted { problems.append("\(rule.id): \(method) \(rule.path) already has a rule") }
            if !ids.insert(rule.id).inserted || rule.id.isEmpty { problems.append("Rule id \"\(rule.id)\" is empty or already used") }
            problems += operationProblems(rule, spec: nextSpec)
            if let status = rule.status, !(100...599).contains(status) { problems.append("\(rule.id): status \(status) is not an HTTP status") }
        }
        return problems
    }

    /// The method, path and wrapper key of a rule.
    private static func shapeProblems(_ rule: StudioRule) -> [String] {
        var problems: [String] = []
        if !methods.contains(rule.method.uppercased()) { problems.append("\(rule.id): method \(rule.method) is not supported") }
        let (_, path) = StudioRoute.split(rule.path)
        if !path.hasPrefix("/") { problems.append("\(rule.id): the path must start with / or be a full URL") }
        if path.contains("..") || path.contains(" ") { problems.append("\(rule.id): the path \(rule.path) is not a plain route") }
        if let envelope = rule.envelope, !isPlainKey(envelope) {
            problems.append("\(rule.id): `envelope` is only the name of the key a list is wrapped in (items, data, result), not a template; "
                            + "the transport's own wrapper belongs in `envelopes`")
        }
        return problems
    }

    /// What the rule's operation needs: a response, or a defined entity with an id and included entities.
    private static func operationProblems(_ rule: StudioRule, spec: StudioEnvironmentSpec) -> [String] {
        switch rule.operation {
        case .respond:
            guard let response = rule.response else { return ["\(rule.id): a respond rule needs a response"] }
            return (100...599).contains(response.status) ? [] : ["\(rule.id): status \(response.status) is not an HTTP status"]
        case .session:
            return []
        default:
            return entityOperationProblems(rule, spec: spec)
        }
    }

    private static func entityOperationProblems(_ rule: StudioRule, spec: StudioEnvironmentSpec) -> [String] {
        guard let entity = rule.entity, spec.entity(entity) != nil else {
            return ["\(rule.id): \(rule.operation.rawValue) needs a defined entity (got \(rule.entity ?? "none"))"]
        }
        var problems: [String] = []
        if [.get, .update, .delete].contains(rule.operation), rule.idParam?.isEmpty != false,
           StudioRoute.segments(StudioRoute.split(rule.path).path).allSatisfy({ !$0.hasPrefix(":") }) {
            problems.append("\(rule.id): \(rule.operation.rawValue) needs an id parameter in the path, or `idParam` naming the body field "
                            + "that holds the id")
        }
        for include in rule.include ?? [] where spec.entity(include.entity) == nil {
            problems.append("\(rule.id): included entity \(include.entity) is not defined")
        }
        return problems
    }

    /// Records are checked in dependency order against the state they will join.
    private static func recordProblems(_ proposed: [String: [StudioJSON]], nextSpec: StudioEnvironmentSpec,
                                       state: [String: [StudioJSON]]) -> [String] {
        var problems: [String] = []
        var nextState = state
        for (name, records) in proposed {
            guard nextSpec.entity(name) != nil else { problems.append("Records for undefined entity \(name)"); continue }
            nextState[name, default: []] += records
        }
        for (name, records) in proposed {
            guard let entity = nextSpec.entity(name) else { continue }
            var keys = Set((state[name] ?? []).compactMap { $0[entity.idField]?.identityKey })
            for record in records {
                problems += Self.problems(record: record, entity: entity, state: nextState, spec: nextSpec)
                if let key = record[entity.idField]?.identityKey, !keys.insert(key).inserted {
                    problems.append("\(name): id \(key) is used twice")
                }
            }
        }
        return problems
    }
}
