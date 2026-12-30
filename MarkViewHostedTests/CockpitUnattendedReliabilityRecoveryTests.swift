import Foundation
import MarkViewCore
import XCTest
@testable import MarkView

extension CockpitUnattendedReliabilityHostTests {
    // MARK: REQ-002 — Recover autonomously within approved limits (DEC-027)

    func testRecoveryDiagnosisProposesDifferentAuthorizedRemedyWithinLimitsAndStopsOnExternalAuth() {
        var controls = CockpitControls()
        controls.fixBugs = true
        let ciStep = step(
            "CI is green",
            prerequisite: true,
            kind: .checks,
            recovery: CockpitStepRecovery(
                assignment: "Fix failing unit test on feature branch",
                maxAttempts: 2,
                alternateAssignments: ["Run architecture lint locally and repair lint violations on feature branch"]
            ),
            detail: StepDetail(assignment: "Verify CI passes.", condition: "CI checks pass.")
        )
        let plan = makePlan(steps: [ciStep], controls: controls)

        let first = CockpitRecoveryPlanner.diagnose(CockpitRecoveryRequest(
            step: ciStep,
            plan: plan,
            failure: CockpitFailureReport(detail: "architecture-lint failed", neededInput: nil),
            attempts: CockpitAttemptBudget(used: 1, max: 2, tried: ["Fix failing unit test on feature branch"])
        ))
        guard case .tryRemedy(let assignment, _) = first else {
            return XCTFail("Expected alternate authorized remedy, got \(first)")
        }
        XCTAssertTrue(assignment.contains("lint"))

        // Already tried that alternate remedy and attempts exhausted -> pause for owner.
        let exhausted = CockpitRecoveryPlanner.diagnose(CockpitRecoveryRequest(
            step: ciStep,
            plan: plan,
            failure: CockpitFailureReport(detail: "lint still fails", neededInput: "Check lint baseline"),
            attempts: CockpitAttemptBudget(used: 2, max: 2, tried: ["Fix failing unit test on feature branch", assignment])
        ))
        guard case .pauseForOwner(let cause, _, let externalAuth) = exhausted else {
            return XCTFail("Expected pauseForOwner when attempts exhausted")
        }
        XCTAssertEqual(cause, .needsInput)
        XCTAssertFalse(externalAuth)

        // External authorization stays with the authorized person even with attempts remaining.
        let extAuth = CockpitRecoveryPlanner.diagnose(CockpitRecoveryRequest(
            step: ciStep,
            plan: plan,
            failure: CockpitFailureReport(detail: "Broker qualification requires read-only authorization", neededInput: "Approve broker access",
                                          cause: .authenticationRequired),
            attempts: CockpitAttemptBudget(used: 0, max: 2, tried: [])
        ))
        guard case .pauseForOwner(let authCause, _, let isExternal) = extAuth else {
            return XCTFail("Expected externalAuthorization pause")
        }
        XCTAssertEqual(authCause, .externalAuthorization)
        XCTAssertTrue(isExternal)
    }
}
