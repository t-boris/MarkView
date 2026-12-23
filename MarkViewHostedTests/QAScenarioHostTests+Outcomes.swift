import Foundation
import os
import XCTest
@testable import MarkView

extension QAScenarioHostTests {
    func checkVerdicts() {
        checkVerdictsOfRunSteps()
        checkVerdictsOfBlockedAndUncoveredChecks()
        checkVerdictsOfConditionsAndStops()
        checkOutcomeKinds()
    }

    func checkVerdictsOfRunSteps() {
        let passed = machine(false, [.baselineEstablished, .nodeMet("n1"), .nodeMet("n2"), .allNodesDone])
        check("check: a branch whose steps and checks all held passed", passed.verdict?.outcome == .passed && passed.phase == .finished && passed.nodesMet == ["n1", "n2"])
        check("check: a passed check is completed and makes no bug", passed.verdict?.outcome.isCompleted == true && passed.verdict?.outcome.createsBug == false)

        let failed = machine(false, [.baselineEstablished, .nodeMet("n1"), .checkNotMet("n3", "No confirmation")])
        check("check: a check that did not hold is failed", failed.verdict?.outcome == .failed && failed.verdict?.node == "n3" && failed.verdict?.reason == "No confirmation")
        check("check: a failed check is completed and makes a bug", failed.verdict?.outcome.isCompleted == true && failed.verdict?.outcome.createsBug == true)

        let noBaseline = machine(false, [.baselineFailed(.baselineNotEstablished, "The cart could not be emptied"), .nodeMet("n1"), .allNodesDone])
        check("check: a baseline that cannot be established makes the branch blocked", noBaseline.verdict?.outcome == .blocked && noBaseline.verdict?.blockReason == .baselineNotEstablished)
        check("check: ... it is not reported as completed, whatever follows", noBaseline.verdict?.outcome.isCompleted == false && noBaseline.ignored.count == 2)
    }

    func checkVerdictsOfBlockedAndUncoveredChecks() {
        let noLaunch = machine(false, [.baselineFailed(.launchFailed, "The application did not start"), .allNodesDone])
        check("check: a native application that cannot be launched is blocked, not completed",
              noLaunch.verdict?.outcome == .blocked && noLaunch.verdict?.blockReason == .launchFailed && noLaunch.verdict?.outcome.isCompleted == false)

        let stuck = machine(false, [.baselineEstablished, .cannotProceed("n2", .elementNotFound, "No pay button")])
        check("check: a step that cannot be done makes the branch blocked", stuck.verdict?.outcome == .blocked && stuck.verdict?.node == "n2" && stuck.verdict?.blockReason == .elementNotFound)

        let uncovered = machine(true, [.baselineEstablished, .conditionNotAchieved("The delay did not show"), .nodeMet("n1"), .allNodesDone])
        check("check: a condition that was not achieved leaves the branch uncovered", uncovered.verdict?.outcome == .uncovered && uncovered.verdict?.reason == "The delay did not show")
        check("check: ... the branch is not executed and cannot pass afterwards", uncovered.nodesMet.isEmpty && uncovered.ignored.count == 2)
        check("check: an uncovered branch is not completed and makes no bug", uncovered.verdict?.outcome.isCompleted == false && uncovered.verdict?.outcome.createsBug == false)
    }

    func checkVerdictsOfConditionsAndStops() {
        let premature = machine(true, [.baselineEstablished, .nodeMet("n1"), .allNodesDone])
        check("check: a branch with a condition cannot run before the condition is verified", premature.verdict == nil && premature.phase == .condition && premature.ignored.count == 2)
        let verified = machine(true, [.baselineEstablished, .conditionVerified, .nodeMet("n1"), .allNodesDone])
        check("check: once the condition is verified the branch runs and can pass", verified.verdict?.outcome == .passed)

        check("check: nothing runs before the baseline", machine(false, [.nodeMet("n1"), .allNodesDone]).verdict == nil)
        check("check: a condition is not verified before the baseline", machine(true, [.conditionVerified, .conditionNotAchieved("x")]).verdict == nil)
        check("check: a branch without a condition goes straight from the baseline to execution", machine(false, [.baselineEstablished]).phase == .execution)

        for phase in [[QACheckEvent](), [.baselineEstablished], [.baselineEstablished, .conditionVerified, .nodeMet("n1")]] {
            let stopped = machine(true, phase + [.interrupted(.stoppedByUser, "Stopped by the person")])
            check("check: a stop is interrupted after \(phase.count) event(s)", stopped.verdict?.outcome == .interrupted && stopped.verdict?.interruption == .stoppedByUser)
        }
        let crash = machine(false, [.baselineEstablished, .interrupted(.applicationCrashed, "The application quit")])
        check("check: an interrupted check is not completed and makes a bug", crash.verdict?.outcome.isCompleted == false && crash.verdict?.outcome.createsBug == true)

        let final = machine(false, [.baselineEstablished, .checkNotMet("n3", "x"), .interrupted(.stoppedByUser, "stop"), .allNodesDone])
        check("check: the first verdict is final", final.verdict?.outcome == .failed && final.ignored.count == 2)
    }

    func checkOutcomeKinds() {
        check("outcomes: failed, blocked and interrupted are distinct", Set([QAOutcome.failed, .blocked, .interrupted].map(\.rawValue)).count == 3)
        check("outcomes: bugs for failed, blocked and interrupted only",
              QAOutcome.allCases.filter(\.createsBug) == [.failed, .blocked, .interrupted])
        check("outcomes: each bug title names its outcome",
              QAOutcome.failed.bugTitlePrefix == "QA failed" && QAOutcome.blocked.bugTitlePrefix == "QA blocked" && QAOutcome.interrupted.bugTitlePrefix == "QA interrupted")
        check("outcomes: no title where there is no bug", QAOutcome.passed.bugTitlePrefix == nil && QAOutcome.uncovered.bugTitlePrefix == nil)
        check("outcomes: completed means a verdict about the product", QAOutcome.allCases.filter(\.isCompleted) == [.passed, .failed])
    }

    func checkRunRecord() {
        var run = QARunRecord(id: "20261109-120000-ab12", scenarioID: "checkout", targetID: "local", targetKind: .local, selected: [main, slow, declined], startedAt: now)
        checkRunRecordsEachBranch(run: &run)
        checkRunCompletion(run: &run)
    }

    func checkRunRecordsEachBranch(run: inout QARunRecord) {
        check("run: every selected branch is listed, none has an outcome yet", run.lines.map(\.branch) == [main, slow, declined] && run.lines.allSatisfy { $0.outcome == nil } && run.pending == 3 && !run.isFinished)
        check("run: a result is stored for its own branch", run.record(branchResult(slow, .failed, reason: "no spinner")))
        check("run: the other branches are not touched", run.lines.map(\.outcome) == [nil, .failed, nil] && run.lines[1].reason == "no spinner")
        check("run: a branch has one result, the first", !run.record(branchResult(slow, .passed)) && run.lines[1].outcome == .failed)
        check("run: a branch that was not selected is refused", !run.record(branchResult("n1>zz", .passed)) && run.results.count == 1)
    }

    func checkRunCompletion(run: inout QARunRecord) {
        run.record(branchResult(main, .passed))
        run.record(branchResult(declined, .uncovered))
        check("run: finished when every selected branch has its result", run.isFinished && run.pending == 0)
        check("run: counts per outcome", run.count(.passed) == 1 && run.count(.failed) == 1 && run.count(.uncovered) == 1 && run.count(.blocked) == 0)
        check("run: the results that become bugs", run.bugResults.map(\.branch) == [slow])
    }

    func machine(_ conditionRequired: Bool, _ events: [QACheckEvent]) -> QACheckMachine {
        var machine = QACheckMachine(conditionRequired: conditionRequired)
        for event in events { machine.apply(event) }
        return machine
    }

    func branchResult(_ branch: String, _ outcome: QAOutcome, reason: String = "r") -> QACheckResult {
        QACheckResult(branch: branch, verdict: QACheckVerdict(outcome: outcome, reason: reason), startedAt: now, finishedAt: now)
    }
}
