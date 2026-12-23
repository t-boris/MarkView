import Foundation

// MARK: - Connections

/// The far end of a simulated connection: the address it asked for, how, and from which side.
struct StudioChannelPeer: Sendable {
    var url: URL
    var transport: StudioChannelTransport
    /// `page` or `server`.
    var source: String
    /// The address as the log shows it.
    var shown: String
}

/// How a client message asked to be answered; rule messages without an event answer in that way.
enum StudioChannelReplyTarget {
    /// A Socket.IO emit with a callback.
    case socketAck(namespace: String, id: String)
    /// A Phoenix push, answered with `phx_reply`.
    case phoenix(joinRef: StudioJSON, ref: StudioJSON)
}

/// The five parts of a Phoenix message.
struct StudioPhoenixMessage {
    var joinRef = StudioJSON.null
    var ref = StudioJSON.null
    var topic: String
    var event: String
    var payload: StudioJSON
}

enum StudioChannelTransport: String, Sendable {
    case webSocket = "websocket"
    case eventSource = "sse"
    /// Engine.IO's HTTP long-polling.
    case polling
    /// A callback the page passed to the Electron preload bridge (REQ-016): it gets every message's data.
    case ipc

    var label: String {
        switch self {
        case .webSocket: return "WebSocket"
        case .eventSource: return "EventSource"
        case .polling: return "Socket.IO polling"
        case .ipc: return "IPC callback"
        }
    }
}

/// A write of the state, as channels and subscriptions see it.
struct StudioEntityChange: Equatable, Sendable {
    var entity: String
    var kind: StudioChannelWrite
    /// The record after the write (create, update).
    var record: StudioJSON?
    /// The record before it (update, delete).
    var old: StudioJSON?

    /// The writes between two states, by record id: new ids are created, changed records updated, missing ids deleted.
    static func diff(before: [String: [StudioJSON]], after: [String: [StudioJSON]], spec: StudioEnvironmentSpec) -> [StudioEntityChange] {
        var changes: [StudioEntityChange] = []
        for name in Set(before.keys).union(after.keys).sorted() {
            let old = before[name] ?? [], new = after[name] ?? []
            guard old != new else { continue }
            changes += writes(of: name, from: old, to: new, idField: spec.entity(name)?.idField ?? "id")
        }
        return changes
    }

    /// The writes that turn the records `old` of `entity` into `new`: created and updated ones in `new`'s order, then the deleted.
    private static func writes(of entity: String, from old: [StudioJSON], to new: [StudioJSON], idField: String) -> [StudioEntityChange] {
        var changes: [StudioEntityChange] = []
        let oldByID = Dictionary(old.compactMap { record in record[idField]?.identityKey.map { ($0, record) } }, uniquingKeysWith: { first, _ in first })
        var seen = Set<String>()
        for record in new {
            guard let id = record[idField]?.identityKey, seen.insert(id).inserted else { continue }
            guard let previous = oldByID[id] else {
                changes.append(StudioEntityChange(entity: entity, kind: .create, record: record, old: nil))
                continue
            }
            if previous != record { changes.append(StudioEntityChange(entity: entity, kind: .update, record: record, old: previous)) }
        }
        for record in old {
            guard let id = record[idField]?.identityKey, seen.insert(id).inserted else { continue }
            changes.append(StudioEntityChange(entity: entity, kind: .delete, record: nil, old: record))
        }
        return changes
    }
}

/// One open connection of a channel and what its protocol remembers.
struct StudioChannelConnection: Sendable {
    struct Join: Sendable {
        var joinRef: StudioJSON
        /// The client's `postgres_changes` bindings, each with the id the reply gave it.
        var bindings: [StudioJSON]
        var broadcastSelf: Bool
        var broadcastAck: Bool
    }

    struct Subscription: Sendable {
        var field: StudioGraphQLField
        var operation: StudioGraphQLOperation
        var fragments: [String: [StudioGraphQLSelection]]
        var variables: [String: StudioJSON]
    }

    let id: String
    let channelID: String
    let transport: StudioChannelTransport
    /// `page` or `server`.
    let source: String
    let url: URL
    let shown: String
    var parameters: [String: String]
    var subprotocol: String?
    // Socket.IO
    var sid = ""
    var namespaces: Set<String> = []
    var outbox: [String] = []
    // Phoenix
    var joins: [String: Join] = [:]
    var arrays = false
    // GraphQL over WebSocket
    var subscriptions: [String: Subscription] = [:]
    var legacyGraphQL = false
    var received = 0
}
