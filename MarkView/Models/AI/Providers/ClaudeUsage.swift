import Foundation

// MARK: - Usage

/// Claude Code's quota and usage: the official OAuth usage endpoint with the CLI's own stored sign-in, and the CLI's
/// local logs (`~/.claude/projects/**/*.jsonl`) as the fallback.
struct ClaudeUsage: AssistantUsageSupport {
    let shortName = "Claude"
    let dataDirectoryName = ".claude"
    var localLogs: (any UsageLogFormat)? { Log() }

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

    /// Claude Code's `~/.claude/projects/**/*.jsonl`.
    struct Log: UsageLogFormat {
        func roots(in dataDirectory: URL) -> [URL] { [dataDirectory.appendingPathComponent("projects")] }
        let marker = Data(#""usage""#.utf8)
        private static let assistantMarker = Data(#""assistant""#.utf8)

        func read(line: Data, dates: ISO8601DateFormatter, lastTotal: inout Int) -> UsageLineReading {
            // Only assistant lines count as candidates for the format check.
            guard line.range(of: Self.assistantMarker) != nil else { return .notUsage }
            guard let (key, event) = Self.parse(line, dates: dates) else { return .unrecognised }
            return .counted(key: key, event: event)
        }

        /// Every usage line names its own session.
        func session(ofFileStartingWith firstLine: Data) -> String? { nil }

        /// A Claude Code `assistant` line. The CLI writes one line per content block with the same
        /// `message.id` and `requestId`, so `key` is used to count each call once. Cost only when
        /// the line carries `costUSD` (older CLI versions); current ones record none per call.
        /// `sessionId` is the session of the terminal: a subagent's line, in a file of its own, carries its parent's.
        static func parse(_ line: Data, dates: ISO8601DateFormatter) -> (key: String, event: UsageEvent)? {
            guard let object = try? JSONSerialization.jsonObject(with: line) as? [String: Any],
                  object["type"] as? String == "assistant",
                  let message = object["message"] as? [String: Any],
                  let usage = message["usage"] as? [String: Any],
                  let date = UsageLogLine.date(object["timestamp"], dates) else { return nil }
            let input = (usage["input_tokens"] as? NSNumber)?.intValue ?? 0
            let output = (usage["output_tokens"] as? NSNumber)?.intValue ?? 0
            let cacheCreation = (usage["cache_creation_input_tokens"] as? NSNumber)?.intValue ?? 0
            let cacheRead = (usage["cache_read_input_tokens"] as? NSNumber)?.intValue ?? 0
            let cached = cacheCreation + cacheRead
            let tokens = input + output + cached
            let id = message["id"] as? String ?? object["uuid"] as? String ?? ""
            let request = object["requestId"] as? String ?? ""
            let cost = (object["costUSD"] as? NSNumber)?.doubleValue
            return ("\(id):\(request)", UsageEvent(date: date, tokens: tokens, costUSD: cost,
                                                   split: UsageEvent.TokenSplit(input: input, output: output, cached: cached),
                                                   session: object["sessionId"] as? String))
        }
    }
}
