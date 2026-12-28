// The main Studio session: launch, shared state, selection and the conversation.
import AppKit
import WebKit
import MarkViewCore
import XCTest
@testable import MarkView

@MainActor
private func withUIStudioSessionFlow(_ work: (StudioSessionFlow) async -> Void) async {
    let run = StudioSessionFlow()
    run.makeProjectFiles()
    defer { StudioSession.expectedStateTimeout = run.previousTimeout; AIAssistantRunner.setTestRunner(nil) }
    defer { try? run.fm.removeItem(at: run.root) }
    run.saveEnvironmentAndCommit()
    run.openSession()
    defer { run.store.reset() }
    defer { withExtendedLifetime(run.windowServices) {} }
    defer { run.window.orderOut(nil); run.window.close() }
    await run.launchServer()
    await work(run)
}

@MainActor
func runUIStudioSession() async {
    await withUIStudioSessionFlow { run in
        await run.checkFrameworkDataRequest()
        await run.checkSharedStateAndReset()
        await run.checkSelectMode()
        await run.checkAnswerRequest()
        run.checkAnswerRequestAccess()
        await run.checkConversationMemory()
        await run.checkFollowUpAndStop()
        await run.checkClearConversation()
        guard await run.applyAndVerifyChange() else { return }
        await run.checkChangeRecords()
        await run.checkUndo()
        await run.checkRetriedAndClarifiedEdit()
        await run.checkBrokenBuild()
        run.checkBuildFailureLogs()
        await run.checkPreparedRequest()
        await run.checkSlowRulePreparation()
        await run.checkRuleSurvivesScenarioSwitch()
        await run.checkSignInCookies()
        await run.checkRealtimePreparation()
        await run.checkNavigationStaysInside()
        await run.checkCaptures()
        await run.checkFeatureExport()
        await run.checkExportedRequirements()
        await finish(run.session, port: run.port)
    }
}

@MainActor
func runUIStudioSessionSelectionAndRecording() async {
    await withUIStudioSessionFlow { run in
        await run.checkChangeRestoresSelection()
        await run.checkBundledChunkSource()
        await run.checkRecording()
        await run.checkNavigateStep()
        await run.session.close()
    }
}

@MainActor
func runUIStudioSessionContextChanges() async {
    await withUIStudioSessionFlow { run in
        await contextChecks(run)
        contextChangesFileNothingChecks(run)
        await run.session.close()
    }
}

@MainActor
func runUIStudioSessionImagesBrowserAndStandIns() async {
    await withUIStudioSessionFlow { run in
        await requestImageChecks(run)
        await browserChecks(run)
        await standInChecks(run.session, web: run.web, text: run.text, idle: run.idle)
        await run.session.close()
    }
}

@MainActor
final class StudioSessionFlow: StudioStageRun {
    var previousTimeout: TimeInterval!
    var fm: FileManager!
    var windowServices: SessionTestWindowServices!
    var window: NSWindow!
    var port: Int = 0
    var question: StudioOperation?
    var answered: Int = 0
    var first: StudioOperation!
    var scenarioBeforeBug089: StudioScenario!
    var exported: String = ""
    var recordScenario: StudioScenario!
}

extension StudioSessionFlow {
    func makeProjectFiles() {
        previousTimeout = StudioSession.expectedStateTimeout
        StudioSession.expectedStateTimeout = 1
        AIAssistantRunner.setTestRunner(studioAssistant.run)
        fm = FileManager.default
        root = fm.temporaryDirectory.appendingPathComponent("markview-ui-studio-session-\(UUID().uuidString)").resolvingSymlinksInPath()
        web = root.appendingPathComponent("web")
        try? fm.createDirectory(at: web, withIntermediateDirectories: true)
        try? indexHTML.write(to: web.appendingPathComponent("index.html"), atomically: true, encoding: .utf8)
        try? appJS.write(to: web.appendingPathComponent("app.js"), atomically: true, encoding: .utf8)
        try? ".primary { color: #333; }\n".write(to: web.appendingPathComponent("app.css"), atomically: true, encoding: .utf8)
        try? """
        ```sh
        APP_ENVIRONMENT=dev
        USE_MOCKS=true
        ```
        """.write(to: root.appendingPathComponent("README.md"), atomically: true, encoding: .utf8)
        try? """
        import os
        import runpy
        assert os.environ.get("APP_ENVIRONMENT") == "dev", "Invalid application environment"
        assert os.environ.get("USE_MOCKS") == "true", "The application requires simulated dependencies"
        runpy.run_module("http.server", run_name="__main__")
        """.write(to: web.appendingPathComponent("server.py"), atomically: true, encoding: .utf8)
    }

    func saveEnvironmentAndCommit() {
        var spec = StudioEnvironmentSpec()
        spec.entities = [StudioEntity(name: "items", fields: [StudioField(name: "name", type: "string", required: true)])]
        spec.seed = ["items": [.object(["id": .number(1), "name": .string("Alpha")]), .object(["id": .number(2), "name": .string("Beta")])]]
        spec.rules = [StudioRule(id: "list-items", method: "GET", path: "/api/items", operation: .list, entity: "items"),
                      StudioRule(id: "create-item", method: "POST", path: "/api/items", operation: .create, entity: "items")]
        // Mapped before (REQ-014), at the current version (REQ-016): this session does not map the application, so the
        // environment file stays as committed.
        spec.map = StudioEnvironmentMap(status: .complete, appFolder: "web", inventoried: true)
        // The checks of this session count the assistant's calls and the files a request writes; Studio's own repair (REQ-020) and the
        // preparation of screens ahead (REQ-021) have their own sessions below.
        spec.autoRepair = false
        spec.prepareScreens = false
        try? StudioStore.saveEnvironment(spec, root: root)
        // Match the standard lifecycle assumed by these assertions and keep runtime state out of Git.
        let workflowURL = ProjectPaths.workflowFile(root)
        try? fm.createDirectory(at: workflowURL.deletingLastPathComponent(), withIntermediateDirectories: true)
        try? ProjectWorkflowStore.text(of: .standard).write(to: workflowURL, atomically: true, encoding: .utf8)
        _ = studioShell("git init -q && git add -A && git -c user.email=t@example.com -c user.name=Test commit -qm init", in: root)
        try? ".dde/\n".write(to: root.appendingPathComponent(".git/info/exclude"), atomically: true, encoding: .utf8)
    }

    func openSession() {
        assistant = Assistant()
        let assistant: Assistant = self.assistant
        studioAssistant.answer = { request in try assistant.respond(request) }
        store = FeatureStore()
        store.setup(root: root)
        // A turn of an earlier session: shown in the thread, never sent as memory (BUG-068).
        var earlier = StudioOperation(id: "op-earlier", kind: .edit, request: "Make the consent banner smaller", status: .applied)
        earlier.selection = "div.consent-banner"
        try? StudioStore.saveHistory([earlier], root: root)

        session = StudioSession(root: root)
        windowServices = SessionTestWindowServices(store: store)
        session.windowServices = windowServices
        window = NSWindow(contentRect: CGRect(x: 60, y: 60, width: 1100, height: 860), styleMask: [.titled, .resizable],
                              backing: .buffered, defer: false)
        let host = StudioPreviewScrollView(webView: session.webView)
        host.frame = window.contentView!.bounds
        host.autoresizingMask = [.width, .height]
        window.contentView!.addSubview(host)
        host.viewport = CGSize(width: session.viewport.width, height: session.viewport.height)
        host.zoom = 0.75
        window.alphaValue = 0
        window.ignoresMouseEvents = true
        window.isReleasedWhenClosed = false
        window.orderFrontRegardless()
    }

    func launchServer() async {
        port = studioFreePort()
        let target = WebAppTarget(folder: web, label: "web", command: "python3 server.py \(port) --bind 127.0.0.1", ports: [port])

        // Launch: the session starts the server it needs and reaches Ready (REQ-001).
        watchdog.reached("Launch")
        session.start(target)
        let ready = await studioWaitUntil(90) { session.state == .ready || session.state == .failed }
        studioCheck("AC-01 the session starts the development server and becomes ready", ready && session.state == .ready,
              "\(session.state) \(session.stateDetail) \(session.serverLog.suffix(400))")
        studioCheck("AC-18 the session owns the server it started", session.ownsServer)
        studioCheck("BUG-119 documented local startup settings reach the owned application server",
              session.serverNotes.contains { $0.contains("APP_ENVIRONMENT=dev from README.md") }
              && session.serverNotes.contains { $0.contains("USE_MOCKS=true from README.md") })
        _ = await studioWaitUntil(10) { (session.requests.contains { $0.contract == "GET /api/items" && $0.outcome == "simulated" }) }
        let listed = await text("return Array.from(document.querySelectorAll('#list li')).map(l => l.textContent).join(',');")
        studioCheck("AC-02 the real page renders the simulated list", listed == "Alpha,Beta", listed ?? "nil")
        studioCheck("AC-02 requests are answered by the simulation", session.requests.contains { $0.contract == "GET /api/items" && $0.outcome == "simulated" })
        let styled = await text("return getComputedStyle(document.querySelector('#add')).color;")
        studioCheck("AC-16 the page's own files load from the development server", styled == "rgb(51, 51, 51)", styled ?? "nil")
    }

    func checkFrameworkDataRequest() async {
        // BUG-070: a framework's refresh/navigation payload request goes to the development server, not to rule preparation.
        let preparedBefore = studioAssistant.requests.filter { $0.label == "ui-studio:prepare" }.count
        let payload = await text("const r = await fetch('/?_rsc=abc', { headers: { rsc: '1' } }); return r.status + ' ' + (await r.text()).includes('<title>Items</title>');")
        studioCheck("BUG-070 a framework data request is answered by the development server", payload == "200 true", payload ?? "nil")
        studioCheck("BUG-070 a framework data request is not prepared as an unknown contract",
              studioAssistant.requests.filter { $0.label == "ui-studio:prepare" }.count == preparedBefore
              && session.requests.contains { $0.contract == "GET /" && $0.outcome == "allowed" })
    }

    func checkSharedStateAndReset() async {
        // Shared state across requests, and Reset back to the baseline (AC-03, AC-04).
        watchdog.reached("Shared state across requests, and Reset back to the baseline")
        await clickElement("#add")
        _ = await studioWaitUntil(5) { session.requests.contains { $0.contract == "POST /api/items" } }
        var added: String?
        for _ in 0..<100 {
            added = await text("return String(document.querySelectorAll('#list li').length);")
            if added == "3" { break }
            try? await Task.sleep(nanoseconds: 20_000_000)
        }
        studioCheck("AC-03 a created record appears in the list", added == "3", added ?? "nil")
        session.reset()
        _ = await idle()
        let afterReset = await text("return String(document.querySelectorAll('#list li').length);")
        studioCheck("AC-04 Reset restores the scenario's baseline", afterReset == "2", afterReset ?? "nil")
    }

    func checkSelectMode() async {
        // Select mode finds the element's source without running its action (AC-08, AC-09).
        watchdog.reached("Select mode finds the element's source without running its action")
        let postsBefore = session.requests.filter { $0.contract == "POST /api/items" }.count
        session.setMode(.select)
        var pickerReady = false
        for _ in 0..<100 {
            if await text("return document.documentElement.style.cursor;") == "crosshair" {
                pickerReady = true
                break
            }
            try? await Task.sleep(nanoseconds: 100_000_000)
        }
        studioCheck("AC-08 select mode is ready before the click", pickerReady)
        await clickElement("#add")
        _ = await studioWaitUntil(10) { session.selection != nil }
        let selection = session.selection
        studioCheck("AC-08 select mode selects the element", selection?.tag.hasPrefix("button#add") == true, selection?.tag ?? "nil")
        studioCheck("AC-08 selecting does not run the element's action", session.requests.filter { $0.contract == "POST /api/items" }.count == postsBefore)
        studioCheck("AC-10 the source is found in the project", selection?.sourcePath == "web/index.html" && selection?.line == 14,
              "\(selection?.sourcePath ?? "nil"):\(selection?.line ?? 0)")
        studioCheck("AC-10 the selection carries a picture, the revision and the scenario",
              selection?.imagePath.map { fm.fileExists(atPath: $0) } == true && selection?.revision != nil && selection?.scenarioId == session.scenario.id)
        session.setMode(.interact)
    }

    func checkAnswerRequest() async {
        // An answer request changes nothing (AC-11, DEC-010): the one request box, answered by the assistant.
        watchdog.reached("An answer request changes nothing")
        session.change("What does this button do?")
        _ = await idle()
        question = session.history.last
        studioCheck("AC-11 an answer request is answered", question?.kind == .question && question?.status == .answered && question?.answer.contains("Add button") == true)
        let status = studioShell("git status --porcelain", in: root).1
        studioCheck("AC-11 an answer request changes nothing", question?.checks.first?.passed == true && status.isEmpty
              && question?.context == nil && question?.files.isEmpty == true && question?.beforeCapture == nil, status)
    }

    func checkAnswerRequestAccess() {
        let questionRequest = studioAssistant.requests.last
        studioCheck("AC-17 the assistant gets read-only project access without the web",
              questionRequest?.readableFolder?.standardizedFileURL.path == root.standardizedFileURL.path && questionRequest?.allowWeb == false
              && questionRequest?.label == "ui-studio:edit" && questionRequest?.jsonSchema != nil,
              "\(questionRequest?.readableFolder?.path ?? "nil") \(questionRequest?.allowWeb ?? true)")
        studioCheck("the first question has no earlier conversation", questionRequest?.prompt.contains("previous_conversation") == false)
        studioCheck("BUG-075 a turn of an earlier session stays in History, not in the new conversation, and is not sent",
              session.history.first?.id == "op-earlier" && !session.conversation.contains { $0.id == "op-earlier" }
              && studioAssistant.requests.allSatisfy { !$0.prompt.contains("consent banner") })
    }

    func checkConversationMemory() async {
        // The conversation is a thread with memory: the request being answered stays visible until its turn is in the
        // history, Stop leaves no pending turn behind, and the next question carries the earlier turns.
        watchdog.reached("The conversation keeps the pending turn and remembers the earlier turns")
        let assistant: Assistant = self.assistant
        let gate = StudioTestGate()
        studioAssistant.answer = { request in
            if request.label == "ui-studio:edit" { try await gate.wait() }
            return try assistant.respond(request)
        }
        session.change("And why is it here?")
        let pendingShown = await studioWaitUntil(5) { session.pendingTurn != nil && studioAssistant.requests.count > 0 && session.busy != nil }
        let pending = session.pendingTurn
        studioCheck("a request shows as a pending turn while the assistant works", pendingShown
              && pending?.request == "And why is it here?" && pending?.element.hasPrefix("button#add") == true
              && session.history.last?.id == question?.id, "\(String(describing: pending))")
        gate.release()
        _ = await idle()
        studioCheck("the pending turn is gone once the answer is in the history", session.pendingTurn == nil
              && session.history.last?.request == "And why is it here?" && session.history.last?.status == .answered)
    }

    func checkFollowUpAndStop() async {
        let followUp = studioAssistant.requests.last { $0.label == "ui-studio:edit" }?.prompt ?? ""
        studioCheck("the next question carries the first turn's question and answer", followUp.contains("What does this button do?")
              && followUp.contains("This is the Add button; it posts a new item.") && followUp.contains("button#add"), String(followUp.suffix(900)))
        answered = session.history.count
        let assistant: Assistant = self.assistant
        let stopGate = StudioTestGate()
        studioAssistant.answer = { request in
            if request.label == "ui-studio:edit" { try await stopGate.wait() }
            return try assistant.respond(request)
        }
        session.change("Is it accessible?")
        _ = await studioWaitUntil(5) { session.pendingTurn != nil && session.busy != nil }
        session.cancelWork()
        stopGate.release()
        _ = await idle()
        studioCheck("Stop leaves no pending turn and adds no turn", session.pendingTurn == nil && session.history.count == answered,
              "\(String(describing: session.pendingTurn)) \(session.history.count)")
        studioAssistant.answer = { request in try assistant.respond(request) }
    }

    func checkClearConversation() async {
        // Clear starts a new conversation: the thread empties, the assistant forgets it, History keeps every turn (BUG-075).
        studioCheck("BUG-075 the conversation holds this session's turns", session.conversation.map(\.request) == ["What does this button do?", "And why is it here?"],
              session.conversation.map(\.request).joined(separator: " | "))
        session.clearConversation()
        studioCheck("BUG-075 Clear empties the conversation and keeps History", session.conversation.isEmpty && session.history.count == answered)
        session.change("Where does it post?")
        _ = await idle()
        let fresh = studioAssistant.requests.last { $0.label == "ui-studio:edit" }?.prompt ?? ""
        studioCheck("BUG-075 after Clear the assistant gets no earlier turns", !fresh.contains("previous_conversation")
              && !fresh.contains("What does this button do?") && session.conversation.map(\.request) == ["Where does it post?"], String(fresh.suffix(400)))
    }

    func applyAndVerifyChange() async -> Bool {
        // A change is applied, the app reloads, the scenario is restored and verified (AC-12, AC-13).
        watchdog.reached("A change is applied, the app reloads, the scenario is restored and verified")
        assistant.lock.withLock { assistant.edits = [edit("title", "<h1 class=\"title\">Items</h1>", "<h1 class=\"title\">All items</h1>")] }
        session.change("Rename the heading to All items")
        let verifying = await studioWaitUntil(30) { session.history.last?.request == "Rename the heading to All items" && session.busy != nil }
        studioCheck("a change being verified is a turn of the thread, not a pending turn as well", verifying && session.pendingTurn == nil,
              "\(verifying) \(String(describing: session.pendingTurn))")
        _ = await idle()
        guard let firstValue = session.history.last else { studioCheck("AC-12 a change is recorded", false); await finish(session); return false }
        self.first = firstValue
        studioCheck("AC-12 a change edits the source", first.status == .applied && file().contains("All items") && first.files.map(\.path) == ["web/index.html"],
              "\(first.status) \(first.answer)")
            return true
    }

    func checkChangeRecords() async {
        studioCheck("AC-13 the change records its scope, patch and revisions", first.scope == .instance && first.patch.contains("+<h1 class=\"title\">All items</h1>")
              && first.baseRevision != nil && first.finalRevision != nil && first.baseRevision?.id != first.finalRevision?.id)
        studioCheck("AC-15 the rebuilt application is verified in the restored scenario", !first.checks.isEmpty && first.checks.allSatisfy(\.passed),
              first.checks.map { "\($0.name)=\($0.passed) \($0.detail)" }.joined(separator: "; "))
        let heading = await text("return document.querySelector('h1').textContent;")
        studioCheck("AC-15 the preview shows the change", heading == "All items", heading ?? "nil")
        studioCheck("AC-19 before and after captures are linked to the change", first.beforeCapture != nil && first.afterCapture != nil)
        let changePrompt = studioAssistant.requests.last { $0.label == "ui-studio:edit" }?.prompt ?? ""
        studioCheck("a change request carries this conversation's question, not those before Clear", changePrompt.contains("Where does it post?")
              && !changePrompt.contains("What does this button do?"), String(changePrompt.suffix(900)))
    }

    func checkUndo() async {
        // An independent later edit stays when the change is undone (AC-14).
        watchdog.reached("An independent later edit stays when the change is undone")
        try? file().replacingOccurrences(of: "Add item</button>", with: "Add one item</button>").write(to: web.appendingPathComponent("index.html"), atomically: true, encoding: .utf8)
        session.undo(first.id)
        _ = await idle()
        studioCheck("AC-14 undo removes only that change", file().contains("<h1 class=\"title\">Items</h1>") && file().contains("Add one item"),
              file())
        studioCheck("AC-14 the undone change is marked", session.history.first { $0.id == first.id }?.status == .undone)

        // An overlapping later edit is a conflict: nothing is written (AC-14).
        watchdog.reached("An overlapping later edit is a conflict")
        assistant.lock.withLock { assistant.edits = [edit("intro", "Everything the team is working on.", "What the team does.")] }
        session.change("Shorten the intro")
        _ = await idle()
        if let second = session.history.last, second.status == .applied {
            let mine = file().replacingOccurrences(of: "What the team does.", with: "What the whole team does.")
            try? mine.write(to: web.appendingPathComponent("index.html"), atomically: true, encoding: .utf8)
            session.undo(second.id)
            _ = await idle()
            studioCheck("AC-14 an overlapping undo is a conflict", session.history.first { $0.id == second.id }?.status == .conflict
                  && session.undoConflicts[second.id] != nil)
            studioCheck("AC-14 a conflicting undo writes nothing", file() == mine)
        } else {
            studioCheck("AC-14 the second change applies", false, session.history.last?.answer ?? "nil")
        }
    }
}
