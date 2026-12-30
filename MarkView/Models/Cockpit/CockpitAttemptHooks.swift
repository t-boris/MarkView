import Foundation

/// What a step attempt reads of its run while it works. Each closure is asked at the moment it is needed, so a lever or a note
/// counts from the agent's next move.
struct CockpitAttemptInputs {
    /// The supervisor takes the prompt and the current step's model, and returns its answer or throws.
    var askSupervisor: ((String, CLITool?, String?) async throws -> CockpitSupervisor.Answer)? = nil
    /// What the person has switched off, asked on every gate call and every question.
    var liveCuts: () -> CockpitLiveSwitches = { CockpitLiveSwitches() }
    /// What the person told the supervisor, as of now.
    var liveNotes: () -> [CockpitCuratorNote] = { [] }
    /// The review findings of the step's run as of the moment the agent asks for them (`markview_cockpit_findings`).
    var findings: () -> String = { CockpitManagedState().findingsList() }
}

/// Where a step attempt reports what happens to it.
struct CockpitAttemptEvents {
    /// Told how many times the step's agent has moved a bug into fixing.
    var onFixCycle: (Int) -> Void = { _ in }
    /// Told of every MarkView tool call of the step's agent (the tool, and the reason when it was refused), for the run's timeline.
    var onGate: (String, String?) -> Void = { _, _ in }
    /// Told that the step's agent was asked in its terminal for a report, with how long it had made no call (DEC-041).
    var onReminder: (TimeInterval) -> Void = { _ in }
    /// Told the session of the step's agent, as its own program names it, once its log shows it and again when it changes.
    var onSession: (String) -> Void = { _ in }
    /// Told when the step begins to wait for the person's answer (true) and when it stops.
    var onWaiting: (Bool) -> Void = { _ in }
    /// Told of every question the step asked and what came back, for the run's log.
    var onExchange: (CockpitSupervisorExchange) -> Void = { _ in }
    var onProgress: (CockpitProgress) async throws -> Void = { _ in }
    /// Told, when a step has ended and its terminal's group was stopped, which of the processes it started are still alive.
    var onSurvivors: ([CockpitProcessRecord]) -> Void = { _ in }
    /// Called once the pre-step workspace snapshot is captured before the agent starts (for interruption reconciliation).
    var onBeforeSnapshot: (@MainActor (CockpitStepAudit.Snapshot) -> Void)? = nil
    /// Called as soon as the step's agent terminal starts, with its terminal ID.
    var onTerminalStarted: (@MainActor (UUID) -> Void)? = nil
    /// Called after the step's terminal finishes stopping, with the post-step snapshot (if captured) and whether side-effecting MarkView tools ran.
    var onStepEnded: (@MainActor (_ afterSnapshot: CockpitStepAudit.Snapshot?, _ hadSideEffects: Bool) -> Void)? = nil
}
