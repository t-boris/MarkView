import Foundation
import MarkViewCore
import XCTest
@testable import MarkView

/// A structured request of the delayed-test fixture for one assistant.
private struct CompletionRequests {
    let project: URL

    func callAsFunction(_ tool: CLITool, timeout: TimeInterval?) -> CLICompletion.Request {
        var request = CLICompletion.Request(project: project, prompt: "[delayed-test]", readableFolder: project)
        request.tool = tool
        request.timeout = timeout
        request.jsonSchema = ["type": "object", "properties": ["ok": ["type": "boolean"]], "required": ["ok"]]
        return request
    }
}

/// The request of a Codex run of the session tests.
private struct CodexRequests {
    let project: URL
    let codex: CLITool

    func callAsFunction(_ prompt: String, readsFiles: Bool, timeout: TimeInterval?) -> CLICompletion.Request {
        var request = CLICompletion.Request(project: project, prompt: prompt, readableFolder: readsFiles ? project : nil)
        request.tool = codex
        request.timeout = timeout
        request.jsonSchema = ["type": "object", "properties": ["ok": ["type": "boolean"]], "required": ["ok"]]
        return request
    }
}

/// What the fixture and the app recorded about the runs of this test: rollout files, session notes and deletes.
private struct CodexRunRecords {
    let root: URL
    let sessions: URL
    let notes: URL
    private var earlierRollouts: Set<String> = []
    private var earlierDeletes = 0

    /// Only what this test leaves counts (the other test of the suite shares the fixture's folder).
    init(root: URL, sessions: URL, notes: URL) {
        self.root = root
        self.sessions = sessions
        self.notes = notes
        earlierRollouts = Set(rollouts())
        earlierDeletes = deletes().count
    }

    private func rollouts() -> [String] {
        (FileManager.default.enumerator(at: sessions, includingPropertiesForKeys: nil)?.allObjects as? [URL] ?? [])
            .map(\.lastPathComponent).filter { $0.hasPrefix("rollout-") }.sorted()
    }
    func noted() -> [String] { ((try? FileManager.default.contentsOfDirectory(atPath: notes.path)) ?? []).sorted() }
    func deletes() -> [String] {
        ((try? String(contentsOf: root.appendingPathComponent("codex-deleted.txt"), encoding: .utf8)) ?? "")
            .split(separator: "\n").map(String.init)
    }
    func newRollouts() -> [String] { rollouts().filter { !earlierRollouts.contains($0) } }
    func newDeletes() -> Int { deletes().count - earlierDeletes }
    func lastRun() throws -> [String: Bool] {
        let text = try String(contentsOf: root.appendingPathComponent("codex-runs.jsonl"), encoding: .utf8)
        let line = try XCTUnwrap(text.split(separator: "\n").last)
        return try XCTUnwrap(JSONSerialization.jsonObject(with: Data(line.utf8)) as? [String: Bool])
    }
}

/// Runs real completion processes only against an isolated, local fixture executable.
final class CLICompletionTimeoutHostTests: XCTestCase {
    /// The temporary home, the folder that holds it and the fixture executable the suite prepared; nil (with a failure) in any
    /// other host, home or folder, or while assistant processes of another test are still running.
    @MainActor private func isolatedFixture() -> (home: URL, root: URL, fixture: URL)? {
        let environment = ProcessInfo.processInfo.environment
        guard Bundle.main.bundleIdentifier == "com.markview.tests.apphost",
              let homePath = environment["MARKVIEW_CLI_TEST_HOME"],
              environment["CFFIXED_USER_HOME"] == homePath,
              let fixturePath = environment["MARKVIEW_CLI_TEST_FIXTURE"] else {
            XCTFail("Completion checks require an isolated app host, temporary home and fixture executable")
            return nil
        }
        let home = URL(fileURLWithPath: homePath).resolvingSymlinksInPath()
        let root = home.deletingLastPathComponent()
        let temporaryRoot = URL(fileURLWithPath: "/tmp").resolvingSymlinksInPath()
        let fixture = URL(fileURLWithPath: fixturePath).resolvingSymlinksInPath()
        let sessionNotes = KeptSessions.folder.resolvingSymlinksInPath()
        guard home.lastPathComponent == "home", root.lastPathComponent.hasPrefix("mvcli-test-"),
              home.path.hasPrefix(temporaryRoot.path + "/"),
              URL(fileURLWithPath: NSHomeDirectory()).resolvingSymlinksInPath() == home,
              fixture.deletingLastPathComponent() == root, fixture.lastPathComponent == "timeout.py",
              FileManager.default.isExecutableFile(atPath: fixture.path),
              sessionNotes.path.hasPrefix(home.path + "/"),
              AgentProcesses.count == 0 else {
            XCTFail("Completion checks refused a nonisolated home, fixture, log or child registry")
            return nil
        }
        return (home, root, fixture)
    }

    /// Clears the test host's settings before and after a test (the assistant paths it points at the fixture).
    private func isolateSettings() {
        let defaults = UserDefaults.standard
        defaults.removePersistentDomain(forName: "com.markview.tests.apphost")
        addTeardownBlock {
            AgentProcesses.terminateAll(grace: 0.2)
            defaults.removePersistentDomain(forName: "com.markview.tests.apphost")
            defaults.synchronize()
        }
    }

    @MainActor func testCompletionDeadlinesAndCancellation() async throws {
        try XCTSkipIf(ProcessInfo.processInfo.environment["MARKVIEW_CLI_TEST_HOME"] == nil,
                      "Needs its isolated host: tools/tests/cli-completion-timeout-host-tests.sh")
        executionTimeAllowance = 180
        guard let (_, root, fixture) = isolatedFixture() else { return }
        guard let codex = CLITool(rawValue: "codex"), let claude = CLITool(rawValue: "claude"),
              let copilot = CLITool(rawValue: "copilot") else {
            XCTFail("The completion providers must be registered")
            return
        }
        isolateSettings()
        let tools = [copilot, codex, claude]
        for tool in tools { CLIToolLocator.setOverride(fixture.path, for: tool) }
        guard tools.allSatisfy({ CLIToolLocator.resolve($0) == fixture.path }) else {
            XCTFail("Every completion provider must resolve to the local test fixture")
            return
        }
        let project = root.appendingPathComponent("project", isDirectory: true)
        try FileManager.default.createDirectory(at: project, withIntermediateDirectories: true)
        let request = CompletionRequests(project: project)
        XCTAssertEqual(CLICompletion.Request(project: project, prompt: "x").timeout, 180)
        try await assertCapturedWindowAssistant(request, claude: claude, codex: codex)
        for tool in tools {
            try await assertDeadlineAndCancellation(request, tool: tool)
        }
        for tool in [codex, copilot] {
            try await assertUncooperativeCLIIsKilled(request, tool: tool, project: project)
        }
        try await assertProviderErrorFails(request, tool: copilot)
        try await assertEveryRunIsInTheUsageLedger(request, claude: claude, copilot: copilot)
        for _ in 0..<100 where AgentProcesses.count != 0 { try await Task.sleep(nanoseconds: 10_000_000) }
        XCTAssertEqual(AgentProcesses.count, 0, "Completed and cancelled test assistants must be removed")
    }

    /// Every run above is a call in the usage ledger, however it ended; a run that ends well is written with the account of
    /// its models, and one that runs out of time with what it had reported until then.
    @MainActor private func assertEveryRunIsInTheUsageLedger(_ request: CompletionRequests, claude: CLITool, copilot: CLITool) async throws {
        let ledger = AssistantUsage.ledger
        var slow = request(claude, timeout: 1.5)
        slow.prompt = "[slow]"
        do {
            _ = try await CLICompletion.run(slow)
            XCTFail("The slow run must run out of time")
        } catch CLICompletion.Failure.timedOut {}
        ledger.waitForWrites()

        let here = UsageFilter(matching: [.project: AssistantUsage.project(request.project)])
        let calls = ledger.calls(here)
        let ended = Dictionary(grouping: calls.filter { $0.run.isEmpty }, by: \.outcome).mapValues(\.count)
        // The window's run and one per assistant end well; each assistant has one timeout and one stop, Codex and Copilot one
        // killed run each (a stop), Copilot one provider error; and the slow run of this check.
        XCTAssertEqual(ended[.ok], 4)
        XCTAssertEqual(ended[.timeout], 4)
        XCTAssertEqual(ended[.cancelled], 5)
        XCTAssertEqual(ended[.failed], 1)
        XCTAssertEqual(ledger.total(here).entries, 14, "a call is counted once, whatever models its run used")

        let good = try XCTUnwrap(calls.first { $0.assistant == claude.rawValue && $0.outcome == .ok && $0.run.isEmpty })
        XCTAssertEqual(good.model, "fixture-model", "the model the run reports")
        XCTAssertEqual(good.tokens, UsageTokens(input: 325, cacheRead: 300, cacheWrite: 20, output: 40))
        XCTAssertEqual(good.requests, 2)
        let helper = try XCTUnwrap(calls.first { $0.run == good.key })
        XCTAssertEqual([helper.model, helper.assistant], ["fixture-helper", claude.rawValue])
        XCTAssertEqual(helper.tokens, UsageTokens(input: 9, cacheRead: 0, cacheWrite: 0, output: 2))

        let outOfTime = try XCTUnwrap(calls.first { $0.assistant == claude.rawValue && $0.outcome == .timeout && $0.seconds > 1 })
        XCTAssertEqual(outOfTime.tokens, UsageTokens(input: 123, cacheRead: 100, cacheWrite: 20, output: 7),
                       "a run that ran out of time has used what it reported before that")
        XCTAssertEqual(outOfTime.model, "fixture-model")
        let failed = try XCTUnwrap(calls.first { $0.outcome == .failed })
        XCTAssertEqual(failed.assistant, copilot.rawValue)
    }

    /// An assistant captured with the request wins over the request's own, and its default model stays the default.
    @MainActor private func assertCapturedWindowAssistant(_ request: CompletionRequests, claude: CLITool, codex: CLITool) async throws {
        var windowRequest = request(claude, timeout: nil)
        windowRequest.assistantOverride = CLICompletion.Assistant(tool: codex, model: "window-model")
        XCTAssertTrue(windowRequest.tool == codex && windowRequest.resolvedModel == "window-model")
        windowRequest.assistantOverride = CLICompletion.Assistant(tool: codex, model: nil)
        windowRequest.model = "stale-project-model"
        XCTAssertNil(windowRequest.resolvedModel, "A captured CLI default must not pick up another model")
        let windowResult = try await CLICompletion.run(windowRequest)
        XCTAssertTrue((windowResult.structured as? [String: Any])?["ok"] as? Bool == true)
    }

    @MainActor private func assertDeadlineAndCancellation(_ request: CompletionRequests, tool: CLITool) async throws {
        let result = try await CLICompletion.run(request(tool, timeout: nil))
        XCTAssertTrue((result.structured as? [String: Any])?["ok"] as? Bool == true)
        do {
            _ = try await CLICompletion.run(request(tool, timeout: 0.1))
            XCTFail("An explicit deadline must stop the request")
        } catch CLICompletion.Failure.timedOut(let failedTool, _) {
            XCTAssertEqual(failedTool, tool)
        }
        let task = Task { try await CLICompletion.run(request(tool, timeout: nil)) }
        try await Task.sleep(nanoseconds: 120_000_000)
        task.cancel()
        do {
            _ = try await task.value
            XCTFail("Stopping must cancel an unbounded request")
        } catch is CancellationError {}
    }

    @MainActor private func assertUncooperativeCLIIsKilled(_ request: CompletionRequests, tool: CLITool, project: URL) async throws {
        var stubborn = request(tool, timeout: nil)
        stubborn.prompt = "[ignores-term]"
        let ready = project.appendingPathComponent("stubborn-ready")
        try? FileManager.default.removeItem(at: ready)
        let task = Task { try await CLICompletion.run(stubborn) }
        for _ in 0..<200 where !FileManager.default.fileExists(atPath: ready.path) {
            try await Task.sleep(nanoseconds: 10_000_000)
        }
        XCTAssertTrue(FileManager.default.fileExists(atPath: ready.path), "The test CLI must start")
        task.cancel()
        do {
            _ = try await task.value
            XCTFail("Cancellation must kill an uncooperative CLI")
        } catch is CancellationError {}
        for _ in 0..<400 where AgentProcesses.count != 0 { try await Task.sleep(nanoseconds: 10_000_000) }
        XCTAssertEqual(AgentProcesses.count, 0, "An uncooperative test CLI must be reaped")
    }

    @MainActor private func assertProviderErrorFails(_ request: CompletionRequests, tool: CLITool) async throws {
        var failed = request(tool, timeout: nil)
        failed.prompt = "[provider-error]"
        do {
            _ = try await CLICompletion.run(failed)
            XCTFail("Provider errors must fail the run")
        } catch CLICompletion.Failure.failed(_, let detail) {
            XCTAssertTrue(detail.contains("fixture provider error"))
        }
    }

    /// A Codex run that may read files keeps its session for the subagents it is asked to start, and the session is deleted when
    /// the run ends: with an answer, a timeout or a stop. A run without files keeps none and its subagent tools stay off. Sessions
    /// noted by a MarkView whose process is gone (a crash) are deleted by the launch sweep; a running one's are left alone.
    @MainActor func testCodexSessionsOfRunsThatReadFilesAreDeletedHoweverTheyEnd() async throws {
        try XCTSkipIf(ProcessInfo.processInfo.environment["MARKVIEW_CLI_TEST_HOME"] == nil,
                      "Needs its isolated host: tools/tests/cli-completion-timeout-host-tests.sh")
        executionTimeAllowance = 120
        guard let (home, root, fixture) = isolatedFixture() else { return }
        guard let codex = CLITool(rawValue: "codex") else {
            XCTFail("Codex must be registered")
            return
        }
        isolateSettings()
        CLIToolLocator.setOverride(fixture.path, for: codex)
        let fm = FileManager.default
        let project = root.appendingPathComponent("project-sessions", isDirectory: true)
        try fm.createDirectory(at: project, withIntermediateDirectories: true)
        let sessions = home.appendingPathComponent(".codex/sessions", isDirectory: true)
        let notes = KeptSessions.folder.appendingPathComponent(codex.rawValue, isDirectory: true)
        let records = CodexRunRecords(root: root, sessions: sessions, notes: notes)
        let request = CodexRequests(project: project, codex: codex)

        try await assertAnsweredRunDeletesItsSession(request, records: records)
        try await assertTimedOutRunDeletesItsSession(request, records: records)
        try await assertStoppedRunDeletesItsSession(request, records: records)

        // No files: nothing to hand to subagents, so no session and no delete.
        _ = try await CLICompletion.run(request("Check.", readsFiles: false, timeout: nil))
        XCTAssertEqual(try records.lastRun(), ["ephemeral": true, "agents_off": true, "asks_for_subagents": false])
        XCTAssertEqual(records.newDeletes(), 3)

        try await assertSubagentsAreCountedBeforeTheSessionIsDeleted(request, records: records)

        try await assertLaunchSweepDeletesLeftSessions(records: records)
    }

    // An answer: subagents on, the session kept while the run lasts and deleted before the answer is handed back.
    @MainActor private func assertAnsweredRunDeletesItsSession(_ request: CodexRequests, records: CodexRunRecords) async throws {
        let answer = try await CLICompletion.run(request("Check.", readsFiles: true, timeout: nil))
        XCTAssertTrue((answer.structured as? [String: Any])?["ok"] as? Bool == true)
        XCTAssertEqual(try records.lastRun(), ["ephemeral": false, "agents_off": false, "asks_for_subagents": true])
        XCTAssertEqual(records.newDeletes(), 1, "The answered run's session is deleted")
        XCTAssertEqual(records.newRollouts(), [])
        XCTAssertEqual(records.noted(), [])
    }

    // The run's own report leaves out what the subagents it started used: that is only in their logs, which go with the
    // session. They are read into the usage ledger first, as parts of the call.
    @MainActor private func assertSubagentsAreCountedBeforeTheSessionIsDeleted(_ request: CodexRequests, records: CodexRunRecords) async throws {
        let codex = request.codex.rawValue
        func parts() -> [UsageEntry] {
            AssistantUsage.ledger.waitForWrites()
            return AssistantUsage.ledger.calls(UsageFilter(matching: [.assistant: codex])).filter { !$0.run.isEmpty }
        }
        XCTAssertEqual(parts(), [], "a run without subagents has no parts")
        _ = try await CLICompletion.run(request("Check. [subagent]", readsFiles: true, timeout: nil))
        XCTAssertEqual(records.newDeletes(), 4)
        XCTAssertEqual(records.newRollouts(), [], "the session and its subagent's log are gone")

        let part = try XCTUnwrap(parts().first)
        XCTAssertEqual(parts().count, 1)
        let own = try XCTUnwrap(AssistantUsage.ledger.calls(UsageFilter(matching: [.assistant: codex])).first { $0.key == part.run })
        XCTAssertEqual([own.tokens.input, own.tokens.output], [1_000, 9], "the call's own entry holds what its run reported")
        XCTAssertEqual([part.tokens.input, part.tokens.cacheRead ?? 0, part.tokens.output], [440, 400, 3])
        XCTAssertEqual([part.model, part.operation, part.detail, part.project, part.source.rawValue],
                       ["fixture-helper", own.operation, own.detail, own.project, own.source.rawValue])
        XCTAssertEqual(part.seconds, 0, "the call's own entry has the time of the whole run")
    }

    // A timeout.
    @MainActor private func assertTimedOutRunDeletesItsSession(_ request: CodexRequests, records: CodexRunRecords) async throws {
        do {
            _ = try await CLICompletion.run(request("[slow]", readsFiles: true, timeout: 1))
            XCTFail("The deadline must stop the run")
        } catch CLICompletion.Failure.timedOut {}
        XCTAssertEqual(records.newDeletes(), 2, "A timed-out run's session is deleted")
        XCTAssertEqual(records.newRollouts(), [])
        XCTAssertEqual(records.noted(), [])
    }

    // A stop while the CLI runs: the session is noted while it runs and deleted although the run was cancelled.
    @MainActor private func assertStoppedRunDeletesItsSession(_ request: CodexRequests, records: CodexRunRecords) async throws {
        let stopped = Task { try await CLICompletion.run(request("[slow]", readsFiles: true, timeout: nil)) }
        for _ in 0..<300 where records.newRollouts().isEmpty || records.noted().isEmpty { try await Task.sleep(nanoseconds: 10_000_000) }
        XCTAssertEqual(records.newRollouts().count, 1, "The test CLI must start and keep its session")
        XCTAssertEqual(records.noted().count, 1, "A running run's session is noted")
        stopped.cancel()
        do {
            _ = try await stopped.value
            XCTFail("Stopping must cancel the run")
        } catch is CancellationError {}
        XCTAssertEqual(records.newDeletes(), 3, "A stopped run's session is deleted")
        XCTAssertEqual(records.newRollouts(), [])
        XCTAssertEqual(records.noted(), [])
    }

    // The launch sweep: a session noted by a process that is gone is deleted; a running MarkView's session is left alone.
    @MainActor private func assertLaunchSweepDeletesLeftSessions(records: CodexRunRecords) async throws {
        let fm = FileManager.default
        let sessions = records.sessions, notes = records.notes
        let day = sessions.appendingPathComponent("2026/11/27", isDirectory: true)
        try fm.createDirectory(at: day, withIntermediateDirectories: true)
        let left = UUID().uuidString.lowercased(), live = UUID().uuidString.lowercased()
        for id in [left, live] {
            try Data().write(to: day.appendingPathComponent("rollout-2026-11-27T10-00-00-\(id).jsonl"))
        }
        try fm.createDirectory(at: notes, withIntermediateDirectories: true)
        try String(Int32.max).write(to: notes.appendingPathComponent(left), atomically: true, encoding: .utf8)
        try String(getpid()).write(to: notes.appendingPathComponent(live), atomically: true, encoding: .utf8)
        await KeptSessions.deleteLeftovers()
        XCTAssertEqual(records.newRollouts(), ["rollout-2026-11-27T10-00-00-\(live).jsonl"])
        XCTAssertEqual(records.noted(), [live])
        XCTAssertEqual(records.deletes().last, left)
        try fm.removeItem(at: notes.appendingPathComponent(live))
        try fm.removeItem(at: day.appendingPathComponent("rollout-2026-11-27T10-00-00-\(live).jsonl"))
    }
}
