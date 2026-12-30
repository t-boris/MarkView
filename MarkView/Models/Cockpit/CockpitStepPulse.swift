import Foundation

/// The signs of life of one step attempt: the agent's calls to MarkView and, until the first of them, what its terminal
/// prints. An agent that never took its assignment is restarted; one that took it and stopped reporting is asked first.
struct CockpitStepPulse: Equatable {
    let started: Date
    private(set) var lastCall: Date?
    /// How many checks in a row found the terminal back at its shell.
    private(set) var shellChecks = 0
    /// When Cockpit asked the agent in its terminal for a report, nil once the agent has called MarkView again (DEC-041).
    private(set) var remindedAt: Date?
    /// The error the agent's own program ended its newest turn with during this attempt, as its session log records it; nil
    /// while the log has none or the agent has gone on since (BUG-199).
    private(set) var turnError: AgentTurnError?

    init(started: Date) { self.started = started }

    mutating func noteCall(at date: Date) { lastCall = date; remindedAt = nil }

    /// What Cockpit types into the terminal of an agent that took its step and then stopped reporting.
    static let reminder = "Cockpit: no report from this step for a while. Call markview_cockpit_report_progress with what you are doing now, "
        + "or markview_cockpit_complete_step if the step is done or cannot be done."

    /// Whether the agent is asked for a report now: it took its step (it called MarkView at least once) and has made no call for
    /// `threshold` since. What its terminal prints is not counted, since an idle agent's screen can repaint for ever (BUG-150);
    /// an agent at work reads the line at its next pause and reports, an idle one wakes up on it. Asked once per silence.
    func reminderDue(now: Date, threshold: TimeInterval = CockpitRun.silenceThreshold) -> Bool {
        guard let lastCall, remindedAt == nil, !agentEnded, turnError == nil else { return false }
        return now.timeIntervalSince(lastCall) >= threshold
    }

    mutating func noteReminder(at date: Date) { remindedAt = date }

    /// What the agent's session log says about its newest turn. An error dated before this attempt began, or not dated at all,
    /// is not this attempt's: the log found for a terminal can be the one an earlier terminal of the folder left.
    mutating func noteTurn(error: AgentTurnError?) {
        guard let error, let date = error.date, date >= started else { turnError = nil; return }
        turnError = error
    }

    /// Why this agent cannot do the step at all, nil while its program answers: the program ended its turn with an error in
    /// place of an answer (its provider refused the conversation, a limit is spent). It waits for a message and may answer that
    /// one the same way, so the step is not asked for a report and not waited for: another agent can take it.
    var unavailability: String? {
        guard let turnError else { return nil }
        let code = turnError.code.map { " (\($0))" } ?? ""
        return "The agent's own program ended its turn with an error\(code) and gave no answer, so this agent cannot do the step. "
            + "The program's message: \(turnError.message)"
    }

    /// One check of the terminal's foreground: true when no program of the shell runs in it, nil when that is not known
    /// (the start command or the assignment is still on its way, or the terminal has no local PTY).
    mutating func noteShell(inForeground: Bool?) { shellChecks = inForeground == true ? shellChecks + 1 : 0 }

    /// The agent's command is gone: two checks in a row, so the moment between the typed command and its start does not count.
    var agentEnded: Bool { shellChecks >= 2 }

    /// How long the attempt has shown no sign of life.
    func quiet(now: Date, lastOutput: Date?) -> TimeInterval {
        let latest = [started, lastCall, lastOutput].compactMap { $0 }.max() ?? started
        return max(0, now.timeIntervalSince(latest))
    }

    /// The reason an attempt is interrupted with, nil while it shows signs of life: its command ended, it never took its
    /// step (`startThreshold` with a silent terminal, `threshold` with a printing one), or it took it, stopped calling
    /// MarkView and did not answer Cockpit's question within `answerThreshold`.
    func interruption(now: Date, lastOutput: Date?, threshold: TimeInterval = CockpitRun.silenceThreshold,
                      startThreshold: TimeInterval = CockpitRun.startSilenceThreshold,
                      answerThreshold: TimeInterval = CockpitRun.reminderAnswerThreshold) -> String? {
        if agentEnded { return "The agent's command ended and left its terminal at the shell prompt without reporting a result." }
        let seconds = quiet(now: now, lastOutput: lastOutput)
        if lastCall == nil {
            // The assignment was never taken (BUG-150): an agent at work reports within seconds, and its screen is not
            // evidence of work, since an idle one can repaint for ever.
            if seconds >= startThreshold {
                return "The agent did not start on its assignment: \(Int(seconds / 60)) minutes after it was given the step it had made no call to MarkView and nothing was printed in its terminal."
            }
            let given = now.timeIntervalSince(started)
            if given >= threshold {
                return "The agent did not start on its assignment: it made no call to MarkView in the \(Int(given / 60)) minutes since it was given the step."
            }
            return nil
        }
        // After its first call the agent is asked before it is ended, silent terminal or not (DEC-041).
        guard let remindedAt, let lastCall, now.timeIntervalSince(remindedAt) >= answerThreshold else { return nil }
        return "The agent stopped reporting: it made no call to MarkView for \(Int(now.timeIntervalSince(lastCall) / 60)) minutes, "
            + "\(Int(now.timeIntervalSince(remindedAt) / 60)) of them after Cockpit asked for a report in its terminal."
    }

    /// The reason with what the terminal showed last, so that a question the agent's program asked at its start
    /// ("Trust this folder?") or the error it ended with is in the pause itself (BUG-149).
    static func reason(_ reason: String, screen: String?) -> String {
        let lines = (screen ?? "").split(whereSeparator: \.isNewline)
            .map { String($0.trimmingCharacters(in: .whitespaces).prefix(160)) }.filter { !$0.isEmpty }.suffix(8)
        return lines.isEmpty ? reason : reason + " The terminal's last lines:\n" + lines.joined(separator: "\n")
    }
}
