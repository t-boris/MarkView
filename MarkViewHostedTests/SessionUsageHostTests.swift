import Foundation
import MarkViewCore
import os
import XCTest
@testable import MarkView

/// Lines of the two assistants' session logs in the shapes their programs write (Claude Code 2.1, Codex 0.180), with made-up
/// ids, folders and figures.
private enum LogLine {
    static let stamps = SessionLogLine.timestampFormatter()

    static func json(_ object: [String: Any]) -> String {
        // The programs write `/` as it is.
        String(decoding: (try? JSONSerialization.data(withJSONObject: object, options: [.sortedKeys, .withoutEscapingSlashes])) ?? Data(), as: UTF8.self)
    }

    struct Tokens {
        var input = 0
        var cacheWrite = 0
        var cacheRead = 0
        var output = 0
    }

    /// One content block of a model call of Claude Code.
    static func claudeCall(_ id: String, at: Date, session: String = "own", tokens: Tokens, tools: [String] = [], agent: String? = nil,
                           folder: String = "/p/shop") -> String {
        var line: [String: Any] = [
            "type": "assistant", "timestamp": stamps.string(from: at), "sessionId": session, "cwd": folder, "requestId": "req-\(id)",
            "isSidechain": agent != nil, "effort": "high",
            "message": [
                "id": "msg-\(id)", "model": "claude-test-1", "role": "assistant",
                "content": tools.map { ["type": "tool_use", "id": "tool-\($0)", "name": $0, "input": [String: Any]()] as [String: Any] },
                "usage": ["input_tokens": tokens.input, "cache_creation_input_tokens": tokens.cacheWrite,
                          "cache_read_input_tokens": tokens.cacheRead, "output_tokens": tokens.output]
            ] as [String: Any]
        ]
        if let agent { line["agentId"] = agent }
        return json(line)
    }

    static func claudePrompt(_ id: String, at: Date, session: String = "own", agent: String? = nil, meta: Bool = false,
                             summary: Bool = false) -> String {
        var line: [String: Any] = ["type": "user", "timestamp": stamps.string(from: at), "sessionId": session, "uuid": id,
                                   "isSidechain": agent != nil, "message": ["role": "user", "content": "made-up prompt"]]
        if let agent { line["agentId"] = agent }
        if meta { line["isMeta"] = true }
        if summary { line["isCompactSummary"] = true }
        return json(line)
    }

    /// The line Claude Code writes where it compacts a conversation.
    static func claudeCompaction(at: Date, session: String = "own") -> String {
        json(["type": "system", "subtype": "compact_boundary", "timestamp": stamps.string(from: at), "sessionId": session,
              "isSidechain": false, "content": "made-up notice"])
    }

    /// The result of a tool. Claude Code says since 2026-10 who allowed the tool: `config`, `hook`, or the person's own answer.
    static func claudeToolResult(at: Date, session: String = "own", allowedBy source: String? = nil) -> String {
        var line: [String: Any] = [
            "type": "user", "timestamp": stamps.string(from: at), "sessionId": session, "uuid": "result-\(at.timeIntervalSince1970)",
            "toolUseResult": ["ok": true],
            "message": ["role": "user", "content": [["type": "tool_result", "tool_use_id": "tool-1", "content": "ok"]]]
        ]
        if let source { line["permissionDecision"] = ["decision": "accept", "source": source] }
        return json(line)
    }

    /// The first line of a Codex rollout. A subagent's names the session that started it.
    static func codexMeta(_ id: String, session: String? = nil, at: Date, subagentOf parent: String? = nil, folder: String = "/p/shop") -> String {
        var payload: [String: Any] = ["id": id, "session_id": session ?? id, "cwd": folder, "originator": "codex-tui", "source": "cli"]
        if let parent { payload["source"] = ["subagent": ["thread_spawn": ["parent_thread_id": parent, "depth": 1]]] }
        return json(["type": "session_meta", "timestamp": stamps.string(from: at), "payload": payload])
    }

    static func codexTurn(_ turn: String, at: Date, model: String = "gpt-test-1", folder: String = "/p/shop") -> [String] {
        [json(["type": "turn_context", "timestamp": stamps.string(from: at),
               "payload": ["turn_id": turn, "cwd": folder, "model": model, "effort": "medium"]]),
         json(["type": "event_msg", "timestamp": stamps.string(from: at),
               "payload": ["type": "task_started", "turn_id": turn, "started_at": Int(at.timeIntervalSince1970)]])]
    }

    /// The record of one model response, and the running total Codex writes beside it.
    static func codexCall(_ id: String, at: Date, turn: String, session: String, thread: String? = nil, tokens: Tokens,
                          model: String = "gpt-test-1") -> [String] {
        [json(["type": "token_usage_record", "timestamp": stamps.string(from: at), "ordinal": 1,
               "payload": ["response_id": "resp-\(id)", "session_id": session, "thread_id": thread ?? session, "turn_id": turn, "model": model,
                           "usage": ["input_tokens": tokens.input, "cached_input_tokens": tokens.cacheRead,
                                     "cache_write_input_tokens": tokens.cacheWrite, "output_tokens": tokens.output,
                                     "reasoning_output_tokens": 0, "total_tokens": tokens.input + tokens.output]]]),
         codexTotal(at: at, tokens: tokens.input + tokens.output)]
    }

    static func codexTotal(at: Date, tokens: Int?) -> String {
        let info: Any = tokens.map { ["total_token_usage": ["total_tokens": $0]] as [String: Any] } ?? NSNull()
        return json(["type": "event_msg", "timestamp": stamps.string(from: at), "payload": ["type": "token_count", "info": info]])
    }

    static func codexItem(_ item: [String: Any], at: Date) -> String {
        json(["type": "event_msg", "timestamp": stamps.string(from: at), "payload": ["type": "item_completed", "item": item]])
    }
}

/// The assistants' own session logs are read into the usage ledger by one reader (`SessionLogReader`, `SessionUsageIntake`):
/// every call of every session once, with its largest figures, filed under what MarkView knows about the session. The usage
/// indicators and the Cockpit read the ledger.
final class SessionUsageHostTests: XCTestCase {
    private var home: URL!
    private var ledger: UsageLedger!
    private let t0 = Date(timeIntervalSince1970: 1_800_000_000)
    private let claude = CLITool(rawValue: "claude")!
    private let codex = CLITool(rawValue: "codex")!

    override func setUpWithError() throws {
        home = FileManager.default.temporaryDirectory.appendingPathComponent("session-usage-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: home, withIntermediateDirectories: true)
        ledger = UsageLedger(url: home.appendingPathComponent("ledger.sqlite"))
    }

    override func tearDownWithError() throws {
        ledger = nil
        try? FileManager.default.removeItem(at: home)
    }

    private func at(_ seconds: TimeInterval) -> Date { t0.addingTimeInterval(seconds) }

    @discardableResult
    private func write(_ lines: [String], to path: String, end: String = "\n") throws -> URL {
        let file = home.appendingPathComponent(path)
        try FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data((lines.joined(separator: "\n") + end).utf8).write(to: file)
        return file
    }

    private func append(_ text: String, to file: URL) throws {
        let handle = try FileHandle(forWritingTo: file)
        defer { try? handle.close() }
        try handle.seekToEnd()
        try handle.write(contentsOf: Data(text.utf8))
    }

    private func reader(_ tool: CLITool) throws -> SessionLogReader {
        try XCTUnwrap(SessionLogReader(agent: tool, ledger: ledger, home: home))
    }

    private func read(_ reader: SessionLogReader, projects: [String] = []) {
        for file in reader.survey().unread { reader.read(file, projects: projects, advanced: { _ in }, goOn: { true }) }
    }

    private func total(_ tool: CLITool, session: String? = nil) -> UsageSum {
        var matching: [UsageDimension: String] = [.assistant: tool.rawValue]
        if let session { matching[.session] = session }
        return ledger.total(UsageFilter(matching: matching))
    }

    private func calls(_ tool: CLITool) -> [UsageEntry] {
        ledger.calls(UsageFilter(matching: [.assistant: tool.rawValue]), limit: 100).sorted { $0.started < $1.started }
    }

    private func events(_ format: any SessionLogFormat, _ line: String) -> [SessionLogEvent] {
        guard case .events(let events) = format.read(line: Data(line.utf8), dates: LogLine.stamps) else { return [] }
        return events
    }

    private func says(_ format: any SessionLogFormat, _ line: String) -> String {
        switch format.read(line: Data(line.utf8), dates: LogLine.stamps) {
        case .nothing: return "nothing"
        case .unrecognised: return "unrecognised"
        case .events: return "events"
        }
    }

    /// A call line of Claude Code as it would be if its usage were written under other names.
    private static let changedClaudeLine =
        #"{"type":"assistant","timestamp":"2026-09-26T08:00:04.131Z","message":{"id":"m","model":"claude-test-1","usage":{"tokens":5}}}"#

    // MARK: - What a line says

    func testAClaudeCodeLineSaysWhatItsCallUsedAndDid() throws {
        let format = try XCTUnwrap(claude.provider.usage?.localLogs)
        let used = LogLine.Tokens(input: 2, cacheWrite: 27_007, cacheRead: 11_694, output: 322)
        let line = LogLine.claudeCall("1", at: at(4), tokens: used, tools: ["Read", "Edit", "TodoWrite"], folder: "/p/shop/web")
        XCTAssertEqual(events(format, line), [.call(SessionLogCall(
            key: "msg-1:req-1", thread: "", at: at(4), session: "own", folder: "/p/shop/web", model: "claude-test-1", effort: "high",
            tokens: UsageTokens(input: 2 + 27_007 + 11_694, cacheRead: 11_694, cacheWrite: 27_007, output: 322), did: [.read, .changedFiles]))])

        func did(_ tool: String) -> Set<SessionTurnFact> {
            guard case .call(let call)? = events(format, LogLine.claudeCall("2", at: at(5), tokens: used, tools: [tool])).first else { return [] }
            return call.did
        }
        XCTAssertEqual([did("Write"), did("WebSearch"), did("Grep"), did("TodoWrite")], [[.changedFiles], [.searchedWeb], [.read], []])
        XCTAssertEqual(did("Bash"), [.acted], "the log does not say what a command did")
        XCTAssertEqual(did("mcp__some-server__some_tool"), [.acted], "nor what a tool of an MCP server did")

        // A subagent's line is a conversation of its own inside its parent's session.
        guard case .call(let sub)? = events(format, LogLine.claudeCall("3", at: at(6), tokens: used, agent: "agent-7")).first else {
            return XCTFail("a subagent's call was not read")
        }
        XCTAssertEqual([sub.thread, sub.session, "\(sub.subagent)"], ["agent-7", "own", "true"])

        XCTAssertEqual(events(format, LogLine.claudePrompt("prompt-1", at: at(0))), [.turn(id: "prompt-1", thread: "", at: at(0))])
        XCTAssertEqual(events(format, LogLine.claudePrompt("task-1", at: at(1), agent: "agent-7")), [.turn(id: "task-1", thread: "agent-7", at: at(1))])
        XCTAssertEqual(events(format, LogLine.claudePrompt("note-1", at: at(2), meta: true)), [.resumed(thread: "", at: at(2), after: .unknown)])
        // The result of a tool is part of the running turn: the model is asked again from there, and the line says who
        // allowed the tool, so whose the time before it was.
        func pause(_ source: String?) -> [SessionLogEvent] { events(format, LogLine.claudeToolResult(at: at(3), allowedBy: source)) }
        XCTAssertEqual(pause("config"), [.resumed(thread: "", at: at(3), after: .tool)])
        XCTAssertEqual(pause("hook"), [.resumed(thread: "", at: at(3), after: .tool)])
        XCTAssertEqual(pause("user_temporary"), [.resumed(thread: "", at: at(3), after: .person)], "the person was asked first")
        XCTAssertEqual(pause("user_reject"), [.resumed(thread: "", at: at(3), after: .person)])
        XCTAssertEqual(pause(nil), [.resumed(thread: "", at: at(3), after: .unknown)], "an older Claude Code does not say")
        XCTAssertEqual(pause("some-later-source"), [.resumed(thread: "", at: at(3), after: .unknown)])
        XCTAssertEqual(events(format, LogLine.claudeCompaction(at: at(3))), [.resumed(thread: "", at: at(3), after: .unknown)])
        XCTAssertEqual(says(format, LogLine.claudePrompt("summary-1", at: at(1), summary: true)), "nothing",
                       "the summary of a compacted conversation is no prompt, and its line's time is not the compaction's")

        // A message Claude Code wrote itself for a failed request is no model call.
        let failure = #"{"type":"assistant","timestamp":"2026-09-26T08:00:04.131Z","isApiErrorMessage":true,"message":{"id":"m","model":"<synthetic>","usage":{"input_tokens":0,"output_tokens":0}}}"#
        XCTAssertEqual(says(format, failure), "nothing")
        // Usage in a shape the reader does not know is said to be that: it is never counted as a call of no tokens.
        XCTAssertEqual(says(format, Self.changedClaudeLine), "unrecognised")
        XCTAssertEqual(says(format, #"{"type":"assistant","timestamp":"2026-09-26T08:00:04.131Z","content":"moved"}"#), "unrecognised")
    }

    func testACodexLineSaysWhatItsCallUsedAndDid() throws {
        let format = try XCTUnwrap(codex.provider.usage?.localLogs)
        XCTAssertEqual(events(format, LogLine.codexMeta("root", at: at(0), folder: "/p/shop/api")), [.session(id: "root", folder: "/p/shop/api")])
        XCTAssertEqual(events(format, LogLine.codexMeta("child", session: "root", at: at(0), subagentOf: "root")), [.session(id: "root", folder: "/p/shop")],
                       "a subagent's rollout belongs to the session that started it")
        let turn = LogLine.codexTurn("turn-1", at: at(1), model: "gpt-test-2")
        XCTAssertEqual(events(format, turn[0]), [.settings(model: "gpt-test-2", effort: "medium", folder: "/p/shop")])
        XCTAssertEqual(events(format, turn[1]), [.turn(id: "turn-1", thread: "", at: at(1))])

        let used = LogLine.Tokens(input: 17_101, cacheRead: 8_960, output: 5)
        let own = LogLine.codexCall("1", at: at(9), turn: "turn-1", session: "root", tokens: used)
        XCTAssertEqual(events(format, own[0]), [.call(SessionLogCall(
            key: "resp-1", at: at(9), turn: "turn-1", model: "gpt-test-1",
            tokens: UsageTokens(input: 17_101, cacheRead: 8_960, cacheWrite: 0, output: 5)))], "Codex's input holds its cached part")
        guard case .call(let sub)? = events(format, LogLine.codexCall("2", at: at(9), turn: "t", session: "root", thread: "child", tokens: used)[0]).first else {
            return XCTFail("a subagent's record was not read")
        }
        XCTAssertTrue(sub.subagent, "a record that names another thread than its session is a subagent's")
        // The running total is no call: a rollout with totals and no record is one the reader does not know.
        XCTAssertEqual(says(format, own[1]), "unrecognised")
        XCTAssertEqual(says(format, LogLine.codexTotal(at: at(0), tokens: nil)), "nothing")
        let renamed = #"{"type":"token_usage_record","timestamp":"2026-09-26T08:00:04.131Z","payload":{"response_id":"r","usage":{"tokens":5}}}"#
        XCTAssertEqual(says(format, renamed), "unrecognised", "a record in another shape is never a call of no tokens")

        // A finished tool: the model is asked again from that moment, and the turn did what the tool does.
        func did(_ item: [String: Any]) -> SessionTurnFact? {
            let said = events(format, LogLine.codexItem(item, at: at(3)))
            guard said.first == .resumed(thread: "", at: at(3), after: .unknown), said.count == 2,
                  case .did(let fact, thread: "") = said[1] else { return nil }
            return fact
        }
        // A command and a tool of an MCP server say how long they ran.
        XCTAssertEqual(events(format, LogLine.codexItem(["type": "CommandExecution", "duration": ["secs": 12, "nanos": 500_000_000]], at: at(3))),
                       [.resumed(thread: "", at: at(3), after: .ran(seconds: 12.5)), .did(.acted, thread: "")])
        XCTAssertEqual(events(format, LogLine.codexItem(["type": "Extension", "kind": "web.search", "durationMs": 1_500], at: at(3))),
                       [.resumed(thread: "", at: at(3), after: .ran(seconds: 1.5)), .did(.searchedWeb, thread: "")])
        XCTAssertEqual(did(["type": "FileChange", "changes": ["/p/shop/a.swift": ["type": "update"]]]), .changedFiles)
        XCTAssertEqual(did(["type": "Extension", "kind": "web.search"]), .searchedWeb)
        XCTAssertEqual(did(["type": "CommandExecution", "parsed_cmd": [["type": "read"], ["type": "search"]]]), .read,
                       "Codex itself says that a command only reads")
        XCTAssertEqual(did(["type": "CommandExecution", "parsed_cmd": [["type": "read"], ["type": "unknown"]]]), .acted)
        XCTAssertEqual(did(["type": "CommandExecution"]), .acted)
        XCTAssertEqual(did(["type": "McpToolCall", "readOnlyHint": true]), .read)
        XCTAssertEqual(did(["type": "McpToolCall"]), .acted)
        XCTAssertEqual(events(format, LogLine.codexItem(["type": "AgentMessage"], at: at(3))), [], "what the model itself wrote is part of its call")
    }

    // MARK: - Reading the logs into the ledger

    func testEveryCallIsCountedOnceWithItsLargestFiguresFromWhereTheLastReadingStopped() throws {
        // An older Claude Code states a call's final output only on its last line.
        let prompt = LogLine.claudePrompt("prompt-1", at: at(0))
        let session = try write([
            prompt,
            LogLine.claudeCall("1", at: at(4), tokens: .init(input: 100, output: 3), tools: ["Read"]),
            LogLine.claudeCall("1", at: at(6), tokens: .init(input: 100, output: 40)),
            LogLine.claudeToolResult(at: at(7)),
            LogLine.claudeCall("2", at: at(15), tokens: .init(input: 50, cacheRead: 150, output: 10))
        ], to: ".claude/projects/p-shop/own.jsonl")
        // The session's subagent writes a file of its own, with the session's id on its lines.
        let subagent = try write([LogLine.claudePrompt("task-1", at: at(20), agent: "agent-7"),
                                  LogLine.claudeCall("s1", at: at(30), tokens: .init(input: 7), agent: "agent-7")],
                                 to: ".claude/projects/p-shop/own/subagents/agent-agent-7.jsonl")
        // A session continued in a new file begins with the lines of the one it continues: the same call again.
        let continued = try write([prompt, LogLine.claudeCall("1", at: at(4), tokens: .init(input: 100, output: 3), tools: ["Read"]),
                                   LogLine.claudePrompt("prompt-2", at: at(50), session: "continued"),
                                   LogLine.claudeCall("3", at: at(58), session: "continued", tokens: .init(input: 7))],
                                  to: ".claude/projects/p-shop/continued.jsonl")
        // The newest file is read first.
        for (file, age) in [(session, 300.0), (subagent, 200), (continued, 100)] {
            try FileManager.default.setAttributes([.modificationDate: Date().addingTimeInterval(-age)], ofItemAtPath: file.path)
        }
        var claudeReader = try reader(claude)
        XCTAssertEqual(claudeReader.survey().unread.map(\.url.lastPathComponent), ["continued.jsonl", "agent-agent-7.jsonl", "own.jsonl"])
        read(claudeReader)

        let found = calls(claude)
        XCTAssertEqual(found.map(\.key), ["claude:msg-1:req-1", "claude:msg-2:req-2", "claude:msg-s1:req-s1", "claude:msg-3:req-3"])
        XCTAssertEqual(found.map(\.tokens.output), [40, 10, 0, 0], "the largest figure a call's lines state, in whatever file")
        XCTAssertEqual(found.map(\.tokens.input), [100, 200, 7, 7], "input is everything the model read, its cache included")
        XCTAssertEqual(found.map(\.seconds), [6, 8, 10, 8],
                       "the model's own time: from the prompt, the end of a tool or the call before it to the call's last line")
        XCTAssertEqual(found.map(\.turn), ["prompt-1", "prompt-1", "task-1", "prompt-2"])
        XCTAssertEqual(found.map(\.session), ["own", "own", "own", "continued"])
        XCTAssertEqual(found.map(\.detail), ["", "", SessionLogFold.subagent, ""])
        XCTAssertEqual(found.map(\.work), [.analysis, .analysis, .conversation, .conversation], "the first turn read a file")
        XCTAssertEqual(found.map(\.operation), Array(repeating: SessionLogFold.operation, count: 4))
        XCTAssertEqual([total(claude, session: "own").tokens, total(claude, session: "own").requests], [357, 3],
                       "a session's calls and its subagent's, whatever file they are in")

        // Lines appended later: only a complete line is read; the rest when its end is written.
        let fifth = LogLine.claudeCall("5", at: at(70), tokens: .init(input: 3))
        let cut = fifth.index(fifth.startIndex, offsetBy: fifth.count / 2)
        try append(LogLine.claudeCall("4", at: at(60), tokens: .init(input: 1_000)) + "\n" + fifth[..<cut], to: session)
        read(claudeReader)
        XCTAssertEqual([total(claude).tokens, total(claude).requests], [1_364, 5])
        try append(fifth[cut...] + "\n", to: session)
        read(claudeReader)
        XCTAssertEqual([total(claude).tokens, total(claude).requests], [1_367, 6])

        // MarkView starts again: the files are read from where the ledger says they were, and a call's time still begins at
        // the event before it, read before the restart.
        claudeReader = try reader(claude)
        XCTAssertTrue(claudeReader.survey().unread.isEmpty)
        try append(LogLine.claudeCall("6", at: at(100), tokens: .init(input: 5)) + "\n", to: session)
        read(claudeReader)
        XCTAssertEqual([total(claude).tokens, total(claude).requests], [1_372, 7])
        XCTAssertEqual(calls(claude).last?.seconds, 30)
        XCTAssertNil(claudeReader.problem)
    }

    func testACallAfterACompactedConversationIsTimedFromTheCompaction() throws {
        // Claude Code puts an earlier time on the summary than the moment it compacts the conversation and asks the model again.
        try write([LogLine.claudePrompt("prompt-1", at: at(0)),
                   LogLine.claudeCall("1", at: at(4), tokens: .init(input: 100, output: 3)),
                   LogLine.claudeCompaction(at: at(3_000)),
                   LogLine.claudePrompt("summary-1", at: at(300), summary: true),
                   LogLine.claudeCall("2", at: at(3_008), tokens: .init(input: 40, output: 5))],
                  to: ".claude/projects/p-shop/own.jsonl")
        read(try reader(claude))

        let found = calls(claude)
        XCTAssertEqual(found.map(\.seconds), [4, 8], "not the 2,708 seconds since the time on the summary's line")
        XCTAssertEqual(found.map(\.turn), ["prompt-1", "prompt-1"], "a compacted conversation goes on in its running turn")
        XCTAssertEqual(total(claude).seconds, 12)
    }

    func testToolsThatRanWithoutThePersonAreWorkAndThePersonsAnswerIsWaiting() throws {
        try write([LogLine.claudePrompt("prompt-1", at: at(0)),
                   // A build the settings allow runs for five minutes.
                   LogLine.claudeCall("1", at: at(4), tokens: .init(input: 100, output: 3), tools: ["Bash"]),
                   LogLine.claudeToolResult(at: at(304), allowedBy: "config"),
                   LogLine.claudeCall("2", at: at(310), tokens: .init(input: 100, output: 3), tools: ["AskUserQuestion"]),
                   // The person answers the assistant's question an hour later.
                   LogLine.claudeToolResult(at: at(3_910), allowedBy: "user_temporary"),
                   LogLine.claudeCall("3", at: at(3_915), tokens: .init(input: 100, output: 3), tools: ["Bash"]),
                   // An older Claude Code does not say whether this command ran for ten minutes or waited to be allowed.
                   LogLine.claudeToolResult(at: at(4_515)),
                   LogLine.claudeCall("4", at: at(4_520), tokens: .init(input: 100, output: 3))],
                  to: ".claude/projects/p-shop/own.jsonl")
        read(try reader(claude))

        let found = calls(claude)
        XCTAssertEqual(found.map(\.seconds), [4, 306, 5, 5], "the build's five minutes are work of the session")
        XCTAssertEqual(found.map(\.waited), [0, 0, 3_600, 0], "the hour the person took is waiting, not work")
        XCTAssertEqual([total(claude).seconds, total(claude).waited], [320, 3_600])
    }

    func testACodexRolloutIsReadByItsRecordsWithTheTurnsModelAndWhatTheTurnDid() throws {
        let lines = [LogLine.codexMeta("root", at: at(0), folder: "/p/shop/api")]
            + LogLine.codexTurn("turn-1", at: at(1), folder: "/p/shop/api")
            + LogLine.codexCall("1", at: at(9), turn: "turn-1", session: "root", tokens: .init(input: 1_000, cacheRead: 400, output: 20))
            + [LogLine.codexItem(["type": "CommandExecution", "parsed_cmd": [["type": "read"]], "duration": ["secs": 2, "nanos": 0]], at: at(12))]
            + LogLine.codexCall("2", at: at(20), turn: "turn-1", session: "root", tokens: .init(input: 1_500, cacheRead: 1_000, output: 30))
            + LogLine.codexTurn("turn-2", at: at(100), model: "gpt-test-2", folder: "/p/shop/api")
            + LogLine.codexCall("3", at: at(104), turn: "turn-2", session: "root", tokens: .init(input: 200, output: 5), model: "gpt-test-2")
        let rollout = try write(lines, to: ".codex/sessions/2026/12/30/rollout-root.jsonl")
        try write([LogLine.codexMeta("child", session: "root", at: at(30), subagentOf: "root"),
                   LogLine.codexMeta("root", at: at(0))]   // Codex copies its parent's first line into a subagent's rollout
                  + LogLine.codexTurn("turn-s", at: at(31))
                  + LogLine.codexCall("4", at: at(40), turn: "turn-s", session: "root", thread: "child", tokens: .init(input: 300, output: 3)),
                  to: ".codex/archived_sessions/rollout-child.jsonl")
        let codexReader = try reader(codex)
        read(codexReader)

        let found = calls(codex)
        XCTAssertEqual(found.map(\.key), ["codex:resp-1", "codex:resp-2", "codex:resp-4", "codex:resp-3"])
        XCTAssertEqual(found.map(\.session), Array(repeating: "root", count: 4))
        XCTAssertEqual(found.map(\.model), ["gpt-test-1", "gpt-test-1", "gpt-test-1", "gpt-test-2"])
        XCTAssertEqual(found.map(\.turn), ["turn-1", "turn-1", "turn-s", "turn-2"])
        XCTAssertEqual(found.map(\.seconds), [8, 10, 9, 4],
                       "the second call: the 2 seconds its command says it ran, and 8 from the command's end")
        XCTAssertEqual(found.map(\.folder), ["/p/shop/api", "/p/shop/api", "/p/shop", "/p/shop/api"])
        XCTAssertEqual(found.map(\.work), [.analysis, .analysis, .conversation, .conversation],
                       "what a turn did is stated after the call that asked for it: the turn's earlier call follows")
        XCTAssertEqual(found.map(\.detail), ["", "", SessionLogFold.subagent, ""])
        XCTAssertEqual([total(codex).input, total(codex).cacheRead, total(codex).output], [3_000, 1_400, 58])

        // Read again after an appended call: nothing is counted twice.
        try append((LogLine.codexCall("5", at: at(110), turn: "turn-2", session: "root", tokens: .init(input: 10)) + [""]).joined(separator: "\n"),
                   to: rollout)
        read(codexReader)
        XCTAssertEqual([total(codex).input, total(codex).requests], [3_010, 5])
        XCTAssertNil(codexReader.problem)
    }

    func testASessionIsFiledUnderItsProjectOrUnderWhatMarkViewSaidOfIt() throws {
        // Nobody told the ledger about these two: sessions started outside MarkView.
        try write([LogLine.claudeCall("1", at: at(4), session: "plain", tokens: .init(input: 10), folder: "/p/shop/web")],
                  to: ".claude/projects/a/plain.jsonl")
        try write([LogLine.claudeCall("2", at: at(4), session: "elsewhere", tokens: .init(input: 20), folder: "/q/notes")],
                  to: ".claude/projects/b/elsewhere.jsonl")
        read(try reader(claude), projects: ["/p/shop", "/p"])
        let outside = Dictionary(uniqueKeysWithValues: calls(claude).map { ($0.session, [$0.project, $0.source.rawValue]) })
        XCTAssertEqual(outside, ["plain": ["/p/shop", "outside"], "elsewhere": ["/q/notes", "outside"]],
                       "counted for the project the folder lies in; for the folder itself when it lies in none")

        // A tab MarkView opened for a bug, as the ledger was told.
        try ledger.attribute(UsageAttribution(assistant: "codex", session: "tab", since: at(0), project: "/p/docs", source: .terminal,
                                              task: .bug("BUG-001"), work: .fixing))
        try write([LogLine.codexMeta("tab", at: at(0), folder: "/p/docs/site")] + LogLine.codexTurn("turn-1", at: at(1), folder: "/p/docs/site")
                  + LogLine.codexCall("1", at: at(9), turn: "turn-1", session: "tab", tokens: .init(input: 100))
                  + [LogLine.codexItem(["type": "FileChange"], at: at(10))],
                  to: ".codex/sessions/rollout-tab.jsonl")
        read(try reader(codex), projects: ["/p/shop"])
        let told = try XCTUnwrap(calls(codex).first)
        XCTAssertEqual([told.project, told.source.rawValue, told.task?.key, told.folder], ["/p/docs", "terminal", "bug:BUG-001", "/p/docs/site"])
        XCTAssertEqual(told.work, .fixing, "the type of work somebody declared stays, whatever the turn did")
    }

    /// A one-shot call of MarkView that lets Codex start subagents keeps a session while it runs. The run reports what its own
    /// conversation used; what the subagents used is only in their rollouts (measured on Codex 0.180: a run reported 105,219
    /// input tokens, its two subagents had used 88,541 more).
    func testTheSubagentsOfAOneShotCallAreCountedAsPartsOfThatCall() throws {
        let call = UsageSessionCall(key: "call-1", operation: "xray.analyze", detail: "module")
        try ledger.attribute(UsageAttribution(assistant: "codex", session: "kept", since: at(0), project: "/p/shop", source: .call,
                                              task: .feature("checkout"), work: .analysis, call: call))
        try write([LogLine.codexMeta("kept", at: at(0))] + LogLine.codexTurn("turn-1", at: at(1))
                  + LogLine.codexCall("own-1", at: at(9), turn: "turn-1", session: "kept", tokens: .init(input: 40_000, output: 100))
                  + LogLine.codexCall("own-2", at: at(30), turn: "turn-1", session: "kept", tokens: .init(input: 60_000, output: 80)),
                  to: ".codex/sessions/rollout-kept.jsonl")
        for child in ["a", "b"] {
            try write([LogLine.codexMeta("child-\(child)", session: "kept", at: at(10), subagentOf: "kept"), LogLine.codexMeta("kept", at: at(0))]
                      + LogLine.codexTurn("turn-\(child)", at: at(11))
                      + LogLine.codexCall("sub-\(child)", at: at(20), turn: "turn-\(child)", session: "kept", thread: "child-\(child)",
                                          tokens: .init(input: 44_000, cacheRead: 41_000, output: 33))
                      + [LogLine.codexItem(["type": "CommandExecution", "parsed_cmd": [["type": "unknown"]]], at: at(21))],
                      to: ".codex/sessions/rollout-child-\(child).jsonl")
        }
        read(try reader(codex), projects: ["/p/shop"])

        let parts = calls(codex)
        XCTAssertEqual(Set(parts.map(\.key)), ["codex:resp-sub-a", "codex:resp-sub-b"], "the call's own entry holds its own conversation")
        XCTAssertEqual(Set(parts.map { [$0.run, $0.operation, $0.detail, $0.source.rawValue, $0.project, $0.task?.key ?? ""] }),
                       [["call-1", "xray.analyze", "module", "call", "/p/shop", "feature:checkout"]])
        XCTAssertEqual(parts.map(\.seconds), [0, 0], "the call's own entry has the time of the whole run")
        XCTAssertEqual(parts.map(\.work), [.analysis, .analysis], "the call declared its type of work")
        XCTAssertEqual([total(codex).input, total(codex).requests], [88_000, 2])

        // What the feature makes of the call's answer reaches its parts.
        ledger.judge(key: "call-1", .rejected)
        ledger.waitForWrites()
        XCTAssertEqual(total(codex).notAcceptedTokens, 88_066)
    }

    func testLogsTheReaderCannotCountAreAProblemAndNeverZero() throws {
        try write([Self.changedClaudeLine], to: ".claude/projects/p/changed.jsonl")
        let claudeReader = try reader(claude)
        read(claudeReader)
        XCTAssertEqual(claudeReader.problem, "Claude Code log format not recognised")
        XCTAssertEqual(total(claude).entries, 0)

        let codexReader = try reader(codex)
        XCTAssertEqual(codexReader.problem, "No local logs in ~/.codex")
        // A rollout that states totals and no record of a response: an earlier Codex, which this reader does not count.
        try write([LogLine.codexMeta("old", at: at(0)), LogLine.codexTotal(at: at(5), tokens: 900)], to: ".codex/sessions/rollout-old.jsonl")
        read(codexReader)
        XCTAssertEqual(codexReader.problem, "Codex log format not recognised")
        // One rollout that is counted, and the logs are read.
        try write([LogLine.codexMeta("new", at: at(0))] + LogLine.codexTurn("t", at: at(1))
                  + LogLine.codexCall("1", at: at(2), turn: "t", session: "new", tokens: .init(input: 5)), to: ".codex/sessions/rollout-new.jsonl")
        read(codexReader)
        XCTAssertNil(codexReader.problem)

        XCTAssertNil(SessionLogReader(agent: CLITool(rawValue: "antigravity")!, ledger: ledger, home: home), "Antigravity keeps no log that can be read")
    }


    // MARK: - The intake

    /// The person stopped the reading of months of logs. What MarkView is about to save a figure of is read all the same,
    /// ahead of the history.
    @MainActor
    func testWhatSomebodyWaitsForIsReadAheadOfTheHistoryAlsoWhileTheReadingIsStopped() async throws {
        let now = Date()
        let old = try write([LogLine.claudeCall("old", at: now.addingTimeInterval(-40 * 86_400), session: "old", tokens: .init(input: 9_000))],
                            to: ".claude/projects/p/old.jsonl")
        try FileManager.default.setAttributes([.modificationDate: now.addingTimeInterval(-40 * 86_400)], ofItemAtPath: old.path)
        try write([LogLine.claudeCall("new", at: now.addingTimeInterval(-30), session: "new", tokens: .init(input: 100))],
                  to: ".claude/projects/p/new.jsonl")
        let intake = SessionUsageIntake(ledger: ledger, home: home)
        let told = OSAllocatedUnfairLock(initialState: 0)
        let observer = NotificationCenter.default.addObserver(forName: UsageLedger.didChange, object: ledger, queue: nil) { _ in
            told.withLock { $0 += 1 }
        }
        defer { NotificationCenter.default.removeObserver(observer) }
        intake.pause()
        await intake.readNow(since: now.addingTimeInterval(-300))

        XCTAssertEqual(total(claude).tokens, 100, "the file written since then is in the ledger, the history is not")
        let version = told.withLock { $0 }
        XCTAssertGreaterThan(version, 0, "whoever shows a figure of the ledger is told that it changed")
        XCTAssertTrue(intake.paused)
        XCTAssertNil(intake.reading)
        XCTAssertEqual(intake.problems, [codex: "No local logs in ~/.codex"])

        // Nothing new: the ledger is as it was, and says so.
        await intake.readNow(since: now.addingTimeInterval(-300))
        XCTAssertEqual([total(claude).tokens, told.withLock { $0 }], [100, version])

        intake.resume()
        await intake.readNow(since: .distantPast)
        XCTAssertEqual([total(claude).tokens, total(claude).requests], [9_100, 2])
        XCTAssertFalse(intake.paused)
    }

    // MARK: - Who reads the ledger

    @MainActor
    func testACockpitAttemptIsMeasuredFromTheLedgerOnceItsLogsAreRead() async throws {
        let now = Date()
        func ago(_ seconds: TimeInterval) -> Date { now.addingTimeInterval(-seconds) }
        try write([
            LogLine.claudePrompt("prompt-1", at: ago(290)),
            LogLine.claudeCall("before", at: ago(400), tokens: .init(input: 4_000)),     // the session's call before the attempt began
            LogLine.claudeCall("1", at: ago(200), tokens: .init(input: 800, cacheRead: 200, output: 50)),
            LogLine.claudeCall("2", at: ago(100), tokens: .init(input: 150, output: 20), agent: "agent-1")
        ], to: ".claude/projects/p/own.jsonl")
        try write([LogLine.claudeCall("3", at: ago(150), session: "another-window", tokens: .init(input: 500_000))],
                  to: ".claude/projects/q/another-window.jsonl")
        let intake = SessionUsageIntake(ledger: ledger, home: home)

        let used = await CockpitUsage.measured(agent: "Claude Code", sessions: ["own"], from: ago(300), to: ago(10), intake: intake, ledger: ledger)
        XCTAssertEqual(used, {
            var usage = CockpitUsage()
            (usage.requests, usage.tokens, usage.input, usage.output, usage.cached) = (2, 1_220, 950, 70, 200)
            return usage
        }())
        let none = await CockpitUsage.measured(agent: "Claude Code", sessions: [], from: ago(300), to: ago(10), intake: intake, ledger: ledger)
        XCTAssertNil(none, "an attempt whose session was never seen is not measured: nothing is guessed from the time alone")
        let untracked = await CockpitUsage.measured(agent: "Antigravity", sessions: ["own"], from: ago(300), to: ago(10), intake: intake, ledger: ledger)
        XCTAssertNil(untracked)
        // Codex has no logs in this home: what its sessions used is not known, and is not written down as nothing.
        let unreadable = await CockpitUsage.measured(agent: "Codex", sessions: ["own"], from: ago(300), to: ago(10), intake: intake, ledger: ledger)
        XCTAssertNil(unreadable)
    }

    func testTheIndicatorsFiguresAreWhatTheLedgerHoldsOfTheAssistant() throws {
        let now = Date()
        let today = Calendar.current.startOfDay(for: now)
        func entry(_ key: String, _ started: Date, _ tokens: Int, assistant: String = "claude", source: MarkViewCore.UsageSource = .outside) -> UsageEntry {
            UsageEntry(key: key, started: started, seconds: 1, project: "/p/shop", operation: source == .call ? "xray.analyze" : SessionLogFold.operation,
                       work: .coding, assistant: assistant, model: "m", tokens: UsageTokens(input: tokens), source: source,
                       session: source == .call ? "" : "s1")
        }
        try ledger.addNow([
            entry("a", today.addingTimeInterval(60), 1_000),
            entry("b", today.addingTimeInterval(120), 200, source: .call),          // a call MarkView made itself
            entry("c", today.addingTimeInterval(-3_600), 30_000),                   // yesterday, inside the week
            entry("d", today.addingTimeInterval(-20 * 86_400), 500_000),            // before every window
            entry("e", today.addingTimeInterval(90), 70_000, assistant: "codex")    // another assistant
        ])
        let week = DateInterval(start: today.addingTimeInterval(-3 * 86_400), duration: 7 * 86_400)
        let spans = AgentUsageSnapshot.LocalSpans(today: today, limit: week, windows: ["weekly": today.addingTimeInterval(-86_400)])
        let figures = AgentUsageSnapshot.LocalFigures(of: claude, over: spans, in: ledger)
        XCTAssertEqual(figures, AgentUsageSnapshot.LocalFigures(today: 1_200, limit: 31_200, byWindow: ["weekly": 31_200]))

        let limit = FallbackLimit(value: 100_000, anchor: week.start, period: .days(7))
        let nothingOfficial = AgentUsageSnapshot.OfficialReading(windows: nil, hasAnswered: false, fetchedAt: nil, note: nil)
        func snapshot(_ figures: AgentUsageSnapshot.LocalFigures?, error: String? = nil, limit: FallbackLimit? = nil) -> AgentUsageSnapshot? {
            AgentUsageSnapshot.withLogs(nothingOfficial, logs: .init(figures: figures, error: error, updatedAt: now, limit: limit), now: now)
        }
        XCTAssertEqual(snapshot(figures)?.state, .noLimit(today: 1_200))
        XCTAssertEqual(snapshot(figures, limit: limit)?.state.headline?.consumed, 31_200)
        XCTAssertEqual(snapshot(nil, error: "Codex log format not recognised")?.state, .unavailable(reason: "Codex log format not recognised"),
                       "logs that cannot be read are never shown as zero")
        XCTAssertNil(snapshot(nil), "before the ledger was read there is nothing to show yet")
    }
}
