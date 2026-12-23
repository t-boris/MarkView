import Foundation
import MarkViewCore
import XCTest
@testable import MarkView

private struct CockpitBuildProxyFixture {
    let primary: String
    let altA: String
    let altB: String
    let prereq: CockpitStep
    let plan: CockpitPlan
    let priorFailures: [String]
}

extension CockpitUnattendedReliabilityHostTests {
    func testThreeAttemptRemedySequenceTriesFallbackBOnceOnlyWithNewEvidence() throws {
        let proxy = makeBuildProxyFixture()
        checkFallbackBIsChosenWithNewEvidence(proxy)
        checkFallbackBIsNotRepeated(proxy)
        try checkRunRechecksThePrerequisiteAfterFallbackB(proxy)
        checkFallbackBNeedsNewEvidence(proxy)
    }

    private func makeBuildProxyFixture() -> CockpitBuildProxyFixture {
        let primary = "Restart local proxy on port 8080"
        let altA = "Switch to fallback staging port 9090"
        let altB = "Clear stale build cache and rebuild artifacts"
        let prereq = step(
            "Prepare build proxy",
            prerequisite: true,
            recovery: CockpitStepRecovery(
                assignment: primary,
                maxAttempts: 3,
                alternateAssignments: [altA, altB]
            ),
            detail: StepDetail(assignment: "Verify the local build proxy serves artifacts.", condition: "Build proxy returns HTTP 200.")
        )
        let finalStep = step("Final verification", prerequisite: true)
        let plan = makePlan(steps: [prereq, finalStep], criteria: ["Build proxy returns HTTP 200"])
        let priorFailures = [
            "Port 8080 connection refused",
            "Proxy restart failed; staging port 9090 ready"
        ]
        return CockpitBuildProxyFixture(primary: primary, altA: altA, altB: altB, prereq: prereq, plan: plan, priorFailures: priorFailures)
    }

    private func checkFallbackBIsChosenWithNewEvidence(_ proxy: CockpitBuildProxyFixture) {
        let (primary, altA, altB) = (proxy.primary, proxy.altA, proxy.altB)
        let (prereq, plan, priorFailures) = (proxy.prereq, proxy.plan, proxy.priorFailures)
        // Case A: WITH new evidence obtained after both failures supporting fallback B.
        let decisionB = CockpitRecoveryPlanner.diagnose(CockpitRecoveryRequest(
            step: prereq,
            plan: plan,
            failure: CockpitFailureReport(
                detail: "Staging port 9090 returned HTTP 500: stale build cache checksum mismatch",
                neededInput: nil,
                priorDetails: priorFailures
            ),
            attempts: CockpitAttemptBudget(used: 2, max: 3, tried: [primary, altA])
        ))
        guard case .tryRemedy(let chosenAssignment, _) = decisionB else {
            return XCTFail("Expected fallback B to be selected when supported by new evidence, got \(decisionB)")
        }
        XCTAssertEqual(chosenAssignment, altB)
    }

    private func checkFallbackBIsNotRepeated(_ proxy: CockpitBuildProxyFixture) {
        let (primary, altA, altB) = (proxy.primary, proxy.altA, proxy.altB)
        let (prereq, plan, priorFailures) = (proxy.prereq, proxy.plan, proxy.priorFailures)
        // Once fallback B is already tried, it must NOT be tried again even if an attempt appeared available,
        // nor once attemptsUsed reaches maxAttempts (3).
        let alreadyTriedB = CockpitRecoveryPlanner.diagnose(CockpitRecoveryRequest(
            step: prereq,
            plan: plan,
            failure: CockpitFailureReport(
                detail: "Staging port 9090 returned HTTP 500: stale build cache checksum mismatch",
                neededInput: nil,
                priorDetails: priorFailures + ["Staging port 9090 returned HTTP 500: stale build cache checksum mismatch"]
            ),
            attempts: CockpitAttemptBudget(used: 2, max: 3, tried: [primary, altA, altB])
        ))
        guard case .pauseForOwner = alreadyTriedB else {
            return XCTFail("Expected pauseForOwner once fallback B is already tried, got \(alreadyTriedB)")
        }

        let budgetExhausted = CockpitRecoveryPlanner.diagnose(CockpitRecoveryRequest(
            step: prereq,
            plan: plan,
            failure: CockpitFailureReport(
                detail: "Cache rebuild failed with missing artifact manifest",
                neededInput: nil,
                priorDetails: priorFailures + ["Staging port 9090 returned HTTP 500: stale build cache checksum mismatch"]
            ),
            attempts: CockpitAttemptBudget(used: 3, max: 3, tried: [primary, altA, altB])
        ))
        guard case .pauseForOwner = budgetExhausted else {
            return XCTFail("Expected pauseForOwner once all 3 attempts are used, got \(budgetExhausted)")
        }
    }

    private func checkRunRechecksThePrerequisiteAfterFallbackB(_ proxy: CockpitBuildProxyFixture) throws {
        let plan = proxy.plan
        // Verify the run executes fallback B as attempt 3 and then rechecks the original prerequisite before advancing.
        let approval = try XCTUnwrap(CockpitApproval(plan: plan, productionConfirmed: false))
        var run = CockpitRun(plan: plan)
        XCTAssertTrue(run.start(approval: approval, at: 0))
        XCTAssertTrue(run.completeCurrent(.init(passed: false, detail: "Port 8080 connection refused", build: "", nextRecoveryPlanned: true)))
        XCTAssertEqual(run.status, .running)
        XCTAssertTrue(run.completeCurrent(.init(passed: false, detail: "Proxy restart failed; staging port 9090 ready", build: "", recoveryAttempt: 1, nextRecoveryPlanned: true)))
        XCTAssertEqual(run.status, .running)
        XCTAssertTrue(run.completeCurrent(.init(passed: false, detail: "Staging port 9090 returned HTTP 500: stale build cache checksum mismatch", build: "", recoveryAttempt: 2, nextRecoveryPlanned: true)))
        XCTAssertEqual(run.status, .running)
        XCTAssertTrue(run.completeCurrent(.init(passed: true, detail: "Cleared stale build cache and rebuilt artifacts", build: "b1", recoveryAttempt: 3)))
        XCTAssertEqual(run.status, .running)
        XCTAssertEqual(run.currentIndex, 0, "Passing fallback B must recheck the original prerequisite before advancing")
        XCTAssertEqual(run.steps[0].status, .running)
        XCTAssertTrue(run.completeCurrent(.init(passed: true, detail: "Build proxy returned HTTP 200 on recheck", build: "b1")))
        XCTAssertEqual(run.steps[0].status, .passed)
        XCTAssertEqual(run.currentIndex, 1)
    }

    private func checkFallbackBNeedsNewEvidence(_ proxy: CockpitBuildProxyFixture) {
        let (primary, altA) = (proxy.primary, proxy.altA)
        let (prereq, plan, priorFailures) = (proxy.prereq, proxy.plan, proxy.priorFailures)
        // Case B: WITHOUT new evidence supporting B, even with 1 attempt remaining (attemptsUsed: 2 < 3),
        // Cockpit must pause for owner and MUST NOT attempt fallback B.
        let unsupportedDetails = [
            "Port 8080 connection refused",
            "Still failed; no additional diagnostics",
            "Staging port 9090 timed out waiting for upstream",
            "No new evidence supporting stale build cache cleanup"
        ]
        for detail in unsupportedDetails {
            let decision = CockpitRecoveryPlanner.diagnose(CockpitRecoveryRequest(
                step: prereq,
                plan: plan,
                failure: CockpitFailureReport(detail: detail, neededInput: nil, priorDetails: priorFailures),
                attempts: CockpitAttemptBudget(used: 2, max: 3, tried: [primary, altA])
            ))
            guard case .pauseForOwner(let cause, _, let externalAuth) = decision else {
                return XCTFail("Must NOT try fallback B for unsupported failure \"\(detail)\", got \(decision)")
            }
            XCTAssertNotEqual(cause, .externalAuthorization)
            XCTAssertFalse(externalAuth)
        }
    }
}
