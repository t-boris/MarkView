import Foundation
import MarkViewCore
import XCTest
@testable import MarkView

/// The pulse of a step: when a quiet or ended agent is asked, interrupted or restarted.
extension CockpitUnattendedReliabilityHostTests {
    // MARK: REQ-001 — Validate feasibility before launch (DEC-027, DEC-031)

    /// A step that never started stood for 2 h 24 min until its terminal was closed by hand (BUG-148). An attempt's quiet time
    /// counts from the later of its last call and its last output; an agent that took its step and then goes quiet, with a
    /// silent terminal as well, is asked first and interrupted only when the question brings no call (DEC-041).
    func testAStepThatWentQuietIsAskedAndThenInterrupted() {
        let start = Date(timeIntervalSinceReferenceDate: 800_000_000)
        func minutes(_ value: Double) -> Date { start.addingTimeInterval(value * 60) }
        let untouched = CockpitStepPulse(started: start)
        XCTAssertEqual(untouched.quiet(now: minutes(144), lastOutput: nil), 144 * 60, "the 2 h 24 min of the real run")
        // Output older than the attempt (the shell's banner before the agent was given the step) does not make it older.
        XCTAssertEqual(untouched.quiet(now: minutes(5), lastOutput: minutes(-3)), 5 * 60)

        var working = CockpitStepPulse(started: start)
        working.noteCall(at: start)
        // Nothing printed, no further call: not ended at the threshold, asked.
        XCTAssertNil(working.interruption(now: minutes(20), lastOutput: nil))
        XCTAssertTrue(working.reminderDue(now: minutes(20)))
        working.noteReminder(at: minutes(20))
        XCTAssertNil(working.interruption(now: minutes(39.9), lastOutput: minutes(20)))
        XCTAssertEqual(working.interruption(now: minutes(40), lastOutput: minutes(20)),
                       "The agent stopped reporting: it made no call to MarkView for 40 minutes, 20 of them after Cockpit asked for a report in its terminal.")
        // A long step that reports is never interrupted.
        var reporting = CockpitStepPulse(started: start)
        for minute in stride(from: 0.0, through: 600, by: 15) {
            reporting.noteCall(at: minutes(minute))
            XCTAssertFalse(reporting.reminderDue(now: minutes(minute + 14)))
            XCTAssertNil(reporting.interruption(now: minutes(minute + 14), lastOutput: nil))
        }
        XCTAssertEqual(CockpitRun.silenceThreshold, 20 * 60)
    }

    /// An agent that never took its assignment (it was pasted into a start-up question and lost) has made no call to
    /// MarkView. With a silent terminal it is restarted after 3 minutes; with a terminal that keeps printing (an idle Codex
    /// repaints its screen) after 20, because a screen is no evidence of work before the first call (BUG-150).
    func testAnAgentThatNeverTookItsAssignmentIsRestarted() {
        let start = Date(timeIntervalSinceReferenceDate: 800_000_000)
        func minutes(_ value: Double) -> Date { start.addingTimeInterval(value * 60) }
        let idle = CockpitStepPulse(started: start)

        // Silent terminal (Claude Code at an empty prompt): the last thing printed was the CLI's start-up screen.
        XCTAssertNil(idle.interruption(now: minutes(3.4), lastOutput: minutes(0.5)))
        XCTAssertEqual(idle.interruption(now: minutes(3.5), lastOutput: minutes(0.5)),
                       "The agent did not start on its assignment: 3 minutes after it was given the step it had made no call to MarkView and nothing was printed in its terminal.")
        XCTAssertNotNil(idle.interruption(now: minutes(3), lastOutput: nil))

        // Repainting terminal (an idle Codex): output a second ago, still no call.
        XCTAssertNil(idle.interruption(now: minutes(19.9), lastOutput: minutes(19.89)))
        XCTAssertEqual(idle.interruption(now: minutes(20), lastOutput: minutes(19.99)),
                       "The agent did not start on its assignment: it made no call to MarkView in the 20 minutes since it was given the step.")

        // The slowest real first call (17 minutes, terminal at work) is left alone, and so is everything after a first call.
        XCTAssertNil(idle.interruption(now: minutes(17.1), lastOutput: minutes(17.09)))
        var started = idle
        started.noteCall(at: minutes(17.1))
        XCTAssertNil(started.interruption(now: minutes(25), lastOutput: minutes(24.9)))
        XCTAssertNil(started.interruption(now: minutes(30), lastOutput: minutes(17.2)), "13 minutes of quiet after a call is under the limit")
        XCTAssertEqual(CockpitRun.startSilenceThreshold, 3 * 60)
    }

    /// An agent that took its step and then makes no call to MarkView is asked once in its terminal for a report, whatever
    /// its screen prints (an idle Codex repaints for ever); it is interrupted only when the question brings no call either,
    /// and a call clears the question so a later silence is asked about again (DEC-041).
    func testAnAgentThatStoppedReportingIsAskedBeforeItIsInterrupted() throws {
        let start = Date(timeIntervalSinceReferenceDate: 800_000_000)
        func minutes(_ value: Double) -> Date { start.addingTimeInterval(value * 60) }
        var pulse = CockpitStepPulse(started: start)

        // Before the first call the question is never asked: that case is restarted (BUG-150).
        XCTAssertFalse(pulse.reminderDue(now: minutes(19)))
        pulse.noteCall(at: minutes(1))
        XCTAssertFalse(pulse.reminderDue(now: minutes(20.9)))
        XCTAssertTrue(pulse.reminderDue(now: minutes(21)), "20 minutes after its last call")
        // A repainting screen keeps the attempt alive, and does not stand for a report.
        XCTAssertNil(pulse.interruption(now: minutes(21), lastOutput: minutes(20.99)))

        pulse.noteReminder(at: minutes(21))
        XCTAssertFalse(pulse.reminderDue(now: minutes(30)), "asked once per silence")
        XCTAssertNil(pulse.interruption(now: minutes(40.9), lastOutput: minutes(40.89)))
        XCTAssertEqual(pulse.interruption(now: minutes(41), lastOutput: minutes(40.99)),
                       "The agent stopped reporting: it made no call to MarkView for 40 minutes, 20 of them after Cockpit asked for a report in its terminal.")

        // An agent at work answers with a report: the question is settled, and the next silence is asked about again.
        pulse.noteCall(at: minutes(24))
        XCTAssertNil(pulse.remindedAt)
        XCTAssertNil(pulse.interruption(now: minutes(43), lastOutput: minutes(42.99)))
        XCTAssertTrue(pulse.reminderDue(now: minutes(44)))

        // A command that ended is not asked anything: its terminal is a shell.
        pulse.noteShell(inForeground: true)
        pulse.noteShell(inForeground: true)
        XCTAssertFalse(pulse.reminderDue(now: minutes(60)))
        XCTAssertEqual(CockpitRun.reminderAnswerThreshold, 20 * 60)

        // The run's timeline says that the agent was asked; a run that is not running notes nothing.
        let plan = makePlan(steps: [step("One")])
        var run = CockpitRun(plan: plan)
        run.noteReminder(minutes: 20)
        XCTAssertFalse((run.events ?? []).contains { $0.kind == .note })
        XCTAssertTrue(run.start(approval: try XCTUnwrap(CockpitApproval(plan: plan, productionConfirmed: false)), at: 0))
        run.noteReminder(minutes: 20, stepID: plan.steps[0].id)
        let events: [CockpitRunEvent] = run.events ?? []
        let noted: CockpitRunEvent = try XCTUnwrap(events.last)
        XCTAssertEqual(noted.kind, .note)
        XCTAssertEqual(noted.stepID, plan.steps[0].id.uuidString)
        XCTAssertEqual(noted.text, "No call to MarkView from the step's agent for 20 minutes: Cockpit asked it in its terminal to report or to complete the step.")
    }

    /// BUG-199: an agent whose own program ended its turn with an error (its provider refused the conversation) answers nothing.
    /// It is not asked for a report and not waited for: the step ends at once with the program's message, so that another agent
    /// can take it. The error is this attempt's only when the log dates it after the attempt began.
    func testAnAgentWhoseProgramEndedItsTurnWithAnErrorIsNotAskedAndNotWaitedFor() {
        let start = Date(timeIntervalSinceReferenceDate: 800_000_000)
        let refusal = "This content was flagged for possible cybersecurity risk."
        var pulse = CockpitStepPulse(started: start)
        pulse.noteCall(at: start.addingTimeInterval(60))
        XCTAssertNil(pulse.unavailability)

        // The log of an earlier terminal of the folder, and an entry the log does not date: not this attempt's.
        pulse.noteTurn(error: AgentTurnError(code: "cyber_policy", message: refusal, date: start.addingTimeInterval(-300)))
        XCTAssertNil(pulse.unavailability)
        pulse.noteTurn(error: AgentTurnError(code: "cyber_policy", message: refusal, date: nil))
        XCTAssertNil(pulse.unavailability)

        // Five minutes into the step the program refuses: the step is this agent's no longer, long before the reminder is due.
        let refusedAt = start.addingTimeInterval(5 * 60)
        pulse.noteTurn(error: AgentTurnError(code: "cyber_policy", message: refusal, date: refusedAt))
        XCTAssertEqual(pulse.unavailability, "The agent's own program ended its turn with an error (cyber_policy) and gave no answer, "
            + "so this agent cannot do the step. The program's message: \(refusal)")
        // Twenty minutes of silence later nothing is typed into a conversation that cannot answer.
        XCTAssertFalse(pulse.reminderDue(now: start.addingTimeInterval(30 * 60)))

        // A program that names no code is quoted without one; an agent that went on (its log shows a newer turn) is available again.
        pulse.noteTurn(error: AgentTurnError(code: nil, message: "The connection was lost.", date: refusedAt))
        XCTAssertEqual(pulse.unavailability, "The agent's own program ended its turn with an error and gave no answer, "
            + "so this agent cannot do the step. The program's message: The connection was lost.")
        pulse.noteTurn(error: nil)
        XCTAssertNil(pulse.unavailability)
        XCTAssertTrue(pulse.reminderDue(now: start.addingTimeInterval(30 * 60)))
    }

    /// An agent command that ended without a report (its CLI refused to start, its update failed, a start-up question was
    /// answered "exit") is noticed by its terminal being back at the shell, and the pause quotes the screen (BUG-149).
    func testAnAgentCommandThatEndedIsInterruptedWithWhatItsTerminalShowed() {
        let start = Date(timeIntervalSinceReferenceDate: 800_000_000)
        var pulse = CockpitStepPulse(started: start)
        let soon = start.addingTimeInterval(40)

        // Not known (command or assignment still on its way) and a program in the foreground: nothing.
        pulse.noteShell(inForeground: nil)
        pulse.noteShell(inForeground: false)
        XCTAssertNil(pulse.interruption(now: soon, lastOutput: soon))
        // One check at the shell is the moment before the typed command starts; a program after it resets the count.
        pulse.noteShell(inForeground: true)
        XCTAssertFalse(pulse.agentEnded)
        pulse.noteShell(inForeground: false)
        pulse.noteShell(inForeground: true)
        XCTAssertNil(pulse.interruption(now: soon, lastOutput: soon))
        // Two in a row: the command is gone, whatever the terminal printed a moment ago.
        pulse.noteShell(inForeground: true)
        let reason = pulse.interruption(now: soon, lastOutput: soon)
        XCTAssertEqual(reason, "The agent's command ended and left its terminal at the shell prompt without reporting a result.")

        let screen = "\n  Trust this folder?  \n\n /tmp/new-project\n❯ No, exit\n  Yes, I trust this folder\n" + String(repeating: "x", count: 400) + "\n%  \n"
        let quoted = CockpitStepPulse.reason(reason ?? "", screen: screen)
        XCTAssertTrue(quoted.hasPrefix((reason ?? "") + " The terminal's last lines:\nTrust this folder?\n/tmp/new-project\n❯ No, exit\nYes, I trust this folder\n"))
        XCTAssertTrue(quoted.hasSuffix(String(repeating: "x", count: 160) + "\n%"), "long lines are cut, empty ones dropped")
        XCTAssertEqual(CockpitStepPulse.reason("Reason.", screen: nil), "Reason.", "a terminal that was never shown has no screen")
        XCTAssertEqual(CockpitStepPulse.reason("Reason.", screen: " \n\n"), "Reason.")
        let many = (1...20).map { "line \($0)" }.joined(separator: "\n")
        XCTAssertEqual(CockpitStepPulse.reason("R.", screen: many).components(separatedBy: "\n").count, 9, "the reason and the last eight lines")
    }
}
