import Foundation
import MarkViewCore
import XCTest
@testable import MarkView

struct CockpitRoutedPrerequisite: Sendable {
    var reply: CockpitHostReply
    var decision: CockpitRecoveryDecision?
}

struct CockpitRoutedFinal: Sendable {
    var reply: CockpitHostReply
    var verdict: CockpitCompletionVerdict?
    var decision: CockpitPostVerificationDecision?
}

/// Why the run stops for the owner and what the owner is asked for.
struct CockpitOwnerStop {
    let cause: CockpitPauseHandoff.Cause
    let neededAction: String
    let externalAuthorization: Bool
}

/// Shared strict-concurrency-safe helpers for the unattended continuation packaged-runtime integration test.
enum CockpitUnattendedFixture {
    @MainActor
    static func waitUntil(timeoutSeconds: Double = 20, _ condition: @MainActor () -> Bool) async throws {
        let iterations = Int(timeoutSeconds * 10)
        for _ in 0..<iterations where !condition() {
            try await Task.sleep(nanoseconds: 100_000_000)
        }
    }

    @MainActor
    static func stopPaused(_ execution: CockpitExecution) async throws {
        try await execution.control("stop")
        try await waitUntil { !execution.isActive }
        XCTAssertFalse(execution.isActive, "paused execution did not stop cleanly")
    }

    static func criterionProgress(
        criterion: String,
        evidence: String,
        passNumber: Int = 1,
        met: Bool = true
    ) -> CockpitProgress {
        CockpitProgress(
            passNumber: passNumber,
            activity: "Final verification",
            scenarioCoverage: [],
            bugs: [],
            fixes: [],
            latestChange: evidence,
            blockers: [],
            buildLogPath: nil,
            criteriaResults: [CockpitCriterionResult(criterion: criterion, met: met, evidence: evidence)]
        )
    }

    @MainActor
    static func routePrerequisiteFailure(
        reply initialReply: CockpitHostReply,
        task: CockpitHostTask,
        execution: CockpitExecution
    ) -> CockpitRoutedPrerequisite {
        var reply = initialReply
        guard let run = execution.record,
              let stepID = UUID(uuidString: task.step.id),
              let stepIndex = run.plan.steps.firstIndex(where: { $0.id == stepID }) else {
            return CockpitRoutedPrerequisite(reply: reply, decision: nil)
        }
        let step = run.plan.steps[stepIndex]
        let tried = execution.triedRemedies(forStep: task.step.id)
        let decision = diagnose(step, run: run, result: reply.result, spent: (task.recoveryAttempt, tried), execution: execution)
        switch decision {
        case .tryRemedy(let assignment, _):
            reply.result.nextRecoveryAssignment = remedy(assignment, step: step, task: task, tried: tried)
            reply.result.pauseForOwner = nil
        case .proposeSubstitution:
            stopForOwner(&reply.result)
        case .pauseForOwner(let cause, let neededAction, let externalAuth):
            stopForOwner(&reply.result)
            ask(neededAction, in: &reply.result)
            let summary = CockpitText.firstLine(reply.result.detail)
            execution.setPauseHandoff(handoff(
                at: CockpitPauseStep(id: stepID, number: stepIndex + 1, title: step.title),
                for: CockpitOwnerStop(cause: cause, neededAction: neededAction, externalAuthorization: externalAuth),
                summary: summary.isEmpty ? "\(step.title) could not proceed." : summary,
                preserved: run.steps.filter { $0.status == .passed }.count
            ))
        }
        return CockpitRoutedPrerequisite(reply: reply, decision: decision)
    }

    @MainActor
    private static func diagnose(_ step: CockpitStep, run: CockpitRun, result: CockpitHostResult,
                                 spent: (attempt: Int?, tried: [String]), execution: CockpitExecution) -> CockpitRecoveryDecision {
        let priorFailureDetails = run.allResults
            .filter { $0.stepID == step.id && !$0.passed }
            .map(\.detail)
        let attemptsUsed = spent.attempt ?? (run.recoveryAttempts ?? 0)
        let maxAttempts = step.recovery?.boundedAttempts ?? CockpitStepRecovery.maxAllowedAttempts
        return CockpitRecoveryPlanner.diagnose(CockpitRecoveryRequest(
            step: step,
            plan: run.plan,
            failure: CockpitFailureReport(
                detail: result.detail,
                neededInput: result.neededInput,
                cause: result.failureCause,
                priorDetails: priorFailureDetails
            ),
            attempts: CockpitAttemptBudget(used: attemptsUsed, max: maxAttempts, tried: spent.tried),
            conditions: conditions(execution)
        ))
    }

    /// The step's own remedy goes first when a plain run of the step fails; after that, the planner's choice.
    private static func remedy(_ assignment: String, step: CockpitStep, task: CockpitHostTask, tried: [String]) -> String {
        if task.recoveryAttempt == nil,
           let primary = step.recovery?.trimmedAssignment,
           !primary.isEmpty,
           !tried.contains(primary) {
            return primary
        }
        return assignment
    }

    @MainActor
    private static func conditions(_ execution: CockpitExecution) -> CockpitRecoveryConditions {
        return CockpitRecoveryConditions(
            liveSwitches: execution.liveCuts,
            limits: CockpitRunLimits(remainingTimeSeconds: execution.remainingTimeSeconds(), remainingFixCycles: execution.remainingFixCycles())
        )
    }

    private static func stopForOwner(_ result: inout CockpitHostResult) {
        result.pauseForOwner = true
        result.nextRecoveryAssignment = nil
        result.nextRecoveryReadOnly = nil
    }

    private static func ask(_ neededAction: String, in result: inout CockpitHostResult) {
        if result.neededInput?.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ?? true {
            result.neededInput = neededAction
        }
    }

    private static func handoff(at step: CockpitPauseStep, for stop: CockpitOwnerStop, summary: String, preserved passedCount: Int) -> CockpitPauseHandoff {
        CockpitPauseHandoff(
            stepID: step.id,
            stepNumber: step.number,
            stepTitle: step.title,
            cause: stop.cause,
            causeSummary: summary,
            triedActions: [],
            neededAction: stop.neededAction,
            externalAuthorizationRequired: stop.externalAuthorization,
            recommendedActions: [.retryStep, .openPlanForReview],
            preservedPassedSteps: passedCount
        )
    }

    @MainActor
    static func routeFinalVerification(
        reply initialReply: CockpitHostReply,
        task: CockpitHostTask,
        execution: CockpitExecution
    ) -> CockpitRoutedFinal {
        var reply = initialReply
        guard let run = execution.record,
              let stepID = UUID(uuidString: task.step.id),
              let stepIndex = run.plan.steps.firstIndex(where: { $0.id == stepID }) else {
            return CockpitRoutedFinal(reply: reply, verdict: nil, decision: nil)
        }
        let finalStep = run.plan.steps[stepIndex]
        let preview = previewed(run, stepID: stepID, result: reply.result)
        let verdict = CockpitCompletionVerifier.evaluate(preview)
        if verdict.status == .succeeded && reply.result.passed {
            if run.pendingWriteApproval != nil {
                execution.setPendingWriteApproval(nil)
            }
            return CockpitRoutedFinal(reply: reply, verdict: verdict, decision: .verified)
        }
        let decision = planAfterVerification(preview, verdict: verdict, answer: (finalStep, task, reply.result), execution: execution)
        let paused = (id: finalStep.id, step: CockpitPauseStep(id: finalStep.id, number: stepIndex + 1, title: finalStep.title))
        let preserved = preview.steps.prefix(stepIndex).filter { $0.status == .passed }.count
        apply(decision, to: &reply.result, at: (paused, preserved), summary: verdict.summary, execution: execution)
        return CockpitRoutedFinal(reply: reply, verdict: verdict, decision: decision)
    }

    @MainActor
    private static func apply(_ decision: CockpitPostVerificationDecision, to result: inout CockpitHostResult,
                              at stop: (paused: (id: UUID, step: CockpitPauseStep), preserved: Int), summary: String,
                              execution: CockpitExecution) {
        switch decision {
        case .verified:
            break
        case .gatherFreshEvidence(let assignment, _, _):
            recover(&result, assignment: assignment, readOnly: true)
        case .invokeAuthorizedRepair(let assignment, _, _):
            recover(&result, assignment: assignment, readOnly: false)
        case .requestOwnerWriteApproval(let proposedAction, let missingCriteria, let reason):
            result.passed = false
            stopForOwner(&result)
            result.neededInput = proposedAction
            requestWrite(CockpitPendingWriteRequest(missingCriteria: missingCriteria, proposedAction: proposedAction, reason: reason),
                         at: stop.paused, preserved: stop.preserved, execution: execution)
        case .pauseForOwner(let cause, let neededAction, let externalAuth):
            result.passed = false
            stopForOwner(&result)
            ask(neededAction, in: &result)
            execution.setPauseHandoff(handoff(
                at: stop.paused.step, for: CockpitOwnerStop(cause: cause, neededAction: neededAction, externalAuthorization: externalAuth),
                summary: summary, preserved: stop.preserved
            ))
        }
    }

    private static func previewed(_ run: CockpitRun, stepID: UUID, result: CockpitHostResult) -> CockpitRun {
        run.previewingStepResult(
            stepID: stepID,
            .init(passed: result.passed,
            detail: result.detail,
            build: result.build,
            scenarioID: result.scenarioID,
            qaRunID: result.qaRunID,
            progress: result.progress,
            neededInput: result.neededInput,
            recoveryAttempt: nil,
            failureCause: result.failureCause)
        )
    }

    @MainActor
    private static func planAfterVerification(_ preview: CockpitRun, verdict: CockpitCompletionVerdict,
                                              answer: (step: CockpitStep, task: CockpitHostTask, result: CockpitHostResult),
                                              execution: CockpitExecution) -> CockpitPostVerificationDecision {
        CockpitCompletionVerifier.planPostVerification(CockpitPostVerificationRequest(
            run: preview,
            finalStep: answer.step,
            verdict: verdict,
            failure: CockpitFailureReport(detail: answer.result.detail, neededInput: answer.result.neededInput, cause: answer.result.failureCause),
            attempts: CockpitAttemptBudget(
                used: preview.recoveryAttempts ?? 0,
                max: CockpitStepRecovery.maxAllowedAttempts,
                tried: execution.triedRemedies(forStep: answer.task.step.id)
            ),
            conditions: conditions(execution)
        ))
    }

    private static func recover(_ result: inout CockpitHostResult, assignment: String, readOnly: Bool) {
        result.passed = false
        result.nextRecoveryAssignment = assignment
        result.nextRecoveryReadOnly = readOnly
        result.pauseForOwner = nil
    }

    @MainActor
    private static func requestWrite(_ write: CockpitPendingWriteRequest, at paused: (id: UUID, step: CockpitPauseStep), preserved passedCount: Int,
                                     execution: CockpitExecution) {
        let request = CockpitPendingWriteApproval(
            stepID: paused.id,
            missingCriteria: write.missingCriteria,
            proposedAction: write.proposedAction,
            reason: write.reason
        )
        execution.setPendingWriteApproval(request)
        let handoff = CockpitPauseHandoff.makeForPendingWrite(
            step: paused.step,
            request: write,
            history: CockpitPausedWork(triedActions: [], preservedPassedSteps: passedCount)
        )
        execution.setPauseHandoff(handoff)
    }
}
