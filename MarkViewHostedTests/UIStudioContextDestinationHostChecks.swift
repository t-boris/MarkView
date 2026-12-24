// REQ-013: page destinations of context changes and their tracking records.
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

/// REQ-012 for the context turns that `contextChecks` made: an applied context change is a requirement of the
/// conversation's feature with the scenario it made, its Undo marks it rejected, and an answer or a refused change is not
/// recorded. Applied context changes can be exported, and nothing carries the test token.
@MainActor
func contextTrackingChecks(_ stage: StudioStageRun) {
    let run = StudioContextTrackingChecks(stage)
    run.checkAppliedContextRecords()
    run.checkUndoneContextRecords()
}

@MainActor
final class StudioContextTrackingChecks: StudioStageRun {
    var filled: StudioOperation?
    var dialog: StudioOperation?
    var filledRecord: FeatureStore.Written?

    func turn(_ request: String) -> StudioOperation? { session.history.last { $0.request == request } }
}

extension StudioContextTrackingChecks {
    func checkAppliedContextRecords() {
        func object(_ tracking: StudioOperation.Tracking?) -> FeatureStore.Written? {
            tracking.flatMap { tracking in store.objects.first { $0.slug == tracking.feature && $0.id == tracking.id } }
        }
        filled = turn("Fill it with random numbers"); dialog = turn("Show me the booking dialog")
        filledRecord = object(filled?.tracking)
        let dialogRecord = object(dialog?.tracking)
        studioCheck("REQ-012 an applied context change is a requirement of the conversation's feature", dialog?.tracking?.isRecorded == true
              && dialog?.tracking?.isBug == false && dialog?.tracking?.feature == filled?.tracking?.feature && dialog?.changeKind == nil
              && dialogRecord?.title == "Scenario: Show me the booking dialog" && dialogRecord?.front.string("status") == "implemented"
              && dialogRecord?.body.contains("- New scenario: Booking dialog, made from Random numbers") == true
              && dialogRecord?.body.contains("- Steps: click [data-testid=open-booking]") == true
              && dialogRecord?.front.strings("sources").isEmpty == false, dialogRecord?.body ?? "\(dialog?.tracking.map { "\($0.id) \($0.feature)" } ?? "nil")")
    }

    func checkUndoneContextRecords() {
        studioCheck("REQ-012 Undo of a context change marks its requirement rejected with a note", filled?.status == .undone
              && filledRecord?.front.string("status") == "rejected" && filledRecord?.body.contains("- Records: items 2 → 3") == true
              && filledRecord?.body.contains("## Reverted\n\nUndo in MarkView UI Studio returned to the scenario") == true,
              "\(filledRecord?.front.string("status") ?? "nil")\n\(filledRecord?.body ?? "")")
        studioCheck("REQ-012 an answer and a refused context change are not recorded",
              turn("Where do these items come from?")?.tracking == nil && turn("Add some users")?.tracking == nil)
        studioCheck("REQ-012 applied context changes can be exported with the code changes",
              session.exportableOperations.contains { $0.id == dialog?.id } && !session.exportableOperations.contains { $0.id == filled?.id })
        let records = store.objects.map { $0.title + "\n" + $0.front.join(body: $0.body) }
        studioCheck("REQ-012 no record carries the test token", records.allSatisfy { !$0.contains("markview-test-token") })
    }
}
