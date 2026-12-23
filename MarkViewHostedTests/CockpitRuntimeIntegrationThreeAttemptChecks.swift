import Foundation
import MarkViewCore
import XCTest
@testable import MarkView

extension CockpitRuntimeIntegrationHostTests {
    @MainActor func checkThreeAttemptFallback(_ context: CockpitUnattendedContext, _ proxy: CockpitProxyScenario) async throws {
        // Run 1: new evidence supports A and then B -> 3 recovery attempts -> recheck passes -> verified unattended completion.
        let run1Events = CockpitHostEvents()
        let run1Holder = CockpitExecutionHolder()
        let run1 = CockpitExecution(root: context.root, service: context.service,
                                    handler: threeAttemptHost(run1Events, holder: run1Holder, prereq: proxy.prereqID))
        run1Holder.execution = run1
        context.active.all.append(run1)
        try await run1.start(plan: proxy.plan, approval: proxy.approval, step: 0)
        try await CockpitUnattendedFixture.waitUntil { run1.state?.status == "finished" && !run1.isActive }

        let tasks1 = await run1Events.tasks
        XCTAssertEqual(run1.state?.status, "finished")
        XCTAssertEqual(tasks1.count, 6, "expected [prereq, recover:1:Primary, recover:2:A, recover:3:B, prereq, final]")
        if tasks1.count == 6 { checkFallbackOrder(tasks1, proxy) }
        XCTAssertEqual(tasks1.filter { $0.step.assignment == proxy.altB }.count, 1, "fallback B must run exactly once")
        let saved1 = try CockpitRunStore.load(try XCTUnwrap(run1.runID), root: context.root)
        XCTAssertEqual(saved1.status, .finished)
        XCTAssertEqual(saved1.completionVerdict.status, .succeeded)
        XCTAssertTrue(CockpitReliabilityMetrics.summarize(saved1).isVerifiedUnattendedCompletion)
    }

    private func checkFallbackOrder(_ tasks1: [CockpitHostTask], _ proxy: CockpitProxyScenario) {
        XCTAssertEqual(tasks1[0].step.id, proxy.prereqID)
        XCTAssertNil(tasks1[0].recoveryAttempt)
        XCTAssertEqual(tasks1[1].step.id, proxy.prereqID)
        XCTAssertEqual(tasks1[1].recoveryAttempt, 1)
        XCTAssertEqual(tasks1[1].step.assignment, proxy.primary)
        XCTAssertEqual(tasks1[2].step.id, proxy.prereqID)
        XCTAssertEqual(tasks1[2].recoveryAttempt, 2)
        XCTAssertEqual(tasks1[2].step.assignment, proxy.altA)
        XCTAssertEqual(tasks1[3].step.id, proxy.prereqID)
        XCTAssertEqual(tasks1[3].recoveryAttempt, 3)
        XCTAssertEqual(tasks1[3].step.assignment, proxy.altB)
        XCTAssertEqual(tasks1[4].step.id, proxy.prereqID)
        XCTAssertNil(tasks1[4].recoveryAttempt)
        XCTAssertEqual(tasks1[5].step.id, proxy.verifyID)
        XCTAssertNil(tasks1[5].recoveryAttempt)
        XCTAssertEqual(tasks1[5].isFinalStep, true)
    }

    private func threeAttemptHost(_ run1Events: CockpitHostEvents, holder run1Holder: CockpitExecutionHolder, prereq prereqID: String)
        -> @Sendable (CockpitHostTask) async -> CockpitHostReply {
        return { task in
            await run1Events.add(task)
            if let attempt = task.recoveryAttempt {
                await run1Holder.recordTried(task)
                return await Self.fallbackRecoveryReply(attempt, task, holder: run1Holder)
            }
            if task.step.id == prereqID {
                let recoveredByB = task.priorResults.contains {
                    $0.stepID == prereqID && $0.result.recoveryAttempt == 3 && $0.result.passed
                }
                if !recoveredByB {
                    let reply = CockpitHostReply(
                        result: CockpitHostResult(passed: false, detail: "Port 8080 connection refused", build: ""),
                        error: ""
                    )
                    return await run1Holder.routePrerequisite(reply, task).reply
                }
                return CockpitHostReply(
                    result: CockpitHostResult(passed: true, detail: "Proxy healthy on port 8080", build: "p-ok"),
                    error: ""
                )
            }
            return CockpitHostReply(
                result: CockpitHostResult(
                    passed: true,
                    detail: "Service healthy",
                    build: "v-ok",
                    progress: CockpitUnattendedFixture.criterionProgress(criterion: "Service healthy", evidence: "Health check returned 200 OK")
                ),
                error: ""
            )
        }
    }

    /// The first two remedies fail with new evidence; the third one passes.
    private static func fallbackRecoveryReply(_ attempt: Int, _ task: CockpitHostTask, holder: CockpitExecutionHolder) async -> CockpitHostReply {
        let failure: String
        switch attempt {
        case 1: failure = "Proxy restart failed; staging port 9090 ready"
        case 2: failure = "Staging port 9090 returned stale build cache checksum mismatch"
        default:
            return CockpitHostReply(
                result: CockpitHostResult(passed: true, detail: "Cleared stale build cache and rebuilt artifacts", build: ""),
                error: ""
            )
        }
        let reply = CockpitHostReply(result: CockpitHostResult(passed: false, detail: failure, build: ""), error: "")
        return await holder.routePrerequisite(reply, task).reply
    }
}
