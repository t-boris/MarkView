// The harness's simulated real-time channels (REQ-015), wired to its simulator.
import Foundation

@testable import MarkView

extension UIStudioWebHarness {
    /// The session's channel handling, without preparation: an address no channel answers fails like a refused socket.
    func handleChannel(_ message: StudioBridge.Channel, reply: @escaping (Any?, String?) -> Void) {
        guard let hub = channelHub else { return reply(["ok": false, "code": 1006, "reason": "no channels"], nil) }
        let id = "page-" + message.id
        switch message.action {
        case .open:
            guard let url = message.url else { return reply(nil, "No URL.") }
            let pageID = message.id
            let sink: StudioChannelHub.Sink = { [weak self] frames in self?.deliver(pageID, frames) }
            // A callback of the preload bridge waits for its channel, as in the session (REQ-016).
            let transport: StudioChannelTransport = message.transport == .eventSource ? .eventSource : .webSocket
            let opening = message.transport == .ipc
                ? hub.listen(id: id, peer: StudioChannelPeer(url: url, transport: .ipc, source: "page", shown: url.absoluteString), sink: sink)
                : hub.open(id: id, peer: StudioChannelPeer(url: StudioChannelRoute.httpURL(url), transport: transport, source: "page",
                                                           shown: url.absoluteString), protocols: message.protocols, sink: sink)
            switch opening {
            case .accepted(let chosen, let frames): reply(["ok": true, "protocol": chosen ?? "", "frames": frames.map(\.bridgeValue)], nil)
            case .unknown(let reason), .refused(let reason): reply(["ok": false, "code": 1006, "reason": reason], nil)
            }
        case .send:
            let frames = message.text.map { hub.receive(id: id, text: $0) } ?? message.binary.map { hub.receive(id: id, binary: $0) } ?? []
            reply(["frames": frames.map(\.bridgeValue)], nil)
        case .close:
            hub.close(id: id, code: message.code)
            reply(["ok": true], nil)
        }
    }

    /// Pushes frames to the page in order, as the session does.
    func deliver(_ pageID: String, _ frames: [StudioChannelFrame]) {
        guard !frames.isEmpty else { return }
        let values = frames.map(\.bridgeValue)
        let previous = deliveries
        deliveries = Task { @MainActor [weak self] in
            await previous?.value
            _ = await self?.js("return window.__markviewStudio.deliver(id, frames);", ["id": pageID, "frames": values])
        }
    }

    func makeChannelHub() -> StudioChannelHub {
        StudioChannelHub(environment: StudioChannelHub.Environment(
            spec: { [unowned self] in simulator.spec }, state: { [unowned self] in simulator.state }, appOrigin: { [unowned self] in origin.text },
            perform: { [unowned self] operation, entity, id, fields in
                let before = simulator.state
                let response = simulator.perform(operation, entity: entity, id: id, fields: fields)
                let changes = StudioEntityChange.diff(before: before, after: simulator.state, spec: simulator.spec)
                Task { @MainActor [weak self] in self?.channelHub?.entitiesChanged(changes) }
                return response
            },
            graphQL: { [unowned self] url, payload in
                let before = simulator.state
                let http = StudioHTTPRequest(method: "POST", url: url, headers: ["content-type": "application/json"], body: payload.text,
                                             requestId: UUID().uuidString)
                let outcome = simulator.handle(http)
                let changes = StudioEntityChange.diff(before: before, after: simulator.state, spec: simulator.spec)
                Task { @MainActor [weak self] in self?.channelHub?.entitiesChanged(changes) }
                if case .respond(let response, _) = outcome { return response.body.flatMap { StudioJSON(text: $0) } ?? .null }
                return .object(["errors": .array([StudioGraphQLExecutor.error("not simulated")])])
            },
            redact: { $0 }, log: { [unowned self] text, _ in channelLog.append(text) }))
    }
}
