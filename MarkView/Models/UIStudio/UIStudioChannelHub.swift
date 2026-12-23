import Foundation

/// The session's simulated channels (REQ-015): connections of the page (through the bridge) and of the development server
/// (through the gateway), answered by the channel rules over the scenario state. Each connection has a sink that carries
/// frames the session pushes on its own (timers, broadcasts, entity links, subscriptions); a client message is answered
/// with the frames `receive` returns. Every open, close and message is logged, redacted and bounded.
@MainActor
final class StudioChannelHub {
    typealias Sink = ([StudioChannelFrame]) -> Void

    nonisolated static let maxConnections = 64
    /// IPC callbacks waiting for a channel (REQ-016).
    nonisolated static let maxListeners = 200
    nonisolated static let maxMessage = 1_000_000
    nonisolated static let maxMessagesPerConnection = 20_000
    nonisolated static let minEveryMs = 250
    nonisolated static let maxEventCount = 1_000
    nonisolated static let pingInterval = 25_000
    nonisolated static let pingTimeout = 20_000

    struct Environment {
        var spec: () -> StudioEnvironmentSpec
        var state: () -> [String: [StudioJSON]]
        var appOrigin: () -> String?
        /// A write of the state through the simulation (`StudioSimulator.perform`).
        var perform: (StudioRule.Operation, String, String?, StudioJSON) -> StudioSimResponse
        /// A GraphQL query or mutation (`{query, variables, operationName}`) answered by the simulation at `url`: `{data, errors}`.
        var graphQL: (URL, StudioJSON) -> StudioJSON
        var redact: (StudioJSON) -> StudioJSON
        var log: (String, Bool) -> Void
        var now: () -> Date = Date.init
    }

    enum Opening: Equatable {
        case accepted(protocol: String?, frames: [StudioChannelFrame])
        /// No channel rule answers the URL yet.
        case unknown(contract: String)
        case refused(String)
    }

    var environment: Environment
    /// The stored state below is written only by the hub and its protocol extensions.
    var connections: [String: StudioChannelConnection] = [:]
    var sinks: [String: Sink] = [:]
    var timers: [String: [Task<Void, Never>]] = [:]
    var waiting: [String: (StudioSimResponse) -> Void] = [:]
    /// Connections waiting for a channel to answer their address, by id (`listen`).
    private var listeners: [String: Listener] = [:]
    var sequence = 0

    private struct Listener {
        var peer: StudioChannelPeer
        var sink: Sink
    }

    init(environment: Environment) {
        self.environment = environment
    }

    var channels: [StudioChannel] { (environment.spec().channels ?? []).filter(\.isUsable) }

    func channel(for url: URL) -> (StudioChannel, [String: String])? {
        StudioChannelRoute.channel(for: url, in: channels, appOrigin: environment.appOrigin())
    }

    func channel(_ connection: StudioChannelConnection) -> StudioChannel? {
        channels.first { $0.id == connection.channelID }
    }

    // MARK: Open, receive, close

    /// Opens connection `id` to the peer's address when a channel answers it.
    func open(id: String, peer: StudioChannelPeer, protocols: [String], sink: @escaping Sink) -> Opening {
        guard connections[id] == nil else { return .refused("The connection is already open.") }
        guard connections.count < Self.maxConnections else { return .refused("More than \(Self.maxConnections) simulated connections are open.") }
        guard let (channel, parameters) = channel(for: peer.url) else {
            return .unknown(contract: StudioChannelRoute.contract(peer.transport, url: peer.url, appOrigin: environment.appOrigin()))
        }
        var connection = StudioChannelConnection(id: id, channelID: channel.id, transport: peer.transport, source: peer.source, url: peer.url,
                                                 shown: peer.shown, parameters: parameters)
        connection.sid = Self.randomID(20)
        negotiate(&connection, wire: channel.wire, protocols: protocols)
        connections[id] = connection
        sinks[id] = sink
        environment.log("\(peer.transport.label) \(peer.shown) · \(peer.source) · open · \(channel.wire.rawValue) channel \(channel.id)", false)
        let frames = greet(connection, on: channel)
        schedule(channel.events, for: id)
        return .accepted(protocol: connection.subprotocol, frames: frames)
    }

    /// What the connection's protocol settles when it opens: the subprotocol and the message format.
    private func negotiate(_ connection: inout StudioChannelConnection, wire: StudioChannel.Wire, protocols: [String]) {
        switch wire {
        case .graphqlWS:
            connection.subprotocol = protocols.first { $0 == "graphql-transport-ws" } ?? protocols.first { $0 == "graphql-ws" } ?? protocols.first
            connection.legacyGraphQL = connection.subprotocol == "graphql-ws"
        case .phoenix:
            let items = URLComponents(url: connection.url, resolvingAgainstBaseURL: false)?.queryItems
            connection.arrays = items?.first { $0.name == "vsn" }?.value?.hasPrefix("2") == true
            connection.subprotocol = protocols.first
        default:
            connection.subprotocol = protocols.first
        }
    }

    /// The frames the server side sends first, before the client says anything.
    private func greet(_ connection: StudioChannelConnection, on channel: StudioChannel) -> [StudioChannelFrame] {
        switch channel.wire {
        case .raw:
            return messages(channel.onConnect, to: connection.id, values: [:])
        case .socketio:
            let frames: [StudioChannelFrame] = connection.transport != .polling ? [.text("0" + Self.engineOpen(connection.sid))] : []
            startPinging(connection.id)
            return frames
        case .phoenix, .graphqlWS:
            return []
        }
    }

    /// Opens connection `id` like `open`, or keeps it waiting while no channel answers its address. A callback of the
    /// Electron preload bridge (REQ-016) is the page's own function: it is never refused or prepared, and it gets what a
    /// channel registered later pushes (`openListeners`).
    func listen(id: String, peer: StudioChannelPeer, sink: @escaping Sink) -> Opening {
        guard listeners[id] == nil else { return .refused("The connection is already open.") }
        let opening = open(id: id, peer: peer, protocols: [], sink: sink)
        guard case .unknown = opening else { return opening }
        guard listeners.count < Self.maxListeners else { return .refused("More than \(Self.maxListeners) callbacks wait for a simulated channel.") }
        listeners[id] = Listener(peer: peer, sink: sink)
        environment.log("\(peer.transport.label) \(peer.shown) · \(peer.source) · listening: no simulated channel pushes to it yet", false)
        return .accepted(protocol: nil, frames: [])
    }

    /// Opens the waiting connections a channel answers now (after rules were registered); what the channel sends when one
    /// opens goes through its sink.
    func openListeners() {
        for (id, listener) in listeners.sorted(by: { $0.key < $1.key }) where channel(for: listener.peer.url) != nil {
            listeners[id] = nil
            let opening = open(id: id, peer: listener.peer, protocols: [], sink: listener.sink)
            if case .accepted(_, let frames) = opening, !frames.isEmpty { listener.sink(frames) }
        }
    }

    /// A text message of the client; returns the frames that answer it on the same connection.
    func receive(id: String, text: String) -> [StudioChannelFrame] {
        guard var connection = connections[id], let channel = channel(connection) else { return [] }
        connection.received += 1
        connections[id] = connection
        if text.utf8.count > Self.maxMessage { return closing(id, code: 1009, reason: "The message is larger than \(Self.maxMessage) bytes.") }
        if connection.received > Self.maxMessagesPerConnection { return closing(id, code: 1008, reason: "Too many messages on one connection.") }
        switch channel.wire {
        case .raw:
            logMessage(id, "→", StudioJSON(text: text) ?? .string(text))
            return answer(channel, id: id, message: StudioJSON(text: text) ?? .string(text), values: [:]).frames
        case .socketio:
            return engineIO(channel, id: id, packet: text)
        case .phoenix:
            return phoenix(channel, id: id, text: text)
        case .graphqlWS:
            return graphQL(channel, id: id, text: text)
        }
    }

    /// A binary message: kept as base64 under `binary` for raw channels; other protocols here are text only.
    func receive(id: String, binary: Data) -> [StudioChannelFrame] {
        guard let connection = connections[id], let channel = channel(connection) else { return [] }
        guard binary.count <= Self.maxMessage else { return closing(id, code: 1009, reason: "The message is larger than \(Self.maxMessage) bytes.") }
        guard channel.wire == .raw else {
            environment.log("\(connection.shown) · \(connection.source) · a binary message (\(binary.count) bytes) on a \(channel.wire.rawValue) channel is not simulated", true)
            return []
        }
        let message = StudioJSON.object(["binary": .string(binary.base64EncodedString()), "size": .number(Double(binary.count))])
        environment.log("\(connection.shown) · \(connection.source) · → binary message (\(binary.count) bytes)", false)
        return answer(channel, id: id, message: message, values: [:]).frames
    }

    /// The client closed the connection (or went away).
    func close(id: String, code: Int?) {
        if let listener = listeners.removeValue(forKey: id) {
            environment.log("\(listener.peer.shown) · \(listener.peer.source) · closed", false)
            return
        }
        guard let connection = connections.removeValue(forKey: id) else { return }
        sinks[id] = nil
        timers.removeValue(forKey: id)?.forEach { $0.cancel() }
        waiting.removeValue(forKey: id)?(Self.plain(200, "1"))
        environment.log("\(connection.shown) · \(connection.source) · closed\(code.map { " \($0)" } ?? "")", false)
    }

    /// The session closes connections: a new page (no frame is sent, the page is gone) or a Reset (a close frame, so the
    /// client connects again and gets the new baseline).
    func closeAll(source: String? = nil, code: Int? = nil, reason: String = "") {
        listeners = listeners.filter { source != nil && $0.value.peer.source != source }
        for (id, connection) in connections where source == nil || connection.source == source {
            if let code { sinks[id]?([.close(code: code, reason: reason)]) }
            close(id: id, code: code)
        }
    }

    private func closing(_ id: String, code: Int, reason: String) -> [StudioChannelFrame] {
        let shown = connections[id]?.shown ?? id
        environment.log("\(shown) · closed by MarkView \(code): \(reason)", true)
        close(id: id, code: code)
        return [.close(code: code, reason: reason)]
    }

    // MARK: Helpers

    nonisolated static func randomID(_ length: Int) -> String {
        let alphabet = Array("abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789")
        return String((0..<length).map { _ in alphabet[Int.random(in: 0..<alphabet.count)] })
    }
}
