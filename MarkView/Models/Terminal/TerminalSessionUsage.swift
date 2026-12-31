import Foundation
import MarkViewCore

/// Tells the usage ledger which sessions of the assistants run in MarkView's terminals, and what MarkView knows about each: the
/// project, who opened the terminal (a tab, a Cockpit step) and the task it was handed. An assistant names its session only in
/// its own store, so while a terminal runs one, MarkView looks which session the processes under the terminal's shell hold. It
/// looks whether or not a window is on screen: what a session is filed under does not depend on who was watching.
@MainActor
final class TerminalSessionUsage {
    /// What MarkView knows about the sessions of one terminal.
    struct Context: Equatable, Sendable {
        var project: String
        var source: MarkViewCore.UsageSource
        var task: UsageTask?
        /// The type of work somebody declared for the terminal (the category of a Cockpit step); nil leaves each call the type
        /// its own turn shows.
        var work: UsageWork?
    }

    /// The session the assistant that is one of `processes` holds, as its logs name it; they come nearest first.
    typealias Lookup = @Sendable (_ tool: CLITool, _ processes: [pid_t]) -> String?

    static let shared = TerminalSessionUsage(ledger: AssistantUsage.ledger, polling: .app) { session(of: $0, among: $1) }

    static let interval: TimeInterval = 15
    private static let pollKey = "terminal-session-usage"

    /// What the assistant of a terminal works on from a moment on: a hand-off, or the assistant attaching itself to an issue.
    private struct Handed: Equatable, Sendable {
        /// Nil for work that is no single task (several bugs handed over together).
        var task: UsageTask?
        var work: UsageWork?
        var at: Date
    }

    private struct Entry {
        weak var terminal: TerminalSession?
        var context: Context
        /// The tasks not written yet: the terminal's assistant has not named its session since.
        var handed: [Handed] = []
        /// What the ledger was last told about the terminal.
        var written: Written?
    }

    private struct Written: Equatable, Sendable {
        var session: String
        var since: Date
        var context: Context
    }

    /// One terminal as a look reads it, off the main actor.
    private struct Job: Sendable {
        var id: UUID
        var tool: CLITool
        var shell: pid_t
        var since: Date
        var context: Context
        var handed: [Handed]
        var written: Written?
    }

    private let ledger: UsageLedger
    private let polling: PollingScheduler
    private let lookup: Lookup
    private var entries: [UUID: Entry] = [:]
    /// The look under way.
    private var looking: Task<Void, Never>?
    /// Something changed while a look ran: it looks once more when it has finished.
    private var again = false

    init(ledger: UsageLedger, polling: PollingScheduler, lookup: @escaping Lookup) {
        self.ledger = ledger
        self.polling = polling
        self.lookup = lookup
    }

    // MARK: - What MarkView says

    /// `terminal` runs an assistant MarkView started: its sessions are filed under `context` from the start of its process on.
    func watch(_ terminal: TerminalSession, as context: Context) {
        entries[terminal.id] = Entry(terminal: terminal, context: context)
        schedule()
    }

    /// What watched terminal `id` is for, said by who opened it for something (a Cockpit step): it replaces what was said.
    func file(_ id: UUID, as context: Context) {
        guard entries[id] != nil else { return }
        entries[id]?.context = context
        lookSoon()
    }

    /// The assistant in terminal `id` works on `task` from `moment` on: MarkView handed it over, or the assistant attached itself.
    /// A nil task is work that belongs to no single one. It counts for the session the assistant holds then; a conversation
    /// started anew in the terminal later is a new chat. What a terminal was opened for stands: the agent of a Cockpit step
    /// that attaches itself to an issue stays the step's.
    func handed(_ id: UUID, task: UsageTask?, work: UsageWork?, at moment: Date = Date()) {
        guard let entry = entries[id], entry.context.task == nil else { return }
        entries[id]?.handed.append(Handed(task: task, work: work, at: moment))
        lookSoon()
    }

    /// The terminal MarkView started an assistant in whose shell is one of `processes` (the ancestors of a caller).
    func terminal(among processes: [pid_t]) -> UUID? {
        entries.first { _, entry in entry.terminal.map { $0.isRunning && processes.contains($0.shellPID) } ?? false }?.key
    }

    /// An assistant MarkView did not start says it works on `task`: the session of the nearest of `processes` (the caller's
    /// ancestors, nearest first) that is an assistant whose logs the ledger reads is filed under it from now on. It stays a
    /// session started outside MarkView.
    func attached(_ processes: [pid_t], project: String, task: UsageTask, work: UsageWork?, at moment: Date = Date()) async {
        let (ledger, lookup) = (ledger, lookup)
        // task: looks up the caller's session and writes it to the ledger, off the main actor; awaited in place
        await Task.detached(priority: .utility) {
            // The nearest first: an assistant another assistant started is the one that called.
            for process in processes {
                for tool in CLITool.allCases {
                    guard let session = lookup(tool, [process]) else { continue }
                    Self.write(UsageAttribution(assistant: tool.rawValue, session: session, since: moment, project: project,
                                                source: .outside, task: task, work: work), to: ledger)
                    return
                }
            }
        }.value
    }

    // MARK: - Looking

    private func schedule() {
        guard !polling.keys.contains(Self.pollKey) else { return }
        polling.every(Self.interval, key: Self.pollKey, pausesWhenHidden: false) { [weak self] in await self?.look() }
    }

    private func lookSoon() {
        if looking == nil { start() } else { again = true }
    }

    /// One look at every watched terminal that runs its assistant: a session it has named since the last look, or a task
    /// handed to it since, is written to the ledger. It returns when what was known at the call is written: with a look under
    /// way, after the one that follows it.
    func look() async {
        if let looking {
            again = true
            await looking.value
        } else {
            await start().value
        }
    }

    @discardableResult
    private func start() -> Task<Void, Never> {
        let task = Task { [weak self] in
            guard let self else { return }
            repeat {
                self.again = false
                self.entries = self.entries.filter { $0.value.terminal != nil }
                guard !self.entries.isEmpty else { break }
                let outcomes = await Self.read(self.jobs(), lookup: self.lookup, ledger: self.ledger)
                for outcome in outcomes { self.apply(outcome) }
            } while self.again
            self.looking = nil
            if self.entries.isEmpty { self.polling.stop(key: Self.pollKey) }
        }
        looking = task
        return task
    }

    private func jobs() -> [Job] {
        entries.compactMap { id, entry in
            guard let terminal = entry.terminal, terminal.isRunning, !terminal.isRemote, let tool = terminal.profile.tool,
                  let since = terminal.startedAt, terminal.shellPID > 0 else { return nil }
            return Job(id: id, tool: tool, shell: terminal.shellPID, since: since, context: entry.context, handed: entry.handed,
                       written: entry.written)
        }
    }

    private struct Outcome: Sendable {
        var id: UUID
        var written: Written
        /// How many of the job's handed tasks were written.
        var handed: Int
    }

    private func apply(_ outcome: Outcome) {
        guard var entry = entries[outcome.id] else { return }
        entry.written = outcome.written
        entry.handed.removeFirst(min(outcome.handed, entry.handed.count))
        entries[outcome.id] = entry
    }

    /// Looks the sessions up and writes what is new, off the main actor.
    nonisolated private static func read(_ jobs: [Job], lookup: @escaping Lookup, ledger: UsageLedger) async -> [Outcome] {
        // task: reads the assistants' own stores and writes to the ledger off the main actor; awaited in place
        await Task.detached(priority: .utility) {
            jobs.compactMap { job in
                guard let session = lookup(job.tool, ProcessTree.family(of: job.shell)) else { return nil }
                let now = Written(session: session, since: job.since, context: job.context)
                guard now != job.written || !job.handed.isEmpty else { return nil }
                return file(job, session: session, in: ledger) ? Outcome(id: job.id, written: now, handed: job.handed.count) : nil
            }
        }.value
    }

    /// Writes what MarkView knows about `session` of the job's terminal; false when the ledger refused, and the next look tries again.
    nonisolated private static func file(_ job: Job, session: String, in ledger: UsageLedger) -> Bool {
        let (assistant, context) = (job.tool.rawValue, job.context)
        var filed = true
        for handed in job.handed {
            filed = write(UsageAttribution(assistant: assistant, session: session, since: handed.at, project: context.project,
                                           source: context.source, task: handed.task, work: handed.work), to: ledger) && filed
        }
        var own = UsageAttribution(assistant: assistant, session: session, since: job.since, project: context.project,
                                   source: context.source, task: context.task, work: context.work)
        // What was known of the session before this terminal's process began still holds: a task handed to it before the
        // assistant came up, or in an earlier run of a conversation the terminal continues.
        if own.task == nil, let earlier = ledger.attribution(assistant: assistant, session: session, at: job.since), earlier.call == nil {
            own.task = earlier.task
            own.work = own.work ?? earlier.work
        }
        return write(own, to: ledger) && filed
    }

    @discardableResult
    nonisolated private static func write(_ attribution: UsageAttribution, to ledger: UsageLedger) -> Bool {
        do {
            try ledger.attribute(attribution)
            return true
        } catch {
            AppLog.app.error("[TerminalSessionUsage] a session was not filed: \(error.localizedDescription, privacy: .public)")
            return false
        }
    }

    /// The session of the first of `processes` that is assistant `tool`, as its logs name it; nil for an assistant whose logs
    /// the ledger does not read.
    nonisolated static func session(of tool: CLITool, among processes: [pid_t]) -> String? {
        guard let usage = tool.provider.usage, let logs = usage.localLogs else { return nil }
        let folder = AssistantUsage.logsHome.appendingPathComponent(usage.dataDirectoryName)
        return processes.lazy.compactMap { logs.session(of: $0, in: folder) }.first
    }
}
