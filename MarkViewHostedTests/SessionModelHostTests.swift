import Foundation
import MarkViewCore
import os
import SQLite3
import XCTest
@testable import MarkView

private func check(_ name: String, _ condition: Bool, _ detail: String = "", line: UInt = #line) {
    XCTAssertTrue(condition, name + " " + detail, line: line)
}

private let start = ISO8601DateFormatter().date(from: "2026-11-03T10:00:00Z")!
private func stamp(_ seconds: Int, fractional: Bool = true) -> String {
    let date = start.addingTimeInterval(TimeInterval(seconds))
    if fractional {
        let formatter = ISO8601DateFormatter()
        formatter.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        return formatter.string(from: date)
    }
    return ISO8601DateFormatter().string(from: date)
}

private func line(_ object: [String: Any]) -> Data { try! JSONSerialization.data(withJSONObject: object) }
private func reply(_ model: String, at seconds: Int, sidechain: Bool = false) -> Data {
    line(["type": "assistant", "timestamp": stamp(seconds), "isSidechain": sidechain,
          "message": ["role": "assistant", "model": model, "content": [["type": "text", "text": "ok"]]]])
}
private func switchCommand(_ shown: String, at seconds: Int, asParts: Bool = false) -> Data {
    let text = "<local-command-stdout>Set model to `\(shown)` and saved as your default for new sessions</local-command-stdout>"
    let content: Any = asParts ? [["type": "text", "text": text]] : text
    return line(["type": "user", "timestamp": stamp(seconds), "message": ["role": "user", "content": content]])
}
private func user(_ text: String, at seconds: Int) -> Data {
    line(["type": "user", "timestamp": stamp(seconds), "message": ["role": "user", "content": text]])
}

extension EditorHostTests {
    func testClaudeSessionModelParsing() {
        assertModelNamesAndReplies()
        assertModelConfirmations()
        assertOnlyLinesSinceTheAgentStarted()
        assertOddInput()
        assertConcurrentReaders()
        assertTitles()
    }

    private func assertModelNamesAndReplies() {
        // Names and families.
        check("an id names its family", ClaudeSessionModel.family(of: "claude-sonnet-5-5") == "sonnet")
        check("a display name names its family", ClaudeSessionModel.family(of: "Fable 5.1") == "fable")
        check("opus", ClaudeSessionModel.family(of: "claude-opus-5-5") == "opus")
        check("haiku", ClaudeSessionModel.family(of: "Claude Haiku 5.5") == "haiku")
        check("another vendor names none", ClaudeSessionModel.family(of: "gpt-5") == nil)

        // The reply of the session.
        check("the newest reply wins",
              ClaudeSessionModel.reading(lines: [reply("claude-fable-5-1", at: 1), reply("claude-sonnet-5-5", at: 5)])?.model == "sonnet")
        check("an id without a known family is kept as logged",
              ClaudeSessionModel.reading(lines: [reply("claude-nova-6-0", at: 1)])?.model == "claude-nova-6-0")
        check("a subagent's reply is not the session's model",
              ClaudeSessionModel.reading(lines: [reply("claude-sonnet-5-5", at: 1), reply("claude-haiku-5-5", at: 9, sidechain: true)])?.model == "sonnet")
        check("a placeholder reply is skipped",
              ClaudeSessionModel.reading(lines: [reply("claude-opus-5-5", at: 1), reply("<synthetic>", at: 9)])?.model == "opus")
        check("the reading carries the time of the line",
              ClaudeSessionModel.reading(lines: [reply("claude-opus-5-5", at: 7)])?.date == start.addingTimeInterval(7))
    }

    // /model confirms before the next reply.
    private func assertModelConfirmations() {
        check("a /model confirmation after a reply wins",
              ClaudeSessionModel.reading(lines: [reply("claude-fable-5-1", at: 1), switchCommand("Sonnet 5.5", at: 4)])?.model == "sonnet")
        check("a reply after the confirmation wins",
              ClaudeSessionModel.reading(lines: [switchCommand("Sonnet 5.5", at: 1), reply("claude-opus-5-5", at: 4)])?.model == "opus")
        check("a confirmation whose content is a list of parts",
              ClaudeSessionModel.reading(lines: [switchCommand("Opus 5.5", at: 2, asParts: true)])?.model == "opus")
        check("a confirmation without a family is ignored",
              ClaudeSessionModel.reading(lines: [reply("claude-fable-5-1", at: 1), switchCommand("Default (recommended)", at: 4)])?.model == "fable")
        check("ordinary user text that mentions a model is not a switch",
              ClaudeSessionModel.reading(lines: [reply("claude-fable-5-1", at: 1), user("please use sonnet for this", at: 4)])?.model == "fable")
    }

    // Only what happened since the agent started counts (a continued session carries old replies).
    private func assertOnlyLinesSinceTheAgentStarted() {
        check("lines older than since are ignored",
              ClaudeSessionModel.reading(lines: [reply("claude-opus-5-5", at: 1), reply("claude-sonnet-5-5", at: 3)],
                                         since: start.addingTimeInterval(10)) == nil)
        check("a line at since counts",
              ClaudeSessionModel.reading(lines: [reply("claude-opus-5-5", at: 10)], since: start.addingTimeInterval(10))?.model == "opus")
        check("old lines do not hide newer ones",
              ClaudeSessionModel.reading(lines: [reply("claude-opus-5-5", at: 1), reply("claude-sonnet-5-5", at: 20)],
                                         since: start.addingTimeInterval(10))?.model == "sonnet")
    }

    private func assertOddInput() {
        check("no lines, no reading", ClaudeSessionModel.reading(lines: []) == nil)
        check("garbage and blank lines are skipped",
              ClaudeSessionModel.reading(lines: [Data("not json".utf8), Data(), reply("claude-haiku-5-5", at: 1), Data("{".utf8)])?.model == "haiku")
        check("a line without a time is skipped",
              ClaudeSessionModel.reading(lines: [reply("claude-opus-5-5", at: 1),
                                                 line(["type": "assistant", "message": ["model": "claude-haiku-5-5"]])])?.model == "opus")
        check("a time without fractions is read",
              ClaudeSessionModel.reading(lines: [line(["type": "assistant", "timestamp": stamp(3, fractional: false),
                                                       "message": ["model": "claude-opus-5-5"]])])?.date == start.addingTimeInterval(3))
    }

    // Concurrent readers share the two timestamp parsers without changing their results.
    private func assertConcurrentReaders() {
        let concurrentLines = [reply("claude-opus-5-5", at: 1), line(["type": "assistant", "timestamp": stamp(3, fractional: false),
                                                                       "message": ["model": "claude-sonnet-5-5"]])]
        let expectedConcurrentDate = start.addingTimeInterval(3)
        let concurrentErrors = OSAllocatedUnfairLock(initialState: 0)
        DispatchQueue.concurrentPerform(iterations: 200) { _ in
            let result = ClaudeSessionModel.reading(lines: concurrentLines)
            if result?.model != "sonnet" || result?.date != expectedConcurrentDate { concurrentErrors.withLock { $0 += 1 } }
        }
        check("concurrent readers parse fractional and plain timestamps consistently", concurrentErrors.withLock { $0 } == 0)
    }

    private func assertTitles() {
        check("title: the model part is replaced", TerminalSession.title("Claude Code · fable", model: "sonnet") == "Claude Code · sonnet")
        check("title: a numbered tab keeps its number", TerminalSession.title("Claude Code 2 · fable", model: "opus") == "Claude Code 2 · opus")
        check("title: a title without a model gets one", TerminalSession.title("Claude Code", model: "sonnet") == "Claude Code · sonnet")
    }
}

extension EditorHostTests {
    /// Each assistant's own session log names the model its terminal runs now, and the tab follows it: Codex from the newest
    /// turn's settings, Antigravity from the newest step of the model. A reading from before the run began is not this run's. A
    /// terminal's own log is the one its CLI keeps open: a Codex rollout that is neither a subagent's nor a one-shot run's, the
    /// top-level Antigravity conversation. Another terminal's newer log in the same folder is not it.
    func testTerminalLogsNameTheModelTheTerminalRunsNow() throws {
        try assertRunningModelFollowsTheSessionLog()
        let fm = FileManager.default
        let home = fm.temporaryDirectory.appendingPathComponent("own-logs-\(UUID().uuidString)", isDirectory: true)
        defer { try? fm.removeItem(at: home) }
        try assertOwnCodexRolloutIsTheOneHeldOpen(home: home)
        try assertOwnAntigravityConversationIsTheTopLevelOne(home: home)
    }

    private func assertRunningModelFollowsTheSessionLog() {
        let start = Date(timeIntervalSince1970: 1_800_000_000)
        let fractional = ISO8601DateFormatter()
        fractional.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        func stamp(_ seconds: Int) -> String { fractional.string(from: start.addingTimeInterval(TimeInterval(seconds))) }
        func plain(_ seconds: Int) -> String { ISO8601DateFormatter().string(from: start.addingTimeInterval(TimeInterval(seconds))) }

        // Codex writes a turn's model when the turn starts; `/model` shows from the next turn on.
        let meta = line(["type": "session_meta", "timestamp": stamp(0), "payload": ["cwd": "/tmp/project", "originator": "codex-tui", "source": "cli"]])
        let turns = [meta,
                     line(["type": "turn_context", "timestamp": stamp(1), "payload": ["model": "gpt-start", "effort": "high"]]),
                     line(["type": "event_msg", "timestamp": stamp(2), "payload": ["type": "agent_message", "message": "ok"]]),
                     line(["type": "turn_context", "timestamp": stamp(10), "payload": ["model": "gpt-switched"]]),
                     line(["type": "response_item", "timestamp": stamp(11), "payload": ["type": "message"]])]
        XCTAssertEqual(CodexProvider.runningModel(lines: turns, since: nil), "gpt-switched")
        XCTAssertEqual(CodexProvider.runningModel(lines: turns, since: start.addingTimeInterval(5)), "gpt-switched")
        XCTAssertEqual(CodexProvider.runningModel(lines: Array(turns.prefix(3)), since: start), "gpt-start")
        XCTAssertNil(CodexProvider.runningModel(lines: turns, since: start.addingTimeInterval(20)), "a turn before this run is not its model")
        XCTAssertNil(CodexProvider.runningModel(lines: [meta], since: nil), "a session with no turn names no model")

        // Antigravity names the model on each of its steps.
        let steps = [line(["step_index": 0, "source": "USER", "type": "USER_INPUT", "created_at": plain(0)]),
                     line(["step_index": 1, "source": "MODEL", "type": "PLANNER_RESPONSE", "created_at": plain(1), "model": "gemini-start-high"]),
                     line(["step_index": 2, "source": "USER", "type": "USER_INPUT", "created_at": plain(5)]),
                     line(["step_index": 3, "source": "MODEL", "type": "PLANNER_RESPONSE", "created_at": plain(6), "model": "gemini-switched-low"]),
                     line(["step_index": 4, "source": "SYSTEM", "type": "TOOL_RESULT", "created_at": plain(7)])]
        XCTAssertEqual(AntigravityProvider.runningModel(transcript: steps, since: nil), "gemini-switched-low")
        XCTAssertEqual(AntigravityProvider.runningModel(transcript: Array(steps.prefix(3)), since: start), "gemini-start-high")
        XCTAssertNil(AntigravityProvider.runningModel(transcript: steps, since: start.addingTimeInterval(30)))
    }

    // The terminal's own Codex rollout is the one its process keeps open.
    private func assertOwnCodexRolloutIsTheOneHeldOpen(home: URL) throws {
        let fm = FileManager.default
        let day = home.appendingPathComponent(".codex/sessions/2026/12/17", isDirectory: true)
        try fm.createDirectory(at: day, withIntermediateDirectories: true)
        func rollout(_ name: String, originator: String, source: Any, age: TimeInterval) throws -> URL {
            let url = day.appendingPathComponent(name)
            let first = line(["type": "session_meta", "payload": ["cwd": "/tmp/project", "originator": originator, "source": source]])
            try (first + Data("\n".utf8)).write(to: url)
            try fm.setAttributes([.modificationDate: Date().addingTimeInterval(-age)], ofItemAtPath: url.path)
            return url
        }
        let own = try rollout("rollout-own.jsonl", originator: "codex-tui", source: "cli", age: 60)
        let subagent = try rollout("rollout-subagent.jsonl", originator: "codex-tui",
                                   source: ["subagent": ["thread_spawn": ["parent_thread_id": "own", "depth": 1]]], age: 5)
        let oneShot = try rollout("rollout-one-shot.jsonl", originator: "codex_exec", source: "exec", age: 3)
        _ = try rollout("rollout-other-terminal.jsonl", originator: "codex-tui", source: "cli", age: 1)
        XCTAssertNil(AgentActivityLog.codexLog(shell: getpid(), home: home), "a rollout no process of the terminal holds is not its own")
        let handles = try [own, subagent, oneShot].map { try FileHandle(forReadingFrom: $0) }
        defer { handles.forEach { try? $0.close() } }
        XCTAssertEqual(AgentActivityLog.codexLog(shell: getpid(), home: home)?.lastPathComponent, "rollout-own.jsonl")
        XCTAssertNil(AgentActivityLog.codexLog(shell: 0, home: home))
    }

    // The terminal's own Antigravity conversation is the top-level one among the folders its process keeps open.
    private func assertOwnAntigravityConversationIsTheTopLevelOne(home: URL) throws {
        let fm = FileManager.default
        let agy = home.appendingPathComponent(".gemini/antigravity-cli", isDirectory: true)
        let top = UUID().uuidString.lowercased(), child = UUID().uuidString.lowercased(), other = UUID().uuidString.lowercased()
        for id in [top, child, other] {
            try fm.createDirectory(at: agy.appendingPathComponent("brain/\(id)/scratch", isDirectory: true), withIntermediateDirectories: true)
        }
        var db: OpaquePointer?
        XCTAssertEqual(sqlite3_open(agy.appendingPathComponent("conversation_summaries.db").path, &db), SQLITE_OK)
        let sql = """
        CREATE TABLE conversation_summaries (conversation_id text, title text, preview text, status text, workspace_uris text,
            parent_conversation_id text, last_modified_time datetime);
        INSERT INTO conversation_summaries VALUES ('\(top)', 'Top', 'working', 'RUNNING', '[]', '', '2026-12-17 21:40:00');
        INSERT INTO conversation_summaries VALUES ('\(child)', '', '', 'RUNNING', '[]', '\(top)', '2026-12-17 21:45:00');
        INSERT INTO conversation_summaries VALUES ('\(other)', 'Other', '', 'IDLE', '[]', '', '2026-12-17 21:50:00');
        """
        XCTAssertEqual(sqlite3_exec(db, sql, nil, nil, nil), SQLITE_OK)
        sqlite3_close(db)
        XCTAssertNil(AgentActivityLog.antigravityConversationID(shell: getpid(), home: home))
        let folders = [agy.appendingPathComponent("brain/\(top)/scratch"), agy.appendingPathComponent("brain/\(child)")].map { open($0.path, O_RDONLY) }
        defer { folders.forEach { _ = close($0) } }
        XCTAssertTrue(folders.allSatisfy { $0 >= 0 })
        XCTAssertEqual(AgentActivityLog.antigravityConversationID(shell: getpid(), home: home), top)
        XCTAssertEqual(AgentActivityLog.antigravityConversation(id: top, home: home)?.title, "Top")
        XCTAssertEqual(AgentActivityLog.antigravityTranscript(top, home: home).path,
                       agy.appendingPathComponent("brain/\(top)/.system_generated/logs/transcript.jsonl").path)
    }
}
