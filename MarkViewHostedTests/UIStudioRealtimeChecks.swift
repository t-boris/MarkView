// Real-time channels and GraphQL (REQ-015).
import Foundation
import XCTest

@testable import MarkView

/// Simulated WebSocket, Socket.IO, Supabase Realtime, EventSource and GraphQL in a page.
enum StudioRealtimeChecks: StudioWebChecks {
    @MainActor
    static func run(_ harness: UIStudioWebHarness) async {
        let saved = harness.simulator
        harness.simulator = StudioSimulator(spec: realtimeSpec(), scenario: StudioScenario(id: "live", name: "Live", kind: .populated), appOrigin: harness.origin.text)
        harness.channelHub = harness.makeChannelHub()
        let rejectedBefore = harness.rejected.count
        let realtimePage = """
        <!doctype html><html><head><meta charset="utf-8"><title>Live</title></head><body><ul id="posts"></ul>
        <script>
        window.postsShown = fetch('/graphql', { method: 'POST', headers: { 'content-type': 'application/json' },
            body: JSON.stringify({ query: 'query Posts { posts { id title } }' }) })
          .then(r => r.json()).then(body => { document.getElementById('posts').innerHTML = body.data.posts.map(p => '<li>' + p.title + '</li>').join(''); return true; });
        </script></body></html>
        """
        await harness.load(realtimePage)
        await harness.settle(0.3)
        await devServerSockets(harness)
        await graphQLQuery(harness)
        await rawSocket(harness)
        await binaryAndFailures(harness)
        await socketIO(harness)
        await supabase(harness)
        await serverSentEvents(harness)
        await graphQLSubscription(harness)
        await resetAndLog(harness, rejectedBefore: rejectedBefore)

        harness.channelHub?.closeAll()
        harness.channelHub = nil
        harness.simulator = saved
        await harness.load(uiStudioHarnessPage)
        await harness.settle()
    }

    @MainActor
    static func realtimeSpec() -> StudioEnvironmentSpec {
        var spec = StudioEnvironmentSpec()
        spec.entities = [StudioEntity(name: "messages", fields: [StudioField(name: "text", type: "string", required: true)]),
                         StudioEntity(name: "posts", fields: [StudioField(name: "title", type: "string", required: true)])]
        spec.seed = ["messages": [json(#"{"id":1,"text":"Hello"}"#)], "posts": [json(#"{"id":1,"title":"First"}"#), json(#"{"id":2,"title":"Second"}"#)]]
        spec.rules = [StudioRule(id: "messages-create", method: "POST", path: "/api/messages", operation: .create, entity: "messages")]
        spec.channels = [
            StudioChannel(id: "chat", path: "/ws/chat", wire: .raw, onConnect: [StudioChannelMessage(data: json(#"{"type":"welcome"}"#))],
                          onMessage: [StudioChannelReply(match: ["type": .string("ping")], reply: [StudioChannelMessage(data: json(#"{"type":"pong"}"#))]),
                                      StudioChannelReply(match: ["size": .number(3)], reply: [StudioChannelMessage(event: "binary", data: .string("{{message.binary}}"))])],
                          links: [StudioChannelLink(entity: "messages", on: [.create], message: StudioChannelMessage(data: json(#"{"type":"new","message":"{{record}}"}"#)))]),
            StudioChannel(id: "io", path: "/socket.io", wire: .socketio, onConnect: [StudioChannelMessage(event: "hello", data: json(#"{"user":"test"}"#))],
                          onMessage: [StudioChannelReply(match: ["event": .string("get-rooms")], reply: [StudioChannelMessage(data: json(#"["general","random"]"#))])]),
            StudioChannel(id: "realtime", path: "wss://abc.supabase.co/realtime/v1/websocket", wire: .phoenix),
            StudioChannel(id: "feed", path: "/api/stream", wire: .raw, onConnect: [StudioChannelMessage(event: "hello", data: json(#"{"ok":true}"#))]),
            StudioChannel(id: "gql", path: "/graphql", wire: .graphqlWS),
        ]
        spec.graphQL = [StudioGraphQLOperation(id: "q-posts", kind: .query, field: "posts", action: .list, entity: "posts"),
                        StudioGraphQLOperation(id: "m-post", kind: .mutation, field: "createPost", action: .create, entity: "posts"),
                        StudioGraphQLOperation(id: "s-post", kind: .subscription, field: "postAdded", action: .get, entity: "posts", on: [.create])]
        return spec
    }

    /// The development server's own sockets stay real.
    @MainActor
    static func devServerSockets(_ harness: UIStudioWebHarness) async {
        // The development server's own sockets stay real; nothing about them crosses the bridge.
        watchdog.reached("REQ-015 hot reload sockets stay real")
        let openedBefore = harness.channelMessages.count
        let real = await harness.text("""
            const sockets = [new WebSocket('ws://localhost:5173/_next/webpack-hmr'), new WebSocket('ws://localhost:5173/', 'vite-hmr'),
              new WebSocket('/ws'), new WebSocket('ws://localhost:5173/sockjs-node/123/abc/websocket'), new WebSocket('/some/dev/reload')];
            const kinds = sockets.map(s => Object.getPrototypeOf(s) === window.__NativeWebSocket.prototype ? 'real' : 'simulated');
            const source = new EventSource('/__dev/reload');
            kinds.push(Object.getPrototypeOf(source) === window.__NativeEventSource.prototype ? 'real' : 'simulated');
            kinds.push(String(sockets[0] instanceof WebSocket));
            sockets.forEach(s => s.close()); source.close();
            return kinds.join(',');
            """)
        await harness.settle(0.2)
        check("REQ-015 hot reload and other dev-server sockets keep the real WebSocket and EventSource", real == "real,real,real,real,real,real,true", real)
        check("REQ-015 a kept socket sends nothing over the bridge", harness.channelMessages.count == openedBefore,
              "\(harness.channelMessages.dropFirst(openedBefore).map { $0.url?.absoluteString ?? "" })")
    }

    @MainActor
    static func graphQLQuery(_ harness: UIStudioWebHarness) async {
        // A GraphQL query renders from the simulated state.
        watchdog.reached("REQ-015 GraphQL")
        let rendered = await harness.text("await window.postsShown; return document.getElementById('posts').textContent;")
        check("REQ-015 a GraphQL query renders the simulated records", rendered == "FirstSecond", rendered)
    }

    @MainActor
    static func rawSocket(_ harness: UIStudioWebHarness) async {
        // A raw WebSocket: connect message, a reply, a close with code; a REST write pushed through the entity link.
        watchdog.reached("REQ-015 raw WebSocket")
        let raw = await harness.text("""
            return await new Promise(resolve => {
              const ws = new WebSocket('ws://localhost:5173/ws/chat'); const log = ['state:' + ws.readyState];
              ws.onopen = () => { log.push('open:' + ws.readyState); ws.send(JSON.stringify({ type: 'ping' })); };
              ws.onmessage = e => { log.push(e.data); if (JSON.parse(e.data).type === 'pong') ws.close(4000, 'done'); };
              ws.onerror = () => log.push('error');
              ws.onclose = e => { log.push('close:' + e.code + ':' + e.reason + ':' + e.wasClean + ':' + ws.readyState); resolve(log.join('|')); };
              setTimeout(() => resolve('timeout ' + log.join('|')), 5000);
            });
            """)
        check("REQ-015 a simulated WebSocket connects, gets the connect message, sends and gets the reply, and closes",
              raw == #"state:0|open:1|{"type":"welcome"}|{"type":"pong"}|close:4000:done:true:3"#, raw)
        let pushed = await harness.text("""
            return await new Promise(resolve => {
              const ws = new WebSocket('ws://localhost:5173/ws/chat');
              ws.onmessage = e => {
                const message = JSON.parse(e.data);
                if (message.type === 'welcome') fetch('/api/messages', { method: 'POST', headers: { 'content-type': 'application/json' }, body: JSON.stringify({ text: 'Live' }) });
                if (message.type === 'new') { ws.close(); resolve(message.message.text + ' ' + message.message.id); }
              };
              setTimeout(() => resolve('timeout'), 5000);
            });
            """)
        check("REQ-015 a REST write is pushed to the open WebSocket", pushed == "Live 2", pushed)
    }

    @MainActor
    static func binaryAndFailures(_ harness: UIStudioWebHarness) async {
        let binary = await harness.text("""
            return await new Promise(resolve => {
              const ws = new WebSocket('ws://localhost:5173/ws/chat'); ws.binaryType = 'arraybuffer';
              ws.onopen = () => ws.send(new Uint8Array([1, 2, 3]));
              ws.onmessage = e => { if (e.data instanceof ArrayBuffer) { ws.close(); resolve(Array.from(new Uint8Array(e.data)).join(',')); } };
              setTimeout(() => resolve('timeout'), 5000);
            });
            """)
        check("REQ-015 binary messages travel as ArrayBuffer", binary == "1,2,3", binary)
        let errors = await harness.text("""
            const ws = new WebSocket('ws://localhost:5173/ws/chat'); const out = [];
            try { ws.send('early'); } catch (e) { out.push(e.name); }
            try { ws.close(1006); } catch (e) { out.push(e.name); }
            try { new WebSocket('ftp://example.org/'); } catch (e) { out.push(e.name); }
            ws.close(); return out.join(',');
            """)
        check("REQ-015 the simulated WebSocket throws like the browser's", errors == "InvalidStateError,InvalidAccessError,SyntaxError", errors)
        let unknown = await harness.text("""
            return await new Promise(resolve => {
              const ws = new WebSocket('ws://localhost:5173/api/nothing-here'); const log = [];
              ws.onerror = () => log.push('error'); ws.onclose = e => { log.push('close:' + e.code); resolve(log.join('|')); };
              setTimeout(() => resolve('timeout'), 5000);
            });
            """)
        check("REQ-015 a socket no channel answers fails like a refused connection", unknown == "error|close:1006", unknown)
    }

    @MainActor
    static func socketIO(_ harness: UIStudioWebHarness) async {
        // Socket.IO over a WebSocket and over long-polling.
        watchdog.reached("REQ-015 Socket.IO")
        let socketIO = await harness.text("""
            return await new Promise(resolve => {
              const ws = new WebSocket('ws://localhost:5173/socket.io/?EIO=4&transport=websocket'); const log = [];
              ws.onmessage = e => {
                const packet = String(e.data); log.push(packet.slice(0, 2));
                if (packet[0] === '0') ws.send('40');
                if (packet.startsWith('40')) ws.send('421["get-rooms"]');
                if (packet.startsWith('42')) log.push(packet);
                if (packet.startsWith('431')) { log.push(packet); ws.close(); resolve(log.join('|')); }
              };
              setTimeout(() => resolve('timeout ' + log.join('|')), 5000);
            });
            """)
        check("REQ-015 Socket.IO: open, connect, greeting and acknowledgement", socketIO == #"0{|40|42|42["hello",{"user":"test"}]|43|431[["general","random"]]"#, socketIO)
        let polling = await harness.text("""
            const base = '/socket.io/?EIO=4&transport=polling';
            const open = await (await fetch(base + '&t=1')).text();
            const sid = JSON.parse(open.slice(1)).sid;
            const posted = await (await fetch(base + '&sid=' + sid, { method: 'POST', body: '40' })).text();
            const next = await (await fetch(base + '&sid=' + sid)).text();
            return [open.slice(0, 2), posted, next.split('\\u001e').map(p => p.slice(0, 2)).join('+')].join('|');
            """)
        check("REQ-015 Socket.IO long-polling from the page", polling == "0{|ok|40+42", polling)
    }

    @MainActor
    static func supabase(_ harness: UIStudioWebHarness) async {
        // Supabase Realtime: a join with postgres_changes, then a write pushed as a change.
        watchdog.reached("REQ-015 Supabase Realtime")
        let supabase = await harness.text("""
            return await new Promise(resolve => {
              const ws = new WebSocket('wss://abc.supabase.co/realtime/v1/websocket?apikey=test-key&vsn=1.0.0');
              ws.onopen = () => ws.send(JSON.stringify({ topic: 'realtime:public:messages', event: 'phx_join', ref: '1', join_ref: '1',
                payload: { config: { postgres_changes: [{ event: '*', schema: 'public', table: 'messages' }] } } }));
              ws.onmessage = e => {
                const m = JSON.parse(e.data);
                if (m.event === 'phx_reply' && m.ref === '1') fetch('/api/messages', { method: 'POST', headers: { 'content-type': 'application/json' }, body: JSON.stringify({ text: 'Realtime' }) });
                if (m.event === 'postgres_changes') { ws.close(); resolve(m.payload.data.type + ' ' + m.payload.data.table + ' ' + m.payload.data.record.text); }
              };
              setTimeout(() => resolve('timeout'), 5000);
            });
            """)
        check("REQ-015 Supabase Realtime pushes a REST insert to the joined channel", supabase == "INSERT messages Realtime", supabase)
    }

    @MainActor
    static func serverSentEvents(_ harness: UIStudioWebHarness) async {
        // Server-sent events.
        watchdog.reached("REQ-015 EventSource")
        let events = await harness.text("""
            return await new Promise(resolve => {
              const source = new EventSource('/api/stream'); const log = ['state:' + source.readyState];
              source.onopen = () => log.push('open:' + source.readyState);
              source.addEventListener('hello', e => { log.push(e.data); source.close(); log.push('closed:' + source.readyState); resolve(log.join('|')); });
              setTimeout(() => resolve('timeout ' + log.join('|')), 5000);
            });
            """)
        check("REQ-015 a simulated EventSource opens and receives named events", events == #"state:0|open:1|{"ok":true}|closed:2"#, events)
    }

    @MainActor
    static func graphQLSubscription(_ harness: UIStudioWebHarness) async {
        // GraphQL subscriptions over graphql-ws, fed by a mutation over HTTP.
        watchdog.reached("REQ-015 graphql-ws")
        let subscription = await harness.text("""
            return await new Promise(resolve => {
              const ws = new WebSocket('ws://localhost:5173/graphql', 'graphql-transport-ws'); const log = [ws.protocol || 'none'];
              ws.onopen = () => { log.push(ws.protocol); ws.send(JSON.stringify({ type: 'connection_init' })); };
              ws.onmessage = e => {
                const m = JSON.parse(e.data); log.push(m.type);
                if (m.type === 'connection_ack') {
                  ws.send(JSON.stringify({ id: '1', type: 'subscribe', payload: { query: 'subscription { postAdded { id title } }' } }));
                  // The mutation follows once the subscription is registered.
                  setTimeout(() => fetch('/graphql', { method: 'POST', headers: { 'content-type': 'application/json' },
                    body: JSON.stringify({ query: 'mutation($t: String!) { createPost(input: { title: $t }) { id } }', variables: { t: 'Third' } }) }), 300);
                }
                if (m.type === 'next') { log.push(m.payload.data.postAdded.title); ws.close(); resolve(log.join('|')); }
              };
              setTimeout(() => resolve('timeout ' + log.join('|')), 5000);
            });
            """)
        check("REQ-015 a graphql-ws subscription receives a mutation's record", subscription == "none|graphql-transport-ws|connection_ack|next|Third", subscription)
    }

    @MainActor
    static func resetAndLog(_ harness: UIStudioWebHarness, rejectedBefore: Int) async {
        // A Reset closes the page's connections with a close frame.
        let resetClose = await harness.text("""
            window.__resetClose = new Promise(resolve => { const ws = new WebSocket('ws://localhost:5173/ws/chat');
              ws.onopen = () => resolve(new Promise(done => { ws.onclose = e => done(e.code + ' ' + e.reason); })); });
            return 'started';
            """)
        await harness.settle(0.3)
        harness.channelHub?.closeAll(source: "page", code: 1012, reason: "The simulated service was reset.")
        let closedByReset = await harness.text("return await (await window.__resetClose);")
        check("REQ-015 a Reset closes the page's sockets with 1012", resetClose == "started" && closedByReset == "1012 The simulated service was reset.", closedByReset)
        check("REQ-015 channel messages pass the bridge's validation", harness.rejected.count == rejectedBefore,
              harness.rejected.dropFirst(rejectedBefore).joined(separator: "; "))
        check("REQ-015 opens, messages and closes are logged", harness.channelLog.contains { $0.contains("open · raw channel chat") }
              && harness.channelLog.contains { $0.contains("→") } && harness.channelLog.contains { $0.contains("closed") }, harness.channelLog.joined(separator: "\n"))
    }

    static func json(_ text: String) -> StudioJSON {
        StudioJSON(text: text) ?? .null
    }
}
