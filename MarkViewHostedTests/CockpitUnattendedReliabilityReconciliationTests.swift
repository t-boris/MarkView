import Foundation
import MarkViewCore
import XCTest
@testable import MarkView

private struct CockpitInterruptedFixture {
    let run: CockpitRun
    let prStep: CockpitStep
    let approval: CockpitApproval
}

extension CockpitUnattendedReliabilityHostTests {
    func testInterruptionReconciliationAutoContinuesWhileOpenAndRequiresOwnerDecisionAfterAppCloseOrUnknownOutcome() throws {
        let interrupted = try makeInterruptedPullRequestRun()
        let completedOutcome = try checkCompletedStepContinuesWhileOpen(interrupted)
        checkClosedAppAsksTheOwner(interrupted, outcome: completedOutcome)
        let cleanSnap = CockpitStepAudit.Snapshot(isGitRepository: true, head: "abc123", files: ["a.swift": "h1"], scenarios: [])
        let noPRDelivery = CockpitDeliveryEvidence(head: "abc123", currentBranch: "feat/recon", branchExists: true, github: true)
        checkNoEffectsRetries(interrupted, clean: cleanSnap, delivery: noPRDelivery)
        checkUnknownEffectsAskTheOwner(interrupted, clean: cleanSnap, delivery: noPRDelivery)
    }

    private func makeInterruptedPullRequestRun() throws -> CockpitInterruptedFixture {
        var checklist = DefinitionOfDone(items: DefinitionOfDone.builtIn)
        for i in checklist.items.indices { checklist.items[i].mode = .skip }
        let feature = CockpitFeatureContext(slug: "recon", title: "Recon", folder: "docs/features/recon", branch: "feat/recon", done: checklist, mandatory: [])
        let prStep = step("Open PR", prerequisite: true, kind: .pullRequest)
        let finalStep = step("Final check", prerequisite: true, kind: .final)
        let plan = makePlan(steps: [prStep, finalStep], feature: feature)
        let approval = try XCTUnwrap(CockpitApproval(plan: plan, productionConfirmed: false))

        var run = CockpitRun(plan: plan)
        XCTAssertTrue(run.start(approval: approval, at: 0))
        run.prepareAfterRestart(reason: "Transient disconnect", appClosed: false)
        return CockpitInterruptedFixture(run: run, prStep: prStep, approval: approval)
    }

    private func checkCompletedStepContinuesWhileOpen(_ interrupted: CockpitInterruptedFixture) throws -> CockpitReconciliationOutcome {
        let (run, prStep, approval) = (interrupted.run, interrupted.prStep, interrupted.approval)
        // Case 1: External evidence confirms interrupted PR step actually completed -> auto-continue while MarkView stays open (DEC-032).
        var completedDelivery = CockpitDeliveryEvidence(head: "abc123", currentBranch: "feat/recon", branchExists: true, github: true)
        completedDelivery.pullRequest = .init(number: 42, url: "https://example.invalid/42", state: "OPEN", headSHA: "abc123", mergeCommit: nil)
        let completedOutcome = CockpitReconciliation.reconcile(CockpitInterruption(
            step: prStep,
            stepIndex: 0,
            run: run,
            beforeSnapshot: nil,
            afterSnapshot: nil,
            delivery: completedDelivery
        ))
        guard case .completedVerified(let ev, _) = completedOutcome else {
            XCTFail("Expected completedVerified, got \(completedOutcome)")
            throw CockpitFixtureFailure("the expected outcome was not reached")
        }
        XCTAssertTrue(ev.contains("#42"))

        let openDecision = CockpitReconciliation.decide(
            outcome: completedOutcome,
            resumption: CockpitResumption(run: run, stepIndex: 0, appClosed: false, approval: approval)
        )
        guard case .autoContinueCompleted(let nextIndex, _, _) = openDecision else {
            XCTFail("Expected autoContinueCompleted while MarkView stays open, got \(openDecision)")
            throw CockpitFixtureFailure("the expected outcome was not reached")
        }
        XCTAssertEqual(nextIndex, 1)
        return completedOutcome
    }

    private func checkClosedAppAsksTheOwner(_ interrupted: CockpitInterruptedFixture, outcome completedOutcome: CockpitReconciliationOutcome) {
        let (run, approval) = (interrupted.run, interrupted.approval)
        // Case 2: Same verified outcome, EXCEPT MarkView closed -> MUST require explicit owner decision (DEC-032 AC #8)!
        let closedDecision = CockpitReconciliation.decide(
            outcome: completedOutcome,
            resumption: CockpitResumption(run: run, stepIndex: 0, appClosed: true, approval: approval)
        )
        guard case .requireOwnerDecision(let closedReason, _) = closedDecision else {
            return XCTFail("Expected requireOwnerDecision when MarkView closed, got \(closedDecision)")
        }
        XCTAssertTrue(closedReason.contains("MarkView closed"))
    }

    private func checkNoEffectsRetries(_ interrupted: CockpitInterruptedFixture, clean cleanSnap: CockpitStepAudit.Snapshot,
                                       delivery noPRDelivery: CockpitDeliveryEvidence) {
        let (run, prStep, approval) = (interrupted.run, interrupted.prStep, interrupted.approval)
        // Case 3: Interrupted operation left NO local/external effects -> auto-retry once while open (AC #6).
        let cleanOutcome = CockpitReconciliation.reconcile(CockpitInterruption(
            step: prStep,
            stepIndex: 0,
            run: run,
            beforeSnapshot: cleanSnap,
            afterSnapshot: cleanSnap,
            delivery: noPRDelivery,
            preStepDelivery: noPRDelivery
        ))
        guard case .noEffectsVerified = cleanOutcome else {
            return XCTFail("Expected noEffectsVerified, got \(cleanOutcome)")
        }
        let retryDecision = CockpitReconciliation.decide(
            outcome: cleanOutcome,
            resumption: CockpitResumption(run: run, stepIndex: 0, appClosed: false, approval: approval, reconciliationRetriesUsed: 0)
        )
        guard case .autoContinueRetry(let retryIndex, _) = retryDecision else {
            return XCTFail("Expected autoContinueRetry for verified clean slate, got \(retryDecision)")
        }
        XCTAssertEqual(retryIndex, 0)
    }

    private func checkUnknownEffectsAskTheOwner(_ interrupted: CockpitInterruptedFixture, clean cleanSnap: CockpitStepAudit.Snapshot,
                                                delivery noPRDelivery: CockpitDeliveryEvidence) {
        let (run, prStep, approval) = (interrupted.run, interrupted.prStep, interrupted.approval)
        // Case 4: Dirty files / moved HEAD -> outcome unknown -> MUST pause and require owner decision (AC #7).
        let dirtySnap = CockpitStepAudit.Snapshot(isGitRepository: true, head: "def456", files: ["a.swift": "h2"], scenarios: [])
        let unknownOutcome = CockpitReconciliation.reconcile(CockpitInterruption(
            step: prStep,
            stepIndex: 0,
            run: run,
            beforeSnapshot: cleanSnap,
            afterSnapshot: dirtySnap,
            delivery: noPRDelivery
        ))
        guard case .unknown(_, let effects) = unknownOutcome else {
            return XCTFail("Expected unknown when HEAD and files changed, got \(unknownOutcome)")
        }
        XCTAssertFalse(effects.isEmpty)
        let unknownDecision = CockpitReconciliation.decide(
            outcome: unknownOutcome,
            resumption: CockpitResumption(run: run, stepIndex: 0, appClosed: false, approval: approval)
        )
        guard case .requireOwnerDecision = unknownDecision else {
            return XCTFail("Expected requireOwnerDecision for unknown outcome, got \(unknownDecision)")
        }
    }
}
