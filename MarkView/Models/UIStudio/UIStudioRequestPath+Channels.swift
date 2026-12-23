import Foundation
#if canImport(MarkViewCore)
import MarkViewCore
#endif

/// The simulated connections of the page and of the server (REQ-015): opening them, their frames, and preparing an address
/// no channel answers yet.
extension StudioRequestPath {
    func makeChannelHub() -> StudioChannelHub {
        StudioChannelHub(environment: StudioChannelHub.Environment(
            spec: { [weak self] in self?.session.simulator.spec ?? StudioEnvironmentSpec() },
            state: { [weak self] in self?.session.simulator.state ?? [:] },
            appOrigin: { [weak self] in self?.session.appOrigin?.text },
            perform: { [weak self] operation, entity, id, fields in
                guard let self else { return .json(503, nil) }
                let before = self.session.simulator.state
                let response = self.session.simulator.perform(operation, entity: entity, id: id, fields: fields)
                self.pushChanges(since: before)
                return response
            },
            graphQL: { [weak self] url, payload in
                guard let self else { return .null }
                let http = StudioHTTPRequest(method: "POST", url: url, headers: ["content-type": "application/json"], body: payload.text,
                                             requestId: UUID().uuidString)
                let before = self.session.simulator.state
                let outcome = self.session.simulator.handle(http)
                self.pushChanges(since: before)
                func errors(_ message: String) -> StudioJSON { .object(["errors": .array([StudioGraphQLExecutor.error(message)])]) }
                switch outcome {
                case .respond(let response, _):
                    return response.body.flatMap { StudioJSON(text: $0) } ?? .null
                case .unknown(let contract):
                    // Prepared now, so the client's next try is answered.
                    self.prepareForNextTry(http, contract: contract)
                    return errors("MarkView UI Studio is preparing a simulation rule for \(contract); try again in a moment.")
                case .unsupported(_, let reason):
                    return errors("MarkView UI Studio does not simulate \(reason).")
                }
            },
            redact: { [weak self] json in self?.session.redactor.redact(json) ?? json },
            log: { [weak self] text, problem in self?.session.sessionLog.add(.request, problem: problem, text) }
        ))
    }

    /// Writes made while a channel message is answered reach the subscribers after that answer.
    private func pushChanges(since before: [String: [StudioJSON]]) {
        let changes = StudioEntityChange.diff(before: before, after: session.simulator.state, spec: session.simulator.spec)
        guard !changes.isEmpty else { return }
        session.startPartTask { _ in self.channels.entitiesChanged(changes) }
    }

    /// A page WebSocket or EventSource on a simulated channel. One to a gateway port (a public variable inlined in the
    /// page's code) keeps the service's address, like a request.
    func handleChannel(_ message: StudioBridge.Channel, reply: @escaping (Any?, String?) -> Void) {
        let id = "page-" + message.id
        switch message.action {
        case .open:
            openPageChannel(message, id: id, reply: reply)
        case .send:
            var frames: [StudioChannelFrame] = []
            if let text = message.text { frames = channels.receive(id: id, text: text) }
            else if let data = message.binary { frames = channels.receive(id: id, binary: data) }
            reply(["frames": frames.map(\.bridgeValue)], nil)
        case .close:
            channels.close(id: id, code: message.code)
            reply(["ok": true], nil)
        }
    }

    private func openPageChannel(_ message: StudioBridge.Channel, id: String, reply: @escaping (Any?, String?) -> Void) {
        guard let asked = message.url else { return reply(nil, "No URL.") }
        let answer: (StudioChannelHub.Opening) -> Void = { opening in
            switch opening {
            case .accepted(let chosen, let frames):
                reply(["ok": true, "protocol": chosen ?? "", "frames": frames.map(\.bridgeValue)], nil)
            case .refused(let reason), .unknown(let reason):
                reply(["ok": false, "code": 1006, "reason": String(reason.prefix(120))], nil)
            }
        }
        if message.transport == .ipc {
            // A callback of the Electron preload bridge (REQ-016): it listens until a channel answers its address, and
            // is never prepared on its own; the bridge's methods are.
            let shown = session.redactor.redact(text: StudioConnections.redact(asked.absoluteString, hashes: session.secretHashes))
            let peer = StudioChannelPeer(url: asked, transport: .ipc, source: "page", shown: shown)
            return answer(channels.listen(id: id, peer: peer, sink: pageSink(message.id)))
        }
        let http = StudioChannelRoute.httpURL(asked)
        let transport: StudioChannelTransport = message.transport == .eventSource ? .eventSource : .webSocket
        openChannel(PendingChannel(id: id, url: logicalURL(for: http) ?? http, protocols: message.protocols, transport: transport,
                                   source: .page),
                    sink: pageSink(message.id), done: answer)
    }

    /// Tell the person about a page-initiated protocol that cannot be simulated without disturbing a pending turn.
    private func noteUnsupportedChannel(contract: String, reason: String) {
        let request = session.redactor.redact(text: "Unsupported connection: " + contract)
        let answer = session.redactor.redact(text: "MarkView UI Studio does not simulate \(contract): \(reason)")
        guard !session.conversation.contains(where: { $0.request == request && $0.answer == answer }) else { return }
        var operation = StudioOperation(id: session.historyStore.newOperationID(), kind: .question, request: request, status: .answered)
        operation.answer = answer
        session.historyStore.append(operation, endsPendingTurn: false)
    }

    /// Frames for page connection `pageID`, delivered in order to the page of the current generation.
    private func pageSink(_ pageID: String) -> StudioChannelHub.Sink {
        { [weak self] frames in
            guard let self, !frames.isEmpty else { return }
            let generation = self.session.simulator.generation
            let values = frames.map(\.bridgeValue)
            let previous = self.channelDeliveries
            self.channelDeliveries = self.session.startPartTask { session in
                await previous?.value
                guard !session.closed, session.simulator.generation == generation else { return }
                do {
                    _ = try await session.call("return window.__markviewStudio ? window.__markviewStudio.deliver(id, frames) : false;",
                                               ["id": pageID, "frames": values])
                } catch {
                    // The page is gone or not answering: its connections end with it, so the frames are dropped.
                    AppLog.bridge.debug("UIStudio: channel frames were not delivered: \(error.localizedDescription)")
                }
            }
        }
    }

    /// Opens a channel connection; an address no channel answers yet is prepared first (the connection waits), like an
    /// unknown request. It never reaches a real service.
    private func openChannel(_ channel: PendingChannel, sink: @escaping StudioChannelHub.Sink,
                             done: @escaping (StudioChannelHub.Opening) -> Void) {
        let shown = session.redactor.redact(text: StudioConnections.redact(channel.url.absoluteString, hashes: session.secretHashes))
        let opening = openInHub(channel, shown: shown, sink: sink)
        guard case .unknown(let contract) = opening else { return done(opening) }
        let label = "\(channel.transport.label) \(shown) · \(channel.source.transport)"
        session.sessionLog.add(.request, "\(label) · preparing")
        var headers = channel.transport == .eventSource ? ["accept": "text/event-stream"] : ["upgrade": "websocket"]
        if !channel.protocols.isEmpty { headers["sec-websocket-protocol"] = channel.protocols.joined(separator: ", ") }
        let context = StudioPreparationContext(contract: contract, method: "GET", url: shown, headers: headers, body: nil, attempt: 1, problems: [],
                                               serverVariable: channel.source.variable, group: StudioBridge.Origin(url: channel.url)?.text)
        let generation = session.simulator.generation
        let preparer = makePreparer()
        session.updateReadiness()
        session.startPartTask { session in
            let outcome = await session.preparation.resolve(context, generation: generation, preparer: preparer,
                                                            currentGeneration: { session.simulator.generation },
                                                            commit: { session.commit($0) })
            guard !session.closed else { return done(.refused("The session is closed.")) }
            var reason: String?
            switch outcome {
            case .registered:
                let again = self.openInHub(channel, shown: shown, sink: sink)
                if case .unknown = again { reason = "the rules registered for it do not answer this connection." } else { done(again) }
            case .unsupported(let why):
                session.noteDependency(StudioDependency(id: contract, mode: .unsupported, note: why))
                self.noteUnsupportedChannel(contract: contract, reason: why)
                session.sessionLog.add(.request, problem: true, "\(label) · unsupported: \(why)")
                done(.refused("MarkView UI Studio does not simulate \(contract): \(why)"))
            case .stale:
                done(.refused("The simulation was reset."))
            default:
                reason = session.preparation.records[contract]?.message ?? "it could not be prepared."
            }
            if let reason {
                session.noteDependency(StudioDependency(id: contract, mode: .unresolved, note: reason))
                session.sessionLog.add(.request, problem: true, "\(label) · unresolved: \(reason)")
                done(.refused("MarkView UI Studio has no simulation rule for \(contract): \(reason)"))
            }
            session.updateReadiness()
        }
    }

    private func openInHub(_ channel: PendingChannel, shown: String, sink: @escaping StudioChannelHub.Sink) -> StudioChannelHub.Opening {
        let peer = StudioChannelPeer(url: channel.url, transport: channel.transport, source: channel.source.transport, shown: shown)
        return channels.open(id: channel.id, peer: peer, protocols: channel.protocols, sink: sink)
    }

    /// A WebSocket or event stream the development server opened to a simulated connection's gateway port.
    func handleServerStream(_ event: StudioGatewayStreamEvent, on gateway: StudioGateway) {
        switch event {
        case .open(let stream, let kind, let request):
            openServerStream(stream, kind: kind, request: request, on: gateway)
        case .text(let stream, let text):
            channels.receive(id: "server-\(stream)", text: text).forEach { gateway.sendStream(stream, $0) }
        case .binary(let stream, let data):
            channels.receive(id: "server-\(stream)", binary: data).forEach { gateway.sendStream(stream, $0) }
        case .closed(let stream, let code):
            channels.close(id: "server-\(stream)", code: code)
        }
    }

    private func openServerStream(_ stream: UInt64, kind: StudioGatewayStreamKind, request: StudioGatewayRequest, on gateway: StudioGateway) {
        guard !session.closed, let connection = session.serverConnections.first(where: { $0.variable == request.variable && $0.mode == .simulated }),
              let url = URL(string: connection.origin + request.target) else {
            return gateway.refuseStream(stream, status: 503, "MarkView UI Studio has no simulated connection for this address.")
        }
        var protocols: [String] = []
        var transport = StudioChannelTransport.eventSource
        if case .webSocket(let asked) = kind {
            protocols = asked
            transport = .webSocket
        }
        openChannel(PendingChannel(id: "server-\(stream)", url: url, protocols: protocols, transport: transport,
                                   source: .server(variable: request.variable)),
                    sink: { [weak gateway] frames in frames.forEach { gateway?.sendStream(stream, $0) } }) { [weak gateway] opening in
            switch opening {
            case .accepted(let chosen, let frames):
                gateway?.acceptStream(stream, protocol: chosen)
                frames.forEach { gateway?.sendStream(stream, $0) }
            case .refused(let reason), .unknown(let reason):
                gateway?.refuseStream(stream, status: 404, reason)
            }
        }
    }
}

/// A connection asked for, before a channel answers it.
private struct PendingChannel {
    let id: String
    let url: URL
    let protocols: [String]
    let transport: StudioChannelTransport
    let source: StudioRequestSource
}
