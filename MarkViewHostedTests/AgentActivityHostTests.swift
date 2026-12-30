import Foundation
import MarkViewCore
import XCTest
@testable import MarkView

private func check(_ ok: Bool, _ name: String, line: UInt = #line) {
    XCTAssertTrue(ok, name, line: line)
}

private let now = ISO8601DateFormatter().date(from: "2026-10-12T22:20:30Z")!
private let t = "2026-10-12T22:20:14.724Z"

private func data(_ json: String) -> Data { json.data(using: .utf8)! }

private func claude(_ lines: [String]) -> AgentActivity? { AgentActivityParser.claude(lines: lines.map(data), now: now) }

private func codex(_ lines: [String]) -> AgentActivity? { AgentActivityParser.codex(lines: lines.map(data), now: now) }

private func userLine(_ text: String) -> String { #"{"type":"user","timestamp":"\#(t)","message":{"content":"\#(text)"}}"# }
private func saidLine(_ text: String) -> String { #"{"type":"assistant","timestamp":"\#(t)","message":{"content":[{"type":"text","text":"\#(text)"}]}}"# }

// Claude Code log lines the checks share.
private let edit = #"{"type":"assistant","timestamp":"\#(t)","message":{"content":[{"type":"tool_use","name":"Edit","input":{"file_path":"/p/MarkView/Models/Browser/BrowserSession.swift","old_string":"SECRET"}}]}}"#
private let bash = #"{"type":"assistant","timestamp":"\#(t)","message":{"content":[{"type":"tool_use","name":"Bash","input":{"command":"API_KEY=abc123 /usr/bin/xcodebuild -scheme X"}}]}}"#
private let done = #"{"type":"assistant","timestamp":"\#(t)","message":{"stop_reason":"end_turn","content":[{"type":"text","text":"Done"}]}}"#
private let result = #"{"type":"user","timestamp":"\#(t)","message":{"content":[{"type":"tool_result","content":"ok"}]}}"#
private let call = #"{"type":"response_item","timestamp":"\#(t)","payload":{"type":"function_call","name":"shell","arguments":"{}"}}"#

extension EditorHostTests {
    func testAgentActivityParsing() throws {
        assertClaudeToolActivity()
        assertClaudeIdleStates()
        assertModelCommandKeepsTheAgentIdle()
        assertIgnoredAndStaleClaudeLines()
        assertCodexActivity()
        assertTaskNarrationAndFailure()
        assertTaskLists()
        assertClineActivity()
        assertCopilotAndAntigravityActivity()
        try assertProcessTreeAndWrappedClineRequest()
    }

    private func assertClaudeToolActivity() {
        let title = #"{"type":"ai-title","aiTitle":"Sign-in popups in the browser"}"#
        var a = claude([title, edit, #"{"type":"attachment"}"#, #"{"type":"mode"}"#])
        check(a?.state == .working && a?.text == "Editing BrowserSession.swift", "edit tool -> Editing <file>")
        check(a?.topic == "Sign-in popups in the browser", "session title is the topic")
        check(!(a?.text.contains("SECRET") ?? true), "file contents never appear")

        a = claude([bash])
        check(a?.text == "Running xcodebuild", "shell command shows the program only")
        check(!(a?.text.contains("abc123") ?? true), "no secret from the command line")
        let bashDescribed = #"{"type":"assistant","timestamp":"\#(t)","message":{"content":[{"type":"tool_use","name":"Bash","input":{"command":"x","description":"Build the app"}}]}}"#
        check(claude([bashDescribed])?.text == "Build the app", "shell description is used when present")
        check(AgentActivityParser.program(of: "cd /tmp && FOO=1 swift test") == "swift test", "cd prefix and VAR= skipped, subcommand kept")
        check(AgentActivityParser.program(of: "gh pr merge 5 --merge") == "gh pr merge" && AgentActivityParser.program(of: "git push origin main") == "git push", "gh and git subcommands")
        check(AgentActivityParser.program(of: "git commit -m \"secret-token\"") == "git commit", "arguments are never shown")
        check(AgentActivityParser.program(of: "cd /tmp && d=/x && mkdir -p y") == "mkdir", "assignment segments skipped")
    }

    private func assertClaudeIdleStates() {
        let a = claude([edit, done])
        check(a?.state == .idle && a?.text == "Waiting for you", "final text reply -> idle")

        check(claude([edit, result])?.text == "After: Editing BrowserSession.swift" && claude([edit, result])?.state == .working,
              "after a tool result: what it just did, never a bare Thinking")
        check(claude([userLine("Do it"), saidLine("Fixing the parser."), edit, result])?.text == "Fixing the parser", "between tools the turn's latest sentence says what the work is")

        let thinking = #"{"type":"assistant","timestamp":"\#(t)","message":{"content":[{"type":"thinking","thinking":"..."}]}}"#
        check(claude([thinking])?.text == "Starting on the request", "thinking with nothing known yet")
        check(claude([thinking])?.text.contains("Thinking") == false, "no bare Thinking")

        let interrupted = #"{"type":"user","timestamp":"\#(t)","message":{"content":[{"type":"text","text":"[Request interrupted by user]"}]}}"#
        check(claude([edit, interrupted])?.state == .idle, "interrupted -> idle")
    }

    // /model (BUG-048): the CLI's own command writes user entries after the reply; the agent still waits for the user.
    private func assertModelCommandKeepsTheAgentIdle() {
        let caveat = #"{"type":"user","isMeta":true,"timestamp":"\#(t)","message":{"content":"<local-command-caveat>The command below was run directly in Claude Code.</local-command-caveat>"}}"#
        let commandName = #"{"type":"user","timestamp":"\#(t)","message":{"content":"<command-name>/model</command-name>\n<command-message>model</command-message>"}}"#
        let commandOutput = #"{"type":"user","timestamp":"\#(t)","message":{"content":"<local-command-stdout>Set model to `Sonnet 5.5`</local-command-stdout>"}}"#
        check(claude([done, caveat, commandName, commandOutput])?.state == .idle, "after /model the agent is still idle")
        check(claude([done, caveat, commandName, commandOutput])?.text == "Waiting for you", "after /model it still waits for the user")
        check(claude([edit, commandOutput])?.state == .working, "a command output does not end work that was under way")
        check(claude([commandName, commandOutput]) == nil, "only command entries: nothing to report")
        check(claude([done, userLine("Next task")])?.state == .working, "a real prompt after a reply starts work")
    }

    private func assertIgnoredAndStaleClaudeLines() {
        let side = #"{"type":"assistant","isSidechain":true,"timestamp":"\#(t)","message":{"content":[{"type":"tool_use","name":"Read","input":{"file_path":"/x/y.swift"}}]}}"#
        check(claude([edit, side])?.text == "Editing BrowserSession.swift", "subagent lines are ignored")

        let late = ISO8601DateFormatter().date(from: "2026-10-12T22:50:00Z")!
        check(AgentActivityParser.claude(lines: [data(edit)], now: late)?.state == .idle, "old tool call -> idle (stale)")
        check(claude([]) == nil && claude([#"{"type":"mode"}"#]) == nil, "no usable lines -> nil")
        check(claude(["not json", edit])?.text == "Editing BrowserSession.swift", "garbage lines skipped")
    }

    private func assertCodexActivity() {
        let complete = #"{"type":"event_msg","timestamp":"\#(t)","payload":{"type":"task_complete"}}"#
        check(codex([call])?.text == "Running a command", "codex function call")
        let cu = #"{"type":"event_msg","timestamp":"\#(t)","payload":{"type":"user_message","message":"Add the report"}}"#
        let cm = #"{"type":"response_item","timestamp":"\#(t)","payload":{"type":"message","role":"assistant","content":[{"type":"output_text","text":"Writing the report module."}]}}"#
        check(codex([cu, cm, call])?.task == "Add the report" && codex([cu, cm])?.text == "Writing the report module", "codex task and narration")
        check(codex([call, complete])?.state == .idle, "codex task_complete -> idle")
        check(codex([#"{"type":"event_msg","payload":{"type":"token_count"}}"#, call])?.state == .working, "codex ignores token_count")
        assertCodexTurnError(after: [cu, cm, call], complete: complete)

        check(AgentActivityLog.claudeFolderName(for: URL(fileURLWithPath: "/Users/boris/github.com/MarkView")) == "-Users-boris-github-com-MarkView",
              "claude folder name matches the CLI's")
    }

    /// BUG-199: Codex ends a turn its provider refused with `task_complete` and an `error` object, then waits. The log is the
    /// fact; the lines have the shape of a real session (Codex CLI 0.180.0).
    private func assertCodexTurnError(after turn: [String], complete: String) {
        let refused = #"{"type":"event_msg","timestamp":"\#(t)","payload":{"type":"task_complete","turn_id":"t1","last_agent_message":null,"error":{"message":"This content was flagged for possible cybersecurity risk. If this seems wrong, try rephrasing your request.","codex_error_info":"cyber_policy"}}}"#
        let tokens = #"{"type":"event_msg","timestamp":"\#(t)","payload":{"type":"token_count","info":{}}}"#
        let a = codex(turn + [tokens, refused])
        check(a?.turnError == AgentTurnError(code: "cyber_policy", message: "This content was flagged for possible cybersecurity risk. If this seems wrong, try rephrasing your request.",
                                             date: AgentActivityParser.date(t)),
              "a turn that ended with an error is read with the program's code, its message and its time")
        check(a?.state == .idle && a?.text == "Stopped by an error: This content was flagged for possible cybersecurity risk", "it is shown as stopped by the error, not as waiting")
        check(codex(turn + [complete])?.turnError == nil && codex(turn + [complete])?.text == "Waiting for you", "a turn that ended with an answer has no error")

        // The next message starts a new turn: while it runs the agent is at work, and the same refusal ends it the same way.
        let started = #"{"type":"event_msg","timestamp":"\#(t)","payload":{"type":"task_started","turn_id":"t2"}}"#
        let again = #"{"type":"response_item","timestamp":"\#(t)","payload":{"type":"message","role":"user","content":[{"type":"input_text","text":"proceed"}]}}"#
        check(codex(turn + [refused, started, again])?.turnError == nil && codex(turn + [refused, started, again])?.state == .working, "a turn begun after the error is the agent at work")
        check(codex(turn + [refused, started, again, tokens, refused])?.turnError?.code == "cyber_policy", "the same error ends the next turn too")

        // The code can be an object keyed by its name; an error without words is named by its code; an empty one is none.
        let keyed = #"{"type":"event_msg","timestamp":"\#(t)","payload":{"type":"task_complete","error":{"message":"","codex_error_info":{"http_connection_failed":{"http_status_code":502}}}}}"#
        check(codex([keyed])?.turnError == AgentTurnError(code: "http_connection_failed", message: "http_connection_failed", date: AgentActivityParser.date(t)),
              "a code given as an object is read by its key")
        check(codex([#"{"type":"event_msg","timestamp":"\#(t)","payload":{"type":"task_complete","error":{}}}"#])?.turnError == nil, "an empty error object is no error")
        check(codex([#"{"type":"event_msg","timestamp":"\#(t)","payload":{"type":"task_complete","error":null}}"#])?.turnError == nil, "a null error is no error")
    }

    // Task, narration and failure
    private func assertTaskNarrationAndFailure() {
        let reminder = #"{"type":"user","message":{"content":[{"type":"text","text":"<system-reminder>x</system-reminder>"}]}}"#
        var a = claude([userLine("Fix the sign-in popup in the browser"), saidLine("Now I am building the app to check it. More text."), bash])
        check(a?.task == "Fix the sign-in popup in the browser", "task is the last request")
        check(a?.text == "Now I am building the app to check it" && a?.detail == "Running xcodebuild", "the agent's own sentence leads, the tool is the detail")
        a = claude([userLine("old request"), saidLine("Old narration."), edit, result, userLine("New request"), reminder])
        check(a?.task == "New request" && a?.text == "Starting on the request", "a new request resets the narration and the system wrapper is not the task")
        a = claude([userLine("Do it"), saidLine("Reading the code first."), edit, result, bash])
        check(a?.text == "Running xcodebuild", "narration from before an earlier tool result is stale")
        let failedResult = #"{"type":"user","timestamp":"\#(t)","message":{"content":[{"type":"tool_result","is_error":true,"content":"boom"}]}}"#
        a = claude([userLine("Do it"), bash, failedResult])
        check(a?.state == .failing && a?.text.hasPrefix("Last step failed") == true, "an error result is failing")
        a = claude([userLine("Do it"), bash, failedResult, done])
        check(a?.state == .idle, "a finished turn is idle even after an error")
        check(AgentActivityParser.firstSentence("## Heading") == nil && AgentActivityParser.firstSentence("Done: all good") == "Done", "sentence rules")
    }

    // Task lists
    private func assertTaskLists() {
        let todo = #"{"type":"assistant","timestamp":"\#(t)","message":{"content":[{"type":"tool_use","name":"TodoWrite","input":{"todos":[{"content":"Parse the log","status":"completed","activeForm":"Parsing the log"},{"content":"Add the banner","status":"in_progress","activeForm":"Adding the banner"},{"content":"Release","status":"pending","activeForm":"Releasing"}]}}]}}"#
        let a = claude([userLine("Do it"), todo, edit])
        check(a?.plan.map(\.status) == [.done, .active, .pending] && a?.plan.first?.title == "Parse the log" && a?.planDone == 1, "TodoWrite list with statuses")
        check(claude([userLine("Do it"), edit])?.plan.isEmpty == true, "no list, empty plan")
        let todo2 = todo.replacingOccurrences(of: "\"pending\"", with: "\"completed\"")
        check(claude([todo, edit, todo2, edit])?.planDone == 2, "the last TodoWrite wins")
        check(claude([userLine("a"), todo, done, userLine("b"), edit])?.plan.count == 3, "the list survives a new request")
        let plan = #"{"type":"response_item","timestamp":"\#(t)","payload":{"type":"function_call","name":"update_plan","arguments":"{\"plan\":[{\"step\":\"Write tests\",\"status\":\"completed\"},{\"step\":\"Ship\",\"status\":\"in_progress\"}]}"}}"#
        check(codex([plan, call])?.plan.map(\.title) == ["Write tests", "Ship"] && codex([plan, call])?.planDone == 1, "codex update_plan")

        check(AgentActivityLog.claudeFolderName(for: URL(fileURLWithPath: "/private/tmp/x.y")) == "-private-tmp-x-y", "a /private path keeps its prefix")
    }

    // Cline and Copilot
    private func assertClineActivity() {
        let clineMessages = #"{"messages":[{"role":"user","content":[{"type":"text","text":"Remove old branches"}]},{"role":"assistant","content":[{"type":"text","text":"Checking the branches first."},{"type":"tool_use","name":"run_commands","input":{"commands":["cd /p && git branch -vv"]}}]}]}"#
        var c = AgentActivityParser.cline(messagesJSON: Data(clineMessages.utf8), status: "running", now: now)
        check(c?.state == .working && c?.text == "Checking the branches first" && c?.detail == "Running git branch", "cline running: sentence and tool")
        check(c?.task == "Remove old branches", "cline task")
        c = AgentActivityParser.cline(messagesJSON: Data(clineMessages.utf8), status: "idle", now: now)
        check(c?.state == .idle && c?.text == "Waiting for you" && c?.task == "Remove old branches", "cline idle keeps the task")
        check(AgentActivityParser.cline(messagesJSON: Data("garbage".utf8), status: "idle") == nil, "cline garbage")
        check(AgentActivityParser.describe(tool: "read_files", input: ["files": [["path": "/a/b/c.txt"]]]) == "Reading c.txt", "cline read_files")
    }

    private func assertCopilotAndAntigravityActivity() {
        let cp = AgentActivityParser.copilot(userMessage: "Open the page", response: "Opened the page. More.", busy: false)
        check(cp?.state == .idle && cp?.task == "Open the page" && cp?.detail == "Opened the page", "copilot idle")
        check(AgentActivityParser.copilot(userMessage: "Open the page", response: nil, busy: true)?.state == .working, "copilot working while its terminal prints")
        check(AgentActivityParser.copilot(userMessage: nil, response: nil, busy: true) == nil, "copilot without data")
        let ag = AgentActivityParser.antigravity(title: "List tabs", preview: "List MarkView Browser Tabs", status: "CASCADE_RUN_STATUS_IDLE", busy: false)
        check(ag?.state == .idle && ag?.topic == "List tabs" && ag?.task == "List MarkView Browser Tabs", "antigravity idle")
        check(AgentActivityParser.antigravity(title: "T", preview: "P", status: "CASCADE_RUN_STATUS_RUNNING", busy: false)?.state == .working, "antigravity running by status")
        check(AgentActivityParser.antigravity(title: "T", preview: "P", status: "CASCADE_RUN_STATUS_IDLE", busy: true)?.state == .working, "antigravity working while its terminal prints")
        check(AgentActivityParser.antigravity(title: nil, preview: nil, status: "", busy: true) == nil, "antigravity without data")
    }

    private func assertProcessTreeAndWrappedClineRequest() throws {
        let child = Process()
        child.executableURL = URL(fileURLWithPath: "/bin/sleep")
        child.arguments = ["10"]
        try child.run()
        defer { if child.isRunning { child.terminate() }; child.waitUntilExit() }
        check(ProcessTree.isDescendant(child.processIdentifier, of: getpid()) && ProcessTree.isDescendant(getpid(), of: getpid()) && !ProcessTree.isDescendant(getpid(), of: 999_999), "process tree")

        let wrapped = #"{"messages":[{"role":"user","content":[{"type":"text","text":"<user_input mode=\"act\"><mode_notice>The user switched.\nSecond line.</mode_notice>\nReview old branches</user_input>"}]}]}"#
        check(AgentActivityParser.cline(messagesJSON: Data(wrapped.utf8), status: "idle")?.task == "Review old branches", "cline request wrapper and notice are removed")
    }

    /// The AI panel's Codex activity follows the terminal's own session in a folder, not a one-shot run (or one of its subagents)
    /// that reads the same folder at the same time and wrote its rollout later.
    func testCodexActivityFollowsTheTerminalSessionNotAOneShotRun() throws {
        let fm = FileManager.default
        let home = fm.temporaryDirectory.appendingPathComponent("codex-activity-\(UUID().uuidString)", isDirectory: true)
        defer { try? fm.removeItem(at: home) }
        let folder = home.appendingPathComponent("project", isDirectory: true)
        try fm.createDirectory(at: folder, withIntermediateDirectories: true)
        let now = Date()
        let day = Calendar.current.dateComponents([.year, .month, .day], from: now)
        let logs = home.appendingPathComponent(String(format: ".codex/sessions/%04d/%02d/%02d", day.year ?? 0, day.month ?? 0,
                                                      day.day ?? 0), isDirectory: true)
        try fm.createDirectory(at: logs, withIntermediateDirectories: true)
        func rollout(_ name: String, originator: String, source: Any, age: TimeInterval) throws {
            let meta: [String: Any] = ["type": "session_meta",
                                       "payload": ["cwd": folder.path, "originator": originator, "source": source]]
            let file = logs.appendingPathComponent(name)
            try (try JSONSerialization.data(withJSONObject: meta) + Data("\n".utf8)).write(to: file)
            try fm.setAttributes([.modificationDate: now.addingTimeInterval(-age)], ofItemAtPath: file.path)
        }
        try rollout("rollout-terminal.jsonl", originator: "codex-tui", source: "cli", age: 60)
        try rollout("rollout-one-shot.jsonl", originator: "codex_exec", source: "exec", age: 5)
        try rollout("rollout-subagent.jsonl", originator: "codex_exec",
                    source: ["subagent": ["thread_spawn": ["parent_thread_id": "one-shot", "depth": 1]]], age: 1)
        XCTAssertEqual(AgentActivityLog.newestCodexLog(for: folder, home: home, now: now)?.lastPathComponent, "rollout-terminal.jsonl")
    }
}
