import Foundation
import os
import XCTest
@testable import MarkView

extension QAScenarioHostTests {
    func checkPassingRun() {
        let passed = passingRun.result
        checkPassingRunOutcome(passed: passed)
        checkPassingRunCounts(passed: passed)
        checkPassingRunTotals(passed: passed)
        checkPassingRunSessions()
        checkEvidenceCarriedAcrossSteps()
    }

    func checkPassingRunOutcome(passed: QACheckResult?) {
        check("run: a branch whose steps all hold passes", passed?.verdict.outcome == .passed && passingRun.record.isFinished && passingRun.record.results.count == 1)
        check("run: the scenario's language is named in every step prompt", !passingRun.assistant.prompts.isEmpty && passingRun.assistant.prompts.allSatisfy { $0.contains("Narration language: English") })
        check("run: every step was met, in order", passed?.nodesMet == ["n1", "n2", "n3", "n4", "n5"])
    }

    func checkPassingRunCounts(passed: QACheckResult?) {
        check("run: what the person would have done is counted: two clicks, one field, one page load", passed?.effort.clicks == 2 && passed?.effort.fills == 1 && passed?.effort.loads == 1 && passed?.effort.keys == 0 && passed?.effort.scrolls == 0)
        check("run: each step has its own count", passed?.steps.map(\.node) == ["n1", "n2", "n3", "n4", "n5"] && passed?.steps[0].effort.clicks == 1 && passed?.steps[1].effort.fills == 1 && passed?.steps[1].effort.clicks == 1 && passed?.steps[2].effort.interactions == 0)
    }

    func checkPassingRunTotals(passed: QACheckResult?) {
        check("run: the branch's count is the sum of its steps", passed.map { result in result.steps.reduce(QAEffort()) { $0 + $1.effort }.interactions == result.effort.interactions && result.steps.reduce(0) { $0 + $1.effort.milliseconds } == result.effort.milliseconds } == true)
        check("run: time is measured from the clock", (passed?.steps.allSatisfy { $0.effort.milliseconds > 0 && $0.effort.milliseconds % 1000 == 0 }) == true)
        check("run: the screens a step reached are counted", (passed?.effort.screens ?? 0) >= 3)
    }

    func checkPassingRunSessions() {
        check("run: the actor's driver got the actor's saved login, the other none", passingRun.factory.driver("buyer")?.request.login == localBuyer && passingRun.factory.driver("seller")?.request.login == nil)
        check("run: each player has a session of its own, opened at the environment's address", passingRun.factory.drivers.count == 2 && passingRun.factory.drivers.allSatisfy { $0.opened == ["http://localhost:3000"] })
        check("run: the sessions are closed when the branch ends", passingRun.factory.drivers.allSatisfy(\.closed))
        check("run: actions reach the right session", passingRun.factory.driver("buyer")?.performed.map(\.kind) == [.click, .fill, .click] && passingRun.factory.driver("seller")?.performed.map(\.kind) == [.navigate])
        check("run: the buyer signs in and the seller gets an account before the steps", passingRun.assistant.prompts.first?.contains("Sign in as Buyer") == true && passingRun.assistant.prompts.contains { $0.contains("Create a new test account for Seller") })
        check("run: a check is told to change nothing, an action is not", passingRun.assistant.prompts.first { $0.contains("): Confirmation is shown\n") }?.contains("a check: do not change anything") == true && passingRun.assistant.prompts.first { $0.contains("): Pay with a valid card\n") }?.contains("an action") == true)
        check("run: the sign-in is told to use placeholders, never real values", passingRun.assistant.prompts.first?.contains("{{username}} and {{password}}") == true)
    }

    func checkEvidenceCarriedAcrossSteps() {
        let rememberedRun = runScenario(RunOptions(script: [
            "Add a product to the cart": [move("click", "e1", "Baseline: /events/old-a and /events/old-b")]
                + (1...8).map { _ in move("click", "e1", "Continue browsing") }
                + [finished("New event /events/new-c; marker QA-PACKAGE-123")],
        ]))
        let sellerPrompt = rememberedRun.assistant.prompts.first { $0.contains("Step (an action): Open the order list\n") } ?? ""
        check("run: another player receives the baseline and new event from the customer's completed step", sellerPrompt.contains("/events/old-a") && sellerPrompt.contains("/events/old-b") && sellerPrompt.contains("/events/new-c") && sellerPrompt.contains("QA-PACKAGE-123"))
        check("run: a later check receives evidence across step and player changes", rememberedRun.assistant.prompts.first { $0.contains("Step (a check: do not change anything): The order is listed\n") }?.contains("QA-PACKAGE-123") == true)
        check("run: account preparation is not retained as shared scenario evidence", !(rememberedRun.assistant.prompts.first { $0.contains("Step (an action): Add a product to the cart\n") } ?? "").contains("Completed steps in this branch"))
    }

    func checkBranchDataPreparation() {
        // Preparation and the first common step must see the selected branch's data, before any steps finish.
        let mapped = changed(localShop) { scenario in
            scenario.nodes[0].detail = "Data map: main order ORDER-MAIN; declined order ORDER-DECLINED. Use the order for the selected branch."
            scenario.nodes[2].condition = QACondition(kind: .data, establish: "Prepare ORDER-MAIN", verify: "ORDER-MAIN ready")
            scenario.nodes[5].condition = QACondition(kind: .data, establish: "Prepare ORDER-DECLINED", verify: "ORDER-DECLINED ready")
        }
        let mappedRun = runScenario(RunOptions(scenario: mapped, branches: [mainLine, declined], script: [
            "Bring about the condition": [move("click", "e1"), finished(), move("click", "e1"), finished()]
        ], prepare: { _, assistant in
            assistant.respond = { prompt in
                guard prompt.contains("Step (an action): Add a product to the cart\n") else { return nil }
                if prompt.contains("What you did so far in this step:") { return self.finished() }
                return self.move("fill", "e1", with: .init(text: prompt.contains("Active branch ID: \(self.declined)") ? "ORDER-DECLINED" : "ORDER-MAIN"))
            }
        }))
        let prepPrompts = mappedRun.assistant.prompts.filter { $0.contains("Step (an action): Bring about the condition\n") }
        let firstPrompts = mappedRun.assistant.prompts.filter { $0.contains("Step (an action): Add a product to the cart\n") }
        checkBranchDataPrompts(prepPrompts: prepPrompts, firstPrompts: firstPrompts)
        checkBranchDataActions(mappedRun: mappedRun, firstPrompts: firstPrompts)
        checkUnassignedCondition(mapped: mapped)
    }

    func checkBranchDataPrompts(prepPrompts: [String], firstPrompts: [String]) {
        check("run: preparation sees branch ID, path, initial data map and its condition before the first step", prepPrompts.contains { $0.contains("Active branch ID: \(declined)") && $0.contains("ORDER-DECLINED") && $0.contains("Data map:") && !$0.contains("Prepare ORDER-MAIN") })
        check("run: both first shared steps see their own branch and data map", firstPrompts.count == 4 && firstPrompts.contains { $0.contains("Active branch ID: \(mainLine)") && $0.contains("Prepare ORDER-MAIN") && !$0.contains("Prepare ORDER-DECLINED") } && firstPrompts.contains { $0.contains("Active branch ID: \(declined)") && $0.contains("Prepare ORDER-DECLINED") && !$0.contains("Prepare ORDER-MAIN") })
    }

    func checkBranchDataActions(mappedRun: RunSetup, firstPrompts: [String]) {
        let buyerDrivers = mappedRun.factory.drivers.filter { $0.request.actor?.id == "buyer" }
        check("run: each branch acts on its own order from the first common step", buyerDrivers.count == 2 && buyerDrivers[0].performed.contains { $0.text == "ORDER-MAIN" } && buyerDrivers[1].performed.contains { $0.text == "ORDER-DECLINED" })
        check("run: branch path is reference and future steps must not be executed", firstPrompts.allSatisfy { $0.contains("Execute ONLY the current task") && $0.contains("Do not execute future steps") && $0.contains("Ordered branch path (reference only)") })
        let declineDriver = mappedRun.factory.drivers.filter { $0.request.actor?.id == "buyer" }.last
        check("run: condition uses the signed-in player's existing driver and saved login", declineDriver?.request.login == localBuyer && declineDriver?.performed.contains(where: { $0.kind == .click }) == true && mappedRun.factory.drivers.filter { $0.request.actor?.id == "buyer" }.count == 2 && mappedRun.factory.driver(nil) == nil)
    }

    func checkUnassignedCondition(mapped: QAScenario) {
        let unassigned = changed(mapped) { $0.nodes[5].actor = nil }
        let unassignedRun = runScenario(RunOptions(scenario: unassigned, branches: [declined], script: ["Bring about the condition": [move("click", "e1"), finished()]]))
        check("run: a condition without an assigned player still uses the setup session", unassignedRun.factory.driver(nil)?.performed.contains(where: { $0.kind == .click }) == true)
    }

    func checkNativeRun() {
        let native = runScenario(RunOptions(scenario: nativeShop, script: okScript.merging(["Open the order list": [move("key", with: .init(text: "cmd+o")), finished()]]) { _, new in new }, saved: []))
        checkNativeRunDrivesTheApplication(native: native)
        checkNativeRunRefusals()
        checkWebRunStillUsesTheBrowser()
        checkNativeStartupPolicy()
        checkAttachedSessions()
    }

    func checkNativeRunDrivesTheApplication(native: RunSetup) {
        check("native run: a branch whose steps all hold passes", native.result?.verdict.outcome == .passed && native.result?.nodesMet == ["n1", "n2", "n3", "n4", "n5"])
        check("native run: each player's application is opened by its bundle identifier", native.factory.drivers.count == 2 && native.factory.drivers.allSatisfy { $0.opened == ["com.example.shop"] && $0.request.address == "com.example.shop" })
        check("native run: the assistant is told it drives a native application and sees a window, not a page", native.assistant.systems.allSatisfy { $0.contains("native macOS application") } && native.assistant.prompts.allSatisfy { $0.contains("Window now:") && !$0.contains("Page now:") })
    }

    func checkNativeRunRefusals() {
        check("native run: a browser action is not accepted, the turn is asked again", {
            let asked = runScenario(RunOptions(scenario: nativeShop, script: ["Add a product to the cart": [move("navigate", with: .init(url: "http://x")), move("click", "e1"), finished()]], saved: []))
            return asked.factory.driver("buyer")?.performed.map(\.kind) == [.click] && asked.result?.verdict.outcome == .passed
        }())
        check("native run: an environment with no application for it says where the problem is", {
            let missing = changed(nativeShop) { $0.targets[0].locations["shop"] = QALocation(url: "http://localhost:3000") }
            return !missing.problems().isEmpty
        }())
    }

    func checkWebRunStillUsesTheBrowser() {
        check("web run: still opens the web address and tells the assistant about a browser", passingRun.assistant.systems.allSatisfy { $0.contains("web application") } && passingRun.assistant.prompts.allSatisfy { $0.contains("Page now:") })
    }

    func checkNativeStartupPolicy() {
        let attachedData = try? QAStore.encoder.encode(nativeAttached)
        let attachedBack = attachedData.flatMap { try? QAStore.decoder.decode(QAScenario.self, from: $0) }
        check("native policy: old scenarios launch and explicit attachment round-trips", nativeShop.targets[0].locations["shop"]?.application?.effectiveStartupPolicy == .launch && attachedBack == nativeAttached)
        check("scenario conflict: unchanged file may be saved", !QAStore.scenarioChangedOnDisk(expected: nativeAttached, data: attachedData, exists: true))
        var fractional = nativeAttached; fractional.updated = Date(timeIntervalSince1970: 1_790_000_000.75)
        check("scenario conflict: the encoder's date precision does not cause a false conflict", !QAStore.scenarioChangedOnDisk(expected: fractional, data: try? QAStore.encoder.encode(fractional), exists: true))
        check("scenario conflict: external edits, unreadable data and deletion are preserved", QAStore.scenarioChangedOnDisk(expected: nativeShop, data: attachedData, exists: true) && QAStore.scenarioChangedOnDisk(expected: nativeShop, data: Data("bad".utf8), exists: true) && QAStore.scenarioChangedOnDisk(expected: nativeShop, data: nil, exists: false))
        check("scenario conflict: an already existing file is never treated as new", QAStore.scenarioChangedOnDisk(expected: nil, data: attachedData, exists: true))
        check("native policy: policy changes the approved plan fingerprint", QAPlanner.fingerprint(nativeShop, target: nativeShop.targets[0], branches: []) != QAPlanner.fingerprint(nativeAttached, target: nativeAttached.targets[0], branches: []))
    }

    func checkAttachedSessions() {
        var nativeKeep = QARunner.Config(); nativeKeep.keepSessions = true
        let attachedSessions = QARunSessions()
        let attached = runScenario(RunOptions(scenario: nativeAttached, branches: [mainLine, declined], config: nativeKeep, sessions: attachedSessions))
        check("native policy: sequential branches reuse one attached player", attached.factory.drivers.count == 1 && attached.factory.drivers.first?.request.startupPolicy == .attach)
        _ = runAsync { await attachedSessions.close() }
    }
}
