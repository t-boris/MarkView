// REQ-013: reading and checking a context plan.
import AppKit
import MarkViewCore
import CryptoKit
import os
import Darwin
import WebKit
import XCTest
@testable import MarkView

@MainActor
final class StudioContextPlanningModelChecks {
    var spec: StudioEnvironmentSpec!
    var redactor: StudioRedactor!
    var base: StudioScenario!
    var system: String = ""
    var plan: StudioContextPlan!
    var taken: [StudioScenario] = []
    var request: String = ""
    var next: StudioScenario!
    var change: StudioContextChange!
    var chain: StudioScenario!
    var afterSlow: StudioScenario!
    var chainSpec: StudioEnvironmentSpec!
    var chainBlock: String = ""
    var contextOperation: StudioOperation!
    var shown: StudioScenario!
    var page: String = ""

    func contextObject(_ fields: ContextFields = ContextFields()) -> [String: Any] {
        ["name": fields.name, "description": "", "route": fields.route, "data": fields.data, "addData": fields.addData, "userJSON": fields.userJSON,
         "overrides": fields.overrides, "steps": fields.steps, "testTime": fields.testTime, "locale": fields.locale, "timeZone": fields.timeZone,
         "theme": fields.theme, "unsupported": fields.unsupported]
    }

    func overrideObject(_ fields: OverrideFields) -> [String: Any] {
        ["ruleId": fields.ruleId, "method": fields.method, "path": fields.path, "status": fields.status, "body": fields.body,
         "empty": fields.empty, "hang": fields.hang, "delayMs": fields.delayMs]
    }

    func stepObject(_ action: String, _ selector: String = "", text: String = "", ms: Int = 0) -> [String: Any] {
        ["action": action, "selector": selector, "text": text, "ms": ms]
    }

    /// The whole answer of the request call, as the schema requires it.
    func planObject(kind: String, answer: String = "", context: [String: Any]? = nil, edits: [[String: Any]] = []) -> [String: Any] {
        ["kind": kind, "answer": answer, "scope": "unknown", "scopeNote": "", "needsClarification": false, "question": "", "options": [],
         "summary": "", "edits": edits, "context": context ?? contextObject()]
    }

    // Checks against the environment and the current scenario.
    func problems(_ object: [String: Any]) -> [String] {
        StudioContextValidator.problems(StudioContextPlan(structured: object), current: base, spec: spec)
    }
}

extension StudioContextPlanningModelChecks {
    func prepareContextFixtures() {
        func project(_ id: Int, _ name: String, _ status: String = "active") -> StudioJSON {
            .object(["id": .number(Double(id)), "name": .string(name), "status": .string(status)])
        }
        spec = StudioEnvironmentSpec()
        spec.entities = [
            StudioEntity(name: "projects", fields: [StudioField(name: "name", type: "string", required: true),
                                                     StudioField(name: "status", type: "string", required: true, enumValues: ["active", "archived"])]),
            StudioEntity(name: "tasks", fields: [StudioField(name: "title", type: "string", required: true),
                                                  StudioField(name: "projectId", type: "integer", required: true, references: "projects")]),
        ]
        spec.seed = [
            "projects": [project(1, "Apollo"), project(2, "Gemini"), project(3, "Mercury", "archived")],
            "tasks": [.object(["id": .number(10), "title": .string("Design"), "projectId": .number(1)]),
                      .object(["id": .number(11), "title": .string("Build"), "projectId": .number(1)])],
        ]
        spec.rules = [
            StudioRule(id: "list-projects", method: "GET", path: "/api/projects", operation: .list, entity: "projects", filters: ["status"]),
            StudioRule(id: "get-project", method: "GET", path: "/api/projects/:id", operation: .get, entity: "projects",
                       include: [StudioInclude(field: "tasks", entity: "tasks", foreignKey: "projectId")]),
            StudioRule(id: "create-project", method: "POST", path: "/api/projects", operation: .create, entity: "projects"),
            StudioRule(id: "rename-project", method: "PATCH", path: "/api/projects/:id", operation: .update, entity: "projects"),
            StudioRule(id: "delete-project", method: "DELETE", path: "/api/projects/:id", operation: .delete, entity: "projects"),
            StudioRule(id: "me", method: "GET", path: "/api/me", operation: .session),
        ]
            redactor = StudioRedactor()
            // The populated scenario, in whole seconds as the stored files keep dates.
            base = StudioScenario(id: "populated", name: "Populated", kind: .populated)
            base.updated = Date(timeIntervalSince1970: 1_790_000_000)
    }

    func checkEditPlanKinds() {
        // DEC-010: the kind is in the same structured answer; an older answer without one is read from what it has.
        let answered = StudioPrompts.editPlan(from: planObject(kind: "answer", answer: " It posts to /api/projects. "))
        studioCheck("DEC-010 an answer is read as an answer, with no context", answered?.kind == .answer
              && answered?.answer == "It posts to /api/projects." && answered?.context == nil && answered?.edits.isEmpty == true)
        let older = StudioPrompts.editPlan(from: ["scope": "instance", "summary": "x", "edits": [["path": "a.css", "search": "a", "replace": "b"]]])
        studioCheck("DEC-010 an answer without a kind and with edits is a code change", older?.kind == .code && older?.edits.count == 1)
        studioCheck("DEC-010 an answer without a kind and with only an answer text is an answer", StudioPrompts.editPlan(from: ["answer": "Because."])?.kind == .answer)
        studioCheck("DEC-010 the schema's kinds are answer, context and code",
              ((StudioPrompts.editSchema["properties"] as? [String: Any])?["kind"] as? [String: Any])?["enum"] as? [String] == ["answer", "context", "code"])
        system = StudioPrompts.editSystem.replacingOccurrences(of: #"\s+"#, with: " ", options: .regularExpression)
        studioCheck("DEC-010 a data request is always a context change, never a pointer to another button",
              system.contains("Every request to see, add, fill or show data is a context change") && system.contains("never send the person to another button")
              && system.contains("never say that data cannot be changed"))
        studioCheck("DEC-010 the clarification stays for ambiguous code changes", system.contains("`needsClarification`"))
    }

    func checkStrictSchema() {
        // Strict structured output (Codex): every object lists all of its properties as required.
        func strictProblems(_ schema: Any, at path: String) -> [String] {
            guard let object = schema as? [String: Any] else { return [] }
            var problems: [String] = []
            if let properties = object["properties"] as? [String: Any] {
                let required = Set(object["required"] as? [String] ?? [])
                if required != Set(properties.keys) { problems.append(path + ": required " + required.sorted().joined(separator: ",")) }
                for (key, value) in properties { problems += strictProblems(value, at: path + "." + key) }
            }
            if let items = object["items"] { problems += strictProblems(items, at: path + "[]") }
            return problems
        }
        let strict = strictProblems(StudioPrompts.editSchema, at: "plan")
        studioCheck("REQ-013 the request schema is strict: every property is required, also in context, overrides and steps", strict.isEmpty, strict.joined(separator: "; "))
        let contextProperties = ((StudioPrompts.editSchema["properties"] as? [String: Any])?["context"] as? [String: Any])?["properties"] as? [String: Any]
        studioCheck("REQ-013 records, the user and bodies travel as JSON text", (contextProperties?["data"] as? [String: Any])?["type"] as? String == "string"
              && (contextProperties?["addData"] as? [String: Any])?["type"] as? String == "string"
              && (contextProperties?["userJSON"] as? [String: Any])?["type"] as? String == "string")
    }

    func checkContextPlanRead() {
        // Reading a context plan.
        let raw = contextObject(ContextFields(name: "Many projects",
                                data: #"{"projects":[{"id":1,"name":"Apollo","status":"active"},{"id":4,"name":"Vega","status":"archived"}]}"#,
                                overrides: [overrideObject(OverrideFields(ruleId: "list-projects", delayMs: 1500))],
                                steps: [stepObject("click", "#add"), stepObject("type", "input[name=title]", text: " New task ")],
                                testTime: "2026-03-01T09:30:00Z", locale: "de-DE", timeZone: "Europe/Berlin", theme: "dark",
                                unsupported: ["A chart nothing serves", ""]))
        let contextPlan = StudioPrompts.editPlan(from: planObject(kind: "context", context: raw))
        plan = contextPlan?.context ?? StudioContextPlan()
        studioCheck("REQ-013 a context answer is read as a context plan", contextPlan?.kind == .context && plan.parseProblems.isEmpty
              && plan.data?["projects"]?.count == 2 && plan.addedData == nil && plan.user == nil, "\(plan.parseProblems)")
    }

    func checkPlanStepsAndOverrides() {
        studioCheck("REQ-013 overrides and steps are read; zero and empty mean not given", plan.overrides.count == 1 && plan.overrides[0].ruleId == "list-projects"
              && plan.overrides[0].delayMs == 1500 && plan.overrides[0].status == nil && plan.overrides[0].empty == nil && plan.overrides[0].method == nil
              && plan.steps.count == 2 && plan.steps[0].selector == "#add" && plan.steps[0].text == nil && plan.steps[1].text == " New task ")
    }

    func checkPlanClock() {
        studioCheck("REQ-013 clock, locale, time zone, theme and notes are read", plan.testTime == ISO8601DateFormatter().date(from: "2026-03-01T09:30:00Z")
              && plan.locale == "de-DE" && plan.timeZone == "Europe/Berlin" && plan.theme == .dark && plan.unsupported == ["A chart nothing serves"])
    }

    func checkUnreadablePlan() {
        let broken = StudioContextPlan(structured: contextObject(ContextFields(data: "not json", userJSON: "[1]", overrides: [overrideObject(OverrideFields(ruleId: "me", status: 200, body: "{oops"))],
                                                                 steps: [stepObject("hover", "#a")], testTime: "next tuesday", theme: "sepia")))
        let brokenText = broken.parseProblems.joined(separator: " | ")
        studioCheck("REQ-013 what cannot be read is a problem, not a guess", broken.parseProblems.count == 6 && brokenText.contains("`data`")
              && brokenText.contains("`userJSON`") && brokenText.contains("`body`") && brokenText.contains("hover") && brokenText.contains("`testTime`")
              && brokenText.contains("`theme`"), brokenText)
        studioCheck("REQ-013 an answer without a context object is a problem", StudioContextPlan(structured: nil).parseProblems.count == 1)
    }

    func checkPlanProblems() {
        studioCheck("REQ-013 a valid plan passes", StudioContextValidator.problems(plan, current: base, spec: spec).isEmpty,
              StudioContextValidator.problems(plan, current: base, spec: spec).joined(separator: " | "))
        let unknown = problems(contextObject(ContextFields(data: #"{"users":[{"id":1}]}"#)))
        studioCheck("REQ-013 records of an unknown entity are refused, naming the known ones", unknown.count == 1 && unknown[0].contains("unknown entity users")
              && unknown[0].contains("projects, tasks"), unknown.joined(separator: " | "))
        let invalid = problems(contextObject(ContextFields(data: #"{"projects":[{"id":5,"name":"X","status":"paused"},{"id":6,"name":7,"status":"active"},{"name":"No id","status":"active"}]}"#)))
        studioCheck("REQ-013 records are checked like any record: enumerations, types and ids", invalid.count >= 3
              && invalid.contains { $0.contains("must be one of") } && invalid.contains { $0.contains("must be string") }
              && invalid.contains { $0.contains("needs a string or integer id") }, invalid.joined(separator: " | "))
        let twice = problems(contextObject(ContextFields(addData: #"{"projects":[{"id":1,"name":"Again","status":"active"}]}"#)))
        studioCheck("REQ-013 an added record cannot reuse an id", twice.contains { $0.contains("id 1 is used twice") }, twice.joined(separator: " | "))
        let dangling = problems(contextObject(ContextFields(data: #"{"projects":[{"id":9,"name":"Only","status":"active"}]}"#)))
        studioCheck("REQ-013 kept records may not be left pointing at replaced ones", dangling.count == 2
              && dangling.allSatisfy { $0.contains("points at projects 1") }, dangling.joined(separator: " | "))
        let addedTask = problems(contextObject(ContextFields(addData: #"{"tasks":[{"id":12,"title":"Ship","projectId":2},{"id":13,"title":"Lost","projectId":99}]}"#)))
        studioCheck("REQ-013 an added record's references are checked", addedTask.count == 1 && addedTask[0].contains("projects 99"), addedTask.joined(separator: " | "))
    }

    func checkOverrideAndStepProblems() {
        let rules = problems(contextObject(ContextFields(overrides: [overrideObject(OverrideFields(ruleId: "nope", status: 500)), overrideObject(OverrideFields(method: "get", path: "/api/projects", status: 500)),
                                                       overrideObject(OverrideFields(ruleId: "list-projects", empty: true)), overrideObject(OverrideFields(ruleId: "me")),
                                                       overrideObject(OverrideFields(ruleId: "get-project", body: #"{"error":"x"}"#)), overrideObject(OverrideFields(ruleId: "delete-project", status: 999))])))
        studioCheck("REQ-013 overrides name rules that exist, once, and change something", rules.count == 5
              && rules[0].contains("nope, which does not exist") && rules[0].contains("list-projects")
              && rules.contains { $0.contains("list-projects has two overrides") } && rules.contains { $0.contains("changes nothing") }
              && rules.contains { $0.contains("a body needs a status") } && rules.contains { $0.contains("999 is not an HTTP status") }, rules.joined(separator: " | "))
        let steps = problems(contextObject(ContextFields(steps: [stepObject("click"), stepObject("wait", ms: 0), stepObject("navigate", text: "https://evil.example/"),
                                                   stepObject("press", "input", text: "Enter"), stepObject("wait", ms: 500), stepObject("navigate", text: "/projects/2")])))
        studioCheck("REQ-013 steps are checked before they are replayed", steps.count == 3 && steps[0].contains("Step 1 (click)")
              && steps[1].contains("Step 2 (wait)") && steps[2].contains("Step 3 (navigate)"), steps.joined(separator: " | "))
    }

    func checkDestinations() {
        var invalidDestination = contextObject()
        invalidDestination["expectedPath"] = "https://example.invalid/"
        invalidDestination["expectedSelector"] = "main\nheader"
        let destinationProblems = problems(invalidDestination)
        studioCheck("destination expectations reject external paths and multiline selectors", destinationProblems.count == 2,
              destinationProblems.joined(separator: " | "))
        var validDestination = contextObject()
        validDestination["expectedPath"] = "/account"
        validDestination["expectedSelector"] = "main h1"
        let destinationPlan = StudioContextPlan(structured: validDestination)
        let destinationScenario = StudioContextValidator.scenario(destinationPlan, from: base, spec: spec, request: "Open account", taken: [])
        studioCheck("destination expectations are saved in the scenario", destinationScenario.expectedPath == "/account"
              && destinationScenario.expectedSelector == "main h1")
        studioCheck("the assistant is told how to use the simulated sign-in", system.contains("Setting `userJSON` alone does not create a browser session")
              && system.contains("actually sign in with restoration steps") && system.contains("do not override its auth requests"))
        let place = problems(contextObject(ContextFields(route: "projects list", locale: "??", timeZone: "Mars/Olympus")))
        studioCheck("REQ-013 the route, locale and time zone are checked", place.count == 3, place.joined(separator: " | "))
    }

    func checkDerivedScenario() {
        // The new scenario derived from the current one.
        taken = [base, StudioScenario(id: "many-projects", name: "Many projects")]
        request = "Show many projects, with a slow list"
        next = StudioContextValidator.scenario(plan, from: base, spec: spec, request: request, taken: taken)
        studioCheck("REQ-013 the new scenario has a name and id of its own, the request as description, and kind custom",
              next.name == "Many projects 2" && next.id == StudioStore.safeID("Many projects 2") && next.id != base.id && next.kind == .custom
              && next.description == request && next.revision == 1, "\(next.name) \(next.id)")
        studioCheck("REQ-013 only the named entities' records are replaced", next.data?["projects"]?.count == 2 && next.data?["tasks"] == spec.seed["tasks"])
    }

    func checkDerivedContents() {
        studioCheck("REQ-013 the overrides, steps, clock, locale, time zone and theme come from the plan", next.overrides == plan.overrides
              && next.steps == plan.steps && next.testTime == plan.testTime && next.locale == "de-DE" && next.timeZone == "Europe/Berlin" && next.theme == .dark
              && next.route == base.route && next.viewport == base.viewport)
        studioCheck("REQ-013 the new scenario is compatible with the environment", StudioScenarioCompatibility.problems(next, spec: spec).isEmpty
              && !next.contractFingerprint.isEmpty, StudioScenarioCompatibility.problems(next, spec: spec).joined(separator: " | "))
    }

    func checkScenarioChange() {
        change = StudioContextValidator.change(from: base, to: next, spec: spec, unsupported: plan.unsupported)
        studioCheck("REQ-013 the change says what changed", change.previous == base && change.previousScenarioName == "Populated"
              && change.scenarioName == "Many projects 2" && change.records == ["projects": 2] && change.recordsBefore == ["projects": 3]
              && change.lines.contains("Records: projects 3 → 2"), change.lines.joined(separator: " | "))
    }

    func checkScenarioChangeSteps() {
        studioCheck("REQ-013 the change lists the overrides, steps, clock and locale", change.overrides == ["list-projects: after 1500 ms"]
              && change.steps == ["click #add", "type \" New task \" into input[name=title]"] && change.route == nil
              && change.other.contains("Locale: de-DE") && change.other.contains("Time zone: Europe/Berlin") && change.other.contains("Theme: dark")
              && change.other.contains { $0.hasPrefix("Clock: 2026-03-01") } && change.unsupported == ["A chart nothing serves"], change.lines.joined(separator: " | "))
    }

    func checkAddedRecords() {
        let added = StudioContextPlan(structured: contextObject(ContextFields(addData: #"{"projects":[{"id":7,"name":"Orion","status":"active"}]}"#)))
        let addedScenario = StudioContextValidator.scenario(added, from: base, spec: spec, request: "Add a project", taken: taken)
        studioCheck("REQ-013 added records join the current ones", addedScenario.data?["projects"]?.count == 4
              && addedScenario.data?["projects"]?.last?["name"]?.stringValue == "Orion" && addedScenario.name == "Add a project")
        let nothing = StudioContextValidator.scenario(StudioContextPlan(structured: contextObject()), from: base, spec: spec, request: "Leave it", taken: taken)
        studioCheck("REQ-013 a plan that changes nothing makes no change", !StudioContextValidator.change(from: base, to: nothing, spec: spec, unsupported: []).changesAnything)
    }

    func checkKeptOverrides() {
        // BUG-087: the current scenario's overrides stay in the derived one; the assistant never has to copy a long body.
        chain = base
        chain.overrides = [StudioOverride(ruleId: "list-projects", status: 200, body: .array([.object(["id": .number(1)])])),
                           StudioOverride(method: "GET", path: "/api/me", status: 200, body: .object(["name": .string("Ann")]))]
        let slow = StudioContextPlan(structured: contextObject(ContextFields(overrides: [overrideObject(OverrideFields(ruleId: "list-projects", delayMs: 900))])))
        afterSlow = StudioContextValidator.scenario(slow, from: chain, spec: spec, request: "Slow list", taken: taken)
        studioCheck("BUG-087 an override the plan does not name stays, one it names is replaced whole",
              afterSlow.overrides.count == 2 && afterSlow.overrides.first?.path == "/api/me"
              && afterSlow.overrides.last == StudioOverride(ruleId: "list-projects", delayMs: 900), "\(afterSlow.overrides)")
        let unrelated = StudioContextPlan(structured: contextObject(ContextFields(addData: #"{"projects":[{"id":7,"name":"Orion","status":"active"}]}"#)))
        let afterUnrelated = StudioContextValidator.scenario(unrelated, from: chain, spec: spec, request: "Add a project", taken: taken)
        studioCheck("BUG-087 a plan with no overrides keeps every current one", afterUnrelated.overrides == chain.overrides)
        let sameRule = StudioContextPlan(structured: contextObject(ContextFields(overrides: [overrideObject(OverrideFields(ruleId: "me", status: 200, body: #"{"name":"Bob"}"#))])))
        studioCheck("BUG-087 a method and path override and a rule id override of one rule are one override",
              StudioContextValidator.scenario(sameRule, from: chain, spec: spec, request: "Bob", taken: taken).overrides.count == 2)
    }

    func checkDroppedOverrides() {
        var dropPlan = StudioContextPlan(structured: contextObject())
        dropPlan.dropOverrides = ["list-projects", "me"]
        let withoutOverrides = StudioContextValidator.scenario(dropPlan, from: chain, spec: spec, request: "Back to normal", taken: taken)
        studioCheck("BUG-087 an override named in dropOverrides is removed, by rule id or by method and path", withoutOverrides.overrides.isEmpty,
              "\(withoutOverrides.overrides)")
        let droppedChange = StudioContextValidator.change(from: chain, to: afterSlow, spec: spec, unsupported: [])
        studioCheck("BUG-087 the change lists what was added or replaced, not what stayed", droppedChange.overrides == ["list-projects: after 900 ms"]
              && droppedChange.other.isEmpty, "\(String(describing: droppedChange.overrides)) \(droppedChange.other)")
        studioCheck("BUG-087 the change says which overrides were removed", StudioContextValidator.change(from: chain, to: withoutOverrides, spec: spec, unsupported: [])
              .other == ["Override removed: list-projects", "Override removed: me"])
        let parsedDrop = StudioContextPlan(structured: contextObject().merging(["dropOverrides": ["list-projects", ""]]) { $1 })
        studioCheck("BUG-087 dropOverrides is read, and is optional", parsedDrop.dropOverrides == ["list-projects"]
              && StudioContextPlan(structured: contextObject()).dropOverrides.isEmpty && parsedDrop.parseProblems.isEmpty)
        studioCheck("REQ-013 a new scenario never takes a built-in id", StudioContextValidator.uniqueName("builtin-populated", taken: []).id.hasPrefix("scenario-")
              && StudioContextValidator.uniqueName("", taken: []).name == "Scenario")
    }

    func checkUnservedRecords() {
        var unserved: StudioEnvironmentSpec = spec
        unserved.entities.append(StudioEntity(name: "notes", fields: []))
        let notes = StudioContextValidator.notes(StudioContextPlan(structured: contextObject(ContextFields(data: #"{"notes":[{"id":1}]}"#))), spec: unserved)
        studioCheck("REQ-013 records no rule serves are reported as not shown", notes.count == 1 && notes[0].contains("no simulation rule serves"), notes.joined())
    }

    func prepareChainData() {
        // BUG-084: data a rule answers with a fixed body. The page's chain comes from a rule registered late, after many others.
        let chainBody: StudioJSON = .object([
            "underlying": .string("SPX"), "strikes": .array([5890, 5895, 5900, 5905, 5910].map { .number($0) }),
            "contracts": .array([5890, 5895, 5900].map { .object(["strike": .number($0), "type": .string("call"), "bid": .number(1), "apiKey": .string("k-123")]) })])
        chainSpec = spec
        chainSpec.rules += (1...65).map { StudioRule(id: "filler-\($0)", method: "GET", path: "/api/filler/\($0)", operation: .respond,
                                                     response: StudioFixedResponse(status: 200, body: .object([:]))) }
        chainSpec.rules.append(StudioRule(id: "fetch-chain", method: "GET", path: "/api/chain", operation: .respond,
                                          response: StudioFixedResponse(status: 200, body: chainBody)))
        chainBlock = StudioPrompts.contextBlock(spec: chainSpec, scenario: base, redactor: StudioRedactor(), reached: ["fetch-chain", "list-projects", "gone"])
        let chainLines = chainBlock.components(separatedBy: "\n")
        let firstRule = chainLines.firstIndex { $0.hasPrefix("- ") && $0.contains(": GET /api/") }
        studioCheck("BUG-084 the rules that answered the page come first, also beyond the listed limit",
              firstRule.map { chainLines[$0].hasPrefix("- fetch-chain: GET /api/chain → respond (answered the page)") } == true
              && firstRule.map { chainLines[$0 + 2].hasPrefix("- list-projects:") } == true && !chainBlock.contains("- gone"), chainBlock)
    }

    func checkLongAnswers() {
        studioCheck("BUG-084 a fixed answer that answered the page is shown in full, with its secrets redacted",
              chainBlock.contains("Current answer 200, in full: {") && chainBlock.contains("5910") && chainBlock.contains(#""strike":5900"#)
              && !chainBlock.contains(StudioJSON.shortenedNote) && chainBlock.contains("SPX") && !chainBlock.contains("k-123")
              && !chainBlock.contains("filler-1: GET /api/filler/1 → respond (answered"), chainBlock)
        let crowded = StudioPrompts.contextBlock(spec: chainSpec, scenario: base, redactor: StudioRedactor(),
                                                 reached: (1...40).map { "filler-\($0)" } + ["fetch-chain"])
        studioCheck("BUG-084 many small answers before it do not crowd out the page's data", crowded.contains("SPX") && crowded.contains("5910"))
        // Only an answer longer than the limit is shortened, and its line says where the whole answer is.
        var hugeSpec: StudioEnvironmentSpec = chainSpec
        hugeSpec.rules.append(StudioRule(id: "fetch-huge", method: "GET", path: "/api/huge", operation: .respond,
                                         response: StudioFixedResponse(status: 200, body: .object(["rows": .array((1...2_000).map { .object(["n": .number(Double($0))]) })]))))
        let huge = StudioPrompts.contextBlock(spec: hugeSpec, scenario: base, redactor: StudioRedactor(), reached: ["fetch-huge"])
        studioCheck("BUG-084 a very long answer is shortened and says where the whole one is",
              huge.contains("Current answer 200, lists shortened; the whole answer is in .markview/studio/environment.json (rules, id fetch-huge)")
              && huge.contains("… 1997 more like these") && huge.count < 20_000, String(huge.prefix(1_500)))
    }

    func checkScenarioAnswerShown() {
        var chainScenario: StudioScenario = base
        chainScenario.overrides = [StudioOverride(ruleId: "fetch-chain", status: 200, body: .object(["underlying": .string("NDX")]))]
        studioCheck("BUG-084 the shown answer is the scenario's current one",
              StudioPrompts.contextBlock(spec: chainSpec, scenario: chainScenario, redactor: StudioRedactor(), reached: ["fetch-chain"]).contains("NDX"))
        let system084 = StudioPrompts.editSystem.replacingOccurrences(of: #"\s+"#, with: " ", options: .regularExpression)
        studioCheck("BUG-084 the prompt says how fixed-answer data is filled", system084.contains("Data that a rule answers with a fixed body")
              && system084.contains("`status` 200 and the whole new `body`, in the same shape") && system084.contains("not a fake"))
    }
}
