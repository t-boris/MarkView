import Foundation
import MarkViewCore
import XCTest
@testable import MarkView

extension CockpitRuntimeIntegrationHostTests {
    @MainActor func checkNegatedAuthRepair(_ context: CockpitUnattendedContext, _ ci: CockpitCIScenario) async throws {
        // Run A: "No credentials are required. The lint check failed." stays on repair path and finishes verified unattended.
        let runAEvents = CockpitHostEvents()
        let runADecisions = CockpitDecisionLog()
        let runAHolder = CockpitExecutionHolder()
        let runA = CockpitExecution(root: context.root, service: context.service,
                                    handler: lintRepairHost(runAEvents, decisions: runADecisions, holder: runAHolder, ciStep: ci.stepID))
        runAHolder.execution = runA
        context.active.all.append(runA)
        try await runA.start(plan: ci.plan, approval: ci.approval, step: 0)
        try await CockpitUnattendedFixture.waitUntil { runA.state?.status == "finished" && !runA.isActive }

        let tasksA = await runAEvents.tasks
        let decisionsA = await runADecisions.recoveries
        XCTAssertEqual(runA.state?.status, "finished")
        XCTAssertEqual(tasksA.count, 4, "expected [ciStep, recover:1, ciStep, final]")
        if tasksA.count == 4 { checkRepairOrder(tasksA, ci) }
        if case .tryRemedy = decisionsA.first {
            // Expected repair path, not external authorization pause.
        } else {
            XCTFail("expected lint failure with negated credentials text to stay on repair path, got \(String(describing: decisionsA.first))")
        }
        let savedA = try CockpitRunStore.load(try XCTUnwrap(runA.runID), root: context.root)
        XCTAssertEqual(savedA.status, .finished)
        XCTAssertEqual(savedA.completionVerdict.status, .succeeded)
        XCTAssertTrue(CockpitReliabilityMetrics.summarize(savedA).isVerifiedUnattendedCompletion)
    }

    private func checkRepairOrder(_ tasksA: [CockpitHostTask], _ ci: CockpitCIScenario) {
        XCTAssertEqual(tasksA[0].step.id, ci.stepID)
        XCTAssertNil(tasksA[0].recoveryAttempt)
        XCTAssertEqual(tasksA[1].step.id, ci.stepID)
        XCTAssertEqual(tasksA[1].recoveryAttempt, 1)
        XCTAssertEqual(tasksA[2].step.id, ci.stepID)
        XCTAssertNil(tasksA[2].recoveryAttempt)
        XCTAssertEqual(tasksA[3].step.id, ci.finalStepID)
        XCTAssertNil(tasksA[3].recoveryAttempt)
    }

    private func lintRepairHost(_ runAEvents: CockpitHostEvents, decisions runADecisions: CockpitDecisionLog,
                                holder runAHolder: CockpitExecutionHolder, ciStep ciStepID: String)
        -> @Sendable (CockpitHostTask) async -> CockpitHostReply {
        return { task in
            await runAEvents.add(task)
            if task.recoveryAttempt != nil {
                await runAHolder.recordTried(task)
                return CockpitHostReply(
                    result: CockpitHostResult(passed: true, detail: "Fixed lint violations on feat/demo and pushed", build: "ci-fix"),
                    error: ""
                )
            }
            if task.step.id == ciStepID {
                return await Self.ciCheckReply(task, decisions: runADecisions, holder: runAHolder)
            }
            return CockpitHostReply(
                result: CockpitHostResult(
                    passed: true,
                    detail: "CI green",
                    build: "ci-verified",
                    progress: CockpitUnattendedFixture.criterionProgress(criterion: "CI green", evidence: "All GitHub Actions checks green")
                ),
                error: ""
            )
        }
    }

    /// The CI check fails on lint until the repair has passed; the failure text says no credentials are needed.
    private static func ciCheckReply(_ task: CockpitHostTask, decisions runADecisions: CockpitDecisionLog,
                                     holder runAHolder: CockpitExecutionHolder) async -> CockpitHostReply {
        let ciStepID = task.step.id
        let repaired = task.priorResults.contains {
            $0.stepID == ciStepID && $0.result.recoveryAttempt == 1 && $0.result.passed
        }
        if !repaired {
            let reply = CockpitHostReply(
                result: CockpitHostResult(
                    passed: false,
                    detail: "No credentials are required. The lint check failed.",
                    build: "",
                    failureCause: .lintFailure
                ),
                error: ""
            )
            let routed = await runAHolder.routePrerequisite(reply, task)
            if let decision = routed.decision { await runADecisions.addRecovery(decision) }
            return routed.reply
        }
        return CockpitHostReply(
            result: CockpitHostResult(passed: true, detail: "All CI checks passed", build: "ci-green"),
            error: ""
        )
    }

    @MainActor func checkRealAuthPause(_ context: CockpitUnattendedContext, _ ci: CockpitCIScenario) async throws {
        // Run B: real authentication challenge pauses immediately without running static ciRepair.
        let runBEvents = CockpitHostEvents()
        let runBDecisions = CockpitDecisionLog()
        let runBHolder = CockpitExecutionHolder()
        let runB = CockpitExecution(root: context.root, service: context.service,
                                    handler: authChallengeHost(runBEvents, decisions: runBDecisions, holder: runBHolder))
        runBHolder.execution = runB
        context.active.all.append(runB)
        try await runB.start(plan: ci.plan, approval: ci.approval, step: 0)
        try await CockpitUnattendedFixture.waitUntil { runB.state?.status == "paused" && runB.record?.status == .paused }

        let tasksB = await runBEvents.tasks
        let decisionsB = await runBDecisions.recoveries
        XCTAssertEqual(runB.state?.status, "paused")
        XCTAssertEqual(tasksB.count, 1, "authentication challenge must pause immediately without running static ciRepair")
        XCTAssertNil(tasksB.first?.recoveryAttempt)
        XCTAssertEqual(runB.record?.effectivePauseHandoff.cause, .externalAuthorization)
        XCTAssertEqual(runB.record?.effectivePauseHandoff.externalAuthorizationRequired, true)
        XCTAssertEqual(runB.record?.effectivePauseHandoff.neededAction, "Run gh auth login and retry")
        if case .pauseForOwner(let cause, _, let externalAuth) = decisionsB.first {
            XCTAssertEqual(cause, .externalAuthorization)
            XCTAssertTrue(externalAuth)
        } else {
            XCTFail("expected diagnose to return .pauseForOwner(.externalAuthorization), got \(String(describing: decisionsB.first))")
        }
        try await CockpitUnattendedFixture.stopPaused(runB)
    }

    private func authChallengeHost(_ runBEvents: CockpitHostEvents, decisions runBDecisions: CockpitDecisionLog, holder runBHolder: CockpitExecutionHolder)
        -> @Sendable (CockpitHostTask) async -> CockpitHostReply {
        return { task in
            await runBEvents.add(task)
            let reply = CockpitHostReply(
                result: CockpitHostResult(
                    passed: false,
                    detail: "401 Unauthorized: sign-in required",
                    build: "",
                    neededInput: "Run gh auth login and retry",
                    failureCause: .authenticationRequired
                ),
                error: ""
            )
            let routed = await runBHolder.routePrerequisite(reply, task)
            if let decision = routed.decision { await runBDecisions.addRecovery(decision) }
            return routed.reply
        }
    }
}
