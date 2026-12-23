import Foundation
import os
import XCTest
@testable import MarkView

extension QAScenarioHostTests {
    func checkConditionsAndGate() {
        checkDataConditions()
        checkNetworkFaults()
        checkSeveralBranches()
        checkStoppedRun()
        checkRunApprovalGate()
        checkStoppedGateRefuses()
        checkRunRecordAndLateVerdict()
    }

    func checkDataConditions() {
        // Conditions
        let condition = runScenario(RunOptions(branches: [declined], script: ["Bring about the condition": [move("http", with: .init(url: "/api/decline-card", method: "POST")), finished()], "Confirm: bring about the condition": [finished()]]))
        check("run: a data condition is brought about by the person's words and then confirmed, before the steps", condition.result?.verdict.outcome == .passed
              && condition.assistant.prompts.contains { $0.contains("Use the decline test card") } && condition.assistant.prompts.contains { $0.contains("The card field holds the decline test card") })
        let unmet = runScenario(RunOptions(branches: [declined], script: ["Confirm: bring about the condition": [notMet("The card field is empty")]]))
        check("run: a condition that is not achieved leaves the branch uncovered, and no step ran", unmet.result?.verdict.outcome == .uncovered && unmet.result?.verdict.reason == "The card field is empty" && unmet.result?.nodesMet.isEmpty == true && !unmet.assistant.asked("Decline message"))
    }

    func checkNetworkFaults() {
        let delayed = runScenario(RunOptions(branches: [slow], prepare: { factory, _ in factory.hits = 1 }))
        check("run: a network fault is armed in the player's own session before the steps", delayed.factory.driver("buyer")?.armed == [QAFault(urlPattern: "/api/pay", mode: .delay, milliseconds: 8000)] && delayed.result?.verdict.outcome == .passed)
        let unhit = runScenario(RunOptions(branches: [slow], prepare: { factory, _ in factory.hits = 0 }))
        check("run: a fault that was never met leaves the branch uncovered, even though every step held", unhit.result?.verdict.outcome == .uncovered && unhit.result?.verdict.reason.contains("never met") == true && unhit.result?.nodesMet.count == 4)
        let unhitAndFailed = runScenario(RunOptions(branches: [slow], script: ["Waiting indicator": [notMet("No indicator")]], prepare: { factory, _ in factory.hits = 0 }))
        check("run: a step that fails is a failure, whether or not the fault was met", unhitAndFailed.result?.verdict.outcome == .failed)
        check("run: a branch with no fault arms nothing", passingRun.factory.drivers.allSatisfy { $0.armed.isEmpty })
    }

    func checkSeveralBranches() {
        // Several branches, and a stop
        let several = runScenario(RunOptions(branches: [mainLine, declined, slow], script: ["Confirmation is shown": [notMet("No confirmation")]], prepare: { factory, _ in factory.hits = 1 }))
        check("run: each branch is a check of its own, with its own outcome", several.record.results.map(\.verdict.outcome) == [.failed, .passed, .passed] && several.record.isFinished && several.record.selected == [mainLine, declined, slow])
        check("run: each branch starts from fresh sessions", several.factory.drivers.count == 4 && several.factory.drivers.allSatisfy(\.closed) && several.factory.drivers.allSatisfy { $0.opened.count == 1 })
        let isolatedContext = runScenario(RunOptions(branches: [mainLine, declined], script: ["Add a product to the cart": [finished("Only the first branch: QA-PACKAGE-first")]]))
        let newBranchPrompt = isolatedContext.assistant.prompts.last { $0.contains("Step (an action): Add a product to the cart\n") } ?? ""
        check("run: a new branch never inherits a previous branch's event or marker", !newBranchPrompt.isEmpty && !newBranchPrompt.contains("QA-PACKAGE-first") && !newBranchPrompt.contains("Completed steps in this branch"))
        check("run: the branches' counts are separate", several.record.results[0].steps.count == 3 && several.record.results[1].steps.count == 3)
    }

    func checkStoppedRun() {
        let stopped = runScenario(RunOptions(branches: [mainLine, declined, slow], prepare: { _, assistant in assistant.cancelOnCall = 4 }))
        check("run: stopping interrupts the branch in progress", stopped.record.results.first?.verdict.outcome == .interrupted && stopped.record.results.first?.verdict.interruption == .stoppedByUser)
        check("run: and leaves the ones not started uncovered, never failed", stopped.record.results.dropFirst().allSatisfy { $0.verdict.outcome == .uncovered && $0.verdict.reason.contains("stopped") } && stopped.record.isFinished)
        check("run: a stopped run still closes its sessions", stopped.factory.drivers.allSatisfy(\.closed))
        check("run: interrupted checks make bugs, uncovered ones do not", stopped.record.bugResults.count == 1)

        let abandoned = runScenario(RunOptions(branches: [mainLine, declined], prepare: { _, assistant in assistant.failure = CancellationError() }))
        check("run: a stop that reaches the assistant while the run's own task lives on still leaves the later branches uncovered",
              abandoned.record.results.first?.verdict.interruption == .stoppedByUser && abandoned.record.results.dropFirst().allSatisfy { $0.verdict.outcome == .uncovered })
    }

    func checkRunApprovalGate() {
        // The gate
        let prodScenario = shop()
        let prodBuyer = QALoginReference(host: "shop.example.com", username: "buyer@example.com")
        let unapproved = runScenario(RunOptions(scenario: prodScenario, target: "prod", saved: [prodBuyer], approve: false))
        check("run: nothing is touched before the plan is approved", unapproved.result?.verdict.blockReason == .approvalMissing && unapproved.result?.verdict.outcome == .blocked && unapproved.factory.drivers.isEmpty && unapproved.assistant.prompts.isEmpty)
        check("run: and the person is told it was the missing approval", unapproved.result?.verdict.reason == "The plan was not approved.")
        let production = runScenario(RunOptions(scenario: prodScenario, target: "prod", saved: [prodBuyer]))
        check("run: on production each action that may change data waits for a yes, in order, and once", production.asked == ["account:seller", "node:n2"] && production.result?.verdict.outcome == .passed)
        check("run: a yes is remembered by the gate", production.gate.confirmed == ["account:seller", "node:n2"])
        let declinedYes = runScenario(RunOptions(scenario: prodScenario, target: "prod", saved: [prodBuyer], confirm: false))
        check("run: without the yes the check is blocked as unapproved, and the account was never created", declinedYes.result?.verdict.blockReason == .approvalMissing && declinedYes.factory.drivers.allSatisfy { $0.request.actor?.id != "seller" } && !declinedYes.assistant.prompts.contains { $0.contains("Create a new test account") })
    }

    func checkStoppedGateRefuses() {
        check("run: a gate that was stopped refuses everything", { () -> Bool in
        let plan = QAPlanner.make(changed(localShop) { $0.clearSelection(); $0.setSelected(mainLine, true) }, targetID: "local", savedLogins: [localBuyer])
        var gate = QAGate(plan: plan)
        gate.approve(acknowledgedProduction: true)
        gate.stop()
        let factory = FakeFactory()
        let runner = QARunner(job: QARunJob(id: "r2", scenario: changed(localShop) { $0.clearSelection(); $0.setSelected(mainLine, true) }, plan: plan, gate: gate),
                              services: QARunServices(factory: factory, assistant: ScriptedAssistant(), confirm: { _ in true }))
        let record = try? runAsync { await runner.run() }.get()
        return record?.results.first?.verdict.blockReason == .approvalMissing && factory.drivers.isEmpty
        }())
    }

    func checkRunRecordAndLateVerdict() {
        // The record
        let stored = try? QAStore.decoder.decode(QARunRecord.self, from: QAStore.encoder.encode(passingRun.record))
        check("run: the record, its counts and its timeline survive being saved", stored == passingRun.record && stored?.results.first?.effort.clicks == 2 && stored?.timeline.isEmpty == false)

        // The machine's late verdict
        var machine = QACheckMachine(conditionRequired: false)
        machine.apply(.baselineEstablished)
        machine.apply(.nodeMet("n1"))
        machine.apply(.conditionNotAchieved("The fault was never met"))
        check("machine: a condition that cannot be confirmed before the steps may be found unmet after them", machine.verdict?.outcome == .uncovered && machine.nodesMet == ["n1"])
        machine.apply(.nodeMet("n2"))
        check("machine: and then nothing more is taken", machine.nodesMet == ["n1"] && machine.ignored.count == 1)

        // Copying a scenario, starting one from another, and the material attached to a new one
    }
}
