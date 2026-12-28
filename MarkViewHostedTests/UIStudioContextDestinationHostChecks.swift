// REQ-013: page destinations of context changes, and that a context change files no record.
import AppKit
import WebKit
import MarkViewCore
import XCTest
@testable import MarkView

extension StudioContextChecks {
    func checkScenarioNamingUnservedRequest() async {
        // DEC-015: a scenario naming a request that no rule serves gets the rule prepared, once, instead of being refused.
        assistant.lock.withLock {
            assistant.proposal = ["rules": [["id": "passport", "method": "GET", "path": "/api/passport", "operation": "respond",
                                             "responseStatus": 200, "responseBody": #"{"holder":"Ada"}"#,
                                             "evidence": [["kind": "observation", "detail": "Named by the scenario"]]]],
                                  "assumptions": []]
            assistant.edits = [contextPlan(ContextPlanAnswer(name: "Passport unavailable",
                                           overrides: [["ruleId": "", "method": "GET", "path": "/api/passport", "status": 503, "body": #"{"message":"down"}"#,
                                                        "empty": false, "hang": false, "delayMs": 0]]))]
        }
        let preparedBefore = studioAssistant.requests.filter { $0.label == "ui-studio:prepare" }.count
        session.change("Make the passport service fail")
        _ = await idle()
        let named = session.history.last
        studioCheck("DEC-015 a scenario naming a request no rule serves has the rule prepared, not refused", named?.status == .applied
              && session.spec.rules.contains { $0.id == "passport" && $0.path == "/api/passport" } && session.scenario.name == "Passport unavailable"
              && session.scenario.overrides.contains { $0.path == "/api/passport" && $0.status == 503 }
              && studioAssistant.requests.filter { $0.label == "ui-studio:prepare" }.count == preparedBefore + 1,
              "\(named?.status.rawValue ?? "nil") \(named?.answer ?? "")")
    }

    func checkRefusedNamedRequest() async {
        assistant.lock.withLock {
            assistant.proposal = [:]
            assistant.edits = [contextPlan(ContextPlanAnswer(name: "Ghost unavailable",
                                           overrides: [["ruleId": "", "method": "GET", "path": "/api/ghost", "status": 503, "body": #"{"message":"down"}"#,
                                                        "empty": false, "hang": false, "delayMs": 0]])),
                               contextPlan(ContextPlanAnswer(name: "Ghost unavailable again",
                                           overrides: [["ruleId": "", "method": "GET", "path": "/api/ghost", "status": 503, "body": #"{"message":"down"}"#,
                                                        "empty": false, "hang": false, "delayMs": 0]]))]
        }
        session.change("Make the ghost service fail")
        _ = await idle()
        let refusedNamed = session.history.last
        studioCheck("DEC-015 when the rule cannot be prepared the scenario is refused as before", refusedNamed?.status == .failed
              && refusedNamed?.answer.contains("no rule serves") == true && session.scenario.name == "Passport unavailable",
              "\(refusedNamed?.status.rawValue ?? "nil") \(refusedNamed?.answer ?? "")")
    }

    func checkFailedRuntimeCheck() async {
        assistant.lock.withLock {
            assistant.edits = [contextPlan(ContextPlanAnswer(name: "Runtime failure", steps: [["action": "click", "selector": "#runtime-button"]]))]
        }
        session.change("Trigger the runtime error")
        _ = await idle()
        studioCheck("a saved scenario with a failed runtime check is not reported as applied",
              session.history.last?.status == .failed
              && session.history.last?.checks.contains { $0.name == "No runtime errors" && !$0.passed } == true,
              session.history.last?.answer ?? "nil")
        session.activate(previousDestinationScenario)
        _ = await idle()
    }

    func checkRefusedContextChange() async {
        // A refused change is sent back once with its problems; refused twice, nothing changes.
        let current = session.scenario.id, saved = session.savedScenarios.count, sent = editRequests().count
        assistant.lock.withLock {
            assistant.edits = [contextPlan(ContextPlanAnswer(name: "Users", data: #"{"users":[{"id":1,"name":"Ann"}]}"#)),
                               contextPlan(ContextPlanAnswer(name: "Users", data: #"{"items":[{"id":"x"}]}"#))]
        }
        session.change("Add some users")
        _ = await idle()
        let refused = session.history.last
        let retry = editRequests().last?.prompt ?? ""
        studioCheck("REQ-013 an invalid context change is retried once with its problems", editRequests().count == sent + 2
              && retry.contains("Your previous context change was not saved") && retry.contains("unknown entity users"), String(retry.suffix(600)))
        studioCheck("REQ-013 a context change refused twice changes nothing", refused?.kind == .context && refused?.status == .failed
              && refused?.answer.contains("was refused") == true && session.scenario.id == current && session.savedScenarios.count == saved,
              refused?.answer ?? "nil")
    }

    func checkCorrectedContextChange() async {
        // A refused change corrected on the retry is applied; added records join the current ones.
        assistant.lock.withLock {
            assistant.edits = [contextPlan(ContextPlanAnswer(name: "One more", addData: #"{"items":[{"id":1,"name":"Again"}]}"#)),
                               contextPlan(ContextPlanAnswer(name: "One more", addData: #"{"items":[{"id":9,"name":"Nine"}]}"#))]
        }
        session.change("Add one more item")
        _ = await idle()
        let corrected = session.history.last
        let more = await items()
        studioCheck("REQ-013 a corrected context change is applied, and added records join the current ones", corrected?.status == .applied
              && more == "417,92,3051,Nine" && corrected?.context?.previousScenarioName == "Booking dialog", "\(more ?? "nil") \(corrected?.answer ?? "")")
    }

    func checkUndoOfContextChange() async {
        // Undo returns to the scenario the change was made from; the new scenario stays saved.
        if let filled {
            session.undo(filled.id)
            _ = await idle()
            let back = await items()
            studioCheck("REQ-013 Undo of a context change returns to the previous scenario", session.scenario.id == base.id && back == "Alpha,Beta"
                  && session.history.first { $0.id == filled.id }?.status == .undone, "\(session.scenario.id) \(back ?? "nil")")
            studioCheck("REQ-013 Undo keeps the new scenario saved", session.savedScenarios.contains { $0.id == made }
                  && FileManager.default.fileExists(atPath: StudioStore.scenariosFolder(root).appendingPathComponent(made + ".json").path)
                  && (session.notice ?? "").contains("stays saved"), session.notice ?? "")
        }
    }

    func checkCodeChangeWithoutSelection() async {
        // A code change works without a selection too: the prompt has the page, the edit is written and verified.
        assistant.lock.withLock {
            assistant.edits = [edit("page", "<title>Context</title>", "<title>Context page</title>", path: "web/context.html")]
        }
        session.change("Rename the page title")
        _ = await idle()
        let code = session.history.last
        let codePrompt = editRequests().last?.prompt ?? ""
        studioCheck("DEC-010 a code change without a selection edits the source", code?.kind == .edit && code?.status == .applied
              && code?.files.map(\.path) == ["web/context.html"] && code?.selection == "page /context.html"
              && codePrompt.hasPrefix("No element is selected") && !codePrompt.contains("Selected element"), "\(code?.status.rawValue ?? "nil") \(code?.answer ?? "")")
        if let code {
            session.undo(code.id)
            _ = await idle()
        }
    }
}

/// For the context turns that `contextChecks` made: a change that is already made files nothing in the project (no feature,
/// no requirement, no bug report), neither when it is applied nor when it is undone; it is offered for an export, which the
/// person starts.
@MainActor
func contextChangesFileNothingChecks(_ stage: StudioStageRun) {
    let run = StudioStageRun(stage)
    func turn(_ request: String) -> StudioOperation? { run.session.history.last { $0.request == request } }
    let filled = turn("Fill it with random numbers"), dialog = turn("Show me the booking dialog")
    studioCheck("an applied and an undone context change file no feature, requirement or bug report",
          dialog?.status == .applied && filled?.status == .undone && run.store.objects.isEmpty && run.store.overviews.isEmpty
          && run.store.bugFiles.isEmpty,
          "\(run.store.overviews.keys.sorted()) \(run.store.bugFiles.map(\.lastPathComponent))")
    studioCheck("an applied context change can be exported with the code changes",
          run.session.exportableOperations.contains { $0.id == dialog?.id } && !run.session.exportableOperations.contains { $0.id == filled?.id })
}
