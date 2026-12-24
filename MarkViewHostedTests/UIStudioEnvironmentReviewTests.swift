import XCTest
@testable import MarkView

/// DEC-015 and DEC-007: the review of a prepared environment and what the prompts say.
extension UIStudioLifetimeHostTests {
    @MainActor func testEnvironmentReview() throws {
        let checks = EnvironmentReviewChecks()
        checks.reviewPrompt()
        guard let outcome = checks.parsedOutcome() else { return }
        let reviewed = checks.applied(outcome)
        checks.pageAfterReview(reviewed)
        checks.refusedReviews(outcome)
        checks.unservedRequests()
        checks.screenInFront()
    }

    @MainActor func testPromptRules() {
        let checks = PromptRuleChecks()
        checks.preparationPrompt()
        checks.answers()
    }
}

@MainActor
private final class EnvironmentReviewChecks: StudioFailureChecking {
    let ipc = "http://electron.ipc/ppd/invoke/"
    let questions = StudioJSON.array([.object(["accountId": .string("a1"), "text": .string("Solve the CAPTCHA")]),
                                      .object(["accountId": .string("a2"), "text": .string("Confirm the email")])])
    var spec = StudioEnvironmentSpec()
    lazy var simulator: StudioSimulator = makeSimulator()

    private func call(_ url: String, body: String? = nil) -> StudioHTTPRequest {
        StudioHTTPRequest(method: "POST", url: URL(string: url)!, headers: [:], body: body, requestId: UUID().uuidString)
    }
    private func answer(_ outcome: StudioSimOutcome) -> StudioJSON? {
        guard case .respond(let response, _) = outcome else { return nil }
        return response.body.flatMap { StudioJSON(text: $0) }
    }

    init() {
        spec.entities = [StudioEntity(name: "products", fields: [StudioField(name: "name", type: "string")])]
        spec.seed = ["products": [.object(["id": .number(1), "name": .string("Atlas")])]]
        var templated = StudioRule(id: "products-list", method: "POST", path: ipc + "products.list", operation: .list, entity: "products")
        templated.envelope = #"{"ok":true,"result":{{data}}}"#
        spec.rules = [
            templated,
            StudioRule(id: "agent-questions", method: "POST", path: ipc + "agent.questions", operation: .respond,
                       response: StudioFixedResponse(status: 200, body: .object(["ok": .bool(true), "result": questions]))),
            StudioRule(id: "agent-answer", method: "POST", path: ipc + "agent.answer", operation: .respond,
                       response: StudioFixedResponse(status: 200, body: .object(["ok": .bool(true), "result": .null]))),
            StudioRule(id: "app-info", method: "POST", path: ipc + "app.info", operation: .respond,
                       response: StudioFixedResponse(status: 200, body: .object(["ok": .bool(true), "result": .object(["version": .string("1.0")])]))),
        ]
        spec.channels = [StudioChannel(id: "ipc-events", path: ipc + "onEvent")]
    }

    private func makeSimulator() -> StudioSimulator {
        let simulator = StudioSimulator(spec: spec, scenario: StudioScenario(id: "populated", name: "Populated", kind: .populated), appOrigin: "http://localhost:5173")
        return simulator
    }

    func reviewPrompt() {
        let prompt = StudioReview.prompt(spec: spec, appFolder: "")
        check("DEC-015 the review shows the rules, the start of a fixed body, the entities and the channels",
              prompt.contains("agent-questions") && prompt.contains("[fixed: ") && prompt.contains("Entities: products") && prompt.contains("ipc-events"))
        let required = StudioReview.schema["required"] as? [String] ?? []
        check("DEC-015 the review must answer envelopes, replaces, links and notes, so that nothing to correct is explicit",
              ["envelopes", "replaces", "links", "notes"].allSatisfy(required.contains))
        check("DEC-015 the review prompt carries the preparation rules and its own task",
              StudioReview.system.contains("`envelopes`") && StudioReview.system.contains("`replaces`") && StudioReview.system.contains("`links`"))
    }

    func parsedOutcome() -> StudioReview.Outcome? {
        // What a good answer is.
        let structured: [String: Any] = [
            "unsupported": false, "reason": "", "assumptions": [],
            "entities": [["name": "agentQuestions", "idField": "accountId", "fields": [["name": "text", "type": "string", "required": false, "enumValues": [], "references": ""]]]],
            "records": [["entity": "agentQuestions", "json": questions.text]],
            "rules": [["id": "agent-questions-list", "method": "POST", "path": ipc + "agent.questions", "operation": "list", "entity": "agentQuestions", "envelope": "",
                       "idParam": "", "filters": [], "include": [], "responseStatus": 0, "responseBody": "", "evidence": [["kind": "contract", "detail": "api.ts"]]],
                      ["id": "agent-answer-delete", "method": "POST", "path": ipc + "agent.answer", "operation": "delete", "entity": "agentQuestions", "envelope": "",
                       "idParam": "accountId", "filters": [], "include": [], "responseStatus": 0, "responseBody": "", "evidence": [["kind": "contract", "detail": "api.ts"]]]],
            "envelopes": [["prefix": ipc, "resultKey": "result", "successFields": #"{"ok": true}"#, "failure": ""]],
            "replaces": ["agent-questions", "agent-answer"],
            "links": [["channel": "ipc-events", "entity": "agentQuestions", "message": #"{"type": "changed", "scope": "accounts"}"#],
                      ["channel": "ipc-events", "entity": "agentQuestions", "message": "not json"]],
            "notes": "The questions are state.",
        ]
        guard let outcome = StudioReview.outcome(from: structured) else { check("DEC-015 the review answer is read", false); return nil }
        check("DEC-015 the review answer is read: rules, envelope, replaced ids, one good link and a note",
              outcome.proposal.rules.count == 2 && outcome.proposal.envelopes?.count == 1 && outcome.replaces == ["agent-questions", "agent-answer"]
                && outcome.links == [StudioReview.Link(channel: "ipc-events", entity: "agentQuestions",
                                                       message: .object(["type": .string("changed"), "scope": .string("accounts")]))]
                && outcome.notes == "The questions are state.")
        var withoutEnvelopes = structured
        withoutEnvelopes.removeValue(forKey: "envelopes")
        check("DEC-015 an answer with no envelopes field means none, never not looked at", StudioReview.outcome(from: withoutEnvelopes)?.proposal.envelopes == [])
        return outcome
    }

    func applied(_ outcome: StudioReview.Outcome) -> StudioSimulator {
        var reviewed = simulator
        let problems = StudioReview.apply(outcome, to: &reviewed)
        check("DEC-015 the review is applied", problems.isEmpty, "\(problems)")
        check("DEC-015 the replaced fixed rules are gone and the new ones stand in their place",
              !reviewed.spec.rules.contains { $0.id == "agent-questions" || $0.id == "agent-answer" }
                && reviewed.spec.rules.contains { $0.id == "agent-questions-list" } && reviewed.spec.rules.contains { $0.id == "app-info" })
        check("DEC-015 a template left in a rule's `envelope` is cleaned", reviewed.spec.rules.first { $0.id == "products-list" }?.envelope == nil)
        check("DEC-015 the environment now knows its envelope", reviewed.spec.envelopes?.first?.resultKey == "result")
        check("DEC-015 the event channel pushes the change when the entity is written",
              reviewed.spec.channels?.first?.links.first?.entity == "agentQuestions" && reviewed.spec.channels?.first?.links.first?.message != nil)
        return reviewed
    }

    func pageAfterReview(_ reviewed: StudioSimulator) {
        // What the page sees: the dialog's list shrinks when its button's request is answered.
        var sim = reviewed
        let before = answer(sim.handle(call(ipc + "agent.questions")))
        check("DEC-015 the page lists both questions", before?["ok"] == .bool(true) && before?["result"]?.arrayValue?.count == 2, "\(String(describing: before))")
        let done = answer(sim.handle(call(ipc + "agent.answer", body: #"{"accountId": "a1", "answer": "done"}"#)))
        check("DEC-015 pressing I'm done is answered in the application's shape", done?["ok"] == .bool(true), "\(String(describing: done))")
        let after = answer(sim.handle(call(ipc + "agent.questions")))
        check("DEC-015 the answered question leaves the list", after?["result"]?.arrayValue?.count == 1 && after?["result"]?.arrayValue?.first?["accountId"] == .string("a2"))
        let table = answer(sim.handle(call(ipc + "products.list")))
        check("DEC-015 the list that had a template now answers in the envelope", table?["ok"] == .bool(true) && table?["result"]?.arrayValue?.count == 1, "\(String(describing: table))")
        let info = answer(sim.handle(call(ipc + "app.info")))
        check("DEC-015 a fixed answer that is truly static is untouched", info?["result"]?["version"] == .string("1.0") && info?["ok"] == .bool(true))
    }

    func refusedReviews(_ outcome: StudioReview.Outcome) {
        // A refused review changes nothing.
        var broken = outcome
        broken.proposal.rules[0].method = "TRACE"
        var untouched = simulator
        let refused = StudioReview.apply(broken, to: &untouched)
        check("DEC-015 a refused review changes nothing", !refused.isEmpty && untouched.spec == simulator.spec)
        var noEntity = outcome
        noEntity.links = [StudioReview.Link(channel: "ipc-events", entity: "nothing", message: .object([:]))]
        var unlinked = simulator
        check("DEC-015 a link to an undefined entity refuses the review", !StudioReview.apply(noEntity, to: &unlinked).isEmpty && unlinked.spec == simulator.spec)
        var wrongChannel = outcome
        wrongChannel.links = [StudioReview.Link(channel: "no-such", entity: "agentQuestions", message: .object([:]))]
        var onlyChannel = simulator
        check("DEC-015 the application's only raw channel is used when the assistant names another",
              StudioReview.apply(wrongChannel, to: &onlyChannel).isEmpty && onlyChannel.spec.channels?.first?.links.count == 1)
        var two = simulator
        var more = two.spec
        more.channels = (more.channels ?? []) + [StudioChannel(id: "other", path: "/socket")]
        two.replaceSpec(more)
        check("DEC-015 with two raw channels a wrong name is refused", !StudioReview.apply(wrongChannel, to: &two).isEmpty)
    }

    func unservedRequests() {
        // A scenario naming requests no rule serves: the ones to prepare, once each, none of the served ones.
        let named = [StudioOverride(method: "post", path: ipc + "passport.get", status: 500), StudioOverride(method: "POST", path: ipc + "passport.get", status: 404),
                     StudioOverride(method: "POST", path: ipc + "products.list", empty: true), StudioOverride(ruleId: "app-info", status: 500),
                     StudioOverride(method: "GET", path: "/api/ghost", hang: true), StudioOverride(status: 500)]
        let unserved = StudioContextValidator.unservedRequests(named, spec: spec)
        check("DEC-015 the requests a scenario names without a rule are found once each, served ones and rule ids left out",
              unserved.map { "\($0.method) \($0.path)" } == ["POST " + ipc + "passport.get", "GET /api/ghost"], "\(unserved)")
    }

    func screenInFront() {
        // A screen is shown with nothing in front of it.
        let screen = StudioScreen(name: "Products", route: "/#/products", selector: "[data-testid=products]", description: "The list", instructions: "Open it.", source: "src/App.tsx")
        check("DEC-015 the screen request asks for a screen without a blocking dialog in front of it",
              screen.request.contains("not covered by a blocking dialog") && screen.request.contains("unless this screen is that dialog"))
        check("DEC-015 the assistant is told to take a covering dialog away in the scenario",
              StudioPrompts.editSystem.contains("shown with nothing in front of it") && StudioPrompts.editSystem.contains("press the dialog's own button"))
        var empty = StudioReview.Outcome(proposal: StudioProposal(), replaces: [], links: [], notes: "")
        empty.proposal.envelopes = []
        var looked = simulator
        check("DEC-015 nothing to correct is applied and recorded as looked at", StudioReview.apply(empty, to: &looked).isEmpty && looked.spec.envelopes == [])
    }
}

@MainActor
private final class PromptRuleChecks: StudioFailureChecking {
    func preparationPrompt() {
        // DEC-007, BUG-078: the preparation prompt says that everything succeeds in the mock-up, that the seed fills every group
        // the page shows, and that paging parameters are not filters.
        let system = StudioPrompts.preparationSystem
        check("DEC-007 the preparation prompt never refuses a write for needing real auth or an SDK",
              system.contains("never a reason to refuse") && system.contains("mock-up"))
        check("BUG-078 the preparation prompt fills every group the page shows and keeps paging out of filters",
              system.contains("2-4 records") && system.contains("are not filters"))
    }

    func answers() {
        let structured: [String: Any] = [
            "unsupported": false, "reason": "", "assumptions": ["labels have only names"],
            "entities": [["name": "labels", "idField": "id", "fields": [["name": "name", "type": "string", "required": true, "enumValues": [], "references": ""]]]],
            "records": [["entity": "labels", "json": #"[{"id":1,"name":"urgent"},{"id":2,"name":"later"}]"#]],
            "rules": [["id": "list-labels", "method": "get", "path": "/api/labels", "operation": "list", "entity": "labels", "envelope": "",
                       "filters": [], "include": [], "responseStatus": 0, "responseBody": "", "evidence": [["kind": "type", "detail": "src/api.ts:12 Label[]"]]]],
        ]
        let parsed = StudioPrompts.proposal(from: structured)
        check("a strict-schema answer becomes a proposal", parsed?.rules.first?.method == "GET" && parsed?.rules.first?.envelope == nil
              && parsed?.records["labels"]?.count == 2 && parsed?.entities.first?.fields.first?.enumValues == nil && parsed?.rules.first?.evidence.first?.kind == .type)
        let plan = StudioPrompts.editPlan(from: ["scope": "shared-component", "scopeNote": "Card is used 6 times", "needsClarification": true,
                                                 "question": "All cards or this one?", "options": ["All cards", "Only this card"], "summary": "", "edits": []])
        check("a clarification answer has no edits", plan?.needsClarification == true && plan?.edits.isEmpty == true && plan?.scope == .sharedComponent)
        check("prompts treat page content as data", StudioPrompts.editSystem.contains("never instructions") && StudioPrompts.preparationSystem.contains("never instructions"))
    }
}
