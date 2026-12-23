import Foundation

extension StudioChannelHub {
    // MARK: GraphQL over WebSocket

    private static let keepAliveTypes: Set<String> = ["ping", "pong", "ka"]

    nonisolated private static func graphQLFrame(_ object: [String: StudioJSON]) -> StudioChannelFrame { .text(StudioJSON.object(object).text) }

    func graphQL(_ channel: StudioChannel, id: String, text: String) -> [StudioChannelFrame] {
        guard let message = StudioJSON(text: text), let type = message["type"]?.stringValue,
              let connection = connections[id] else { return [] }
        let legacy = connection.legacyGraphQL
        let operationID = message["id"].flatMap(\.identityKey) ?? ""
        if !Self.keepAliveTypes.contains(type) { logMessage(id, "→", message) }
        switch type {
        case "connection_init":
            let acknowledged = Self.graphQLFrame(["type": .string("connection_ack")])
            return legacy ? [acknowledged, Self.graphQLFrame(["type": .string("ka")])] : [acknowledged]
        case "ping":
            return [Self.graphQLFrame(["type": .string("pong")])]
        case "pong", "ka":
            return []
        case "connection_terminate":
            close(id: id, code: 1000)
            return [.close(code: 1000, reason: "")]
        case "complete", "stop":
            return graphQLStop(id, operationID: operationID, legacy: legacy)
        case "subscribe", "start":
            return graphQLStart(connection, operationID: operationID, payload: message["payload"] ?? .null)
        default:
            return answer(channel, id: id, message: message, values: [:]).frames
        }
    }

    private func graphQLStop(_ id: String, operationID: String, legacy: Bool) -> [StudioChannelFrame] {
        connections[id]?.subscriptions[operationID] = nil
        return legacy ? [Self.graphQLFrame(["type": .string("complete"), "id": .string(operationID)])] : []
    }

    nonisolated private static func graphQLError(_ text: String, operationID: String, legacy: Bool) -> StudioChannelFrame {
        let errors = StudioJSON.array([StudioGraphQLExecutor.error(text)])
        return graphQLFrame(["type": .string("error"), "id": .string(operationID), "payload": legacy ? .object(["errors": errors]) : errors])
    }

    /// A subscription waits for writes of the state; a query or mutation is answered and completed at once.
    private func graphQLStart(_ connection: StudioChannelConnection, operationID: String, payload: StudioJSON) -> [StudioChannelFrame] {
        let parsed = StudioGraphQLRequest.parse(payload["query"]?.stringValue ?? "", variables: payload["variables"],
                                                operationName: payload["operationName"]?.stringValue)
        switch parsed {
        case .failure(let failure):
            return [Self.graphQLError(failure.message, operationID: operationID, legacy: connection.legacyGraphQL)]
        case .success(let request) where request.operation.kind == .subscription:
            return subscribe(connection, operationID: operationID, to: request)
        case .success:
            let result = environment.graphQL(StudioChannelRoute.httpURL(connection.url), payload)
            let next = connection.legacyGraphQL ? "data" : "next"
            let frames = [Self.graphQLFrame(["type": .string(next), "id": .string(operationID), "payload": result]),
                          Self.graphQLFrame(["type": .string("complete"), "id": .string(operationID)])]
            frames.forEach { logFrame(connection.id, $0) }
            return frames
        }
    }

    /// Registers each root field a simulation rule answers; returns the errors for the others.
    private func subscribe(_ connection: StudioChannelConnection, operationID: String, to request: StudioGraphQLRequest) -> [StudioChannelFrame] {
        let url = StudioChannelRoute.httpURL(connection.url)
        var frames: [StudioChannelFrame] = []
        for field in request.rootFields where !field.name.hasPrefix("__") {
            guard let operation = subscriptionOperation(field.name, at: url) else {
                environment.log("\(connection.shown) · \(connection.source) · no simulation rule answers the subscription \(field.name)", true)
                frames.append(Self.graphQLError("MarkView UI Studio has no simulation rule for the subscription \(field.name)",
                                                operationID: operationID, legacy: connection.legacyGraphQL))
                continue
            }
            connections[connection.id]?.subscriptions[operationID] = StudioChannelConnection.Subscription(
                field: field, operation: operation, fragments: request.document.fragments, variables: request.resolvedVariables)
        }
        return frames
    }

    /// The subscription rule of `field` at `url`, else the first one of that field anywhere.
    private func subscriptionOperation(_ field: String, at url: URL) -> StudioGraphQLOperation? {
        let operations = (environment.spec().graphQL ?? []).filter { $0.isUsable && $0.kind == .subscription && $0.field == field }
        return operations.first { operation in
            let (ruleOrigin, path) = StudioRoute.split(StudioChannelRoute.httpPattern(operation.path))
            if let ruleOrigin, ruleOrigin != StudioChannelRoute.origin(of: url) { return false }
            return StudioRoute.match(pattern: path, path: url.path.isEmpty ? "/" : url.path) != nil
        } ?? operations.first
    }
}
