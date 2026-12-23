// REQ-017: Fix data repairs the simulated records.
import AppKit
import WebKit
import MarkViewCore
import XCTest
@testable import MarkView

/// The answers the stand-in assistant gives Fix data, in order; none queued is a not-data answer.
final class FixAnswers: @unchecked Sendable {
    private let lock = NSLock()
    private var queue: [[String: Any]] = []
    func set(_ answers: [[String: Any]]) { lock.withLock { queue = answers } }
    func next() -> [String: Any] {
        lock.withLock {
            queue.isEmpty ? ["kind": "not_data", "summary": "Nothing to correct.", "codePointer": "", "changes": []] : queue.removeFirst()
        }
    }
}

func fixAnswer(_ ids: [String], status: String = "editable", reason: String = "app.js reads LABELS[status]") -> [String: Any] {
    ["kind": "data", "summary": "The code knows editable and locked.", "codePointer": "",
     "changes": ids.map { ["entity": "bundles", "id": $0, "field": "status", "valueJSON": "\"\(status)\"", "reason": reason] }]
}

@MainActor
func fixDataChecks() async {
    let run = StudioFixDataChecks()
    run.prepareFixProject()
    defer { try? run.fm.removeItem(at: run.root) }
    await run.openFixSession()
    await run.checkNotDataAnswer()
    run.checkNotDataChangesNothing()
    await run.checkRefusedThenAccepted()
    await run.checkScenarioRecords()
}

@MainActor
final class StudioFixDataChecks {
    var fm: FileManager!
    var root: URL!
    var mine: StudioScenario!
    var answers: FixAnswers!
    var session: StudioSession!
    var error: StudioDataFix.PageError?
    var seedBefore: [String : [StudioJSON]] = [:]
    var fileBefore: String = ""
    var shown: String = ""

    func fixRequests() -> [CLICompletion.Request] { studioAssistant.requests.filter { $0.label == "ui-studio:fix-data" } }

    func listText() async -> String {
        ((try? await session.call("return Array.from(document.querySelectorAll('#list li')).map(l => l.textContent).join(',');")) as? String) ?? ""
    }

    func environmentFile() -> String { (try? String(contentsOf: StudioStore.environmentURL(root), encoding: .utf8)) ?? "" }
}

extension StudioFixDataChecks {
    func prepareFixProject() {
        watchdog.reached("REQ-017 Fix data repairs the simulated data a page error came from")
        let fixPage = """
        <!doctype html><html><head><meta charset="utf-8"><title>Bundles</title></head><body>
        <ul id="list"></ul>
        <script>
        const LABELS = { editable: 'Editable', locked: 'Locked' };
        (async () => {
          const bundles = await (await fetch('/api/bundles')).json();
          document.getElementById('list').innerHTML = bundles.map(b => '<li>' + LABELS[b.status].toUpperCase() + '</li>').join('');
        })();
        </script></body></html>
        """
        // A page whose code knows two bundle statuses and fails on the simulated `draft` (the vivaa case, BUG-080). A top-level
        // constant would not exist yet when run() starts (main.swift initializes globals in order).
        fm = FileManager.default
        root = fm.temporaryDirectory.appendingPathComponent("markview-ui-studio-fix-\(UUID().uuidString)").resolvingSymlinksInPath()
        try? fm.createDirectory(at: root, withIntermediateDirectories: true)
        try? fixPage.write(to: root.appendingPathComponent("index.html"), atomically: true, encoding: .utf8)
        func bundle(_ id: Int, _ name: String, _ status: String = "draft") -> StudioJSON {
            .object(["id": .number(Double(id)), "name": .string(name), "status": .string(status)])
        }
        var env = StudioEnvironmentSpec()
        env.entities = [StudioEntity(name: "bundles", fields: [StudioField(name: "name", type: "string", required: true), StudioField(name: "status", type: "string")])]
        env.rules = [StudioRule(id: "list-bundles", method: "GET", path: "/api/bundles", operation: .list, entity: "bundles")]
        env.seed = ["bundles": [bundle(1, "One"), bundle(2, "Two"), bundle(3, "Three")]]
        env.map = StudioEnvironmentMap(status: .complete, appFolder: ".", inventoried: true)
        // This part checks the person's click; Studio's own repair is switched off for it (REQ-020 has its own checks below).
        env.autoRepair = false
        try? StudioStore.saveEnvironment(env, root: root)
        mine = StudioScenario(id: "mine", name: "Mine", kind: .custom)
        mine.data = ["bundles": [bundle(1, "Mine one"), bundle(7, "Only mine")]]
        mine.contractFingerprint = StudioScenarioCompatibility.fingerprint(mine, spec: env)
        try? StudioStore.saveScenario(mine, root: root)
    }

    func openFixSession() async {
        answers = FixAnswers()
        let answers: FixAnswers = self.answers
        studioAssistant.answer = { request in
            if request.label == "ui-studio:fix-data" {
                return try CLICompletion.Result(text: "", structured: answers.next(), inputTokens: 10, outputTokens: 5, costUSD: 0)
            }
            return try CLICompletion.Result(text: "", structured: ["rules": [], "assumptions": []], inputTokens: 1, outputTokens: 1, costUSD: 0)
        }
        let port = studioFreePort()
        session = StudioSession(root: root)
        session.start(WebAppTarget(folder: root, label: "bundles", command: "python3 -m http.server \(port) --bind 127.0.0.1", ports: [port]))
        _ = await studioWaitUntil(90) { [.ready, .degraded, .failed].contains(session.state) && session.busy == nil }
        studioCheck("REQ-017 the session opens", session.appURL != nil, "\(session.state) \(session.stateDetail)")

        // AC1: the error is offered in the banner (fixableErrors) and on its row in the Log, and nothing runs without a click.
        let offered = await studioWaitUntil(30) { !session.repair.fixableErrors.isEmpty }
        error = session.repair.fixableErrors.first
        studioCheck("REQ-017 a page error caused by the simulated data is offered Fix data", offered && error?.key.contains("LABELS") == true, "\(session.repair.fixableErrors.map(\.key))")
        studioCheck("REQ-017 its row in the Log carries the action", session.sessionLog.entries.contains { $0.errorKey == error?.key && $0.kind == .page && $0.problem })
        try? await Task.sleep(nanoseconds: 1_000_000_000)
        studioCheck("REQ-017 with the automatic repair off nothing is sent to the assistant without a click", fixRequests().isEmpty)
    }

    func checkNotDataAnswer() async {
        // AC3: an error that data did not cause changes nothing, and the same error is offered again.
        seedBefore = session.spec.seed
        fileBefore = environmentFile()
        answers.set([["kind": "not_data", "summary": "The label table has no entry for the status.", "codePointer": "index.html:9", "changes": []]])
        session.repair.fixData()
        _ = await studioWaitUntil(120) { session.busy == nil }
        studioCheck("REQ-017 one call is made per click", fixRequests().count == 1, "\(fixRequests().count)")
        let first = fixRequests().first
        let prompt = first?.prompt ?? ""
        studioCheck("REQ-017 the assistant reads the project read-only, with a strict schema", first?.readableFolder?.standardizedFileURL.path == session.root.path
              && first?.jsonSchema != nil && first?.systemPrompt?.contains("You are read-only") == true && first?.allowWeb == false)
        studioCheck("REQ-017 the prompt has the error, the route, what the page was answered with and the records",
              prompt.contains("LABELS") && prompt.contains("Route: /") && prompt.contains("GET /api/bundles (rule list-bundles, list) → 200")
              && prompt.contains(#""status":"draft""#) && prompt.contains("- bundles (id field id, 3 records)") && prompt.contains(".markview/studio/environment.json"), prompt)
    }

    func checkNotDataChangesNothing() {
        studioCheck("REQ-017 a not-data answer changes nothing and points at the code", session.spec.seed == seedBefore && environmentFile() == fileBefore
              && session.notice?.contains("data did not cause this error") == true && session.notice?.contains("index.html:9") == true
              && session.notice?.contains("Nothing was changed") == true, session.notice ?? "nil")
        studioCheck("REQ-017 the error is still there, so Fix data is offered again", session.repair.fixableErrors.contains { $0.key == error?.key })
    }

    func checkRefusedThenAccepted() async {
        // AC3 + guards: a refused answer is sent back once with its reasons; the corrected answer is applied.
        answers.set([fixAnswer(["404"]), fixAnswer(["1", "2", "3"])])
        session.repair.fixData()
        _ = await studioWaitUntil(180) { session.busy == nil }
        let requests = fixRequests()
        studioCheck("REQ-017 a refused answer is asked for again once", requests.count == 3, "\(requests.count)")
        let retried = requests.last?.prompt ?? ""
        studioCheck("REQ-017 the second request names why the first was refused", retried.contains("Your previous corrections were refused") && retried.contains("id 404"), retried.suffix(400).description)

        // AC4: validated, saved in environment.json, logged, and the page reloads on the corrected data.
        studioCheck("REQ-017 the corrections are in the seed", session.spec.seed["bundles"]?.allSatisfy { $0["status"] == .string("editable") } == true
              && session.spec.seed["bundles"]?.map { $0["name"]?.stringValue ?? "" } == ["One", "Two", "Three"], "\(session.spec.seed)")
        let saved = await studioWaitUntil(15) { environmentFile().contains("editable") && !environmentFile().contains("draft") }
        studioCheck("REQ-017 the corrected records are saved in .markview/studio/environment.json", saved, environmentFile().prefix(300).description)
        let logged = session.sessionLog.entries.map(\.text)
        studioCheck("REQ-017 the log says what was fixed and why", logged.contains("Fixed data: bundles.status draft → editable in 3 records")
              && logged.contains { $0.hasPrefix("Reason: app.js reads LABELS[status]") }, logged.suffix(12).joined(separator: "\n"))
        shown = ""
        for _ in 0..<100 where shown != "EDITABLE,EDITABLE,EDITABLE" {
            shown = await listText()
            if shown != "EDITABLE,EDITABLE,EDITABLE" { try? await Task.sleep(nanoseconds: 200_000_000) }
        }
        studioCheck("REQ-017 the page reloads and shows the corrected data", shown == "EDITABLE,EDITABLE,EDITABLE", shown)
        studioCheck("REQ-017 the fixed error is not offered again", session.repair.fixableErrors.isEmpty, "\(session.repair.fixableErrors.map(\.key))")
        try? await Task.sleep(nanoseconds: 1_500_000_000)
        studioCheck("REQ-017 nothing more is sent without another click", fixRequests().count == 3, "\(fixRequests().count)")
    }

    func checkScenarioRecords() async {
        // A scenario with its own records: its record and the seed's are corrected, the scenario file is saved again.
        session.activate(mine)
        _ = await studioWaitUntil(120) { session.busy == nil }
        let again = await studioWaitUntil(30) { !session.repair.fixableErrors.isEmpty }
        studioCheck("REQ-017 the same error on another scenario's data is offered again", again && session.repair.fixableErrors.first?.key.contains("LABELS") == true)
        answers.set([fixAnswer(["1", "7"])])
        session.repair.fixData()
        _ = await studioWaitUntil(180) { session.busy == nil }
        studioCheck("REQ-017 the scenario's own records are corrected", session.scenario.data?["bundles"]?.allSatisfy { $0["status"] == .string("editable") } == true
              && session.scenario.revision == 2, "\(String(describing: session.scenario.data)) \(session.scenario.revision)")
        let file = StudioStore.loadScenarios(root).first { $0.id == "mine" }
        studioCheck("REQ-017 the scenario file is saved with the corrected records", file?.data?["bundles"]?.allSatisfy { $0["status"] == .string("editable") } == true
              && file?.data?["bundles"]?.count == 2 && file?.revision == 2, "\(String(describing: file?.data))")
        shown = ""
        for _ in 0..<100 where shown != "EDITABLE,EDITABLE" {
            shown = await listText()
            if shown != "EDITABLE,EDITABLE" { try? await Task.sleep(nanoseconds: 200_000_000) }
        }
        studioCheck("REQ-017 the page shows the scenario's corrected records", shown == "EDITABLE,EDITABLE", shown)
        studioCheck("REQ-017 the seed of the other scenarios stays corrected too", session.spec.seed["bundles"]?.allSatisfy { $0["status"] == .string("editable") } == true)
        await session.close()
    }
}
