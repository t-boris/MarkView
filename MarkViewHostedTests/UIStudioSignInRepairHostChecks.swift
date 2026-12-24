// REQ-020: sign-in pages are repaired, and placeholder screens.
import AppKit
import WebKit
import MarkViewCore
import XCTest
@testable import MarkView

/// Counts the stand-in assistant's calls for the screens, and how many ran at once.
final class ScreenCalls: @unchecked Sendable {
    private let lock = NSLock()
    private(set) var listed = 0
    private(set) var prepared: [String] = []
    private(set) var running = 0
    private(set) var peak = 0
    func list() { lock.withLock { listed += 1 } }
    func begin(_ name: String) { lock.withLock { prepared.append(name); running += 1; peak = max(peak, running) } }
    func end() { lock.withLock { running -= 1 } }
}

final class SignInCalls: @unchecked Sendable {
    private let lock = NSLock()
    private var prompts: [String] = []
    func add(_ prompt: String) { lock.withLock { prompts.append(prompt) } }
    var all: [String] { lock.withLock { prompts } }
}

@MainActor
func signInRepairChecks() async {
    let run = StudioSignInRepairChecks()
    run.prepareSignInProject()
    defer { try? run.fm.removeItem(at: run.root) }
    defer { studioAssistant.answer = run.previous }
    await run.checkSignInRepaired()
    defer { run.window.orderOut(nil) }
    await run.checkSignInReplayed()
    run.secondWindow.orderOut(nil)
}

@MainActor
final class StudioSignInRepairChecks {
    var fm: FileManager!
    var root: URL!
    var calls: SignInCalls!
    var previous: UIStudioAssistantFixture.Handler!
    var session: StudioSession!
    var window: NSWindow!
    var secondWindow: NSWindow!

    func scenarioFiles() -> [String] {
        ((try? fm.contentsOfDirectory(atPath: StudioStore.scenariosFolder(root).path)) ?? []).filter { $0.hasSuffix(".json") }
    }
}

extension StudioSignInRepairChecks {
    func prepareSignInProject() {
        watchdog.reached("REQ-020 a sign-in page nobody asked for is repaired by itself, through a signed-in scenario")
        fm = FileManager.default
        root = fm.temporaryDirectory.appendingPathComponent("markview-ui-studio-signin-\(UUID().uuidString)").resolvingSymlinksInPath()
        try? fm.createDirectory(at: root, withIntermediateDirectories: true)
        try? signInServer.write(to: root.appendingPathComponent("server.py"), atomically: true, encoding: .utf8)
        var env = StudioEnvironmentSpec()
        env.map = StudioEnvironmentMap(status: .complete, appFolder: ".", inventoried: true)
        env.prepareScreens = false
        try? StudioStore.saveEnvironment(env, root: root)
        calls = SignInCalls()
        previous = studioAssistant.answer
        let calls: SignInCalls = self.calls
        studioAssistant.answer = { request in
            if request.label == "ui-studio:edit" {
                calls.add(request.prompt)
                let plan = contextPlan(ContextPlanAnswer(name: "Signed in", steps: [["action": "type", "selector": "#email", "text": "test@example.com", "ms": 0],
                                                                ["action": "type", "selector": "#password", "text": "simulated", "ms": 0],
                                                                ["action": "click", "selector": "#go", "text": "", "ms": 0]],
                                       expectedPath: "/dashboard", expectedSelector: "#dash"))
                return try CLICompletion.Result(text: "", structured: plan, inputTokens: 10, outputTokens: 5, costUSD: 0)
            }
            return try CLICompletion.Result(text: "", structured: ["rules": [], "assumptions": []], inputTokens: 1, outputTokens: 1, costUSD: 0)
        }
    }

    func checkSignInRepaired() async {
        let port = studioFreePort()
        session = StudioSession(root: root)
        window = hostPageInvisibly(session)
        session.start(WebAppTarget(folder: root, label: "portal", command: "python3 server.py \(port)", ports: [port]))
        _ = await studioWaitUntil(90) { [.ready, .degraded, .failed].contains(session.state) && session.busy == nil }
        studioCheck("REQ-020 the session opens on the sign-in page the application sent it to", session.appURL != nil, "\(session.state) \(session.stateDetail)")
        let repaired = await studioWaitUntil(120) { scenarioFiles().count == 1 && session.busy == nil && session.scenario.name == "Signed in" }
        studioCheck("REQ-020 the sign-in is repaired by itself, with one assistant call", repaired && calls.all.count == 1, "\(calls.all.count) \(scenarioFiles())")
        studioCheck("REQ-020 the request names the sign-in page and asks for the application's own form",
              calls.all.first.map { $0.contains("/auth/login") && $0.contains("sign-in form") } == true, calls.all.first.map { String($0.prefix(160)) } ?? "none")
        var shown = ""
        for _ in 0..<40 where shown != "Dashboard" {
            shown = ((try? await session.call("return document.getElementById('dash') ? document.getElementById('dash').textContent : '';")) as? String) ?? ""
            if shown != "Dashboard" { try? await Task.sleep(nanoseconds: 250_000_000) }
        }
        studioCheck("REQ-020 the page after the sign-in is shown", shown == "Dashboard", shown)
        studioCheck("REQ-020 the sign-in is a saved scenario with the form's steps", session.savedScenarios.first { $0.name == "Signed in" }.map { $0.steps.count == 3 } == true)
        studioCheck("REQ-020 no sign-in page is offered any more", session.repair.signInWall == nil && !session.repair.repairItems(automatic: false).contains { $0.kind == .signInRedirect },
              "\(session.repair.signInWall ?? "nil")")
        try? await Task.sleep(nanoseconds: 4_500_000_000)
        studioCheck("REQ-020 nothing more is asked once the page is signed in", calls.all.count == 1, "\(calls.all.count)")
        studioCheck("REQ-020 the log says that Studio repaired the sign-in by itself", session.sessionLog.entries.contains { $0.text.hasPrefix("Repaired by itself") })
    }

    func checkSignInReplayed() async {
        // The next open replays the sign-in: the scenario the session ended on is the signed-in one.
        await session.close()
        let again = StudioSession(root: root)
        secondWindow = hostPageInvisibly(again)
        let secondPort = studioFreePort()
        again.start(WebAppTarget(folder: root, label: "portal", command: "python3 server.py \(secondPort)", ports: [secondPort]))
        _ = await studioWaitUntil(90) { [.ready, .degraded, .failed].contains(again.state) && again.busy == nil }
        var next = ""
        for _ in 0..<40 where next != "Dashboard" {
            next = ((try? await again.call("return document.getElementById('dash') ? document.getElementById('dash').textContent : '';")) as? String) ?? ""
            if next != "Dashboard" { try? await Task.sleep(nanoseconds: 250_000_000) }
        }
        studioCheck("REQ-020 the next open replays the saved sign-in and needs no assistant call", next == "Dashboard" && calls.all.count == 1, "\(next) \(calls.all.count)")
        await again.close()
    }
}

/// REQ-021: a screen whose address has a placeholder (`/items/<id>`) cannot be reached by a scenario with no steps, so it is not saved as
/// prepared (found on a real project, where such a scenario never reached its page).
@MainActor
func placeholderScreenChecks() async {
    watchdog.reached("REQ-021 a screen whose address has a placeholder is not saved as prepared")
    let fm = FileManager.default
    let root = fm.temporaryDirectory.appendingPathComponent("markview-ui-studio-placeholder-\(UUID().uuidString)").resolvingSymlinksInPath()
    try? fm.createDirectory(at: root, withIntermediateDirectories: true)
    defer { try? fm.removeItem(at: root) }
    try? "<!doctype html><html><head><meta charset=\"utf-8\"><title>Desk</title></head><body><div id=\"item\">Item</div></body></html>\n"
        .write(to: root.appendingPathComponent("index.html"), atomically: true, encoding: .utf8)
    var env = StudioEnvironmentSpec()
    env.map = StudioEnvironmentMap(status: .complete, appFolder: ".", inventoried: true)
    env.autoRepair = false
    try? StudioStore.saveEnvironment(env, root: root)
    let row: [String: Any] = ["name": "Item", "route": "/items/<id>", "selector": "#item", "description": "One item", "instructions": "Open it.",
                              "source": "index.html: item", "main": true]
    let previous = studioAssistant.answer
    defer { studioAssistant.answer = previous }
    studioAssistant.answer = { request in
        switch request.label {
        case "ui-studio:screens":
            return try CLICompletion.Result(text: "", structured: ["screens": [row], "notes": ""], inputTokens: 10, outputTokens: 5, costUSD: 0.01)
        case "ui-studio:screen":
            return try CLICompletion.Result(text: "", structured: contextPlan(ContextPlanAnswer(name: "Item", expectedPath: "/items/<id>", expectedSelector: "#item")), inputTokens: 10, outputTokens: 5, costUSD: 0.02)
        default:
            return try CLICompletion.Result(text: "", structured: ["rules": [], "assumptions": []], inputTokens: 1, outputTokens: 1, costUSD: 0)
        }
    }
    let port = studioFreePort()
    let session = StudioSession(root: root)
    session.start(WebAppTarget(folder: root, label: "desk", command: "python3 -m http.server \(port) --bind 127.0.0.1", ports: [port]))
    _ = await studioWaitUntil(90) { [.ready, .degraded, .failed].contains(session.state) && session.busy == nil }
    let tried = await studioWaitUntil(120) { session.screenBook.entries.count == 1 && session.screenBook.entries.first?.status == .failed && session.screenWork == nil }
    let entry = session.screenBook.entries.first
    studioCheck("REQ-021 the screen is marked failed, not prepared", tried, "\(entry?.status.map(\.rawValue) ?? "nil")")
    studioCheck("REQ-021 the reason names the placeholder", entry?.failure?.contains("placeholder") == true, entry?.failure ?? "nil")
    let scenarios = ((try? fm.contentsOfDirectory(atPath: StudioStore.scenariosFolder(root).path)) ?? []).filter { $0.hasPrefix("screen-") }
    studioCheck("REQ-021 no scenario is saved for it", scenarios.isEmpty, "\(scenarios)")
    studioCheck("REQ-021 the menu offers it as failed, to be opened through the assistant", session.state(of: StudioScreen(name: "Item", route: "/items/<id>", selector: "#item", description: "One item", instructions: "Open it.", source: "index.html: item", main: true)) == .failed)
    await session.close()
}
