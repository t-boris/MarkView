import Foundation
import MarkViewCore
import XCTest
@testable import MarkView

/// The five recorded situations, run once as the baseline handled them and once as the candidate does.
extension CockpitUnattendedReliabilityHostTests {
    private func verifiedProgress(_ criteria: [String], evidence: String = "Verified with evidence") -> CockpitProgress {
        CockpitProgress(
            passNumber: 1,
            activity: "Verified all criteria",
            scenarioCoverage: [],
            bugs: [],
            fixes: [],
            latestChange: "",
            blockers: [],
            buildLogPath: nil,
            criteriaResults: criteria.map { CockpitCriterionResult(criterion: $0, met: true, evidence: evidence) }
        )
    }

    /// Scenario 1: Fallback B recovery.
    func makeFallbackBRun(autonomous: Bool, at t0: Date) throws -> CockpitRun {
        let prereq = step(
            "Prepare proxy",
            prerequisite: true,
            recovery: CockpitStepRecovery(
                assignment: "Restart proxy on port 8080",
                maxAttempts: 3,
                alternateAssignments: ["Switch to port 9090", "Clear stale build cache"]
            )
        )
        let verify = step("Final verification", prerequisite: true)
        let plan = makePlan(steps: [prereq, verify], criteria: ["Proxy ready"])
        let approval = try XCTUnwrap(CockpitApproval(plan: plan, productionConfirmed: false))
        var run = CockpitRun(plan: plan)
        XCTAssertTrue(run.start(approval: approval, at: 0, now: t0))
        XCTAssertTrue(run.completeCurrent(.init(passed: false, detail: "Port 8080 refused", build: "", nextRecoveryPlanned: true), now: t0.addingTimeInterval(10)))
        XCTAssertTrue(run.completeCurrent(.init(passed: false, detail: "Port 8080 restart failed", build: "", recoveryAttempt: 1, nextRecoveryPlanned: true), now: t0.addingTimeInterval(20)))
        if autonomous {
            XCTAssertTrue(run.completeCurrent(.init(passed: false, detail: "Port 9090 stale build cache mismatch", build: "", recoveryAttempt: 2, nextRecoveryPlanned: true), now: t0.addingTimeInterval(30)))
            XCTAssertTrue(run.completeCurrent(.init(passed: true, detail: "Cleared stale build cache", build: "b1", recoveryAttempt: 3), now: t0.addingTimeInterval(40)))
        } else {
            XCTAssertTrue(run.completeCurrent(.init(passed: false, detail: "Port 9090 failed after A", build: "", recoveryAttempt: 2, pauseForOwner: true), now: t0.addingTimeInterval(30)))
            run.notePauseState(paused: false, reason: "", now: t0.addingTimeInterval(40))
            XCTAssertTrue(run.retryFailedStep())
        }
        XCTAssertTrue(run.completeCurrent(.init(passed: true, detail: "Proxy ready", build: "b1"), now: t0.addingTimeInterval(50)))
        let prog = verifiedProgress(["Proxy ready"])
        XCTAssertTrue(run.recordProgress(prog, stepID: verify.id, now: t0.addingTimeInterval(55)))
        XCTAssertTrue(run.completeCurrent(.init(passed: true, detail: "Verified", build: "b1", progress: prog), now: t0.addingTimeInterval(60)))
        return run
    }

    /// Scenario 2: No-credentials lint failure.
    func makeNoCredsLintRun(autonomous: Bool, at t0: Date) throws -> CockpitRun {
        var controls = CockpitControls()
        controls.fixBugs = true
        let ci = step("CI is green", prerequisite: true, kind: .checks, recovery: .ciRepair(branch: "feat/demo"))
        let verify = step("Final verification", prerequisite: true)
        let plan = makePlan(steps: [ci, verify], controls: controls, criteria: ["CI checks pass"])
        let approval = try XCTUnwrap(CockpitApproval(plan: plan, productionConfirmed: false))
        var run = CockpitRun(plan: plan)
        XCTAssertTrue(run.start(approval: approval, at: 0, now: t0))
        if autonomous {
            XCTAssertTrue(run.completeCurrent(
                .init(passed: false,
                detail: "No credentials are required. The lint check failed.",
                build: "",
                nextRecoveryPlanned: true,
                failureCause: .lintFailure),
                now: t0.addingTimeInterval(10)
            ))
            XCTAssertTrue(run.completeCurrent(.init(passed: true, detail: "Fixed lint violation", build: "b2", recoveryAttempt: 1), now: t0.addingTimeInterval(20)))
        } else {
            XCTAssertTrue(run.completeCurrent(
                .init(passed: false,
                detail: "No credentials are required. The lint check failed.",
                build: "",
                pauseForOwner: true),
                now: t0.addingTimeInterval(10)
            ))
            run.notePauseState(paused: false, reason: "", now: t0.addingTimeInterval(20))
            XCTAssertTrue(run.retryFailedStep())
        }
        XCTAssertTrue(run.completeCurrent(.init(passed: true, detail: "CI checks green", build: "b2"), now: t0.addingTimeInterval(30)))
        let prog = verifiedProgress(["CI checks pass"])
        XCTAssertTrue(run.recordProgress(prog, stepID: verify.id, now: t0.addingTimeInterval(35)))
        XCTAssertTrue(run.completeCurrent(.init(passed: true, detail: "Verified", build: "b2", progress: prog), now: t0.addingTimeInterval(40)))
        return run
    }

    /// Scenario 3: Final verification missing evidence.
    func makeMissingEvidenceRun(autonomous: Bool, at t0: Date) throws -> CockpitRun {
        let work = step("Implement work", prerequisite: true)
        let verify = step("Final verification", prerequisite: true)
        let plan = makePlan(steps: [work, verify], criteria: ["All checks pass"])
        let approval = try XCTUnwrap(CockpitApproval(plan: plan, productionConfirmed: false))
        var run = CockpitRun(plan: plan)
        XCTAssertTrue(run.start(approval: approval, at: 0, now: t0))
        XCTAssertTrue(run.completeCurrent(.init(passed: true, detail: "Implemented", build: "b1"), now: t0.addingTimeInterval(10)))
        if autonomous {
            XCTAssertTrue(run.completeCurrent(
                .init(passed: false,
                detail: "Missing evidence for All checks pass",
                build: "b1",
                nextRecoveryPlanned: true,
                failureCause: .missingEvidence),
                now: t0.addingTimeInterval(20)
            ))
            XCTAssertTrue(run.completeCurrent(.init(passed: true, detail: "Gathered read-only test output", build: "b1", recoveryAttempt: 1), now: t0.addingTimeInterval(30)))
        } else {
            XCTAssertTrue(run.completeCurrent(
                .init(passed: false,
                detail: "Missing evidence for All checks pass",
                build: "b1",
                failureCause: .missingEvidence,
                pauseForOwner: true),
                now: t0.addingTimeInterval(20)
            ))
            run.notePauseState(paused: false, reason: "", now: t0.addingTimeInterval(30))
            XCTAssertTrue(run.retryFailedStep())
        }
        let prog = verifiedProgress(["All checks pass"])
        XCTAssertTrue(run.recordProgress(prog, stepID: verify.id, now: t0.addingTimeInterval(35)))
        XCTAssertTrue(run.completeCurrent(.init(passed: true, detail: "Verified", build: "b1", progress: prog), now: t0.addingTimeInterval(40)))
        return run
    }

    /// Scenario 4: Genuine authentication challenge (both baseline and candidate pause until owner responds).
    func makeGenuineAuthRun(at t0: Date) throws -> CockpitRun {
        let authStep = step("Verify registry access", prerequisite: true)
        let verify = step("Final verification", prerequisite: true)
        let plan = makePlan(steps: [authStep, verify], criteria: ["Registry verified"])
        let approval = try XCTUnwrap(CockpitApproval(plan: plan, productionConfirmed: false))
        var run = CockpitRun(plan: plan)
        XCTAssertTrue(run.start(approval: approval, at: 0, now: t0))
        XCTAssertTrue(run.completeCurrent(
            .init(passed: false,
            detail: "Registry returned HTTP 401 Unauthorized",
            build: "",
            neededInput: "Complete registry login and retry",
            failureCause: .authenticationRequired,
            pauseForOwner: true),
            now: t0.addingTimeInterval(10)
        ))
        run.addNote(CockpitCuratorNote(at: t0.addingTimeInterval(20), text: "Completed registry login", kind: .stepResponse))
        run.notePauseState(paused: false, reason: "", now: t0.addingTimeInterval(25))
        XCTAssertTrue(run.retryFailedStep())
        XCTAssertTrue(run.completeCurrent(.init(passed: true, detail: "Registry access confirmed", build: "b1"), now: t0.addingTimeInterval(35)))
        let prog = verifiedProgress(["Registry verified"])
        XCTAssertTrue(run.recordProgress(prog, stepID: verify.id, now: t0.addingTimeInterval(40)))
        XCTAssertTrue(run.completeCurrent(.init(passed: true, detail: "Verified", build: "b1", progress: prog), now: t0.addingTimeInterval(45)))
        return run
    }

    /// Scenario 5: New write approval after final verification (both baseline and candidate obtain owner approval).
    func makeWriteApprovalRun(at t0: Date) throws -> CockpitRun {
        let work = step("Implement export", prerequisite: true)
        let verify = step("Final verification", prerequisite: true)
        let plan = makePlan(steps: [work, verify], criteria: ["Export persists JSON"])
        let approval = try XCTUnwrap(CockpitApproval(plan: plan, productionConfirmed: false))
        var run = CockpitRun(plan: plan)
        XCTAssertTrue(run.start(approval: approval, at: 0, now: t0))
        XCTAssertTrue(run.completeCurrent(.init(passed: true, detail: "Implemented", build: "b1"), now: t0.addingTimeInterval(10)))
        let pending = CockpitPendingWriteApproval(
            stepID: verify.id,
            missingCriteria: ["Export persists JSON"],
            proposedAction: "Write JSON persistence fix",
            reason: "New write outside authorized repair path",
            requestedAt: t0.addingTimeInterval(20)
        )
        run.setPendingWriteApproval(pending, now: t0.addingTimeInterval(20))
        XCTAssertTrue(run.completeCurrent(
            .init(passed: false,
            detail: "Owner approval required before writing fix",
            build: "b1",
            pauseForOwner: true),
            now: t0.addingTimeInterval(20)
        ))
        run.decidePendingWriteApproval(approved: true, now: t0.addingTimeInterval(30))
        let approved = try XCTUnwrap(run.pendingWriteApproval)
        let revised = CockpitCompletionVerifier.revisedPlanForApprovedWrite(plan: run.plan, approvedWrite: approved, finalStepIndex: 1)
        let revisedApproval = try XCTUnwrap(CockpitApproval(plan: revised, productionConfirmed: false))
        XCTAssertTrue(run.resumeWithApprovedWrite(
            plan: revised,
            approval: revisedApproval,
            at: 1,
            actionSummary: approved.proposedAction,
            now: t0.addingTimeInterval(35)
        ))
        XCTAssertTrue(run.completeCurrent(.init(passed: true, detail: "Wrote JSON persistence fix", build: "b2"), now: t0.addingTimeInterval(45)))
        let prog = verifiedProgress(["Export persists JSON"])
        XCTAssertTrue(run.recordProgress(prog, stepID: verify.id, now: t0.addingTimeInterval(50)))
        XCTAssertTrue(run.completeCurrent(.init(passed: true, detail: "Verified", build: "b2", progress: prog), now: t0.addingTimeInterval(55)))
        return run
    }
}
