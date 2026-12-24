import Foundation
import os
import XCTest
@testable import MarkView

extension QAScenarioHostTests {
    func checkStepFailures() {
        checkFailedCheck()
        checkBlockedStep()
        checkRepeatedActionLimits()
        checkScrollingLoops()
    }

    func checkFailedCheck() {
        // A check that does not hold, a step that cannot be done
        let failed = runScenario(RunOptions(script: ["Confirmation is shown": [notMet("No confirmation, an error page is shown")]]))
        check("run: an expectation that does not hold fails the branch at that step", failed.result?.verdict.outcome == .failed && failed.result?.verdict.node == "n3" && failed.result?.verdict.reason == "No confirmation, an error page is shown")
        check("run: the steps before it were met and the steps after it never ran", failed.result?.nodesMet == ["n1", "n2"] && !failed.assistant.asked("Open the order list") && !failed.assistant.asked("The order is listed"))
        check("run: even a failed check shows its count", failed.result?.steps.map(\.node) == ["n1", "n2", "n3"])
    }

    func checkBlockedStep() {
        let blocked = runScenario(RunOptions(script: ["Pay with a valid card": [stuck("There is no pay button", "elementNotFound")]]))
        check("run: a step that cannot be done blocks the branch with the assistant's reason", blocked.result?.verdict.outcome == .blocked && blocked.result?.verdict.blockReason == .elementNotFound && blocked.result?.verdict.node == "n2" && blocked.result?.verdict.reason == "There is no pay button")
    }

    func checkRepeatedActionLimits() {
        // A step has no cap on its actions: only going in circles ends it
        let endless = runScenario(RunOptions(script: ["Add a product to the cart": Array(repeating: move("wait"), count: 10)]))
        check("run: a step that does the same thing on a page that does not change is given up as going in circles", endless.result?.verdict.blockReason == .stepStuck && endless.result?.verdict.outcome == .blocked
              && endless.factory.driver("buyer")?.performed.count == 3 && endless.result?.verdict.reason.contains("going in circles") == true)
        let longForm = runScenario(RunOptions(script: ["Add a product to the cart": (1...30).map { move("fill", "e\($0)", with: .init(text: "value \($0)")) } + [finished("The long form is filled")]]))
        check("run: a long step is not cut: thirty different actions that move the page on, then it is done", longForm.result?.verdict.outcome == .passed && longForm.factory.driver("buyer")?.performed.count == 30 && longForm.result?.steps.first?.effort.fills == 30)
        let sameClick = runScenario(RunOptions(script: ["Add a product to the cart": Array(repeating: move("click", "e1"), count: 10) + [finished()]]))
        check("run: the same click on a page that changes each time is progress, not a loop", sameClick.result?.verdict.outcome == .passed && sameClick.factory.driver("buyer")?.performed.count == 10)
    }

    func checkScrollingLoops() {
        let scrolling = runScenario(RunOptions(script: ["Add a product to the cart": Array(repeating: move("scroll"), count: 10) + [finished()]], prepare: { factory, _ in factory.viewportOnly = true }))
        check("run: scrolling through unchanged DOM text remains progress", scrolling.result?.verdict.outcome == .passed && scrolling.factory.driver("buyer")?.performed.count == 10)
        let bottom = runScenario(RunOptions(script: ["Add a product to the cart": Array(repeating: move("scroll"), count: 10)], prepare: { factory, _ in factory.viewportOnly = true; factory.scrollLimit = 2 }))
        check("run: repeated scrolling at the bottom still blocks", bottom.result?.verdict.blockReason == .stepStuck && bottom.factory.driver("buyer")?.performed.count == 5)
        var patient = QARunner.Config(); patient.maxRepeats = 2
        check("run: how many repeats are allowed is a setting", runScenario(RunOptions(script: ["Add a product to the cart": Array(repeating: move("wait"), count: 10)], config: patient)).factory.driver("buyer")?.performed.count == 1)
    }

    func checkUnusableActions() {
        checkRepeatedActionFailure()
        checkRetriedAndUnusableAnswers()
        checkAssistantFailures()
    }

    func checkRepeatedActionFailure() {
        // Actions that fail, answers that cannot be used
        let giveUp = runScenario(RunOptions(script: ["Add a product to the cart": Array(repeating: move("click", "e9"), count: 6)], prepare: { factory, _ in factory.failing = ["click [e9]"] }))
        check("run: an action that keeps failing blocks the step as an element that is not there", giveUp.result?.verdict.blockReason == .elementNotFound && giveUp.result?.verdict.node == "n1" && giveUp.result?.steps.first?.effort.clicks == 0 && giveUp.result?.verdict.reason.contains("failed 3 times") == true)
        let failedInputs = giveUp.recorder.events.compactMap { event -> QAInputMark? in if case .input(_, _, let mark, _) = event { return mark }; return nil }
        check("input: failed attempts have explicit failure annotations", failedInputs.filter(\.failed).count == 3 && failedInputs.filter { !$0.failed }.count == 3)
        check("run: a screen that did not change is not new the second time", giveUp.recorder.screens.contains { !$0.isNew } && giveUp.recorder.screens.first?.isNew == true)
        check("run: and the assistant was told each time it failed", giveUp.assistant.prompts.contains { $0.contains("click [e9] → failed: refused") })
    }

    func checkRetriedAndUnusableAnswers() {
        let retried = runScenario(RunOptions(script: ["Add a product to the cart": [move("click", "e9"), move("click", "e1"), finished()]], prepare: { factory, _ in factory.failing = ["click [e9]"] }))
        check("run: an action that failed once is not the end, and only the one that worked is counted", retried.result?.verdict.outcome == .passed && retried.result?.steps.first?.effort.clicks == 1)
        let confused = runScenario(RunOptions(script: ["Add a product to the cart": [["move": "dance"], ["move": "act", "narration": "x", "action": ["kind": "click", "ref": ""]], ["move": "dance"], finished()]]))
        check("run: answers that cannot be used are asked for again, a few times", confused.result?.verdict.blockReason == .other && confused.result?.verdict.reason == "The assistant's answers could not be used." && confused.result?.verdict.node == "n1")
        let twice = runScenario(RunOptions(script: ["Add a product to the cart": [["move": "dance"], ["move": "dance"], finished()]]))
        check("run: two such answers in a row are still forgiven", twice.result?.verdict.outcome == .passed)
        let spread = runScenario(RunOptions(script: ["Add a product to the cart": [["move": "dance"], move("click"), ["move": "dance"], move("click"), ["move": "dance"], finished()]]))
        check("run: a usable answer clears the count of unusable ones", spread.result?.verdict.outcome == .passed)
        let slip = runScenario(RunOptions(script: ["Add a product to the cart": [["move": "dance"], finished()]]))
        check("run: one such answer does not matter, and the assistant is told to answer again", slip.result?.verdict.outcome == .passed && slip.assistant.prompts.contains { $0.contains("(unusable answer)") })
    }

    func checkAssistantFailures() {
        let down = runScenario(RunOptions(prepare: { _, assistant in assistant.failure = RunTestError.refused }))
        check("run: an assistant that does not answer blocks the check with why", down.result?.verdict.outcome == .blocked && down.result?.verdict.reason.contains("did not answer") == true)
        let sneaky = runScenario(RunOptions(script: ["Add a product to the cart": [move("http", with: .init(url: "/api/reset", method: "POST")), move("http", with: .init(url: "/api/reset", method: "POST")), move("http", with: .init(url: "/api/reset", method: "POST"))]]))
        check("run: a step of the scenario cannot send requests of its own", sneaky.result?.verdict.outcome == .blocked && sneaky.factory.drivers.allSatisfy { $0.performed.allSatisfy { $0.kind != .http } })
    }
}
