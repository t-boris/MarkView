import XCTest
@testable import MarkView

/// DEC-015: the envelope a transport wraps simulated answers in.
extension UIStudioLifetimeHostTests {
    @MainActor func testEnvelopes() throws {
        let checks = EnvelopeChecks()
        checks.listWithoutEnvelope()
        checks.envelopedLists()
        checks.recordsInTheBody()
        checks.writesShowInLists()
        checks.verbatimAnswers()
        checks.prefixes()
        checks.pathParameters()
        checks.olderAndDamagedFiles()
        checks.assistantAnswer()
        checks.templatedEnvelope()
        checks.envelopeRegistration()
        checks.emptyEnvelopeList()
    }
}

@MainActor
private final class EnvelopeChecks: StudioFailureChecking {
    let ipc = "http://electron.ipc/ppd/invoke/"
    let app = "http://localhost:5173"
    var counter = 0
    var spec = StudioEnvironmentSpec()
    lazy var ipcEnvelope: StudioEnvelope = makeIPCEnvelope()
    lazy var enveloped: StudioEnvironmentSpec = makeEnvelopedSpec()
    lazy var sim: StudioSimulator = simulator(enveloped)
    lazy var registry: StudioSimulator = simulator(StudioEnvironmentSpec())

    init() {
        spec.entities = [
            StudioEntity(name: "products", fields: [StudioField(name: "name", type: "string", required: true)]),
            StudioEntity(name: "agentQuestions", idField: "accountId", fields: [StudioField(name: "text", type: "string")]),
        ]
        spec.seed = [
            "products": [product(1, "Atlas"), product(2, "Beacon")],
            "agentQuestions": [.object(["accountId": .string("a1"), "text": .string("Solve the CAPTCHA")]),
                               .object(["accountId": .string("a2"), "text": .string("Confirm the email")])],
        ]
        spec.rules = [
            StudioRule(id: "products-list", method: "POST", path: ipc + "products.list", operation: .list, entity: "products", envelope: "result"),
            StudioRule(id: "products-get", method: "POST", path: ipc + "products.get", operation: .get, entity: "products", idParam: "id"),
            StudioRule(id: "products-create", method: "POST", path: ipc + "products.create", operation: .create, entity: "products"),
            StudioRule(id: "questions-list", method: "POST", path: ipc + "agent.questions", operation: .list, entity: "agentQuestions"),
            StudioRule(id: "agent-answer", method: "POST", path: ipc + "agent.answer", operation: .delete, entity: "agentQuestions", idParam: "accountId"),
            StudioRule(id: "engines", method: "POST", path: ipc + "engines.list", operation: .respond,
                       response: StudioFixedResponse(status: 200, body: .object(["ok": .bool(true), "result": .array([.string("claude")])]))),
            StudioRule(id: "web-list", method: "GET", path: "/api/items", operation: .list, entity: "products"),
            StudioRule(id: "plain-list", method: "GET", path: "/other/items", operation: .list, entity: "products"),
        ]
    }

    private func makeIPCEnvelope() -> StudioEnvelope {
        let ipcEnvelope = StudioEnvelope(prefix: ipc, resultKey: "result", successFields: ["ok": .bool(true)],
                                         failure: .object(["ok": .bool(false), "error": .object(["code": .string("E{{status}}"), "message": .string("{{message}}")])]))
        return ipcEnvelope
    }

    private func makeEnvelopedSpec() -> StudioEnvironmentSpec {
        var enveloped = spec
        enveloped.envelopes = [ipcEnvelope,
                               StudioEnvelope(prefix: "/api/", resultKey: "data", successFields: ["success": .bool(true)])]
        return enveloped
    }

    private func call(_ method: String, _ url: String, body: String? = nil) -> StudioHTTPRequest {
        counter += 1
        return StudioHTTPRequest(method: method, url: URL(string: url)!, headers: [:], body: body, requestId: "envelope-\(counter)")
    }
    private func answer(_ outcome: StudioSimOutcome) -> (status: Int, body: StudioJSON?) {
        guard case .respond(let response, _) = outcome else { return (-1, nil) }
        return (response.status, response.body.flatMap { StudioJSON(text: $0) })
    }
    private func product(_ id: Int, _ name: String) -> StudioJSON { .object(["id": .number(Double(id)), "name": .string(name)]) }

    private func simulator(_ spec: StudioEnvironmentSpec, overrides: [StudioOverride] = []) -> StudioSimulator {
        var scenario = StudioScenario(id: "populated", name: "Populated", kind: .populated)
        scenario.overrides = overrides
        return StudioSimulator(spec: spec, scenario: scenario, appOrigin: app)
    }

    func listWithoutEnvelope() {
        // The case of a real project: a list rule that says `envelope: "result"` answered {result: [...]} without `ok`.
        var plain = simulator(spec)
        let before = answer(plain.handle(call("POST", ipc + "products.list", body: "null")))
        check("DEC-015 without an envelope the list is wrapped only in its own key, with no ok", before.body?["ok"] == nil && before.body?["result"]?.arrayValue?.count == 2)
    }

    func envelopedLists() {
        let list = answer(sim.handle(call("POST", ipc + "products.list", body: "null")))
        check("DEC-015 a list whose rule already holds it under the result key gains the fields, not a second wrapper",
              list.status == 200 && list.body?["ok"] == .bool(true) && list.body?["result"]?.arrayValue?.count == 2, "\(list)")
        let questions = answer(sim.handle(call("POST", ipc + "agent.questions")))
        check("DEC-015 a list with no key of its own goes under the result key", questions.body?["ok"] == .bool(true) && questions.body?["result"]?.arrayValue?.count == 2, "\(questions)")
    }

    func recordsInTheBody() {
        // An IPC call names its record in the body.
        let get = answer(sim.handle(call("POST", ipc + "products.get", body: #"{"id": 2}"#)))
        check("DEC-015 a get names its record in the body", get.body?["ok"] == .bool(true) && get.body?["result"]?["name"] == .string("Beacon"), "\(get)")
        let missing = answer(sim.handle(call("POST", ipc + "products.get", body: #"{"id": 9}"#)))
        check("DEC-015 a failure uses the failure template with the status and the message",
              missing.status == 404 && missing.body?["ok"] == .bool(false) && missing.body?["error"]?["code"] == .string("E404")
                && missing.body?["error"]?["message"]?.stringValue?.contains("was not found") == true, "\(missing)")
        let created = answer(sim.handle(call("POST", ipc + "products.create", body: #"{"name": "Comet"}"#)))
        check("DEC-015 a create is wrapped", created.status == 201 && created.body?["ok"] == .bool(true) && created.body?["result"]?["name"] == .string("Comet"), "\(created)")
    }

    func writesShowInLists() {
        // A write that resolves what another request lists: the answer removes the question and the list shows it.
        let dismissed = answer(sim.handle(call("POST", ipc + "agent.answer", body: #"{"accountId": "a1", "answer": "done"}"#)))
        check("DEC-015 a delete has no body, so it answers ok with a null result and status 200",
              dismissed.status == 200 && dismissed.body?["ok"] == .bool(true) && dismissed.body?["result"]?.isNull == true, "\(dismissed)")
        let after = answer(sim.handle(call("POST", ipc + "agent.questions")))
        check("DEC-015 the answered question is gone from the list and the other stays",
              after.body?["result"]?.arrayValue?.count == 1 && after.body?["result"]?.arrayValue?.first?["accountId"] == .string("a2"), "\(after)")
        let again = answer(sim.handle(call("POST", ipc + "agent.answer", body: #"{"accountId": "a1", "answer": "done"}"#)))
        check("DEC-015 answering a question that is gone fails in the application's shape", again.body?["ok"] == .bool(false), "\(again)")
    }

    func verbatimAnswers() {
        // What is written as the application sees it stays as it is.
        let engines = answer(sim.handle(call("POST", ipc + "engines.list")))
        check("DEC-015 a fixed answer is never wrapped again", engines.body?["ok"] == .bool(true) && engines.body?["result"] == .array([.string("claude")]), "\(engines)")
        var overridden = simulator(enveloped, overrides: [StudioOverride(ruleId: "products-list", status: 500, body: .object(["boom": .bool(true)]))])
        let boom = answer(overridden.handle(call("POST", ipc + "products.list")))
        check("DEC-015 an override's body is verbatim", boom.status == 500 && boom.body == .object(["boom": .bool(true)]), "\(boom)")
        var emptied = simulator(enveloped, overrides: [StudioOverride(ruleId: "products-list", empty: true)])
        let none = answer(emptied.handle(call("POST", ipc + "products.list")))
        check("DEC-015 an empty list is wrapped too", none.body?["ok"] == .bool(true) && none.body?["result"] == .array([]), "\(none)")
    }

    func prefixes() {
        // Two services, the longest prefix, and a rule no envelope covers.
        let web = answer(sim.handle(call("GET", app + "/api/items")))
        check("DEC-015 another prefix has its own envelope", web.body?["success"] == .bool(true) && web.body?["data"]?.arrayValue?.count == 3, "\(web)")
        let other = answer(sim.handle(call("GET", app + "/other/items")))
        check("DEC-015 a rule outside every prefix answers plain", other.body?.arrayValue?.count == 3, "\(other)")
        var nested = enveloped
        nested.envelopes = (nested.envelopes ?? []) + [StudioEnvelope(prefix: ipc + "agent.", resultKey: "payload")]
        check("DEC-015 the longest matching prefix wins", nested.envelope(forPath: ipc + "agent.answer")?.resultKey == "payload"
              && nested.envelope(forPath: ipc + "products.list")?.resultKey == "result")
    }

    func pathParameters() {
        // The path wins over the body, and a rule that names no parameter never reads the body.
        var routed = enveloped
        routed.envelopes = nil
        routed.rules = [StudioRule(id: "rename", method: "PATCH", path: "/api/projects/:id", operation: .update, entity: "products"),
                        StudioRule(id: "loose", method: "POST", path: "/api/loose", operation: .get, entity: "products")]
        var routedSim = simulator(routed)
        let renamed = answer(routedSim.handle(call("PATCH", app + "/api/projects/1", body: #"{"id": 2, "name": "Renamed"}"#)))
        check("DEC-015 a path parameter wins over the same name in the body", renamed.body?["name"] == .string("Renamed"), "\(renamed)")
        let loose = answer(routedSim.handle(call("POST", app + "/api/loose", body: #"{"id": 2}"#)))
        check("DEC-015 a rule with no idParam does not read the body", loose.status == 404, "\(loose)")
    }

    private func file(_ edit: (inout [String: Any]) -> Void) -> Data {
        var object = ((try? JSONSerialization.jsonObject(with: JSONEncoder().encode(StudioEnvironmentSpec()))) as? [String: Any]) ?? [:]
        edit(&object)
        return (try? JSONSerialization.data(withJSONObject: object)) ?? Data()
    }

    func olderAndDamagedFiles() {
        let oldFile = file { $0.removeValue(forKey: "envelopes") }
        let decoded = try? JSONDecoder().decode(StudioEnvironmentSpec.self, from: oldFile)
        check("DEC-015 an environment without envelopes decodes as not looked at yet", decoded != nil && decoded?.envelopes == nil)
        let round = (try? JSONDecoder().decode(StudioEnvironmentSpec.self, from: JSONEncoder().encode(enveloped)))?.envelopes
        check("DEC-015 envelopes survive a round trip", round == enveloped.envelopes)
        let damaged = file { $0["envelopes"] = [["prefix": 5], ["prefix": "/api/", "resultKey": "data"]] }
        let lenient = try? JSONDecoder().decode(StudioEnvironmentSpec.self, from: damaged)
        check("DEC-015 a damaged envelope is not usable and the others still read", lenient?.envelopes?.count == 2 && lenient?.envelopes?.first?.isUsable == false
              && lenient?.envelope(forPath: "/api/x")?.resultKey == "data")
    }

    func assistantAnswer() {
        // The assistant's side: the answer is parsed, the validator refuses a template in `envelope`, and an envelope-only answer registers.
        let structured: [String: Any] = [
            "unsupported": false, "reason": "", "assumptions": [],
            "entities": [["name": "agentQuestions", "idField": "accountId", "fields": [["name": "text", "type": "string", "required": false, "enumValues": [], "references": ""]]]],
            "records": [],
            "rules": [["id": "agent-answer", "method": "POST", "path": ipc + "agent.answer", "operation": "delete", "entity": "agentQuestions", "envelope": "",
                       "idParam": "accountId", "filters": [], "include": [], "responseStatus": 0, "responseBody": "", "evidence": [["kind": "contract", "detail": "api.ts"]]]],
            "envelopes": [["prefix": ipc, "resultKey": "result", "successFields": #"{"ok": true}"#,
                           "failure": #"{"ok": false, "error": {"code": "{{status}}", "message": "{{message}}"}}"#]],
        ]
        let parsed = StudioPrompts.proposal(from: structured)
        check("DEC-015 the assistant's answer carries the envelope and the id parameter",
              parsed?.envelopes?.first?.prefix == ipc && parsed?.envelopes?.first?.resultKey == "result"
                && parsed?.envelopes?.first?.successFields == ["ok": .bool(true)]
                && parsed?.envelopes?.first?.failure?["error"]?["code"] == .string("{{status}}") && parsed?.rules.first?.idParam == "accountId", "\(String(describing: parsed?.envelopes))")
        let properties = StudioPrompts.preparationSchema["properties"] as? [String: Any]
        let ruleProperties = (((properties?["rules"] as? [String: Any])?["items"] as? [String: Any])?["properties"] as? [String: Any]) ?? [:]
        check("DEC-015 the schema offers envelopes and idParam", properties?["envelopes"] != nil && ruleProperties["idParam"] != nil)
        check("DEC-015 the prompt says what envelope means and where the transport's wrapper goes",
              StudioPrompts.preparationSystem.contains("`envelopes`") && StudioPrompts.preparationSystem.contains("never a template")
                && StudioPrompts.preparationSystem.contains("`idParam`") && StudioPrompts.preparationSystem.contains("Never answer such a list with a fixed"))
    }

    func templatedEnvelope() {
        var templated = StudioProposal()
        templated.entities = [StudioEntity(name: "things", fields: [])]
        var listRule = StudioRule(id: "things", method: "POST", path: ipc + "things.list", operation: .list, entity: "things")
        listRule.envelope = #"{"ok":true,"result":{{data}}}"#
        templated.rules = [listRule]
        let refused = registry.register(templated)
        check("DEC-015 a template in `envelope` is refused with the way out", refused.contains { $0.contains("`envelopes`") }, "\(refused)")
        listRule.envelope = "result"
        templated.rules = [listRule]
        check("DEC-015 a plain key is accepted", registry.register(templated).isEmpty)
        var bodyID = StudioProposal()
        bodyID.rules = [StudioRule(id: "thing-get", method: "POST", path: ipc + "things.get", operation: .get, entity: "things", idParam: "thingId"),
                        StudioRule(id: "thing-drop", method: "POST", path: ipc + "things.drop", operation: .delete, entity: "things")]
        let noID = registry.register(bodyID)
        check("DEC-015 a get needs an id in the path or an idParam, and only the one without is refused",
              noID.count == 1 && noID[0].contains("thing-drop"), "\(noID)")
    }

    func envelopeRegistration() {
        var onlyEnvelope = StudioProposal()
        onlyEnvelope.envelopes = [ipcEnvelope]
        check("DEC-015 an answer that is only an envelope registers", registry.register(onlyEnvelope).isEmpty && registry.spec.envelopes == [ipcEnvelope])
        var replacement = StudioProposal()
        replacement.envelopes = [StudioEnvelope(prefix: ipc, resultKey: "data"), StudioEnvelope(prefix: "/api/", resultKey: "data")]
        _ = registry.register(replacement)
        check("DEC-015 an envelope with the same prefix is replaced, another added",
              registry.spec.envelopes?.count == 2 && registry.spec.envelope(forPath: ipc + "x")?.resultKey == "data")
        var nothing = StudioProposal()
        nothing.envelopes = []
        var looked = simulator(StudioEnvironmentSpec())
        check("DEC-015 \"none\" is an answer: an empty list is kept, so the review is not repeated",
              looked.register(nothing).isEmpty && looked.spec.envelopes == [])
        var badKey = StudioProposal()
        badKey.envelopes = [StudioEnvelope(prefix: "/api/", resultKey: #"{"a":1}"#)]
        check("DEC-015 a result key that is not a plain name is refused", !looked.register(badKey).isEmpty)
    }

    func emptyEnvelopeList() {
        var empty = StudioEnvironmentSpec()
        empty.envelopes = []
        check("DEC-015 an empty list means none and is kept", (try? JSONDecoder().decode(StudioEnvironmentSpec.self, from: JSONEncoder().encode(empty)))?.envelopes == [])
    }
}
