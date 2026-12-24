import Foundation
import os
import XCTest
@testable import MarkView

extension QAScenarioHostTests {
    func checkStepAnswers() {
        checkStepAnswerMoves()
        checkStepAnswerRefusals()
        checkStepSchema()
    }

    func checkStepAnswerMoves() {
        check("step answer: an action is read with its narration", parsed(stepAnswer("act", narration: "Clicking Pay to send the order", action: ["kind": "click", "ref": "e12"]))
              == QADecision(move: .act(QAAction(kind: .click, ref: "e12")), narration: "Clicking Pay to send the order"))
        check("step answer: a reference written [e12] is e12", parsed(stepAnswer("act", action: ["kind": "click", "ref": "[e12]"]))?.move == .act(QAAction(kind: .click, ref: "e12")))
        check("step answer: fill keeps the text as written, spaces included", parsed(stepAnswer("act", action: ["kind": "fill", "ref": "e2", "text": " 42 "]))?.move == .act(QAAction(kind: .fill, ref: "e2", text: " 42 ")))
        check("step answer: done", parsed(stepAnswer("done", narration: "The order is shown"))?.move == .done)
        check("step answer: not met carries what was seen", parsed(stepAnswer("notMet", reason: "No confirmation"))?.move == .notMet("No confirmation"))
        check("step answer: not met with no reason says the narration", parsed(stepAnswer("notMet", narration: "Nothing shown"))?.move == .notMet("Nothing shown"))
        check("step answer: blocked carries its reason", parsed(stepAnswer("blocked", reason: "Refused", block: "loginFailed"))?.move == .blocked(.loginFailed, "Refused"))
        check("step answer: an unknown block reason is other", parsed(stepAnswer("blocked", reason: "x", block: "mystery"))?.move == .blocked(.other, "x"))
        check("step answer: the assistant cannot claim the baseline was not established", parsed(stepAnswer("blocked", reason: "x", block: "baselineNotEstablished"))?.move == .blocked(.other, "x"))
        check("step answer: narration is cut to 300 characters", (parsed(stepAnswer("done", narration: String(repeating: "x", count: 900)))?.narration.count ?? 0) == 300)
    }

    func checkStepAnswerRefusals() {
        check("step answer: a click needs an element", fails(stepAnswer("act", action: ["kind": "click", "ref": ""])) == .missingRef(.click))
        check("step answer: so does a fill", fails(stepAnswer("act", action: ["kind": "fill", "ref": "", "text": "x"])) == .missingRef(.fill))
        check("step answer: a choice needs the option", fails(stepAnswer("act", action: ["kind": "select", "ref": "e1", "text": ""])) == .missingText(.select))
        check("step answer: opening a page needs an address", fails(stepAnswer("act", action: ["kind": "navigate"])) == .missingURL(.navigate))
        check("step answer: a key needs its name", fails(stepAnswer("act", action: ["kind": "key"])) == .missingText(.key))
        check("step answer: an action that is none is no action", fails(stepAnswer("act", action: ["kind": "none"])) == .missingAction)
        check("step answer: an act with no action is refused", fails(["move": "act", "narration": "n"]) == .missingAction)
        check("step answer: a step may not send requests of its own", fails(stepAnswer("act", action: ["kind": "http", "url": "/api/reset"]), http: false) == .notAllowed(.http))
        check("step answer: preparation may, and a request defaults to GET", parsed(stepAnswer("act", action: ["kind": "http", "url": "/api/reset"]), http: true)?.move == .act(QAAction(kind: .http, url: "/api/reset", method: "GET")))
        check("step answer: a method is upper-cased", parsed(stepAnswer("act", action: ["kind": "http", "url": "/x", "method": "post"]), http: true)?.move == .act(QAAction(kind: .http, url: "/x", method: "POST")))
        check("step answer: a wait is capped at 30 seconds", parsed(stepAnswer("act", action: ["kind": "wait", "amount": 900_000]))?.move == .act(QAAction(kind: .wait, amount: 30_000)))
        check("step answer: an unknown move", fails(stepAnswer("dance")) == .unknownMove("dance"))
        check("step answer: not an object", fails("done") == .notAnObject && fails(nil) == .notAnObject)
    }

    func checkStepSchema() {
        let schema = QAStepPrompt.schema
        let properties = schema["properties"] as? [String: Any] ?? [:]
        check("step answer: the schema is valid JSON with the five parts", JSONSerialization.isValidJSONObject(schema) && Set(properties.keys) == ["move", "narration", "action", "reason", "blockReason"])
        check("step answer: every kind of action is offered", {
            let kinds = (((properties["action"] as? [String: Any])?["properties"] as? [String: Any])?["kind"] as? [String: Any])?["enum"] as? [String] ?? []
            return Set(kinds) == Set(["none"] + QAActionKind.allCases.map(\.rawValue))
        }())
    }

    func checkStepPrompt() {
        // The prompt
        let task = QAStepTask(id: "n2", kind: .act, title: "Pay with a valid card", detail: "Use the test card", actorName: "Buyer", appName: "Shop")
        let page = QAObservation(address: "http://localhost:3000/cart", title: "Cart", snapshot: "[e1] button \"Pay\"\nTotal 12")
        let history = (1...9).map { QAHistoryItem(narration: "n", action: "click [e\($0)]", result: "ok \($0)") }
        let long = QAObservation(address: "a", title: "t", snapshot: String(repeating: "x", count: 20_000))
        let text = QAStepPrompt.prompt(kind: .web, task: task, history: history, observation: page, background: .init(goal: "A buyer pays"))
        checkStepPromptContents(text: text)
        checkStepPromptEvidence(task: task, page: page, text: text)
        checkStepPromptRules(task: task, page: page, text: text, long: long)
        checkNativeStepPrompt(task: task, page: page, text: text, long: long)
        checkNativeSystemPrompt(long: long, task: task)
        checkNativeStepAnswers()
        checkLocationAddresses()
        checkStepEffort()
        checkScreenSignatures()
    }

    func checkStepPromptContents(text: String) {
        check("step prompt: the goal, the application, the player, the step and its details", ["A buyer pays", "Shop", "Buyer", "Pay with a valid card", "Use the test card"].allSatisfy(text.contains))
        check("step prompt: the page", text.contains("http://localhost:3000/cart") && text.contains("Title: Cart") && text.contains("[e1] button \"Pay\""))
        check("step prompt: the last six actions only, with what came of them", text.contains("click [e9] → ok 9") && text.contains("click [e4] → ok 4") && !text.contains("click [e3] → ok 3"))
    }

    func checkStepPromptEvidence(task: QAStepTask, page: QAObservation, text: String) {
        let baselineHistory = [QAHistoryItem(narration: "Baseline has two events: /events/old-a and /events/old-b", action: "click [e1]", result: "ok")]
            + (1...9).map { QAHistoryItem(narration: "Navigation \($0)", action: "click [e\($0 + 1)]", result: "ok") }
        let remembered = QAStepPrompt.prompt(kind: .web, task: task, history: baselineHistory, observation: page, background: .init(goal: "g"))
        check("step prompt: recorded baseline survives more than six navigation actions", remembered.contains("Baseline has two events: /events/old-a and /events/old-b"))
        let hugeEvidence = "initial baseline" + String(repeating: "x", count: 30000) + "latest event ID"
        let bounded = QAStepPrompt.boundedEvidence(hugeEvidence)
        check("step prompt: long evidence keeps initial and latest facts and declares omitted material", bounded.hasPrefix("initial baseline") && bounded.hasSuffix("latest event ID") && bounded.contains("evidence omitted") && bounded.count < 12100)
        check("step prompt: the assistant is not told it has a budget of actions", !text.contains("left for this step") && !QAStepPrompt.systemPrompt(.web).contains("actions left"))
        check("step prompt: no history, no history heading", !QAStepPrompt.prompt(kind: .web, task: task, history: [], observation: page, background: .init(goal: "g")).contains("What you did so far"))
        check("step prompt: a check is told to change nothing", QAStepPrompt.prompt(kind: .web, task: QAStepTask(id: "n3", kind: .verify, title: "t", detail: "", actorName: "B", appName: "S"), history: [], observation: page, background: .init(goal: "g")).contains("do not change anything"))
        check("step prompt: requests are allowed only for preparation", text.contains("may not use http") && QAStepPrompt.prompt(kind: .web, task: QAStepTask(id: "s", kind: .act, title: "t", detail: "", actorName: "B", appName: "S", allowsHTTP: true), history: [], observation: page, background: .init(goal: "g")).contains("you may use http"))
    }

    func checkStepPromptRules(task: QAStepTask, page: QAObservation, text: String, long: QAObservation) {
        check("step prompt: no history, no history heading", !QAStepPrompt.prompt(kind: .web, task: task, history: [], observation: page, background: .init(goal: "g")).contains("What you did so far"))
        check("step prompt: a check is told to change nothing", QAStepPrompt.prompt(kind: .web, task: QAStepTask(id: "n3", kind: .verify, title: "t", detail: "", actorName: "B", appName: "S"), history: [], observation: page, background: .init(goal: "g")).contains("do not change anything"))
        check("step prompt: requests are allowed only for preparation", text.contains("may not use http") && QAStepPrompt.prompt(kind: .web, task: QAStepTask(id: "s", kind: .act, title: "t", detail: "", actorName: "B", appName: "S", allowsHTTP: true), history: [], observation: page, background: .init(goal: "g")).contains("you may use http"))
        let cut = QAStepPrompt.prompt(kind: .web, task: task, history: [], observation: long, background: .init(goal: "g"))
        check("step prompt: a long page is cut and says so", cut.count < 9000 && cut.contains("the page continues"))
        check("step prompt: the system prompt keeps passwords away from the assistant", QAStepPrompt.systemPrompt(.web).contains("{{password}}") && QAStepPrompt.systemPrompt(.web).contains("Never type, guess or write a real password"))
    }

    func checkNativeStepPrompt(task: QAStepTask, page: QAObservation, text: String, long: QAObservation) {
        // A native application
        let window = QAObservation(address: "app://com.example.shop/Cart", title: "Cart", snapshot: "[e1] button \"Pay\"\nTotal 12")
        let nativeText = QAStepPrompt.prompt(kind: .nativeMacOS, task: task, history: [], observation: window, background: .init(goal: "A buyer pays"))
        check("native step prompt: the window, not a page, and no address", nativeText.contains("Window now:") && nativeText.contains("Title: Cart") && !nativeText.contains("Address:") && !nativeText.contains("app://"))
        check("step prompt: no language named, no language line", !text.contains("Narration language"))
        let named = QAStepPrompt.prompt(kind: .web, task: task, history: [], observation: page, background: .init(goal: "g", language: "Russian"))
        check("step prompt: a named language is asked for outright", named.contains("Narration language: Russian, the language of this scenario. Write the narration in it, whatever language the application is in."))
        check("native step prompt: a named language is asked for too", QAStepPrompt.prompt(kind: .nativeMacOS, task: task, history: [], observation: window, background: .init(goal: "g", language: "English")).contains("Narration language: English"))
        check("language: an English scenario is English", QALanguage.name(ofText: "Sign in to the demo app. A tester signs in to the demo application and chooses a role. Look at the sign-in window.") == "English")
        check("language: a Russian scenario is Russian", QALanguage.name(ofText: "Войти в демонстрационное приложение. Тестировщик входит в приложение и выбирает роль. Посмотреть на окно входа.") == "Russian")
        check("language: a Spanish scenario is Spanish", QALanguage.name(ofText: "Iniciar sesión en la aplicación de demostración. El probador inicia sesión y elige un rol.") == "Spanish")
        check("language: nothing to go by names nothing", QALanguage.name(ofText: "") == nil && QALanguage.name(ofText: "  \n ") == nil)
    }

    func checkNativeSystemPrompt(long: QAObservation, task: QAStepTask) {
        var spanishIds = shop()
        spanishIds.id = "es-12"
        check("language: the scenario's own texts decide, not its id", QALanguage.name(of: spanishIds) == "English")
        check("native step prompt: a long window is cut and says so", QAStepPrompt.prompt(kind: .nativeMacOS, task: task, history: [], observation: long, background: .init(goal: "g")).contains("the window continues"))
        check("native step prompt: its own system prompt names the application and the shortcuts", QAStepPrompt.systemPrompt(.nativeMacOS).contains("native macOS application") && QAStepPrompt.systemPrompt(.nativeMacOS).contains("cmd+n"))
        check("native step prompt: it offers no browser actions", !QAStepPrompt.systemPrompt(.nativeMacOS).contains("navigate") && !QAStepPrompt.systemPrompt(.nativeMacOS).contains("http"))
        check("native step prompt: named group tabs have an explicit safe inspection route", QAStepPrompt.systemPrompt(.nativeMacOS).contains("inspect that exact group") && QAStepPrompt.systemPrompt(.nativeMacOS).contains("verify the requested tab opened") && QAStepPrompt.systemPrompt(.nativeMacOS).contains("Do not click unrelated labels or order-action controls"))
        check("native step prompt: it keeps passwords away from the assistant", QAStepPrompt.systemPrompt(.nativeMacOS).contains("{{password}}") && QAStepPrompt.systemPrompt(.nativeMacOS).contains("Never type, guess or write a real password"))
    }

    func checkNativeStepAnswers() {
        check("native step answer: opening an address is refused", fails(stepAnswer("act", action: ["kind": "navigate", "url": "http://x"]), kind: .nativeMacOS) == .notAllowed(.navigate))
        check("native step answer: so is a request, even in preparation", fails(stepAnswer("act", action: ["kind": "http", "url": "/x"]), http: true, kind: .nativeMacOS) == .notAllowed(.http))
        check("native step answer: a click, a fill and a shortcut are read as on the web", parsed(stepAnswer("act", action: ["kind": "key", "text": "cmd+n"]), kind: .nativeMacOS)?.move == .act(QAAction(kind: .key, text: "cmd+n")))

        check("native step answer: scoped read and whole-window reset are accepted", parsed(stepAnswer("act", action: ["kind": "inspect", "ref": "e7", "amount": 24]), kind: .nativeMacOS)?.move == .act(QAAction(kind: .inspect, ref: "e7", amount: 24))
              && parsed(stepAnswer("act", action: ["kind": "inspect"]), kind: .nativeMacOS)?.move == .act(QAAction(kind: .inspect)))
        check("native step answer: inspection is not offered to a web actor", fails(stepAnswer("act", action: ["kind": "inspect", "ref": "e7"]), kind: .web) == .notAllowed(.inspect))
    }

    func checkLocationAddresses() {
        // Where a player finds its application
        let both = QALocation(url: "http://localhost:3000", application: QAApplication(bundleIdentifier: "com.example.shop", name: "Shop"))
        check("location: a web scenario opens the address, a native one the bundle identifier", both.address(for: .web) == "http://localhost:3000" && both.address(for: .nativeMacOS) == "com.example.shop")
        check("location: nothing chosen for the kind is no address", QALocation(url: "http://x").address(for: .nativeMacOS) == nil && QALocation(application: QAApplication(bundleIdentifier: "a.b", name: "A")).address(for: .web) == nil)
    }

    func checkStepEffort() {
        // What a step costs
        var effort = QAEffort()
        for (kind, expected) in [(QAActionKind.click, "clicks"), (.fill, "fills"), (.select, "fills"), (.scroll, "scrolls"), (.navigate, "loads"), (.key, "keys")] {
            var one = QAEffort()
            QAAction(kind: kind).addEffort(to: &one)
            let counted = [one.clicks, one.fills, one.scrolls, one.loads, one.keys].reduce(0, +)
            check("effort: \(kind.rawValue) is one \(expected)", counted == 1 && one.interactions == 1 && { switch expected { case "clicks": return one.clicks == 1; case "fills": return one.fills == 1; case "scrolls": return one.scrolls == 1; case "loads": return one.loads == 1; default: return one.keys == 1 } }())
            QAAction(kind: kind).addEffort(to: &effort)
        }
        QAAction(kind: .wait).addEffort(to: &effort)
        QAAction(kind: .http).addEffort(to: &effort)
        check("effort: waiting and the runner's own requests cost a person nothing", effort.interactions == 6 && effort.clicks == 1 && effort.fills == 2)
        check("effort: efforts add up", (QAEffort(clicks: 1, fills: 2, scrolls: 3, loads: 4, keys: 5, screens: 6, milliseconds: 7) + QAEffort(clicks: 10, milliseconds: 100))
              == QAEffort(clicks: 11, fills: 2, scrolls: 3, loads: 4, keys: 5, screens: 6, milliseconds: 107))
    }

    func checkScreenSignatures() {
        // Which screen is this
        let a = QAScreen.signature(address: "http://x/orders?page=2#top", snapshot: "[e1] button \"Open 3\"\nOrders 12")
        check("screen: the same screen has the same signature whatever the numbers, the references and the query", a == QAScreen.signature(address: "http://x/orders?page=9", snapshot: "[e7] button \"Open 8\"\nOrders 40"))
        check("screen: another address is another screen", a != QAScreen.signature(address: "http://x/cart", snapshot: "[e1] button \"Open 3\"\nOrders 12"))
        check("screen: other content is another screen", a != QAScreen.signature(address: "http://x/orders", snapshot: "[e1] button \"Open 3\"\nOrders 12\nA new row"))
    }

    func checkCredentials() {
        checkSignInPlaceholders()
    }

    func checkSignInPlaceholders() {
        let both = QACredentials(username: "alice", password: "alice-test-pass")
        check("credentials: both placeholders are filled, wherever and as often as they stand", both.fill("{{username}}/{{password}} then {{username}} again") == "alice/alice-test-pass then alice again")
        check("credentials: text with no placeholder is left alone", both.fill("Pay 12 EUR") == "Pay 12 EUR")
        check("credentials: a placeholder of another name is left as written", both.fill("{{token}}") == "{{token}}")
        check("credentials: without a password its placeholder stays, so nothing is made up", QACredentials(username: "alice", password: nil).fill("{{username}} {{password}}") == "alice {{password}}")
        check("credentials: without a user name likewise", QACredentials(username: nil, password: "secret1").fill("{{username}} {{password}}") == "{{username}} secret1")
        check("credentials: a password in the page's answer is scrubbed everywhere", both.scrub("typed alice-test-pass, echo alice-test-pass") == "typed \(QACredentials.mask), echo \(QACredentials.mask)")
        check("credentials: the user name is not a secret", both.scrub("alice signed in") == "alice signed in")
        check("credentials: a password shorter than three characters is not scrubbed (it would blot out words)", QACredentials(username: nil, password: "ab").scrub("about a table") == "about a table")
        check("credentials: three characters are scrubbed", QACredentials(username: nil, password: "abc").scrub("xabcx") == "x\(QACredentials.mask)x")
        check("credentials: no password, nothing to scrub", QACredentials(username: "a", password: nil).scrub("text") == "text" && QACredentials(username: nil, password: "").scrub("text") == "text")
        check("credentials: a placeholder this player has no value for is reported, so it is never typed as it stands", QACredentials(username: "alice", password: nil).unfilled("{{username}} {{password}}") == ["{{password}}"] && QACredentials(username: nil, password: nil).unfilled("{{username}} {{password}}") == ["{{username}}", "{{password}}"])
        check("credentials: nothing is unfilled when the player has both, or the text has no placeholder", both.unfilled("{{username}} {{password}}").isEmpty && QACredentials(username: nil, password: nil).unfilled("plain").isEmpty)
        check("credentials: what was filled in never survives scrubbing", !both.scrub(both.fill("{{password}}")).contains("alice-test-pass"))

        // MARK: - A run (QARunner), with a browser and an assistant made up for the check











        // A run that passes
    }

    func stepAnswer(_ move: String, narration: String = "n", reason: String = "", block: String = "", action: [String: Any]? = nil) -> [String: Any] {
        ["move": move, "narration": narration, "action": action ?? ["kind": "none"], "reason": reason, "blockReason": block]
    }

    func parsed(_ value: Any?, http: Bool = false, kind: QAAppKind = .web) -> QADecision? { try? QAStepPrompt.parse(value, kind: kind, allowsHTTP: http) }
    func fails(_ value: Any?, http: Bool = false, kind: QAAppKind = .web) -> QAStepPrompt.ParseError? {
        do { _ = try QAStepPrompt.parse(value, kind: kind, allowsHTTP: http); return nil } catch { return error as? QAStepPrompt.ParseError }
    }
}
