import Foundation
import os
import XCTest
@testable import MarkView

extension QAScenarioHostTests {
    func checkPlan() throws {
        checkPlanBranchesAndPlayers()
        checkPlanPreparationSteps()
        checkCockpitReviewBinding()
        checkCockpitExactPlan()
        try checkCockpitFingerprint()
        checkProductionConfirmations()
        checkBlockingPlanProblems()
        checkPlanEnvironmentProblems()
        checkPlanBaseline()
        checkFingerprintChanges()
        checkFingerprintIgnores()
    }

    func checkPlanBranchesAndPlayers() {
        // The plan
        let local = plan(localAll)
        check("plan: three branches against a local environment can be approved", local.canBeApproved && local.problems.filter(\.blocks).isEmpty && Set(local.branches.map(\.id)) == [main, slow, declined])
        check("plan: the players the branches use sign in or get a test account", ids(local.preparation).isSuperset(of: ["login:buyer", "account:seller"]))
    }

    func checkPlanPreparationSteps() {
        check("plan: each condition is a step of its branch; a network fault is brought about by the run itself",
              ids(local.preparation).isSuperset(of: ["condition:\(slow):f1", "condition:\(declined):a1"]) &&
              local.preparation.first { $0.id == "condition:\(slow):f1" }?.automated == true && local.preparation.first { $0.id == "condition:\(declined):a1" }?.automated == false)
        check("plan: a delay does not change data, a data condition may", local.preparation.first { $0.id == "condition:\(slow):f1" }?.changesData == .no && local.preparation.first { $0.id == "condition:\(declined):a1" }?.changesData == .unknown)
        check("plan: a created account changes data, a sign-in does not", local.preparation.first { $0.id == "account:seller" }?.changesData == .yes && local.preparation.first { $0.id == "login:buyer" }?.changesData == .no)
        check("plan: nothing needs a yes of its own outside production", local.confirmations.isEmpty && !local.isProduction)
        check("plan: only the players of the chosen branches are prepared", !ids(plan(declinedOnly).preparation).contains("account:seller") && ids(plan(declinedOnly).preparation).contains("login:buyer"))
    }

    func checkCockpitReviewBinding() {
        // Production
        let production = plan(all, "prod")
        check("cockpit QA: review binds the exact scenario, target and production actions", cockpitReview.fingerprint == production.fingerprint && cockpitReview.production && cockpitReview.productionConfirmationRequired && cockpitReview.exactPlan.contains("\"targetID\" : \"prod\"") && cockpitReview.dataChangingActions.count == production.confirmations.count)
    }

    func checkCockpitExactPlan() {
        // The plan screen draws the approved text: it must decode to what was reviewed.
        let drawn = CockpitQAPresented(exactPlan: cockpitReview.exactPlan)
        check("cockpit QA: the exact plan decodes to the structure the plan screen draws",
              drawn != nil && drawn?.scenario == all && drawn?.targetID == "prod" && drawn?.selectedBranches == production.branches.map(\.id)
              && drawn?.preparation.map(\.id) == production.preparation.map(\.id) && drawn?.confirmations.map(\.id) == production.confirmations.map(\.id))
        check("cockpit QA: text that is not an exact plan does not decode", CockpitQAPresented(exactPlan: "{}") == nil && CockpitQAPresented(exactPlan: "not json") == nil)
    }

    func checkCockpitFingerprint() throws {
        let changedQA = changed(all) { $0.nodes[0].title += " changed"; $0.nodes[0].detail += " changed" }
        let changedReview = try! CockpitQAReviewBuilder.make(scenario: changedQA, targetID: "prod", savedLogins: [buyer, localBuyer])
        check("cockpit QA: changing executable work changes the reviewed fingerprint", cockpitReview.fingerprint != changedReview.fingerprint)
        check("cockpit QA: a blocked target cannot be reviewed", (try? CockpitQAReviewBuilder.make(scenario: all, targetID: "ghost", savedLogins: [buyer, localBuyer])) == nil)
    }

    func checkProductionConfirmations() {
        check("plan: production is approvable once its logins match", production.isProduction && production.canBeApproved)
        check("plan: on production every action that may change data needs a yes, a check never does, a read-only action neither",
              Set(production.confirmations.map(\.id)) == ["account:seller", "condition:\(declined):a1", "node:n2", "node:a1", "node:f1"])
        check("plan: a confirmation says why", production.confirmations.allSatisfy { !$0.reason.isEmpty && !$0.title.isEmpty })
        check("plan: a baseline reset on production needs a yes for each branch", Set(plan(changed(all) { $0.baseline = QACondition(kind: .state, establish: "Reset", verify: "Empty") }, "prod").confirmations.map(\.id)).isSuperset(of: ["baseline:\(main)", "baseline:\(slow)", "baseline:\(declined)"]))
    }

    func checkBlockingPlanProblems() {
        // What blocks and what only warns
        check("plan: no environment chosen", problems(plan(localAll, nil)).contains(.noTarget) && !plan(localAll, nil).canBeApproved)
        check("plan: an environment that is not in the scenario", problems(plan(localAll, "ghost")).contains(.unknownTarget) && !plan(localAll, "ghost").canBeApproved)
        check("plan: a scenario without environments", problems(plan(changed(localAll) { $0.targets = [] })).contains(.noTarget))
        check("plan: no branch chosen", problems(plan(changed(localAll) { $0.clearSelection() })).contains(.noBranch) && !plan(changed(localAll) { $0.clearSelection() }).canBeApproved)
        check("plan: a saved login is required", problems(plan(localAll, saved: [])).contains(.loginNotSaved) && !plan(localAll, saved: []).canBeApproved)
        check("plan: a login of another host is refused", problems(plan(all)).contains(.loginHostMismatch) && !plan(all).canBeApproved)
        check("plan: the host is compared as the browser's passwords do", !problems(plan(changed(all) { $0.actors[0].login = QALoginReference(host: "WWW.Shop.Example.com", username: "buyer@example.com") }, "prod", saved: [QALoginReference(host: "WWW.Shop.Example.com", username: "buyer@example.com")])).contains(.loginHostMismatch))
        let anonymous = plan(changed(localAll) { $0.actors[1].createTestAccount = false })
        check("plan: a player without access only warns", problems(anonymous).contains(.actorWithoutAccess) && anonymous.canBeApproved && anonymous.problems.first { $0.kind == .actorWithoutAccess }?.blocks == false)
    }

    func checkPlanEnvironmentProblems() {
        check("plan: an unfinished environment that was not chosen does not block", changed(localAll) { $0.targets[1].locations["shop"]?.url = "nonsense" }.problems().contains { $0.kind == .incompleteTarget } && plan(changed(localAll) { $0.targets[1].locations["shop"]?.url = "nonsense" }).canBeApproved)
        check("plan: the chosen one does block", problems(plan(changed(localAll) { $0.targets[0].locations["shop"]?.url = "nonsense" })).contains(.targetIncomplete) && !plan(changed(localAll) { $0.targets[0].locations["shop"]?.url = "nonsense" }).canBeApproved)
        check("plan: an unsound scenario blocks", problems(plan(changed(localAll) { $0.edges.removeAll { $0.to == "n5" } })).contains(.scenarioUnsound) && !plan(changed(localAll) { $0.edges.removeAll { $0.to == "n5" } }).canBeApproved)
    }

    func checkPlanBaseline() {
        check("plan: checks that change data with no baseline only warn, and only when there are several", problems(local).contains(.noBaseline) && local.canBeApproved && !problems(plan(declinedOnly)).contains(.noBaseline))
        let withBaseline = plan(changed(localAll) { $0.baseline = QACondition(kind: .state, establish: "Reset the demo data", verify: "No requests") })
        check("plan: a baseline is a step of each branch and ends the warning", !problems(withBaseline).contains(.noBaseline) && ids(withBaseline.preparation).isSuperset(of: ["baseline:\(main)", "baseline:\(slow)", "baseline:\(declined)"]))
        check("plan: an unfinished baseline is a problem of the scenario", changed(localAll) { $0.baseline = QACondition(kind: .state, establish: "", verify: "x") }.problems().contains { $0.kind == .incompleteCondition && $0.subject == "baseline" })
        check("plan: a baseline is kept in the file", (try? QAStore.decoder.decode(QAScenario.self, from: QAStore.encoder.encode(changed(localAll) { $0.baseline = QACondition(kind: .state, establish: "a", verify: "b") })))?.baseline?.establish == "a")
    }

    func checkFingerprintChanges() {
        check("fingerprint: the same plan has the same one", plan(localAll).fingerprint == base && base.count == 64)
        check("fingerprint: a step's text decides what the run does", fp { $0.nodes[0].detail = "Open the other shop" } != base)
        check("fingerprint: whether a step changes data", fp { $0.nodes[0].changesData = .yes } != base)
        check("fingerprint: a new step", fp { _ = $0.addNode(.action, title: "More", after: "n5") } != base)
        check("fingerprint: a connection", fp { $0.disconnect("n1", "a1") } != base)
        check("fingerprint: who signs in", fp { $0.actors[0].login?.username = "other" } != base)
        check("fingerprint: the chosen branches", fp { $0.setSelected(slow, false) } != base)
        check("fingerprint: where the chosen environment is", fp { $0.targets[0].locations["shop"]?.url = "http://localhost:3999" } != base)
        check("fingerprint: the baseline", fp { $0.baseline = QACondition(kind: .state, establish: "Reset", verify: "Empty") } != base)
        check("fingerprint: the condition of a branch", fp { $0.nodes[7].condition?.fault?.milliseconds = 9000 } != base)
    }

    func checkFingerprintIgnores() {
        check("fingerprint: a title is only a label", fp { $0.nodes[0].title = "Another title" } == base)
        check("fingerprint: so are the goal, the name of a player and the review text", fp { $0.goal = "Something else"; $0.title = "Else"; $0.actors[0].name = "Someone"; $0.apps[0].requirements = "New text" } == base)
        check("fingerprint: another environment does not count", fp { $0.targets[1].locations["shop"]?.url = "https://other.example.com" } == base)
        check("fingerprint: nor does the date", fp { $0.updated = now.addingTimeInterval(9999) } == base)
        check("fingerprint: nor the order the branches were chosen in", plan(changed(localAll) { $0.selected = Array($0.selected.reversed()) }).fingerprint == base)
        check("fingerprint: another environment is another plan", plan(localAll, "prod").fingerprint != base)
    }
}
