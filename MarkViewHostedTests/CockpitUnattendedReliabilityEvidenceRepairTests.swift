import Foundation
import MarkViewCore
import XCTest
@testable import MarkView

extension CockpitUnattendedReliabilityHostTests {
    func testPostFinalVerificationGathersReadOnlyEvidenceAndInvokesAuthorizedCIRepairWhilePreservingCompletedSteps() throws {
        try checkMissingEvidenceIsGatheredReadOnly()
        try checkRecoverableCIGapUsesAuthorizedRepair()
    }

    private func checkMissingEvidenceIsGatheredReadOnly() throws {
        // Scenario 1: Missing evidence at final verification triggers strictly read-only evidence gathering,
        // does not loop if already tried, and preserves completed steps & builds on recheck.
        let step1 = step("Implement feature", prerequisite: true)
        let step2 = step("Run test suite", prerequisite: true)
        let finalStep = step("Final verification", prerequisite: true)
        let evidencePlan = makePlan(steps: [step1, step2, finalStep], criteria: ["All checks pass"])
        let evidenceApproval = try XCTUnwrap(CockpitApproval(plan: evidencePlan, productionConfirmed: false))

        var evidenceRun = CockpitRun(plan: evidencePlan)
        let evidenceRunID = evidenceRun.id
        XCTAssertTrue(evidenceRun.start(approval: evidenceApproval, at: 0))
        XCTAssertTrue(evidenceRun.completeCurrent(.init(passed: true, detail: "Feature implemented", build: "b1")))
        XCTAssertTrue(evidenceRun.completeCurrent(.init(passed: true, detail: "Tests passed", build: "b2")))

        let missingEvidenceProgress = try checkGatherDecision(evidenceRun, finalStep: finalStep)
        checkEvidenceRecovery(&evidenceRun, progress: missingEvidenceProgress)
        let verifiedEvidenceProgress = CockpitProgress(
            passNumber: 2,
            activity: "Verified all criteria with fresh evidence",
            scenarioCoverage: [],
            bugs: [],
            fixes: [],
            latestChange: "",
            blockers: [],
            buildLogPath: nil,
            criteriaResults: [
                CockpitCriterionResult(criterion: "All checks pass", met: true, evidence: "Test log confirms 100% pass on build b2")
            ]
        )
        XCTAssertTrue(evidenceRun.recordProgress(verifiedEvidenceProgress, stepID: finalStep.id))
        XCTAssertTrue(evidenceRun.completeCurrent(.init(passed: true, detail: "Verified complete", build: "b2", progress: verifiedEvidenceProgress)))

        XCTAssertEqual(evidenceRun.id, evidenceRunID)
        XCTAssertEqual(evidenceRun.status, .finished)
        XCTAssertEqual(evidenceRun.completionVerdict.status, .succeeded)
        XCTAssertEqual(evidenceRun.steps[0].status, .passed)
        XCTAssertEqual(evidenceRun.steps[1].status, .passed)
        XCTAssertEqual(evidenceRun.results.first { $0.stepID == step1.id }?.build, "b1")
        XCTAssertEqual(evidenceRun.results.first { $0.stepID == step2.id }?.build, "b2")
    }

    private func checkGatherDecision(_ evidenceRun: CockpitRun, finalStep: CockpitStep) throws -> CockpitProgress {
        let missingEvidenceProgress = CockpitProgress(
            passNumber: 1,
            activity: "Evaluated criteria without attaching evidence",
            scenarioCoverage: [],
            bugs: [],
            fixes: [],
            latestChange: "",
            blockers: [],
            buildLogPath: nil,
            criteriaResults: [
                CockpitCriterionResult(criterion: "All checks pass", met: true, evidence: "")
            ]
        )
        let missingPreview = evidenceRun.previewingStepResult(
            stepID: finalStep.id,
            .init(passed: true,
            detail: "Verification ended without criterion evidence",
            build: "b2",
            progress: missingEvidenceProgress)
        )
        let missingVerdict = missingPreview.completionVerdict
        XCTAssertEqual(missingVerdict.status, .incomplete)
        XCTAssertFalse(missingVerdict.missingEvidence.isEmpty)

        let gatherDecision = CockpitCompletionVerifier.planPostVerification(CockpitPostVerificationRequest(
            run: missingPreview,
            finalStep: finalStep,
            verdict: missingVerdict,
            failure: CockpitFailureReport(detail: "Missing evidence for All checks pass", neededInput: nil, cause: .missingEvidence),
            attempts: CockpitAttemptBudget(used: 0, tried: [])
        ))
        guard case .gatherFreshEvidence(let gatherAssignment, let missingCriteria, _) = gatherDecision else {
            XCTFail("Expected gatherFreshEvidence for missing final evidence, got \(gatherDecision)")
            throw CockpitFixtureFailure("the expected outcome was not reached")
        }
        XCTAssertEqual(missingCriteria, ["All checks pass"])
        XCTAssertTrue(gatherAssignment.lowercased().contains("read-only"))

        // Loop guard: passing the same read-only assignment in triedRemedies must not repeat it endlessly.
        let repeatedGather = CockpitCompletionVerifier.planPostVerification(CockpitPostVerificationRequest(
            run: missingPreview,
            finalStep: finalStep,
            verdict: missingVerdict,
            failure: CockpitFailureReport(detail: "Missing evidence for All checks pass", neededInput: nil, cause: .missingEvidence),
            attempts: CockpitAttemptBudget(used: 1, tried: [gatherAssignment])
        ))
        guard case .pauseForOwner = repeatedGather else {
            XCTFail("Expected pauseForOwner when identical evidence-gathering remedy was already tried, got \(repeatedGather)")
            throw CockpitFixtureFailure("the expected outcome was not reached")
        }
        return missingEvidenceProgress
    }

    private func checkEvidenceRecovery(_ evidenceRun: inout CockpitRun, progress missingEvidenceProgress: CockpitProgress) {
        // Simulate read-only evidence recovery passing (recoveryAttempt: 1), then final verification recheck.
        XCTAssertTrue(evidenceRun.completeCurrent(
            .init(passed: false,
            detail: "Missing evidence for All checks pass",
            build: "b2",
            progress: missingEvidenceProgress,
            nextRecoveryPlanned: true,
            failureCause: .missingEvidence)
        ))
        XCTAssertEqual(evidenceRun.status, .running)
        XCTAssertTrue(evidenceRun.completeCurrent(
            .init(passed: true,
            detail: "Gathered read-only test log showing all checks passed on b2",
            build: "b2",
            recoveryAttempt: 1)
        ))
        XCTAssertEqual(evidenceRun.status, .running)
        XCTAssertEqual(evidenceRun.currentIndex, 2)
    }

    private func checkRecoverableCIGapUsesAuthorizedRepair() throws {
        // Scenario 2: Recoverable CI gap discovered at final verification invokes the already-authorized CI repair path.
        var repairControls = CockpitControls()
        repairControls.fixBugs = true
        let implStep = step("Implement change", prerequisite: true)
        let ciStep = step(
            "CI is green",
            prerequisite: true,
            kind: .checks,
            recovery: .ciRepair(branch: "feat/demo"),
            detail: StepDetail(assignment: "Check pull request CI status.", condition: "Every PR check passes.")
        )
        let ciFinalStep = step("Final verification", prerequisite: true, kind: .final)
        let ciPlan = makePlan(
            steps: [implStep, ciStep, ciFinalStep],
            controls: repairControls,
            criteria: ["Feature implemented", "CI checks pass"]
        )
        let ciApproval = try XCTUnwrap(CockpitApproval(plan: ciPlan, productionConfirmed: false))
        var ciRun = CockpitRun(plan: ciPlan)
        let ciRunID = ciRun.id
        XCTAssertTrue(ciRun.start(approval: ciApproval, at: 0))
        XCTAssertTrue(ciRun.completeCurrent(.init(passed: true, detail: "Implemented change", build: "sha-1")))
        XCTAssertTrue(ciRun.completeCurrent(.init(passed: true, detail: "Initial CI check ran", build: "sha-1")))

        let ciGapProgress = try checkAuthorizedRepairDecision(ciRun, ciStep: ciStep, finalStep: ciFinalStep)
        checkCIRepair(&ciRun, progress: ciGapProgress)
        let ciVerifiedProgress = CockpitProgress(
            passNumber: 2,
            activity: "Rechecked all criteria after CI repair",
            scenarioCoverage: [],
            bugs: [],
            fixes: [],
            latestChange: "",
            blockers: [],
            buildLogPath: nil,
            criteriaResults: [
                CockpitCriterionResult(criterion: "Feature implemented", met: true, evidence: "Commit sha-2 verified"),
                CockpitCriterionResult(criterion: "CI checks pass", met: true, evidence: "All PR checks green on sha-2")
            ]
        )
        XCTAssertTrue(ciRun.recordProgress(ciVerifiedProgress, stepID: ciFinalStep.id))
        XCTAssertTrue(ciRun.completeCurrent(.init(passed: true, detail: "Verified complete after CI repair", build: "sha-2", progress: ciVerifiedProgress)))

        XCTAssertEqual(ciRun.id, ciRunID)
        XCTAssertEqual(ciRun.status, .finished)
        XCTAssertEqual(ciRun.completionVerdict.status, .succeeded)
        XCTAssertEqual(ciRun.steps[0].status, .passed)
        XCTAssertEqual(ciRun.steps[1].status, .passed)
        XCTAssertEqual(ciRun.results.first { $0.stepID == implStep.id }?.build, "sha-1")
        XCTAssertEqual(ciRun.results.first { $0.stepID == ciStep.id }?.build, "sha-1")
    }

    private func checkAuthorizedRepairDecision(_ ciRun: CockpitRun, ciStep: CockpitStep, finalStep ciFinalStep: CockpitStep) throws -> CockpitProgress {
        let ciGapProgress = CockpitProgress(
            passNumber: 1,
            activity: "Found failing CI check during final verification",
            scenarioCoverage: [],
            bugs: [],
            fixes: [],
            latestChange: "",
            blockers: [],
            buildLogPath: nil,
            criteriaResults: [
                CockpitCriterionResult(criterion: "Feature implemented", met: true, evidence: "Commit sha-1 verified"),
                CockpitCriterionResult(criterion: "CI checks pass", met: false, evidence: "GitHub Actions lint check failed on feat/demo")
            ]
        )
        let ciPreview = ciRun.previewingStepResult(
            stepID: ciFinalStep.id,
            .init(passed: false,
            detail: "CI checks failed on feat/demo",
            build: "sha-1",
            progress: ciGapProgress,
            failureCause: .ciFailure)
        )
        let ciVerdict = ciPreview.completionVerdict
        let ciDecision = CockpitCompletionVerifier.planPostVerification(CockpitPostVerificationRequest(
            run: ciPreview,
            finalStep: ciFinalStep,
            verdict: ciVerdict,
            failure: CockpitFailureReport(detail: "CI checks failed on feat/demo", neededInput: nil, cause: .ciFailure),
            attempts: CockpitAttemptBudget(used: 0, tried: [])
        ))
        guard case .invokeAuthorizedRepair(let repairAssignment, let sourceStepID, _) = ciDecision else {
            XCTFail("Expected invokeAuthorizedRepair for recoverable CI gap, got \(ciDecision)")
            throw CockpitFixtureFailure("the expected outcome was not reached")
        }
        XCTAssertEqual(sourceStepID, ciStep.id)
        XCTAssertEqual(repairAssignment, ciStep.recovery?.trimmedAssignment)
        return ciGapProgress
    }

    private func checkCIRepair(_ ciRun: inout CockpitRun, progress ciGapProgress: CockpitProgress) {
        // Execute authorized CI repair (recoveryAttempt: 1) and recheck final verification in the same run.
        XCTAssertTrue(ciRun.completeCurrent(
            .init(passed: false,
            detail: "CI checks failed on feat/demo",
            build: "sha-1",
            progress: ciGapProgress,
            nextRecoveryPlanned: true,
            failureCause: .ciFailure)
        ))
        XCTAssertEqual(ciRun.status, .running)
        XCTAssertTrue(ciRun.completeCurrent(
            .init(passed: true,
            detail: "Repaired CI check on feat/demo and pushed sha-2",
            build: "sha-2",
            recoveryAttempt: 1)
        ))
        XCTAssertEqual(ciRun.status, .running)
    }
}
