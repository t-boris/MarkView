import Foundation

// MARK: - Usage

/// Codex's quota and usage: the ChatGPT usage endpoint with the CLI's own stored sign-in, and the CLI's local logs
/// (`~/.codex/sessions/**/*.jsonl`) as the fallback.
struct CodexUsage: AssistantUsageSupport {
    let shortName = "Codex"
    let dataDirectoryName = ".codex"
    var localLogs: (any UsageLogFormat)? { Log() }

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

    /// Codex's `~/.codex/sessions/**/*.jsonl` and `archived_sessions`.
    struct Log: UsageLogFormat {
        func roots(in dataDirectory: URL) -> [URL] {
            [dataDirectory.appendingPathComponent("sessions"), dataDirectory.appendingPathComponent("archived_sessions")]
        }
        let marker = Data(#""token_count""#.utf8)

        func read(line: Data, dates: ISO8601DateFormatter, lastTotal: inout Int) -> UsageLineReading {
            guard let parsed = Self.parseDetailed(line, dates: dates) else { return .unrecognised }
            guard parsed.total >= 0 else { return .counted(key: nil, event: nil) }
            // A total below the last one means a new counter (e.g. a resumed session).
            let delta = parsed.total >= lastTotal ? parsed.total - lastTotal : parsed.total
            lastTotal = parsed.total
            guard delta > 0 else { return .counted(key: nil, event: nil) }
            let split = UsageEvent.TokenSplit(input: parsed.lastInput, output: parsed.lastOutput, cached: parsed.lastCached)
            return .counted(key: nil, event: UsageEvent(date: parsed.date, tokens: delta, costUSD: nil, split: split))
        }

        /// A rollout is one session; its first line (`session_meta`) names it.
        func session(ofFileStartingWith firstLine: Data) -> String? {
            (try? JSONSerialization.jsonObject(with: firstLine) as? [String: Any]).flatMap(CodexProvider.rolloutSession)
        }

        /// A Codex `token_count` event: the session's cumulative total so far.
        static func parse(_ line: Data, dates: ISO8601DateFormatter) -> (date: Date, total: Int)? {
            parseDetailed(line, dates: dates).map { ($0.date, $0.total) }
        }

        private static func parseDetailed(_ line: Data, dates: ISO8601DateFormatter) -> (date: Date, total: Int, lastInput: Int?, lastOutput: Int?, lastCached: Int?)? {
            guard let object = try? JSONSerialization.jsonObject(with: line) as? [String: Any],
                  let payload = object["payload"] as? [String: Any],
                  payload["type"] as? String == "token_count",
                  let date = UsageLogLine.date(object["timestamp"], dates) else { return nil }
            // `info` is null before the first model call of a session.
            guard let info = payload["info"] as? [String: Any],
                  let total = info["total_token_usage"] as? [String: Any],
                  let tokens = (total["total_tokens"] as? NSNumber)?.intValue else { return (date, -1, nil, nil, nil) }
            let last = info["last_token_usage"] as? [String: Any]
            let lastInput = (last?["input_tokens"] as? NSNumber)?.intValue
            let lastOutput = (last?["output_tokens"] as? NSNumber)?.intValue
            let lastCached = (last?["cached_input_tokens"] as? NSNumber)?.intValue
            return (date, tokens, lastInput, lastOutput, lastCached)
        }
    }
}
