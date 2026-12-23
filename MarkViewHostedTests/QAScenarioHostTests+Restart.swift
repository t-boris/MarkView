import Foundation
import os
import XCTest
@testable import MarkView

extension QAScenarioHostTests {
    func checkRestartAndPause() {
        var tailConfig = QARunner.Config(); tailConfig.startPoint = QAStartPoint(branch: mainLine, node: "n3")
        checkRestartFromStep(tailConfig: tailConfig)
        checkRestartSessions(tailConfig: tailConfig)
        checkPauseAndResume()
        checkPauseContinueElsewhere()
        checkStopWhilePaused()
    }

    func checkRestartFromStep(tailConfig: QARunner.Config) {
        let tail = runScenario(RunOptions(config: tailConfig))
        check("restart: only the chosen tail runs and no preparation repeats", tail.result?.nodesMet == ["n3", "n4", "n5"] && !tail.assistant.asked("Restore the baseline") && !tail.assistant.asked("Sign in as Buyer"))
        check("restart: skipped steps never become a full pass", tail.result?.verdict.outcome == .uncovered && tail.result?.skippedNodes == ["n1", "n2"] && tail.record.startPoint == tailConfig.startPoint)
        var invalidStart = tailConfig; invalidStart.startPoint = QAStartPoint(branch: mainLine, node: "missing")
        check("restart: an invalid start opens no application", runScenario(RunOptions(config: invalidStart)).factory.drivers.isEmpty)
        check("restart: starting mid-scenario still requires approval", runScenario(RunOptions(approve: false, config: tailConfig)).factory.drivers.isEmpty)
    }

    func checkRestartSessions(tailConfig: QARunner.Config) {
        let retained = QARunSessions()
        var keep = QARunner.Config(); keep.keepSessions = true
        let beforeRetry = runScenario(RunOptions(config: keep, sessions: retained))
        check("restart: sessions remain live for an explicit continuation", !beforeRetry.factory.drivers.isEmpty && beforeRetry.factory.drivers.allSatisfy { !$0.closed })
        let afterRetry = runScenario(RunOptions(config: tailConfig, sessions: retained))
        check("restart: continuation reuses existing players without reopening", afterRetry.factory.drivers.isEmpty && afterRetry.result?.nodesMet == ["n3", "n4", "n5"])
        _ = runAsync { await retained.close() }
        check("restart: releasing retained sessions closes every player", beforeRetry.factory.drivers.allSatisfy(\.closed))
    }

    func checkPauseAndResume() {
        let pauseControl = QARunControl()
        var sawPause = false
        let resumed = runScenario(RunOptions(control: pauseControl, observe: { event in
            if case .nodeStarted(_, "n1", _, _) = event { pauseControl.pause() }
            if case .paused(_, true) = event { sawPause = true; DispatchQueue.global().async { pauseControl.resume() } }
        }))
        check("pause: execution acknowledges pause and resumes all steps", sawPause && resumed.result?.verdict.outcome == .passed && resumed.recorder.events.contains { if case .paused(_, false) = $0 { return true }; return false })
    }

    func checkPauseContinueElsewhere() {
        let jumpControl = QARunControl()
        let jumped = runScenario(RunOptions(control: jumpControl, observe: { event in
            if case .nodeStarted(_, "n1", _, _) = event { jumpControl.pause() }
            if case .paused(_, true) = event { DispatchQueue.global().async { jumpControl.resume(at: "n4") } }
        }))
        check("pause: continuing at another step uses the same run and marks omissions", jumped.result?.nodesMet == ["n4", "n5"] && jumped.result?.verdict.outcome == .uncovered && !jumped.assistant.asked("Add a product to the cart"))
    }

    func checkStopWhilePaused() {
        let stopControl = QARunControl()
        let stoppedPaused = runScenario(RunOptions(control: stopControl, observe: { event in
            if case .nodeStarted(_, "n1", _, _) = event { stopControl.pause() }
            if case .paused(_, true) = event { DispatchQueue.global().async { stopControl.stop() } }
        }))
        check("pause: Stop wakes a paused runner without executing input", stoppedPaused.result?.verdict.outcome == .interrupted && stoppedPaused.factory.drivers.allSatisfy { $0.performed.isEmpty && $0.closed })
    }
}
