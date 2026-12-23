import Foundation

extension StudioChannelHub {
    // MARK: Entity links and subscriptions

    /// Writes of the state, from any request: the channels' links and the GraphQL subscriptions push them.
    func entitiesChanged(_ changes: [StudioEntityChange]) {
        guard !changes.isEmpty, !connections.isEmpty else { return }
        for change in changes {
            let values: [String: StudioJSON] = [
                "record": change.record ?? .null, "old": change.old ?? .null, "entity": .string(change.entity),
                "event": .string(change.kind.rawValue), "type": .string(Self.sqlType(change.kind)),
            ]
            for id in connections.keys.sorted() { push(change, values: values, to: id) }
        }
    }

    /// What one write pushes to one connection.
    private func push(_ change: StudioEntityChange, values: [String: StudioJSON], to id: String) {
        guard let connection = connections[id], let channel = channel(connection) else { return }
        var templated = false
        for link in channel.links where link.entity == change.entity && link.on.contains(change.kind) {
            if let message = link.message {
                templated = true
                push(id, messages([message], to: id, values: values))
            } else if channel.wire == .phoenix {
                templated = true
                push(id, postgresChanges(id, change, table: link.table ?? change.entity))
            }
        }
        if channel.wire == .phoenix, !templated, !channel.links.contains(where: { $0.entity == change.entity }) {
            push(id, postgresChanges(id, change, table: change.entity))
        }
        if channel.wire == .graphqlWS { push(id, subscriptionFrames(id, change)) }
    }

    nonisolated static func sqlType(_ kind: StudioChannelWrite) -> String {
        switch kind {
        case .create: return "INSERT"
        case .update: return "UPDATE"
        case .delete: return "DELETE"
        }
    }

    /// Supabase's `postgres_changes` for each topic of the connection that subscribed to `table` and to this kind of write.
    private func postgresChanges(_ id: String, _ change: StudioEntityChange, table: String) -> [StudioChannelFrame] {
        guard let connection = connections[id] else { return [] }
        let type = Self.sqlType(change.kind)
        var frames: [StudioChannelFrame] = []
        for topic in connection.joins.keys.sorted() {
            guard let join = connection.joins[topic] else { continue }
            let record = change.record ?? change.old ?? .null
            let matching = join.bindings.filter { Self.binding($0, wants: type, of: table, record: record) }
            guard !matching.isEmpty else { continue }
            let schema = matching.first?["schema"]?.stringValue ?? "public"
            var data: [String: StudioJSON] = [
                "schema": .string(schema == "*" ? "public" : schema), "table": .string(table), "type": .string(type), "columns": .array([]),
                "commit_timestamp": .string(ISO8601DateFormatter().string(from: environment.now())), "errors": .null,
            ]
            if let record = change.record { data["record"] = record }
            if let old = change.old { data["old_record"] = old }
            let payload = StudioJSON.object(["ids": .array(matching.compactMap { $0["id"] }), "data": .object(data)])
            frames.append(phoenixFrame(id, StudioPhoenixMessage(joinRef: join.joinRef, topic: topic, event: "postgres_changes", payload: payload)))
        }
        frames.forEach { logFrame(id, $0) }
        return frames
    }

    /// Whether a `postgres_changes` binding subscribed to this kind of write of this record of `table`.
    nonisolated private static func binding(_ binding: StudioJSON, wants type: String, of table: String, record: StudioJSON) -> Bool {
        let event = binding["event"]?.stringValue ?? "*"
        let wantedTable = binding["table"]?.stringValue ?? "*"
        guard event == "*" || event.uppercased() == type, wantedTable == "*" || wantedTable == table else { return false }
        return filter(binding["filter"]?.stringValue, passes: record)
    }

    /// A Supabase filter: `column=eq.value`, `neq`, `in.(a,b)`; others pass.
    nonisolated static func filter(_ filter: String?, passes record: StudioJSON) -> Bool {
        guard let filter, let equals = filter.firstIndex(of: "=") else { return true }
        let column = String(filter[..<equals])
        let rest = filter[filter.index(after: equals)...]
        guard let dot = rest.firstIndex(of: ".") else { return true }
        let op = String(rest[..<dot]), value = String(rest[rest.index(after: dot)...])
        let actual = record[column]?.identityKey
        switch op {
        case "eq": return actual == value
        case "neq": return actual != value
        case "in": return value.trimmingCharacters(in: CharacterSet(charactersIn: "()")).split(separator: ",").map(String.init).contains(actual ?? "\u{0}")
        default: return true
        }
    }

    private func subscriptionFrames(_ id: String, _ change: StudioEntityChange) -> [StudioChannelFrame] {
        guard let connection = connections[id] else { return [] }
        var frames: [StudioChannelFrame] = []
        let spec = environment.spec()
        for (operationID, subscription) in connection.subscriptions.sorted(by: { $0.key < $1.key }) {
            let operation = subscription.operation
            guard operation.entity == change.entity, (operation.on ?? StudioChannelWrite.allCases).contains(change.kind) else { continue }
            let state = environment.state()
            let value: StudioJSON = operation.action == .list ? .array(state[change.entity] ?? []) : (change.record ?? change.old ?? .null)
            let context = StudioGraphQLExecutor.Context(spec: spec, state: state, fragments: subscription.fragments, variables: subscription.variables)
            let type = operation.typeName ?? StudioGraphQLExecutor.typeName(entity: change.entity)
            let shape = StudioGraphQLExecutor.Shape(type: type, entity: change.entity)
            let projected = StudioGraphQLExecutor.project(value, subscription.field.selections, as: shape, context: context)
            let payload = StudioJSON.object(["data": .object([subscription.field.responseKey: projected])])
            frames.append(.text(StudioJSON.object(["type": .string(connection.legacyGraphQL ? "data" : "next"), "id": .string(operationID),
                                                   "payload": payload]).text))
        }
        frames.forEach { logFrame(id, $0) }
        return frames
    }
}
