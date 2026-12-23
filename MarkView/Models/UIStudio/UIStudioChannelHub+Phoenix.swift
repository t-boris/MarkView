import Foundation

extension StudioChannelHub {
    // MARK: Phoenix (Supabase Realtime)

    func phoenixFrame(_ id: String, _ message: StudioPhoenixMessage) -> StudioChannelFrame {
        let (joinRef, ref, topic, event, payload) = (message.joinRef, message.ref, message.topic, message.event, message.payload)
        if connections[id]?.arrays == true {
            return .text(StudioJSON.array([joinRef, ref, .string(topic), .string(event), payload]).text)
        }
        var object: [String: StudioJSON] = ["topic": .string(topic), "event": .string(event), "payload": payload, "ref": ref]
        if !joinRef.isNull { object["join_ref"] = joinRef }
        return .text(StudioJSON.object(object).text)
    }

    /// A client's text as a Phoenix message, in the array (serializer 2) or the object form; an array switches the
    /// connection to answer in that form.
    private func phoenixMessage(_ id: String, _ text: String) -> StudioPhoenixMessage? {
        guard let parsed = StudioJSON(text: text) else { return nil }
        if let array = parsed.arrayValue, array.count == 5 {
            connections[id]?.arrays = true
            return StudioPhoenixMessage(joinRef: array[0], ref: array[1], topic: array[2].stringValue ?? "",
                                        event: array[3].stringValue ?? "", payload: array[4])
        }
        return StudioPhoenixMessage(joinRef: parsed["join_ref"] ?? .null, ref: parsed["ref"] ?? .null, topic: parsed["topic"]?.stringValue ?? "",
                                    event: parsed["event"]?.stringValue ?? "", payload: parsed["payload"] ?? .null)
    }

    private func phoenixReply(_ id: String, to incoming: StudioPhoenixMessage, _ response: StudioJSON) -> StudioChannelFrame {
        var reply = incoming
        reply.event = "phx_reply"
        reply.payload = .object(["status": .string("ok"), "response": response])
        return phoenixFrame(id, reply)
    }

    func phoenix(_ channel: StudioChannel, id: String, text: String) -> [StudioChannelFrame] {
        guard let incoming = phoenixMessage(id, text) else { return [] }
        if incoming.topic == "phoenix", incoming.event == "heartbeat" { return [phoenixReply(id, to: incoming, .object([:]))] }
        let message = StudioJSON.object(["topic": .string(incoming.topic), "event": .string(incoming.event), "payload": incoming.payload,
                                         "ref": incoming.ref])
        if incoming.event != "access_token" { logMessage(id, "→", message) }
        switch incoming.event {
        case "phx_join": return phoenixJoin(channel, id: id, incoming)
        case "phx_leave": return phoenixLeave(id, incoming)
        case "access_token": return []
        case "broadcast": return phoenixBroadcast(channel, id: id, incoming, message: message)
        case "presence": return phoenixPresence(channel, id: id, incoming)
        default: return phoenixPush(channel, id: id, incoming, message: message)
        }
    }

    private func phoenixJoin(_ channel: StudioChannel, id: String, _ incoming: StudioPhoenixMessage) -> [StudioChannelFrame] {
        let topic = incoming.topic
        let config = incoming.payload["config"]
        let bindings = postgresBindings(config)
        let join = StudioChannelConnection.Join(joinRef: incoming.joinRef.isNull ? incoming.ref : incoming.joinRef, bindings: bindings,
                                                broadcastSelf: config?["broadcast"]?["self"]?.boolValue == true,
                                                broadcastAck: config?["broadcast"]?["ack"]?.boolValue == true)
        connections[id]?.joins[topic] = join
        var frames = [phoenixReply(id, to: incoming, bindings.isEmpty ? .object([:]) : .object(["postgres_changes": .array(bindings)]))]
        if config?["presence"] != nil {
            frames.append(phoenixFrame(id, StudioPhoenixMessage(joinRef: join.joinRef, topic: topic, event: "presence_state", payload: .object([:]))))
        }
        if !bindings.isEmpty {
            let subscribed = StudioJSON.object([
                "channel": .string(topic.hasPrefix("realtime:") ? String(topic.dropFirst("realtime:".count)) : topic),
                "extension": .string("postgres_changes"), "message": .string("Subscribed to PostgreSQL"), "status": .string("ok"),
            ])
            frames.append(phoenixFrame(id, StudioPhoenixMessage(joinRef: join.joinRef, topic: topic, event: "system", payload: subscribed)))
        }
        frames.forEach { logFrame(id, $0) }
        let greeting = channel.onConnect.filter { message in message.topic.map { Self.topic(topic, matches: $0) } ?? true }
            .map { message -> StudioChannelMessage in var copy = message; copy.topic = topic; return copy }
        return frames + messages(greeting, to: id, values: ["topic": .string(topic)])
    }

    /// The client's `postgres_changes` bindings, each given the id the reply names it by.
    private func postgresBindings(_ config: StudioJSON?) -> [StudioJSON] {
        var bindings: [StudioJSON] = []
        for binding in config?["postgres_changes"]?.arrayValue ?? [] {
            guard var object = binding.objectValue else { continue }
            sequence += 1
            object["id"] = .number(Double(10_000_000 + sequence))
            bindings.append(.object(object))
        }
        return bindings
    }

    private func phoenixLeave(_ id: String, _ incoming: StudioPhoenixMessage) -> [StudioChannelFrame] {
        connections[id]?.joins[incoming.topic] = nil
        var closed = incoming
        closed.event = "phx_close"
        closed.payload = .object([:])
        return [phoenixReply(id, to: incoming, .object([:])), phoenixFrame(id, closed)]
    }

    /// Pushes to every other connection of the channel that joined the message's topic.
    private func pushToPeers(of id: String, on channel: StudioChannel, _ message: StudioPhoenixMessage) {
        let topic = message.topic
        for other in connections.values where other.channelID == channel.id && other.joins[topic] != nil && other.id != id {
            var copy = message
            copy.joinRef = other.joins[topic]?.joinRef ?? .null
            copy.ref = .null
            push(other.id, [phoenixFrame(other.id, copy)])
        }
    }

    private func phoenixBroadcast(_ channel: StudioChannel, id: String, _ incoming: StudioPhoenixMessage,
                                  message: StudioJSON) -> [StudioChannelFrame] {
        let topic = incoming.topic
        pushToPeers(of: id, on: channel, StudioPhoenixMessage(topic: topic, event: "broadcast", payload: incoming.payload))
        var frames: [StudioChannelFrame] = []
        if connections[id]?.joins[topic]?.broadcastSelf == true {
            let joinRef = connections[id]?.joins[topic]?.joinRef ?? .null
            frames.append(phoenixFrame(id, StudioPhoenixMessage(joinRef: joinRef, topic: topic, event: "broadcast", payload: incoming.payload)))
        }
        if connections[id]?.joins[topic]?.broadcastAck == true { frames.append(phoenixReply(id, to: incoming, .object([:]))) }
        let rule = channel.onMessage.first { StudioChannelTemplate.matches($0.match, message) }
        if rule != nil { frames += answer(channel, id: id, message: message, values: ["topic": .string(topic)]).frames }
        return frames
    }

    private func phoenixPresence(_ channel: StudioChannel, id: String, _ incoming: StudioPhoenixMessage) -> [StudioChannelFrame] {
        let topic = incoming.topic, payload = incoming.payload
        let key = connections[id]?.sid ?? id
        let metas = StudioJSON.array([(payload["payload"] ?? .object([:])).merging(["phx_ref": .string(Self.randomID(8))])])
        let diff = StudioJSON.object(["joins": .object(payload["event"]?.stringValue == "untrack" ? [:] : [key: .object(["metas": metas])]),
                                      "leaves": .object(payload["event"]?.stringValue == "untrack" ? [key: .object(["metas": metas])] : [:])])
        pushToPeers(of: id, on: channel, StudioPhoenixMessage(topic: topic, event: "presence_diff", payload: diff))
        let own = StudioPhoenixMessage(joinRef: incoming.joinRef, topic: topic, event: "presence_diff", payload: diff)
        return [phoenixReply(id, to: incoming, .object([:])), phoenixFrame(id, own)]
    }

    /// Any other event: the channel's rules answer it.
    private func phoenixPush(_ channel: StudioChannel, id: String, _ incoming: StudioPhoenixMessage,
                             message: StudioJSON) -> [StudioChannelFrame] {
        let target = StudioChannelReplyTarget.phoenix(joinRef: incoming.joinRef, ref: incoming.ref)
        let (frames, matched) = answer(channel, id: id, message: message, values: ["topic": .string(incoming.topic)], target: target)
        // A push the client waits on (`push(...).receive("ok")`) gets an empty ok when no rule answers it.
        if !matched, !incoming.ref.isNull { return [phoenixReply(id, to: incoming, .object([:]))] }
        return frames
    }

    /// `realtime:*` and exact topics.
    nonisolated static func topic(_ topic: String, matches pattern: String) -> Bool {
        pattern.hasSuffix("*") ? topic.hasPrefix(String(pattern.dropLast())) : topic == pattern
    }
}

private extension StudioJSON {
    func merging(_ fields: [String: StudioJSON]) -> StudioJSON {
        guard let object = objectValue else { return .object(fields) }
        return .object(object.merging(fields) { _, new in new })
    }
}
