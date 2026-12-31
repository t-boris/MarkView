import Foundation
#if canImport(MarkViewCore)
import MarkViewCore
#endif

// MARK: - Usage

/// Claude Code's quota and usage: the official OAuth usage endpoint with the CLI's own stored sign-in, and the CLI's
/// local logs (`~/.claude/projects/**/*.jsonl`) as the fallback.
struct ClaudeUsage: AssistantUsageSupport {
    let shortName = "Claude"
    let dataDirectoryName = ".claude"
    var localLogs: (any SessionLogFormat)? { Log() }

    func fetchOfficial(using transport: any UsageTransport) async -> UsageFetchResult {
        let credential: String
        switch await readCredential(transport) {
        case .found(let token): credential = token
        case .missing: return .signedOut
        case .denied: return .keychainDenied
        }
        guard let url = URL(string: "https://api.anthropic.com/api/oauth/usage") else {
            return .failed(reason: "the usage address is not valid", retryAfter: nil)
        }
        var request = URLRequest(url: url)
        request.setValue("oauth-2025-04-20", forHTTPHeaderField: "anthropic-beta")
        return await UsageHTTP.fetch(request, token: credential, transport: transport, parse: Self.parse)
    }

    private enum Credential {
        case found(String)
        case missing
        case denied
    }

    private func readCredential(_ transport: any UsageTransport) async -> Credential {
        // A credentials file (older installs), otherwise the Keychain item Claude Code writes
        // with /usr/bin/security; reading it with the same tool needs no access prompt.
        let file = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent(".claude/.credentials.json")
        if let data = try? Data(contentsOf: file) { return Self.credential(data) }
        let result = await transport.run("/usr/bin/security",
                                         ["find-generic-password", "-s", "Claude Code-credentials", "-w"], timeout: 15)
        switch result.exitCode {
        case 0: return Self.credential(Data(result.stdout.utf8))
        case 44: return .missing  // errSecItemNotFound
        default: return .denied
        }
    }

    /// `claudeAiOauth.accessToken`; an expired token is not sent (the refresh token is never used).
    private static func credential(_ data: Data) -> Credential {
        guard let root = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let oauth = root["claudeAiOauth"] as? [String: Any],
              let token = oauth["accessToken"] as? String, !token.isEmpty else { return .missing }
        if let expires = (oauth["expiresAt"] as? NSNumber)?.doubleValue,
           Date(timeIntervalSince1970: expires / 1000) <= Date() {
            return .missing
        }
        return .found(token)
    }

    /// `GET https://api.anthropic.com/api/oauth/usage`. Newer responses list `limits`
    /// (session / weekly_all / weekly_scoped); older ones only `five_hour`, `seven_day`, ….
    static func parse(_ data: Data) -> [QuotaWindow]? {
        guard let root = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else { return nil }
        if let limits = root["limits"] as? [[String: Any]], !limits.isEmpty {
            let windows = limits.enumerated().compactMap { index, limit in claudeLimit(limit, index: index) }
            if !windows.isEmpty { return windows }
        }
        let legacy: [(key: String, label: String, title: String, duration: TimeInterval, model: String?)] = [
            ("five_hour", "5h", "5-hour session", OfficialUsageParser.fiveHours, nil),
            ("seven_day", "week", "Weekly (all models)", OfficialUsageParser.week, nil),
            ("seven_day_opus", "Opus wk", "Weekly (Opus)", OfficialUsageParser.week, "Opus"),
            ("seven_day_sonnet", "Sonnet wk", "Weekly (Sonnet)", OfficialUsageParser.week, "Sonnet"),
        ]
        let windows: [QuotaWindow] = legacy.compactMap { entry in
            guard let value = root[entry.key] as? [String: Any],
                  let percent = OfficialUsageParser.number(value["utilization"]) else { return nil }
            return QuotaWindow(id: entry.key, label: entry.label, title: entry.title, percentUsed: percent,
                               resetsAt: OfficialUsageParser.isoDate(value["resets_at"]), duration: entry.duration, source: .official,
                               modelScope: entry.model)
        }
        return windows.isEmpty ? nil : windows
    }

    private static func claudeLimit(_ limit: [String: Any], index: Int) -> QuotaWindow? {
        guard let kind = limit["kind"] as? String, let percent = OfficialUsageParser.number(limit["percent"]) else { return nil }
        let resetsAt = OfficialUsageParser.isoDate(limit["resets_at"])
        let scope = limit["scope"] as? [String: Any]
        let model = ((scope?["model"] as? [String: Any])?["display_name"] as? String)
            .flatMap { $0.isEmpty ? nil : $0 }
        switch kind {
        case "session":
            return QuotaWindow(id: "session", label: "5h", title: "5-hour session", percentUsed: percent,
                               resetsAt: resetsAt, duration: OfficialUsageParser.fiveHours, source: .official)
        case "weekly_all":
            return QuotaWindow(id: "weekly_all", label: "week", title: "Weekly (all models)", percentUsed: percent,
                               resetsAt: resetsAt, duration: OfficialUsageParser.week, source: .official)
        case "weekly_scoped":
            let name = model ?? "scoped"
            return QuotaWindow(id: "weekly_scoped_\(name)_\(index)", label: "\(name) wk", title: "Weekly (\(name))",
                               percentUsed: percent, resetsAt: resetsAt, duration: OfficialUsageParser.week, source: .official, modelScope: name)
        default:
            // Unknown kinds are shown as they come, with the group ("weekly", …) as label.
            let group = limit["group"] as? String ?? kind
            let duration: TimeInterval? = group == "weekly" ? OfficialUsageParser.week : group == "session" ? OfficialUsageParser.fiveHours : nil
            return QuotaWindow(id: "\(kind)_\(index)", label: group, title: kind.replacingOccurrences(of: "_", with: " "),
                               percentUsed: percent, resetsAt: resetsAt, duration: duration, source: .official)
        }
    }

    /// Claude Code's `~/.claude/projects/**/*.jsonl`: one file a session, and one for each of its subagents.
    struct Log: SessionLogFormat {
        func roots(in dataDirectory: URL) -> [URL] { [dataDirectory.appendingPathComponent("projects")] }
        let markers = [Data(#""assistant""#.utf8), Data(#""user""#.utf8), Data(#""compact_boundary""#.utf8)]

        /// Claude Code writes `sessions/<pid>.json` when it starts, and keeps the session it holds current in it (a cleared
        /// conversation is a new one). A file a process that is gone left under the same number is not this process's: it was
        /// written when another process began.
        func session(of pid: pid_t, in dataDirectory: URL) -> String? {
            let file = dataDirectory.appendingPathComponent("sessions/\(pid).json")
            guard let data = try? Data(contentsOf: file), let object = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
                  (object["pid"] as? NSNumber)?.int32Value == pid, let id = object["sessionId"] as? String, !id.isEmpty,
                  let began = ProcessTree.started(pid) else { return nil }
            if let written = (object["startedAt"] as? NSNumber)?.doubleValue,
               abs(written / 1000 - began.timeIntervalSince1970) > Self.startSlack { return nil }
            return id
        }

        /// How far the moment the file names may lie from the start of its process (measured: a second).
        private static let startSlack: TimeInterval = 120

        func read(line: Data, dates: ISO8601DateFormatter) -> SessionLogReading {
            guard let object = try? JSONSerialization.jsonObject(with: line) as? [String: Any] else { return .nothing }
            switch object["type"] as? String {
            case "assistant": return Self.call(object, dates: dates)
            case "user": return Self.prompt(object, dates: dates)
            case "system":
                // The conversation was compacted here, and the model is asked again from this moment.
                guard object["subtype"] as? String == "compact_boundary", let at = SessionLogLine.date(object["timestamp"], dates) else {
                    return .nothing
                }
                return .events([.resumed(thread: Self.thread(object), at: at, after: .unknown)])
            default: return .nothing
            }
        }

        /// An `assistant` line: one content block of a model call. The CLI writes a line for each block, all with the call's
        /// `message.id` and `requestId`; older versions state the call's final output tokens only on its last line.
        private static func call(_ object: [String: Any], dates: ISO8601DateFormatter) -> SessionLogReading {
            guard let message = object["message"] as? [String: Any] else { return .unrecognised }
            // A message the CLI wrote itself (an API error shown in the conversation) is no model call.
            let model = message["model"] as? String
            if object["isApiErrorMessage"] as? Bool == true || model == synthetic { return .nothing }
            // A line without the counts this reader knows is one it cannot count: it is never a call of no tokens.
            guard let usage = message["usage"] as? [String: Any], SessionLogLine.statesTokens(usage),
                  let at = SessionLogLine.date(object["timestamp"], dates),
                  let id = message["id"] as? String ?? object["uuid"] as? String else { return .unrecognised }
            let blocks = message["content"] as? [[String: Any]] ?? []
            let did = blocks.filter { $0["type"] as? String == "tool_use" }.compactMap { ($0["name"] as? String).flatMap(fact) }
            return .events([.call(SessionLogCall(
                key: "\(id):\(object["requestId"] as? String ?? "")", thread: thread(object), at: at,
                session: object["sessionId"] as? String, folder: SessionLogLine.folder(object["cwd"]), model: model,
                effort: object["effort"] as? String, tokens: ClaudeProvider.tokens(usage), did: Set(did),
                subagent: object["isSidechain"] as? Bool == true))])
        }

        /// A `user` line: a prompt begins a turn. The result of a tool, and a line the CLI wrote itself (a notice of finished
        /// background work), let the thread go on in the running turn: the model is asked again from there, and the line of a
        /// result says how its tool was allowed, so whose the time before it was.
        private static func prompt(_ object: [String: Any], dates: ISO8601DateFormatter) -> SessionLogReading {
            // The summary of a compacted conversation is no prompt, and the time on its line is not the moment it was written
            // (measured on 51 summaries: 45 to 57 minutes before the lines around them): the `compact_boundary` line says that.
            if object["isCompactSummary"] as? Bool == true { return .nothing }
            guard let message = object["message"] as? [String: Any], let at = SessionLogLine.date(object["timestamp"], dates) else {
                return .nothing
            }
            let blocks = message["content"] as? [[String: Any]] ?? []
            if blocks.contains(where: { $0["type"] as? String == "tool_result" }) {
                return .events([.resumed(thread: thread(object), at: at, after: pause(before: object))])
            }
            if object["isMeta"] as? Bool == true { return .events([.resumed(thread: thread(object), at: at, after: .unknown)]) }
            guard let id = object["uuid"] as? String else { return .nothing }
            return .events([.turn(id: id, thread: thread(object), at: at)])
        }

        /// Whose the time before a tool's result was, by who allowed the tool (`permissionDecision.source`, written since
        /// 2026-10): the settings or a hook, so the tool ran at once; or the person, who was asked first (a question the
        /// assistant asks the person is such a tool). An older line does not say, and neither does a source this table does
        /// not know.
        private static func pause(before result: [String: Any]) -> SessionPause {
            guard let source = (result["permissionDecision"] as? [String: Any])?["source"] as? String else { return .unknown }
            if allowedWithoutThePerson.contains(source) { return .tool }
            return answeredByThePerson.contains(source) ? .person : .unknown
        }

        private static let allowedWithoutThePerson: Set<String> = ["config", "hook"]
        private static let answeredByThePerson: Set<String> = ["user_temporary", "user_reject"]

        /// The model name the CLI gives a message no model wrote.
        private static let synthetic = "<synthetic>"

        /// A subagent's lines are a conversation of their own, named by the subagent's id; the session's own is "".
        private static func thread(_ object: [String: Any]) -> String {
            guard object["isSidechain"] as? Bool == true else { return "" }
            return object["agentId"] as? String ?? "sidechain"
        }

        /// What calling a tool of Claude Code does, by the tool's own name in the protocol: nil for a tool that only manages
        /// the conversation. A tool this table does not know (the shell, a tool of an MCP server) has an effect the log does
        /// not state.
        private static func fact(ofTool name: String) -> SessionTurnFact? {
            if editing.contains(name) { return .changedFiles }
            if web.contains(name) { return .searchedWeb }
            if reading.contains(name) { return .read }
            return conversation.contains(name) ? nil : .acted
        }

        private static let editing: Set<String> = ["Edit", "Write", "MultiEdit", "NotebookEdit"]
        private static let web: Set<String> = ["WebSearch", "WebFetch"]
        private static let reading: Set<String> = ["Read", "Grep", "Glob", "LS", "NotebookRead"]
        private static let conversation: Set<String> = [
            "Agent", "Task", "TodoWrite", "AskUserQuestion", "ExitPlanMode", "ToolSearch", "Skill", "Yield", "GetTask", "TaskStop",
            "SendMessage", "ScheduleWakeup"
        ]
    }
}
