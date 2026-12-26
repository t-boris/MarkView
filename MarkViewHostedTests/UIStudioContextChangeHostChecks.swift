// REQ-013: context changes made from the request box.
import AppKit
import WebKit
import MarkViewCore
import XCTest
@testable import MarkView

/// REQ-013 and DEC-010 in a real session: requests without a selection are about the page; a context change becomes a new
/// saved scenario that the page shows, with no source file written; a refused change is corrected once; Undo returns to
/// the scenario it was made from and keeps the new one; an answer changes nothing; a code change works without a selection.
@MainActor
func contextChecks(_ stage: StudioStageRun) async {
    let run = StudioContextChecks(stage)
    run.writeContextPage()
    await run.openBaseScenario()
    await run.checkScreenDiscovery()
    await run.checkAmbiguousScreenRequest()
    await run.checkAnswerWithoutSelection()
    run.checkAnswerPrompt()
    await run.checkDataRequestMakesScenario()
    run.checkNewScenarioIsActive()
    await run.checkScenarioReopensNextSession()
    run.checkNewScenarioFiles()
    await run.checkRestorationSteps()
    run.checkDestinationRules()
    await run.checkDestinationRetry()
    await run.checkMissedDestination()
    await run.checkFleetingScreen()
    await run.checkSelectedScreenScenario()
    await run.checkValidationCorrection()
    await run.checkScenarioNamingUnservedRequest()
    await run.checkRefusedNamedRequest()
    await run.checkFailedRuntimeCheck()
    await run.checkRefusedContextChange()
    await run.checkCorrectedContextChange()
    await run.checkUndoOfContextChange()
    await run.checkCodeChangeWithoutSelection()
}

@MainActor
final class StudioContextChecks: StudioStageRun {
    var base: StudioScenario!
    var savedBefore: Int = 0
    var answer: StudioOperation?
    var answerPrompt: String = ""
    var filled: StudioOperation?
    var numbers: String?
    var made: String = ""
    var changed: String = ""
    var previousDestinationScenario: StudioScenario!
    var beforeDestination: String = ""
    var reachedScenario: String = ""
    var reachedCount: Int = 0

    // The saved list of screens (REQ-021) is a file of its own, written when the screens are listed or opened: not part of what a request writes.
    func status() -> String {
        studioShell("git status --porcelain -uall", in: root).1.split(separator: "\n").filter { !$0.contains(".markview/studio/screens") }.joined(separator: "\n")
    }

    func items() async -> String? { await text("return Array.from(document.querySelectorAll('#items li')).map(l => l.textContent).join(',');") }

    func editRequests() -> [CLICompletion.Request] { studioAssistant.requests.filter { $0.label == "ui-studio:edit" } }
}

extension StudioContextChecks {
    func writeContextPage() {
        watchdog.reached("REQ-013 context changes from the one request box")
        let page = """
        <!doctype html><html><head><meta charset="utf-8"><title>Context</title></head><body>
        <ul id="items"></ul>
        <button id="book" data-testid="open-booking" onclick="document.getElementById('booking-dialog').hidden = false">Book</button>
        <div id="booking-dialog" hidden>Booking</div>
        <button id="transient-button" onclick="document.getElementById('transient-screen').hidden = false; setTimeout(() => document.getElementById('transient-screen').hidden = true, 450)">Transient screen</button>
        <div id="transient-screen" hidden>Code entry</div>
        <button id="runtime-button" onclick="throw new Error('Screen verification fixture')">Runtime error</button>
        <script>
        fetch('/api/items').then(r => r.json()).then(items => {
          document.getElementById('items').innerHTML = items.map(i => '<li>' + i.name + '</li>').join('');
        });
        </script>
        </body></html>

        """
        try? page.write(to: web.appendingPathComponent("context.html"), atomically: true, encoding: .utf8)
        // A clean tree, so that what a request writes is all that `git status` shows.
        _ = studioShell("git add -A && git -c user.email=t@example.com -c user.name=Test commit -qm context", in: root)
    }

    func openBaseScenario() async {
        base = session.scenario
        base.id = "context-base"
        base.name = "Context base"
        base.route = "/context.html"
        base.steps = []
        base.overrides = []
        base.data = nil
        session.activate(base)
        _ = await idle()
        session.clearSelection()
        _ = await studioWaitUntil(5) { true }
        let baseline = await items()
        studioCheck("REQ-013 the context page shows the baseline records", baseline == "Alpha,Beta" && session.selection == nil, baseline ?? "nil")
        savedBefore = session.savedScenarios.count
    }

    func checkScreenDiscovery() async {
        let screenRows: [[String: Any]] = [
            ["name": "Booking", "route": "/context.html", "selector": "#booking-dialog", "description": "Booking form",
             "instructions": "Click [data-testid=open-booking].", "source": "web/context.html: booking-dialog"],
            ["name": "Transient", "route": "/context.html", "selector": "#transient-screen", "description": "Code entry",
             "instructions": "Click #transient-button.", "source": "web/context.html: transient-screen"]]
        let previousScreenAnswer = studioAssistant.answer
        let assistant: Assistant = self.assistant
        studioAssistant.answer = { request in
            if request.label == "ui-studio:screens" {
                return try CLICompletion.Result(text: "", structured: ["screens": screenRows + [screenRows[0],
                    ["name": "External", "route": "https://example.com", "selector": "body", "instructions": "Navigate", "source": "guess"]],
                    "notes": ""], inputTokens: 10, outputTokens: 5, costUSD: 0)
            }
            return try assistant.respond(request)
        }
        // This part checks the request box's own path; the preparation ahead has its checks below (REQ-021).
        session.setPrepareScreens(false)
        session.discoverScreens()
        _ = await idle()
        studioAssistant.answer = previousScreenAnswer
        studioCheck("screen discovery keeps distinct same-route states and rejects duplicates and external routes",
              session.screens.count == 2 && session.scenario.id == base.id && session.savedScenarios.count == savedBefore)
        let discovery = studioAssistant.requests.last { $0.label == "ui-studio:screens" }
        studioCheck("screen discovery is read-only and includes the application folder",
              discovery?.readableFolder?.standardizedFileURL == root.standardizedFileURL
              && discovery?.prompt.contains("Application folder (relative to the project):") == true,
              discovery?.prompt ?? "nil")
    }

    func checkAmbiguousScreenRequest() async {
        var ambiguousContext = contextPlan(ContextPlanAnswer(name: "Main page"))
        ambiguousContext["needsClarification"] = true
        ambiguousContext["question"] = "Which screen?"
        ambiguousContext["options"] = ["Code entry", "Invalid QR code"]
        assistant.lock.withLock { assistant.edits = [ambiguousContext] }
        session.change("Show the main page")
        _ = await idle()
        let contextQuestion = session.history.last
        studioCheck("ambiguous screen requests ask before changing or saving the scenario",
              contextQuestion?.kind == .context && contextQuestion?.status == .clarification
              && contextQuestion?.options == ["Code entry", "Invalid QR code"] && session.scenario.id == base.id
              && session.savedScenarios.count == savedBefore)
        if let contextQuestion {
            assistant.lock.withLock { assistant.edits = [answerPlan("Code entry is the verification form.")] }
            session.change(contextQuestion.request, clarification: "Code entry", replacing: contextQuestion)
            _ = await idle()
        }
        session.clearConversation()
    }

    func checkAnswerWithoutSelection() async {
        // An answer without a selection changes nothing: no scenario, no file, the same page.
        assistant.lock.withLock { assistant.edits = [answerPlan("The list shows the items from /api/items.")] }
        session.change("Where do these items come from?")
        _ = await idle()
        answer = session.history.last
        answerPrompt = editRequests().last?.prompt ?? ""
        let afterAnswer = await items()
        studioCheck("DEC-010 an answer request changes nothing", answer?.kind == .question && answer?.status == .answered
              && answer?.answer == "The list shows the items from /api/items." && session.scenario.id == base.id
              && session.savedScenarios.count == savedBefore && status().isEmpty && afterAnswer == "Alpha,Beta",
              "\(answer?.kind.rawValue ?? "nil") \(answer?.status.rawValue ?? "nil") \(status())")
    }

    func checkAnswerPrompt() {
        studioCheck("DEC-010 a request without a selection is about the page, with its picture", answerPrompt.hasPrefix("No element is selected")
              && answerPrompt.contains("Page route: /context.html") && answer?.selection == "page /context.html"
              && editRequests().last?.images.first.map { FileManager.default.fileExists(atPath: $0.path) } == true, String(answerPrompt.prefix(300)))
        studioCheck("REQ-013 the prompt lists the environment for a context change", answerPrompt.contains("- items (id field id, 2 records): name:string!")
              && answerPrompt.contains("Ids: 1, 2") && answerPrompt.contains("- list-items: GET /api/items → list items")
              && answerPrompt.contains("Current scenario \"Context base\"") && !answerPrompt.contains("markview-test-token"), answerPrompt)
    }

    func checkDataRequestMakesScenario() async {
        // A data request without a selection is a context change, not code edits: stray edits are never written.
        assistant.lock.withLock {
            assistant.edits = [contextPlan(ContextPlanAnswer(name: "Random numbers", data: #"{"items":[{"id":1,"name":"417"},{"id":2,"name":"92"},{"id":3,"name":"3051"}]}"#,
                                           edits: [["path": "web/context.html", "search": "<title>Context</title>", "replace": "<title>Numbers</title>"]]))]
        }
        session.change("Fill it with random numbers")
        _ = await idle()
        filled = session.history.last
        numbers = await items()
        made = filled?.context?.scenarioId ?? ""
        changed = status()
        studioCheck("DEC-010 a data request without a selection makes a context change, not code edits", filled?.kind == .context
              && filled?.status == .applied && filled?.files.isEmpty == true && filled?.patch.isEmpty == true
              && ((try? String(contentsOf: web.appendingPathComponent("context.html"), encoding: .utf8)) ?? "").contains("<title>Context</title>"),
              "\(filled?.kind.rawValue ?? "nil") \(filled?.status.rawValue ?? "nil") \(filled?.answer ?? "")")
    }

    func checkNewScenarioIsActive() {
        studioCheck("REQ-013 the context change is a new saved scenario, active, with the request as description", !made.isEmpty
              && session.scenario.id == made && session.scenario.name == "Random numbers" && session.scenario.description == "Fill it with random numbers"
              && session.savedScenarios.contains { $0.id == made } && filled?.context?.previousScenarioId == base.id
              && filled?.selection == "page /context.html", "\(made) \(session.scenario.id)")
        studioCheck("REQ-013 the page shows the new scenario's records", numbers == "417,92,3051", numbers ?? "nil")
    }

    func checkScenarioReopensNextSession() async {
        // BUG-087: a new session for the project opens on the scenario this one ended on, with the data the person asked for.
        _ = await studioWaitUntil(5) { StudioStore.loadActiveScenarioID(root) == made }
        let reopened = StudioSession(root: root)
        studioCheck("BUG-087 a new session opens on the scenario the last one ended on", reopened.scenario.id == made
              && reopened.scenario.name == "Random numbers" && reopened.scenario.description == "Fill it with random numbers",
              "\(reopened.scenario.id) \(reopened.scenario.name)")
        await reopened.close()
        StudioStore.saveActiveScenarioID("deleted-scenario", root: root)
        let fallback = StudioSession(root: root)
        studioCheck("BUG-087 a scenario that no longer exists opens the built-in one", fallback.scenario.id == "builtin-populated", fallback.scenario.id)
        await fallback.close()
        StudioStore.saveActiveScenarioID(made, root: root)
    }

    func checkNewScenarioFiles() {
        // Besides the scenario, only the turn's tracking records (REQ-012) are written; no source file.
        studioCheck("REQ-013 only the new scenario's file is written", changed.contains(".markview/studio/scenarios/")
              && changed.split(separator: "\n").allSatisfy { $0.contains(".markview/studio/scenarios/") || $0.contains("docs/features/") },
              changed)
        studioCheck("REQ-013 the context change is verified and captured", filled?.checks.allSatisfy(\.passed) == true
              && filled?.checks.map(\.name) == ["Scenario saved", "Page loaded in the new scenario", "No runtime errors", "Project files unchanged"]
              && filled?.beforeCapture != nil && filled?.afterCapture != nil && filled?.context?.lines == ["Records: items 2 → 3"],
              filled?.checks.map { "\($0.name)=\($0.passed) \($0.detail)" }.joined(separator: "; ") ?? "nil")
    }

    func checkRestorationSteps() async {
        // Restoration steps open a page state; the new scenario is derived from the current one, its records included.
        assistant.lock.withLock {
            assistant.edits = [contextPlan(ContextPlanAnswer(name: "Booking dialog", steps: [["action": "click", "selector": "[data-testid=open-booking]", "text": "", "ms": 0]]))]
        }
        session.change("Show me the booking dialog")
        _ = await idle()
        let dialog = session.history.last
        let opened = await text("return String(document.getElementById('booking-dialog').hidden);")
        let dialogItems = await items()
        let dialogPrompt = editRequests().last?.prompt ?? ""
        studioCheck("REQ-013 restoration steps open the dialog in the new scenario", dialog?.status == .applied && opened == "false"
              && dialog?.context?.steps == ["click [data-testid=open-booking]"] && dialogItems == "417,92,3051"
              && dialog?.checks.contains { $0.name == "Restoration steps replayed" && $0.passed } == true,
              "\(opened ?? "nil") \(dialogItems ?? "nil") \(dialog?.checks.map { "\($0.name)=\($0.passed) \($0.detail)" } ?? [])")
        studioCheck("REQ-013 the next request remembers the context change", dialogPrompt.contains("(context change · page /context.html)")
              && dialogPrompt.contains("New scenario: Random numbers (made from Context base)"), String(dialogPrompt.suffix(1200)))
    }

    func checkDestinationRules() {
        let appOriginForCheck = URL(string: "http://localhost:1234/")!
        studioCheck("destination checks reject another origin and respect an explicitly requested query",
              !StudioSession.reached(expectedPath: "/account", url: URL(string: "https://other.example/account"), appURL: appOriginForCheck)
              && !StudioSession.reached(expectedPath: "/account?view=1", url: URL(string: "http://localhost:1234/account?view=2"), appURL: appOriginForCheck)
              && StudioSession.reached(expectedPath: "/account", url: URL(string: "http://localhost:1234/account?view=2"), appURL: appOriginForCheck))
    }

    func checkDestinationRetry() async {
        // A page request must reach its destination, not merely execute its clicks. Retry from the original scenario with
        // the observed result, and do not save a candidate that failed both attempts.
        previousDestinationScenario = session.scenario
        beforeDestination = session.scenario.id
        let beforeDestinationCount = session.savedScenarios.count
        let beforeDestinationRequests = editRequests().count
        assistant.lock.withLock {
            assistant.edits = [contextPlan(ContextPlanAnswer(name: "Wrong page", expectedPath: "/not-reached")),
                               contextPlan(ContextPlanAnswer(name: "Reached page", steps: [["action": "click", "selector": "[data-testid=open-booking]", "text": "", "ms": 0]],
                                           expectedPath: "/context.html", expectedSelector: "#booking-dialog"))]
        }
        session.change("Open the booking dialog on the context page")
        _ = await idle()
        let destination = session.history.last
        let destinationRetry = editRequests().last?.prompt ?? ""
        studioCheck("a missed destination is retried using the observed path", editRequests().count == beforeDestinationRequests + 2
              && destinationRetry.contains("Expected page /not-reached") && destinationRetry.contains("/context.html"), destinationRetry.suffix(600).description)
        studioCheck("only the verified scenario is saved", destination?.status == .applied && session.scenario.name == "Reached page"
              && session.savedScenarios.count == beforeDestinationCount + 1 && !session.savedScenarios.contains { $0.name == "Wrong page" }
              && destination?.checks.contains { $0.name == "Requested page reached" && $0.passed } == true,
              "\(destination?.status.rawValue ?? "nil") \(session.scenario.name)")
        reachedScenario = session.scenario.id
        reachedCount = session.savedScenarios.count
    }

    func checkMissedDestination() async {
        assistant.lock.withLock {
            assistant.edits = [contextPlan(ContextPlanAnswer(name: "Unreachable", expectedPath: "/context.html", expectedSelector: "#missing")),
                               contextPlan(ContextPlanAnswer(name: "Still unreachable", expectedPath: "/context.html", expectedSelector: "#missing"))]
        }
        session.change("Open the missing page")
        _ = await idle()
        let missed = session.history.last
        studioCheck("a destination missed twice is reported as failed and the original scenario is restored", missed?.status == .failed
              && missed?.answer.contains("not reached") == true && missed?.answer.contains("#missing") == true && session.scenario.id == reachedScenario
              && session.savedScenarios.count == reachedCount && session.webView.url?.path == "/context.html",
              "\(missed?.status.rawValue ?? "nil") \(missed?.answer ?? "") \(session.webView.url?.path ?? "nil")")
        studioCheck("the failed trial did not replace the original scenario", beforeDestination != reachedScenario)
    }

    func checkFleetingScreen() async {
        // A selected screen remains the destination even if the assistant substitutes the current page's generic selector.
        let transientScreen = session.screens[1]
        assistant.lock.withLock {
            assistant.edits = [contextPlan(ContextPlanAnswer(name: "Transient", steps: [["action": "click", "selector": "#transient-button"]],
                                           expectedPath: "/context.html", expectedSelector: "body")),
                               contextPlan(ContextPlanAnswer(name: "Transient retry", steps: [["action": "click", "selector": "#transient-button"]],
                                           expectedPath: "/context.html", expectedSelector: "body"))]
        }
        session.openScreen(transientScreen)
        _ = await idle()
        studioCheck("a fleeting screen cannot pass and a selected screen's selector cannot be weakened",
              session.history.last?.status == .failed && session.history.last?.answer.contains("#transient-screen") == true
              && session.scenario.id == reachedScenario && session.savedScenarios.count == reachedCount,
              session.history.last?.answer ?? "nil")
        session.activate(base)
        _ = await idle()
    }

    func checkSelectedScreenScenario() async {
        assistant.lock.withLock {
            assistant.edits = [contextPlan(ContextPlanAnswer(name: "Selected booking", steps: [["action": "click", "selector": "[data-testid=open-booking]"]]))]
        }
        session.openScreen(session.screens[0])
        _ = await idle()
        studioCheck("opening a selected screen creates a scenario with enforced destination checks",
              session.history.last?.status == .applied && session.scenario.expectedSelector == "#booking-dialog"
              && session.scenario.expectedPath == "/context.html",
              "\(session.history.last?.status.rawValue ?? "nil"): \(session.history.last?.answer ?? "")")
        session.activate(session.savedScenarios.first { $0.id == reachedScenario } ?? previousDestinationScenario)
        _ = await idle()
        assistant.lock.withLock {
            assistant.edits = [contextPlan(ContextPlanAnswer(name: "Unreachable answer", expectedPath: "/missing")), answerPlan("I could not open it.")]
        }
        session.change("Open another missing page")
        _ = await idle()
        let explainedMiss = session.history.last
        studioCheck("an explanation after a failed trial does not turn it into a successful answer", explainedMiss?.status == .failed
              && explainedMiss?.answer.contains("not reached") == true && explainedMiss?.answer.contains("I could not open it") == true
              && session.scenario.id == reachedScenario, explainedMiss?.answer ?? "nil")
    }

    func checkValidationCorrection() async {
        let beforeCombinedRetry = editRequests().count
        assistant.lock.withLock {
            assistant.edits = [contextPlan(ContextPlanAnswer(name: "Invalid data", data: #"{"unknown":[{"id":1}]}"#)),
                               contextPlan(ContextPlanAnswer(name: "Wrong destination", expectedPath: "/missing")),
                               contextPlan(ContextPlanAnswer(name: "Corrected destination", expectedPath: "/context.html", expectedSelector: "body"))]
        }
        session.change("Open the context page")
        _ = await idle()
        studioCheck("a validation correction does not consume the destination correction", editRequests().count == beforeCombinedRetry + 3
              && session.history.last?.status == .applied && session.scenario.name == "Corrected destination",
              "\(session.history.last?.status.rawValue ?? "nil") \(session.scenario.name)")
    }
}
