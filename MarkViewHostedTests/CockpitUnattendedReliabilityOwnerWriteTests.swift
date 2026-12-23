import Foundation
import MarkViewCore
import XCTest
@testable import MarkView

struct CockpitExportRunFixture {
    let s1: CockpitStep
    let s2: CockpitStep
    let s3: CockpitStep
    let plan: CockpitPlan
    let approval: CockpitApproval
    var run: CockpitRun
}

/// What the verifier concluded about the unmet criterion and the write it asks the owner to approve.
struct CockpitWriteGate {
    let progress: CockpitProgress
    let preview: CockpitRun
    let verdict: CockpitCompletionVerdict
    let request: CockpitPendingWriteRequest
}

extension CockpitUnattendedReliabilityHostTests {
    func testPostFinalVerificationGatesNewWriteWithOwnerApprovalAndResumesSameRunPreservingState() throws {
        var fixture = try makeExportRun()
        let originalRunID = fixture.run.id
        let gate = try checkWriteApprovalIsRequested(fixture)
        try checkRunPausesForApproval(&fixture.run, finalStep: fixture.s3, gate: gate)
        try checkApprovedWriteResumesTheRun(&fixture, id: originalRunID)
        try checkVerifiedFinish(&fixture.run, finalStep: fixture.s3, id: originalRunID)

        // AC 8 handoff triggers: exhausted time limit, exhausted fix cycle limit, exhausted attempt budget, and unknown side effects.
        checkExhaustedLimitsPauseAfterVerification(fixture, gate: gate)
        checkUnknownSideEffectsPause(fixture, gate: gate)
        checkExhaustedLimitsPauseInDiagnosis(fixture)
        try checkUnknownSideEffectsHandoff(fixture)
    }

    private func makeExportRun() throws -> CockpitExportRunFixture {
        let s1 = step("Implement export UI", prerequisite: true, detail: StepDetail(agent: "Codex"))
        let s2 = step("Run UI smoke check", prerequisite: true, detail: StepDetail(agent: "Codex"))
        let s3 = step("Final verification", prerequisite: true, detail: StepDetail(agent: "Claude Code"))
        let plan = makePlan(
            steps: [s1, s2, s3],
            criteria: ["Export UI renders", "Export button persists JSON"]
        )
        let approval = try XCTUnwrap(CockpitApproval(plan: plan, productionConfirmed: false))

        var run = CockpitRun(plan: plan)
        XCTAssertTrue(run.start(approval: approval, at: 0))
        XCTAssertTrue(run.completeCurrent(.init(passed: true, detail: "Export UI built", build: "b1")))
        XCTAssertTrue(run.completeCurrent(.init(passed: true, detail: "Smoke check passed", build: "b2")))
        return CockpitExportRunFixture(s1: s1, s2: s2, s3: s3, plan: plan, approval: approval, run: run)
    }

    private func checkWriteApprovalIsRequested(_ fixture: CockpitExportRunFixture) throws -> CockpitWriteGate {
        let (s3, run) = (fixture.s3, fixture.run)
        let unmetProgress = CockpitProgress(
            passNumber: 1,
            activity: "Checked export criteria",
            scenarioCoverage: [],
            bugs: [],
            fixes: [],
            latestChange: "",
            blockers: [],
            buildLogPath: nil,
            criteriaResults: [
                CockpitCriterionResult(criterion: "Export UI renders", met: true, evidence: "UI snapshot clean on b2"),
                CockpitCriterionResult(criterion: "Export button persists JSON", met: false, evidence: "Export button did not write JSON file")
            ]
        )
        let preview = run.previewingStepResult(
            stepID: s3.id,
            .init(passed: false,
            detail: "Export button does not persist JSON",
            build: "b2",
            progress: unmetProgress)
        )
        let verdict = preview.completionVerdict
        let decision = CockpitCompletionVerifier.planPostVerification(CockpitPostVerificationRequest(
            run: preview,
            finalStep: s3,
            verdict: verdict,
            failure: CockpitFailureReport(detail: "Export button does not persist JSON", neededInput: nil),
            attempts: CockpitAttemptBudget(used: 0)
        ))
        guard case .requestOwnerWriteApproval(let proposedAction, let missingCriteria, let reason) = decision else {
            XCTFail("Expected requestOwnerWriteApproval for unmet criterion without authorized repair, got \(decision)")
            throw CockpitFixtureFailure("no owner write approval was requested")
        }
        XCTAssertFalse(proposedAction.isEmpty)
        XCTAssertTrue(missingCriteria.contains("Export button persists JSON"))
        XCTAssertFalse(reason.isEmpty)
        let request = CockpitPendingWriteRequest(missingCriteria: missingCriteria, proposedAction: proposedAction, reason: reason)
        return CockpitWriteGate(progress: unmetProgress, preview: preview, verdict: verdict, request: request)
    }

    private func checkRunPausesForApproval(_ run: inout CockpitRun, finalStep s3: CockpitStep, gate: CockpitWriteGate) throws {
        let unmetProgress = gate.progress
        let (proposedAction, missingCriteria, reason) = (gate.request.proposedAction, gate.request.missingCriteria, gate.request.reason)
        // Pause the run with pendingWriteApproval rather than auto-writing or finishing incomplete.
        let pendingWrite = CockpitPendingWriteApproval(
            stepID: s3.id,
            missingCriteria: missingCriteria,
            proposedAction: proposedAction,
            reason: reason
        )
        run.setPendingWriteApproval(pendingWrite)
        XCTAssertTrue(run.recordProgress(unmetProgress, stepID: s3.id))
        XCTAssertTrue(run.completeCurrent(
            .init(passed: false,
            detail: "Owner approval required before writing JSON export fix",
            build: "b2",
            progress: unmetProgress,
            pauseForOwner: true)
        ))

        XCTAssertEqual(run.status, .paused, "Run must pause for owner approval rather than finishing")
        let handoff = run.effectivePauseHandoff
        XCTAssertEqual(handoff.cause, .needsApproval)
        XCTAssertTrue(handoff.recommendedActions.contains(.approveWriteAction))
        XCTAssertEqual(handoff.preservedPassedSteps, 2)
        XCTAssertFalse(handoff.externalAuthorizationRequired)
    }

    private func checkApprovedWriteResumesTheRun(_ fixture: inout CockpitExportRunFixture, id originalRunID: UUID) throws {
        let (s1, s2, s3, plan) = (fixture.s1, fixture.s2, fixture.s3, fixture.plan)
        var run = fixture.run
        defer { fixture.run = run }
        // Owner approves the new write action; revised plan inserts the approved write step before read-only final verification.
        run.decidePendingWriteApproval(approved: true)
        let approvedWrite = try XCTUnwrap(run.pendingWriteApproval)
        XCTAssertEqual(approvedWrite.approved, true)

        let revisedPlan = CockpitCompletionVerifier.revisedPlanForApprovedWrite(
            plan: run.plan,
            approvedWrite: approvedWrite,
            finalStepIndex: 2
        )
        XCTAssertEqual(revisedPlan.steps.count, 4)
        XCTAssertEqual(revisedPlan.steps[0].id, s1.id)
        XCTAssertEqual(revisedPlan.steps[1].id, s2.id)
        XCTAssertEqual(revisedPlan.steps[2].ownerApprovedWrite, true)
        XCTAssertEqual(revisedPlan.steps[3].id, s3.id)

        let revisedApproval = try XCTUnwrap(CockpitApproval(plan: revisedPlan, productionConfirmed: false))
        let priorResultCount = run.results.count
        XCTAssertTrue(run.resumeWithApprovedWrite(
            plan: revisedPlan,
            approval: revisedApproval,
            at: 2,
            actionSummary: approvedWrite.proposedAction
        ))

        XCTAssertEqual(run.id, originalRunID, "Resuming after owner write approval must keep the exact same run ID")
        XCTAssertEqual(run.results.count, priorResultCount, "All prior step results must be retained")
        XCTAssertEqual(run.results[0].plan, plan)
        XCTAssertEqual(run.results[0].build, "b1")
        XCTAssertEqual(run.results[1].plan, plan)
        XCTAssertEqual(run.results[1].build, "b2")
        XCTAssertEqual(run.steps[0].status, .passed)
        XCTAssertEqual(run.steps[1].status, .passed)
        XCTAssertEqual(run.steps[2].status, .running)
        XCTAssertEqual(run.steps[3].status, .waiting)
        XCTAssertNil(run.pendingWriteApproval)
    }

    private func checkVerifiedFinish(_ run: inout CockpitRun, finalStep s3: CockpitStep, id originalRunID: UUID) throws {
        // Complete the approved write step and re-run read-only final verification.
        XCTAssertTrue(run.completeCurrent(.init(passed: true, detail: "Implemented JSON persistence for Export button", build: "b3")))
        XCTAssertEqual(run.currentIndex, 3)
        XCTAssertEqual(run.steps[2].status, .passed)
        XCTAssertEqual(run.steps[3].status, .running)

        let finalVerifiedProgress = CockpitProgress(
            passNumber: 2,
            activity: "Re-verified all criteria after owner-approved write",
            scenarioCoverage: [],
            bugs: [],
            fixes: [],
            latestChange: "",
            blockers: [],
            buildLogPath: nil,
            criteriaResults: [
                CockpitCriterionResult(criterion: "Export UI renders", met: true, evidence: "UI snapshot clean on b3"),
                CockpitCriterionResult(criterion: "Export button persists JSON", met: true, evidence: "Exported JSON verified on disk on b3")
            ]
        )
        XCTAssertTrue(run.recordProgress(finalVerifiedProgress, stepID: s3.id))
        XCTAssertTrue(run.completeCurrent(.init(passed: true, detail: "Verified complete", build: "b3", progress: finalVerifiedProgress)))

        XCTAssertEqual(run.id, originalRunID)
        XCTAssertEqual(run.status, .finished)
        XCTAssertEqual(run.completionVerdict.status, .succeeded)
        XCTAssertEqual(run.steps.map(\.status), [.passed, .passed, .passed, .passed])
    }
}
