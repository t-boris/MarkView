import Foundation
import MarkViewCore
import XCTest
@testable import MarkView

extension CockpitRuntimeIntegrationHostTests {
    /// Exercises the packaged Go Temporal runtime with `CockpitExecution`, `CockpitRunStore`, `CockpitRecoveryPlanner`,
    /// and `CockpitCompletionVerifier` across four end-to-end unattended continuation scenarios:
    /// 1) 3-attempt fallback B with fresh evidence vs. skipped B without new evidence (AC 1 & AC 2, DEC-039),
    /// 2) negated-auth lint repair vs. immediate pause on real auth challenge (AC 3 & AC 4),
    /// 3) post-final-verification read-only evidence gathering and recheck in the same run (AC 5 & AC 6, DEC-038),
    /// 4) post-final-verification owner-gated write approval and same-run replan preserving history (AC 7 & AC 8, DEC-038).
    @MainActor func testUnattendedRecoveryAuthRoutingAndFinalVerificationContinuation() async throws {
        let runtime = try cockpitRuntimePath()
        let root = try makeCockpitRoot("cockpit-unattended-")
        defer { if AgentProcesses.count == 0 { try? FileManager.default.removeItem(at: root) } }

        let service = CockpitService(root: root, bundled: URL(fileURLWithPath: runtime))
        let active = CockpitActiveExecutions()
        defer {
            for execution in active.all { execution.shutdown(appClosing: false) }
            service.stop()
        }
        let context = CockpitUnattendedContext(root: root, service: service, active: active)

        // MARK: Scenario 1 — Three-attempt fallback B with fresh evidence vs. skipped B without new evidence (AC 1 & AC 2, DEC-039)
        let proxy = try makeProxyScenario()
        try await checkThreeAttemptFallback(context, proxy)
        try await checkSkippedFallback(context, proxy)

        // MARK: Scenario 2 — Negated-auth lint failure stays on repair path vs. real auth challenge pauses immediately (AC 3 & AC 4)
        let ci = try makeCIScenario()
        try await checkNegatedAuthRepair(context, ci)
        try await checkRealAuthPause(context, ci)

        // MARK: Scenario 3 — Post-final-verification read-only evidence gathering + recheck in same run (AC 5 & AC 6, DEC-038)
        try await checkReadOnlyEvidence(context)

        // MARK: Scenario 4 — Post-final-verification new write gated by owner approval + same-run replan (AC 7 & AC 8, DEC-038)
        try await checkOwnerApprovedWrite(context)

        for execution in active.all where execution.isActive {
            execution.shutdown(appClosing: false)
        }
        service.stop()
        for _ in 0..<300 where AgentProcesses.count != 0 { try await Task.sleep(nanoseconds: 100_000_000) }
        XCTAssertEqual(AgentProcesses.count, 0, "local helper processes did not stop")
    }

    private func makeProxyScenario() throws -> CockpitProxyScenario {
        let primary = "Restart local proxy on port 8080"
        let altA = "Switch to fallback staging port 9090"
        let altB = "Clear stale build cache and rebuild artifacts"
        let prereq = CockpitStep(
            title: "Start local proxy",
            agent: "Codex",
            assignment: "Verify local proxy on port 8080",
            completionCondition: "Proxy responds",
            isPrerequisite: true,
            recovery: CockpitStepRecovery(assignment: primary, maxAttempts: 3, alternateAssignments: [altA, altB])
        )
        let verify = CockpitStep(
            title: "Verify",
            agent: "Codex",
            assignment: "Verify service health",
            completionCondition: "Service healthy"
        )
        let plan = CockpitPlan(
            goal: "Verify service health",
            controls: CockpitControls(),
            scenarios: [],
            steps: [prereq, verify],
            successCriteria: ["Service healthy"],
            unavailableOutcomes: [],
            alternatives: [],
            productionQA: nil
        )
        let approval = try XCTUnwrap(CockpitApproval(plan: plan, productionConfirmed: false))
        let prereqID = prereq.id.uuidString
        let verifyID = verify.id.uuidString
        return CockpitProxyScenario(primary: primary, altA: altA, altB: altB, plan: plan, approval: approval,
                                    prereqID: prereqID, verifyID: verifyID)
    }

    private func makeCIScenario() throws -> CockpitCIScenario {
        var ciControls = CockpitControls()
        ciControls.fixBugs = true
        let ciStep = CockpitStep(
            title: "Check PR CI",
            agent: "Codex",
            assignment: "Verify pull request CI checks",
            completionCondition: "All CI checks green",
            isPrerequisite: true,
            kind: .checks,
            recovery: .ciRepair(branch: "feat/demo")
        )
        let finalStep = CockpitStep(
            title: "Verify CI",
            agent: "Codex",
            assignment: "Confirm CI checks are green",
            completionCondition: "CI green"
        )
        let ciPlan = CockpitPlan(
            goal: "Keep PR CI green",
            controls: ciControls,
            scenarios: [],
            steps: [ciStep, finalStep],
            successCriteria: ["CI green"],
            unavailableOutcomes: [],
            alternatives: [],
            productionQA: nil
        )
        let ciApproval = try XCTUnwrap(CockpitApproval(plan: ciPlan, productionConfirmed: false))
        let ciStepID = ciStep.id.uuidString
        let finalStepID = finalStep.id.uuidString
        return CockpitCIScenario(plan: ciPlan, approval: ciApproval, stepID: ciStepID, finalStepID: finalStepID)
    }
}
