// REQ-020: Studio repairs a page by itself, also in hash-routed applications.
import AppKit
import WebKit
import MarkViewCore
import XCTest
@testable import MarkView

@MainActor
func autoRepairChecks() async {
    let run = StudioAutoRepairChecks()
    run.prepareAutoRepair()
    defer { studioAssistant.answer = run.previous }
    await run.openAutoRepairedProject()
    defer { try? run.fm.removeItem(at: run.root) }
    await run.checkRepairedPage()
    await run.checkUndoRepair()
    await run.checkFixProblems()
    await run.checkSwitchOff()
    await run.checkNotDataError()
    try? run.fm.removeItem(at: run.second)
}

@MainActor
final class StudioAutoRepairChecks {
    var fm: FileManager!
    var answers: FixAnswers!
    var previous: UIStudioAssistantFixture.Handler!
    var root: URL!
    var before: Int = 0
    var session: StudioSession!
    var second: URL!
    var fixPage: String = ""

    func makeRoot(_ name: String, autoRepair: Bool? = nil) -> URL {
        let root = fm.temporaryDirectory.appendingPathComponent("markview-ui-studio-\(name)-\(UUID().uuidString)").resolvingSymlinksInPath()
        try? fm.createDirectory(at: root, withIntermediateDirectories: true)
        try? fixPage.write(to: root.appendingPathComponent("index.html"), atomically: true, encoding: .utf8)
        func bundle(_ id: Int, _ name: String) -> StudioJSON { .object(["id": .number(Double(id)), "name": .string(name), "status": .string("draft")]) }
        var env = StudioEnvironmentSpec()
        env.entities = [StudioEntity(name: "bundles", fields: [StudioField(name: "name", type: "string", required: true), StudioField(name: "status", type: "string")])]
        env.rules = [StudioRule(id: "list-bundles", method: "GET", path: "/api/bundles", operation: .list, entity: "bundles")]
        env.seed = ["bundles": [bundle(1, "One"), bundle(2, "Two"), bundle(3, "Three")]]
        env.map = StudioEnvironmentMap(status: .complete, appFolder: ".", inventoried: true)
        env.autoRepair = autoRepair
        try? StudioStore.saveEnvironment(env, root: root)
        return root
    }

    func fixRequests() -> [CLICompletion.Request] { studioAssistant.requests.filter { $0.label == "ui-studio:fix-data" } }

    func environmentFile() -> String { (try? String(contentsOf: StudioStore.environmentURL(root), encoding: .utf8)) ?? "" }

    func listText() async -> String {
        ((try? await session.call("return Array.from(document.querySelectorAll('#list li')).map(l => l.textContent).join(',');")) as? String) ?? ""
    }
}

extension StudioAutoRepairChecks {
    func prepareAutoRepair() {
        watchdog.reached("REQ-020 Studio repairs a page error caused by the simulated data by itself, with Undo")
        fixPage = """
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
        fm = FileManager.default
        answers = FixAnswers()
        previous = studioAssistant.answer
        let answers: FixAnswers = self.answers
        studioAssistant.answer = { request in
            if request.label == "ui-studio:fix-data" {
                return try CLICompletion.Result(text: "", structured: answers.next(), inputTokens: 10, outputTokens: 5, costUSD: 0)
            }
            return try CLICompletion.Result(text: "", structured: ["rules": [], "assumptions": []], inputTokens: 1, outputTokens: 1, costUSD: 0)
        }
    }

    func openAutoRepairedProject() async {
        // At open, with the answer the assistant gives for the vivaa case.
        root = makeRoot("auto")
        answers.set([fixAnswer(["1", "2", "3"])])
        before = fixRequests().count
        let port = studioFreePort()
        session = StudioSession(root: root)
        session.start(WebAppTarget(folder: root, label: "bundles", command: "python3 -m http.server \(port) --bind 127.0.0.1", ports: [port]))
        _ = await studioWaitUntil(90) { [.ready, .degraded, .failed].contains(session.state) && session.busy == nil }
        studioCheck("REQ-020 the session opens", session.appURL != nil, "\(session.state) \(session.stateDetail)")
        let repaired = await studioWaitUntil(180) { session.repair.repairUndo != nil && session.busy == nil }
        studioCheck("REQ-020 the error is repaired by itself, with one assistant call", repaired && fixRequests().count == before + 1, "\(fixRequests().count - before) \(session.notice ?? "nil")")
        studioCheck("REQ-020 the repair is marked automatic and says what it did",
              session.repair.repairUndo?.automatic == true && session.repair.repairUndo?.summary.contains("bundles.status") == true, session.repair.repairUndo?.summary ?? "nil")
        let logged = session.sessionLog.entries.map(\.text)
        studioCheck("REQ-020 the log says that Studio repaired it by itself",
              logged.contains { $0.hasPrefix("Repairing by itself:") } && logged.contains { $0.hasPrefix("Repaired by itself:") } && logged.contains("Fixed data: bundles.status draft → editable in 3 records"),
              logged.suffix(14).joined(separator: "\n"))
    }

    func checkRepairedPage() async {
        var shown = ""
        for _ in 0..<100 where shown != "EDITABLE,EDITABLE,EDITABLE" {
            shown = await listText()
            if shown != "EDITABLE,EDITABLE,EDITABLE" { try? await Task.sleep(nanoseconds: 200_000_000) }
        }
        studioCheck("REQ-020 the page shows the repaired data", shown == "EDITABLE,EDITABLE,EDITABLE", shown)
        studioCheck("REQ-020 the repaired data is saved", environmentFile().contains("editable") && !environmentFile().contains("draft"))
        try? await Task.sleep(nanoseconds: 3_600_000_000)
        studioCheck("REQ-020 nothing is repeated once the page is clean", fixRequests().count == before + 1 && session.repair.fixableErrors.isEmpty, "\(fixRequests().count - before)")
    }

    func checkUndoRepair() async {
        // Undo: the old values are back, the page shows the error again, and the person's decision stands.
        session.repair.undoRepair()
        _ = await studioWaitUntil(120) { session.busy == nil }
        studioCheck("REQ-020 Undo writes the records back as they were", session.spec.seed["bundles"]?.allSatisfy { $0["status"] == .string("draft") } == true
              && environmentFile().contains("draft") && !environmentFile().contains("editable") && session.repair.repairUndo == nil, environmentFile().prefix(200).description)
        let erred = await studioWaitUntil(30) { !session.repair.fixableErrors.isEmpty }
        studioCheck("REQ-020 the undone error is reported again by the page", erred)
        try? await Task.sleep(nanoseconds: 2_800_000_000)
        studioCheck("REQ-020 what the person undid is not repaired again by itself", fixRequests().count == before + 1, "\(fixRequests().count - before)")
        studioCheck("REQ-020 the Log still offers the click", session.repair.repairItems(automatic: false).contains { $0.kind == .dataError })
    }

    func checkFixProblems() async {
        // Fix problems is the click, and it repairs what the person asked for although Studio would not.
        answers.set([fixAnswer(["1", "2", "3"])])
        session.repair.fixProblems()
        _ = await studioWaitUntil(180) { session.busy == nil && fixRequests().count == before + 2 }
        _ = await studioWaitUntil(30) { session.repair.repairUndo != nil && session.busy == nil }
        studioCheck("REQ-019 Fix problems repairs the error on the click", fixRequests().count == before + 2 && session.repair.repairUndo?.automatic == false
              && session.spec.seed["bundles"]?.allSatisfy { $0["status"] == .string("editable") } == true, "\(fixRequests().count - before)")
    }

    func checkSwitchOff() async {
        // The switch: off means nothing by itself, and the choice is saved with the project.
        session.setAutoRepair(false)
        let switchSaved = await studioWaitUntil(15) { environmentFile().contains("\"autoRepair\" : false") }
        studioCheck("REQ-020 the switch is saved in the environment", session.spec.autoRepair == false && switchSaved, environmentFile().prefix(200).description)
        session.repair.undoRepair()
        _ = await studioWaitUntil(120) { session.busy == nil }
        _ = await studioWaitUntil(30) { !session.repair.fixableErrors.isEmpty }
        try? await Task.sleep(nanoseconds: 2_800_000_000)
        studioCheck("REQ-020 with the switch off nothing is repaired by itself", fixRequests().count == before + 2, "\(fixRequests().count - before)")
        await session.close()
    }

    func checkNotDataError() async {
        // An error the assistant judges not caused by data is asked about once, and says where to look.
        second = makeRoot("notdata")
        answers.set([["kind": "not_data", "summary": "The label table has no entry for the status.", "codePointer": "index.html:9", "changes": []]])
        let askedBefore = fixRequests().count
        let secondPort = studioFreePort()
        let other = StudioSession(root: second)
        other.start(WebAppTarget(folder: second, label: "bundles", command: "python3 -m http.server \(secondPort) --bind 127.0.0.1", ports: [secondPort]))
        _ = await studioWaitUntil(90) { [.ready, .degraded, .failed].contains(other.state) && other.busy == nil }
        let asked = await studioWaitUntil(120) { fixRequests().count == askedBefore + 1 && other.busy == nil }
        studioCheck("REQ-020 an error is asked about once at open", asked, "\(fixRequests().count - askedBefore)")
        try? await Task.sleep(nanoseconds: 2_800_000_000)
        studioCheck("REQ-020 a not-data answer is never asked again by itself", fixRequests().count == askedBefore + 1, "\(fixRequests().count - askedBefore)")
        studioCheck("REQ-020 nothing was changed and no Undo is offered", other.repair.repairUndo == nil && other.spec.seed["bundles"]?.allSatisfy { $0["status"] == .string("draft") } == true)
        let key = other.sessionLog.entries.compactMap(\.errorKey).first ?? ""
        studioCheck("REQ-019 the Log marks the row as not caused by data", !key.isEmpty && other.repair.notDataKeys.contains(key)
              && StudioProblem.classify(kind: .page, problem: true, text: "runtimeError: x", errorKey: key, notData: other.repair.notDataKeys) == .notData, "\(other.repair.notDataKeys)")
        studioCheck("REQ-019 the click is still allowed", other.repair.repairItems(automatic: false).isEmpty == false || other.repair.fixableKeys.contains(key))
        await other.close()
    }
}

/// A hash-routed application: moving between its screens changes only the fragment, which WebKit treats as a navigation inside the
/// same document. The page must still start again, or its requests are rejected as stale and the load never finishes.
@MainActor
func hashRouteChecks() async {
    let run = StudioHashRouteChecks()
    await run.prepareHashProject()
    defer { try? run.fm.removeItem(at: run.root) }
    await run.checkHashRouteScenarios()
}

@MainActor
final class StudioHashRouteChecks {
    var fm: FileManager!
    var root: URL!
    var attention: StudioScenario!
    var accounts: StudioScenario!
    var session: StudioSession!
}

extension StudioHashRouteChecks {
    func prepareHashProject() async {
        watchdog.reached("REQ-020 a hash-routed application starts a fresh page for every scenario")
        fm = FileManager.default
        root = fm.temporaryDirectory.appendingPathComponent("markview-ui-studio-hash-\(UUID().uuidString)").resolvingSymlinksInPath()
        try? fm.createDirectory(at: root, withIntermediateDirectories: true)
        try? """
            <!doctype html><html><head><meta charset="utf-8"><title>Hash</title></head><body>
            <p id="where"></p><p id="data">loading</p>
            <script>
            document.getElementById('where').textContent = location.hash;
            fetch('/api/items').then(r => r.json()).then(items => { document.getElementById('data').textContent = 'items:' + items.length; })
              .catch(e => { document.getElementById('data').textContent = 'failed:' + e.message; });
            </script></body></html>
            """.write(to: root.appendingPathComponent("index.html"), atomically: true, encoding: .utf8)
        var env = StudioEnvironmentSpec()
        env.entities = [StudioEntity(name: "items", fields: [StudioField(name: "name", type: "string")])]
        env.rules = [StudioRule(id: "list-items", method: "GET", path: "/api/items", operation: .list, entity: "items")]
        env.seed = ["items": [.object(["id": .number(1), "name": .string("a")]), .object(["id": .number(2), "name": .string("b")])]]
        env.map = StudioEnvironmentMap(status: .complete, appFolder: ".", inventoried: true)
        env.autoRepair = false
        try? StudioStore.saveEnvironment(env, root: root)
        func scenario(_ id: String, _ route: String) -> StudioScenario {
            var made = StudioScenario(id: id, name: id, kind: .custom)
            made.route = route
            made.contractFingerprint = StudioScenarioCompatibility.fingerprint(made, spec: env)
            try? StudioStore.saveScenario(made, root: root)
            return made
        }
        attention = scenario("attention", "/#/attention")
        accounts = scenario("accounts", "/#/accounts")
        let port = studioFreePort()
        session = StudioSession(root: root)
        session.start(WebAppTarget(folder: root, label: "hash", command: "python3 -m http.server \(port) --bind 127.0.0.1", ports: [port]))
        _ = await studioWaitUntil(90) { [.ready, .degraded, .failed].contains(session.state) && session.busy == nil }
    }

    func checkHashRouteScenarios() async {
        func page() async -> String {
            ((try? await session.call("return document.getElementById('where').textContent + '|' + document.getElementById('data').textContent;")) as? String) ?? ""
        }
        session.activate(attention)
        _ = await studioWaitUntil(120) { session.busy == nil && session.scenario.id == "attention" }
        var shown = ""
        for _ in 0..<60 where shown != "#/attention|items:2" {
            shown = await page()
            if shown != "#/attention|items:2" { try? await Task.sleep(nanoseconds: 250_000_000) }
        }
        studioCheck("REQ-020 the first hash route loads and its request is answered", shown == "#/attention|items:2", shown)
        let generation = session.pageGeneration
        session.activate(accounts)
        _ = await studioWaitUntil(120) { session.busy == nil && session.scenario.id == "accounts" }
        shown = ""
        for _ in 0..<60 where shown != "#/accounts|items:2" {
            shown = await page()
            if shown != "#/accounts|items:2" { try? await Task.sleep(nanoseconds: 250_000_000) }
        }
        studioCheck("REQ-020 another hash route starts the page again, so its script runs and its request is answered", shown == "#/accounts|items:2", shown)
        studioCheck("REQ-020 the new page has a new generation", session.pageGeneration > generation, "\(generation) → \(session.pageGeneration)")
        studioCheck("REQ-020 the session is ready, not waiting for a load that never finishes", session.state == .ready
              && !session.sessionLog.entries.contains { $0.text.contains("did not finish loading") }, "\(session.state) \(session.stateDetail)")
        studioCheck("REQ-020 the log says why an empty page was loaded first",
              session.sessionLog.entries.contains { $0.text.contains("differs from the page's only by its fragment") })
        studioCheck("REQ-019 no rejection of an earlier generation is counted as a problem",
              !session.sessionLog.entries.contains { $0.problem && $0.text.contains("of an earlier generation") })
        await session.close()
    }
}
