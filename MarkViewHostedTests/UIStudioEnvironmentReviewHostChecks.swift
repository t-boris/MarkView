// DEC-015: the one-time review of a prepared environment.
import AppKit
import WebKit
import MarkViewCore
import XCTest
@testable import MarkView

/// The page of the Fix data checks, with Studio's own repair on (the default): the error is repaired at open, shown with Undo, never
/// repeated, and what the person undid is not repaired again; an error the assistant judges not caused by data is asked about once.
/// DEC-015: an environment prepared before envelopes and state-following lists existed is reviewed once, and the page then works.
@MainActor
func environmentReviewChecks() async {
    let run = StudioEnvironmentReviewChecks()
    run.defineReviewPage()
    run.stubReviewAnswer()
    defer { studioAssistant.answer = run.previous }
    await run.openReviewedProject()
    defer { try? run.fm.removeItem(at: run.root) }
    await run.checkPendingDialog()
    await run.checkReviewNotRepeated()
    await run.checkUnreviewedEnvironments()
    try? run.fm.removeItem(at: run.off)
    try? run.fm.removeItem(at: run.seen)
}

@MainActor
final class StudioEnvironmentReviewChecks {
    var fm: FileManager!
    var previous: UIStudioAssistantFixture.Handler!
    var root: URL!
    var before: Int = 0
    var session: StudioSession!
    var reviewed: Bool = false
    var seen: URL!
    var off: URL!
    var page: String = ""

    func makeRoot(_ name: String, reviewed: Bool) -> URL {
        let root = fm.temporaryDirectory.appendingPathComponent("markview-ui-studio-\(name)-\(UUID().uuidString)").resolvingSymlinksInPath()
        try? fm.createDirectory(at: root, withIntermediateDirectories: true)
        try? page.write(to: root.appendingPathComponent("index.html"), atomically: true, encoding: .utf8)
        func record(_ id: Int, _ name: String) -> StudioJSON { .object(["id": .number(Double(id)), "name": .string(name)]) }
        func fixed(_ result: StudioJSON) -> StudioFixedResponse { StudioFixedResponse(status: 200, body: .object(["ok": .bool(true), "result": result])) }
        var env = StudioEnvironmentSpec()
        env.entities = [StudioEntity(name: "items", fields: [StudioField(name: "name", type: "string", required: true)])]
        var list = StudioRule(id: "list-items", method: "GET", path: "/api/items", operation: .list, entity: "items")
        list.envelope = #"{"ok":true,"result":{{data}}}"#
        env.rules = [list,
                     StudioRule(id: "pending-fixed", method: "GET", path: "/api/pending", operation: .respond,
                                response: fixed(.array([record(1, "Solve the CAPTCHA"), record(2, "Confirm the email")]))),
                     StudioRule(id: "answer-fixed", method: "POST", path: "/api/pending/answer", operation: .respond, response: fixed(.null))]
        env.seed = ["items": [record(1, "Atlas"), record(2, "Borealis")]]
        env.map = StudioEnvironmentMap(status: .complete, appFolder: ".", inventoried: true)
        env.prepareScreens = false
        if reviewed { env.envelopes = [] }
        try? StudioStore.saveEnvironment(env, root: root)
        return root
    }

    func reviews() -> [CLICompletion.Request] { studioAssistant.requests.filter { $0.label == "ui-studio:review" } }
}

extension StudioEnvironmentReviewChecks {
    func defineReviewPage() {
        watchdog.reached("DEC-015 an environment prepared before envelopes existed is reviewed once and the page then works")
        page = """
        <!doctype html><html><head><meta charset="utf-8"><title>Review</title></head><body>
        <ul id="list"></ul><div id="dialog"></div><button id="done">I'm done</button>
        <script>
        async function call(url, body) {
          const r = await fetch(url, body ? { method: 'POST', headers: { 'content-type': 'application/json' }, body: JSON.stringify(body) } : {});
          const j = await r.json();
          if (!j.ok) throw new Error('envelope: ' + (j.error ? j.error.code : 'no ok'));
          return j.result;
        }
        async function load() {
          try {
            const items = await call('/api/items');
            document.getElementById('list').innerHTML = items.map(i => '<li>' + i.name + '</li>').join('');
            const pending = await call('/api/pending');
            document.getElementById('dialog').textContent = pending.length ? 'Pending: ' + pending.length : 'Clear';
          } catch (e) { document.getElementById('list').textContent = 'ERROR ' + e.message; }
        }
        document.getElementById('done').onclick = async () => {
          const pending = await call('/api/pending');
          if (pending.length) { await call('/api/pending/answer', { id: pending[0].id, answer: 'done' }); }
          await load();
        };
        load();
        </script></body></html>
        """
        fm = FileManager.default
    }

    func stubReviewAnswer() {
        let answer: [String: Any] = [
            "unsupported": false, "reason": "", "assumptions": [],
            "entities": [["name": "pending", "idField": "id", "fields": [["name": "name", "type": "string", "required": false, "enumValues": [], "references": ""]]]],
            "records": [["entity": "pending", "json": #"[{"id":1,"name":"Solve the CAPTCHA"},{"id":2,"name":"Confirm the email"}]"#]],
            "rules": [["id": "pending-list", "method": "GET", "path": "/api/pending", "operation": "list", "entity": "pending", "envelope": "", "idParam": "",
                       "filters": [], "include": [], "responseStatus": 0, "responseBody": "", "evidence": [["kind": "contract", "detail": "the page lists them"]]],
                      ["id": "pending-answer", "method": "POST", "path": "/api/pending/answer", "operation": "delete", "entity": "pending", "envelope": "",
                       "idParam": "id", "filters": [], "include": [], "responseStatus": 0, "responseBody": "", "evidence": [["kind": "contract", "detail": "the dialog's button"]]]],
            "envelopes": [["prefix": "/api/", "resultKey": "result", "successFields": #"{"ok": true}"#, "failure": ""]],
            "replaces": ["pending-fixed", "answer-fixed"], "links": [], "notes": "The answers are wrapped in ok/result; the pending list is state.",
        ]
        previous = studioAssistant.answer
        studioAssistant.answer = { request in
            if request.label == "ui-studio:review" { return try CLICompletion.Result(text: "", structured: answer, inputTokens: 10, outputTokens: 5, costUSD: 0.01) }
            return try CLICompletion.Result(text: "", structured: ["rules": [], "assumptions": []], inputTokens: 1, outputTokens: 1, costUSD: 0)
        }
    }

    func openReviewedProject() async {
        root = makeRoot("review", reviewed: false)
        before = reviews().count
        let port = studioFreePort()
        session = StudioSession(root: root)
        session.start(WebAppTarget(folder: root, label: "review", command: "python3 -m http.server \(port) --bind 127.0.0.1", ports: [port]))
        _ = await studioWaitUntil(90) { [.ready, .degraded, .failed].contains(session.state) && session.busy == nil }
        studioCheck("DEC-015 the session opens", session.appURL != nil, "\(session.state) \(session.stateDetail)")
        reviewed = await studioWaitUntil(120) { session.spec.envelopes != nil && session.busy == nil }
        studioCheck("DEC-015 the environment is reviewed once at open, with one assistant call", reviewed && reviews().count == before + 1,
              "\(reviews().count - before) \(session.sessionLog.entries.suffix(4).map(\.text).joined(separator: " | "))")
        let request = reviews().last
        studioCheck("DEC-015 the review is read-only and shows the rules and the fixed bodies", request?.allowWeb == false
              && request?.prompt.contains("pending-fixed") == true && request?.prompt.contains("[fixed: ") == true,
              String(request?.prompt.prefix(300) ?? "nil"))
        studioCheck("DEC-015 the review's work is in the environment: envelope, state, no fixed answers, cleaned template",
              session.spec.envelopes?.first?.prefix == "/api/" && session.spec.rules.contains { $0.id == "pending-answer" && $0.idParam == "id" }
                && !session.spec.rules.contains { $0.id == "pending-fixed" } && session.spec.rules.first { $0.id == "list-items" }?.envelope == nil,
              "\(session.spec.rules.map(\.id))")
        studioCheck("DEC-015 the log says what was reviewed", session.sessionLog.entries.contains { $0.text.hasPrefix("Reviewed how the application reads responses") },
              session.sessionLog.entries.suffix(5).map(\.text).joined(separator: " | "))
    }

    func checkPendingDialog() async {
        func shown(_ id: String) async -> String { ((try? await session.call("return document.getElementById('\(id)').textContent;")) as? String) ?? "" }
        var list = ""
        for _ in 0..<100 where list != "AtlasBorealis" {
            list = await shown("list")
            if list != "AtlasBorealis" { try? await Task.sleep(nanoseconds: 200_000_000) }
        }
        studioCheck("DEC-015 the page that showed an envelope error lists the items", list == "AtlasBorealis", list)
        let dialog = await shown("dialog")
        studioCheck("DEC-015 the pending dialog shows both questions", dialog == "Pending: 2", dialog)
        _ = try? await session.call("document.getElementById('done').click(); return true;")
        var afterOne = ""
        for _ in 0..<50 where afterOne != "Pending: 1" {
            afterOne = await shown("dialog")
            if afterOne != "Pending: 1" { try? await Task.sleep(nanoseconds: 200_000_000) }
        }
        studioCheck("DEC-015 pressing I'm done removes that question", afterOne == "Pending: 1", afterOne)
        _ = try? await session.call("document.getElementById('done').click(); return true;")
        var cleared = ""
        for _ in 0..<50 where cleared != "Clear" {
            cleared = await shown("dialog")
            if cleared != "Clear" { try? await Task.sleep(nanoseconds: 200_000_000) }
        }
        studioCheck("DEC-015 the dialog is gone once every question is answered", cleared == "Clear", cleared)
        let saved = StudioStore.loadEnvironment(root)
        studioCheck("DEC-015 the review is saved with the project", saved?.envelopes?.count == 1 && saved?.rules.contains { $0.id == "pending-answer" } == true)
        await session.close()
    }

    func checkReviewNotRepeated() async {
        // Opened again: it is not asked again.
        let againPort = studioFreePort()
        let again = StudioSession(root: root)
        again.start(WebAppTarget(folder: root, label: "review", command: "python3 -m http.server \(againPort) --bind 127.0.0.1", ports: [againPort]))
        _ = await studioWaitUntil(90) { [.ready, .degraded, .failed].contains(again.state) && again.busy == nil }
        try? await Task.sleep(nanoseconds: 4_000_000_000)
        studioCheck("DEC-015 a reviewed environment is not reviewed again", reviews().count == before + 1, "\(reviews().count - before)")
        await again.close()
    }

    func checkUnreviewedEnvironments() async {
        // An environment that says it was looked at ("none") is left alone, and so is one where the person turned the automation off.
        seen = makeRoot("review-seen", reviewed: true)
        off = makeRoot("review-off", reviewed: false)
        var offSpec = StudioStore.loadEnvironment(off) ?? StudioEnvironmentSpec()
        offSpec.autoRepair = false
        try? StudioStore.saveEnvironment(offSpec, root: off)
        for folder in [seen, off] as [URL] {
            let otherPort = studioFreePort()
            let other = StudioSession(root: folder)
            other.start(WebAppTarget(folder: folder, label: "review", command: "python3 -m http.server \(otherPort) --bind 127.0.0.1", ports: [otherPort]))
            _ = await studioWaitUntil(90) { [.ready, .degraded, .failed].contains(other.state) && other.busy == nil }
            try? await Task.sleep(nanoseconds: 4_000_000_000)
            await other.close()
        }
        studioCheck("DEC-015 an environment already looked at, or with automatic repair off, is not reviewed", reviews().count == before + 1, "\(reviews().count - before)")
    }
}
