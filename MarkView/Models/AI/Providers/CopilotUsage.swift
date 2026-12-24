import Foundation

// MARK: - Usage

/// Copilot's quota and usage (`DEC-021`): what Copilot CLI's `/usage` shows under "Active account/provider usage"
/// (Plan budget in AI credits or premium requests, plus 5-hour Session and Weekly rate limits when present).
/// MarkView reads no GitHub token; it asks the CLI's own headless JSON-RPC server (`account.getQuota` for live quota
/// snapshots and `account.getCurrentAuth` for credential-free account metadata and the monthly reset date).
/// `--log-level none --log-dir /dev/null` keeps each poll from writing a process log in `~/.copilot/logs`.
struct CopilotUsage: AssistantUsageSupport {
    let shortName = "Copilot"
    let dataDirectoryName = ".copilot"

    func fetchOfficial(using transport: any UsageTransport) async -> UsageFetchResult {
        guard let path = transport.resolve(CopilotProvider().tool) else {
            return .failed(reason: "the copilot command was not found", retryAfter: nil)
        }
        let run = await transport.run(
            path,
            ["--headless", "--no-auto-update", "--log-level", "none", "--log-dir", "/dev/null", "--stdio"],
            stdin: Self.requestPayload,
            timeout: 25)
        switch Self.interpret(exitCode: run.exitCode, stdout: run.stdout, stderr: run.stderr) {
        case .windows(let windows): return .success(windows)
        case .signedOut: return .signedOut
        case .failed(let reason): return .failed(reason: reason, retryAfter: nil)
        }
    }

    /// One-shot JSON-RPC pipeline for `copilot --headless --stdio`: `connect`, `account.getQuota` (live fetch from
    /// GitHub's `/copilot_internal/user`), and `account.getCurrentAuth` (credential-free `copilotUser` with the
    /// monthly `quota_reset_date_utc`).
    static let requestPayload: Data = {
        let requests = [
            #"{"jsonrpc":"2.0","id":1,"method":"connect","params":{}}"#,
            #"{"jsonrpc":"2.0","id":2,"method":"account.getQuota","params":{}}"#,
            #"{"jsonrpc":"2.0","id":3,"method":"account.getCurrentAuth","params":{}}"#,
        ]
        let framed = requests.map { body in "Content-Length: \(body.utf8.count)\r\n\r\n\(body)" }.joined()
        return Data(framed.utf8)
    }()

    /// Parses the JSON-RPC responses of `account.getQuota` and `account.getCurrentAuth` (either `Content-Length` framed
    /// stdout from `copilot --stdio` or a plain JSON object/array) into quota windows: the monthly Plan window
    /// (`premium_interactions`, or finite `chat` on Copilot Free) and any finite 5-hour Session or Weekly rate-limit
    /// windows (`5hour-session-ratelimits` / `session`, `weekly-session-ratelimits` / `weekly`).
    static func parse(_ data: Data) -> [QuotaWindow]? {
        let objects = messages(in: data)
        guard !objects.isEmpty else { return nil }
        var snapshots = Snapshots()
        for object in objects { snapshots.absorb(object) }
        var windows = planWindows(in: snapshots)
        if let session = rateLimitWindow(
            WindowName(keys: ["5hour-session-ratelimits", "session"], id: "session", label: "5h", title: "5-hour session"),
            duration: OfficialUsageParser.fiveHours, in: snapshots) {
            windows.append(session)
        }
        if let weekly = rateLimitWindow(
            WindowName(keys: ["weekly-session-ratelimits", "weekly"], id: "weekly", label: "week", title: "Weekly"),
            duration: OfficialUsageParser.week, in: snapshots) {
            windows.append(weekly)
        }
        return windows.isEmpty ? nil : windows
    }

    /// What the responses say about the account's quotas, from both requests.
    private struct Snapshots {
        /// `account.getQuota`'s `quotaSnapshots`.
        var quota: [String: [String: Any]] = [:]
        /// `copilotUser.quota_snapshots`, as GitHub sends them.
        var raw: [String: [String: Any]] = [:]
        var user: [String: Any]?

        mutating func absorb(_ object: [String: Any]) {
            let payload = (object["result"] as? [String: Any]) ?? object
            if let snapshots = payload["quotaSnapshots"] as? [String: [String: Any]] {
                for (key, value) in snapshots { quota[key] = value }
            }
            let user = ((payload["authInfo"] as? [String: Any])?["copilotUser"] as? [String: Any])
                ?? (payload["copilotUser"] as? [String: Any])
                ?? (payload["quota_snapshots"] != nil ? payload : nil)
            guard let user else { return }
            self.user = user
            if let snapshots = user["quota_snapshots"] as? [String: [String: Any]] {
                for (key, value) in snapshots { raw[key] = value }
            }
        }
    }

    /// One quota as both responses describe it.
    private struct Bucket {
        let quota: [String: Any]?
        let raw: [String: Any]?

        init?(_ key: String, in snapshots: Snapshots) {
            quota = snapshots.quota[key]
            raw = snapshots.raw[key]
            guard quota != nil || raw != nil else { return nil }
        }

        var entitlement: Double? {
            OfficialUsageParser.number(quota?["entitlementRequests"]) ?? OfficialUsageParser.number(raw?["entitlement"])
        }

        /// Unlimited quotas get no window.
        var isUnlimited: Bool {
            ((quota?["isUnlimitedEntitlement"] as? Bool) ?? (raw?["unlimited"] as? Bool) ?? false) || entitlement == -1
        }

        var remainingPercentage: Double? {
            OfficialUsageParser.number(quota?["remainingPercentage"]) ?? OfficialUsageParser.number(raw?["percent_remaining"])
        }

        /// Requests used so far: as reported, else what is missing from the entitlement.
        var used: Double? {
            if let reported = OfficialUsageParser.number(quota?["usedRequests"]) { return reported }
            let remaining = OfficialUsageParser.number(raw?["quota_remaining"]) ?? OfficialUsageParser.number(raw?["remaining"])
            guard let entitlement, let remaining else { return nil }
            return max(0, entitlement - remaining)
        }

        var percentUsed: Double? {
            if let remaining = remainingPercentage, remaining.isFinite { return min(100, max(0, 100 - remaining)) }
            guard let entitlement, entitlement > 0, let used, used.isFinite else { return nil }
            return min(100, max(0, used / entitlement * 100))
        }
    }

    /// Which quota a window shows (the first of `keys` that the responses have) and how it is named.
    private struct WindowName {
        let keys: [String]
        let id: String
        let label: String
        let title: String
    }

    /// The monthly Plan window, with Chat beside it; on Copilot Free the chat quota is the plan.
    private static func planWindows(in snapshots: Snapshots) -> [QuotaWindow] {
        let premium = WindowName(keys: ["premium_interactions"], id: "plan", label: "plan", title: "Plan")
        guard let premiumWindow = planWindow(premium, in: snapshots) else {
            return [planWindow(WindowName(keys: ["chat"], id: "plan", label: "plan", title: "Plan"), in: snapshots)].compactMap { $0 }
        }
        let chat = WindowName(keys: ["chat"], id: "chat", label: "chat", title: "Chat")
        return [premiumWindow] + [planWindow(chat, in: snapshots)].compactMap { $0 }
    }

    private static func planWindow(_ name: WindowName, in snapshots: Snapshots) -> QuotaWindow? {
        guard let key = name.keys.first, let bucket = Bucket(key, in: snapshots), !bucket.isUnlimited,
              let percentUsed = bucket.percentUsed else { return nil }
        let title = planTitle(name.title, bucket: bucket, percentUsed: percentUsed,
                              unit: unit(for: key, bucket: bucket, user: snapshots.user))
        let resetsAt = bucketResetDate(quota: bucket.quota, raw: bucket.raw, includeSnapshotResetDate: false)
            ?? userPlanResetDate(snapshots.user, preferLimitedReset: key == "chat")
        let duration = resetsAt.flatMap(monthDuration(endingAt:))
        return QuotaWindow(id: name.id, label: name.label, title: title, percentUsed: percentUsed,
                           resetsAt: resetsAt, duration: duration, source: .official)
    }

    private static func unit(for key: String, bucket: Bucket, user: [String: Any]?) -> String {
        let tokenBased = (bucket.quota?["tokenBasedBilling"] as? Bool)
            ?? (bucket.raw?["token_based_billing"] as? Bool)
            ?? (user?["token_based_billing"] as? Bool)
        if key == "chat" { return tokenBased == true ? "AIC" : "chat requests" }
        return tokenBased == false ? "premium requests" : "AIC"
    }

    /// "Plan (120 / 300 AIC)", or the bare name without a known entitlement.
    private static func planTitle(_ baseTitle: String, bucket: Bucket, percentUsed: Double, unit: String) -> String {
        guard let entitlement = bucket.entitlement, entitlement > 0 else { return baseTitle }
        let consumed = bucket.used ?? (entitlement * percentUsed / 100)
        return "\(baseTitle) (\(formatCount(consumed)) / \(formatCount(entitlement)) \(unit))"
    }

    private static func rateLimitWindow(_ name: WindowName, duration: TimeInterval, in snapshots: Snapshots) -> QuotaWindow? {
        guard let key = name.keys.first(where: { snapshots.quota[$0] != nil || snapshots.raw[$0] != nil }),
              let bucket = Bucket(key, in: snapshots), !bucket.isUnlimited,
              let remaining = bucket.remainingPercentage, remaining.isFinite else { return nil }
        let untouched = remaining >= 100 - 1e-7
        let explicitEpoch = (OfficialUsageParser.number(bucket.raw?["quota_reset_at"]) ?? 0) > 0
            || (OfficialUsageParser.number(bucket.quota?["resetDateEpochMs"]) ?? 0) > 0
        let resetsAt = untouched && !explicitEpoch
            ? nil : bucketResetDate(quota: bucket.quota, raw: bucket.raw, includeSnapshotResetDate: true)
        return QuotaWindow(id: name.id, label: name.label, title: name.title, percentUsed: min(100, max(0, 100 - remaining)),
                           resetsAt: resetsAt, duration: duration, source: .official)
    }

    private static func bucketResetDate(
        quota: [String: Any]?, raw: [String: Any]?, includeSnapshotResetDate: Bool
    ) -> Date? {
        if let seconds = OfficialUsageParser.number(raw?["quota_reset_at"]), seconds > 0 {
            return Date(timeIntervalSince1970: seconds)
        }
        if let epochMs = OfficialUsageParser.number(quota?["resetDateEpochMs"]), epochMs > 0 {
            return Date(timeIntervalSince1970: epochMs / 1000)
        }
        if includeSnapshotResetDate,
           let resetString = quota?["resetDate"] as? String,
           resetString != (raw?["timestamp_utc"] as? String),
           let date = parseDate(resetString) {
            return date
        }
        return nil
    }

    private static func userPlanResetDate(_ copilotUser: [String: Any]?, preferLimitedReset: Bool) -> Date? {
        guard let copilotUser else { return nil }
        let keys = preferLimitedReset
            ? ["limited_user_reset_date", "quota_reset_date_utc", "quota_reset_date"]
            : ["quota_reset_date_utc", "quota_reset_date", "limited_user_reset_date"]
        for key in keys {
            if let date = parseDate(copilotUser[key]) { return date }
        }
        return nil
    }

    /// ISO 8601 date-time or a `"YYYY-MM-DD"` UTC date string (`quota_reset_date`).
    private static func parseDate(_ value: Any?) -> Date? {
        if let date = OfficialUsageParser.isoDate(value) { return date }
        guard let string = (value as? String)?.trimmingCharacters(in: .whitespacesAndNewlines),
              string.range(of: #"^\d{4}-\d{2}-\d{2}$"#, options: .regularExpression) != nil else { return nil }
        return OfficialUsageParser.isoDate(string + "T00:00:00Z")
    }

    /// Length of the UTC calendar month ending at `reset` (e.g. Nov 1 00:00 UTC → Dec 1 00:00 UTC = 30 days).
    private static func monthDuration(endingAt reset: Date) -> TimeInterval? {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(secondsFromGMT: 0) ?? .current
        guard let start = calendar.date(byAdding: .month, value: -1, to: reset), reset > start else { return nil }
        return reset.timeIntervalSince(start)
    }

    private static func formatCount(_ value: Double) -> String {
        let formatter = NumberFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.numberStyle = .decimal
        formatter.maximumFractionDigits = 0
        formatter.usesGroupingSeparator = true
        formatter.groupingSeparator = ","
        let rounded = Int(value.rounded())
        return formatter.string(from: NSNumber(value: rounded)) ?? "\(rounded)"
    }

    /// Extracts JSON objects from `Content-Length` framed stdio output, a single JSON value, or NDJSON lines.
    private static func messages(in data: Data) -> [[String: Any]] {
        if let single = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any] { return [single] }
        if let array = (try? JSONSerialization.jsonObject(with: data)) as? [[String: Any]] { return array }
        var results: [[String: Any]] = []
        var cursor = data.startIndex
        while cursor < data.endIndex {
            guard let body = frameBody(in: data, at: cursor) else { break }
            if let object = (try? JSONSerialization.jsonObject(with: data[body])) as? [String: Any] {
                results.append(object)
            }
            cursor = body.upperBound
        }
        return results
    }

    /// The body of the `Content-Length` frame that starts at `cursor`; nil when there is no complete frame.
    private static func frameBody(in data: Data, at cursor: Data.Index) -> Range<Data.Index>? {
        guard let headerEnd = headerEnd(in: data[cursor...]),
              let header = String(data: data[cursor..<headerEnd.lowerBound], encoding: .utf8),
              let match = header.range(of: #"(?i)content-length:\s*(\d+)"#, options: .regularExpression),
              let digits = header[match].split(separator: ":").last?.trimmingCharacters(in: .whitespacesAndNewlines),
              let length = Int(digits), length >= 0,
              headerEnd.upperBound + length <= data.endIndex else { return nil }
        return headerEnd.upperBound..<(headerEnd.upperBound + length)
    }

    /// The first blank line, with either line ending.
    private static func headerEnd(in slice: Data) -> Range<Data.Index>? {
        switch (slice.range(of: Data("\r\n\r\n".utf8)), slice.range(of: Data("\n\n".utf8))) {
        case (let a?, let b?): return a.lowerBound <= b.lowerBound ? a : b
        case (let a?, nil): return a
        case (nil, let b?): return b
        case (nil, nil): return nil
        }
    }

    enum Run: Equatable, Sendable {
        case windows([QuotaWindow])
        case signedOut
        case failed(String)
    }

    /// `exitCode` -1 is "could not start" and -2 "stopped at our timeout" (`CLIToolLocator.run`).
    static func interpret(exitCode: Int32, stdout: String, stderr: String) -> Run {
        let data = Data(stdout.utf8)
        if let windows = parse(data) { return .windows(windows) }
        if reportsSignedOut(stdout + "\n" + stderr) || messages(in: data).contains(where: hasEmptyAuthResult) { return .signedOut }
        switch exitCode {
        case -1: return .failed("could not start the copilot command")
        case -2: return .failed("copilot did not answer in time")
        default: return .failed("response not recognised")
        }
    }

    private static let signedOutMarkers = ["not authenticated", "please authenticate", "not logged in",
                                           "authentication required", "authentication failed"]

    private static func reportsSignedOut(_ output: String) -> Bool {
        let text = output.lowercased()
        return signedOutMarkers.contains { text.contains($0) }
    }

    /// A response without an account: an empty result, or an `authInfo` that is not an object.
    private static func hasEmptyAuthResult(_ object: [String: Any]) -> Bool {
        guard let result = object["result"] as? [String: Any] else { return false }
        if result.isEmpty { return true }
        return result.keys.contains("authInfo") && !(result["authInfo"] is [String: Any])
    }
}
