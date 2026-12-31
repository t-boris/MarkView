import Foundation
import MarkViewCore
import XCTest
@testable import MarkView

/// The sessions of the assistants in MarkView's terminals are filed in the usage ledger under what MarkView knows about the
/// terminal: its project, who opened it, the task it was handed.
@MainActor
final class TerminalSessionUsageHostTests: XCTestCase {
    private var folder: URL!
    private var ledger: UsageLedger!
    /// The session each shell's assistant holds now, as the assistants' own stores would say.
    private let held = HeldSessions()
    private let start = Date(timeIntervalSince1970: 1_800_000_000)
    private static let claude = CLITool(rawValue: "claude")!
    private static let codex = CLITool(rawValue: "codex")!

    override func setUp() async throws {
        folder = FileManager.default.temporaryDirectory.appendingPathComponent("terminal-usage-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        ledger = UsageLedger(url: folder.appendingPathComponent("usage.sqlite"))
    }

    override func tearDown() async throws {
        ledger = nil
        try? FileManager.default.removeItem(at: folder)
    }

    // unchecked Sendable: `lock` guards the table; the look reads it off the main actor.
    private final class HeldSessions: @unchecked Sendable {
        private let lock = NSLock()
        private var byProcess: [pid_t: (tool: CLITool, session: String)] = [:]

        func set(_ session: String, for process: pid_t, of tool: CLITool = claude) { lock.withLock { byProcess[process] = (tool, session) } }
        func session(of tool: CLITool, among processes: [pid_t]) -> String? {
            lock.withLock { processes.lazy.compactMap { self.byProcess[$0] }.first { $0.tool == tool }?.session }
        }
    }

    private func registry() -> TerminalSessionUsage {
        let held = held
        return TerminalSessionUsage(ledger: ledger, polling: PollingScheduler(isAppActive: false)) { tool, processes in
            held.session(of: tool, among: processes)
        }
    }

    /// A terminal as the registry reads it: running assistant `tool` under shell `shell` since `seconds` after the start.
    private func terminal(_ tool: CLITool = claude, shell: pid_t, since seconds: TimeInterval = 0) -> TerminalSession {
        let terminal = TerminalSession(directory: folder, profile: .assistant(tool))
        terminal.childPID = shell
        terminal.startedAt = start.addingTimeInterval(seconds)
        terminal.isRunning = true
        return terminal
    }

    /// A call of `session` the reader of the logs wrote, `seconds` after the start, as one nobody told MarkView about.
    private func call(_ key: String, of session: String, at seconds: TimeInterval, work: UsageWork = .notStated, tool: CLITool = claude) throws {
        try ledger.addNow([UsageEntry(key: key, started: start.addingTimeInterval(seconds), seconds: 5, project: "/elsewhere", operation: "session",
                                      work: work, assistant: tool.rawValue, model: "m", tokens: UsageTokens(input: 100, output: 10),
                                      source: .outside, session: session)])
    }

    private func calls() -> [String: UsageEntry] {
        Dictionary(uniqueKeysWithValues: ledger.calls().map { ($0.key, $0) })
    }

    private let tab = TerminalSessionUsage.Context(project: "/p/shop", source: .terminal)

    func testTheSessionOfATabIsFiledUnderItsProjectAndATaskFromTheHandOffOn() async throws {
        let usage = registry(), shell: pid_t = 4_001
        let terminal = terminal(shell: shell, since: 100)
        usage.watch(terminal, as: tab)

        // The assistant has named no session yet: nothing is known, and nothing is filed.
        await usage.look()
        try call("early", of: "s1", at: 50)
        try call("first", of: "s1", at: 200, work: .research)
        XCTAssertEqual(calls()["first"]?.source, .outside)

        held.set("s1", for: shell)
        await usage.look()
        XCTAssertEqual(calls()["first"]?.source, .terminal, "the terminal's session is a session MarkView opened")
        XCTAssertEqual(calls()["first"]?.project, "/p/shop")
        XCTAssertNil(calls()["first"]?.task, "a chat nobody gave a task has none")
        XCTAssertEqual(calls()["first"]?.work, .research, "no declared type of work: the call keeps what its turn showed")
        XCTAssertEqual(calls()["early"]?.source, .outside, "what the session did before this terminal ran it is not the terminal's")

        // A bug is handed to the assistant: the session's calls from then on are the bug's.
        try call("second", of: "s1", at: 400)
        usage.handed(terminal.id, task: .bug("BUG-7"), work: .fixing, at: start.addingTimeInterval(300))
        await usage.look()
        XCTAssertNil(calls()["first"]?.task, "a call before the hand-off stays a chat")
        XCTAssertEqual(calls()["second"]?.task, .bug("BUG-7"))
        XCTAssertEqual(calls()["second"]?.work, .fixing)
        XCTAssertEqual(calls()["second"]?.source, .terminal)
        // The reader files the calls it reads later the same way.
        XCTAssertEqual(ledger.attribution(assistant: "claude", session: "s1", at: start.addingTimeInterval(900))?.task, .bug("BUG-7"))

        // Several bugs handed over together are no single task: the calls from then on are fixing, and nobody's.
        try call("batch", of: "s1", at: 1_200, work: .coding)
        usage.handed(terminal.id, task: nil, work: .fixing, at: start.addingTimeInterval(1_000))
        await usage.look()
        XCTAssertNil(calls()["batch"]?.task)
        XCTAssertEqual(calls()["batch"]?.work, .fixing)
        XCTAssertEqual(calls()["second"]?.task, .bug("BUG-7"), "what the bug used before stays the bug's")
    }

    func testATaskHandedBeforeTheAssistantCameUpIsItsSessions() async throws {
        // "Fix with AI" opens a terminal and hands the bug over at once; the assistant's process begins a moment later.
        let usage = registry(), shell: pid_t = 4_002
        let terminal = terminal(shell: shell, since: 3)
        usage.watch(terminal, as: tab)
        usage.handed(terminal.id, task: .bug("BUG-9"), work: .fixing, at: start)
        await usage.look()
        try call("fix", of: "s1", at: 30)

        held.set("s1", for: shell)
        await usage.look()
        XCTAssertEqual(calls()["fix"]?.task, .bug("BUG-9"), "the hand-off waited for the session's name")
        XCTAssertEqual(calls()["fix"]?.work, .fixing)
    }

    func testAConversationStartedAnewInTheTerminalIsANewChat() async throws {
        let usage = registry(), shell: pid_t = 4_003
        let terminal = terminal(shell: shell)
        usage.watch(terminal, as: tab)
        held.set("s1", for: shell)
        usage.handed(terminal.id, task: .feature("checkout"), work: .coding, at: start.addingTimeInterval(10))
        await usage.look()
        try call("built", of: "s1", at: 60)
        try call("chat", of: "s2", at: 700)

        // The person cleared the conversation: the program holds another session now.
        held.set("s2", for: shell)
        await usage.look()
        XCTAssertEqual(ledger.attribution(assistant: "claude", session: "s1", at: start.addingTimeInterval(60))?.task, .feature("checkout"))
        XCTAssertEqual(calls()["chat"]?.source, .terminal)
        XCTAssertEqual(calls()["chat"]?.project, "/p/shop")
        XCTAssertNil(calls()["chat"]?.task, "the new conversation was handed nothing")
    }

    func testAConversationATerminalContinuesKeepsItsTask() async throws {
        // The app was started again: the restored terminal continues the conversation the bug was handed to.
        let before = registry(), shell: pid_t = 4_004
        let first = terminal(shell: shell)
        before.watch(first, as: tab)
        held.set("s1", for: shell)
        before.handed(first.id, task: .bug("BUG-3"), work: .fixing, at: start.addingTimeInterval(10))
        await before.look()

        let after = registry(), restored = terminal(shell: 4_104, since: 5_000)
        after.watch(restored, as: tab)
        held.set("s1", for: 4_104)
        try call("later", of: "s1", at: 5_100)
        await after.look()
        XCTAssertEqual(calls()["later"]?.task, .bug("BUG-3"))
        XCTAssertEqual(calls()["later"]?.work, .fixing)
    }

    func testTheTerminalOfACockpitStepIsTheSteps() async throws {
        let usage = registry(), shell: pid_t = 4_005
        let terminal = terminal(Self.codex, shell: shell)
        usage.watch(terminal, as: tab)
        // The run's plan: a step the planner named a type for, a managed step whose kind fixes it, and one nobody stated a type for.
        var checking = CockpitStep(title: "Check the importer", agent: "Codex", assignment: "Run it", completionCondition: "It passes")
        checking.category = .testing
        var reviewing = CockpitStep(title: "Review", agent: "Codex", assignment: "Read the change", completionCondition: "Reviewed")
        reviewing.kind = .review
        let plain = CockpitStep(title: "By hand", agent: "Codex", assignment: "Do it", completionCondition: "Done")
        let plan = CockpitPlan(goal: "Deliver", controls: CockpitControls(), scenarios: [], steps: [checking, reviewing, plain],
                               successCriteria: [], unavailableOutcomes: [], alternatives: [], productionQA: nil)
        let run = UUID()
        func context(_ step: CockpitStep) -> TerminalSessionUsage.Context { .cockpitStep(step.id, of: plan, run: run, project: "/p/shop") }
        XCTAssertEqual(context(reviewing).work, .review)
        XCTAssertNil(context(plain).work, "a step nobody stated a type for leaves each call the type its turn shows")
        XCTAssertEqual(context(plain).task, .cockpit(run: run.uuidString, step: plain.id.uuidString))

        let step = UsageTask.cockpit(run: run.uuidString, step: checking.id.uuidString)
        usage.file(terminal.id, as: context(checking))
        held.set("r1", for: shell, of: Self.codex)
        try call("check", of: "r1", at: 20, work: .coding, tool: Self.codex)
        await usage.look()
        XCTAssertEqual(calls()["check"]?.task, step)
        XCTAssertEqual(calls()["check"]?.work, .testing, "the step's category is the type of its calls")
        XCTAssertEqual(calls()["check"]?.source, .cockpit)

        // The step's agent attaches itself to the feature the run implements: its calls stay the step's.
        usage.handed(terminal.id, task: .feature("checkout"), work: nil, at: start.addingTimeInterval(40))
        await usage.look()
        XCTAssertEqual(ledger.attribution(assistant: "codex", session: "r1", at: start.addingTimeInterval(60))?.task, step)
    }

    func testATerminalIsFoundByTheShellAnAssistantRunsUnder() async throws {
        let usage = registry()
        let terminal = terminal(shell: 4_006)
        usage.watch(terminal, as: tab)
        XCTAssertEqual(usage.terminal(among: [9_001, 4_006, 1_200]), terminal.id)
        XCTAssertNil(usage.terminal(among: [9_001, 1_200]))
        terminal.isRunning = false
        XCTAssertNil(usage.terminal(among: [4_006]), "a terminal whose process ended runs nobody")
    }

    func testAnAssistantStartedOutsideMarkViewAttachesItsOwnSession() async throws {
        let usage = registry()
        try call("before", of: "o1", at: 10)
        try call("after", of: "o1", at: 500, work: .coding)
        // The caller's ancestors, nearest first: the tool's own process, the assistant, its shell.
        held.set("o1", for: 7_002)
        await usage.attached([7_001, 7_002, 7_003], project: "/p/shop", task: .feature("checkout"), work: nil, at: start.addingTimeInterval(300))
        XCTAssertNil(calls()["before"]?.task)
        XCTAssertEqual(calls()["after"]?.task, .feature("checkout"))
        XCTAssertEqual(calls()["after"]?.source, .outside, "it stays a session nobody started from MarkView")
        XCTAssertEqual(calls()["after"]?.project, "/p/shop")
        XCTAssertEqual(calls()["after"]?.work, .coding)

        // A caller none of whose ancestors is an assistant with a session files nothing.
        await usage.attached([8_001, 8_002], project: "/p/shop", task: .bug("BUG-1"), work: .fixing, at: start.addingTimeInterval(600))
        XCTAssertEqual(ledger.attribution(assistant: "claude", session: "o1", at: start.addingTimeInterval(900))?.task, .feature("checkout"))

        // An assistant another assistant started is the one that called: the nearest is filed, the one above it is not.
        held.set("x1", for: 7_001, of: Self.codex)
        await usage.attached([7_001, 7_002, 7_003], project: "/p/shop", task: .bug("BUG-2"), work: .fixing, at: start.addingTimeInterval(700))
        XCTAssertEqual(ledger.attribution(assistant: "codex", session: "x1", at: start.addingTimeInterval(900))?.task, .bug("BUG-2"))
        XCTAssertEqual(ledger.attribution(assistant: "claude", session: "o1", at: start.addingTimeInterval(900))?.task, .feature("checkout"))
    }

    // MARK: - The assistants' own stores

    func testClaudeCodeNamesTheSessionOfItsProcess() throws {
        let data = folder.appendingPathComponent(".claude", isDirectory: true)
        try FileManager.default.createDirectory(at: data.appendingPathComponent("sessions"), withIntermediateDirectories: true)
        let pid = ProcessInfo.processInfo.processIdentifier
        let began = try XCTUnwrap(ProcessTree.started(pid))
        func write(startedAt: Date, process: pid_t = pid) throws {
            let object: [String: Any] = ["pid": Int(process), "sessionId": "c-1", "cwd": folder.path, "startedAt": Int(startedAt.timeIntervalSince1970 * 1000)]
            try JSONSerialization.data(withJSONObject: object).write(to: data.appendingPathComponent("sessions/\(pid).json"))
        }
        let log = ClaudeUsage.Log()
        XCTAssertNil(log.session(of: pid, in: data), "a process that wrote no file holds no session")
        try write(startedAt: began.addingTimeInterval(1))
        XCTAssertEqual(log.session(of: pid, in: data), "c-1")
        try write(startedAt: began.addingTimeInterval(-86_400))
        XCTAssertNil(log.session(of: pid, in: data), "a file a process that is gone left under the same number is not this process's")
        try write(startedAt: began.addingTimeInterval(1), process: pid + 1)
        XCTAssertNil(log.session(of: pid, in: data), "a file that names another process")
    }

    func testCodexNamesTheSessionOfTheRolloutItsProcessKeepsOpen() throws {
        let data = folder.appendingPathComponent(".codex", isDirectory: true)
        let day = data.appendingPathComponent("sessions/2027/01/15", isDirectory: true)
        try FileManager.default.createDirectory(at: day, withIntermediateDirectories: true)
        func rollout(_ name: String, _ payload: [String: Any]) throws -> URL {
            let url = day.appendingPathComponent(name)
            let line = try JSONSerialization.data(withJSONObject: ["type": "session_meta", "payload": payload])
            try (line + Data("\n".utf8)).write(to: url)
            return url
        }
        let own = try rollout("rollout-own.jsonl", ["id": "x-1", "cwd": folder.path])
        let oneShot = try rollout("rollout-exec.jsonl", ["id": "x-2", "cwd": folder.path, "originator": "codex_exec"])
        let pid = ProcessInfo.processInfo.processIdentifier
        let log = CodexUsage.Log()
        XCTAssertNil(log.session(of: pid, in: data), "a rollout nobody keeps open is nobody's session")

        let kept = try FileHandle(forReadingFrom: oneShot)
        XCTAssertNil(log.session(of: pid, in: data), "the rollout of a one-shot run is not a terminal's session")
        let held = try FileHandle(forReadingFrom: own)
        XCTAssertEqual(log.session(of: pid, in: data), "x-1")
        try held.close()
        try kept.close()
    }
}
