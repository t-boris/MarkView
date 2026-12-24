import MarkViewCore
import XCTest
@testable import MarkView

/// Simulated real-time channels: raw WebSocket, event streams, Socket.IO, Supabase Realtime and GraphQL.
extension UIStudioLifetimeHostTests {
    @MainActor func testRealtimeChannels() async {
        let checks = RealtimeChannelChecks()
        checks.matching()
        checks.unknownAddresses()
        checks.rawReplies()
        await checks.rawEventsAndLimits()
        checks.socketIO()
        checks.polling()
        let binding = checks.phoenixJoin()
        checks.phoenixChanges(binding)
        checks.phoenixArrays()
        checks.graphQL()
        checks.changesAndClosing()
    }
}

final class SimulatorBox {
    var sim: StudioSimulator
    var changes: [StudioEntityChange] = []
    init(_ sim: StudioSimulator) { self.sim = sim }
}

@MainActor
private final class RealtimeChannelChecks: StudioAssertionChecking {
    let app = "http://localhost:5173"
    var requests = StudioRequestFactory()
    let cspec = RealtimeChannelChecks.channelSpec()
    lazy var box: SimulatorBox = SimulatorBox(StudioSimulator(spec: cspec, scenario: StudioScenario(id: "s", name: "S", kind: .populated), appOrigin: app))
    var logs: [String] = []
    var pushed: [String: [StudioChannelFrame]] = [:]
    lazy var hub: StudioChannelHub = makeHub()

    private static func message(_ data: String, event: String? = nil, topic: String? = nil) -> StudioChannelMessage {
        StudioChannelMessage(event: event, topic: topic, data: studioJSON(data))
    }

    private static func channelSpec() -> StudioEnvironmentSpec {
        var cspec = StudioEnvironmentSpec()
        cspec.entities = [StudioEntity(name: "messages", fields: [StudioField(name: "text", type: "string", required: true), StudioField(name: "room", type: "string")])]
        cspec.seed = ["messages": [studioJSON(#"{"id":1,"text":"Hello","room":"general"}"#)]]
        cspec.rules = [StudioRule(id: "messages-create", method: "POST", path: "/api/messages", operation: .create, entity: "messages")]
        cspec.channels = chatChannels() + serviceChannels()
        cspec.graphQL = [StudioGraphQLOperation(id: "s-msg", kind: .subscription, field: "messageAdded", action: .get, entity: "messages", on: [.create]),
                         StudioGraphQLOperation(id: "q-msgs", kind: .query, field: "messages", action: .list, entity: "messages")]
        return cspec
    }

    private static func chatChannels() -> [StudioChannel] {
        [
            StudioChannel(id: "chat", path: "/ws/chat", wire: .raw, onConnect: [message(#"{"type":"welcome"}"#)],
                          onMessage: [StudioChannelReply(match: ["type": .string("ping")], reply: [message(#"{"type":"pong"}"#)]),
                                      StudioChannelReply(match: ["type": .string("send")], reply: [message(#"{"type":"sent","message":"{{record}}"}"#)],
                                                         entity: "messages", operation: .create, recordPath: "message")],
                          events: [StudioChannelEvent(afterMs: 30, message: message(#"{"type":"tick","n":"{{count}}"}"#))],
                          links: [StudioChannelLink(entity: "messages", on: [.create], message: message(#"{"type":"new","message":"{{record}}"}"#))]),
            StudioChannel(id: "io", path: "/socket.io", wire: .socketio, onConnect: [message(#"{"user":"test"}"#, event: "hello")],
                          onMessage: [StudioChannelReply(match: ["event": .string("get-rooms")], reply: [message(#"["general","random"]"#)]),
                                      StudioChannelReply(match: ["event": .string("chat")], broadcast: [message(#""{{message.data}}""#, event: "chat")])]),
        ]
    }

    private static func serviceChannels() -> [StudioChannel] {
        [
            StudioChannel(id: "realtime", path: "wss://abc.supabase.co/realtime/v1/websocket", wire: .phoenix),
            StudioChannel(id: "gql", path: "/graphql", wire: .graphqlWS),
            StudioChannel(id: "feed", path: "https://api.example.com/events/:room", wire: .raw, onConnect: [message(#"{"room":"{{params.room}}"}"#, event: "hello")]),
        ]
    }

    private func makeHub() -> StudioChannelHub {
        let box = self.box, app = self.app
        let hub = StudioChannelHub(environment: StudioChannelHub.Environment(
            spec: { box.sim.spec }, state: { box.sim.state }, appOrigin: { app },
            perform: { operation, entity, id, fields in
                let before = box.sim.state
                let response = box.sim.perform(operation, entity: entity, id: id, fields: fields)
                box.changes += StudioEntityChange.diff(before: before, after: box.sim.state, spec: box.sim.spec)
                return response
            },
            graphQL: { url, payload in
                let http = StudioHTTPRequest(method: "POST", url: url, headers: ["content-type": "application/json"], body: payload.text, requestId: UUID().uuidString)
                if case .respond(let response, _) = box.sim.handle(http) { return StudioJSON(text: response.body ?? "") ?? .null }
                return .null
            },
            redact: { StudioRedactor().redact($0) }, log: { [weak self] text, _ in self?.logs.append(text) }))
        return hub
    }

    private func open(_ id: String, _ url: String, protocols: [String] = [], transport: StudioChannelTransport = .webSocket) -> StudioChannelHub.Opening {
        hub.open(id: id, peer: StudioChannelPeer(url: URL(string: url)!, transport: transport, source: "page", shown: url),
                 protocols: protocols, sink: { [weak self] in self?.pushed[id, default: []] += $0 })
    }
    private func flushChanges() {
        hub.entitiesChanged(box.changes)
        box.changes = []
    }

    func matching() {
        // Matching and templates.
        check("channels: a ws URL matches a channel of the app's origin", StudioChannelRoute.channel(for: URL(string: "ws://localhost:5173/ws/chat")!,
              in: cspec.channels ?? [], appOrigin: app)?.0.id == "chat")
        check("channels: a full-URL channel matches wss and https alike, with parameters",
              StudioChannelRoute.channel(for: URL(string: "https://api.example.com/events/general")!, in: cspec.channels ?? [], appOrigin: app)?.1 == ["room": "general"]
              && StudioChannelRoute.channel(for: URL(string: "wss://abc.supabase.co/realtime/v1/websocket?vsn=1.0.0")!, in: cspec.channels ?? [], appOrigin: app)?.0.id == "realtime")
        check("channels: another origin does not match a path channel", StudioChannelRoute.channel(for: URL(string: "wss://other.example.com/ws/chat")!,
              in: cspec.channels ?? [], appOrigin: app) == nil)
        check("channels: a whole placeholder keeps its JSON value, an embedded one becomes text",
              StudioChannelTemplate.fill(studioJSON(#"{"a":"{{record}}","b":"id {{record.id}}!"}"#), ["record": studioJSON(#"{"id":7}"#)]) == studioJSON(#"{"a":{"id":7},"b":"id 7!"}"#))
        check("channels: match by dotted field and any value", StudioChannelTemplate.matches(["payload.type": .string("*"), "event": .string("x")],
              studioJSON(#"{"event":"x","payload":{"type":1}}"#)) && !StudioChannelTemplate.matches(["event": .string("y")], studioJSON(#"{"event":"x"}"#)))
    }

    func unknownAddresses() {
        if case .unknown(let contract) = open("u1", "ws://localhost:5173/other/7") {
            check("channels: an address no channel answers is prepared by its contract", contract == "WS /other/:id", contract)
        } else { check("channels: unknown address", false) }
        if case .unknown(let contract) = open("u2", "https://api.example.com/stream", transport: .eventSource) {
            check("channels: an unknown event stream keeps its origin in the contract", contract == "SSE https://api.example.com/stream", contract)
        } else { check("channels: unknown event stream", false) }
    }

    func rawReplies() {
        // Raw JSON: connect message, reply, a write that the link pushes to every connection, a REST write pushed too.
        if case .accepted(_, let welcome) = open("a", "ws://localhost:5173/ws/chat") {
            check("raw: the connect message arrives with the open", studioFrameTexts(welcome) == [#"{"type":"welcome"}"#], "\(welcome)")
        } else { check("raw: open", false) }
        _ = open("b", "ws://localhost:5173/ws/chat")
        check("raw: a matched message gets its reply", studioFrameTexts(hub.receive(id: "a", text: #"{"type":"ping"}"#)) == [#"{"type":"pong"}"#])
        let sent = studioFrameTexts(hub.receive(id: "a", text: #"{"type":"send","message":{"text":"Hi","room":"general"}}"#))
        check("raw: a message that creates a record answers with it", sent.count == 1 && studioJSON(sent[0])["message"]?["id"] == .number(2)
              && box.sim.state["messages"]?.count == 2, "\(sent)")
        flushChanges()
        check("raw: the link pushes the new record to the other connection",
              studioFrameTexts(pushed["b"] ?? []).contains { studioJSON($0)["type"] == .string("new") && studioJSON($0)["message"]?["text"] == .string("Hi") }, "\(pushed["b"] ?? [])")
        let before = box.sim.state
        _ = box.sim.handle(requests.request("POST", "/api/messages", body: #"{"text":"From REST"}"#))
        hub.entitiesChanged(StudioEntityChange.diff(before: before, after: box.sim.state, spec: box.sim.spec))
        check("raw: a REST create reaches the subscriber through the link",
              studioFrameTexts(pushed["b"] ?? []).contains { studioJSON($0)["message"]?["text"] == .string("From REST") })
        check("raw: an unmatched message is logged, not answered", hub.receive(id: "a", text: "plain words").isEmpty
              && logs.contains { $0.contains("no channel rule answers") })
    }

    func rawEventsAndLimits() async {
        try? await Task.sleep(nanoseconds: 200_000_000)
        check("raw: a timed event is pushed", studioFrameTexts(pushed["a"] ?? []).contains(#"{"n":1,"type":"tick"}"#), "\(pushed["a"] ?? [])")
        check("raw: an oversized message closes the connection with 1009",
              hub.receive(id: "b", text: String(repeating: "x", count: StudioChannelHub.maxMessage + 1)) == [.close(code: 1009, reason: "The message is larger than 1000000 bytes.")]
              && hub.connections["b"] == nil)
        if case .accepted(_, let hello) = open("f", "wss://api.example.com/events/sales", transport: .eventSource) {
            check("raw: an event stream sends named events with path parameters", hello == [.event(name: "hello", data: #"{"room":"sales"}"#, id: nil)], "\(hello)")
        } else { check("raw: event stream", false) }
    }

    func socketIO() {
        // Socket.IO over a WebSocket: open packet, namespace connect, greeting, acknowledgements, broadcast.
        if case .accepted(_, let opened) = open("io1", "ws://localhost:5173/socket.io/?EIO=4&transport=websocket") {
            let packet = studioFrameTexts(opened).first ?? ""
            check("socket.io: the Engine.IO open packet stays on this transport", packet.hasPrefix("0{") && packet.contains(#""upgrades":[]"#)
                  && packet.contains(#""pingInterval":25000"#), packet)
        } else { check("socket.io: open", false) }
        let connected = studioFrameTexts(hub.receive(id: "io1", text: "40"))
        check("socket.io: connect answers with a sid and the greeting", connected.count == 2 && connected[0].hasPrefix(#"40{"sid":"#)
              && connected[1] == #"42["hello",{"user":"test"}]"#, "\(connected)")
        check("socket.io: an emit with a callback gets the reply as its acknowledgement",
              studioFrameTexts(hub.receive(id: "io1", text: #"421["get-rooms"]"#)) == [#"431[["general","random"]]"#])
        check("socket.io: an unanswered callback still gets an empty acknowledgement", studioFrameTexts(hub.receive(id: "io1", text: #"422["nobody"]"#)) == ["432[]"])
        check("socket.io: a ping is answered with a pong", studioFrameTexts(hub.receive(id: "io1", text: "2")) == ["3"])
        _ = open("io2", "ws://localhost:5173/socket.io/?EIO=4&transport=websocket")
        _ = hub.receive(id: "io2", text: "40")
        _ = hub.receive(id: "io1", text: #"42["chat",{"text":"yo"}]"#)
        check("socket.io: a broadcast reaches the other socket", studioFrameTexts(pushed["io2"] ?? []).contains(#"42["chat",{"text":"yo"}]"#), "\(pushed["io2"] ?? [])")
    }

    func polling() {
        // Socket.IO over HTTP long-polling.
        var polls: [StudioSimResponse] = []
        func poll(_ method: String, _ query: String, body: String? = nil) -> Bool {
            hub.poll(StudioHTTPRequest(method: method, url: URL(string: app + "/socket.io/?EIO=4&transport=polling" + query)!, body: body, requestId: UUID().uuidString),
                     source: "page", shown: "polling", reply: { polls.append($0) })
        }
        check("polling: a request without EIO is not a poll", !hub.poll(requests.request("GET", "/socket.io/"), source: "page", shown: "", reply: { _ in }))
        _ = poll("GET", "&t=1")
        let sid = (polls.first?.body).flatMap { StudioJSON(text: String($0.dropFirst())) }?["sid"]?.stringValue ?? ""
        check("polling: the handshake opens a session", polls.first?.body?.hasPrefix("0{") == true && !sid.isEmpty, polls.first?.body ?? "nil")
        _ = poll("POST", "&sid=\(sid)", body: "40")
        check("polling: a POST of packets answers ok", polls.last?.body == "ok")
        _ = poll("GET", "&sid=\(sid)")
        let batch = polls.last?.body?.split(separator: "\u{1e}").map(String.init) ?? []
        check("polling: the next GET carries the connect answer and the greeting", batch.count == 2 && batch[0].hasPrefix("40{") && batch[1].hasPrefix(#"42["hello""#),
              polls.last?.body ?? "nil")
        let waitingCount = polls.count
        _ = poll("GET", "&sid=\(sid)")
        check("polling: a GET with nothing to send waits", polls.count == waitingCount)
        _ = poll("POST", "&sid=\(sid)", body: #"421["get-rooms"]"#)
        check("polling: the waiting GET gets the acknowledgement", polls.contains { $0.body == #"431[["general","random"]]"# }, "\(polls.map { $0.body ?? "" })")
        _ = poll("GET", "&sid=unknown")
        check("polling: an unknown sid is refused", polls.last?.status == 400)
    }

    func phoenixJoin() -> StudioJSON? {
        // Supabase Realtime (Phoenix): join with postgres_changes, heartbeat, a change pushed to the matching binding.
        if case .accepted(_, let none) = open("ph1", "wss://abc.supabase.co/realtime/v1/websocket?apikey=test-key&vsn=1.0.0") {
            check("phoenix: nothing is sent before a join", none.isEmpty)
        } else { check("phoenix: open", false) }
        let join = studioFrameTexts(hub.receive(id: "ph1", text: #"{"topic":"realtime:public:messages","event":"phx_join","payload":{"config":{"broadcast":{"self":false},"presence":{"key":""},"postgres_changes":[{"event":"INSERT","schema":"public","table":"messages"}]},"access_token":"test-token"},"ref":"1","join_ref":"1"}"#))
        let joinReply = join.first.map(studioJSON) ?? .null
        let binding = joinReply["payload"]?["response"]?["postgres_changes"]?.arrayValue?.first
        check("phoenix: the join reply echoes the bindings with ids and no invented filter",
              joinReply["event"] == .string("phx_reply") && joinReply["payload"]?["status"] == .string("ok") && joinReply["ref"] == .string("1")
              && binding?["table"] == .string("messages") && binding?["event"] == .string("INSERT") && binding?["id"]?.numberValue != nil
              && binding?["filter"] == nil, join.first ?? "nil")
        check("phoenix: presence is announced on join", join.contains { studioJSON($0)["event"] == .string("presence_state") })
        check("phoenix: a heartbeat is answered", studioFrameTexts(hub.receive(id: "ph1", text: #"{"topic":"phoenix","event":"heartbeat","payload":{},"ref":"2"}"#)).first.map(studioJSON)?["payload"]?["status"] == .string("ok"))
        return binding
    }

    func phoenixChanges(_ binding: StudioJSON?) {
        pushed["ph1"] = []
        hub.entitiesChanged([StudioEntityChange(entity: "messages", kind: .create, record: studioJSON(#"{"id":9,"text":"Live"}"#), old: nil)])
        let change = studioFrameTexts(pushed["ph1"] ?? []).first.map(studioJSON) ?? .null
        check("phoenix: an insert is pushed as postgres_changes to the binding",
              change["event"] == .string("postgres_changes") && change["payload"]?["ids"] == .array([binding?["id"] ?? .null])
              && change["payload"]?["data"]?["type"] == .string("INSERT") && change["payload"]?["data"]?["record"]?["text"] == .string("Live")
              && change["payload"]?["data"]?["table"] == .string("messages"), change.text)
        pushed["ph1"] = []
        hub.entitiesChanged([StudioEntityChange(entity: "messages", kind: .update, record: studioJSON(#"{"id":9,"text":"Edited"}"#), old: studioJSON(#"{"id":9,"text":"Live"}"#))])
        check("phoenix: an update does not reach an INSERT binding", (pushed["ph1"] ?? []).isEmpty)
    }

    func phoenixArrays() {
        _ = open("ph2", "wss://abc.supabase.co/realtime/v1/websocket?vsn=2.0.0")
        let arrayJoin = studioFrameTexts(hub.receive(id: "ph2", text: #"["1","1","realtime:room","phx_join",{"config":{"broadcast":{"self":true}}}]"#))
        check("phoenix: vsn 2.0.0 answers in arrays", arrayJoin.first.map(studioJSON)?.arrayValue?[3] == .string("phx_reply"), "\(arrayJoin)")
        let echo = studioFrameTexts(hub.receive(id: "ph2", text: #"[null,"2","realtime:room","broadcast",{"type":"broadcast","event":"typing","payload":{"u":1}}]"#))
        check("phoenix: broadcast with self comes back", echo.first.map(studioJSON)?.arrayValue?[3] == .string("broadcast")
              && echo.first.map(studioJSON)?.arrayValue?[4]["event"] == .string("typing"), "\(echo)")
    }

    func graphQL() {
        // GraphQL over WebSocket (graphql-transport-ws): ack, a query answered at once, a subscription pushed by a write.
        if case .accepted(let chosen, _) = open("g1", "ws://localhost:5173/graphql", protocols: ["graphql-transport-ws"]) {
            check("graphql-ws: the subprotocol is chosen", chosen == "graphql-transport-ws")
        } else { check("graphql-ws: open", false) }
        check("graphql-ws: connection_init is acknowledged", studioFrameTexts(hub.receive(id: "g1", text: #"{"type":"connection_init","payload":{}}"#)) == [#"{"type":"connection_ack"}"#])
        check("graphql-ws: a subscription waits for writes", hub.receive(id: "g1", text: #"{"id":"1","type":"subscribe","payload":{"query":"subscription { messageAdded { id text __typename } }"}}"#).isEmpty)
        let queried = studioFrameTexts(hub.receive(id: "g1", text: #"{"id":"2","type":"subscribe","payload":{"query":"{ messages { text } }"}}"#))
        check("graphql-ws: a query is answered with next and complete", queried.count == 2 && studioJSON(queried[0])["type"] == .string("next")
              && studioJSON(queried[0])["payload"]?["data"]?["messages"]?.arrayValue?.isEmpty == false && studioJSON(queried[1])["type"] == .string("complete"), "\(queried)")
        pushed["g1"] = []
        hub.entitiesChanged([StudioEntityChange(entity: "messages", kind: .create, record: studioJSON(#"{"id":10,"text":"Sub"}"#), old: nil)])
        check("graphql-ws: a create is pushed to the subscription", studioFrameTexts(pushed["g1"] ?? []).first.map(studioJSON) == studioJSON(#"{"id":"1","type":"next","payload":{"data":{"messageAdded":{"id":10,"text":"Sub","__typename":"Message"}}}}"#),
              "\(pushed["g1"] ?? [])")
        _ = hub.receive(id: "g1", text: #"{"id":"1","type":"complete"}"#)
        pushed["g1"] = []
        hub.entitiesChanged([StudioEntityChange(entity: "messages", kind: .create, record: studioJSON(#"{"id":11,"text":"After"}"#), old: nil)])
        check("graphql-ws: complete ends the subscription", (pushed["g1"] ?? []).isEmpty)
        let missing = studioFrameTexts(hub.receive(id: "g1", text: #"{"id":"3","type":"subscribe","payload":{"query":"subscription { nothing { id } }"}}"#))
        check("graphql-ws: a subscription without a rule is a named error", missing.first.map(studioJSON)?["type"] == .string("error"), "\(missing)")
    }

    func changesAndClosing() {
        // Changes between states; closing.
        let diff = StudioEntityChange.diff(before: ["messages": [studioJSON(#"{"id":1,"text":"a"}"#), studioJSON(#"{"id":2,"text":"b"}"#)]],
                                           after: ["messages": [studioJSON(#"{"id":1,"text":"A"}"#), studioJSON(#"{"id":3,"text":"c"}"#)]], spec: cspec)
        check("changes: update, create and delete by id", diff.map(\.kind) == [.update, .create, .delete], "\(diff.map(\.kind))")
        pushed["a"] = []
        hub.closeAll(source: "page", code: 1012, reason: "reset")
        check("channels: the session closes connections with a close frame", pushed["a"]?.last == .close(code: 1012, reason: "reset") && hub.connections.isEmpty)
        check("channels: opens and closes are logged", logs.contains { $0.contains("open · raw channel chat") } && logs.contains { $0.contains("closed 1012") })
    }
}
