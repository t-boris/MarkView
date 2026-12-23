import Foundation
import MarkViewCore
import XCTest
@testable import MarkView

/// An approved plan, the same plan with another agent, and the approval that allows substitutions.
private struct CockpitSubstitutionFixture {
    let approvedPlan: CockpitPlan
    let candidate: CockpitPlan
    let approval: CockpitApproval
}

extension CockpitUnattendedReliabilityHostTests {
    func testDelegatedSubstitutionValidatorEnforcesDelegationPermissionsCriteriaAndProductionQAGates() throws {
        var controls = CockpitControls()
        controls.fileBugs = false
        controls.fixBugs = false
        let s1 = step("Implement", prerequisite: true, detail: StepDetail(agent: "Codex"))
        let s2 = step("Verify", detail: StepDetail(agent: "Claude Code"))
        let approvedPlan = makePlan(steps: [s1, s2], controls: controls, criteria: ["Tests pass"])
        let candidate = CockpitRecoveryPlanner.substituteAgent(in: approvedPlan, stepIndex: 0, newAgent: "Claude Code")
        try checkRejectedWithoutDelegation(candidate, approvedPlan: approvedPlan)
        // With explicit delegation: valid equivalent substitute is accepted.
        let withDelegation = try XCTUnwrap(CockpitApproval(plan: approvedPlan, productionConfirmed: false, delegation: CockpitSubstitutionDelegation(allowed: true, maxSubstitutions: 2)))
        let substitution = CockpitSubstitutionFixture(approvedPlan: approvedPlan, candidate: candidate, approval: withDelegation)
        let newApproval = try acceptedSubstitution(substitution)
        checkWideningAndCriteriaChangesAreRejected(substitution)
        checkProductionQAChangeIsRejected(substitution)
        checkAppliedSubstitution(substitution, newApproval: newApproval, replaced: s2)
    }

    private func checkRejectedWithoutDelegation(_ candidate: CockpitPlan, approvedPlan: CockpitPlan) throws {
        // Without explicit delegation: rejected.
        let noDelegation = try XCTUnwrap(CockpitApproval(plan: approvedPlan, productionConfirmed: false, delegation: CockpitSubstitutionDelegation(allowed: false)))
        let rejectedNoDelegation = CockpitSubstitutionValidator.validate(CockpitSubstitutionProposal(
            candidate: candidate,
            approvedPlan: approvedPlan,
            approval: noDelegation,
            fromStepIndex: 0,
            reason: "Codex unavailable",
            evidence: "Binary missing",
            environment: env()
        ))
        XCTAssertEqual(rejectedNoDelegation, .failure(.delegationNotGranted))
    }

    private func acceptedSubstitution(_ fixture: CockpitSubstitutionFixture) throws -> CockpitApproval {
        let (approvedPlan, candidate, withDelegation) = (fixture.approvedPlan, fixture.candidate, fixture.approval)
        let accepted = CockpitSubstitutionValidator.validate(CockpitSubstitutionProposal(
            candidate: candidate,
            approvedPlan: approvedPlan,
            approval: withDelegation,
            fromStepIndex: 0,
            reason: "Codex unavailable",
            evidence: "Binary missing",
            environment: env()
        ))
        guard case .success(let newApproval) = accepted else {
            XCTFail("Expected valid equivalent substitution to pass: \(accepted)")
            throw CockpitFixtureFailure("the substitution was not accepted")
        }
        XCTAssertTrue(newApproval.permits(candidate))
        return newApproval
    }

    private func checkWideningAndCriteriaChangesAreRejected(_ fixture: CockpitSubstitutionFixture) {
        let (approvedPlan, candidate, withDelegation) = (fixture.approvedPlan, fixture.candidate, fixture.approval)
        // Widening permissions (enabling fileBugs) is rejected.
        var widened = candidate
        widened.controls.fileBugs = true
        let rejectedWiden = CockpitSubstitutionValidator.validate(CockpitSubstitutionProposal(
            candidate: widened,
            approvedPlan: approvedPlan,
            approval: withDelegation,
            fromStepIndex: 0,
            reason: "Enable bugs",
            evidence: "Needed",
            environment: env()
        ))
        guard case .failure(.permissionsWidened) = rejectedWiden else {
            return XCTFail("Expected permissionsWidened rejection, got \(rejectedWiden)")
        }

        // Changing completion criteria is rejected.
        var alteredCriteria = candidate
        alteredCriteria.successCriteria = ["Weaker check"]
        let rejectedCriteria = CockpitSubstitutionValidator.validate(CockpitSubstitutionProposal(
            candidate: alteredCriteria,
            approvedPlan: approvedPlan,
            approval: withDelegation,
            fromStepIndex: 0,
            reason: "Relax",
            evidence: "Too hard",
            environment: env()
        ))
        XCTAssertEqual(rejectedCriteria, .failure(.criteriaChanged))
    }

    private func checkProductionQAChangeIsRejected(_ fixture: CockpitSubstitutionFixture) {
        let (approvedPlan, candidate, withDelegation) = (fixture.approvedPlan, fixture.candidate, fixture.approval)
        // Introducing/altering production QA requires separate owner approval.
        var prodQA = candidate
        prodQA.productionQA = CockpitProductionQA(exactPlan: "Run prod", dataChangingActions: ["Delete"])
        let rejectedProdQA = CockpitSubstitutionValidator.validate(CockpitSubstitutionProposal(
            candidate: prodQA,
            approvedPlan: approvedPlan,
            approval: withDelegation,
            fromStepIndex: 0,
            reason: "Add prod QA",
            evidence: "Extra check",
            environment: env()
        ))
        guard case .failure(.qaOrProductionConfirmationRequired) = rejectedProdQA else {
            return XCTFail("Expected qaOrProductionConfirmationRequired rejection, got \(rejectedProdQA)")
        }
    }

    private func checkAppliedSubstitution(_ fixture: CockpitSubstitutionFixture, newApproval: CockpitApproval, replaced s2: CockpitStep) {
        let (approvedPlan, candidate, withDelegation) = (fixture.approvedPlan, fixture.candidate, fixture.approval)
        // Applying the accepted substitution records what changed and why in the same run, keeping prior results intact.
        var run = CockpitRun(plan: approvedPlan)
        XCTAssertTrue(run.start(approval: withDelegation, at: 0))
        XCTAssertTrue(run.completeCurrent(.init(passed: true, detail: "Step 1 done", build: "b1")))
        let record = CockpitSubstitutionRecord(
            at: Date(),
            replacedStepIDs: [s2.id],
            replacedStepTitles: [s2.title],
            newStepIDs: [candidate.steps[1].id],
            newStepTitles: [candidate.steps[1].title],
            reason: "Switched agent after outage",
            evidence: "CLI exited with status 1",
            fromStepIndex: 1,
            priorFingerprint: "old",
            newFingerprint: "new"
        )
        XCTAssertTrue(run.applyDelegatedSubstitution(.init(record: record, plan: candidate, approval: newApproval, step: 1, explanation: "Continuing at step 2 with substitute.")))
        XCTAssertEqual(run.substitutions?.count, 1)
        XCTAssertEqual(run.results.first?.plan, approvedPlan, "prior results keep original plan association")
        XCTAssertEqual(run.results.first?.build, "b1", "prior results keep original build association")
        XCTAssertEqual(run.steps[0].status, .passed, "supported prior step is preserved")
        XCTAssertTrue(run.events?.contains(where: { $0.kind == .substituted }) == true)
    }
}
