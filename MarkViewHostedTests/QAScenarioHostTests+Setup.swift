import Foundation
import os
import XCTest
@testable import MarkView

extension QAScenarioHostTests {
    func checkPreparation() {
        checkNativeSetupEvidence()
        checkNativeSetupScopes()
        checkNativeSetupFailures()
        checkBaselineRestore()
        checkBaselineFailures()
        checkManualBaselinePlan()
        checkManualBaselineRun()
        checkManualCondition()
        checkSignInAndLaunchFailures()
    }

    func checkNativeSetupEvidence() {
        // Baseline, sign-in, launch
        let nativeEvidenceRun = runScenario(RunOptions(scenario: nativeEvidenceScenario, script: ["Restore the baseline": [move("click", "e1"), move("click", "e1"), finished()], "Confirm: restore the baseline": [finished()]]))
        let nativeVerifier = nativeEvidenceRun.assistant.prompts.first { $0.contains("): Confirm: restore the baseline\n") } ?? ""
        check("native setup: verifier receives actual earlier observations and the current window separately", nativeVerifier.contains("Earlier observations from this same preparation") && nativeVerifier.contains("Observation 1:\nTitle: Page\nview x\n") && nativeVerifier.contains("Window now:") && nativeVerifier.contains("references are expired"))
        check("native setup: recorded observations do not leak into later scenario steps", nativeEvidenceRun.assistant.prompts.filter { !$0.contains("): Confirm: restore the baseline\n") }.allSatisfy { !$0.contains("Earlier observations from this same preparation") })
        let separateBranches = runScenario(RunOptions(scenario: nativeEvidenceScenario, branches: [mainLine, declined], saved: [], prepare: { factory, _ in factory.tagScopes = true }))
        let branchChecks = separateBranches.assistant.prompts.filter { $0.contains("): Confirm: restore the baseline\n") }
        check("native setup: two branches receive only their own preparation observations", branchChecks.count == 2 && branchChecks[0].contains("scope-0") && !branchChecks[1].contains("scope-0"))
    }

    func checkNativeSetupScopes() {
        let twoActors = changed(nativeEvidenceScenario) { $0.nodes[3].condition = QACondition(kind: .data, establish: "Prepare seller", verify: "Seller ready") }
        let actorRun = runScenario(RunOptions(scenario: twoActors, saved: [], prepare: { factory, _ in factory.tagScopes = true }))
        let actorVerifier = actorRun.assistant.prompts.first { $0.contains("): Confirm: bring about the condition\n") } ?? ""
        let sellerScope = actorRun.factory.driver("seller")?.scopeMarker ?? "missing seller"
        let baselineScope = actorRun.factory.driver(nil)?.scopeMarker ?? "missing baseline"
        check("native setup: a different actor sees only its own setup observations", sellerScope != baselineScope && actorVerifier.contains("Earlier observations from this same preparation") && actorVerifier.contains(sellerScope) && !actorVerifier.contains(baselineScope))
    }

    func checkNativeSetupFailures() {
        let nativeFailedSetup = runScenario(RunOptions(scenario: nativeEvidenceScenario, script: ["Restore the baseline": [stuck("Unable to inspect", "other")]]))
        check("native setup: failed preparation never runs a verifier", !nativeFailedSetup.assistant.asked("Confirm: restore the baseline"))
        let boundedNative = QAPreparationEvidence()
        for n in 0..<12 { boundedNative.record(QAObservation(address: "", title: "Page", snapshot: "frame-\(n)" + String(repeating:"x",count:9000))) }
        check("native setup: historical observations retain first and latest and have a strict bound", boundedNative.observations.count == 7 && boundedNative.observations.contains("[… other preparation observations omitted]") && boundedNative.observations.first?.contains("frame-0") == true && boundedNative.observations.last?.contains("frame-11") == true && boundedNative.observations.allSatisfy { $0.count < 8100 })
        check("native setup: independent scopes do not inherit evidence", QAPreparationEvidence().observations.isEmpty)
    }

    func checkBaselineRestore() {
        let reset = runScenario(RunOptions(scenario: withBaseline, script: ["Restore the baseline": [move("http", with: .init(url: "/api/reset", method: "POST")), finished()], "Confirm: restore the baseline": [finished()]]))
        check("run: the baseline is restored by a session of nobody's, with the person's words, before anything else", reset.factory.drivers.first?.request.actor == nil && reset.factory.drivers.first?.performed.map(\.kind) == [.http]
              && reset.assistant.prompts.first?.contains("POST /api/reset") == true && reset.result?.verdict.outcome == .passed)
        check("run: the baseline is confirmed with the person's other words", reset.assistant.prompts.contains { $0.contains("GET /api/orders is empty") })
        check("run: preparation is not counted as the person's effort", reset.result?.effort.interactions == 0)
    }

    func checkBaselineFailures() {
        let unreset = runScenario(RunOptions(scenario: withBaseline, script: ["Confirm: restore the baseline": [notMet("The list still has orders")]]))
        check("run: a baseline that is not confirmed blocks the check before any step", unreset.result?.verdict.outcome == .blocked && unreset.result?.verdict.blockReason == .baselineNotEstablished && !unreset.assistant.asked("Add a product to the cart") && unreset.result?.nodesMet.isEmpty == true)
        let unopened = runScenario(RunOptions(scenario: withBaseline, prepare: { factory, _ in factory.failFor = ["setup"] }))
        check("run: a baseline that cannot even open the application is a launch failure, not an unestablished baseline",
              unopened.result?.verdict.outcome == .blocked && unopened.result?.verdict.blockReason == .launchFailed && !unopened.assistant.asked("Add a product to the cart"))
        let lost = runScenario(RunOptions(scenario: withBaseline, script: ["Restore the baseline": [stuck("The server is down", "other")]]))
        check("run: a baseline that cannot be restored blocks the check", lost.result?.verdict.blockReason == .baselineNotEstablished && lost.result?.verdict.reason.hasPrefix("The server is down") == true && lost.result?.verdict.reason.contains("I restore it myself") == true)
    }

    func checkManualBaselinePlan() {
        // A baseline only a person can bring about (a snapshot restore): the run asks them and does not hand it to the page assistant.
        let manualPlan = QAPlanner.make({ var s = manualBaseline; s.clearSelection(); s.setSelected(mainLine, true); return s }(), targetID: "local", savedLogins: [localBuyer])
        check("manual: the plan lists the baseline as the person's own step and asks for their word on every target, local too",
              manualPlan.preparation.first { $0.id == "baseline:\(mainLine)" }?.manual == true && manualPlan.confirmations.first { $0.id == "baseline:\(mainLine)" }?.manual == true && manualPlan.target?.kind == .local)
        check("manual: a baseline the pages can restore needs no word on a local environment", QAPlanner.make({ var s = withBaseline; s.clearSelection(); s.setSelected(mainLine, true); return s }(), targetID: "local", savedLogins: [localBuyer]).confirmations.isEmpty)
        check("manual: a manual baseline needs no way to verify it, a page baseline still does", manualBaseline.problems().allSatisfy { $0.kind != .incompleteCondition } && !changed(manualBaseline) { $0.baseline?.manual = nil }.problems().filter { $0.kind == .incompleteCondition }.isEmpty)
        check("manual: the flag is part of what an approval covers", QAPlanner.fingerprint(manualBaseline, target: nil, branches: []) != QAPlanner.fingerprint(changed(manualBaseline) { $0.baseline?.manual = nil }, target: nil, branches: []))
        check("manual: a file written before the flag existed still loads", (try? QAStore.decoder.decode(QAScenario.self, from: QAStore.encoder.encode(withBaseline)))?.baseline?.manual == nil
              && (try? JSONDecoder().decode(QACondition.self, from: Data(#"{"kind":"state","establish":"a","verify":"b"}"#.utf8)))?.isManual == false)
    }

    func checkManualBaselineRun() {
        let manualRun = runScenario(RunOptions(scenario: manualBaseline, script: okScript))
        check("manual: the person is asked first and the run goes on when they say it is done", manualRun.asked == ["baseline:\(mainLine)"] && manualRun.result?.verdict.outcome == .passed)
        check("manual: the page assistant is never asked to restore it", !manualRun.assistant.asked("Restore the baseline") && !manualRun.assistant.asked("Confirm: restore the baseline") && !manualRun.assistant.prompts.contains { $0.contains("Restore the approved snapshot") })
        check("manual: the timeline says the person did it", manualRun.record.timeline.contains { $0.kind == .preparation && $0.text.hasPrefix("Baseline restored by the person") })
        let manualDeclined = runScenario(RunOptions(scenario: manualBaseline, script: okScript, confirm: false))
        check("manual: when they say no, the check is blocked before any step", manualDeclined.result?.verdict.outcome == .blocked && manualDeclined.result?.nodesMet.isEmpty == true && !manualDeclined.assistant.asked("Add a product to the cart"))
    }

    func checkManualCondition() {
        let manualCondition = changed(localShop) { s in
            s.nodes[s.nodes.firstIndex { $0.id == "f1" }!].condition = QACondition(kind: .state, establish: "Switch the payment gateway to its failing mode", verify: "", manual: true)
        }
        let manualConditionRun = runScenario(RunOptions(scenario: manualCondition, branches: [slow], script: [:]))
        check("manual: a condition only a person can set is asked, not tried by the page assistant", manualConditionRun.asked.contains("condition:\(slow):f1") && !manualConditionRun.assistant.asked("Bring about the condition") && manualConditionRun.assistant.prompts.contains { $0.contains("person handles this condition") })
    }

    func checkSignInAndLaunchFailures() {
        let refusedLogin = runScenario(RunOptions(script: ["Sign in as Buyer": [stuck("The password was refused", "loginFailed")]]))
        check("run: a refused sign-in blocks the check before any step", refusedLogin.result?.verdict.blockReason == .loginFailed && refusedLogin.result?.verdict.outcome == .blocked && !refusedLogin.assistant.asked("Add a product to the cart"))
        let noAccount = runScenario(RunOptions(script: ["Create a new test account for Seller and sign in": [stuck("Sign-up is closed", "other")]]))
        check("run: an account that cannot be created blocks the check", noAccount.result?.verdict.outcome == .blocked && noAccount.result?.verdict.reason == "Sign-up is closed")
        let noLaunch = runScenario(RunOptions(prepare: { factory, _ in factory.failFor = ["buyer"] }))
        check("run: an application that cannot be opened blocks the check as a launch failure, never as a pass", noLaunch.result?.verdict.blockReason == .launchFailed && noLaunch.result?.verdict.outcome == .blocked && noLaunch.result?.nodesMet.isEmpty == true)
        let noAddress = runScenario(RunOptions(scenario: changed(localShop) { $0.targets[0].locations = [:] }))
        check("run: an environment with no address for the application blocks the check", noAddress.result?.verdict.outcome == .blocked)
    }
}
