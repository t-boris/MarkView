import Foundation
import Combine
import MarkViewCore

/// One step gets a fresh existing agent terminal and a one-use reporting ticket.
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
    /// The read of the agent's session log under way, one at a time (`checkOwnLog`).
    private var logCheck: Task<Void, Never>?
    /// The session of the agent's program this attempt last told the run about.
    private var reportedSession: String?
    private var watchdogExited: CockpitExitSignal?
    private var terminationTask: Task<Void, Never>?
    private var terminalExitObservation: AnyCancellable?
    /// What the step reads of the run while it works.
    let inputs: CockpitAttemptInputs
    /// Where the step reports what happens to it.
    private let events: CockpitAttemptEvents
    /// One line per step of the plan, for the supervisor's context.
    var planOutline: [String] = []
    /// The step's number in the plan, for the name the person reads.
    var stepNumber: Int?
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
    private var snapshotRoot: URL { (checkoutRoot ?? root).standardizedFileURL }
    private let delegates = CockpitDelegateWatch()
    private var ledger = CockpitSupervisor.Ledger()

    init(assistants: any AssistantProviding, root: URL, inputs: CockpitAttemptInputs = CockpitAttemptInputs(),
         events: CockpitAttemptEvents = CockpitAttemptEvents()) {
        self.assistants = assistants; self.root = root.standardizedFileURL
        self.inputs = inputs; self.events = events
    }

    /// A step about to start in its terminal.
    private struct StepStart {
        let task: CockpitHostTask
        let terminal: TerminalSession
        let pty: (descriptor: Int32, shell: pid_t)
        let exited: CockpitExitSignal
        let readOnly: Bool
    }

    func run(_ task: CockpitHostTask) async -> CockpitHostReply {
        let tool: CLITool
        let assistants: any AssistantProviding
        switch validateAgent(task.step.agent) {
        case let .success(resolvedAssistants, resolvedTool):
            assistants = resolvedAssistants
            tool = resolvedTool
        case .failure(let message):
            return Self.failure(message)
        }
        let auditRoot = snapshotRoot
        // Before the agent starts, so nothing it does can be missing from the "before" picture; a group's is taken before its first member.
        let before: CockpitStepAudit.Snapshot
        if let group { before = await group.before() } else { before = await Self.snapshot(of: auditRoot) }
        guard !Task.isCancelled else {
            return Self.failure("The step was interrupted.")
        }
        events.onBeforeSnapshot?(before)
        guard let terminal = assistants.openAITerminal(TerminalProfile(tool), resuming: false, model: stepModel) else {
            return Self.failure("Could not open an agent terminal for \(task.step.agent) in this window.")
        }
        let terminalDir = terminal.directory.standardizedFileURL.resolvingSymlinksInPath()
        let resolvedRoot = root.standardizedFileURL.resolvingSymlinksInPath()
        let resolvedAuditRoot = auditRoot.standardizedFileURL.resolvingSymlinksInPath()
        guard terminalDir == resolvedRoot || terminalDir == resolvedAuditRoot else {
            terminal.terminateCockpitStep()
            assistants.closeAITerminal(terminal.id)
            return Self.failure("The agent terminal is not in the cockpit's project.")
        }
        let enforceReadOnly = prepare(terminal, for: task, before: before)
        var launchFailure: String?
        let launchSub = terminal.launchFailureEvents.sink { launchFailure = $0 }
        // Select this step's terminal and reveal Agents immediately before starting so parallel steps cannot overwrite the selection.
        assistants.showAITerminal(terminal.id)
        terminal.start()
        launchSub.cancel()
        guard let pty = terminal.duplicateCockpitPTY() else {
            terminal.terminateCockpitStep()
            assistants.closeAITerminal(terminal.id)
            session = nil
            if let reason = launchFailure?.trimmingCharacters(in: .whitespacesAndNewlines), !reason.isEmpty {
                return Self.failure("The agent terminal could not start: \(reason)")
            }
            return Self.failure("The agent terminal could not start.")
        }
        events.onTerminalStarted?(terminal.id)
        let exited = CockpitExitSignal()
        watchdogExited = exited
        let start = StepStart(task: task, terminal: terminal, pty: (pty.descriptor, pty.shell), exited: exited, readOnly: enforceReadOnly)
        return await withTaskCancellationHandler {
            await withCheckedContinuation { continuation in
                self.begin(start, continuation: continuation)
            }
        } onCancel: {
            Task { @MainActor [weak self] in
                self?.cancel(reason: Self.interrupted)
                // A member that already ended and waits for the rest of its group stops waiting: its result is not used.
                self?.group?.abandon()
            }
        }
    }

    private enum ValidationResult {
        case success(any AssistantProviding, CLITool)
        case failure(String)
    }

    /// Validates that the step's agent and its MarkView tools are ready, returning a specific reason when they are not.
    private func validateAgent(_ agent: String) -> ValidationResult {
        guard !Task.isCancelled else { return .failure("The step was interrupted.") }
        guard let assistants else { return .failure("No Agents terminal controller is available in this window.") }
        guard let tool = CLITool.allCases.first(where: { $0.displayName == agent }) else {
            return .failure("The assigned agent \"\(agent)\" is not recognized.")
        }
        guard tool.isMCPServiceEnabled(AgentMCPServer.markviewName) else {
            return .failure("MarkView project tools are disabled for \(agent). Enable MarkView in MCP Services settings.")
        }
        return .success(assistants, tool)
    }

    /// Takes the step's audit and terminal and forgets what the step before asked; returns whether the step is strictly read-only.
    private func prepare(_ terminal: TerminalSession, for task: CockpitHostTask, before: CockpitStepAudit.Snapshot) -> Bool {
        // The file audit holds the step to the controls with the cuts in force when it begins; a cut made during the step is the gate's.
        let enforceReadOnly = readOnly || (task.isFinalStep == true && task.recoveryAttempt == nil) || task.recoveryReadOnly == true
        let effectiveChanges: CockpitStepAudit.ChangeRule = enforceReadOnly ? .forbidden : changes
        audited = (before, CockpitControls(storedJSON: task.controls).narrowed(by: inputs.liveCuts()), effectiveChanges)
        session = terminal
        terminal.askerID = UUID(uuidString: task.step.id) ?? terminal.id
        progress = nil
        // One attempt object serves every step of the run: what a step asked the supervisor is not carried into the next.
        ledger = CockpitSupervisor.Ledger()
        return enforceReadOnly
    }

    /// Registers the step's ticket, watches it and hands the agent its assignment; `finish` resumes `continuation`.
    private func begin(_ start: StepStart, continuation: CheckedContinuation<CockpitHostReply, Never>) {
        let terminal = start.terminal
        guard !Task.isCancelled else {
            close(start.pty.descriptor)
            terminal.terminateCockpitStep()
            watchdogExited = nil
            continuation.resume(returning: Self.failure("The step was interrupted.")); return
        }
        self.continuation = continuation
        delegates.start(shell: start.pty.shell)
        let ticket = registerTicket(for: start)
        self.ticket = ticket
        watchPulse()
        terminalExitObservation = terminal.exitEvents.sink { [weak self] _ in
            self?.cancel(reason: "The agent terminal exited before reporting a result.")
        }
        terminal.closeObserver = self
        do {
            let prompt = try assignmentPrompt(for: start.task, ticket: ticket, readOnly: start.readOnly)
            deliver(prompt, to: start, ticket: ticket)
        } catch {
            close(start.pty.descriptor)
            let exited = start.exited
            // task: tells the exit signal once, so that nothing waits for a watchdog that never started; the actor call ends at once
            Task { await exited.finish() }
            cancel(reason: "The step assignment could not be prepared.")
        }
    }

    private func registerTicket(for start: StepStart) -> UUID {
        let task = start.task
        let handlers = CockpitTicketHandlers(progress: { [weak self] value in
            guard let self else { throw CancellationError() }
            self.progress = value
            try await self.events.onProgress(value)
        }, ask: { [weak self] question in
            await self?.supervise(question, task: task) ?? CockpitSupervisor.failureReply("the step has ended")
        }, findings: { [weak self] in self?.inputs.findings() ?? CockpitManagedState().findingsList() },
           waitForShutdown: { [weak self] in await self?.terminationTask?.value })
        let ticket = CockpitAgentRegistry.register(root: root, handlers: handlers) { [weak self] reply in self?.finish(reply) }
        let restriction = CockpitStepRestriction(
            policy: CockpitStepPolicy(controls: CockpitControls(storedJSON: task.controls), readOnly: start.readOnly),
            shell: start.pty.shell, cuts: { [weak self] in self?.inputs.liveCuts() ?? CockpitLiveSwitches() })
        CockpitAgentRegistry.restrict(ticket, to: restriction,
                                      onFixCycle: { [weak self] count in self?.events.onFixCycle(count) },
                                      onActivity: { [weak self] tool, refusal in
                                          self?.pulse?.noteCall(at: Date())
                                          self?.events.onGate(tool, refusal)
                                      })
        return ticket
    }

    /// Starts the terminal's watchdog and, once it watches, types the assignment into the terminal.
    private func deliver(_ prompt: String, to start: StepStart, ticket: UUID) {
        let root = self.root, pty = start.pty, exited = start.exited, terminal = start.terminal
        // task: a non-async callback tells the exit signal once; the actor call ends at once and touches nothing of this step
        let onExit: @Sendable () -> Void = { Task { await exited.finish() } }
        watchdogTask = Task { [weak self, weak terminal] in
            do {
                let watcher = try await CockpitService.forProject(root).watchdog(ptyDescriptor: pty.descriptor, shell: pty.shell, onExit: onExit)
                guard let self else { watcher.stop(); return }
                self.typeAssignment(prompt, into: terminal, watchedBy: watcher, ticket: ticket, shell: pty.shell)
            } catch { self?.cancel(reason: "The terminal watchdog could not start.") }
        }
    }

    /// Types the assignment into the watched terminal, unless the step ended while its watchdog was starting.
    private func typeAssignment(_ prompt: String, into terminal: TerminalSession?, watchedBy watcher: CockpitChild, ticket: UUID, shell: pid_t) {
        guard let terminal, self.ticket == ticket, terminal.shellPID == shell, !Task.isCancelled else {
            watcher.stop(); return
        }
        watchdog = watcher
        terminal.pasteWhenReady(prompt, submit: true)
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
            // An agent that waits for the person's answer is not silent, however long the wait.
            if let session = self.session, AssistantQuestions.shared.pending(of: session.askerID) != nil {
                pulse.noteCall(at: Date())
                self.events.onGate(AssistantCallTools.askName, nil)
            }
            pulse.noteShell(inForeground: self.session?.shellInForeground)
            self.pulse = pulse
            self.checkOwnLog()
            let now = Date()
            guard let reason = pulse.interruption(now: now, lastOutput: self.session?.lastOutputAt) else {
                // Asked in the agent's own terminal, as a person would: the line is the agent's next message (DEC-041).
                if pulse.reminderDue(now: now), let session = self.session, !session.hasPendingPaste {
                    session.pasteInBackground(CockpitStepPulse.reminder, submit: true)
                    pulse.noteReminder(at: now)
                    self.pulse = pulse
                    self.events.onReminder(pulse.lastCall.map(now.timeIntervalSince) ?? 0)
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

    /// Reads the session log of this terminal's own agent, off the main thread. The log names the agent's session, which the run
    /// counts the attempt's calls by (BUG-200). It also says how the newest turn ended: when the program ended that turn with an
    /// error, the agent answers nothing, so a reminder typed to it only waits for the same error (BUG-199). The step then ends as
    /// failed with the cause `agent_unavailable`, which lets another agent take it; what the agent changed before the error is
    /// audited like the work of any ended step.
    private func checkOwnLog() {
        guard logCheck == nil, let session, let ticket, let reader = session.profile.tool?.provider.activity else { return }
        let request = ActivityRequest(directory: session.directory, shell: session.shellPID, printing: false, cached: nil,
                                      since: session.runningSince)
        // task: reads the agent's session log off the main thread, then tells this attempt if it is still the same one
        logCheck = Task { [weak self] in
            let own = await Self.ownLog(reader: reader, request: request)
            guard let self else { return }
            self.logCheck = nil
            guard self.ticket == ticket else { return }
            if let named = own?.session, named != self.reportedSession {
                self.reportedSession = named
                self.events.onSession(named)
            }
            guard var pulse = self.pulse else { return }
            pulse.noteTurn(error: own?.turnError)
            self.pulse = pulse
            guard let reason = pulse.unavailability else { return }
            self.pulse = nil
            PollingScheduler.app.stop(key: self.pulseKey)
            let result = CockpitHostResult(passed: false, detail: reason, build: "", failureCause: .agentUnavailable)
            if !CockpitAgentRegistry.complete(root: self.root, token: ticket, result: result) { self.cancel(reason: reason) }
        }
    }

    /// The session of this terminal's own agent and the error of its newest turn. Nil when the terminal's own log is not found: the
    /// newest log of the folder may be another terminal's, and neither its session nor its error is this step's.
    nonisolated private static func ownLog(reader: any AssistantActivitySupport,
                                           request: ActivityRequest) async -> (session: String, turnError: AgentTurnError?)? {
        guard let read = reader.read(request), let session = read.session else { return nil }
        return (session, read.activity?.turnError)
    }


    private func finish(_ reply: CockpitHostReply) {
        guard let continuation else { return }
        self.continuation = nil
        let refusals = ticket.map(CockpitAgentRegistry.refusals) ?? []
        let hadSideEffects = ticket.map(CockpitAgentRegistry.hadSideEffectToolCalls(for:)) ?? false
        ticket = nil
        if let session { AssistantQuestions.shared.askerEnded(session.askerID, reason: Self.endReason(reply)) }
        let (reaping, exited) = stopTerminal()
        let reported = withReport(reply, refusals: refusals)
        let audit = reply.error.isEmpty ? audited : nil
        audited = nil
        let ended = CockpitEndedStep(reaping: reaping, exited: exited, seen: delegates.stop(), allowDelegation: delegation != nil,
                                     group: group, audit: audit, auditRoot: snapshotRoot, hadSideEffects: hadSideEffects, events: events)
        // The next Temporal step must not start while this terminal's process group is still stopping.
        terminationTask = Task {
            continuation.resume(returning: await ended.settle(reported))
        }
    }

    /// Stops watching the step and ends its terminal; returns what to wait for until its processes are gone.
    private func stopTerminal() -> (reaping: Task<Void, Never>?, exited: CockpitExitSignal?) {
        pulse = nil
        PollingScheduler.app.stop(key: pulseKey)
        logCheck?.cancel(); logCheck = nil
        watchdogTask?.cancel(); watchdogTask = nil
        watchdog?.stop(); watchdog = nil
        let exited = watchdogExited
        watchdogExited = nil
        terminalExitObservation = nil
        session?.closeObserver = nil
        let reaping = session?.terminateCockpitStep(beforeReap: { await exited?.wait() })
        session = nil
        return (reaping, exited)
    }

    /// The reply with the step's last progress and what the gate refused.
    private func withReport(_ reply: CockpitHostReply, refusals: [String]) -> CockpitHostReply {
        var reported = reply
        reported.result.progress = progress
        if !refusals.isEmpty {
            reported.result.appendDetail("MarkView refused \(refusals.count) tool call(s) during this step under the Cockpit controls:\n"
                + refusals.map { "- " + $0 }.joined(separator: "\n"))
        }
        return reported
    }

    /// Why a question of the step that nobody answered is no longer relevant.
    private static func endReason(_ reply: CockpitHostReply) -> String {
        if reply.error == interrupted { return "The asking step was cancelled" }
        return reply.error.isEmpty && reply.result.passed ? "The asking step ended" : "The asking step failed"
    }

    private static let interrupted = "The step was interrupted."

    private static func failure(_ message: String) -> CockpitHostReply {
        CockpitHostReply(result: CockpitHostResult(passed: false, detail: "", build: ""), error: message)
    }
}

// MARK: - The supervisor

extension CockpitAgentAttempt {
    /// The agent's question. The supervisor answers it at once, each distinct question once and at most `questionsPerStep` of them; in a
    /// run without a supervisor it goes to the person, and the step waits for them without a limit (DEC-003, DEC-004).
    func supervise(_ question: CockpitSupervisor.Question, task: CockpitHostTask) async -> String {
        guard CockpitControls(storedJSON: task.controls).narrowed(by: inputs.liveCuts()).supervisor, let askSupervisor = inputs.askSupervisor else {
            return await askPerson(question, task: task)
        }
        // A question too long to pass on whole is not asked, and it does not count as one of the step's questions.
        let size = CockpitSupervisor.size(of: question)
        guard size <= CockpitSupervisor.exchangeLimit else { return CockpitSupervisor.tooLongReply(size) }
        switch ledger.admit(question.text) {
        case .repeated(let reply): return reply
        case .exhausted: return CockpitSupervisor.exhaustedReply
        case .ask: break
        }
        let prompt = CockpitSupervisor.prompt(task: task, outline: planOutline, question: question, progress: progress, notes: inputs.liveNotes())
        var exchange = CockpitSupervisorExchange(stepID: task.step.id, asked: Date(), question: question.text, answer: "", outOfScope: false, failed: false)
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
        events.onExchange(exchange)
        return reply
    }

    private func askPerson(_ question: CockpitSupervisor.Question, task: CockpitHostTask) async -> String {
        let draft = AssistantQuestionDraft(text: question.text, options: question.options, recommendation: question.proposed)
        let number = stepNumber.map { " \u{00B7} step \($0)" } ?? ""
        let asker = AssistantAsker(id: UUID(uuidString: task.step.id) ?? UUID(), kind: .cockpitStep, name: "Cockpit\(number) \u{00B7} \(task.step.title)",
                                   project: AssistantQuestions.key(of: root))
        // The person's question card has limits of its own. A question over them is refused with the rule, as for every other asker.
        // (Shortened to fit, it ended with an ellipsis one character over the limit: it was never shown, and the agent was told that
        // the question had been taken back.)
        if let problem = draft.problem(for: asker.kind) { return "The person was not asked. " + problem.replyText }
        let asked = Date()
        events.onWaiting(true)
        defer { events.onWaiting(false) }
        guard let answer = try? await AssistantQuestions.shared.ask(draft, by: asker) else {
            return CockpitSupervisor.failureReply("the question was taken back")
        }
        // The log keeps the question as the person was shown it.
        var exchange = CockpitSupervisorExchange(stepID: task.step.id, asked: asked, question: draft.text,
                                                 answer: "No answer: you dismissed the question.", outOfScope: false, failed: false, person: .dismissed)
        if case .person(let text, let place) = answer {
            exchange.answer = text
            exchange.person = place == .notification ? .notification : .conversation
        }
        events.onExchange(exchange)
        return answer.replyText
    }
}

// MARK: - What a step is told and pictured

extension CockpitAgentAttempt {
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
}
