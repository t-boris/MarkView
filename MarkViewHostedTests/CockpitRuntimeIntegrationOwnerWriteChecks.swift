import Foundation
import MarkViewCore
import XCTest
@testable import MarkView

extension CockpitRuntimeIntegrationHostTests {
    @MainActor func checkOwnerApprovedWrite(_ context: CockpitUnattendedContext) async throws {
        let scenario = try makeExportScenario()
        let (implStep, verifyStep, plan) = (scenario.implStep, scenario.verifyStep, scenario.plan)
        let implID = implStep.id.uuidString, verifyID = verifyStep.id.uuidString

        let events = CockpitHostEvents()
        let decisions = CockpitDecisionLog()
        let holder = CockpitExecutionHolder()
        let execution = CockpitExecution(root: context.root, service: context.service,
                                         handler: exportHost((events, decisions, holder), implement: implID, verify: verifyID))
        holder.execution = execution
        context.active.all.append(execution)
        try await execution.start(plan: plan, approval: scenario.approval, step: 0)
        try await CockpitUnattendedFixture.waitUntil {
            execution.state?.status == "paused"
                && execution.record?.status == .paused
                && execution.record?.pendingWriteApproval != nil
        }

        let originalRunID = try XCTUnwrap(execution.runID)
        let pendingWrite = try await checkPausedForWrite(execution, decisions: decisions)
        let insertedWriteStepID = try await approveWrite(pendingWrite, execution, plan: plan)

        let tasks = await events.tasks
        XCTAssertEqual(execution.state?.status, "finished")
        XCTAssertEqual(tasks.count, 4, "expected [impl, final(unmet), ownerApprovedWrite, final(verified)]")
        if tasks.count == 4 {
            XCTAssertEqual(tasks[0].step.id, implID)
            XCTAssertEqual(tasks[1].step.id, verifyID)
            XCTAssertEqual(tasks[2].step.id, insertedWriteStepID.uuidString)
            XCTAssertEqual(tasks[3].step.id, verifyID)
            XCTAssertEqual(tasks[3].isFinalStep, true)
        }

        let saved = try CockpitRunStore.load(originalRunID, root: context.root)
        checkResumedRun(saved, id: originalRunID, scenario, inserted: insertedWriteStepID)
    }

    private func makeExportScenario() throws -> CockpitExportScenario {
        let implStep = CockpitStep(
            title: "Implement",
            agent: "Codex",
            assignment: "Implement JSON export",
            completionCondition: "JSON export implemented"
        )
        let verifyStep = CockpitStep(
            title: "Final verification",
            agent: "Codex",
            assignment: "Verify JSON export persists",
            completionCondition: "Export persists JSON",
            isPrerequisite: false
        )
        let plan = CockpitPlan(
            goal: "Persist JSON export",
            controls: CockpitControls(),
            scenarios: [],
            steps: [implStep, verifyStep],
            successCriteria: ["Export persists JSON"],
            unavailableOutcomes: [],
            alternatives: [],
            productionQA: nil
        )
        let approval = try XCTUnwrap(CockpitApproval(plan: plan, productionConfirmed: false))
        return CockpitExportScenario(implStep: implStep, verifyStep: verifyStep, plan: plan, approval: approval)
    }

    @MainActor private func checkPausedForWrite(_ execution: CockpitExecution, decisions: CockpitDecisionLog) async throws -> CockpitPendingWriteApproval {
        let pendingWrite = try XCTUnwrap(execution.record?.pendingWriteApproval)
        XCTAssertEqual(execution.state?.status, "paused", "unmet final criterion requiring a new write must pause, not finish")
        XCTAssertNotEqual(execution.state?.status, "finished")
        XCTAssertEqual(execution.record?.steps.first?.status, .passed)
        XCTAssertNil(pendingWrite.approved)
        XCTAssertEqual(pendingWrite.missingCriteria, ["Export persists JSON"])
        XCTAssertEqual(execution.record?.effectivePauseHandoff.cause, .needsApproval)
        let initialPostDecisions = await decisions.postVerifications
        if case .requestOwnerWriteApproval = initialPostDecisions.first {
            // Expected owner write approval gate.
        } else {
            XCTFail("expected .requestOwnerWriteApproval for unmet criterion without authorized repair, got \(String(describing: initialPostDecisions.first))")
        }
        return pendingWrite
    }

    /// Approves the write, replans the same run with it and waits for the run to finish; returns the inserted step's id.
    @MainActor private func approveWrite(_ pendingWrite: CockpitPendingWriteApproval, _ execution: CockpitExecution, plan: CockpitPlan) async throws -> UUID {
        let revised = CockpitCompletionVerifier.revisedPlanForApprovedWrite(
            plan: plan,
            approvedWrite: pendingWrite,
            finalStepIndex: 1
        )
        XCTAssertEqual(revised.steps.count, 3)
        XCTAssertEqual(revised.steps[1].ownerApprovedWrite, true)
        let insertedWriteStepID = revised.steps[1].id
        let revisedApproval = try XCTUnwrap(CockpitApproval(plan: revised, productionConfirmed: false, review: CockpitLaunchReview(startingStep: 1)))

        await execution.decidePendingWriteApproval(approved: true)
        XCTAssertEqual(execution.record?.pendingWriteApproval?.approved, true)
        try await execution.replan(revised, approval: revisedApproval, step: 1)
        try await CockpitUnattendedFixture.waitUntil { execution.state?.status == "finished" && !execution.isActive }
        return insertedWriteStepID
    }

    private func checkResumedRun(_ saved: CockpitRun, id originalRunID: UUID, _ scenario: CockpitExportScenario, inserted insertedWriteStepID: UUID) {
        let verifyStep = scenario.verifyStep
        XCTAssertEqual(saved.id, originalRunID, "owner-approved write replan must resume the same run ID")
        XCTAssertEqual(saved.status, .finished)
        XCTAssertEqual(saved.completionVerdict.status, .succeeded)
        XCTAssertEqual(saved.steps.count, 3)
        if saved.steps.count == 3, saved.plan.steps.count == 3 { checkStepsAfterReplan(saved, scenario, inserted: insertedWriteStepID) }
        XCTAssertEqual(saved.results.count, 4)
        XCTAssertEqual(saved.results.first?.build, "b10")
        if saved.results.count == 4 { checkResultHistory(saved, scenario, inserted: insertedWriteStepID) }
        XCTAssertEqual(saved.completionVerdict.resolvedFailures.count, 1)
        XCTAssertEqual(saved.completionVerdict.resolvedFailures.first?.stepID, verifyStep.id)
        XCTAssertTrue(saved.events?.contains(where: { $0.kind == .managed && $0.text.hasPrefix("Owner approved new write action:") }) == true)
        XCTAssertTrue(saved.events?.contains(where: { $0.kind == .revised }) == true)
    }

    private func checkStepsAfterReplan(_ saved: CockpitRun, _ scenario: CockpitExportScenario, inserted insertedWriteStepID: UUID) {
        let (implStep, verifyStep) = (scenario.implStep, scenario.verifyStep)
        XCTAssertEqual(saved.steps[0].stepID, implStep.id)
        XCTAssertEqual(saved.steps[0].status, .passed)
        XCTAssertEqual(saved.steps[1].stepID, insertedWriteStepID)
        XCTAssertEqual(saved.steps[1].status, .passed)
        XCTAssertEqual(saved.plan.steps[1].ownerApprovedWrite, true)
        XCTAssertEqual(saved.steps[2].stepID, verifyStep.id)
        XCTAssertEqual(saved.steps[2].status, .passed)
    }

    private func checkResultHistory(_ saved: CockpitRun, _ scenario: CockpitExportScenario, inserted insertedWriteStepID: UUID) {
        let (implStep, verifyStep) = (scenario.implStep, scenario.verifyStep)
        XCTAssertEqual(saved.results[0].stepID, implStep.id)
        XCTAssertTrue(saved.results[0].passed)
        XCTAssertEqual(saved.results[1].stepID, verifyStep.id)
        XCTAssertFalse(saved.results[1].passed)
        XCTAssertEqual(saved.results[1].progress?.criteriaResults?.first?.met, false)
        XCTAssertEqual(saved.results[2].stepID, insertedWriteStepID)
        XCTAssertTrue(saved.results[2].passed)
        XCTAssertEqual(saved.results[2].build, "b11")
        XCTAssertEqual(saved.results[3].stepID, verifyStep.id)
        XCTAssertTrue(saved.results[3].passed)
        XCTAssertEqual(saved.results[3].progress?.criteriaResults?.first?.met, true)
    }

    private func exportHost(_ probes: CockpitFinalProbes, implement implID: String, verify verifyID: String)
        -> @Sendable (CockpitHostTask) async -> CockpitHostReply {
        let events = probes.0
        return { task in
            await events.add(task)
            if task.step.id == implID {
                return CockpitHostReply(
                    result: CockpitHostResult(passed: true, detail: "Implemented initial export module", build: "b10"),
                    error: ""
                )
            }
            if task.step.id == verifyID {
                let hasApprovedWrite = task.priorResults.contains {
                    $0.stepID != implID && $0.stepID != verifyID && $0.result.passed
                }
                return await Self.routedFinalReply(Self.exportVerification(written: hasApprovedWrite), task, probes: probes)
            }
            // Inserted owner-approved write step (index 1 in the revised plan).
            return CockpitHostReply(
                result: CockpitHostResult(passed: true, detail: "Persisted JSON export writer and verified locally", build: "b11"),
                error: ""
            )
        }
    }

    /// The final step's answer before and after the owner-approved write.
    private static func exportVerification(written hasApprovedWrite: Bool) -> CockpitHostReply {
        let rawReply: CockpitHostReply
        if !hasApprovedWrite {
            rawReply = CockpitHostReply(
                result: CockpitHostResult(
                    passed: false,
                    detail: "Export persists JSON criterion is unmet",
                    build: "",
                    progress: CockpitUnattendedFixture.criterionProgress(
                        criterion: "Export persists JSON",
                        evidence: "JSON output file was not written to disk",
                        passNumber: 1,
                        met: false
                    )
                ),
                error: ""
            )
        } else {
            rawReply = CockpitHostReply(
                result: CockpitHostResult(
                    passed: true,
                    detail: "Export persists JSON verified",
                    build: "",
                    progress: CockpitUnattendedFixture.criterionProgress(
                        criterion: "Export persists JSON",
                        evidence: "Verified JSON file persisted and decoded cleanly",
                        passNumber: 2,
                        met: true
                    )
                ),
                error: ""
            )
        }
        return rawReply
    }
}
