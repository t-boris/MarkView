import Foundation

// What an assistant CLI is doing right now, read from the tail of its own session log
// (Claude Code's ~/.claude/projects/<folder>/*.jsonl, Codex's ~/.codex/sessions/**/rollout-*.jsonl).
// Foundation only and no network, like AgentUsageLogs; the app-hosted tests check
// the parsers. Only tool names, file names and the session's own title are shown: command lines
// and file contents are never read into the text, because they can hold secrets.

/// One item of the agent's own task list (Claude Code's TodoWrite, Codex's update_plan).
struct AgentPlanItem: Equatable {
    enum Status: Equatable { case pending, active, done }
    var title: String
    var status: Status
}

/// The error an assistant's own program ended its newest turn with, in place of an answer: its provider refused the
/// conversation, a limit is spent, the connection was lost. The assistant then waits for the next message.
struct AgentTurnError: Equatable {
    /// The program's own name for the error, when its log gives one (Codex: `cyber_policy`).
    var code: String?
    var message: String
    /// When the turn ended, as the log dates it.
    var date: Date?
}

struct AgentActivity: Equatable {
    enum State: Equatable { case working, idle, failing }
    var state: State
    /// What is happening now, in words: the agent's own last sentence of this turn ("Now building
    /// the app"), else the tool it is using ("Editing BrowserSession.swift"). Never a bare "Thinking".
    var text: String
    /// The concrete tool call behind `text` ("Running xcodebuild"), when it differs.
    var detail: String?
    /// What it was asked to do: the last request typed to it, one line.
    var task: String?
    /// The session's own title, when the log has one.
    var topic: String?
    /// The agent's task list as last written, in order; empty when it keeps none.
    var plan: [AgentPlanItem] = []
    /// Set while the newest thing in the log is a turn the program ended with an error: the agent answers nothing until it is
    /// given a new message, and may answer that one with the same error (BUG-199).
    var turnError: AgentTurnError?

    var planDone: Int { plan.filter { $0.status == .done }.count }
}

enum AgentActivityParser {
    /// A tool call over this old, with nothing after it, is a session that stopped (or was killed).
    static let staleAfter: TimeInterval = 15 * 60

    // MARK: Turn

    private static func finish(_ found: LogState, facts: TurnFacts, now: Date) -> AgentActivity {
        let task = facts.task, topic = facts.topic
        if found.kind == .working, let date = found.date, now.timeIntervalSince(date) > staleAfter {
            return AgentActivity(state: .idle, text: "No activity for \(Int(now.timeIntervalSince(date) / 60)) min", detail: nil, task: task, topic: topic)
        }
        if found.kind == .idle { return AgentActivity(state: .idle, text: found.text, detail: nil, task: task, topic: topic) }
        // A tool is running: its phrase. Between tools: the agent's own words, else what it just did.
        let tool = found.text.isEmpty ? nil : found.text
        var text = facts.narration ?? tool ?? facts.action.map { "After: " + $0 } ?? "Starting on the request"
        if facts.failed { text = "Last step failed · " + text }
        return AgentActivity(state: facts.failed ? .failing : .working, text: text,
                             detail: facts.narration != nil ? (tool ?? facts.action) : nil, task: task, topic: topic)
    }

    // MARK: Claude Code

    static func claude(lines: [Data], now: Date = Date()) -> AgentActivity? {
        var scan = ClaudeScan()
        for line in lines.reversed() {
            guard let object = try? JSONSerialization.jsonObject(with: line) as? [String: Any] else { continue }
            if scan.read(object) { break }
        }
        guard let last = scan.last else { return nil }
        // While a tool runs only a sentence said right before it describes it; between tools the turn's
        // latest sentence still says what the work is.
        let running = !last.text.isEmpty
        // The session's title sits before the prompt; keep looking for it.
        let facts = TurnFacts(narration: running ? scan.narration : scan.latestNarration, action: scan.action,
                              failed: scan.failed == true, task: scan.task, topic: scan.topic ?? claudeTitle(lines))
        var result = finish(last, facts: facts, now: now)
        result.plan = claudePlan(lines)
        return result
    }

    /// The session's title in one log entry, when the entry is one.
    private static func claudeTitle(in object: [String: Any]) -> String? {
        guard object["type"] as? String == "ai-title",
              let title = object["aiTitle"] as? String, !title.isEmpty else { return nil }
        return clip(title, 60)
    }

    private static func claudeTitle(_ lines: [Data]) -> String? {
        for line in lines.reversed() {
            if let object = try? JSONSerialization.jsonObject(with: line) as? [String: Any],
               let title = claudeTitle(in: object) { return title }
        }
        return nil
    }

    /// What a Claude Code log says about the turn under way, collected from its newest entry back to the request.
    private struct ClaudeScan {
        var topic: String?
        var task: String?
        var last: LogState?
        /// The sentence said right before the running tool call.
        var narration: String?
        var latestNarration: String?
        var action: String?
        var failed: Bool?
        private var sawResult = false

        /// Reads one entry, newest first; true when the turn's request was reached.
        mutating func read(_ object: [String: Any]) -> Bool {
            guard let type = object["type"] as? String else { return false }
            if type == "ai-title" {
                if topic == nil { topic = AgentActivityParser.claudeTitle(in: object) }
                return false
            }
            guard type == "assistant" || type == "user", object["isSidechain"] as? Bool != true,
                  let message = object["message"] as? [String: Any] else { return false }
            if last == nil {
                last = AgentActivityParser.classifyClaude(type: type, message: message, date: AgentActivityParser.date(object["timestamp"]))
            }
            let blocks = message["content"] as? [[String: Any]] ?? []
            if type == "user" { return readUser(content: message["content"], blocks: blocks) }
            readReply(blocks)
            return false
        }

        private mutating func readUser(content: Any?, blocks: [[String: Any]]) -> Bool {
            if let result = blocks.first(where: { $0["type"] as? String == "tool_result" }) {
                sawResult = true
                if failed == nil { failed = result["is_error"] as? Bool ?? false }
            }
            guard let prompt = AgentActivityParser.userPrompt(content) else { return false }
            task = prompt
            return true
        }

        private mutating func readReply(_ blocks: [[String: Any]]) {
            if latestNarration == nil, let text = blocks.last(where: { $0["type"] as? String == "text" })?["text"] as? String,
               let sentence = AgentActivityParser.firstSentence(text) {
                latestNarration = sentence
                if !sawResult { narration = sentence }
            }
            if action == nil, let use = blocks.last(where: { $0["type"] as? String == "tool_use" }) {
                action = AgentActivityParser.describe(tool: use["name"] as? String ?? "", input: use["input"] as? [String: Any] ?? [:])
            }
        }
    }

    /// The task list from the last TodoWrite call in the log tail.
    static func claudePlan(_ lines: [Data]) -> [AgentPlanItem] {
        for line in lines.reversed() where String(decoding: line, as: UTF8.self).contains("\"TodoWrite\"") {
            guard let object = try? JSONSerialization.jsonObject(with: line) as? [String: Any],
                  object["type"] as? String == "assistant", object["isSidechain"] as? Bool != true,
                  let blocks = (object["message"] as? [String: Any])?["content"] as? [[String: Any]],
                  let use = blocks.last(where: { $0["name"] as? String == "TodoWrite" }),
                  let todos = (use["input"] as? [String: Any])?["todos"] as? [[String: Any]] else { continue }
            return todos.compactMap { todo in
                guard let content = todo["content"] as? String ?? todo["activeForm"] as? String, !content.isEmpty else { return nil }
                return AgentPlanItem(title: clip(content, 90), status: planStatus(todo["status"] as? String))
            }
        }
        return []
    }

    /// Codex's update_plan: `arguments` is a JSON string `{"plan":[{"step":…,"status":…}]}`.
    static func codexPlan(_ lines: [Data]) -> [AgentPlanItem] {
        for line in lines.reversed() where String(decoding: line, as: UTF8.self).contains("update_plan") {
            guard let object = try? JSONSerialization.jsonObject(with: line) as? [String: Any],
                  let payload = object["payload"] as? [String: Any], payload["name"] as? String == "update_plan",
                  let arguments = payload["arguments"] as? String,
                  let input = try? JSONSerialization.jsonObject(with: Data(arguments.utf8)) as? [String: Any],
                  let steps = input["plan"] as? [[String: Any]] else { continue }
            return steps.compactMap { step in
                guard let title = step["step"] as? String, !title.isEmpty else { return nil }
                return AgentPlanItem(title: clip(title, 90), status: planStatus(step["status"] as? String))
            }
        }
        return []
    }

    static func planStatus(_ text: String?) -> AgentPlanItem.Status {
        switch text {
        case "completed", "done": return .done
        case "in_progress", "active": return .active
        default: return .pending
        }
    }

    /// The text of a request typed to the agent; nil for tool results, interruptions and the
    /// system's own wrappers (`<system-reminder>`, `<command-name>`…).
    private static func userPrompt(_ content: Any?) -> String? {
        let text: String
        if let string = content as? String { text = string }
        else if let blocks = content as? [[String: Any]], !blocks.contains(where: { $0["type"] as? String == "tool_result" }) {
            text = blocks.compactMap { $0["type"] as? String == "text" ? $0["text"] as? String : nil }.joined(separator: " ")
        } else { return nil }
        var trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmed.hasPrefix("<user_input") {
            // Cline wraps the request: <user_input mode="act"><mode_notice>…</mode_notice>request</user_input>
            trimmed = trimmed.replacingOccurrences(of: #"(?s)<mode_notice>.*?</mode_notice>"#, with: "", options: [.regularExpression])
                .replacingOccurrences(of: #"</?user_input[^>]*>"#, with: "", options: .regularExpression)
                .trimmingCharacters(in: .whitespacesAndNewlines)
        }
        guard !trimmed.isEmpty, !trimmed.hasPrefix("<"), !trimmed.hasPrefix("["), !trimmed.hasPrefix("Caveat:") else { return nil }
        return clip(trimmed, 90)
    }

    /// The first sentence of an assistant message, without markdown marks, at most 100 characters.
    static func firstSentence(_ text: String) -> String? {
        let plain = text.replacingOccurrences(of: "`", with: "").replacingOccurrences(of: "**", with: "")
            .replacingOccurrences(of: "\n", with: " ").trimmingCharacters(in: .whitespacesAndNewlines)
        guard !plain.isEmpty, !plain.hasPrefix("#"), !plain.hasPrefix("|"), !plain.hasPrefix("-") else { return nil }
        var sentence = plain
        if let end = plain.range(of: #"[.!?:](\s|$)"#, options: .regularExpression) { sentence = String(plain[..<end.lowerBound]) }
        sentence = sentence.trimmingCharacters(in: .whitespaces)
        return sentence.count < 4 ? nil : clip(sentence, 100)
    }

    fileprivate enum Kind { case working, idle }

    /// What the newest entry of a log says the agent is doing.
    fileprivate typealias LogState = (kind: Kind, text: String, date: Date?)

    /// What else the log told about the turn.
    private struct TurnFacts {
        var narration: String? = nil
        var action: String? = nil
        var failed = false
        var task: String? = nil
        var topic: String? = nil
    }

    /// Entries the CLI writes for its own commands: the caveat, the command name and its output.
    private static func isLocalCommand(_ content: Any?) -> Bool {
        let text: String
        if let string = content as? String { text = string }
        else if let first = (content as? [[String: Any]])?.first, let string = first["text"] as? String { text = string }
        else { return false }
        let head = text.trimmingCharacters(in: .whitespacesAndNewlines)
        return head.hasPrefix("<local-command-") || head.hasPrefix("<command-name>")
    }

    private static func classifyClaude(type: String, message: [String: Any], date: Date?) -> LogState? {
        let content = message["content"]
        if type == "user" { return classifyClaudeRequest(content, date: date) }
        guard let blocks = content as? [[String: Any]], let block = blocks.last else { return nil }
        switch block["type"] as? String {
        case "tool_use":
            return (.working, describe(tool: block["name"] as? String ?? "", input: block["input"] as? [String: Any] ?? [:]), date)
        case "thinking":
            return (.working, "", date)
        case "text":
            return message["stop_reason"] as? String == "end_turn" ? (.idle, "Waiting for you", date) : (.working, "", date)
        default:
            return nil
        }
    }

    private static func classifyClaudeRequest(_ content: Any?, date: Date?) -> LogState? {
        // A slash command the CLI ran itself (/model, /clear) writes user entries that start no work.
        // Skipped, the entry before it still says what the agent is doing: after `/model` the agent
        // is waiting for the user, not working until its next reply.
        if isLocalCommand(content) { return nil }
        let text: String
        if let string = content as? String {
            text = string
        } else {
            guard let blocks = content as? [[String: Any]], let block = blocks.last else { return nil }
            text = block["text"] as? String ?? ""
        }
        return text.hasPrefix("[Request interrupted") ? (.idle, "Interrupted", date) : (.working, "", date)
    }

    // MARK: Codex

    static func codex(lines: [Data], now: Date = Date()) -> AgentActivity? {
        var last: LogState?
        var facts = TurnFacts()
        var turnError: AgentTurnError?
        for line in lines.reversed() {
            guard let object = try? JSONSerialization.jsonObject(with: line) as? [String: Any],
                  let type = object["type"] as? String,
                  let payload = object["payload"] as? [String: Any],
                  let kind = payload["type"] as? String else { continue }
            if last == nil, let found = codexState(type: type, kind: kind) {
                let ended = date(object["timestamp"])
                last = (found.kind, found.text, ended)
                // Only the newest entry counts: a turn begun after an error is the agent at work again.
                if type == "event_msg", kind == "task_complete" { turnError = codexTurnError(payload, date: ended) }
            }
            if type == "event_msg", kind == "user_message" {
                facts.task = codexRequest(payload)
                break
            }
            if facts.narration == nil, type == "response_item", kind == "message" { facts.narration = codexSentence(payload) }
        }
        guard let last else { return nil }
        var result = finish(last, facts: facts, now: now)
        result.plan = codexPlan(lines)
        if let turnError {
            result.turnError = turnError
            result.text = "Stopped by an error: " + clip(firstSentence(turnError.message) ?? turnError.message, 90)
        }
        return result
    }

    /// The error a Codex turn ended with: `task_complete` carries `error: {message, codex_error_info}` when the program gave up the
    /// turn. `codex_error_info` is the program's own code, a string or an object keyed by it.
    private static func codexTurnError(_ payload: [String: Any], date: Date?) -> AgentTurnError? {
        guard let error = payload["error"] as? [String: Any] else { return nil }
        let info = error["codex_error_info"]
        let code = (info as? String) ?? (info as? [String: Any])?.keys.sorted().first
        let message = (error["message"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        guard !message.isEmpty || code != nil else { return nil }
        return AgentTurnError(code: code, message: message.isEmpty ? (code ?? "") : message, date: date)
    }

    private static func codexState(type: String, kind: String) -> (kind: Kind, text: String)? {
        switch (type, kind) {
        case ("event_msg", "task_complete"): return (.idle, "Waiting for you")
        case ("event_msg", "turn_aborted"): return (.idle, "Interrupted")
        case ("response_item", "function_call"), ("response_item", "local_shell_call"): return (.working, "Running a command")
        case ("event_msg", "task_started"), ("event_msg", "user_message"), ("response_item", "reasoning"),
             ("response_item", "function_call_output"), ("response_item", "message"): return (.working, "")
        default: return nil
        }
    }

    private static func codexRequest(_ payload: [String: Any]) -> String? {
        guard let text = (payload["message"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines), !text.isEmpty else { return nil }
        return clip(text, 90)
    }

    /// The first sentence of an assistant's message item.
    private static func codexSentence(_ payload: [String: Any]) -> String? {
        guard payload["role"] as? String == "assistant",
              let parts = payload["content"] as? [[String: Any]],
              let text = parts.compactMap({ $0["text"] as? String }).last else { return nil }
        return firstSentence(text)
    }

    // MARK: Cline

    /// Cline's `<session>.messages.json` (Anthropic-shaped messages), read with the claude rules.
    /// `status` is the session row's: only "running"-like states count as working.
    static func cline(messagesJSON: Data, status: String, now: Date = Date()) -> AgentActivity? {
        guard let root = try? JSONSerialization.jsonObject(with: messagesJSON) as? [String: Any],
              let messages = root["messages"] as? [[String: Any]] else { return nil }
        var lines: [Data] = []
        for message in messages {
            guard let role = message["role"] as? String,
                  let line = try? JSONSerialization.data(withJSONObject: ["type": role, "message": message]) else { continue }
            lines.append(line)
        }
        guard var result = claude(lines: lines, now: now) else { return nil }
        if status != "running" && status != "busy" && status != "active" {
            result.state = .idle
            result.text = status == "idle" ? "Waiting for you" : "Session " + status
            result.detail = nil
        }
        return result
    }

    // MARK: Copilot

    /// Copilot records a turn when it ends: the last request and the start of the answer. Whether
    /// it is working now is known from the terminal (`busy`), not from its store.
    static func copilot(userMessage: String?, response: String?, busy: Bool) -> AgentActivity? {
        guard userMessage != nil || response != nil else { return nil }
        let task = userMessage.map { clip($0, 90) }
        let said = response.flatMap(firstSentence)
        if busy { return AgentActivity(state: .working, text: task.map { "Working after: " + $0 } ?? "Working", detail: nil, task: task, topic: nil) }
        return AgentActivity(state: .idle, text: "Waiting for you", detail: said, task: task, topic: nil)
    }

    // MARK: Antigravity

    /// Antigravity keeps one summary row per conversation: its title, the first request and whether
    /// a run is active. Like Copilot, it does not say what it is doing; the terminal's output
    /// (`busy`) tells whether it works now.
    static func antigravity(title: String?, preview: String?, status: String, busy: Bool) -> AgentActivity? {
        guard title != nil || preview != nil else { return nil }
        let topic = title.map { clip($0, 60) }
        let task = preview.map { clip($0, 90) }
        if busy || status.hasSuffix("_RUNNING") {
            return AgentActivity(state: .working, text: task.map { "Working on: " + $0 } ?? "Working", detail: nil, task: task, topic: topic)
        }
        return AgentActivity(state: .idle, text: "Waiting for you", detail: nil, task: task, topic: topic)
    }
}
