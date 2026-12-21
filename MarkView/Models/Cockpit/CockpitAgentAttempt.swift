import Foundation
import Combine
import Darwin
import MarkViewCore

/// One step gets a fresh existing agent terminal and a one-use reporting ticket.
/// The signs of life of one step attempt: the agent's calls to MarkView and, until the first of them, what its terminal
/// prints. An agent that never took its assignment is restarted; one that took it and stopped reporting is asked first.
struct CockpitStepPulse: Equatable {
    let started: Date
    private(set) var lastCall: Date?
    /// How many checks in a row found the terminal back at its shell.
    private(set) var shellChecks = 0
    /// When Cockpit asked the agent in its terminal for a report, nil once the agent has called MarkView again (DEC-041).
    private(set) var remindedAt: Date?

    init(started: Date) { self.started = started }

    mutating func noteCall(at date: Date) { lastCall = date; remindedAt = nil }

    /// What Cockpit types into the terminal of an agent that took its step and then stopped reporting.
    static let reminder = "Cockpit: no report from this step for a while. Call markview_cockpit_report_progress with what you are doing now, "
        + "or markview_cockpit_complete_step if the step is done or cannot be done."

    /// Whether the agent is asked for a report now: it took its step (it called MarkView at least once) and has made no call for
    /// `threshold` since. What its terminal prints is not counted, since an idle agent's screen can repaint for ever (BUG-150);
    /// an agent at work reads the line at its next pause and reports, an idle one wakes up on it. Asked once per silence.
    func reminderDue(now: Date, threshold: TimeInterval = CockpitRun.silenceThreshold) -> Bool {
        guard let lastCall, remindedAt == nil, !agentEnded else { return false }
        return now.timeIntervalSince(lastCall) >= threshold
    }

    mutating func noteReminder(at date: Date) { remindedAt = date }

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

@MainActor
final class CockpitAgentAttempt: TerminalCloseObserver {
    /// How a step's commits name their work, so that MarkView ties the run's merged work to its features and bugs and their statuses can
    /// complete (cockpit-runs-to-the-end-the-supervisor-decides, REQ-005): the association rules of `WorkAssociationRules`.
    static let commitRule = "Every commit that implements a MarkView feature carries a line of its own \"Feature: <slug>\" in its message, the slug "
        + "being the feature's folder name under docs/features; a commit that fixes a bug names its key (BUG-012). MarkView ties merged work "
        + "to a feature or a bug only through these lines, so a feature without them can never be done."
    private weak var assistants: (any AssistantProviding)?
    private let root: URL
    private var session: TerminalSession?
    private var ticket: UUID?
    private var pulse: CockpitStepPulse?
    private let pulseKey = "cockpit-step-pulse-" + UUID().uuidString
    private var continuation: CheckedContinuation<CockpitHostReply, Never>?
    private var progress: CockpitProgress?
    /// The project as it was when the step began, the controls it is held to, and whether it may change source whatever fixing says;
    /// compared when the step ends.
    private var audited: (before: CockpitStepAudit.Snapshot, controls: CockpitControls, changes: CockpitStepAudit.ChangeRule)?
    private var watchdog: CockpitChild?
    private var watchdogTask: Task<Void, Never>?
    private var watchdogExited: CockpitExitSignal?
    private var terminationTask: Task<Void, Never>?
    private var terminalExitObservation: AnyCancellable?
    private let onProgress: (CockpitProgress) async throws -> Void
    /// Told how many times the step's agent has moved a bug into fixing.
    private let onFixCycle: (Int) -> Void
    /// Told of every MarkView tool call of the step's agent (the tool, and the reason when it was refused), for the run's timeline.
    private let onGate: (String, String?) -> Void
    /// Told that the step's agent was asked in its terminal for a report, with how long it had made no call (DEC-041).
    private let onReminder: (TimeInterval) -> Void
    /// The supervisor takes the prompt and the current step's model, and returns its answer or throws.
    private let askSupervisor: ((String, CLITool?, String?) async throws -> CockpitSupervisor.Answer)?
    /// Told of every question the step asked and what came back, for the run's log.
    private let onExchange: (CockpitSupervisorExchange) -> Void
    /// What the person has switched off, and what the person told the supervisor, as of now. Asked on every gate
    /// call and every question, so a lever or a note counts from the agent's next move.
    private let liveCuts: () -> CockpitLiveSwitches
    private let liveNotes: () -> [CockpitCuratorNote]
    /// The review findings of the step's run as of the moment the agent asks for them (`markview_cockpit_findings`).
    private let findings: () -> String
    /// One line per step of the plan, for the supervisor's context.
    var planOutline: [String] = []
    /// The model of the step about to run, from the approved plan: the runtime does not carry it, so the session sets it before each step.
    var stepModel: String?
    var supervisorTool: CLITool?
    var supervisorModel: String?
    /// Whether the step about to run may delegate to its agent's own subagents, and how that agent does it (REQ-002). The session sets
    /// it before each step from the approved plan, the controls and the launch profile.
    var delegation: String?
    /// Extra lines of a managed run's step: what to report and how to treat an interrupted attempt's changes.
    var managedBrief: String?
    /// Who decides whether the step about to run may change source and commit: a managed run's writing step may (DEC-036), its
    /// verification step may not (BUG-132), and every step of a plan made outside Build follows Fix bugs. The session sets it before
    /// each step.
    var changes: CockpitStepAudit.ChangeRule = .fixBugsControl
    /// When true, enforces strictly read-only tool policy and checkout audit (no source edits, commits, scenario creation,
    /// or mutating MarkView/browser tools). Always enforced for final verification and read-only evidence recovery (DEC-038, REQ-001).
    var readOnly = false
    /// The group the step runs in, when it runs at the same time as other steps: the project is pictured once before the group and
    /// once after its last member (REQ-005). nil for a step on its own.
    var group: CockpitGroupAudit.Member?
    /// Optional resolved worktree/checkout root for snapshots when a managed run works in a separate worktree; defaults to `root`.
    var checkoutRoot: URL? = nil
    /// Timestamp when this Cockpit run started, used so verification steps never attribute pre-run external activity to this run.
    var runStartedAt: Date? = nil
    /// Steps explicitly skipped by the owner before continuing, so the final verifier treats their criteria as owner-waived.
    var ownerSkippedSteps: [String] = []
    /// Called once the pre-step workspace snapshot is captured before the agent starts (for interruption reconciliation).
    private let onBeforeSnapshot: (@MainActor (CockpitStepAudit.Snapshot) -> Void)?
    /// Called after the step's terminal finishes stopping, with the post-step snapshot (if captured) and whether side-effecting MarkView tools ran.
    private let onStepEnded: (@MainActor (_ afterSnapshot: CockpitStepAudit.Snapshot?, _ hadSideEffects: Bool) -> Void)?
    private var snapshotRoot: URL { (checkoutRoot ?? root).standardizedFileURL }
    /// Told, when a step has ended and its terminal's group was stopped, which of the processes it started are still alive.
    private let onSurvivors: ([CockpitProcessRecord]) -> Void
    private let delegates = CockpitDelegateWatch()
    private var ledger = CockpitSupervisor.Ledger()

    init(assistants: any AssistantProviding, root: URL, onFixCycle: @escaping (Int) -> Void = { _ in },
         onGate: @escaping (String, String?) -> Void = { _, _ in },
         onReminder: @escaping (TimeInterval) -> Void = { _ in },
         askSupervisor: ((String, CLITool?, String?) async throws -> CockpitSupervisor.Answer)? = nil,
         onExchange: @escaping (CockpitSupervisorExchange) -> Void = { _ in },
         liveCuts: @escaping () -> CockpitLiveSwitches = { CockpitLiveSwitches() },
         liveNotes: @escaping () -> [CockpitCuratorNote] = { [] },
         findings: @escaping () -> String = { CockpitManagedState().findingsList() },
         onProgress: @escaping (CockpitProgress) async throws -> Void = { _ in },
         onSurvivors: @escaping ([CockpitProcessRecord]) -> Void = { _ in },
         onBeforeSnapshot: (@MainActor (CockpitStepAudit.Snapshot) -> Void)? = nil,
         onStepEnded: (@MainActor (_ afterSnapshot: CockpitStepAudit.Snapshot?, _ hadSideEffects: Bool) -> Void)? = nil) {
        self.assistants = assistants; self.root = root.standardizedFileURL; self.onProgress = onProgress; self.onSurvivors = onSurvivors
        self.onFixCycle = onFixCycle; self.onGate = onGate; self.onReminder = onReminder; self.askSupervisor = askSupervisor
        self.onExchange = onExchange; self.liveCuts = liveCuts; self.liveNotes = liveNotes; self.findings = findings
        self.onBeforeSnapshot = onBeforeSnapshot; self.onStepEnded = onStepEnded
    }

    func run(_ task: CockpitHostTask) async -> CockpitHostReply {
        guard !Task.isCancelled, let assistants,
              let tool = CLITool.allCases.first(where: { $0.displayName == task.step.agent }),
              tool.isMCPServiceEnabled(AgentMCPServer.markviewName),
              let terminal = assistants.openAITerminal(TerminalProfile(tool), resuming: false, model: stepModel) else {
            return Self.failure("The assigned agent or its MarkView project tools are unavailable.")
        }
        let auditRoot = snapshotRoot
        let terminalDir = terminal.directory.standardizedFileURL
        guard terminalDir == root || terminalDir == auditRoot else {
            terminal.terminateCockpitStep()
            return Self.failure("The agent terminal is not in the cockpit's project.")
        }
        // Before the agent starts, so nothing it does can be missing from the "before" picture; a group's is taken before its first member.
        let before: CockpitStepAudit.Snapshot
        if let group { before = await group.before() } else { before = await Self.snapshot(of: auditRoot) }
        guard !Task.isCancelled else {
            terminal.terminateCockpitStep()
            return Self.failure("The step was interrupted.")
        }
        onBeforeSnapshot?(before)
        // The file audit holds the step to the controls with the cuts in force when it begins; a cut made during the step is the gate's.
        let enforceReadOnly = readOnly || (task.isFinalStep == true && task.recoveryAttempt == nil) || task.recoveryReadOnly == true
        let effectiveChanges: CockpitStepAudit.ChangeRule = enforceReadOnly ? .forbidden : changes
        audited = (before, CockpitControls(storedJSON: task.controls).narrowed(by: liveCuts()), effectiveChanges)
        session = terminal
        progress = nil
        // One attempt object serves every step of the run: what a step asked the supervisor is not carried into the next.
        ledger = CockpitSupervisor.Ledger()
        assistants.showAIConsole()
        terminal.start()
        guard let pty = terminal.duplicateCockpitPTY() else {
            terminal.terminateCockpitStep()
            session = nil
            return Self.failure("The agent terminal could not start.")
        }
        let exited = CockpitExitSignal()
        watchdogExited = exited
        return await withTaskCancellationHandler {
            await withCheckedContinuation { continuation in
                guard !Task.isCancelled else {
                    close(pty.descriptor)
                    terminal.terminateCockpitStep()
                    watchdogExited = nil
                    continuation.resume(returning: Self.failure("The step was interrupted.")); return
                }
                self.continuation = continuation
                delegates.start(shell: pty.shell)
                let ticket = CockpitAgentRegistry.register(root: root, progress: { [weak self] value in
                    guard let self else { throw CancellationError() }
                    self.progress = value
                    try await self.onProgress(value)
                }, ask: { [weak self] question in
                    await self?.supervise(question, task: task) ?? CockpitSupervisor.failureReply("the step has ended")
                }, findings: { [weak self] in self?.findings() ?? CockpitManagedState().findingsList() },
                   waitForShutdown: { [weak self] in await self?.terminationTask?.value }) { [weak self] reply in self?.finish(reply) }
                self.ticket = ticket
                CockpitAgentRegistry.restrict(ticket, policy: CockpitStepPolicy(controls: CockpitControls(storedJSON: task.controls), readOnly: enforceReadOnly),
                                              cuts: { [weak self] in self?.liveCuts() ?? CockpitLiveSwitches() }, shell: pty.shell,
                                              onFixCycle: { [weak self] count in self?.onFixCycle(count) },
                                              onActivity: { [weak self] tool, refusal in
                                                  self?.pulse?.noteCall(at: Date())
                                                  self?.onGate(tool, refusal)
                                              })
                watchPulse()
                terminalExitObservation = terminal.exitEvents.sink { [weak self] _ in
                    self?.cancel(reason: "The agent terminal exited before reporting a result.")
                }
                terminal.closeObserver = self
                do {
                    let data = try JSONEncoder().encode(task)
                    let assignment = String(decoding: data, as: UTF8.self)
                    let recoveryNote = task.recoveryAttempt.map { attempt in
                        if task.recoveryReadOnly == true {
                            return "This is authorized read-only evidence recovery attempt \(attempt) after final verification. Perform ONLY read operations (do not edit source files, commit, create scenarios, file or update bugs, or deploy). Gather fresh evidence for the missing criteria from the workspace, priorResults, git, tests, or CI logs, then call markview_cockpit_complete_step with passed true and the evidence in detail so final verification can recheck.\n"
                        }
                        return "This is authorized bounded recovery attempt \(attempt) for a failed prerequisite or verification gap. Inspect the prior failure in priorResults, resolve the blocker within the approved controls so verification can re-check, and call markview_cockpit_complete_step with passed true when ready (or passed false with failureCause and neededInput stating the exact input or decision needed from the person if the blocker persists).\n"
                    } ?? ""
                    let isFinalVerification = task.isFinalStep == true && task.recoveryAttempt == nil
                    let readOnlyStepNote = (enforceReadOnly && task.recoveryAttempt == nil && !isFinalVerification)
                        ? "This step is strictly read-only: perform ONLY read operations (do not edit source files, commit, create scenarios, modify bugs/issues, or deploy). MarkView enforces a read-only tool policy and audits the checkout before and after this step.\n"
                        : ""
                    let runContextBlock = Self.runContextNote(startedAt: self.runStartedAt, skippedSteps: self.ownerSkippedSteps, isFinalStep: isFinalVerification)
                    let prompt = """
                    \(recoveryNote)This is one step of a user-approved Copilot Cockpit plan. Work only on the assignment below.
                    The controls in the assignment bind you. MarkView refuses the MarkView tools they forbid and compares the project before and after your step:
                    when fixes are disabled, report findings without changing source files; when deployment is disabled, do not deploy by any route;
                    when filing bugs is disabled, describe problems in your report instead. A refused call is not a puzzle to get around: report it as a blocker.
                    You cannot start or drive other agents through MarkView during a step.
                    \(self.delegation.map { "You may hand independent parts of this assignment to \($0). They stay within this assignment, its controls and your permissions. Wait for each to finish, or stop it, before you report, and list every delegated piece in delegates with its outcome: delegated work left outstanding fails the step, and MarkView checks which processes of this terminal are still running when the step ends." } ?? "Do not delegate any of this assignment: do not start subagents, agent teams, fleets, workflows or other agents. MarkView checks which processes of this terminal are still running when the step ends.")
                    \(self.managedBrief ?? "")
                    \(self.group == nil ? "" : "This step runs at the same time as other steps of the plan, in the same checkout. Do not change source files, do not commit and do not create scenarios: MarkView compares the project before the group and after its last step and fails every step of the group if anything changed. Report what needs changing instead.")
                    \(CockpitControls(storedJSON: task.controls).narrowed(by: liveCuts()).supervisor
                        ? "When you need a decision you cannot make from the assignment and the controls, call markview_cockpit_ask with ticket \(ticket.uuidString) and your question: the supervisor answers at once. Nobody else will be asked and nothing waits for a person, so do not print a question into the terminal and wait for it. If the answer says the matter is outside the plan, do not act on it: record it as a blocker."
                        : "There is no supervisor in this run and nobody to ask: decide conservatively inside the controls, say what you decided in your step report, or record a blocker.")
                    \(CockpitAgentAttempt.commitRule)
                    When building is disabled, do not claim checks against a newly built version were performed. Build and checks are instructions only: MarkView cannot check them.
                    If this assignment names qaScenarioID, MarkView will run that exact reviewed QA scenario after your report; do not run it separately.
                    A prior result with continuedAfterFailure true is a step that failed and that the run went on past: take its blockers and the bugs it filed (progress.bugs) into account, and record a blocker when your assignment needs what it did not achieve.
                    If isFinalStep is true, explicitly evaluate each success criterion against evidence, report unmet criteria as blockers, and report passed only if the criteria are met.
                    \(readOnlyStepNote)\(runContextBlock)
                    Use the available MarkView project and browser tools as appropriate. Once you have finished this step, call markview_cockpit_complete_step
                    with ticket \(ticket.uuidString), passed, detail (evidence and blockers), build (the build identifier or an empty string), neededInput (when passed is false and you need specific input, credentials, or a decision from the person before retrying), and failureCause (when passed is false, choose the typed cause such as lint_failure, test_failure, build_failure, ci_failure, transient_failure, missing_evidence, authentication_required, approval_required, control_blocked, unknown_side_effects, needs_input, or other; use authentication_required ONLY for an actual login/MFA/credential/external authorization challenge).
                    While working, call markview_cockpit_report_progress with the same ticket to report the pass number, activity, scenario coverage, bugs, confirmed fixes, latest change, blockers, and build log path where known. On the final step include criteriaResults for every stated success criterion, with exact criterion text, met or unmet, and supporting evidence, and list any earlier recorded failures or bugs verified resolved in resolvedFailures.
                    Report whether the completion condition was actually met. Your terminal session ends after your report; do not start subsequent steps.
                    \(CockpitCuratorNote.block(liveNotes()).map { "\n" + $0 + "\n" } ?? "")
                    Assignment and prior results (JSON):
                    \(assignment)
                    """
                    let root = self.root
                    watchdogTask = Task { [weak self, weak terminal] in
                        do {
                            let watcher = try await CockpitService.forProject(root).watchdog(ptyDescriptor: pty.descriptor, shell: pty.shell,
                                                                                          // task: a non-async callback tells the exit signal once; the actor call ends at once and touches nothing of this step
                                                                                          onExit: { Task { await exited.finish() } })
                            guard let self, let terminal, self.ticket == ticket, terminal.shellPID == pty.shell, !Task.isCancelled else {
                                watcher.stop(); return
                            }
                            self.watchdog = watcher
                            terminal.pasteWhenReady(prompt, submit: true)
                        } catch { self?.cancel(reason: "The terminal watchdog could not start.") }
                    }
                } catch {
                    close(pty.descriptor)
                    // task: tells the exit signal once, so that nothing waits for a watchdog that never started; the actor call ends at once
                    Task { await exited.finish() }
                    cancel(reason: "The step assignment could not be prepared.")
                }
            }
        } onCancel: {
            Task { @MainActor [weak self] in
                self?.cancel(reason: "The step was interrupted.")
                // A member that already ended and waits for the rest of its group stops waiting: its result is not used.
                self?.group?.abandon()
            }
        }
    }

    func terminalWillClose() { cancel(reason: "The agent terminal was closed before reporting a result.") }

    private func cancel(reason: String) {
        guard let ticket else { return }
        CockpitAgentRegistry.cancel(ticket, reason: reason)
    }

    /// An attempt without a sign of life is interrupted here instead of waiting for a person to close its terminal (BUG-148).
    /// The run then treats it as any interrupted step: retried when nothing was left behind, paused for the person otherwise.
    private func watchPulse() {
        pulse = CockpitStepPulse(started: Date())
        let key = pulseKey
        PollingScheduler.app.every(20, key: key, pausesWhenHidden: false) { [weak self] in
            guard let self, var pulse = self.pulse else { PollingScheduler.app.stop(key: key); return }
            pulse.noteShell(inForeground: self.session?.shellInForeground)
            self.pulse = pulse
            let now = Date()
            guard let reason = pulse.interruption(now: now, lastOutput: self.session?.lastOutputAt) else {
                // Asked in the agent's own terminal, as a person would: the line is the agent's next message (DEC-041).
                if pulse.reminderDue(now: now), let session = self.session, !session.hasPendingPaste {
                    session.pasteInBackground(CockpitStepPulse.reminder, submit: true)
                    pulse.noteReminder(at: now)
                    self.pulse = pulse
                    self.onReminder(pulse.lastCall.map(now.timeIntervalSince) ?? 0)
                }
                return
            }
            self.pulse = nil
            PollingScheduler.app.stop(key: key)
            let ticket = self.ticket, session = self.session
            // task: reads the terminal's screen once for the reason, then ends this attempt if it is still the same one
            Task { [weak self] in
                // The whole screen: a program that printed little leaves its text at the top and empty rows below.
                let screen = await session?.screenTail(lines: 200)
                guard let self, self.ticket == ticket else { return }
                self.cancel(reason: CockpitStepPulse.reason(reason, screen: screen))
            }
        }
    }

    private func finish(_ reply: CockpitHostReply) {
        guard let continuation else { return }
        self.continuation = nil
        let refusals = ticket.map(CockpitAgentRegistry.refusals) ?? []
        let hadSideEffects = ticket.map(CockpitAgentRegistry.hadSideEffectToolCalls(for:)) ?? false
        ticket = nil
        pulse = nil
        PollingScheduler.app.stop(key: pulseKey)
        watchdogTask?.cancel(); watchdogTask = nil
        watchdog?.stop(); watchdog = nil
        let exited = watchdogExited
        watchdogExited = nil
        terminalExitObservation = nil
        session?.closeObserver = nil
        let reaping = session?.terminateCockpitStep(beforeReap: { await exited?.wait() })
        session = nil
        var reported = reply
        reported.result.progress = progress
        if !refusals.isEmpty {
            reported.result.detail += (reported.result.detail.isEmpty ? "" : "\n\n")
                + "MarkView refused \(refusals.count) tool call(s) during this step under the Cockpit controls:\n"
                + refusals.map { "- " + $0 }.joined(separator: "\n")
        }
        let audit = reply.error.isEmpty ? audited : nil
        audited = nil
        let auditRoot = snapshotRoot
        let base = reported
        let seen = delegates.stop()
        let allowDelegation = self.delegation != nil
        let survivorsSeen = onSurvivors
        let stepEnded = onStepEnded
        let group = self.group
        // The next Temporal step must not start while this terminal's process group is still stopping. The "after" picture is
        // taken only then, so the agent cannot still be changing files; a group's only when every member has ended.
        terminationTask = Task {
            await reaping?.value
            await exited?.wait()
            // When delegation is off, cleanly reap any lingering shell/polling children (e.g. `sleep` or `gh pr checks`)
            // left behind after complete_step before auditing survivors, so harmless poll shells never fail a passing step.
            var survivors = await Task.detached { CockpitDelegateWatch.alive(seen) }.value
            if !survivors.isEmpty && !allowDelegation {
                survivors = await CockpitDelegateWatch.stop(survivors, grace: 1)
            }
            var finalized = base
            var after: CockpitStepAudit.Snapshot?
            if audit == nil { group?.abandon() } else if let group { after = await group.after() } else { after = await Self.snapshot(of: auditRoot) }
            if let audit, let after {
                let found = CockpitStepAudit.violations(before: audit.before, after: after, controls: audit.controls, changes: audit.changes)
                let notes = CockpitStepAudit.limits(of: after, controls: audit.controls, changes: audit.changes)
                if !found.isEmpty {
                    finalized.result.passed = false
                    let separator = finalized.result.detail.isEmpty ? "" : "\n\n"
                    let compared = group == nil ? "the step" : "the steps that ran at the same time"
                    let list = found.map { "- \($0)" }.joined(separator: "\n")
                    finalized.result.detail += "\(separator)Cockpit control violation, found by comparing the project before and after \(compared):\n\(list)"
                }
                if !notes.isEmpty {
                    finalized.result.detail += (finalized.result.detail.isEmpty ? "" : "\n\n") + notes.joined(separator: "\n")
                }
            }
            stepEnded?(after, hadSideEffects)
            // What the step started and the end of its group did not stop: a delegate that may still write to the checkout (REQ-003).
            survivorsSeen(survivors)
            if !survivors.isEmpty, finalized.error.isEmpty {
                finalized.result.passed = false
                finalized.result.detail += (finalized.result.detail.isEmpty ? "" : "\n\n")
                    + "Processes this step started are still running after it ended, so its work is not accounted for:\n"
                    + survivors.map { "- \($0.command) (process \($0.pid))" }.joined(separator: "\n")
            }
            continuation.resume(returning: finalized)
        }
    }

    /// The agent's question to the supervisor: asked once per distinct question, at most `questionsPerStep` of them, and never waited on.
    func supervise(_ question: CockpitSupervisor.Question, task: CockpitHostTask) async -> String {
        guard CockpitControls(storedJSON: task.controls).narrowed(by: liveCuts()).supervisor, let askSupervisor else { return CockpitSupervisor.disabledReply }
        switch ledger.admit(question.text) {
        case .repeated(let reply): return reply
        case .exhausted: return CockpitSupervisor.exhaustedReply
        case .ask: break
        }
        let prompt = CockpitSupervisor.prompt(task: task, outline: planOutline, question: question, progress: progress, notes: liveNotes())
        var exchange = CockpitSupervisorExchange(stepID: task.step.id, asked: Date(), question: CockpitSupervisor.clip(question.text, to: CockpitSupervisor.textLimit),
                                                 answer: "", outOfScope: false, failed: false)
        let reply: String
        do {
            let answer = try await askSupervisor(prompt, supervisorTool, supervisorModel)
            reply = CockpitSupervisor.reply(for: answer)
            ledger.remember(question.text, reply: reply)
            exchange.answer = answer.text; exchange.outOfScope = answer.outOfScope
        } catch {
            reply = CockpitSupervisor.failureReply(CockpitSupervisor.clip((error as? LocalizedError)?.errorDescription ?? "no usable answer", to: 200))
            exchange.answer = reply; exchange.failed = true
        }
        onExchange(exchange)
        return reply
    }

    /// The git-changed files with their content hashes (UI Studio's revision probe), and the QA scenarios that exist.
    static func snapshot(of root: URL) async -> CockpitStepAudit.Snapshot {
        let (_, working) = await StudioRevisionProbe.compute(root: root)
        let scenarios = await Task.detached { Set(QAStore.loadScenarios(root).scenarios.map(\.id)) }.value
        return CockpitStepAudit.Snapshot(isGitRepository: working.gitRoot != nil, head: working.head,
                                         files: working.files.mapValues { $0 ?? "deleted" }, scenarios: scenarios)
    }

    static func runContextNote(startedAt: Date?, skippedSteps: [String], isFinalStep: Bool) -> String {
        var lines: [String] = []
        if let startedAt {
            let iso = ISO8601DateFormatter()
            iso.formatOptions = [.withInternetDateTime]
            let utc = iso.string(from: startedAt)
            lines.append("Run started at (UTC): \(utc). Only attribute external actions (deployments, workflow runs, commits, PRs, issue closures) created at or after \(utc) to this run; pre-run activity happened before this run began and must not be treated as a violation.")
        }
        if !skippedSteps.isEmpty {
            lines.append("Steps explicitly skipped by the owner: \(skippedSteps.joined(separator: "; ")). Do not fail the run or mark a success criterion unmet solely because an owner-skipped step did not run; mark such criteria as met (waived by owner skip) with that explanation.")
        }
        if isFinalStep {
            lines.append("Final verification rules: if an issue was already fixed on the default branch before this run started and was closed citing that existing commit/PR/release, treat it as verified fixed rather than failing for lacking a duplicate commit on a new feature branch. Only mark a criterion unmet when the actual user goal or an unwaived requirement failed.")
            lines.append("Final verification is strictly read-only: perform ONLY read operations (do not edit source files, commit, create scenarios, modify bugs/issues, or deploy). MarkView enforces a read-only tool policy and audits the checkout before and after this step.")
        }
        return lines.joined(separator: "\n")
    }

    private static func failure(_ message: String) -> CockpitHostReply {
        CockpitHostReply(result: CockpitHostResult(passed: false, detail: "", build: ""), error: message)
    }
}

/// The project as it was before a group of steps that run at the same time and as it is after the last of them ended (REQ-005). A
/// member that writes cannot be told from the others while they overlap, so every member is compared over the whole group. Each member
/// reaches `after()` once or gives up with `abandon()` (it ended without a result to audit, or it was cancelled), so no member waits for
/// one that will not come.
@MainActor
final class CockpitGroupAudit {
    private struct Pass {
        var before: Task<CockpitStepAudit.Snapshot, Never>?
        var remaining: Set<String>
        var waiting: [String: CheckedContinuation<CockpitStepAudit.Snapshot?, Never>] = [:]
    }

    private let root: URL
    private var passes: [String: Pass] = [:]

    init(root: URL) { self.root = root.standardizedFileURL }

    /// One member's view of its group's pass: the members the workflow started together under one plan.
    @MainActor
    struct Member {
        fileprivate let audit: CockpitGroupAudit
        fileprivate let key: String
        fileprivate let id: String
        func before() async -> CockpitStepAudit.Snapshot { await audit.before(key) }
        func after() async -> CockpitStepAudit.Snapshot? { await audit.after(key, member: id) }
        func abandon() { audit.abandon(key, member: id) }
    }

    /// The member `task` is in its group's pass, or nil when the step runs on its own.
    func member(for task: CockpitHostTask) -> Member? {
        guard let members = task.groupMembers, members.contains(task.step.id) else { return nil }
        let key = task.planFingerprint + "/" + members.joined(separator: ",")
        if passes[key] == nil { passes[key] = Pass(remaining: Set(members)) }
        return Member(audit: self, key: key, id: task.step.id)
    }

    private func before(_ key: String) async -> CockpitStepAudit.Snapshot {
        let root = root
        if passes[key]?.before == nil {
            passes[key]?.before = Task { await CockpitAgentAttempt.snapshot(of: root) }
        }
        if let picture = passes[key]?.before { return await picture.value }
        return await CockpitAgentAttempt.snapshot(of: root)
    }

    private func after(_ key: String, member: String) async -> CockpitStepAudit.Snapshot? {
        guard passes[key]?.remaining.contains(member) == true else { return nil }
        return await withCheckedContinuation { continuation in
            passes[key]?.waiting[member] = continuation
            passes[key]?.remaining.remove(member)
            closeIfDone(key)
        }
    }

    private func abandon(_ key: String, member: String) {
        guard var pass = passes[key] else { return }
        pass.remaining.remove(member)
        let waiter = pass.waiting.removeValue(forKey: member)
        passes[key] = pass
        waiter?.resume(returning: nil)
        closeIfDone(key)
    }

    /// When no member is still working, the "after" picture is taken once and handed to every member that waits for it.
    private func closeIfDone(_ key: String) {
        guard let pass = passes[key], pass.remaining.isEmpty else { return }
        passes[key] = nil
        guard !pass.waiting.isEmpty else { return }
        let root = root
        // task: takes the one "after" picture and resumes the waiting members; it ends when they are resumed
        Task { @MainActor in
            let picture = await CockpitAgentAttempt.snapshot(of: root)
            for waiter in pass.waiting.values { waiter.resume(returning: picture) }
        }
    }
}
