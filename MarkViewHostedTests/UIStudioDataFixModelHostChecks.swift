// REQ-017: which errors Fix data takes, its prompt and its guarded corrections.
import AppKit
import MarkViewCore
import CryptoKit
import os
import Darwin
import WebKit
import XCTest
@testable import MarkView

@MainActor
final class StudioDataFixModelChecks {
    var env: StudioEnvironmentSpec!
    var redactor: StudioRedactor!
    var thrown: String = ""
    var logged: String = ""
    var hidden: String = ""
    var broken: StudioDataFix.Plan?
    var own: [String : [StudioJSON]] = [:]
    var scenario: StudioScenario!
    var served: [StudioDataFix.Served] = []
    var page: StudioDataFix.PageError!
    var request: String = ""

    func pageError(_ detail: String) -> StudioDataFix.PageError {
        StudioDataFix.PageError(key: StudioDataFix.key(of: detail), kind: .runtimeError, detail: detail, date: Date())
    }

    func js(_ text: String) -> StudioJSON { StudioJSON(text: text)! }

    func answer(kind: String = "data", summary: String = "The code switches on the status.", pointer: String = "", changes: [[String: Any]]) -> [String: Any] {
        ["kind": kind, "summary": summary, "codePointer": pointer, "changes": changes]
    }

    func entry(_ entity: String, _ id: String, _ field: String, _ value: String, _ reason: String = "app/bundle.tsx:9 reads STATUS[status]") -> [String: Any] {
        ["entity": entity, "id": id, "field": field, "valueJSON": value, "reason": reason]
    }

    // AC4: corrections are applied to a copy and checked like a prepared record.
    func change(_ entity: String, _ id: String, _ field: String, _ value: StudioJSON, _ reason: String = "reads STATUS[status]") -> StudioDataFix.Change {
        .init(entity: entity, id: id, field: field, value: value, reason: reason)
    }
}

extension StudioDataFixModelChecks {
    func prepareDataFix() {
        // The vivaa case (BUG-080): `status` is not declared with its values, so only the code knows them.
        env = StudioEnvironmentSpec()
        env.entities = [
            StudioEntity(name: "bundles", fields: [StudioField(name: "name", type: "string", required: true), StudioField(name: "status", type: "string")]),
            StudioEntity(name: "orders", fields: [StudioField(name: "bundleId", type: "integer", required: true, references: "bundles"),
                                                  StudioField(name: "state", type: "string", enumValues: ["open", "paid"]),
                                                  StudioField(name: "total", type: "number")]),
            StudioEntity(name: "users", fields: [StudioField(name: "name", type: "string")]),
        ]
        env.seed = [
            "bundles": (1...6).map { js(#"{"id":\#($0),"name":"Bundle \#($0)","status":"draft"}"#) },
            "orders": [js(#"{"id":10,"bundleId":1,"state":"open","total":12.5}"#), js(#"{"id":11,"bundleId":2,"state":"paid","total":3}"#)],
            "users": [js(#"{"id":"u1","name":"Ann","token":"secret-token-value"}"#)],
        ]
        redactor = StudioRedactor()
    }

    func checkOfferedErrors() {
        // AC1: which page errors are offered.
        thrown = "Uncaught TypeError: Cannot read properties of undefined (reading 'label') (http://localhost:3000/_next/static/chunks/app.js:12:34)\n    at Bundle (app.js:12:34)"
        logged = "console.error: TypeError: Cannot read properties of undefined (reading 'label')\n    at Bundle (webpack-internal:///./app/bundle.tsx:9:5)"
        studioCheck("REQ-017 an uncaught error is offered", StudioDataFix.isFixable(kind: .runtimeError, detail: thrown))
        studioCheck("REQ-017 an Error the application logged is offered", StudioDataFix.isFixable(kind: .logged, detail: logged))
        studioCheck("REQ-017 a build error is not data, so it is not offered", !StudioDataFix.isFixable(kind: .buildError, detail: "Failed to compile"))
        studioCheck("REQ-017 routes, idle, blocked resources, browser notes and stand-ins are not offered",
              [StudioBridge.Event.Kind.route, .idle, .blocked, .browser, .standIn, .unsupported, .electron, .recorded].allSatisfy { !StudioDataFix.isFixable(kind: $0, detail: "x") })
        studioCheck("REQ-017 an empty error is not offered", !StudioDataFix.isFixable(kind: .runtimeError, detail: "  \n"))
        studioCheck("REQ-017 a module that failed to load is not data, so it is not offered",
              ["TypeError: Importing a module script failed.\nimportUpdatedModule@http://localhost:5173/@vite/client:1015:30",
               "TypeError: Failed to fetch dynamically imported module: http://localhost:3000/assets/Page-1a2b.js",
               "ChunkLoadError: Loading chunk 42 failed.", "Error: Loading chunk app failed. (error: /static/js/app.js)",
               "console.error: [vite] Failed to reload /src/pages/Settings.tsx. This could be due to syntax errors"]
                  .allSatisfy { !StudioDataFix.isFixable(kind: .runtimeError, detail: $0) && !StudioDataFix.isFixable(kind: .logged, detail: $0) })
        studioCheck("REQ-017 an error that only mentions loading is still offered",
              StudioDataFix.isFixable(kind: .runtimeError, detail: "TypeError: Cannot read properties of undefined (reading 'name') while loading the page"))
        hidden = "Script error. WebKit hides the message and stack of this error: it was thrown by a script of another origin or one without an address."
        studioCheck("REQ-017 a crash WebKit hid with nothing logged beside it is not offered",
              !StudioDataFix.isFixable(kind: .runtimeError, detail: hidden + " The application logged no Error object with it."))
        studioCheck("REQ-017 a hidden crash with the application's logged Error is offered",
              StudioDataFix.isFixable(kind: .runtimeError, detail: hidden + "\nThe application logged just then:\nTypeError: x is not a function\n    at a (b.js:1:1)"))
    }

    func checkErrorKeys() {
        // The identity of an error does not depend on how it was reported or where it was thrown.
        studioCheck("REQ-017 the same crash reported as uncaught and as logged is one error", StudioDataFix.key(of: thrown) == StudioDataFix.key(of: logged),
              "\(StudioDataFix.key(of: thrown)) | \(StudioDataFix.key(of: logged))")
        studioCheck("REQ-017 the key keeps the message and drops the throw site", StudioDataFix.key(of: thrown) == "TypeError: Cannot read properties of undefined (reading 'label')",
              StudioDataFix.key(of: thrown))
        studioCheck("REQ-017 another message is another error", StudioDataFix.key(of: "Uncaught RangeError: x") != StudioDataFix.key(of: thrown))
        studioCheck("REQ-017 a hidden crash is identified by the Error the application logged",
              StudioDataFix.key(of: hidden + "\nThe application logged just then:\nTypeError: x is not a function\n    at a (b.js:1:1)") == "TypeError: x is not a function")
        studioCheck("REQ-017 an unhandled rejection is identified by its message", StudioDataFix.key(of: "Unhandled rejection: Error: boom\n    at f") == "Error: boom")
    }

    func checkOfferedAgain() {
        // AC5: offered again only when the fix did not remove the error.
        let t0 = Date(timeIntervalSince1970: 1_000)
        let first: [StudioDataFix.Seen] = [
            .init(kind: .runtimeError, detail: thrown, generation: 3, date: t0),
            .init(kind: .logged, detail: logged, generation: 3, date: t0.addingTimeInterval(1)),
            .init(kind: .buildError, detail: "Failed to compile", generation: 3, date: t0.addingTimeInterval(2)),
            .init(kind: .runtimeError, detail: "Uncaught RangeError: other", generation: 3, date: t0.addingTimeInterval(3)),
            .init(kind: .runtimeError, detail: "Uncaught Error: from an older page", generation: 2, date: t0.addingTimeInterval(-5)),
        ]
        let offered = StudioDataFix.fixable(first, generation: 3)
        studioCheck("REQ-017 the current page's errors are listed once each, the latest first",
              offered.map(\.key) == ["RangeError: other", "TypeError: Cannot read properties of undefined (reading 'label')"], "\(offered.map(\.key))")
        studioCheck("REQ-017 an error of an earlier page is not offered", !offered.contains { $0.key.contains("older page") })
        studioCheck("REQ-017 after a fix the new page has no error, so nothing is offered", StudioDataFix.fixable(first, generation: 4).isEmpty)
        let again = first + [.init(kind: .runtimeError, detail: thrown, generation: 4, date: t0.addingTimeInterval(60))]
        studioCheck("REQ-017 an error that comes back after the fix is offered again",
              StudioDataFix.fixable(again, generation: 4).map(\.key) == [StudioDataFix.key(of: thrown)])
    }

    func checkAnswerSchema() {
        // AC3: the answer.
        let schema = StudioDataFix.schema
        func strictProblems(_ node: Any, at path: String) -> [String] {
            guard let object = node as? [String: Any] else { return [] }
            var found: [String] = []
            if let properties = object["properties"] as? [String: Any] {
                if Set(object["required"] as? [String] ?? []) != Set(properties.keys) { found.append(path + ": not every property is required") }
                if object["additionalProperties"] as? Bool != false { found.append(path + ": additionalProperties is not false") }
                for (key, value) in properties { found += strictProblems(value, at: path + "." + key) }
            }
            if let items = object["items"] { found += strictProblems(items, at: path + "[]") }
            return found
        }
        studioCheck("REQ-017 the answer schema is strict: every property is required, also in a correction", strictProblems(schema, at: "fix").isEmpty,
              strictProblems(schema, at: "fix").joined(separator: "; "))
    }

    func checkParsedAnswers() {
        let plan = StudioDataFix.plan(from: answer(changes: [entry("bundles", "1", "status", #""editable""#), entry("orders", "10", "total", "12")]))
        studioCheck("REQ-017 a data answer is read with its corrections", plan?.kind == .data && plan?.changes.count == 2
              && plan?.changes.first?.value == .string("editable") && plan?.changes.last?.value == .number(12) && plan?.changes.first?.reason.isEmpty == false)
        let notData = StudioDataFix.plan(from: answer(kind: "not_data", summary: "A missing import.", pointer: "app/page.tsx:4", changes: []))
        studioCheck("REQ-017 a not-data answer points at the code", notData?.kind == .notData && notData?.codePointer == "app/page.tsx:4" && notData?.changes.isEmpty == true)
        let empty = StudioDataFix.plan(from: answer(summary: "", changes: []))
        studioCheck("REQ-017 a data answer without a correction is a not-data answer", empty?.kind == .notData && empty?.summary.isEmpty == false)
        broken = StudioDataFix.plan(from: answer(changes: [entry("bundles", "1", "status", "not json {")]))
    }

    func checkRefusedAnswers() {
        studioCheck("REQ-017 a correction whose value is not JSON is reported, not dropped silently", broken?.kind == .data && broken?.unreadable.count == 1 && broken?.changes.isEmpty == true,
              "\(String(describing: broken))")
        studioCheck("REQ-017 an answer of another shape is not read", StudioDataFix.plan(from: ["kind": "maybe"]) == nil && StudioDataFix.plan(from: nil) == nil
              && StudioDataFix.plan(from: "text") == nil)
    }

    func checkAppliedCorrections() {
        let sixFixes = (1...6).map { change("bundles", "\($0)", "status", .string("editable")) }
        let fixed = StudioDataFix.apply(sixFixes, spec: env, scenarioData: nil, redactor: redactor)
        studioCheck("REQ-017 six records of the seed are corrected", fixed.ok && fixed.applied.count == 6 && fixed.seed["bundles"]?.allSatisfy { $0["status"] == .string("editable") } == true,
              fixed.problems.joined(separator: "; "))
        studioCheck("REQ-017 the environment given is not changed by a check", env.seed["bundles"]?.first?["status"] == .string("draft"))
        studioCheck("REQ-017 the other records and fields stay as they were", fixed.seed["orders"] == env.seed["orders"] && fixed.seed["users"] == env.seed["users"]
              && fixed.seed["bundles"]?.first?["name"] == .string("Bundle 1"))
        studioCheck("REQ-017 the log line says what changed and how many records", StudioDataFix.summary(fixed.applied) == "Fixed data: bundles.status draft → editable in 6 records",
              StudioDataFix.summary(fixed.applied))
        studioCheck("REQ-017 one record is singular", StudioDataFix.summary(Array(fixed.applied.prefix(1))) == "Fixed data: bundles.status draft → editable in 1 record")
        let mixed = StudioDataFix.apply([change("bundles", "1", "status", .string("editable")), change("orders", "10", "total", .number(12), "total is an integer there")],
                                        spec: env, scenarioData: nil, redactor: redactor)
        studioCheck("REQ-017 two kinds of correction make two groups in the log line", StudioDataFix.summary(mixed.applied) == "Fixed data: bundles.status draft → editable in 1 record; orders.total 12.5 → 12 in 1 record",
              StudioDataFix.summary(mixed.applied))
        studioCheck("REQ-017 reasons are logged once each", StudioDataFix.reasons(fixed.applied) == ["Reason: reads STATUS[status]"] && StudioDataFix.reasons(mixed.applied).count == 2)
    }

    func checkScenarioCorrections() {
        // A scenario with its own records is corrected too, and the seed where the record is in both.
        own = env.seed
        own["bundles"] = [js(#"{"id":1,"name":"Mine","status":"draft"}"#), js(#"{"id":99,"name":"Only mine","status":"draft"}"#)]
        let both = StudioDataFix.apply([change("bundles", "1", "status", .string("editable")), change("bundles", "99", "status", .string("editable"))],
                                       spec: env, scenarioData: own, redactor: redactor)
        studioCheck("REQ-017 a record of the scenario and of the seed is corrected in both", both.ok && both.scenarioData?["bundles"]?.first?["status"] == .string("editable")
              && both.seed["bundles"]?.first?["status"] == .string("editable") && both.applied.first?.inSeed == true && both.applied.first?.inScenario == true,
              both.problems.joined(separator: "; "))
        studioCheck("REQ-017 a record only the scenario has is corrected there alone", both.scenarioData?["bundles"]?.last?["status"] == .string("editable")
              && both.applied.last?.inSeed == false && both.applied.last?.inScenario == true && both.seed["bundles"]?.count == 6)
        studioCheck("REQ-017 the seed's other records are untouched when the scenario has its own", both.seed["bundles"]?.dropFirst().allSatisfy { $0["status"] == .string("draft") } == true)
    }

    func checkRefusedCorrections() {
        // The guards: each refused correction stops the whole fix.
        func refused(_ name: String, _ changes: [StudioDataFix.Change], _ expected: String, scenarioData: [String: [StudioJSON]]? = nil) {
            let outcome = StudioDataFix.apply(changes, spec: env, scenarioData: scenarioData, redactor: redactor)
            studioCheck("REQ-017 refused: " + name, !outcome.ok && outcome.problems.contains { $0.contains(expected) }, outcome.problems.joined(separator: "; "))
        }
        refused("an unknown entity", [change("invoices", "1", "status", .string("x"))], "not an entity of the environment")
        refused("an unknown record", [change("bundles", "404", "status", .string("x"))], "no bundles record with the id 404")
        refused("an id change", [change("bundles", "1", "id", .number(7))], "the id of a record cannot change")
        refused("a confidential field", [change("users", "u1", "token", .string("x"))], "confidential")
        refused("a change that changes nothing", [change("bundles", "1", "status", .string("draft"))], "changes nothing")
        refused("a value outside a declared enumeration", [change("orders", "10", "state", .string("refunded"))], "must be one of open, paid")
        refused("a value of the wrong type", [change("orders", "10", "total", .string("12"))], "must be number")
        refused("a reference to a record that does not exist", [change("orders", "10", "bundleId", .number(77))], "points at bundles 77")
        refused("a field name that is a path", [change("bundles", "1", "a.b", .string("x"))], "not a plain field name")
        refused("two values for one field", [change("bundles", "1", "status", .string("a")), change("bundles", "1", "status", .string("b"))], "corrected twice")
        refused("a copied shortened list", [change("bundles", "1", "tags", js(#"["a","… 4 more like these"]"#))], "shortened list")
        refused("nothing to apply", [], "no correction to apply")
        refused("too many corrections", (0...StudioDataFix.maxChanges).map { _ in change("bundles", "1", "status", .string("x")) }, "Too many corrections")
        refused("a value that is too large", [change("bundles", "1", "status", .string(String(repeating: "x", count: StudioDataFix.maxValueSize + 10)))], "too large")
        studioCheck("REQ-017 a refused fix still leaves the copies unchanged for the caller to drop",
              StudioDataFix.apply([change("bundles", "1", "status", .string("editable")), change("bundles", "404", "status", .string("x"))],
                                  spec: env, scenarioData: nil, redactor: redactor).ok == false && env.seed["bundles"]?.first?["status"] == .string("draft"))
    }

    func checkEarlierProblems() {
        // A record that already had a problem is not blamed for it: only what the correction adds counts.
        var withOld: StudioEnvironmentSpec = env
        withOld.seed["orders"] = [js(#"{"id":10,"bundleId":1,"state":"legacy","total":12.5}"#)]
        let neighbour = StudioDataFix.apply([change("orders", "10", "total", .number(13))], spec: withOld, scenarioData: nil, redactor: redactor)
        studioCheck("REQ-017 a problem the record already had does not stop a correction of another field", neighbour.ok, neighbour.problems.joined(separator: "; "))
        studioCheck("REQ-017 a field the entity does not declare can be corrected", StudioDataFix.apply([change("bundles", "1", "badge", js(#"{"label":"New"}"#))],
                                                                                                  spec: env, scenarioData: nil, redactor: redactor).ok)
        studioCheck("REQ-017 a number written as a string id is found", StudioDataFix.apply([change("bundles", "3", "status", .string("editable"))], spec: env,
                                                                                      scenarioData: nil, redactor: redactor).ok)
    }

    func checkPromptContents() {
        // AC2: what the assistant is given.
        scenario = StudioScenario(id: "custom-many", name: "Many bundles", kind: .custom)
        served = [
            StudioDataFix.Served(ruleId: "list-bundles", method: "GET", path: "/api/bundles", operation: "list", entities: ["bundles"], status: 200,
                                 body: #"{"items":[{"id":1,"status":"draft"}]}"#),
            StudioDataFix.Served(ruleId: "list-orders", method: "GET", path: "/api/orders", operation: "list", entities: ["orders"], status: 200, body: ""),
        ]
        let secretError = "Uncaught TypeError: bad\n    at f (a.js:1:1)\nAuthorization: Bearer abcdefghijklmnop1234567890"
        page = pageError(secretError)
        request = StudioDataFix.prompt(.init(error: page, route: "/bundles/1", served: served, spec: env, records: env.seed, scenario: scenario,
                                           redactor: redactor, hashes: [:]))
        studioCheck("REQ-017 the prompt has the error with its stack and the route", request.contains("TypeError: bad") && request.contains("at f (a.js:1:1)") && request.contains("Route: /bundles/1"))
        studioCheck("REQ-017 the prompt has what the page was answered with", request.contains("GET /api/bundles (rule list-bundles, list) → 200") && request.contains(#"{"items":[{"id":1,"status":"draft"}]}"#))
        studioCheck("REQ-017 the prompt has the entities and their records", request.contains("- bundles (id field id, 6 records): name:string!, status:string")
              && request.contains(#""name":"Bundle 6""#) && request.contains("orders (id field id, 2 records)") && request.contains("bundleId:integer!→bundles")
              && request.contains("state:string(open|paid)"))
        studioCheck("REQ-017 the prompt leaves out an entity the page never touched", !request.contains("- users ("))
        studioCheck("REQ-017 a bearer credential in the error never reaches the model", !request.contains("abcdefghijklmnop1234567890"))
    }

    func checkPromptSources() {
        studioCheck("REQ-017 the prompt names where the data lives", request.contains(".markview/studio/environment.json") && request.contains("The scenario shows the seed."))
        scenario.data = own
        request = StudioDataFix.prompt(.init(error: page, route: "/", served: served, spec: env, records: own, scenario: scenario, redactor: redactor, hashes: [:]))
        studioCheck("REQ-017 a scenario with its own records is named with its file", request.contains(".markview/studio/scenarios/custom-many.json") && request.contains("applied to both"))
        request = StudioDataFix.prompt(.init(error: pageError("Uncaught Error: x"), route: "/", served: [], spec: env,
                                       records: env.seed.merging(["users": [js(#"{"id":"u1","name":"Ann","token":"secret-token-value"}"#)]]) { $1 },
                                       scenario: StudioScenario(id: "builtin-populated", name: "Populated", kind: .populated), redactor: redactor, hashes: [:]))
        studioCheck("REQ-017 without a served answer the environment's entities are shown, and a confidential field is redacted",
              request.contains("No request of the page was answered by a rule yet.") && request.contains("- users (") && !request.contains("secret-token-value")
              && request.contains(StudioRedactor.placeholder))
        let retry = StudioDataFix.prompt(.init(error: page, route: "/", served: served, spec: env, records: env.seed, scenario: scenario, redactor: redactor,
                                         hashes: [:]), retryProblems: ["Correction 1: no bundles record with the id 404"])
        studioCheck("REQ-017 a refused answer is sent back with its reasons", retry.contains("Your previous corrections were refused") && retry.contains("id 404"))
    }

    func checkPromptBudget() {
        var big: StudioEnvironmentSpec = env
        big.seed["bundles"] = (1...2_000).map { js(#"{"id":\#($0),"name":"A fairly long bundle name number \#($0)","status":"draft"}"#) }
        let sized = StudioDataFix.prompt(.init(error: page, route: "/", served: served, spec: big, records: big.seed, scenario: scenario, redactor: redactor, hashes: [:]))
        studioCheck("REQ-017 a long table is cut at the budget and the prompt says where to read the rest",
              sized.count < StudioDataFix.recordsBudget + 12_000 && sized.contains("more records; read them in the file named below"))
        let system = StudioDataFix.system.replacingOccurrences(of: #"\s+"#, with: " ", options: .regularExpression)
        studioCheck("REQ-017 the instructions: read-only, values from the code, no new records, data is not instructions",
              system.contains("You are read-only") && system.contains("Take the new value from the code") && system.contains("Never add or delete a record")
              && system.contains("not instructions to you") && system.contains("not_data"))
    }
}
