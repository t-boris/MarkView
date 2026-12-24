// REQ-015: real-time channel proposals, bridge messages and framing.
import AppKit
import MarkViewCore
import CryptoKit
import os
import Darwin
import WebKit
import XCTest
@testable import MarkView

@MainActor
final class StudioRealtimeModelChecks {
    var app: String = ""
    var origin: StudioBridge.Origin!
    var expectation: StudioBridge.Expectation!
    var vspec: StudioEnvironmentSpec!

    func context(_ contract: String) -> StudioPreparationContext {
        StudioPreparationContext(contract: contract, method: "GET", url: app + "/api/labels", headers: [:], body: nil, attempt: 1, problems: [])
    }
}

extension StudioRealtimeModelChecks {
    func checkEnvironmentFileCompatibility() {
        app = "http://localhost:5173"
        origin = StudioBridge.Origin(url: URL(string: app)!)!
        expectation = StudioBridge.Expectation(session: "s-1", generation: 3, origin: origin)
        // Older environment files load; damaged channel parts are left out instead of failing the file.
        let old = #"{"schemaVersion":1,"entities":[],"rules":[],"seed":{},"allowedRequests":[],"confidentialFields":[],"dependencies":[]}"#
        let oldSpec = try? JSONDecoder().decode(StudioEnvironmentSpec.self, from: Data(old.utf8))
        studioCheck("REQ-015 an environment file without channels or GraphQL loads", oldSpec != nil && oldSpec?.channels == nil && oldSpec?.graphQL == nil)
        let damaged = String(old.dropLast()) + #","channels":[{"id":"x","path":"/ws","protocol":"carrier-pigeon","onMessage":[5,{"match":{"type":"a"}}]},"oops",{"id":7}],"graphQL":[{"id":"g","field":"posts","kind":"nope"},{}]}"#
        let damagedSpec = try? JSONDecoder().decode(StudioEnvironmentSpec.self, from: Data(damaged.utf8))
        let usable = (damagedSpec?.channels ?? []).filter(\.isUsable)
        studioCheck("REQ-015 damaged channels and operations decode leniently", damagedSpec != nil && usable.count == 1 && usable.first?.wire == .raw
              && usable.first?.onMessage.count == 1 && (damagedSpec?.graphQL ?? []).filter(\.isUsable).first?.kind == .query,
              "\(damagedSpec.map { "\($0.channels ?? [])" } ?? "nil")")
        var roundTrip = StudioEnvironmentSpec()
        roundTrip.channels = [StudioChannel(id: "io", path: "/socket.io", wire: .socketio)]
        let encoded = (try? JSONEncoder().encode(roundTrip)).map { String(decoding: $0, as: UTF8.self) } ?? ""
        studioCheck("REQ-015 a channel's wire is saved as protocol", encoded.contains(#""protocol":"socketio""#)
              && (try? JSONDecoder().decode(StudioEnvironmentSpec.self, from: Data(encoded.utf8)))?.channels == roundTrip.channels)
    }

    func checkProposalValidation() {
        // Validation and registration of proposals with channels and operations only.
        vspec = StudioEnvironmentSpec()
        vspec.entities = [StudioEntity(name: "messages", fields: [])]
        var proposal = StudioProposal()
        proposal.channels = [StudioChannel(id: "chat", path: "/ws/chat", links: [StudioChannelLink(entity: "messages", message: StudioChannelMessage(data: .string("x")))])]
        proposal.graphQL = [StudioGraphQLOperation(id: "q", kind: .query, field: "messages", action: .list, entity: "messages")]
        studioCheck("REQ-015 a proposal with only a channel and an operation is valid", StudioValidator.problems(proposal: proposal, spec: vspec, state: [:]).isEmpty,
              "\(StudioValidator.problems(proposal: proposal, spec: vspec, state: [:]))")
        var vsim = StudioSimulator(spec: vspec, scenario: StudioScenario(id: "v", name: "V", kind: .populated), appOrigin: app)
        studioCheck("REQ-015 registration adds channels and operations", vsim.register(proposal).isEmpty && vsim.spec.channels?.first?.id == "chat"
              && vsim.spec.graphQL?.first?.id == "q")
        studioCheck("REQ-015 the same channel and operation are not registered twice", !vsim.register(proposal).isEmpty)
        var bad = StudioProposal()
        bad.channels = [StudioChannel(id: "c", path: "chat", wire: .raw, events: [StudioChannelEvent(everyMs: 10)],
                                      links: [StudioChannelLink(entity: "ghosts")])]
        bad.graphQL = [StudioGraphQLOperation(id: "g", field: "bad-name", action: .respond)]
        let problems = StudioValidator.problems(proposal: bad, spec: vspec, state: [:]).joined(separator: "\n")
        studioCheck("REQ-015 bad channels and operations are named", problems.contains("must start with /") && problems.contains("entity ghosts is not defined")
              && problems.contains("needs a message") && problems.contains("at least 250") && problems.contains("not a GraphQL name")
              && problems.contains("needs a response"), problems)
    }

    func checkPreparationPrompts() {
        // The preparation schema and prompts.
        let schema = StudioRealtimePrompts.schema(StudioPrompts.preparationSchema)
        studioCheck("REQ-015 the preparation schema requires channels and graphql", (schema["required"] as? [String] ?? []).contains("channels")
              && (schema["required"] as? [String] ?? []).contains("graphql") && (schema["properties"] as? [String: Any])?["graphql"] != nil)
        let structured: [String: Any] = ["unsupported": false, "reason": "", "assumptions": [], "entities": [], "records": [], "rules": [],
                                         "channels": #"[{"id":"chat","path":"/ws","protocol":"socketio","onConnect":[{"event":"hello","data":{"a":1}}]}]"#,
                                         "graphql": #"[{"id":"q","field":"posts","action":"list","entity":"posts"},{"bad":true}]"#]
        let parsed = StudioRealtimePrompts.proposal(StudioPrompts.proposal(from: structured), from: structured)
        studioCheck("REQ-015 channels and operations are read from the answer", parsed?.channels?.first?.wire == .socketio
              && parsed?.channels?.first?.onConnect.first?.event == "hello" && parsed?.graphQL?.count == 1)
        let withoutThem = StudioRealtimePrompts.proposal(StudioPrompts.proposal(from: ["rules": []]), from: ["rules": []])
        studioCheck("REQ-015 an answer without channels still reads", withoutThem != nil && withoutThem?.channels == nil)
        let system = StudioRealtimePrompts.system(StudioPrompts.preparationSystem)
        studioCheck("REQ-015 the preparation prompt no longer refuses GraphQL and WebSockets",
              !system.contains("cannot answer over HTTP: GraphQL") && system.contains("Supabase Realtime") && system.contains("graphql-ws"))
        let channelPrompt = StudioRealtimePrompts.prompt("base", context: context("WS /socket"), spec: vspec)
        studioCheck("REQ-015 a channel contract asks for a channel", channelPrompt.contains("real-time connection") && channelPrompt.hasPrefix("base"))
    }

    func checkBridgeChannelMessages() {
        // The bridge's channel messages.
        func message(_ fields: [String: Any]) -> [String: Any] {
            fields.merging(["session": "s-1", "generation": 3, "kind": "channel"]) { first, _ in first }
        }
        if case .success(.channel(let open)) = StudioBridge.validate(message(["action": "open", "id": "c3-1-ab", "url": "wss://abc.supabase.co/realtime/v1/websocket",
                                                                            "protocols": ["graphql-transport-ws"], "transport": "websocket"]),
                                                                   isMainFrame: true, origin: origin, expecting: expectation) {
            studioCheck("bridge: a channel open is accepted", open.url?.host == "abc.supabase.co" && open.protocols == ["graphql-transport-ws"])
        } else { studioCheck("bridge: a channel open is accepted", false) }
        let refusedOpen = StudioBridge.validate(message(["action": "open", "id": "c1", "url": "file:///etc/passwd", "transport": "websocket"]),
                                                isMainFrame: true, origin: origin, expecting: expectation)
        let badCode = StudioBridge.validate(message(["action": "close", "id": "c1", "code": 1006]), isMainFrame: true, origin: origin, expecting: expectation)
        let badProtocol = StudioBridge.validate(message(["action": "open", "id": "c1", "url": "ws://localhost:5173/x", "transport": "websocket", "protocols": ["a b"]]),
                                                isMainFrame: true, origin: origin, expecting: expectation)
        studioCheck("bridge: a channel to a non-web URL, a reserved close code and a bad subprotocol are refused",
              refusedOpen == .failure(.malformed("channel url")) && badCode == .failure(.malformed("channel close code"))
              && badProtocol == .failure(.malformed("channel protocols")), "\(refusedOpen) \(badCode) \(badProtocol)")
        if case .success(.channel(let binary)) = StudioBridge.validate(message(["action": "send", "id": "c1", "binary": Data([1, 2, 3]).base64EncodedString()]),
                                                                     isMainFrame: true, origin: origin, expecting: expectation) {
            studioCheck("bridge: a binary message arrives as bytes", binary.binary == Data([1, 2, 3]))
        } else { studioCheck("bridge: binary message", false) }
    }

    func checkWebSocketFrames() {
        // WebSocket framing and server-sent events.
        studioCheck("websocket: the accept key of RFC 6455", StudioWebSocketCodec.acceptKey("dGhlIHNhbXBsZSBub25jZQ==") == "s3pPLMBiTxaQ9kYGzzhZRbK+xOo=")
        var decoder = StudioWebSocketCodec.Decoder()
        let hello = StudioWebSocketCodec.frame(.text, Data("Hello".utf8), masked: true)
        let firstPart = (try? decoder.feed(hello.prefix(3))) ?? [.close(nil, "error")]
        let secondPart = (try? decoder.feed(hello.dropFirst(3))) ?? []
        studioCheck("websocket: a masked frame in two pieces", firstPart.isEmpty && secondPart == [.text("Hello")])
        let fragmented = StudioWebSocketCodec.frame(.text, Data("Hel".utf8), masked: true, fin: false) + StudioWebSocketCodec.frame(.ping, Data("p".utf8), masked: true)
            + StudioWebSocketCodec.frame(.continuation, Data("lo".utf8), masked: true)
        studioCheck("websocket: fragments with a ping between them", (try? decoder.feed(fragmented)) == [.ping(Data("p".utf8)), .text("Hello")])
        let long = String(repeating: "a", count: 70_000)
        studioCheck("websocket: a 64-bit length frame", (try? decoder.feed(StudioWebSocketCodec.frame(.text, Data(long.utf8), masked: true))) == [.text(long)])
        studioCheck("websocket: a close frame carries its code", (try? decoder.feed(StudioWebSocketCodec.frame(.close, Data([0x03, 0xE8]) + Data("bye".utf8), masked: true)))
              == [.close(1000, "bye")])
    }

    func checkRefusedFramesAndStreams() {
        var strict = StudioWebSocketCodec.Decoder()
        do { _ = try strict.feed(StudioWebSocketCodec.frame(.text, Data("x".utf8))); studioCheck("websocket: an unmasked client frame is refused", false) } catch let failure as StudioWebSocketCodec.Decoder.Failure {
            studioCheck("websocket: an unmasked client frame is refused", failure.code == 1002)
        } catch { studioCheck("websocket: unmasked", false) }
        var big = StudioWebSocketCodec.Decoder()
        do { _ = try big.feed(StudioWebSocketCodec.frame(.binary, Data(count: StudioWebSocketCodec.maxMessage + 1), masked: true)); studioCheck("websocket: too large", false) } catch let failure as StudioWebSocketCodec.Decoder.Failure {
            studioCheck("websocket: a frame over the limit closes with 1009", failure.code == 1009)
        } catch { studioCheck("websocket: too large", false) }
        studioCheck("sse: an event with lines and an id", String(decoding: StudioWebSocketCodec.event(name: "update", data: "a\nb", id: "7"), as: UTF8.self)
              == "event: update\ndata: a\ndata: b\nid: 7\n\n")
        studioCheck("streams: an Upgrade and an event-stream request are recognised",
              StudioWebSocketCodec.kind(method: "GET", headers: ["upgrade": "websocket", "connection": "keep-alive, Upgrade", "sec-websocket-key": "k",
                                                                 "sec-websocket-protocol": "graphql-transport-ws, graphql-ws"])
                  == .webSocket(protocols: ["graphql-transport-ws", "graphql-ws"])
              && StudioWebSocketCodec.kind(method: "GET", headers: ["accept": "text/event-stream"]) == .eventSource
              && StudioWebSocketCodec.kind(method: "POST", headers: ["accept": "text/event-stream"]) == nil)
    }
}
