import Foundation
import MarkViewCore
import XCTest
@testable import MarkView

extension CockpitRuntimeIntegrationHostTests {
    @MainActor func checkSkippedFallback(_ context: CockpitUnattendedContext, _ proxy: CockpitProxyScenario) async throws {
        // Run 2: no new evidence supports B after A fails -> diagnose pauses for owner without attempting B.
        let run2Events = CockpitHostEvents()
        let run2Decisions = CockpitDecisionLog()
        let run2Holder = CockpitExecutionHolder()
        let run2 = CockpitExecution(root: context.root, service: context.service,
                                    handler: staleEvidenceHost(run2Events, decisions: run2Decisions, holder: run2Holder))
        run2Holder.execution = run2
        context.active.all.append(run2)
        try await run2.start(plan: proxy.plan, approval: proxy.approval, step: 0)
        try await CockpitUnattendedFixture.waitUntil { run2.state?.status == "paused" && run2.record?.status == .paused }

        let tasks2 = await run2Events.tasks
        let decisions2 = await run2Decisions.recoveries
        XCTAssertEqual(run2.state?.status, "paused")
        XCTAssertEqual(tasks2.count, 3, "expected [prereq, recover:1:Primary, recover:2:A] without attempting B")
        if tasks2.count == 3 { checkRemedyOrder(tasks2, proxy) }
        XCTAssertFalse(tasks2.contains { $0.step.assignment == proxy.altB }, "fallback B must not run without fresh supporting evidence")
        if case .pauseForOwner = decisions2.last {
            // Expected pauseForOwner when no fresh evidence supports B.
        } else {
            XCTFail("expected diagnose to return .pauseForOwner after A failed without fresh evidence, got \(String(describing: decisions2.last))")
        }
        try await CockpitUnattendedFixture.stopPaused(run2)
    }

    private func checkRemedyOrder(_ tasks2: [CockpitHostTask], _ proxy: CockpitProxyScenario) {
        XCTAssertEqual(tasks2[0].step.id, proxy.prereqID)
        XCTAssertNil(tasks2[0].recoveryAttempt)
        XCTAssertEqual(tasks2[1].recoveryAttempt, 1)
        XCTAssertEqual(tasks2[1].step.assignment, proxy.primary)
        XCTAssertEqual(tasks2[2].recoveryAttempt, 2)
        XCTAssertEqual(tasks2[2].step.assignment, proxy.altA)
    }

    private func staleEvidenceHost(_ run2Events: CockpitHostEvents, decisions run2Decisions: CockpitDecisionLog, holder run2Holder: CockpitExecutionHolder)
        -> @Sendable (CockpitHostTask) async -> CockpitHostReply {
        return { task in
            await run2Events.add(task)
            let reply: CockpitHostReply
            if let attempt = task.recoveryAttempt {
                await run2Holder.recordTried(task)
                let detail = attempt == 1
                    ? "Proxy restart failed; staging port 9090 ready"
                    : "Staging port 9090 timed out with no new diagnostics"
                reply = CockpitHostReply(result: CockpitHostResult(passed: false, detail: detail, build: ""), error: "")
            } else {
                reply = CockpitHostReply(
                    result: CockpitHostResult(passed: false, detail: "Port 8080 connection refused", build: ""),
                    error: ""
                )
            }
            let routed = await run2Holder.routePrerequisite(reply, task)
            if let decision = routed.decision { await run2Decisions.addRecovery(decision) }
            return routed.reply
        }
    }
}
