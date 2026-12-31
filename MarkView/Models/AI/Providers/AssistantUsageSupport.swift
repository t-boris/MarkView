import Foundation
#if canImport(MarkViewCore)
import MarkViewCore
#endif

// What an assistant reports about its usage and quota (the Terminal tab's indicators): which local logs it keeps, how its
// official usage is read, and how the parsers turn the vendor's answers into quota windows. The generic rules (windows,
// levels, limits, display state) are in AgentUsage.swift; the tracker that polls is AgentUsageTracker.

/// What one try at reading an assistant's official usage came to.
enum UsageFetchResult {
    case success([QuotaWindow])
    /// No credentials, an expired token, or 401/403.
    case signedOut
    case keychainDenied
    case failed(reason: String, retryAfter: TimeInterval?)
}

/// The output of a command a usage reader ran.
struct UsageCommandResult: Sendable {
    var exitCode: Int32
    var stdout: String
    var stderr: String
}

/// What a usage reader may do outside its own process; the app's implementation is `OfficialUsageClient`. Credentials go
/// only to the assistant's vendor: no cookies, no cache, no redirects.
protocol UsageTransport: Sendable {
    func http(_ request: URLRequest) async throws -> (Data, HTTPURLResponse)
    /// Exit code -1 is "could not start" and -2 "stopped at our timeout".
    func run(_ executable: String, _ arguments: [String], stdin: Data?, timeout: TimeInterval) async -> UsageCommandResult
    /// The assistant's executable, or nil when it is not installed.
    func resolve(_ tool: CLITool) -> String?
}

extension UsageTransport {
    func run(_ executable: String, _ arguments: [String], timeout: TimeInterval) async -> UsageCommandResult {
        await run(executable, arguments, stdin: nil, timeout: timeout)
    }
}

protocol AssistantUsageSupport: Sendable {
    /// Name in the compact indicator ("Claude").
    var shortName: String { get }
    /// The assistant's data directory in the home folder; its presence counts as "detected".
    var dataDirectoryName: String { get }
    /// The assistant's session logs, which the usage ledger reads its calls from; nil when it keeps none that can be read.
    var localLogs: (any SessionLogFormat)? { get }
    /// Seconds before the next automatic try while signed out, when it differs from the normal poll interval.
    var signedOutInterval: TimeInterval? { get }
    /// Reads the assistant's official usage with its own stored credentials or its own command (DEC-005, DEC-011).
    func fetchOfficial(using transport: any UsageTransport) async -> UsageFetchResult
}

extension AssistantUsageSupport {
    var localLogs: (any SessionLogFormat)? { nil }
    var signedOutInterval: TimeInterval? { nil }
}

/// What a line of an assistant's session log is for the account of usage.
enum SessionLogReading {
    /// Nothing the account needs.
    case nothing
    /// It states usage, and no call was read from it: its shape is not the one the reader knows, or the log states its calls
    /// on other lines. A log that has only such lines is in a format the reader does not know.
    case unrecognised
    case events([SessionLogEvent])
}

/// One assistant's session logs: where they are and what a line of them says. The entries of the usage ledger are made of
/// the events by `SessionLogFold`, the same way for every assistant.
protocol SessionLogFormat: Sendable {
    /// The directories that hold the logs, inside the assistant's data directory.
    func roots(in dataDirectory: URL) -> [URL]
    /// A line with none of these byte strings says nothing the account needs; it is skipped without decoding.
    var markers: [Data] { get }
    func read(line: Data, dates: ISO8601DateFormatter) -> SessionLogReading
    /// The session the assistant that is process `pid` holds now, as these logs name it; nil when that process is no assistant
    /// of this kind or has named no session yet. MarkView files a session under what it knows about the process that holds it
    /// (the terminal it runs in, the issue it attached itself to).
    func session(of pid: pid_t, in dataDirectory: URL) -> String?
}

extension SessionLogFormat {
    func session(of pid: pid_t, in dataDirectory: URL) -> String? { nil }
}

/// What the log formats share.
enum SessionLogLine {
    /// Fast path with fractional seconds (what the CLIs write), then any ISO 8601 form.
    static func date(_ value: Any?, _ dates: ISO8601DateFormatter) -> Date? {
        guard let string = value as? String else { return nil }
        return dates.date(from: string) ?? OfficialUsageParser.isoDate(string)
    }

    static func timestampFormatter() -> ISO8601DateFormatter {
        let formatter = ISO8601DateFormatter()
        formatter.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        return formatter
    }

    /// Whether `usage` states tokens under the names both assistants' logs use: a usage object in another shape is one the
    /// reader does not know, and it is said to be that.
    static func statesTokens(_ usage: [String: Any]) -> Bool {
        usage["input_tokens"] is Int || usage["output_tokens"] is Int
    }

    /// The folder a log names, spelled as the ledger spells a project's folder.
    static func folder(_ value: Any?) -> String? {
        guard let path = value as? String, !path.isEmpty else { return nil }
        return AssistantUsage.project(URL(fileURLWithPath: path, isDirectory: true))
    }
}

/// The HTTP exchange of an official usage request, shared by the assistants that ask a vendor's API.
enum UsageHTTP {
    /// Sends `request` with the bearer `token` and hands a 200 body to `parse`.
    static func fetch(_ request: URLRequest, token: String, transport: any UsageTransport,
                      parse: (Data) -> [QuotaWindow]?) async -> UsageFetchResult {
        var request = request
        request.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        request.setValue("MarkView", forHTTPHeaderField: "User-Agent")
        request.timeoutInterval = 20
        let data: Data
        let http: HTTPURLResponse
        do {
            (data, http) = try await transport.http(request)
        } catch {
            return .failed(reason: (error as? URLError)?.localizedDescription ?? "network error", retryAfter: nil)
        }
        switch http.statusCode {
        case 200:
            guard let windows = parse(data) else { return .failed(reason: "response not recognised", retryAfter: nil) }
            return .success(windows)
        case 401, 403:
            return .signedOut
        case 429:
            return .failed(reason: "rate limited", retryAfter: retryAfter(http))
        default:
            return .failed(reason: "HTTP \(http.statusCode)", retryAfter: retryAfter(http))
        }
    }

    /// Seconds or an HTTP date.
    static func retryAfter(_ response: HTTPURLResponse) -> TimeInterval? {
        guard let value = response.value(forHTTPHeaderField: "Retry-After")?.trimmingCharacters(in: .whitespaces) else { return nil }
        if let seconds = TimeInterval(value) { return max(0, seconds) }
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.dateFormat = "EEE, dd MMM yyyy HH:mm:ss zzz"
        return formatter.date(from: value).map { max(0, $0.timeIntervalSinceNow) }
    }
}
