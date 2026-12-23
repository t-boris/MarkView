import Foundation

extension StudioChannelHub {
    // MARK: Messages

    private func baseValues(_ id: String, extra: [String: StudioJSON]) -> [String: StudioJSON] {
        sequence += 1
        var values: [String: StudioJSON] = [
            "now": .string(ISO8601DateFormatter().string(from: environment.now())), "uuid": .string(UUID().uuidString.lowercased()),
            "seq": .number(Double(sequence)),
        ]
        if let connection = connections[id] {
            values["connection"] = .string(connection.id)
            values["sid"] = .string(connection.sid)
            values["params"] = .object(connection.parameters.mapValues { .string($0) })
            let items = URLComponents(url: connection.url, resolvingAgainstBaseURL: false)?.queryItems ?? []
            values["query"] = .object(Dictionary(items.map { ($0.name, StudioJSON.string($0.value ?? "")) }, uniquingKeysWith: { first, _ in first }))
        }
        return values.merging(extra) { _, new in new }
    }

    /// The frames of `messages` for connection `id`; delayed ones are pushed later through its sink.
    func messages(_ messages: [StudioChannelMessage], to id: String, values extra: [String: StudioJSON],
                  target: StudioChannelReplyTarget? = nil) -> [StudioChannelFrame] {
        var now: [StudioChannelFrame] = []
        var ackUsed = false
        for message in messages {
            let values = baseValues(id, extra: extra)
            var filled = message
            filled.data = StudioChannelTemplate.fill(message.data, values)
            filled.topic = message.topic.map { StudioChannelTemplate.plain(StudioChannelTemplate.fill(.string($0), values)) }
            var frames: [StudioChannelFrame]
            switch target {
            case .socketAck(let namespace, let ackID)? where !ackUsed && message.event == nil:
                ackUsed = true
                frames = [.text("43" + Self.namespacePrefix(namespace) + ackID + StudioJSON.array(filled.data.isNull ? [] : [filled.data]).text)]
            case .phoenix(let joinRef, let ref)? where message.event == nil && channelWire(id) == .phoenix:
                let reply = StudioPhoenixMessage(joinRef: joinRef, ref: ref, topic: filled.topic ?? extra["topic"]?.stringValue ?? "phoenix",
                                                 event: "phx_reply", payload: .object(["status": .string("ok"), "response": filled.data]))
                frames = [phoenixFrame(id, reply)]
            default:
                frames = encode(filled, for: id, defaultTopic: extra["topic"]?.stringValue)
            }
            if let delay = message.delayMs, delay > 0 {
                later(id, frames, delayMs: delay)
            } else {
                now += frames
            }
        }
        for frame in now { logFrame(id, frame) }
        return now
    }

    private func channelWire(_ id: String) -> StudioChannel.Wire? { connections[id].flatMap(channel)?.wire }

    /// A filled message in the connection's protocol.
    private func encode(_ message: StudioChannelMessage, for id: String, defaultTopic: String?) -> [StudioChannelFrame] {
        guard let connection = connections[id], let wire = channel(connection)?.wire else { return [] }
        switch wire {
        case .raw, .graphqlWS:
            // A raw WebSocket's `binary` event carries base64 bytes, sent as a binary message.
            if wire == .raw, connection.transport == .webSocket, message.event == "binary",
               let data = message.data.stringValue.flatMap({ Data(base64Encoded: $0) }) {
                return [.binary(data)]
            }
            let text = StudioChannelTemplate.plain(message.data)
            return [connection.transport == .eventSource ? .event(name: message.event, data: text, id: nil) : .text(text)]
        case .socketio:
            let namespace = message.topic ?? defaultTopic ?? "/"
            // Nothing reaches a namespace before the client connects it.
            guard connection.namespaces.contains(namespace) else { return [] }
            let arguments = message.data.isNull ? [] : [message.data]
            return [.text("42" + Self.namespacePrefix(namespace) + StudioJSON.array([.string(message.event ?? "message")] + arguments).text)]
        case .phoenix:
            let topics = message.topic.map { [$0] } ?? defaultTopic.map { [$0] } ?? Array(connection.joins.keys).sorted()
            return topics.map { topic in
                phoenixFrame(id, StudioPhoenixMessage(joinRef: connection.joins[topic]?.joinRef ?? .null, topic: topic,
                                                      event: message.event ?? "broadcast", payload: message.data))
            }
        }
    }

    /// The first `onMessage` rule that fits `message`: its write, its broadcast and the frames of its reply.
    func answer(_ channel: StudioChannel, id: String, message: StudioJSON, values extra: [String: StudioJSON],
                target: StudioChannelReplyTarget? = nil) -> (frames: [StudioChannelFrame], matched: Bool) {
        guard let rule = channel.onMessage.first(where: { StudioChannelTemplate.matches($0.match, message) }) else {
            let shown = connections[id]?.shown ?? id
            environment.log("\(shown) · no channel rule answers this message; it was received and not answered", false)
            return ([], false)
        }
        var values = extra
        values["message"] = message
        write(rule, id: id, message: message, into: &values)
        if !rule.broadcast.isEmpty {
            for other in connections.values where other.channelID == channel.id && other.id != id {
                let frames = messages(rule.broadcast, to: other.id, values: values)
                if !frames.isEmpty { sinks[other.id]?(frames) }
            }
        }
        return (messages(rule.reply, to: id, values: values, target: target), true)
    }

    /// The write of the state a rule makes from the client's message; its record or its failure joins the template values.
    private func write(_ rule: StudioChannelReply, id: String, message: StudioJSON, into values: inout [String: StudioJSON]) {
        guard let entity = rule.entity, let operation = rule.operation else { return }
        let record = rule.recordPath.flatMap { StudioChannelTemplate.value(at: $0.split(separator: ".").map(String.init), in: message) }
            ?? message["data"] ?? message["payload"] ?? message
        let idField = environment.spec().entity(entity)?.idField ?? "id"
        let response = environment.perform(operation.operation, entity, record[idField]?.identityKey, record)
        let body = response.body.flatMap { StudioJSON(text: $0) } ?? .null
        if (200..<300).contains(response.status) {
            values["record"] = operation == .delete ? record : body
        } else {
            values["error"] = body
            environment.log("\(connections[id]?.shown ?? id) · the message's \(operation.rawValue) of \(entity) failed (\(response.status)): \(StudioChannelTemplate.plain(environment.redact(body)).prefix(300))", true)
        }
    }

    func push(_ id: String, _ frames: [StudioChannelFrame]) {
        guard !frames.isEmpty, connections[id] != nil else { return }
        sinks[id]?(frames)
    }

    private func later(_ id: String, _ frames: [StudioChannelFrame], delayMs: Int) {
        let task = Task { @MainActor [weak self] in
            try? await Task.sleep(nanoseconds: UInt64(min(delayMs, 600_000)) * 1_000_000)
            guard !Task.isCancelled, let self else { return }
            frames.forEach { self.logFrame(id, $0) }
            self.push(id, frames)
        }
        timers[id, default: []].append(task)
    }

    func schedule(_ events: [StudioChannelEvent], for id: String) {
        for event in events { timers[id, default: []].append(timer(for: event, on: id)) }
    }

    /// Pushes one timed event after its delay, then every `everyMs` while the connection is open.
    private func timer(for event: StudioChannelEvent, on id: String) -> Task<Void, Never> {
        let limit = event.everyMs == nil ? 1 : min(max(event.count ?? Self.maxEventCount, 1), Self.maxEventCount)
        let every = max(Self.minEveryMs, event.everyMs ?? 0)
        return Task { @MainActor [weak self] in
            var wait = max(0, min(event.afterMs, 600_000))
            for fired in 0..<limit {
                try? await Task.sleep(nanoseconds: UInt64(wait) * 1_000_000)
                guard !Task.isCancelled, let self, self.connections[id] != nil else { return }
                self.push(id, self.messages([event.message], to: id, values: ["count": .number(Double(fired + 1))]))
                wait = every
            }
        }
    }

    // MARK: Logging

    func logMessage(_ id: String, _ direction: String, _ message: StudioJSON) {
        guard let connection = connections[id] else { return }
        let text = StudioChannelTemplate.plain(environment.redact(message))
        environment.log("\(connection.shown) · \(connection.source) · \(direction) \(text.count > 300 ? String(text.prefix(300)) + "…" : text)", false)
    }

    func logFrame(_ id: String, _ frame: StudioChannelFrame) {
        switch frame {
        case .text(let text):
            if text == "2" || text == "3" || text.contains("\"heartbeat\"") { return }
            logMessage(id, "←", StudioJSON(text: text) ?? .string(text))
        case .event(_, let data, _):
            logMessage(id, "←", StudioJSON(text: data) ?? .string(data))
        case .binary(let data):
            if let connection = connections[id] { environment.log("\(connection.shown) · \(connection.source) · ← binary (\(data.count) bytes)", false) }
        case .close:
            break
        }
    }
}
