import Foundation
import MarkViewCore
import XCTest
@testable import MarkView

extension CockpitUnattendedReliabilityHostTests {
    // MARK: REQ-005 — Verify completion (DEC-030)

    func testVerifiedRecoveryAfterContinuingIndependentWorkFinishesSuccessfullyAndRetainsHistory() throws {
        let qa = step("Discovery QA", prerequisite: false)
        let independent = step("Docs audit", prerequisite: false)
        let fix = step("Fix QA finding", prerequisite: false)
        let finalCheck = step("Final verification", prerequisite: true)
        let plan = makePlan(steps: [qa, independent, fix, finalCheck], criteria: ["Checkout works", "Docs accurate"])
        let approval = try XCTUnwrap(CockpitApproval(plan: plan, productionConfirmed: false))

        var run = CockpitRun(plan: plan)
        XCTAssertTrue(run.start(approval: approval, at: 0))

        // Step 1 fails (non-prerequisite), run records failure and continues independent work (Step 2).
        let qaProgress = CockpitProgress(passNumber: 1, activity: "QA failed", scenarioCoverage: [], bugs: ["BUG-901"], fixes: [], latestChange: "", blockers: [], buildLogPath: nil)
        XCTAssertTrue(run.completeCurrent(.init(passed: false, detail: "Checkout failed: BUG-901", build: "b1", progress: qaProgress, continuedAfterFailure: true)))
        XCTAssertTrue(run.completeCurrent(.init(passed: true, detail: "Docs audited", build: "b1")))
        XCTAssertTrue(run.completeCurrent(.init(passed: true, detail: "Fixed BUG-901", build: "b2")))

        // Final verification confirms all criteria with evidence AND explicitly confirms resolution of Step 1 / BUG-901.
        let finalProgress = CockpitProgress(
            passNumber: 1,
            activity: "All criteria verified",
            scenarioCoverage: [],
            bugs: [],
            fixes: ["BUG-901"],
            latestChange: "Verified fix",
            blockers: [],
            buildLogPath: nil,
            criteriaResults: [
                CockpitCriterionResult(criterion: "Checkout works", met: true, evidence: "E2E checkout test passed on b2"),
                CockpitCriterionResult(criterion: "Docs accurate", met: true, evidence: "Docs audit passed")
            ],
            resolvedFailures: ["Discovery QA", "BUG-901"]
        )
        XCTAssertTrue(run.recordProgress(finalProgress, stepID: finalCheck.id))
        XCTAssertTrue(run.completeCurrent(.init(passed: true, detail: "Verified complete", build: "b2", progress: finalProgress)))

        XCTAssertEqual(run.status, .finished)
        let verdict = run.completionVerdict
        XCTAssertEqual(verdict.status, .succeeded, "verified recovery must finish successfully even after continuing independent work (DEC-030)")
        XCTAssertTrue(verdict.unresolvedFailures.isEmpty)
        XCTAssertEqual(verdict.resolvedFailures.count, 1)
        XCTAssertEqual(verdict.resolvedFailures.first?.stepTitle, "Discovery QA")
        XCTAssertEqual(CockpitRunPhase(run: run, coordinator: nil), .finished)
        // History retains both original failure and recovery.
        XCTAssertTrue(run.results.contains { $0.stepID == qa.id && !$0.passed })
        XCTAssertTrue(run.results.contains { $0.stepID == finalCheck.id && $0.passed })
    }

    func testUnmetCriterionOrUnresolvedFailureShowsIncompleteOrFailedOutcomeAndIdentifiesRemainingItems() throws {
        let qa = step("Discovery QA", prerequisite: false)
        let finalCheck = step("Final verification", prerequisite: true)
        let plan = makePlan(steps: [qa, finalCheck], criteria: ["Checkout works", "Performance target met"])
        let approval = try XCTUnwrap(CockpitApproval(plan: plan, productionConfirmed: false))

        var run = CockpitRun(plan: plan)
        XCTAssertTrue(run.start(approval: approval, at: 0))
        XCTAssertTrue(run.completeCurrent(.init(passed: false, detail: "Checkout broken", build: "b1", continuedAfterFailure: true)))
        let partialProgress = CockpitProgress(
            passNumber: 1, activity: "Checked", scenarioCoverage: [], bugs: [], fixes: [], latestChange: "", blockers: [], buildLogPath: nil,
            criteriaResults: [
                CockpitCriterionResult(criterion: "Checkout works", met: false, evidence: "Still broken"),
                CockpitCriterionResult(criterion: "Performance target met", met: true, evidence: "")
            ]
        )
        XCTAssertTrue(run.recordProgress(partialProgress, stepID: finalCheck.id))
        XCTAssertTrue(run.completeCurrent(.init(passed: true, detail: "Ended", build: "b1", progress: partialProgress)))

        let verdict = run.completionVerdict
        XCTAssertEqual(verdict.status, .failed)
        XCTAssertEqual(verdict.unresolvedFailures.count, 1)
        XCTAssertFalse(verdict.unmetCriteria.isEmpty)
        XCTAssertFalse(verdict.missingEvidence.isEmpty)
        XCTAssertFalse(verdict.remainingItems.isEmpty)
        XCTAssertEqual(CockpitRunPhase(run: run, coordinator: nil), .finishedWithFailures)
    }

    /// BUG-192: the last step failed, an approved change of the plan replaced it by a new step, and that step verified every criterion.
    /// The failure of the step the plan no longer has is not a failure of the run.
    func testAFailureOfAStepThatAnApprovedChangeReplacedDoesNotHoldTheRunBack() throws {
        let work = step("Build the page")
        let firstCheck = step("Final verification")
        let plan = makePlan(steps: [work, firstCheck], criteria: ["The page opens"])
        var run = CockpitRun(plan: plan)
        XCTAssertTrue(run.start(approval: try XCTUnwrap(CockpitApproval(plan: plan, productionConfirmed: false)), at: 0))
        XCTAssertTrue(run.completeCurrent(.init(passed: true, detail: "Built", build: "b1")))
        XCTAssertTrue(run.completeCurrent(.init(passed: false, detail: "The report was not accepted", build: "b1")))
        XCTAssertTrue(run.isPausedOnFailedStep)

        var revised = plan
        let secondCheck = step("Verify the page again")
        revised.steps = [work, secondCheck]
        let approval = try XCTUnwrap(CockpitApproval(plan: revised, productionConfirmed: false, review: CockpitLaunchReview(startingStep: 1)))
        XCTAssertTrue(run.queueRevision(plan: revised, approval: approval, at: 1, fingerprint: "replaced"))
        XCTAssertTrue(run.applyRevision(fingerprint: "replaced"))

        let met = CockpitProgress(
            passNumber: 1, activity: "Verified", scenarioCoverage: [], bugs: [], fixes: [], latestChange: "", blockers: [], buildLogPath: nil,
            criteriaResults: [CockpitCriterionResult(criterion: "The page opens", met: true, evidence: "Opened in the browser")]
        )
        XCTAssertTrue(run.recordProgress(met, stepID: secondCheck.id))
        // What MarkView asks before it accepts the result of the last step: the verdict of the run with that result.
        let outcome = CockpitStepOutcome(passed: true, detail: "Verified", build: "b1", progress: met)
        XCTAssertEqual(CockpitCompletionVerifier.evaluate(run.previewingStepResult(stepID: secondCheck.id, outcome)).status, .succeeded)
        XCTAssertTrue(run.completeCurrent(outcome))

        XCTAssertEqual(run.status, .finished)
        XCTAssertEqual(run.completionVerdict.status, .succeeded)
        XCTAssertTrue(run.completionVerdict.unresolvedFailures.isEmpty)
        XCTAssertEqual(CockpitRunPhase(run: run, coordinator: nil), .finished)
        XCTAssertTrue(run.results.contains { $0.stepID == firstCheck.id && !$0.passed }, "the failed attempt stays in the history of the run")
    }
}
