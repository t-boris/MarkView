import Foundation
import MarkViewCore
import XCTest
@testable import MarkView

extension CockpitUnattendedReliabilityHostTests {
    func checkExhaustedLimitsPauseAfterVerification(_ fixture: CockpitExportRunFixture, gate: CockpitWriteGate) {
        let (s3, preview, verdict) = (fixture.s3, gate.preview, gate.verdict)
        let timeLimitDecision = CockpitCompletionVerifier.planPostVerification(CockpitPostVerificationRequest(
            run: preview,
            finalStep: s3,
            verdict: verdict,
            failure: CockpitFailureReport(detail: "Export button does not persist JSON", neededInput: nil),
            attempts: CockpitAttemptBudget(used: 0),
            conditions: CockpitRecoveryConditions(limits: CockpitRunLimits(remainingTimeSeconds: 0))
        ))
        guard case .pauseForOwner(let timeCause, let timeNeed, let timeExtAuth) = timeLimitDecision else {
            return XCTFail("Expected pauseForOwner on exhausted time limit, got \(timeLimitDecision)")
        }
        XCTAssertEqual(timeCause, .limitReached)
        XCTAssertFalse(timeNeed.isEmpty)
        XCTAssertFalse(timeExtAuth)

        let fixCycleLimitDecision = CockpitCompletionVerifier.planPostVerification(CockpitPostVerificationRequest(
            run: preview,
            finalStep: s3,
            verdict: verdict,
            failure: CockpitFailureReport(detail: "Export button does not persist JSON", neededInput: nil),
            attempts: CockpitAttemptBudget(used: 0),
            conditions: CockpitRecoveryConditions(limits: CockpitRunLimits(remainingFixCycles: 0))
        ))
        guard case .pauseForOwner(let cycleCause, let cycleNeed, let cycleExtAuth) = fixCycleLimitDecision else {
            return XCTFail("Expected pauseForOwner on exhausted fix cycle limit, got \(fixCycleLimitDecision)")
        }
        XCTAssertEqual(cycleCause, .limitReached)
        XCTAssertFalse(cycleNeed.isEmpty)
        XCTAssertFalse(cycleExtAuth)

        let attemptBudgetDecision = CockpitCompletionVerifier.planPostVerification(CockpitPostVerificationRequest(
            run: preview,
            finalStep: s3,
            verdict: verdict,
            failure: CockpitFailureReport(detail: "Export button does not persist JSON", neededInput: nil),
            attempts: CockpitAttemptBudget(used: 3, max: 3)
        ))
        guard case .pauseForOwner(let budgetCause, let budgetNeed, let budgetExtAuth) = attemptBudgetDecision else {
            return XCTFail("Expected pauseForOwner on exhausted attempt budget, got \(attemptBudgetDecision)")
        }
        XCTAssertEqual(budgetCause, .limitReached)
        XCTAssertFalse(budgetNeed.isEmpty)
        XCTAssertFalse(budgetExtAuth)
    }

    func checkUnknownSideEffectsPause(_ fixture: CockpitExportRunFixture, gate: CockpitWriteGate) {
        let (s1, s3, plan, preview, verdict) = (fixture.s1, fixture.s3, fixture.plan, gate.preview, gate.verdict)
        let unknownSideEffectsPostDecision = CockpitCompletionVerifier.planPostVerification(CockpitPostVerificationRequest(
            run: preview,
            finalStep: s3,
            verdict: verdict,
            failure: CockpitFailureReport(detail: "Remote deploy command dropped connection mid-flight", neededInput: nil, cause: .unknownSideEffects),
            attempts: CockpitAttemptBudget(used: 0)
        ))
        guard case .pauseForOwner(let unknownPostCause, let unknownPostNeed, let unknownPostExtAuth) = unknownSideEffectsPostDecision else {
            return XCTFail("Expected pauseForOwner for unknown side effects, got \(unknownSideEffectsPostDecision)")
        }
        XCTAssertEqual(unknownPostCause, .reconciliationUnknown)
        XCTAssertFalse(unknownPostNeed.isEmpty)
        XCTAssertFalse(unknownPostExtAuth)

        let unknownSideEffectsDiag = CockpitRecoveryPlanner.diagnose(CockpitRecoveryRequest(
            step: s1,
            plan: plan,
            failure: CockpitFailureReport(detail: "Remote command dropped connection mid-flight", neededInput: nil, cause: .unknownSideEffects),
            attempts: CockpitAttemptBudget(used: 0, max: 3, tried: [])
        ))
        guard case .pauseForOwner(let unknownDiagCause, let unknownDiagNeed, let unknownDiagExtAuth) = unknownSideEffectsDiag else {
            return XCTFail("Expected pauseForOwner for unknown side effects in planner diagnosis, got \(unknownSideEffectsDiag)")
        }
        XCTAssertEqual(unknownDiagCause, .reconciliationUnknown)
        XCTAssertFalse(unknownDiagNeed.isEmpty)
        XCTAssertFalse(unknownDiagExtAuth)
    }

    func checkExhaustedLimitsPauseInDiagnosis(_ fixture: CockpitExportRunFixture) {
        let (s1, plan) = (fixture.s1, fixture.plan)
        let timeLimitDiag = CockpitRecoveryPlanner.diagnose(CockpitRecoveryRequest(
            step: s1,
            plan: plan,
            failure: CockpitFailureReport(detail: "Still failing", neededInput: nil),
            attempts: CockpitAttemptBudget(used: 0, max: 3, tried: []),
            conditions: CockpitRecoveryConditions(limits: CockpitRunLimits(remainingTimeSeconds: 0))
        ))
        guard case .pauseForOwner(let timeDiagCause, _, let timeDiagExtAuth) = timeLimitDiag else {
            return XCTFail("Expected pauseForOwner on exhausted time limit in planner diagnosis, got \(timeLimitDiag)")
        }
        XCTAssertEqual(timeDiagCause, .limitReached)
        XCTAssertFalse(timeDiagExtAuth)

        let fixCycleLimitDiag = CockpitRecoveryPlanner.diagnose(CockpitRecoveryRequest(
            step: s1,
            plan: plan,
            failure: CockpitFailureReport(detail: "Still failing", neededInput: nil),
            attempts: CockpitAttemptBudget(used: 0, max: 3, tried: []),
            conditions: CockpitRecoveryConditions(limits: CockpitRunLimits(remainingFixCycles: 0))
        ))
        guard case .pauseForOwner(let cycleDiagCause, _, let cycleDiagExtAuth) = fixCycleLimitDiag else {
            return XCTFail("Expected pauseForOwner on exhausted fix cycle limit in planner diagnosis, got \(fixCycleLimitDiag)")
        }
        XCTAssertEqual(cycleDiagCause, .limitReached)
        XCTAssertFalse(cycleDiagExtAuth)
    }

    func checkUnknownSideEffectsHandoff(_ fixture: CockpitExportRunFixture) throws {
        let (plan, approval) = (fixture.plan, fixture.approval)
        var unknownPausedRun = CockpitRun(plan: plan)
        XCTAssertTrue(unknownPausedRun.start(approval: approval, at: 0))
        XCTAssertTrue(unknownPausedRun.completeCurrent(
            .init(passed: false,
            detail: "Remote mutation timed out with unknown side effects",
            build: "",
            failureCause: .unknownSideEffects,
            pauseForOwner: true)
        ))
        let unknownHandoff = CockpitPauseHandoff.make(for: unknownPausedRun)
        XCTAssertEqual(unknownHandoff.cause, .reconciliationUnknown)
        XCTAssertFalse(unknownHandoff.neededAction.isEmpty)
        XCTAssertFalse(unknownHandoff.recommendedActions.isEmpty)
    }
}
