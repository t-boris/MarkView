// REQ-021: the main screens are prepared ahead.
import AppKit
import WebKit
import MarkViewCore
import XCTest
@testable import MarkView

@MainActor
func screenPreparationChecks() async {
    let run = StudioScreenPreparationChecks()
    await run.prepareScreenFixtures()
    defer { studioAssistant.answer = run.previous }
    await run.openScreensProject()
    defer { try? run.fm.removeItem(at: run.root) }
    defer { run.window.orderOut(nil) }
    await run.checkScreensPrepared()
    await run.checkScreensSaved()
    await run.checkPreparedScreenOpens()
    await run.checkUnreachableScreen()
    await run.checkStaleScreens()
    await run.checkScreensAfterReopen()
    await run.checkScreensSwitchOff()
    try? run.fm.removeItem(at: run.quiet)
}

@MainActor
final class StudioScreenPreparationChecks {
    var fm: FileManager!
    var calls: ScreenCalls!
    var previous: UIStudioAssistantFixture.Handler!
    var root: URL!
    var session: StudioSession!
    var window: NSWindow!
    var baseID: String = ""
    var listedBefore: Int = 0
    var preparedBefore: Int = 0
    var generation: Int = 0
    var quiet: URL!

    func makeRoot(_ name: String, prepareScreens: Bool? = nil) -> URL {
        let root = fm.temporaryDirectory.appendingPathComponent("markview-ui-studio-\(name)-\(UUID().uuidString)").resolvingSymlinksInPath()
        try? fm.createDirectory(at: root, withIntermediateDirectories: true)
        try? "<!doctype html><html><head><meta charset=\"utf-8\"><title>Desk</title></head><body><div id=\"home\">Home</div></body></html>\n"
            .write(to: root.appendingPathComponent("index.html"), atomically: true, encoding: .utf8)
        try? "<!doctype html><html><head><meta charset=\"utf-8\"><title>Accounts</title></head><body><div id=\"accounts\">Accounts</div></body></html>\n"
            .write(to: root.appendingPathComponent("accounts.html"), atomically: true, encoding: .utf8)
        var env = StudioEnvironmentSpec()
        // A seed that breaks its own entity (a record without the required field), as the seed of a real project often does: that is a
        // problem of the environment, not a reason to distrust a scenario made just now, so the prepared screens must open all the same.
        env.entities = [StudioEntity(name: "items", fields: [StudioField(name: "name", type: "string", required: true)])]
        env.seed = ["items": [.object(["id": .number(1)])]]
        env.map = StudioEnvironmentMap(status: .complete, appFolder: ".", inventoried: true)
        env.autoRepair = false
        env.prepareScreens = prepareScreens
        try? StudioStore.saveEnvironment(env, root: root)
        return root
    }

    func requests(_ label: String) -> Int { studioAssistant.requests.filter { $0.label == label }.count }

    func screensFile(_ root: URL) -> StudioScreenBook? { StudioStore.loadScreenBook(root, appFolder: "") }
}

extension StudioScreenPreparationChecks {
    func prepareScreenFixtures() async {
        watchdog.reached("REQ-021 the main screens are prepared ahead and open without the assistant")
        fm = FileManager.default
        calls = ScreenCalls()
        let rows: [[String: Any]] = [
            ["name": "Home", "route": "/index.html", "selector": "#home", "description": "The home screen", "instructions": "Open it.", "source": "index.html: home", "main": true],
            ["name": "Accounts", "route": "/accounts.html", "selector": "#accounts", "description": "The accounts list", "instructions": "Open it.", "source": "accounts.html: accounts", "main": true],
            ["name": "Ghost", "route": "/index.html", "selector": "#ghost", "description": "A screen no page shows", "instructions": "Open it.", "source": "index.html: ghost", "main": true],
            ["name": "About", "route": "/index.html", "selector": "#about", "description": "Not a main screen", "instructions": "Open it.", "source": "index.html: about", "main": false]]
        previous = studioAssistant.answer
        let calls: ScreenCalls = self.calls
        studioAssistant.answer = { request in
            switch request.label {
            case "ui-studio:screens":
                calls.list()
                return try CLICompletion.Result(text: "", structured: ["screens": rows, "notes": ""], inputTokens: 10, outputTokens: 5, costUSD: 0.01)
            case "ui-studio:screen":
                let name = rows.compactMap { $0["name"] as? String }.first { request.prompt.contains("Show the application screen \"\($0)\"") } ?? "?"
                calls.begin(name)
                defer { calls.end() }
                try await Task.sleep(nanoseconds: 400_000_000)
                let row = rows.first { ($0["name"] as? String) == name }
                return try CLICompletion.Result(text: "", structured: contextPlan(ContextPlanAnswer(name: name, expectedPath: row?["route"] as? String ?? "", expectedSelector: row?["selector"] as? String ?? "")),
                                            inputTokens: 10, outputTokens: 5, costUSD: 0.02)
            case "ui-studio:edit":
                return try CLICompletion.Result(text: "", structured: answerPlan("Nothing to change."), inputTokens: 1, outputTokens: 1, costUSD: 0)
            default:
                return try CLICompletion.Result(text: "", structured: ["rules": [], "assumptions": []], inputTokens: 1, outputTokens: 1, costUSD: 0)
            }
        }
    }

    func openScreensProject() async {
        root = makeRoot("screens")
        let port = studioFreePort()
        session = StudioSession(root: root)
        window = hostPageInvisibly(session)
        baseID = session.scenario.id
        listedBefore = requests("ui-studio:screens"); preparedBefore = requests("ui-studio:screen")
        session.start(WebAppTarget(folder: root, label: "desk", command: "python3 -m http.server \(port) --bind 127.0.0.1", ports: [port]))
        _ = await studioWaitUntil(90) { [.ready, .degraded, .failed].contains(session.state) && session.busy == nil }
        studioCheck("REQ-021 the session opens", session.appURL != nil, "\(session.state) \(session.stateDetail)")
        generation = session.pageGeneration
    }

    func checkScreensPrepared() async {
        // Ahead of the click: the assistant lists the screens once and prepares each main one, side by side, without the page.
        let done = await studioWaitUntil(240) { session.screenBook.entries.count == 4 && session.screenBook.main.allSatisfy { $0.status == .prepared } && session.screenWork == nil }
        studioCheck("REQ-021 the screens are listed and every main one is prepared in the background", done,
              session.screenBook.entries.map { "\($0.screen.name):\($0.status?.rawValue ?? "-")" }.joined(separator: " "))
        studioCheck("REQ-021 the list is asked for once and one call is made per main screen",
              requests("ui-studio:screens") == listedBefore + 1 && requests("ui-studio:screen") == preparedBefore + 3 && Set(calls.prepared) == ["Home", "Accounts", "Ghost"],
              "\(calls.prepared)")
        studioCheck("REQ-021 the screens are prepared side by side, never more than CLICompletion.sideBySide at once",
              calls.peak > 1 && calls.peak <= CLICompletion.sideBySide, "\(calls.peak)")
        studioCheck("REQ-021 preparing screens does not touch the page or the scenario", session.pageGeneration == generation && session.scenario.id == baseID && session.busy == nil,
              "\(generation) → \(session.pageGeneration) \(session.scenario.id)")
        studioCheck("REQ-021 the screen that is not main is not prepared", session.screenBook.entries.first { $0.screen.name == "About" }?.status == nil)
    }

    func checkScreensSaved() async {
        let saved = await studioWaitUntil(15) { screensFile(root)?.entries.count == 4 && screensFile(root)?.main.allSatisfy { $0.status == .prepared } == true }
        studioCheck("REQ-021 the list and its statuses are saved in .markview/studio/screens.json", saved, "\(String(describing: screensFile(root)?.entries.map(\.status)))")
        let homeEntry = session.screenBook.entries.first { $0.screen.name == "Home" }
        let homeScenario = session.savedScenarios.first { $0.id == homeEntry?.scenarioID }
        studioCheck("REQ-021 each prepared screen is an ordinary saved scenario with its destination",
              homeScenario?.route == "/index.html" && homeScenario?.expectedPath == "/index.html" && homeScenario?.expectedSelector == "#home"
                && homeScenario?.id.hasPrefix("screen-home-") == true && homeScenario?.kind == .custom, "\(String(describing: homeScenario?.route)) \(String(describing: homeScenario?.id))")
        studioCheck("REQ-021 the menu says prepared", session.screens.map { session.state(of: $0) } == [.prepared, .prepared, .prepared, .notPrepared])
    }

    func checkPreparedScreenOpens() async {
        // The click: no assistant, the page proves the scenario, and the screen is then ready.
        let accounts = session.screens[1]
        let beforeClick = studioAssistant.requests.count
        session.openScreen(accounts)
        _ = await studioWaitUntil(120) { session.busy == nil && session.screenBook.entry(for: accounts)?.status == .verified }
        let shown = (try? await session.call("return !!document.querySelector('#accounts');")) as? Bool
        studioCheck("REQ-021 a prepared screen opens on the page without the assistant", studioAssistant.requests.count == beforeClick && shown == true,
              "\(studioAssistant.requests.count - beforeClick) new requests, shown \(String(describing: shown))")
        studioCheck("REQ-021 the opened scenario is the screen's own and the screen is ready", session.scenario.id == session.screenBook.entry(for: accounts)?.scenarioID
              && session.state(of: accounts) == .ready)
        let verified = await studioWaitUntil(15) { screensFile(root)?.entries.first { $0.screen.name == "Accounts" }?.status == .verified }
        studioCheck("REQ-021 the verification is saved", verified)
    }

    func checkUnreachableScreen() async {
        // A prepared scenario that does not reach its screen falls back to the assistant's own path and says so.
        let ghost = session.screens[2]
        let editsBefore = requests("ui-studio:edit")
        session.openScreen(ghost)
        _ = await studioWaitUntil(180) { session.busy == nil && requests("ui-studio:edit") > editsBefore }
        _ = await studioWaitUntil(60) { session.busy == nil }
        studioCheck("REQ-021 a prepared scenario that does not reach its screen is opened through the assistant instead", requests("ui-studio:edit") > editsBefore
              && session.sessionLog.entries.contains { $0.problem && $0.text.contains("did not reach the screen") },
              session.sessionLog.entries.suffix(6).map(\.text).joined(separator: "\n"))
        studioCheck("REQ-021 a screen that never reached its page is not marked ready", session.state(of: ghost) != .ready)
    }

    func checkStaleScreens() async {
        // A changed source file asks for a new preparation; a restart keeps the list and asks for nothing.
        try? "<!doctype html><html><head><meta charset=\"utf-8\"><title>Desk</title></head><body><div id=\"home\">Home v2</div></body></html>\n"
            .write(to: root.appendingPathComponent("index.html"), atomically: true, encoding: .utf8)
        await session.refreshScreenHashes()
        studioCheck("REQ-021 a changed source file makes the screens made from it need a refresh",
              session.state(of: session.screens[0]) == .needsRefresh && session.state(of: session.screens[1]) == .ready, "\(session.screens.map { session.state(of: $0).rawValue })")
        await session.close()
    }

    func checkScreensAfterReopen() async {
        let again = StudioSession(root: root)
        let secondPort = studioFreePort()
        let listedAfter = requests("ui-studio:screens")
        again.start(WebAppTarget(folder: root, label: "desk", command: "python3 -m http.server \(secondPort) --bind 127.0.0.1", ports: [secondPort]))
        _ = await studioWaitUntil(90) { [.ready, .degraded, .failed].contains(again.state) && again.busy == nil }
        studioCheck("REQ-021 a new session starts with the saved list and its statuses", again.screenBook.entries.count == 4 && again.screenBook.discovered != nil
              && again.screenBook.entry(for: again.screens[1])?.status == .verified, again.screenBook.entries.map { "\($0.screen.name):\($0.status?.rawValue ?? "-")" }.joined(separator: " "))
        _ = await studioWaitUntil(240) { again.screenWork == nil && again.preparingScreens.isEmpty && again.screenTask == nil && again.state(of: again.screens[0]) != .needsRefresh }
        studioCheck("REQ-021 the list is not asked for again, and only the screen whose source changed is prepared again",
              requests("ui-studio:screens") == listedAfter && calls.prepared.filter { $0 == "Home" }.count == 2 && calls.prepared.filter { $0 == "Accounts" }.count == 1,
              "\(calls.prepared)")
        await again.close()
    }

    func checkScreensSwitchOff() async {
        // The switch: off means the assistant is not asked for anything ahead.
        quiet = makeRoot("screens-off", prepareScreens: false)
        let quietPort = studioFreePort()
        let off = StudioSession(root: quiet)
        let listedBeforeOff = requests("ui-studio:screens")
        off.start(WebAppTarget(folder: quiet, label: "desk", command: "python3 -m http.server \(quietPort) --bind 127.0.0.1", ports: [quietPort]))
        _ = await studioWaitUntil(90) { [.ready, .degraded, .failed].contains(off.state) && off.busy == nil }
        try? await Task.sleep(nanoseconds: 4_500_000_000)
        studioCheck("REQ-021 with the switch off nothing is listed or prepared ahead", requests("ui-studio:screens") == listedBeforeOff && off.screens.isEmpty && off.screenWork == nil)
        await off.close()
    }
}
