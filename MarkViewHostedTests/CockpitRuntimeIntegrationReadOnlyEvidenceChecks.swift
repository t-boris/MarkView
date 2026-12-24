import Foundation
import MarkViewCore
import XCTest
@testable import MarkView

extension CockpitRuntimeIntegrationHostTests {
    @MainActor func checkReadOnlyEvidence(_ context: CockpitUnattendedContext) async throws {
        let (plan, implID, verifyID) = makeEvidencePlan()
        let approval = try XCTUnwrap(CockpitApproval(plan: plan, productionConfirmed: false))

        let events = CockpitHostEvents()
        let decisions = CockpitDecisionLog()
        let holder = CockpitExecutionHolder()
        let execution = CockpitExecution(root: context.root, service: context.service,
                                         handler: readOnlyEvidenceHost((events, decisions, holder), implement: implID, verify: verifyID))
        holder.execution = execution
        context.active.all.append(execution)
        try await execution.start(plan: plan, approval: approval, step: 0)
        try await CockpitUnattendedFixture.waitUntil { execution.state?.status == "finished" && !execution.isActive }

        let tasks = await events.tasks
        let verdicts = await decisions.verdicts
        let postDecisions = await decisions.postVerifications
        XCTAssertEqual(execution.state?.status, "finished")
        XCTAssertEqual(tasks.count, 4, "expected [impl, final(missing evidence), recover:1(readOnly), final(verified)]")
        if tasks.count == 4 { checkEvidenceOrder(tasks, implement: implID, verify: verifyID) }
        XCTAssertEqual(verdicts.first?.status, .incomplete)
        if case .gatherFreshEvidence = postDecisions.first {
            // Expected read-only evidence gathering decision.
        } else {
            XCTFail("expected .gatherFreshEvidence after missing criteriaResults, got \(String(describing: postDecisions.first))")
        }
        XCTAssertEqual(verdicts.last?.status, .succeeded)

        let saved = try CockpitRunStore.load(try XCTUnwrap(execution.runID), root: context.root)
        XCTAssertEqual(saved.status, .finished)
        XCTAssertEqual(saved.completionVerdict.status, .succeeded)
        XCTAssertEqual(saved.steps.first?.status, .passed)
        XCTAssertEqual(saved.results.first?.build, "b1")
        XCTAssertTrue(CockpitReliabilityMetrics.summarize(saved).isVerifiedUnattendedCompletion)
    }

    private func makeEvidencePlan() -> (plan: CockpitPlan, implementID: String, verifyID: String) {
        let implStep = CockpitStep(
            title: "Implement",
            agent: "Codex",
            assignment: "Implement feature",
            completionCondition: "Feature implemented"
        )
        let verifyStep = CockpitStep(
            title: "Final verification",
            agent: "Codex",
            assignment: "Verify feature criteria",
            completionCondition: "Feature verified",
            isPrerequisite: false
        )
        let plan = CockpitPlan(
            goal: "Deliver verified feature",
            controls: CockpitControls(),
            scenarios: [],
            steps: [implStep, verifyStep],
            successCriteria: ["Feature verified"],
            unavailableOutcomes: [],
            alternatives: [],
            productionQA: nil
        )
        return (plan, implStep.id.uuidString, verifyStep.id.uuidString)
    }

    private func checkEvidenceOrder(_ tasks: [CockpitHostTask], implement implID: String, verify verifyID: String) {
        XCTAssertEqual(tasks[0].step.id, implID)
        XCTAssertNil(tasks[0].recoveryAttempt)
        XCTAssertEqual(tasks[1].step.id, verifyID)
        XCTAssertEqual(tasks[1].isFinalStep, true)
        XCTAssertNil(tasks[1].recoveryAttempt)
        XCTAssertEqual(tasks[2].step.id, verifyID)
        XCTAssertEqual(tasks[2].recoveryAttempt, 1)
        XCTAssertEqual(tasks[2].recoveryReadOnly, true, "evidence gathering after final verification must run read-only")
        XCTAssertEqual(tasks[3].step.id, verifyID)
        XCTAssertEqual(tasks[3].isFinalStep, true)
        XCTAssertNil(tasks[3].recoveryAttempt)
    }

    private func readOnlyEvidenceHost(_ probes: CockpitFinalProbes, implement implID: String, verify verifyID: String)
        -> @Sendable (CockpitHostTask) async -> CockpitHostReply {
        let (events, _, holder) = probes
        return { task in
            await events.add(task)
            if task.step.id == implID {
                return CockpitHostReply(
                    result: CockpitHostResult(passed: true, detail: "Feature implemented", build: "b1"),
                    error: ""
                )
            }
            if task.recoveryAttempt != nil {
                await holder.recordTried(task)
                return CockpitHostReply(
                    result: CockpitHostResult(passed: true, detail: "Gathered fresh test log evidence", build: ""),
                    error: ""
                )
            }
            let hasFreshEvidence = task.priorResults.contains {
                $0.stepID == verifyID && $0.result.recoveryAttempt == 1 && $0.result.passed
            }
            let rawReply: CockpitHostReply
            if !hasFreshEvidence {
                rawReply = CockpitHostReply(
                    result: CockpitHostResult(passed: true, detail: "Verification ran without structured criteriaResults", build: "", progress: nil),
                    error: ""
                )
            } else {
                rawReply = CockpitHostReply(
                    result: CockpitHostResult(
                        passed: true,
                        detail: "Feature verified with fresh test logs",
                        build: "",
                        progress: CockpitUnattendedFixture.criterionProgress(criterion: "Feature verified", evidence: "Fresh test log confirmed feature passes", passNumber: 2)
                    ),
                    error: ""
                )
            }
            return await Self.routedFinalReply(rawReply, task, probes: probes)
        }
    }

    /// Routes the final step's answer as the app does and records what the verifier and the planner decided.
    static func routedFinalReply(_ rawReply: CockpitHostReply, _ task: CockpitHostTask, probes: CockpitFinalProbes) async -> CockpitHostReply {
        let (_, decisions, holder) = probes
        let routed = await holder.routeFinal(rawReply, task)
        if let verdict = routed.verdict { await decisions.addVerdict(verdict) }
        if let decision = routed.decision { await decisions.addPostVerification(decision) }
        return routed.reply
    }
}
