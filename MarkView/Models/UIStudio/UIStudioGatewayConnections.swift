import Foundation
import Network

/// One connection from its first byte to the written answer. Everything here runs on the gateway's queue.
extension StudioGateway {
    func accept(_ connection: NWConnection, variable: String, generation connectionGeneration: Int) {
        guard connectionGeneration == generation, let port = openPorts[variable] ?? listeners[variable]?.port?.rawValue,
              links.count < Self.maxConnections else {
            connection.cancel()
            return
        }
        lastLinkID += 1
        let id = lastLinkID
        let link = Link(id: id, connection: connection, variable: variable, port: port)
        links[id] = link
        connection.stateUpdateHandler = { [weak self] state in
            switch state {
            case .failed, .cancelled: self?.drop(id)
            case .waiting: self?.drop(id)
            default: break
            }
        }
        let timer = DispatchWorkItem { [weak self] in self?.timedOut(id) }
        link.timer = timer
        // task: the connection's time limit, kept as link.timer and cancelled when the link ends
        queue.asyncAfter(deadline: .now() + requestTimeout, execute: timer)
        connection.start(queue: queue)
        receive(link)
    }

    func receive(_ link: Link) {
        let id = link.id
        link.connection.receive(minimumIncompleteLength: 1, maximumLength: 256 * 1024) { [weak self] data, _, isComplete, error in
            self?.received(id, data, ended: isComplete || error != nil)
        }
    }

    private func received(_ id: UInt64, _ data: Data?, ended: Bool) {
        guard let link = links[id] else { return }
        guard link.phase == .reading else { return receivedAfterRequest(link, data, ended: ended) }
        if let data { link.buffer.append(data) }
        let result = StudioHTTPParser.parse(link.buffer, limits: limits)
        switch result {
        case .failure(let status, let reason):
            answer(link, with: Self.plain(status, reason))
        case .complete(let message, let consumed):
            receivedRequest(message, consumed: consumed, on: link, ended: ended)
        case .incomplete, .expectContinue:
            receivedPart(of: link, expectsContinue: result == .expectContinue, ended: ended)
        }
    }

    /// After the request: a stream reads its frames; otherwise extra bytes are ignored, and a client that leaves is
    /// dropped and its answer never sent.
    private func receivedAfterRequest(_ link: Link, _ data: Data?, ended: Bool) {
        if link.phase == .streaming || link.phase == .upgrading { return streamReceived(link, data, ended: ended) }
        if ended { drop(link.id) } else if link.phase != .writing { receive(link) }
    }

    private func receivedRequest(_ message: StudioHTTPParser.Message, consumed: Int, on link: Link, ended: Bool) {
        link.timer?.cancel()
        link.isHead = message.method == "HEAD"
        if let refusal = refusal(message.headers, port: link.port) {
            answer(link, with: refusal)
            return
        }
        if takesStreams, let kind = StudioWebSocketCodec.kind(method: message.method, headers: message.headers) {
            link.buffer = consumed < link.buffer.count ? Data(link.buffer[(link.buffer.startIndex + consumed)...]) : Data()
            return beginStream(link, kind: kind, message: message, ended: ended)
        }
        link.phase = .waiting
        // A client that ended its side together with the request (half-close) still gets the answer.
        if !ended { receive(link) }
        dispatch(message, for: link)
    }

    /// Part of a request: refuses what the head or the size already rules out, else waits for more.
    private func receivedPart(of link: Link, expectsContinue: Bool, ended: Bool) {
        if !link.guardsChecked, let head = StudioHTTPParser.head(link.buffer, limits: limits) {
            link.guardsChecked = true
            link.isHead = head.method == "HEAD"
            if let refusal = refusal(head.headers, port: link.port) {
                answer(link, with: refusal)
                return
            }
        }
        // The parser bounds the decoded body; this bounds the framing around it (many tiny chunks).
        if link.buffer.count > maxBuffered {
            answer(link, with: Self.plain(413, "Request body too large."))
            return
        }
        if ended {
            drop(link.id)
            return
        }
        if expectsContinue, !link.continued {
            link.continued = true
            link.connection.send(content: Data("HTTP/1.1 100 Continue\r\n\r\n".utf8), completion: .idempotent)
        }
        receive(link)
    }

    /// The guards in front of the handler: requests from a browser, and requests that do not name this listener.
    private func refusal(_ headers: [String: String], port: UInt16) -> StudioGatewayResponse? {
        if headers["sec-fetch-site"] != nil || headers["origin"] != nil {
            return Self.plain(403, "A browser may not reach a simulated service.")
        }
        let host = headers["host"]?.lowercased()
        guard host == "127.0.0.1:\(port)" || host == "localhost:\(port)" else {
            return Self.plain(421, "This simulated service answers only 127.0.0.1:\(port).")
        }
        return nil
    }

    private func dispatch(_ message: StudioHTTPParser.Message, for link: Link) {
        let request = StudioGatewayRequest(variable: link.variable, method: message.method, target: message.target,
                                           headers: message.headers, body: message.body)
        let id = link.id
        let reply: @Sendable (StudioGatewayResponse) -> Void = { [weak self] response in
            guard let self else { return }
            self.queue.async { self.deliver(response, to: id) }
        }
        handler(request, reply)
    }

    private func deliver(_ response: StudioGatewayResponse, to id: UInt64) {
        guard let link = links[id], link.phase == .waiting else { return }
        if response.hang {
            link.phase = .held
            return
        }
        let data = StudioHTTPParser.serialize(response, includeBody: !link.isHead)
        let delay = min(max(response.delayMs, 0), Self.maxDelayMs)
        guard delay > 0 else {
            write(data, to: link)
            return
        }
        link.phase = .delaying
        // task: a delayed write that checks the link is still waiting; the link owns its end
        queue.asyncAfter(deadline: .now() + .milliseconds(delay)) { [weak self] in
            guard let self, let link = self.links[id], link.phase == .delaying else { return }
            self.write(data, to: link)
        }
    }

    /// Answers without the handler: refusals, timeouts and Reset (HEAD gets no body).
    func answer(_ link: Link, with response: StudioGatewayResponse) {
        write(StudioHTTPParser.serialize(response, includeBody: !link.isHead), to: link)
    }

    /// Writes the whole answer, ends the stream and closes the connection once the bytes are handed to the system.
    private func write(_ data: Data, to link: Link) {
        link.phase = .writing
        link.timer?.cancel()
        let id = link.id
        link.connection.send(content: data, contentContext: .finalMessage, isComplete: true, completion: .contentProcessed { [weak self] _ in
            self?.drop(id)
        })
    }

    private func timedOut(_ id: UInt64) {
        guard let link = links[id], link.phase == .reading else { return }
        answer(link, with: Self.plain(408, "The request did not arrive in time."))
    }

    func drop(_ id: UInt64) {
        guard let link = links.removeValue(forKey: id) else { return }
        link.timer?.cancel()
        link.connection.cancel()
        if let stream = link.stream, stream.accepted, !stream.closing { emit(.closed(id, nil)) }
    }

    static func plain(_ status: Int, _ text: String) -> StudioGatewayResponse {
        StudioGatewayResponse(status: status, headers: ["content-type": "text/plain; charset=utf-8"], body: Data((text + "\n").utf8))
    }
}
