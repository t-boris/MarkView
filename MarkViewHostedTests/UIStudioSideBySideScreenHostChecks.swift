// REQ-021: the main screens are prepared side by side.
import AppKit
import WebKit
import MarkViewCore
import XCTest
@testable import MarkView

/// What the stand-in assistant saw of screen requests that may run side by side: the screen of each (by its element), in the order
/// they started and answered, and how many ran at once; `release` lets a request the test holds answer.
final class SideBySideScreenCalls: @unchecked Sendable {
    private let lock = NSLock()
    private var startedSelectors: [String] = []
    private var answeredSelectors: [String] = []
    private var runningCount = 0
    private var peakCount = 0
    private var releasedFlag = false
    var started: [String] { lock.withLock { startedSelectors } }
    var answered: [String] { lock.withLock { answeredSelectors } }
    var running: Int { lock.withLock { runningCount } }
    var peak: Int { lock.withLock { peakCount } }
    var released: Bool { lock.withLock { releasedFlag } }
    func release() { lock.withLock { releasedFlag = true } }
    func begin(_ selector: String) {
        lock.withLock {
            startedSelectors.append(selector)
            runningCount += 1
            peakCount = max(peakCount, runningCount)
        }
    }
    func answer(_ selector: String) { lock.withLock { answeredSelectors.append(selector) } }
    func end() { lock.withLock { runningCount -= 1 } }
}

/// REQ-021: the main screens are prepared side by side, `CLICompletion.sideBySide` requests at a time, by the background work and by the
/// menu's Prepare Main Screens alike. The answers are saved in the list's order, so the second of two screens named Home is saved as
/// "Home 2" though it answered first; an answer that waits for its turn while a source file changes is not saved; Cancel while
/// requests run starts no other request and marks nothing.
@MainActor
func sideBySideScreenChecks() async {
    let run = StudioSideBySideScreenChecks()
    run.prepareSideBySide()
    defer { studioAssistant.answer = run.previous }
    await run.stubSlotAnswers()
    await run.checkScreensSideBySide()
    defer { try? run.fm.removeItem(at: run.root) }
    defer { run.window.orderOut(nil) }
    await run.stubLateAnswer()
    defer { try? run.fm.removeItem(at: run.changing) }
    defer { run.waitingWindow.orderOut(nil) }
    await run.checkLateAnswer()
    await run.stubMenuAnswers()
    defer { try? run.fm.removeItem(at: run.quiet) }
    defer { run.menuWindow.orderOut(nil) }
    await run.checkMenuPreparation()
}

@MainActor
final class StudioSideBySideScreenChecks {
    var fm: FileManager!
    var rows: [[String : Any]] = []
    var selectors: [String] = []
    var previous: UIStudioAssistantFixture.Handler!
    var calls: SideBySideScreenCalls!
    var root: URL!
    var window: NSWindow!
    var late: SideBySideScreenCalls!
    var changing: URL!
    var waiting: StudioSession!
    var waitingWindow: NSWindow!
    var reportsAnswered: Bool = false
    var held: SideBySideScreenCalls!
    var quiet: URL!
    var menu: StudioSession!
    var menuWindow: NSWindow!

    func makeRoot(_ name: String, prepareScreens: Bool? = nil) -> URL {
        let root = fm.temporaryDirectory.appendingPathComponent("markview-ui-studio-\(name)-\(UUID().uuidString)").resolvingSymlinksInPath()
        try? fm.createDirectory(at: root, withIntermediateDirectories: true)
        try? "<!doctype html><html><head><meta charset=\"utf-8\"><title>Desk</title></head><body><div id=\"home\">Home</div></body></html>\n"
            .write(to: root.appendingPathComponent("index.html"), atomically: true, encoding: .utf8)
        var env = StudioEnvironmentSpec()
        env.map = StudioEnvironmentMap(status: .complete, appFolder: ".", inventoried: true)
        env.autoRepair = false
        env.prepareScreens = prepareScreens
        try? StudioStore.saveEnvironment(env, root: root)
        return root
    }

    func requests() -> Int { studioAssistant.requests.filter { $0.label == "ui-studio:screen" }.count }
}

extension StudioSideBySideScreenChecks {
    func prepareSideBySide() {
        watchdog.reached("REQ-021 the main screens are prepared side by side and saved in the list's order")
        fm = FileManager.default
        // Two main screens share a name and differ by their element, which tells their requests apart.
        rows = [
            ["name": "Home", "route": "/index.html", "selector": "#home", "description": "The home screen", "instructions": "Open it.", "source": "index.html: home", "main": true],
            ["name": "Home", "route": "/index.html", "selector": "#home-empty", "description": "The home screen with nothing in it", "instructions": "Open it.", "source": "index.html: home", "main": true],
            ["name": "Accounts", "route": "/accounts.html", "selector": "#accounts", "description": "The accounts list", "instructions": "Open it.", "source": "index.html: accounts", "main": true],
            ["name": "Reports", "route": "/reports.html", "selector": "#reports", "description": "The reports", "instructions": "Open it.", "source": "index.html: reports", "main": true],
            ["name": "Settings", "route": "/settings.html", "selector": "#settings", "description": "The settings", "instructions": "Open it.", "source": "index.html: settings", "main": true]]
        selectors = rows.compactMap { $0["selector"] as? String }
        previous = studioAssistant.answer
    }

    func stubSlotAnswers() async {
        // In the background: every slot is taken before a request answers, and later screens answer first.
        calls = SideBySideScreenCalls()
        let rows: [[String : Any]] = self.rows
        let selectors: [String] = self.selectors
        let calls: SideBySideScreenCalls = self.calls
        studioAssistant.answer = { request in
            switch request.label {
            case "ui-studio:screens":
                return try CLICompletion.Result(text: "", structured: ["screens": rows, "notes": ""], inputTokens: 10, outputTokens: 5, costUSD: 0.01)
            case "ui-studio:screen":
                let position = selectors.firstIndex { request.prompt.contains("visible screen-specific element: \($0).\n") } ?? 0
                let selector = selectors[position]
                calls.begin(selector)
                defer { calls.end() }
                let deadline = Date().addingTimeInterval(3)
                while Date() < deadline, calls.running < CLICompletion.sideBySide, calls.started.count < selectors.count {
                    try await Task.sleep(nanoseconds: 20_000_000)
                }
                try await Task.sleep(nanoseconds: UInt64(selectors.count - 1 - position) * 200_000_000)
                calls.answer(selector)
                let row = rows[position]
                let plan = contextPlan(ContextPlanAnswer(name: row["name"] as? String ?? "", expectedPath: row["route"] as? String ?? "", expectedSelector: selector))
                return try CLICompletion.Result(text: "", structured: plan, inputTokens: 10, outputTokens: 5, costUSD: 0.02)
            default:
                return try CLICompletion.Result(text: "", structured: ["rules": [], "assumptions": []], inputTokens: 1, outputTokens: 1, costUSD: 0)
            }
        }
    }

    func checkScreensSideBySide() async {
        root = makeRoot("screens-side-by-side")
        let session = StudioSession(root: root)
        window = hostPageInvisibly(session)
        let port = studioFreePort()
        let preparedBefore = requests()
        session.start(WebAppTarget(folder: root, label: "desk", command: "python3 -m http.server \(port) --bind 127.0.0.1", ports: [port]))
        _ = await studioWaitUntil(90) { [.ready, .degraded, .failed].contains(session.state) && session.busy == nil }
        studioCheck("REQ-021 the session opens", session.appURL != nil, "\(session.state) \(session.stateDetail)")
        let done = await studioWaitUntil(120) {
            session.screenBook.entries.count == rows.count && session.screenBook.main.allSatisfy { $0.status == .prepared }
                && session.screenWork == nil && session.screenTask == nil
        }
        studioCheck("REQ-021 every main screen is prepared in the background, and the banner is gone", done && session.preparingScreens.isEmpty,
              session.screenBook.entries.map { "\($0.screen.selector):\($0.status?.rawValue ?? "-")" }.joined(separator: " "))
        studioCheck("REQ-021 one request is made per main screen", requests() == preparedBefore + rows.count && calls.started.sorted() == selectors.sorted(), "\(calls.started)")
        studioCheck("REQ-021 the screens are prepared CLICompletion.sideBySide at a time", calls.peak == CLICompletion.sideBySide, "\(calls.peak)")
        let firstHome = calls.answered.firstIndex(of: "#home") ?? -1, secondHome = calls.answered.firstIndex(of: "#home-empty") ?? -1
        studioCheck("REQ-021 the second Home answered before the first", secondHome >= 0 && firstHome > secondHome, "\(calls.answered)")
        func savedName(_ selector: String) -> String? {
            let entry = session.screenBook.entries.first { $0.screen.selector == selector }
            return session.savedScenarios.first { $0.id == entry?.scenarioID }?.name
        }
        studioCheck("REQ-021 the answers are saved in the list's order: the first Home is Home, the second Home 2",
              savedName("#home") == "Home" && savedName("#home-empty") == "Home 2",
              "\(String(describing: savedName("#home"))) \(String(describing: savedName("#home-empty")))")
        let marker = " is prepared as the scenario "
        let savedLines = session.sessionLog.entries.map(\.text).filter { $0.hasPrefix("The screen ") && $0.contains(marker) }
        let savedNames = savedLines.compactMap { $0.components(separatedBy: marker).last }
        studioCheck("REQ-021 the screens are saved, and logged, in the list's order", savedNames == ["Home", "Home 2", "Accounts", "Reports", "Settings"],
              savedLines.joined(separator: "\n"))
        await session.close()
    }

    func stubLateAnswer() async {
        // An answer that waits for the screens before it is checked against the project's files when it is saved: Reports answers at once,
        // a source file changes while Accounts, before it in the list, is still asked, so Reports must not be saved as prepared.
        let pair = [rows[2], rows[3]]
        late = SideBySideScreenCalls()
        let late: SideBySideScreenCalls = self.late
        studioAssistant.answer = { request in
            switch request.label {
            case "ui-studio:screens":
                return try CLICompletion.Result(text: "", structured: ["screens": pair, "notes": ""], inputTokens: 10, outputTokens: 5, costUSD: 0.01)
            case "ui-studio:screen":
                let selector = ["#accounts", "#reports"].first { request.prompt.contains("visible screen-specific element: \($0).\n") } ?? "?"
                late.begin(selector)
                defer { late.end() }
                let deadline = Date().addingTimeInterval(30)
                while selector == "#accounts", !late.released, Date() < deadline {
                    try await Task.sleep(nanoseconds: 20_000_000)
                }
                late.answer(selector)
                let row = pair.first { ($0["selector"] as? String) == selector } ?? pair[0]
                let plan = contextPlan(ContextPlanAnswer(name: row["name"] as? String ?? "", expectedPath: row["route"] as? String ?? "", expectedSelector: selector))
                return try CLICompletion.Result(text: "", structured: plan, inputTokens: 10, outputTokens: 5, costUSD: 0.02)
            default:
                return try CLICompletion.Result(text: "", structured: ["rules": [], "assumptions": []], inputTokens: 1, outputTokens: 1, costUSD: 0)
            }
        }
        changing = makeRoot("screens-late-change")
        waiting = StudioSession(root: changing)
        waitingWindow = hostPageInvisibly(waiting)
        let waitingPort = studioFreePort()
        waiting.start(WebAppTarget(folder: changing, label: "desk", command: "python3 -m http.server \(waitingPort) --bind 127.0.0.1", ports: [waitingPort]))
        _ = await studioWaitUntil(90) { [.ready, .degraded, .failed].contains(waiting.state) && waiting.busy == nil }
        reportsAnswered = await studioWaitUntil(60) { late.answered == ["#reports"] && late.running == 1 }
    }

    func checkLateAnswer() async {
        // Time for the answer to be read and to wait for its turn.
        try? await Task.sleep(nanoseconds: 1_000_000_000)
        try? "<!doctype html><html><head><meta charset=\"utf-8\"><title>Desk</title></head><body><div id=\"home\">Home v2</div></body></html>\n"
            .write(to: changing.appendingPathComponent("index.html"), atomically: true, encoding: .utf8)
        late.release()
        let settled = await studioWaitUntil(60) {
            waiting.screenBook.entries.count == 2 && waiting.screenBook.entries.allSatisfy { $0.status != nil }
                && waiting.screenWork == nil && waiting.screenTask == nil
        }
        let reports = waiting.screenBook.entries.first { $0.screen.selector == "#reports" }
        let reportsFiles = ((try? fm.contentsOfDirectory(atPath: StudioStore.scenariosFolder(changing).path)) ?? []).filter { $0.hasPrefix("screen-reports-") }
        studioCheck("REQ-021 an answer that waited while a source file changed is marked failed with that reason, not prepared",
              reportsAnswered && settled && reports?.status == .failed && reports?.failure?.contains("files changed while the assistant worked") == true
                && reportsFiles.isEmpty,
              waiting.screenBook.entries.map { "\($0.screen.selector):\($0.status?.rawValue ?? "-"):\($0.failure ?? "")" }.joined(separator: " "))
        await waiting.close()
    }

    func stubMenuAnswers() async {
        // The menu's Prepare Main Screens runs side by side too; Cancel while its requests run starts no other and marks nothing.
        held = SideBySideScreenCalls()
        let rows: [[String : Any]] = self.rows
        let selectors: [String] = self.selectors
        let held: SideBySideScreenCalls = self.held
        studioAssistant.answer = { request in
            switch request.label {
            case "ui-studio:screens":
                return try CLICompletion.Result(text: "", structured: ["screens": rows, "notes": ""], inputTokens: 10, outputTokens: 5, costUSD: 0.01)
            case "ui-studio:screen":
                let selector = selectors.first { request.prompt.contains("visible screen-specific element: \($0).\n") } ?? "?"
                held.begin(selector)
                defer { held.end() }
                // Held until Cancel stops it.
                try await Task.sleep(nanoseconds: 60_000_000_000)
                return try CLICompletion.Result(text: "", structured: contextPlan(ContextPlanAnswer(name: "Late", expectedSelector: selector)), inputTokens: 10, outputTokens: 5, costUSD: 0.02)
            default:
                return try CLICompletion.Result(text: "", structured: ["rules": [], "assumptions": []], inputTokens: 1, outputTokens: 1, costUSD: 0)
            }
        }
        quiet = makeRoot("screens-cancel", prepareScreens: false)
        menu = StudioSession(root: quiet)
        menuWindow = hostPageInvisibly(menu)
        let menuPort = studioFreePort()
        menu.start(WebAppTarget(folder: quiet, label: "desk", command: "python3 -m http.server \(menuPort) --bind 127.0.0.1", ports: [menuPort]))
        _ = await studioWaitUntil(90) { [.ready, .degraded, .failed].contains(menu.state) && menu.busy == nil }
        menu.discoverScreens()
        let listed = await studioWaitUntil(60) { menu.screens.count == rows.count && menu.busy == nil }
        studioCheck("REQ-021 with the switch off the screens are listed on request and nothing is prepared ahead", listed && held.started.isEmpty && menu.screenWork == nil,
              "\(menu.screens.count) \(held.started)")
    }

    func checkMenuPreparation() async {
        menu.prepareMainScreens()
        let full = await studioWaitUntil(15) { held.running == CLICompletion.sideBySide }
        // Time for a request beyond the limit to show.
        try? await Task.sleep(nanoseconds: 500_000_000)
        studioCheck("REQ-021 Prepare Main Screens asks CLICompletion.sideBySide screens at once and no more", full && held.started.count == CLICompletion.sideBySide
              && held.peak == CLICompletion.sideBySide && menu.preparingScreens.count == CLICompletion.sideBySide && menu.screenWork != nil,
              "\(held.started) peak \(held.peak) preparing \(menu.preparingScreens.count)")
        menu.cancelScreenWork()
        let stopped = await studioWaitUntil(15) { held.running == 0 }
        // Time for a request started by a slot that Cancel freed to show.
        try? await Task.sleep(nanoseconds: 1_000_000_000)
        studioCheck("REQ-021 Cancel stops the requests that run and starts no other", stopped && held.started.count == CLICompletion.sideBySide, "\(held.started)")
        let scenarioFiles = ((try? fm.contentsOfDirectory(atPath: StudioStore.scenariosFolder(quiet).path)) ?? []).filter { $0.hasPrefix("screen-") }
        studioCheck("REQ-021 a cancelled preparation marks no screen failed and saves no scenario",
              menu.screenBook.entries.allSatisfy { $0.status == nil } && scenarioFiles.isEmpty
                && !menu.sessionLog.entries.contains { $0.text.contains("was not prepared") },
              menu.screenBook.entries.map { $0.status?.rawValue ?? "-" }.joined(separator: " ") + " \(scenarioFiles)")
        studioCheck("REQ-021 Cancel clears the banner, the screens being prepared and the task",
              menu.preparingScreens.isEmpty && menu.screenWork == nil && menu.screenTask == nil,
              "\(menu.preparingScreens) \(String(describing: menu.screenWork))")
        await menu.close()
    }
}
