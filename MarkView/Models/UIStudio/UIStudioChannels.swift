import Foundation

// MARK: - Channel rules (REQ-015)

/// The writes of an entity a channel rule reacts to or makes.
enum StudioChannelWrite: String, Codable, Hashable, Sendable, CaseIterable {
    case create, update, delete

    var operation: StudioRule.Operation {
        switch self {
        case .create: return .create
        case .update: return .update
        case .delete: return .delete
        }
    }
}

/// A simulated real-time channel: a WebSocket, an EventSource stream or a Socket.IO connection of the page or of the
/// development server, answered from the same scenario state as the REST rules. Declarative, never code an agent wrote.
struct StudioChannel: Codable, Hashable, Identifiable, Sendable {
    /// How messages are framed on the connection.
    enum Wire: String, Codable, Sendable, CaseIterable {
        /// JSON or text messages as they are (and server-sent events).
        case raw
        /// Socket.IO v4 over Engine.IO v4, on a WebSocket or HTTP long-polling.
        case socketio
        /// Phoenix channels, as Supabase Realtime uses them (`phx_join`, heartbeats, `postgres_changes`, broadcast).
        case phoenix
        /// GraphQL over WebSocket: `graphql-transport-ws` (graphql-ws) and the older `graphql-ws` (subscriptions-transport-ws).
        case graphqlWS = "graphql-ws"
    }

    var id: String
    /// A path on the application's origin (`/socket`, `/socket.io`, `:name` and `*` allowed) or a full URL
    /// (`wss://abc.supabase.co/realtime/v1/websocket`); ws/wss and http/https name the same service.
    var path: String
    var wire = Wire.raw
    /// Sent when the connection opens (Socket.IO: when a namespace connects; Phoenix: when a topic is joined).
    var onConnect: [StudioChannelMessage] = []
    /// Answers to what the client sends: the first rule whose `match` fits.
    var onMessage: [StudioChannelReply] = []
    /// Pushed after a delay, once or repeatedly, while the connection is open.
    var events: [StudioChannelEvent] = []
    /// Pushed when an entity is written by any request (REST, GraphQL or a channel message).
    var links: [StudioChannelLink] = []
    var evidence: [StudioEvidence] = []
    var origin = StudioRule.Origin.agent

    enum CodingKeys: String, CodingKey {
        case id, path, wire = "protocol", onConnect, onMessage, events, links, evidence, origin
    }

    var isUsable: Bool { !id.isEmpty && !path.isEmpty }
}

/// One message a channel sends. `data` is JSON (sent as JSON text) or a string (sent as it is); `{{name}}` placeholders
/// take the values of the moment: `record`, `old`, `message`, `type`, `entity`, `params`, `query`, `now`, `uuid`, `seq`.
struct StudioChannelMessage: Codable, Hashable, Sendable {
    /// Socket.IO event name (`data` is its one argument, or the acknowledgement's), Phoenix event or SSE event type;
    /// plain WebSocket messages have none.
    var event: String? = nil
    /// Phoenix topic (`realtime:public:messages`) or Socket.IO namespace (`/chat`); nil: the connection's own.
    var topic: String? = nil
    var data = StudioJSON.null
    var delayMs: Int? = nil
}

/// An answer to a client message.
struct StudioChannelReply: Codable, Hashable, Sendable {
    /// Fields of the client's message by dotted path (`type`, `payload.event`) and their values; `"*"` is any value. Empty:
    /// every message. Socket.IO messages read as `{event, data, args, topic}`, Phoenix ones as `{topic, event, payload}`.
    var match: [String: StudioJSON] = [:]
    /// Sent back to the client (Socket.IO: the acknowledgement when it asked for one and the message has no event).
    var reply: [StudioChannelMessage] = []
    /// Sent to every other connection of the channel.
    var broadcast: [StudioChannelMessage] = []
    /// A message that writes the state: the entity and the write.
    var entity: String? = nil
    var operation: StudioChannelWrite? = nil
    /// Where the record is in the message (dotted path); default `data`, then `payload`, then the message itself.
    var recordPath: String? = nil
}

/// A message pushed on a timer while a connection is open.
struct StudioChannelEvent: Codable, Hashable, Sendable {
    var afterMs = 0
    /// Repeats every `everyMs` (at least 250) up to `count` times (at most 1,000).
    var everyMs: Int? = nil
    var count: Int? = nil
    var message = StudioChannelMessage()
}

/// A write of an entity pushed to the channel's connections.
struct StudioChannelLink: Codable, Hashable, Sendable {
    var entity: String
    var on: [StudioChannelWrite] = StudioChannelWrite.allCases
    /// The message pushed; nil on a Phoenix channel: Supabase's `postgres_changes` to the topics subscribed to the table.
    var message: StudioChannelMessage? = nil
    /// The table name in `postgres_changes` (default: the entity).
    var table: String? = nil
}

/// Lenient, because one damaged rule must not make environment.json unreadable: unknown values fall back to defaults,
/// damaged list elements are left out, and a channel without an id or a path is ignored where channels are used.
extension StudioChannel {
    init(from decoder: Decoder) throws {
        let read = StudioLenient<CodingKeys>(decoder)
        id = read.value(.id) ?? ""
        path = read.value(.path) ?? ""
        wire = read.value(.wire) ?? .raw
        onConnect = read.list(.onConnect)
        onMessage = read.list(.onMessage)
        events = read.list(.events)
        links = read.list(.links)
        evidence = read.list(.evidence)
        origin = read.value(.origin) ?? .agent
    }
}

extension StudioChannelMessage {
    private enum Keys: String, CodingKey { case event, topic, data, delayMs }

    init(from decoder: Decoder) throws {
        let read = StudioLenient<Keys>(decoder)
        guard read.isObject else { throw StudioLenientError.notAnObject }
        event = read.value(.event)
        topic = read.value(.topic)
        data = read.value(.data) ?? .null
        delayMs = read.value(.delayMs)
    }
}

extension StudioChannelReply {
    private enum Keys: String, CodingKey { case match, reply, broadcast, entity, operation, recordPath }

    init(from decoder: Decoder) throws {
        let read = StudioLenient<Keys>(decoder)
        guard read.isObject else { throw StudioLenientError.notAnObject }
        match = read.value(.match) ?? [:]
        reply = read.list(.reply)
        broadcast = read.list(.broadcast)
        entity = read.value(.entity)
        operation = read.value(.operation)
        recordPath = read.value(.recordPath)
    }
}

extension StudioChannelEvent {
    private enum Keys: String, CodingKey { case afterMs, everyMs, count, message }

    init(from decoder: Decoder) throws {
        let read = StudioLenient<Keys>(decoder)
        guard read.isObject else { throw StudioLenientError.notAnObject }
        afterMs = read.value(.afterMs) ?? 0
        everyMs = read.value(.everyMs)
        count = read.value(.count)
        message = read.value(.message) ?? StudioChannelMessage()
    }
}

extension StudioChannelLink {
    private enum Keys: String, CodingKey { case entity, on, message, table }

    init(from decoder: Decoder) throws {
        let read = StudioLenient<Keys>(decoder)
        guard read.isObject else { throw StudioLenientError.notAnObject }
        entity = read.value(.entity) ?? ""
        let given: [StudioChannelWrite] = read.list(.on)
        on = given.isEmpty ? StudioChannelWrite.allCases : given
        message = read.value(.message)
        table = read.value(.table)
    }
}

// MARK: - Templates and matching

enum StudioChannelTemplate {
    /// `template` with its `{{path}}` placeholders filled from `values`. A string that is one placeholder takes the value
    /// itself (an object stays an object); placeholders inside a longer string are written as text.
    static func fill(_ template: StudioJSON, _ values: [String: StudioJSON]) -> StudioJSON {
        switch template {
        case .string(let text):
            guard text.contains("{{") else { return template }
            let trimmed = text.trimmingCharacters(in: .whitespaces)
            if trimmed.hasPrefix("{{"), trimmed.hasSuffix("}}"), trimmed.dropFirst(2).dropLast(2).contains("{{") == false {
                return lookup(String(trimmed.dropFirst(2).dropLast(2)).trimmingCharacters(in: .whitespaces), values) ?? .null
            }
            guard let expression = try? NSRegularExpression(pattern: #"\{\{\s*([A-Za-z0-9_.\-]+)\s*\}\}"#) else { return template }
            var result = text
            for match in expression.matches(in: text, range: NSRange(text.startIndex..., in: text)).reversed() {
                guard let whole = Range(match.range, in: result), let name = Range(match.range(at: 1), in: text) else { continue }
                result.replaceSubrange(whole, with: lookup(String(text[name]), values).map(plain) ?? "")
            }
            return .string(result)
        case .array(let items):
            return .array(items.map { fill($0, values) })
        case .object(let fields):
            return .object(fields.mapValues { fill($0, values) })
        default:
            return template
        }
    }

    /// The value at a dotted path: `record.title`, `message.payload.0`.
    static func lookup(_ path: String, _ values: [String: StudioJSON]) -> StudioJSON? {
        let parts = path.split(separator: ".").map(String.init)
        guard let first = parts.first, let start = values[first] else { return nil }
        return value(at: parts.dropFirst(), in: start)
    }

    static func value<Parts: Sequence>(at parts: Parts, in json: StudioJSON) -> StudioJSON? where Parts.Element == String {
        var current = json
        for part in parts {
            if let array = current.arrayValue, let index = Int(part) {
                guard index >= 0, index < array.count else { return nil }
                current = array[index]
            } else if let next = current[part] {
                current = next
            } else {
                return nil
            }
        }
        return current
    }

    /// A value as text: a string as it is, anything else as JSON.
    static func plain(_ value: StudioJSON) -> String {
        if case .string(let text) = value { return text }
        return value.text
    }

    /// Whether `message` has every field of `match` (`"*"`: any value). A text message matches on `text`.
    static func matches(_ match: [String: StudioJSON], _ message: StudioJSON) -> Bool {
        match.allSatisfy { path, expected in
            let found: StudioJSON?
            if case .string = message, path == "text" { found = message } else { found = value(at: path.split(separator: ".").map(String.init), in: message) }
            guard let found else { return false }
            if expected == .string("*") { return true }
            return found == expected || (found.identityKey != nil && found.identityKey == expected.identityKey)
        }
    }
}

/// Where channels and GraphQL endpoints are, in the same terms as REST rules.
enum StudioChannelRoute {
    /// ws → http and wss → https, so a channel and a REST rule name a service the same way.
    static func httpURL(_ url: URL) -> URL {
        guard var components = URLComponents(url: url, resolvingAgainstBaseURL: false), let scheme = components.scheme?.lowercased() else { return url }
        if scheme == "ws" { components.scheme = "http" } else if scheme == "wss" { components.scheme = "https" }
        return components.url ?? url
    }

    static func httpPattern(_ pattern: String) -> String {
        let lowered = pattern.lowercased()
        if lowered.hasPrefix("ws://") { return "http://" + pattern.dropFirst(5) }
        if lowered.hasPrefix("wss://") { return "https://" + pattern.dropFirst(6) }
        return pattern
    }

    /// `scheme://host[:port]` of an http(s) or ws(s) URL, as http(s).
    static func origin(of url: URL) -> String? {
        let url = httpURL(url)
        return url.scheme.flatMap { scheme in url.host.map { "\(scheme)://\($0)" + (url.port.map { ":\($0)" } ?? "") } }
    }

    /// The most specific usable channel at `url`, with its path parameters.
    static func channel(for url: URL, in channels: [StudioChannel], appOrigin: String?) -> (StudioChannel, [String: String])? {
        let origin = origin(of: url)
        let path = url.path.isEmpty ? "/" : url.path
        let candidates = channels.compactMap { channel -> (StudioChannel, [String: String])? in
            guard channel.isUsable else { return nil }
            let (ruleOrigin, pattern) = StudioRoute.split(httpPattern(channel.path))
            if let ruleOrigin { guard ruleOrigin == origin else { return nil } } else if appOrigin != nil, origin != appOrigin { return nil }
            return StudioRoute.match(pattern: pattern, path: path).map { (channel, $0) }
        }
        return candidates.max { StudioRoute.specificity($0.0.path) < StudioRoute.specificity($1.0.path) }
    }

    /// The contract of a channel nobody answers yet: `WS /socket`, `SSE https://api.example.com/events`,
    /// `ON http://electron.ipc/desk/settings/onDocumentApplied`.
    static func contract(_ transport: StudioChannelTransport, url: URL, appOrigin: String?) -> String {
        let method = transport == .eventSource ? "SSE" : transport == .ipc ? "ON" : "WS"
        return StudioRoute.contractKey(method: method, url: httpURL(url), appOrigin: appOrigin)
    }
}
