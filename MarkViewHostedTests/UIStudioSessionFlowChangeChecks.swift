// The main Studio session: changes, verification, undo and prepared requests.
import AppKit
import WebKit
import MarkViewCore
import XCTest
@testable import MarkView

extension StudioSessionFlow {
    func checkRetriedAndClarifiedEdit() async {
        // An edit the assistant gets wrong is retried once with the problem, then applied (EDIT-03).
        watchdog.reached("An edit the assistant gets wrong is retried once with the problem, then applied")
        assistant.lock.withLock {
            assistant.edits = [edit("missing", "<p>Five</p>", "<p>5</p>"), edit("fixed", "<p>Four</p>", "<p>4</p>")]
        }
        session.change("Use digits for the last paragraph")
        _ = await idle()
        let retried = session.history.last
        studioCheck("EDIT-03 an edit whose text is not found is retried once", retried?.status == .applied && file().contains("<p>4</p>"),
              "\(retried?.status.rawValue ?? "nil") \(retried?.answer ?? "")")
        let retryPrompt = studioAssistant.requests.last { $0.label == "ui-studio:edit" }?.prompt ?? ""
        studioCheck("EDIT-03 the retry tells the assistant what failed", retryPrompt.contains("<p>Five</p>") || retryPrompt.lowercased().contains("not found"))

        // A materially ambiguous request is clarified before anything is edited (REQ-004, EDIT-02).
        watchdog.reached("A materially ambiguous request is clarified before anything is edited")
        assistant.lock.withLock {
            assistant.edits = [["scope": "shared", "scopeNote": "The paragraphs share one style.", "needsClarification": true,
                                "question": "Only this paragraph, or every paragraph of the section?",
                                "options": ["Only this paragraph", "Every paragraph"], "summary": "", "edits": []],
                               edit("bold", "<p>One</p>", "<p><strong>One</strong></p>")]
        }
        let beforeClarification = file()
        session.change("Make the paragraph bold")
        _ = await idle()
        let asking = session.history.last
        studioCheck("REQ-004 an ambiguous request asks before editing", asking?.status == .clarification && asking?.options.count == 2
              && file() == beforeClarification, "\(asking?.status.rawValue ?? "nil")")
        if let asking {
            session.answerClarification(asking, choice: "Only this paragraph")
            _ = await idle()
            let clarified = session.history.last
            let clarifiedPrompt = studioAssistant.requests.last { $0.label == "ui-studio:edit" }?.prompt ?? ""
            studioCheck("REQ-004 the answer goes to the assistant and the change is applied", clarifiedPrompt.contains("Only this paragraph")
                  && clarified?.status == .applied && file().contains("<p><strong>One</strong></p>"), "\(clarified?.status.rawValue ?? "nil")")
            studioCheck("REQ-004 the answer reaches the assistant with the question it asked",
                  clarifiedPrompt.contains("Only this paragraph, or every paragraph of the section?"), String(clarifiedPrompt.suffix(900)))
            studioCheck("REQ-004 the answered question is not left open", !session.history.contains { $0.status == .clarification })
        }
    }

    func checkBrokenBuild() async {
        // A change that breaks the build: the failure is visible and the previous preview is stale (AC-15).
        watchdog.reached("A change that breaks the build")
        assistant.lock.withLock {
            assistant.edits = [edit("broken", "<ul id=\"list\"></ul>", "<ul id=\"list\"></ul><vite-error-overlay>Failed to compile app.js</vite-error-overlay>")]
        }
        session.change("Break the build")
        _ = await idle()
        let broken = session.history.last
        studioCheck("AC-15 a build failure fails the verification", broken?.checks.first?.passed == false, broken?.checks.map(\.name).joined(separator: ",") ?? "nil")
        studioCheck("AC-15 the build error is shown and the previous preview is marked stale", session.buildError != nil && session.stalePreview != nil
              && session.state == .degraded, "\(session.buildError ?? "nil") \(session.state)")
        if let broken {
            session.undo(broken.id)
            _ = await idle()
            studioCheck("AC-15 undoing the breaking change clears the stale preview", session.buildError == nil && session.stalePreview == nil,
                  session.buildError ?? "")
        }

        // BUG-067: a build error overlay that goes away without a reload (fast refresh fixed it, the dialog was
        // closed) clears the build error and the stale preview.
        watchdog.reached("A build error overlay that goes away clears the stale preview")
        _ = try? await session.call("document.body.appendChild(document.createElement('vite-error-overlay')).textContent = 'Failed to compile app.js'; return true;")
        let overlayShown = await studioWaitUntil(5) { session.buildError != nil && session.stalePreview != nil }
        _ = try? await session.call("document.querySelector('vite-error-overlay').remove(); return true;")
        let overlayCleared = await studioWaitUntil(5) { session.buildError == nil && session.stalePreview == nil }
        studioCheck("BUG-067 the stale preview clears when the build error overlay goes away", overlayShown && overlayCleared,
              "\(overlayShown) \(session.buildError ?? "nil")")
        studioCheck("BUG-067 the clearing signal is not listed as an empty event", !session.events.contains { $0.kind == .buildError && $0.detail.isEmpty })
    }

    func checkBuildFailureLogs() {
        // BUG-067: only compile and bundle failures in the dev server's log fail a change's rebuild check.
        let handled = """
            [fx] rates unavailable in client-web-app: Error: marketplace unreachable
                at fetchRates (lib/fx/server.ts:20:11)
             ⨯ Error: boom
                at Page (app/page.tsx:4:9)
            SyntaxError: Unexpected token < in JSON at position 0
            Error: connect ECONNREFUSED 127.0.0.1:5432
             GET /studio 200 in 1043ms
            """
        studioCheck("BUG-067 errors of an application that built are not build failures", StudioChangeFlow.buildFailure(in: handled) == nil,
              StudioChangeFlow.buildFailure(in: handled) ?? "")
        let failures = [
            " ⨯ ./app/page.tsx\nModule not found: Can't resolve './missing'",
            "Failed to compile.",
            " ⨯ ./app/page.tsx:3:7\nParsing ecmascript source code failed",
            "[vite] Internal server error: Transform failed with 1 error:",
            "[plugin:vite:react-babel] /src/App.tsx: Unexpected token (3:4)",
            "[vite] Pre-transform error: Failed to resolve import \"./x\" from \"src/App.tsx\". Does the file exist?",
            "✘ [ERROR] Expected \";\" but found \"x\"",
            "src/app.ts(3,7): error TS2322: Type 'string' is not assignable to type 'number'.",
            "ERROR in ./src/index.js 3:7",
            "SyntaxError: /app/src/App.js: Unexpected token (3:4)",
            "Error: \n  x Expected ';', got 'foo'\nCaused by:\n    Syntax Error",
        ]
        let missed = failures.filter { StudioChangeFlow.buildFailure(in: handled + "\n" + $0) == nil }
        studioCheck("BUG-067 compile and bundle failures of common dev servers are build failures", missed.isEmpty, missed.joined(separator: " || "))
    }

    func checkPreparedRequest() async {
        // An unknown request is prepared once, validated, registered and then served without the model (AC-05, AC-06).
        watchdog.reached("An unknown request is prepared once, validated, registered and then served without the model")
        assistant.lock.withLock {
            assistant.proposal = ["rules": [["id": "stats", "method": "GET", "path": "/api/stats", "operation": "respond",
                                             "responseStatus": 200, "responseBody": #"{"open":2}"#,
                                             "evidence": [["kind": "observation", "detail": "Requested by the page"]]]],
                                  "assumptions": ["The stats endpoint returns counts."]]
        }
        let callsBefore = studioAssistant.requests.filter { $0.label == "ui-studio:prepare" }.count
        let stats = await text("const r = await fetch('/api/stats'); return r.status + ' ' + await r.text();")
        studioCheck("AC-05 an unknown request is prepared and answered", stats == "200 {\"open\":2}", stats ?? "nil")
        let again = await text("const r = await fetch('/api/stats'); return String(r.status);")
        let callsAfter = studioAssistant.requests.filter { $0.label == "ui-studio:prepare" }.count
        studioCheck("AC-06 a registered rule serves later requests without the model", again == "200" && callsAfter == callsBefore + 1,
              "\(again ?? "nil") \(callsAfter - callsBefore)")
        studioCheck("SIM-05 the prepared rule is kept for later sessions", StudioStore.loadEnvironment(root)?.rules.contains { $0.id == "stats" } == true)
        let prepareRequest = studioAssistant.requests.last { $0.label == "ui-studio:prepare" }
        studioCheck("AC-17 preparation is read-only and has no web access", prepareRequest?.allowWeb == false
              && prepareRequest?.readableFolder?.standardizedFileURL.path == root.standardizedFileURL.path)
        studioCheck("AC-17 the model never sees confidential values", !(prepareRequest?.prompt.contains("markview-test-token") ?? true))
        assistant.lock.withLock { assistant.proposal = ["rules": [["id": "bad", "method": "GET", "path": "/api/broken", "operation": "list", "entity": "nothing"]]] }
        let invalid = await text("const r = await fetch('/api/broken'); return String(r.status);")
        studioCheck("AC-07 an invalid proposal ends in a controlled error", invalid == "503", invalid ?? "nil")
        studioCheck("AC-07 an invalid proposal changes nothing", StudioStore.loadEnvironment(root)?.rules.contains { $0.id == "bad" } != true)
    }

    func checkSlowRulePreparation() async {
        // BUG-089: a page's request whose rule takes long is answered "preparing" at once; the page is loaded again when the rule is ready.
        watchdog.reached("BUG-089 a slow rule is answered preparing, then the page is loaded again")
        scenarioBeforeBug089 = session.scenario
        let provisionalBefore = StudioRequestPath.provisionalAfter
        StudioRequestPath.provisionalAfter = 0.25
        let assistant: Assistant = self.assistant
        studioAssistant.answer = { request in
            if request.label == "ui-studio:prepare" { try await Task.sleep(nanoseconds: 650_000_000) }
            return try assistant.respond(request)
        }
        assistant.lock.withLock {
            assistant.proposal = ["rules": [["id": "slow-stats", "method": "GET", "path": "/api/slow-stats", "operation": "respond",
                                             "responseStatus": 200, "responseBody": #"{"open":7}"#,
                                             "evidence": [["kind": "observation", "detail": "Requested by the page"]]]],
                                  "assumptions": []]
        }
        let slowAsked = Date()
        let slow = await text("const r = await fetch('/api/slow-stats'); return r.status + ' ' + r.headers.get('x-markview-simulation');")
        let slowElapsed = Date().timeIntervalSince(slowAsked)
        studioCheck("BUG-089 the page's request is answered preparing long before its rule is ready", slow == "503 preparing" && slowElapsed < 2.0,
              "\(slow ?? "nil") after \(slowElapsed) s")
        let slowRegistered = await studioWaitUntil(10) { StudioStore.loadEnvironment(root)?.rules.contains { $0.id == "slow-stats" } == true }
        studioCheck("BUG-089 the rule is still prepared and kept after the page was answered", slowRegistered)
        let reloaded = await studioWaitUntil(10) { session.sessionLog.entries.contains { $0.text.contains("answered \"preparing\"; the page is loaded again once") } }
        _ = await studioWaitUntil(10) { session.state == .ready || session.state == .degraded }
        let served = await text("const r = await fetch('/api/slow-stats'); return r.status + ' ' + await r.text();")
        studioCheck("BUG-089 the page is loaded again once the rule is ready, and then served from it", reloaded && served == "200 {\"open\":7}",
              "\(reloaded) \(served ?? "nil")")
        StudioRequestPath.provisionalAfter = provisionalBefore
        studioAssistant.answer = { request in try assistant.respond(request) }
    }

    func checkRuleSurvivesScenarioSwitch() async {
        // BUG-089: switching the scenario does not throw away a rule that is being prepared.
        watchdog.reached("BUG-089 a rule in preparation survives a scenario switch")
        let assistant: Assistant = self.assistant
        let switchGate = StudioTestGate()
        studioAssistant.answer = { request in
            if request.label == "ui-studio:prepare" { try await switchGate.wait() }
            return try assistant.respond(request)
        }
        assistant.lock.withLock {
            assistant.proposal = ["rules": [["id": "survives", "method": "GET", "path": "/api/survives", "operation": "respond",
                                             "responseStatus": 200, "responseBody": #"{"kept":true}"#,
                                             "evidence": [["kind": "observation", "detail": "Requested by the page"]]]],
                                  "assumptions": []]
        }
        Task { _ = await text("const r = await fetch('/api/survives'); return String(r.status);") }
        _ = await studioWaitUntil(5) { session.preparation.records["GET /api/survives"]?.status == .preparing }
        var other = session.scenario
        other.id = "survive-switch"
        other.name = "Survive switch"
        session.activate(other)
        switchGate.release()
        _ = await idle()
        let survived = await studioWaitUntil(10) { StudioStore.loadEnvironment(root)?.rules.contains { $0.id == "survives" } == true }
        studioCheck("BUG-089 the rule prepared while the scenario changed is registered, not cancelled", survived
              && session.preparation.records["GET /api/survives"]?.status == .registered,
              "\(session.preparation.records["GET /api/survives"]?.status.rawValue ?? "nil") \(session.preparation.records["GET /api/survives"]?.message ?? "")")
        studioAssistant.answer = { request in try assistant.respond(request) }
    }

    func checkSignInCookies() async {
        // BUG-088: a restore for the same test user keeps the sign-in cookies; consent and the like are cleared; another user starts signed out.
        watchdog.reached("BUG-088 sign-in cookies survive a restore for the same test user")
        _ = await text("document.cookie = 'sb-demo-auth-token=abc123; path=/'; document.cookie = 'cookie_consent=yes; path=/'; return document.cookie;")
        var sameUser = session.scenario
        sameUser.id = "same-user"
        sameUser.name = "Same user"
        session.activate(sameUser)
        _ = await idle()
        let cookiesAfterSwitch = await text("return document.cookie;") ?? ""
        studioCheck("BUG-088 the sign-in cookie stays after a switch to a scenario of the same user, the consent cookie does not",
              cookiesAfterSwitch.contains("sb-demo-auth-token=abc123") && !cookiesAfterSwitch.contains("cookie_consent"), cookiesAfterSwitch)
        session.reset()
        _ = await idle()
        let cookiesAfterReset089 = await text("return document.cookie;") ?? ""
        studioCheck("BUG-088 Reset starts signed out, as before", !cookiesAfterReset089.contains("sb-demo-auth-token"), cookiesAfterReset089)
        _ = await text("document.cookie = 'sb-demo-auth-token=abc123; path=/'; return document.cookie;")
        var stranger = session.scenario
        stranger.id = "another-user"
        stranger.name = "Another user"
        stranger.role.user = .object(["id": .string("someone-else")])
        session.activate(stranger)
        _ = await idle()
        let afterOther = await text("return document.cookie;") ?? ""
        studioCheck("BUG-088 a scenario of another test user starts signed out", !afterOther.contains("sb-demo-auth-token"), afterOther)
        session.activate(scenarioBeforeBug089)
        _ = await idle()
    }

    func checkRealtimePreparation() async {
        // A WebSocket and a GraphQL field nothing answers yet are prepared like a request, then simulated (REQ-015).
        watchdog.reached("REQ-015 an unknown WebSocket and GraphQL field are prepared, then simulated")
        assistant.lock.withLock {
            assistant.proposal = ["rules": [], "assumptions": ["The page listens for live updates."], "graphql": "[]",
                                  "channels": #"[{"id":"live","path":"/ws/live","protocol":"raw","onConnect":[{"data":{"type":"hello"}}],"onMessage":[{"match":{"type":"ping"},"reply":[{"data":{"type":"pong"}}]}],"evidence":[{"kind":"observation","detail":"Opened by the page"}]}]"#]
        }
        let live = await text("""
            return await new Promise(resolve => {
              const ws = new WebSocket('/ws/live'); const log = [];
              ws.onmessage = e => { log.push(JSON.parse(e.data).type); if (log.length === 1) ws.send(JSON.stringify({ type: 'ping' })); else { ws.close(); resolve(log.join(',')); } };
              ws.onclose = e => { if (log.length < 2) resolve('closed ' + e.code); };
              setTimeout(() => resolve('timeout'), 30000);
            });
            """)
        studioCheck("REQ-015 an unknown WebSocket is prepared, then connects and answers", live == "hello,pong", live ?? "nil")
        let channelPrompt = studioAssistant.requests.last { $0.label == "ui-studio:prepare" }
        studioCheck("REQ-015 the preparation asks for a channel by its contract", channelPrompt?.prompt.contains("WS /ws/live") == true
              && channelPrompt?.prompt.contains("real-time connection") == true, channelPrompt.map { String($0.prompt.prefix(300)) } ?? "no prompt")
        // Environment persistence is queued on the session's I/O queue; the response can arrive before the file is written.
        let channelSaved = await studioWaitUntil(5) { StudioStore.loadEnvironment(root)?.channels?.contains { $0.id == "live" } == true }
        studioCheck("REQ-015 the prepared channel is kept for later sessions", channelSaved)
        // BUG-100: a page-initiated unsupported protocol is visible in the conversation as well as the log and environment.
        assistant.lock.withLock {
            assistant.proposal = ["rules": [], "assumptions": [], "graphql": "[]", "channels": "[]",
                                  "unsupported": true, "reason": "custom binary framing"]
        }
        let closed = await text("""
            return await new Promise(resolve => {
              const ws = new WebSocket('/ws/binary');
              ws.onclose = () => resolve('closed');
              setTimeout(() => resolve('timeout'), 30000);
            });
            """)
        studioCheck("BUG-100 an unsupported page channel is named in the turn, log and environment", closed == "closed"
              && session.conversation.contains { $0.answer.contains("WS /ws/binary") && $0.answer.contains("custom binary framing") }
              && session.sessionLog.entries.contains { $0.text.contains("/ws/binary") && $0.text.contains("custom binary framing") }
              && session.dependencies.contains { $0.id.contains("/ws/binary") && $0.mode == .unsupported && $0.note.contains("custom binary framing") })
        assistant.lock.withLock {
            assistant.proposal = ["rules": [], "assumptions": ["The page shows its team."], "channels": "[]",
                                  "graphql": #"[{"id":"q-team","kind":"query","field":"team","action":"respond","response":{"name":"Core","size":3}}]"#]
        }
        let team = await text("""
            const r = await fetch('/graphql', { method: 'POST', headers: { 'content-type': 'application/json' }, body: JSON.stringify({ query: '{ team { name } }' }) });
            return r.status + ' ' + JSON.stringify(await r.json());
            """)
        studioCheck("REQ-015 an unknown GraphQL field is prepared and answered for its selection", team == #"200 {"data":{"team":{"name":"Core"}}}"#, team ?? "nil")
        let operationSaved = await studioWaitUntil(5) { StudioStore.loadEnvironment(root)?.graphQL?.contains { $0.id == "q-team" } == true }
        studioCheck("REQ-015 the prepared operation is kept", operationSaved)
    }

    func checkNavigationStaysInside() async {
        // The page cannot leave the application (AC-16): another site is a local stand-in page, and nothing is sent (REQ-010).
        watchdog.reached("The page cannot leave the application")
        _ = try? await session.call("location.href = 'https://example.org/elsewhere'; return true;")
        _ = await studioWaitUntil(10) { session.webView.url?.host == "example.org" && !session.webView.isLoading }
        let standIn = await text("return document.getElementById('continue') ? document.title : '';")
        studioCheck("AC-16 the page cannot navigate away from the application",
              session.events.contains { $0.kind == .blocked && $0.detail.contains("example.org") } && standIn?.contains("nothing is sent") == true,
              standIn ?? "nil")
        _ = try? await session.call("document.getElementById('continue').click(); return true;")
        _ = await studioWaitUntil(10) { session.webView.url?.port == port && !session.webView.isLoading }
        let stillHere = await text("return location.origin;")
        studioCheck("REQ-010 Continue as Test User without a return address goes back to the application", stillHere?.contains("\(port)") == true,
              stillHere ?? "nil")
    }
}
