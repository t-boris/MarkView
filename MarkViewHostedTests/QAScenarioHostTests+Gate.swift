import Foundation
import os
import XCTest
@testable import MarkView

extension QAScenarioHostTests {
    func checkGate() {
        checkGateApproval()
        checkGateAfterApproval()
        checkProductionGate()
        checkGateAfterPlanChange()
        checkGateStop()
    }

    func checkGateApproval() {
        // The gate
        var gate = QAGate(plan: local)
        check("gate: nothing is allowed before the approval", gate.state == .needsApproval && !gate.canPrepare && gate.decision(for: "login:buyer") == .refused("The plan is not approved."))
        var unsound = QAGate(plan: plan(localAll, nil))
        check("gate: a plan with blocking problems cannot be approved", !unsound.approve(acknowledgedProduction: true) && unsound.state == .needsApproval && !unsound.canPrepare)
    }

    func checkGateAfterApproval() {
        var gate = QAGate(plan: local)
        check("gate: approval opens preparation and records when", gate.approve(acknowledgedProduction: false, at: now) && gate.canPrepare && gate.approvedAt == now && gate.approvedFingerprint == base)
        check("gate: outside production everything is then allowed", gate.decision(for: "login:buyer") == .allowed && gate.decision(for: "node:n2") == .allowed && gate.decision(for: "account:seller") == .allowed)
    }

    func checkProductionGate() {
        var prod = QAGate(plan: production)
        check("gate: a production plan is not approved without the person acknowledging it", !prod.approve(acknowledgedProduction: false) && prod.state == .needsApproval && prod.approve(acknowledgedProduction: true) && prod.canPrepare)
        if case .needsConfirmation(let first) = prod.decision(for: "node:n2") { check("gate: an action that changes data waits for a yes", first.id == "node:n2") } else { check("gate: an action that changes data waits for a yes", false) }
        check("gate: a read-only action and a check do not", prod.decision(for: "node:n1") == .allowed && prod.decision(for: "node:n3") == .allowed)
        checkProductionYes(&prod)
    }

    func checkProductionYes(_ prod: inout QAGate) {
        prod.confirm("node:n2")
        check("gate: a yes is for that one thing", prod.decision(for: "node:n2") == .allowed && { if case .needsConfirmation = prod.decision(for: "node:a1") { return true } else { return false } }())
        prod.confirm("node:bogus")
        check("gate: a yes to something that is not asked is ignored", !prod.confirmed.contains("node:bogus"))
        prod.confirmAllRemaining()
        check("gate: one answer to the whole list", production.confirmations.allSatisfy { prod.decision(for: $0.id) == .allowed })
    }

    func checkGateAfterPlanChange() {
        // A change after the approval
        var edited = QAGate(plan: production)
        edited.approve(acknowledgedProduction: true); edited.confirm("node:n2")
        edited.update(plan: plan(changed(all) { $0.nodes[1].detail = "Pay with the real card" }, "prod"))
        check("gate: a plan that changed has to be approved again, and the earlier yes is forgotten", edited.state == .needsApproval && !edited.canPrepare && edited.confirmed.isEmpty && edited.approvedAt == nil && edited.decision(for: "node:n2") == .refused("The plan is not approved."))
        var relabelled = QAGate(plan: production)
        relabelled.approve(acknowledgedProduction: true); relabelled.confirm("node:n2")
        relabelled.update(plan: plan(changed(all) { $0.nodes[1].title = "Pay by card" }, "prod"))
        check("gate: a new title is not a new plan", relabelled.canPrepare && relabelled.confirmed == ["node:n2"] && relabelled.plan.confirmations.first { $0.id == "node:n2" }?.title == "Pay by card")
        edited.update(plan: production)
        check("gate: the old plan back does not bring the old approval back", edited.state == .needsApproval)
    }

    func checkGateStop() {
        // Stop
        var stopped = QAGate(plan: local)
        stopped.approve(acknowledgedProduction: false)
        stopped.stop()
        check("gate: a stopped run allows nothing", stopped.isStopped && !stopped.canPrepare && stopped.decision(for: "login:buyer") == .refused("The run was stopped."))
        check("gate: and cannot be approved or revived", !stopped.approve(acknowledgedProduction: true) && { stopped.update(plan: plan(localAll)); stopped.confirmAllRemaining(); return stopped.isStopped }())
        var stoppedProduction = QAGate(plan: production)
        stoppedProduction.approve(acknowledgedProduction: true)
        stoppedProduction.stop()
        stoppedProduction.confirm("node:n2")
        stoppedProduction.confirmAllRemaining()
        check("gate: a stopped run takes no yes either", stoppedProduction.confirmed.isEmpty && stoppedProduction.decision(for: "node:n2") == .refused("The run was stopped."))
    }
}
