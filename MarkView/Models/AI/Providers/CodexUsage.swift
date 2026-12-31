import Foundation
#if canImport(MarkViewCore)
import MarkViewCore
#endif

// MARK: - Usage

/// Codex's quota and usage: the ChatGPT usage endpoint with the CLI's own stored sign-in, and the CLI's local logs
/// (`~/.codex/sessions/**/*.jsonl`) as the fallback.
struct CodexUsage: AssistantUsageSupport {
    let shortName = "Codex"
    let dataDirectoryName = ".codex"
    var localLogs: (any SessionLogFormat)? { Log() }

    func fetchOfficial(using transport: any UsageTransport) async -> UsageFetchResult {
        let file = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent(".codex/auth.json")
        guard let data = try? Data(contentsOf: file),
              let root = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let tokens = root["tokens"] as? [String: Any],
              let token = tokens["access_token"] as? String, !token.isEmpty else { return .signedOut }
        guard let url = URL(string: "https://chatgpt.com/backend-api/wham/usage") else {
            return .failed(reason: "the usage address is not valid", retryAfter: nil)
        }
        var request = URLRequest(url: url)
        if let account = tokens["account_id"] as? String { request.setValue(account, forHTTPHeaderField: "ChatGPT-Account-Id") }
        return await UsageHTTP.fetch(request, token: token, transport: transport) { Self.parse($0, now: Date()) }
    }

    /// `GET https://chatgpt.com/backend-api/wham/usage`: `rate_limit.primary_window` and
    /// `secondary_window`.
    static func parse(_ data: Data, now: Date) -> [QuotaWindow]? {
        guard let root = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let rateLimit = root["rate_limit"] as? [String: Any] else { return nil }
        let windows: [QuotaWindow] = ["primary_window", "secondary_window"].compactMap { key in
            guard let window = rateLimit[key] as? [String: Any],
                  let percent = OfficialUsageParser.number(window["used_percent"]) else { return nil }
            let seconds = OfficialUsageParser.number(window["limit_window_seconds"])
            var resetsAt = OfficialUsageParser.number(window["reset_at"]).map { Date(timeIntervalSince1970: $0) }
            if resetsAt == nil, let after = OfficialUsageParser.number(window["reset_after_seconds"]) {
                resetsAt = now.addingTimeInterval(after)
            }
            let (label, title) = OfficialUsageParser.windowNames(seconds: seconds)
            return QuotaWindow(id: key, label: label, title: title, percentUsed: percent,
                               resetsAt: resetsAt, duration: seconds, source: .official)
        }
        return windows.isEmpty ? nil : windows
    }

    /// Codex's `~/.codex/sessions/**/*.jsonl` and `archived_sessions`: one rollout file a session, and one for each subagent.
    struct Log: SessionLogFormat {
        func roots(in dataDirectory: URL) -> [URL] {
            [dataDirectory.appendingPathComponent("sessions"), dataDirectory.appendingPathComponent("archived_sessions")]
        }

        /// Codex keeps the rollout of the session it holds open, and the rollout's first line names the session.
        func session(of pid: pid_t, in dataDirectory: URL) -> String? {
            AgentActivityLog.codexLog(process: pid, sessions: dataDirectory.appendingPathComponent("sessions"))
                .flatMap(AgentActivityLog.codexSession)
        }
        let markers = ["session_meta", "turn_context", "token_usage_record", "task_started", "item_completed", "token_count"].map {
            Data(#""\#($0)""#.utf8)
        }

        func read(line: Data, dates: ISO8601DateFormatter) -> SessionLogReading {
            guard let object = try? JSONSerialization.jsonObject(with: line) as? [String: Any],
                  let payload = object["payload"] as? [String: Any] else { return .nothing }
            switch object["type"] as? String {
            case "session_meta":
                return .events([.session(id: CodexProvider.rolloutSession(object), folder: SessionLogLine.folder(payload["cwd"]))])
            case "turn_context":
                return .events([.settings(model: payload["model"] as? String, effort: payload["effort"] as? String,
                                          folder: SessionLogLine.folder(payload["cwd"]))])
            case "token_usage_record":
                return Self.call(payload, at: SessionLogLine.date(object["timestamp"], dates))
            case "event_msg":
                return Self.event(payload, at: SessionLogLine.date(object["timestamp"], dates))
            default:
                return .nothing
            }
        }

        /// The record of one model response: its id, its turn, its model and what it used. A rollout is one conversation, the
        /// session's own or a subagent's; a subagent's record names a thread that is not the session.
        private static func call(_ payload: [String: Any], at: Date?) -> SessionLogReading {
            // A record without the counts this reader knows is one it cannot count: it is never a call of no tokens.
            guard let at, let id = payload["response_id"] as? String, !id.isEmpty, let usage = payload["usage"] as? [String: Any],
                  SessionLogLine.statesTokens(usage) else { return .unrecognised }
            let (thread, session) = (payload["thread_id"] as? String, payload["session_id"] as? String)
            return .events([.call(SessionLogCall(key: id, at: at, turn: payload["turn_id"] as? String, model: payload["model"] as? String,
                                                 tokens: CodexProvider.tokens(usage),
                                                 subagent: thread != nil && session != nil && thread != session))])
        }

        private static func event(_ payload: [String: Any], at: Date?) -> SessionLogReading {
            switch payload["type"] as? String {
            case "task_started":
                guard let at, let turn = payload["turn_id"] as? String else { return .nothing }
                return .events([.turn(id: turn, thread: "", at: at)])
            case "item_completed":
                // An item with an effect is a tool that ended: the model is asked again from there. A command and a tool of an
                // MCP server say how long they ran (the time the person took to allow one is no part of that).
                guard let item = payload["item"] as? [String: Any], let fact = fact(of: item) else { return .nothing }
                let pause = Self.ran(item).map { SessionPause.ran(seconds: $0) } ?? .unknown
                return .events((at.map { [.resumed(thread: "", at: $0, after: pause)] } ?? []) + [.did(fact, thread: "")])
            case "token_count":
                // The running total of the session: the calls are read from the records. A rollout with totals and no record
                // is of a Codex whose log the reader does not know.
                return payload["info"] is [String: Any] ? .unrecognised : .nothing
            default:
                return .nothing
            }
        }

        /// What a finished item of a turn did. Codex itself says what a shell command is (`parsed_cmd`) and whether an MCP tool
        /// only reads (`readOnlyHint`); an item of a kind this does not know has an effect the log does not state.
        /// How long a finished item says it ran, in seconds: `duration` of a command or of a tool of an MCP server (seconds and
        /// nanoseconds), `durationMs` of an extension. Nil for an item that does not say.
        private static func ran(_ item: [String: Any]) -> Double? {
            if let duration = item["duration"] as? [String: Any], let seconds = duration["secs"] as? Double {
                return seconds + (duration["nanos"] as? Double ?? 0) / 1_000_000_000
            }
            return (item["durationMs"] as? Double).map { $0 / 1_000 }
        }

        private static func fact(of item: [String: Any]) -> SessionTurnFact? {
            switch item["type"] as? String {
            case "FileChange":
                return .changedFiles
            case "Extension":
                return item["kind"] as? String == "web.search" ? .searchedWeb : .acted
            case "CommandExecution":
                let kinds = (item["parsed_cmd"] as? [[String: Any]] ?? []).map { $0["type"] as? String ?? "" }
                return !kinds.isEmpty && kinds.allSatisfy(readingCommands.contains) ? .read : .acted
            case "McpToolCall":
                return item["readOnlyHint"] as? Bool == true ? .read : .acted
            case "ImageView":
                return .read
            case "Reasoning", "AgentMessage", "UserMessage", "FunctionCallOutput", "ContextCompaction", "SubAgentActivity",
                 "CollabAgentToolCall":
                return nil
            default:
                return .acted
            }
        }

        private static let readingCommands: Set<String> = ["read", "search", "list_files"]
    }
}
