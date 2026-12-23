import Foundation

/// One Socket.IO packet inside an Engine.IO message: `<kind>[<attachments>-][/namespace,][ack id][JSON]`.
private struct StudioSocketIOPacket {
    var kind: Character
    var namespace = "/"
    var ackID: String?
    var payload = StudioJSON.null

    init?(_ text: Substring) {
        var rest = text
        guard let kind = rest.first else { return nil }
        self.kind = kind
        rest = rest.dropFirst()
        if let dash = rest.firstIndex(of: "-"), rest[..<dash].allSatisfy(\.isNumber), !rest[..<dash].isEmpty { rest = rest[rest.index(after: dash)...] }
        if rest.hasPrefix("/") {
            let end = rest.firstIndex(of: ",") ?? rest.endIndex
            namespace = String(rest[..<end])
            rest = end < rest.endIndex ? rest[rest.index(after: end)...] : ""
        }
        let ackDigits = rest.prefix { $0.isNumber }
        ackID = ackDigits.isEmpty ? nil : String(ackDigits)
        rest = rest.dropFirst(ackDigits.count)
        payload = rest.isEmpty ? StudioJSON.null : (StudioJSON(text: String(rest)) ?? .null)
    }
}

extension StudioChannelHub {
    // MARK: Socket.IO (Engine.IO v4)

    nonisolated static func engineOpen(_ sid: String) -> String {
        StudioJSON.object([
            "sid": .string(sid), "upgrades": .array([]), "pingInterval": .number(Double(pingInterval)),
            "pingTimeout": .number(Double(pingTimeout)), "maxPayload": .number(Double(maxMessage)),
        ]).text
    }

    nonisolated static func namespacePrefix(_ namespace: String) -> String { namespace == "/" || namespace.isEmpty ? "" : namespace + "," }

    func startPinging(_ id: String) {
        let task = Task { @MainActor [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(nanoseconds: UInt64(Self.pingInterval) * 1_000_000)
                guard !Task.isCancelled, let self, self.connections[id] != nil else { return }
                self.push(id, [.text("2")])
            }
        }
        timers[id, default: []].append(task)
    }


    /// One Engine.IO packet: ping, pong, close, or a Socket.IO packet (connect, disconnect, event with or without an ack).
    func engineIO(_ channel: StudioChannel, id: String, packet: String) -> [StudioChannelFrame] {
        guard let type = packet.first else { return [] }
        switch type {
        case "2": return [.text("3" + packet.dropFirst())]
        case "1":
            close(id: id, code: 1000)
            return []
        case "4": return StudioSocketIOPacket(packet.dropFirst()).map { socketIO(channel, id: id, packet: $0) } ?? []
        default: return []
        }
    }

    private func socketIO(_ channel: StudioChannel, id: String, packet: StudioSocketIOPacket) -> [StudioChannelFrame] {
        switch packet.kind {
        case "0":
            return connectNamespace(channel, id: id, packet: packet)
        case "1":
            connections[id]?.namespaces.remove(packet.namespace)
            return []
        case "2", "5":
            return socketEvent(channel, id: id, packet: packet)
        default:
            return []
        }
    }

    private func connectNamespace(_ channel: StudioChannel, id: String, packet: StudioSocketIOPacket) -> [StudioChannelFrame] {
        let namespace = packet.namespace
        connections[id]?.namespaces.insert(namespace)
        let sid = Self.randomID(20)
        var frames: [StudioChannelFrame] = [.text("40" + Self.namespacePrefix(namespace) + StudioJSON.object(["sid": .string(sid)]).text)]
        logMessage(id, "→", .object(["connect": .string(namespace)]))
        let greeting = channel.onConnect.filter { ($0.topic ?? "/") == namespace }
        frames += messages(greeting, to: id, values: ["topic": .string(namespace), "auth": packet.payload])
        return frames
    }

    private func socketEvent(_ channel: StudioChannel, id: String, packet: StudioSocketIOPacket) -> [StudioChannelFrame] {
        let namespace = packet.namespace
        let arguments = packet.payload.arrayValue ?? []
        let message = StudioJSON.object([
            "event": arguments.first ?? .null, "data": arguments.count > 1 ? arguments[1] : .null,
            "args": .array(Array(arguments.dropFirst())), "topic": .string(namespace),
        ])
        logMessage(id, "→", message)
        let target = packet.ackID.map { StudioChannelReplyTarget.socketAck(namespace: namespace, id: $0) }
        var frames = answer(channel, id: id, message: message, values: ["topic": .string(namespace)], target: target).frames
        // An emit with a callback always gets its acknowledgement, empty when no rule gives one.
        if let ackID = packet.ackID, !frames.contains(where: { if case .text(let text) = $0 { return text.hasPrefix("43") }; return false }) {
            frames.append(.text("43" + Self.namespacePrefix(namespace) + ackID + "[]"))
        }
        return frames
    }

    /// Engine.IO's HTTP long-polling transport (Socket.IO's default first transport): the handshake, a POST of the client's
    /// packets, and a GET that waits for the server's packets (a ping comes every `pingInterval`). Returns false when
    /// `http` is not a polling request of a Socket.IO channel.
    func poll(_ http: StudioHTTPRequest, source: String, shown: String, reply: @escaping (StudioSimResponse) -> Void) -> Bool {
        let query = http.query
        guard query["EIO"] == "4", query["transport"] == "polling", let (channel, _) = channel(for: http.url), channel.wire == .socketio else {
            return false
        }
        guard let sid = query["sid"] else {
            openPolling(http, peer: StudioChannelPeer(url: http.url, transport: .polling, source: source, shown: shown), reply: reply)
            return true
        }
        guard let id = connections.first(where: { $0.value.sid == sid && $0.value.transport == .polling })?.key else {
            reply(.json(400, .object(["code": .number(1), "message": .string("Session ID unknown")])))
            return true
        }
        if http.method == "POST" {
            receivePolled(id, body: http.body ?? "")
            reply(Self.plain(200, "ok"))
        } else {
            awaitPolled(id, reply: reply)
        }
        return true
    }

    private func openPolling(_ http: StudioHTTPRequest, peer: StudioChannelPeer, reply: @escaping (StudioSimResponse) -> Void) {
        guard http.method == "GET" else {
            return reply(.json(400, .object(["code": .number(2), "message": .string("Bad handshake method")])))
        }
        sequence += 1
        let id = "eio-\(sequence)-" + Self.randomID(6)
        switch open(id: id, peer: peer, protocols: [], sink: { [weak self] frames in self?.enqueue(id, frames) }) {
        case .accepted:
            reply(Self.plain(200, "0" + Self.engineOpen(connections[id]?.sid ?? "")))
        case .refused(let reason), .unknown(let reason):
            reply(.json(503, .object(["code": .number(4), "message": .string(reason)])))
        }
    }

    private func receivePolled(_ id: String, body: String) {
        for packet in body.split(separator: "\u{1e}") {
            guard connections[id] != nil else { break }
            enqueue(id, receive(id: id, text: String(packet)))
        }
    }

    /// Answers a waiting GET with what is queued, or keeps it until something is.
    private func awaitPolled(_ id: String, reply: @escaping (StudioSimResponse) -> Void) {
        if let outbox = connections[id]?.outbox, !outbox.isEmpty {
            connections[id]?.outbox = []
            reply(Self.plain(200, outbox.joined(separator: "\u{1e}")))
        } else {
            waiting.removeValue(forKey: id)?(Self.plain(200, "6"))
            waiting[id] = reply
        }
    }

    private func enqueue(_ id: String, _ frames: [StudioChannelFrame]) {
        guard connections[id] != nil else { return }
        for frame in frames {
            switch frame {
            case .text(let text): connections[id]?.outbox.append(text)
            case .close: connections[id]?.outbox.append("1")
            default: break
            }
        }
        guard let outbox = connections[id]?.outbox, !outbox.isEmpty, let waiter = waiting.removeValue(forKey: id) else { return }
        connections[id]?.outbox = []
        waiter(Self.plain(200, outbox.joined(separator: "\u{1e}")))
    }

    nonisolated static func plain(_ status: Int, _ text: String) -> StudioSimResponse {
        StudioSimResponse(status: status, headers: ["content-type": "text/plain; charset=UTF-8"], body: text)
    }
}
