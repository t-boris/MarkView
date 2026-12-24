// REQ-013 and BUG-084: what a derived scenario keeps and what the prompt shows.
import AppKit
import MarkViewCore
import CryptoKit
import os
import Darwin
import WebKit
import XCTest
@testable import MarkView

extension StudioContextPlanningModelChecks {
    func checkNewBodies() {
        func chainProblems(_ body: String, status: Int = 200) -> [String] {
            StudioContextValidator.problems(StudioContextPlan(structured: contextObject(ContextFields(overrides: [overrideObject(OverrideFields(ruleId: "fetch-chain", status: status, body: body))]))),
                                            current: base, spec: chainSpec)
        }
        let fuller = #"{"underlying":"SPX","strikes":[5800,5805],"contracts":[{"strike":5800,"type":"put","bid":2}],"extra":true}"#
        studioCheck("BUG-084 a new body of the same shape passes, with other values and list lengths", chainProblems(fuller).isEmpty,
              chainProblems(fuller).joined(separator: " | "))
        let dropped = chainProblems(#"{"contracts":[]}"#)
        studioCheck("BUG-084 a new body that leaves out keys of the current answer is refused, naming them",
              dropped.count == 1 && dropped[0].contains("fetch-chain") && dropped[0].contains("strikes, underlying"), dropped.joined(separator: " | "))
        studioCheck("BUG-084 a new body of another kind is refused", chainProblems("[1,2]").first?.contains("must be a JSON object") == true)
        studioCheck("BUG-084 an error override keeps any body", chainProblems(#"{"error":"down"}"#, status: 503).isEmpty)
        let copied = chainProblems(#"{"underlying":"SPX","strikes":[5890,"… 3 more like these"],"contracts":[]}"#)
        studioCheck("BUG-084 a body that copies a shortened list is refused", copied.count == 1 && copied[0].contains("shortened list"), copied.joined(separator: " | "))
    }

    func checkGivingUp() {
        // Giving up on data the application can change is asked about once.
        func givenUp(_ unsupported: [String], overrides: [[String: Any]] = []) -> [String] {
            StudioContextValidator.givenUpProblems(StudioContextPlan(structured: contextObject(ContextFields(overrides: overrides, unsupported: unsupported))),
                                                   current: base, spec: chainSpec)
        }
        let gaveUp = givenUp(["Could not build the full answer of fetch-chain: its lists are shortened."])
        studioCheck("BUG-084 an unsupported note that gives up on a fixed-answer rule is sent back, naming the override to write",
              gaveUp.count == 1 && gaveUp[0].contains("override of fetch-chain") && gaveUp[0].contains("Do not leave it in `unsupported`"), gaveUp.joined(separator: " | "))
        studioCheck("BUG-084 the same note given up by its path is sent back too", givenUp(["GET /api/chain cannot return more strikes"]).count == 1)
        studioCheck("BUG-084 an honest note about something no rule answers stays", givenUp(["A live tick stream is not simulated."]).isEmpty
              && givenUp(["list-projects has no field for colours"]).isEmpty)
        studioCheck("BUG-084 a note next to an override of that rule stays",
              givenUp(["fetch-chain: the second expiry is unchanged"], overrides: [overrideObject(OverrideFields(ruleId: "fetch-chain", status: 200, body: "{}"))]).isEmpty)
        studioCheck("BUG-084 the change names a new answer",
              StudioContextValidator.describe(StudioOverride(ruleId: "fetch-chain", status: 200, body: .object([:]))) == "fetch-chain: status 200, a new answer")
        studioCheck("BUG-084 lists are shortened to their first items, nested too",
              StudioJSON.array([.number(1), .array([.number(1), .number(2), .number(3)]), .number(3)]).abbreviated(items: 2)
              == .array([.number(1), .array([.number(1), .number(2), .string("… 1 more like these")]), .string("… 1 more like these")]))
    }

    func checkStoredHistory() {
        // Stored history and scenarios: new fields are optional, old files load, an unknown kind does not lose the history.
        func reencode<T: Codable>(_ value: T, _ edit: (inout [String: Any]) -> Void) -> T? {
            guard let data = try? StudioStore.encoder.encode(value),
                  var object = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any] else { return nil }
            edit(&object)
            guard let edited = try? JSONSerialization.data(withJSONObject: object) else { return nil }
            return try? StudioStore.decoder.decode(T.self, from: edited)
        }
        let plain = StudioOperation(id: "e0", kind: .edit, request: "Bigger", created: Date(timeIntervalSince1970: 1_800_000_000), status: .applied)
        studioCheck("REQ-013 a history entry from before context changes loads", reencode(plain) { $0["context"] = nil } == plain)
        contextOperation = StudioOperation(id: "c1", kind: .context, request: request, created: Date(timeIntervalSince1970: 1_800_000_000), status: .applied)
        contextOperation.context = change
        contextOperation.selection = StudioPrompts.pageElement("/projects")
        studioCheck("REQ-013 a context change round-trips", reencode(contextOperation as StudioOperation) { _ in } == contextOperation)
        studioCheck("REQ-013 an unknown kind of a later version loads as a question", reencode(contextOperation as StudioOperation) { $0["kind"] = "future" }?.kind == .question)
        let damaged = reencode(contextOperation as StudioOperation) { $0["context"] = 42 }
        studioCheck("REQ-013 a damaged context entry does not lose the history", damaged?.id == "c1" && damaged?.context?.scenarioId == "")
        let partial = reencode(contextOperation as StudioOperation) { object in
            var context = object["context"] as? [String: Any] ?? [:]
            context["records"] = "many"
            context["previous"] = nil
            object["context"] = context
        }
        studioCheck("REQ-013 a context entry with a wrong field keeps the rest", partial?.context?.scenarioName == "Many projects 2"
              && partial?.context?.records.isEmpty == true && partial?.context?.previous == nil)
        studioCheck("REQ-013 a scenario from before descriptions loads", reencode(base) { $0["description"] = nil } == base
              && reencode(next) { _ in }?.description == request)
    }

    func checkShownPrompt() {
        // The prompt: the page when nothing is selected, the environment for a context change, the refused change once.
        shown = base
        shown.route = "/projects"
        shown.overrides = [StudioOverride(ruleId: "list-projects", empty: true)]
        shown.steps = [StudioStep(action: .click, selector: "#add")]
        shown.role.user = .object(["name": .string("Test User"), "email": .string("test@example.com"), "apiKey": .string("sk-ant-abcdefghijklmnopqrstuvwxyz")])
        var secretSpec: StudioEnvironmentSpec = spec
        secretSpec.seed["projects"]?[0] = .object(["id": .number(1), "name": .string("Apollo"), "status": .string("active"), "password": .string("hunter2secret")])
        page = StudioPrompts.editPrompt(StudioEditRequest(text: "Fill it with random numbers", scenario: shown, route: "/projects",
                                                              pageImage: "/tmp/page.png", spec: secretSpec,
                                                              refusedContext: ["projects 5: status must be one of active, archived"]),
                                            redactor: redactor)
        studioCheck("DEC-010 a request without a selection is about the page", page.hasPrefix("No element is selected") && page.contains("Page route: /projects")
              && page.contains("A picture of the page: /tmp/page.png") && !page.contains("Selected element"), String(page.prefix(300)))
        studioCheck("REQ-013 the prompt lists entities with fields, ids and rules", page.contains("- projects (id field id, 3 records): name:string!, status:string!(active|archived)")
              && page.contains("projectId:integer!→projects") && page.contains("Ids: 1, 2, 3") && page.contains("- list-projects: GET /api/projects → list projects")
              && page.contains("- me: GET /api/me → session"), page)
    }

    func checkPromptOverrides() {
        studioCheck("REQ-013 the prompt shows the current overrides and steps in the plan's form",
              page.contains(#"{"body":"","delayMs":0,"empty":true,"hang":false,"method":"","path":"","ruleId":"list-projects","status":0}"#)
              && page.contains(##"{"action":"click","ms":0,"selector":"#add","text":""}"##), page)
        studioCheck("REQ-013 the prompt never shows the test token or confidential values", !page.contains("markview-test-token") && !page.contains("hunter2secret")
              && !page.contains("sk-ant-") && page.contains("test@example.com"), page)
        studioCheck("REQ-013 a refused change comes back with its problems", page.contains("Your previous context change was not saved")
              && page.contains("- projects 5: status must be one of active, archived") && page.hasSuffix("return the whole corrected change."))
        let realAuthPrompt = StudioPrompts.editPrompt(StudioEditRequest(text: "Sign in", scenario: shown, supabaseAuthReal: true),
                                                     redactor: redactor)
        studioCheck("a real Supabase connection is not described as a mock", realAuthPrompt.contains("Supabase connection is set to Real")
              && !realAuthPrompt.contains("Built-in Supabase Auth is active"))
    }

    func checkSelectionPrompt() {
        let heading = StudioSelectionContext(["rect": ["x": 0, "y": 0, "width": 1, "height": 1], "tag": "h1", "selector": "h1"])!
        let elementPrompt = StudioPrompts.editPrompt(StudioEditRequest(text: "Why?", selection: heading), redactor: redactor)
        studioCheck("DEC-010 a request with a selection is about the element, without an environment block when none is known",
              elementPrompt.hasPrefix("Selected element: h1") && !elementPrompt.contains("No element is selected") && !elementPrompt.contains("Simulated environment"))

        // The conversation remembers what a context change made.
        let remembered = StudioPrompts.conversationBlock([contextOperation], redactor: redactor)
        studioCheck("REQ-013 a remembered context change names its scenario and what changed", remembered.contains("(context change · page /projects)")
              && remembered.contains("New scenario: Many projects 2 (made from Populated)") && remembered.contains("Records: projects 3 → 2")
              && remembered.contains("Not done: A chart nothing serves") && !remembered.contains("· element page"), remembered)
    }
}

/// The `context` part of the assistant's strict answer, as the planning checks build it.
struct ContextFields {
    var name = ""
    var data = ""
    var addData = ""
    var userJSON = ""
    var route = ""
    var overrides: [[String: Any]] = []
    var steps: [[String: Any]] = []
    var testTime = ""
    var locale = ""
    var timeZone = ""
    var theme = ""
    var unsupported: [String] = []
}

/// One override of the assistant's strict answer.
struct OverrideFields {
    var ruleId = ""
    var method = ""
    var path = ""
    var status = 0
    var body = ""
    var empty = false
    var hang = false
    var delayMs = 0
}
