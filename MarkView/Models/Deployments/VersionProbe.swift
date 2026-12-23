import Foundation
#if canImport(MarkViewCore)
import MarkViewCore
#endif

// MARK: - Read-only version probe (I-3, REQ-001 AC #2, #8)

/// Result of running a configurable read-only version probe.
enum VersionProbeOutcome: Codable, Equatable, Sendable {
    case ok(revision: String)
    case unconfigured
    case blocked(reason: String)
    case unavailable(reason: String)

    var revision: String? {
        if case .ok(let revision) = self { return revision }
        return nil
    }

    var detail: String {
        switch self {
        case .ok(let revision): return "Serving \(DeploymentRevision.short(revision))"
        case .unconfigured: return "Version probe is not configured."
        case .blocked(let reason): return reason
        case .unavailable(let reason): return reason
        }
    }
}

enum VersionProbeRunner {
    static let httpCodeMarker = "@@MV_HTTP_CODE="
    private static let bodyCapBytes = 65_536
    private static let defaultJSONKeys = ["revision", "sha", "commit", "commit_sha", "commitSha", "git_sha", "gitSha", "version", "release"]

    /// Builds a strictly read-only HTTP GET command executed via `curl` for `urlString`.
    static func httpCurlCommand(for urlString: String) -> String? {
        let trimmed = urlString.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty,
              !trimmed.hasPrefix("-"),
              !trimmed.contains("\n"),
              !trimmed.contains("\r"),
              !trimmed.contains("\0"),
              let url = URL(string: trimmed),
              let scheme = url.scheme?.lowercased(),
              scheme == "http" || scheme == "https",
              let host = url.host, !host.isEmpty else {
            return nil
        }
        return "curl -sS -X GET -L --max-redirs 3 --max-time 8 -D - -w '\\n\(httpCodeMarker)%{http_code}' \(SystemProbe.quoted(trimmed))"
    }

    /// Executes a configured read-only version probe through `executor`.
    /// A `.command` probe is checked against `CommandPolicy` first and never runs if not read-only.
    static func run(probe: DeploymentVersionProbe?, executor: DeploymentExecutor, timeout: TimeInterval = 15) async -> VersionProbeOutcome {
        guard let probe, probe.isConfigured else { return .unconfigured }
        switch probe.kind {
        case .command: return await runCommand(probe, executor: executor, timeout: timeout)
        case .http: return await runHTTP(probe, executor: executor, timeout: timeout)
        }
    }

    private static func runCommand(_ probe: DeploymentVersionProbe, executor: DeploymentExecutor, timeout: TimeInterval) async -> VersionProbeOutcome {
        let command = probe.target.trimmingCharacters(in: .whitespacesAndNewlines)
        switch CommandPolicy.classify(command) {
        case .blocked(let why):
            return .blocked(reason: "Version probe command is blocked: \(why)")
        case .needsConfirmation(let why):
            return .blocked(reason: "Version probe command is not read-only (\(why)) and did not run.")
        case .readOnly:
            break
        }
        let result = await executor.run(command, stdin: nil, timeout: timeout)
        if result.timedOut {
            return .unavailable(reason: "Version probe timed out.")
        }
        guard result.succeeded else {
            let reason = firstLine(result.stderr) ?? firstLine(result.stdout) ?? "exit \(result.status)"
            return .unavailable(reason: "Version probe failed: \(reason)")
        }
        guard let revision = extractRevision(from: result.stdout, jsonPath: probe.jsonPath, pattern: probe.pattern) else {
            return .unavailable(reason: "Version probe output did not contain a revision.")
        }
        return .ok(revision: revision)
    }

    private static func runHTTP(_ probe: DeploymentVersionProbe, executor: DeploymentExecutor, timeout: TimeInterval) async -> VersionProbeOutcome {
        guard let curlCommand = httpCurlCommand(for: probe.target) else {
            return .unavailable(reason: "Version probe URL is not valid.")
        }
        let result = await executor.run(curlCommand, stdin: nil, timeout: timeout)
        if result.timedOut {
            return .unavailable(reason: "Version probe timed out.")
        }
        if !result.stdout.contains(httpCodeMarker) {
            let reason = firstLine(result.stderr) ?? firstLine(result.stdout) ?? "No answer from version probe."
            return .unavailable(reason: "Version probe unavailable: \(reason)")
        }
        return parseHTTPResponse(result.stdout, probe: probe, stderr: result.stderr)
    }

    /// Parses `curl -D - -w '\n@@MV_HTTP_CODE=%{http_code}'` output into a version probe outcome.
    static func parseHTTPResponse(_ raw: String, probe: DeploymentVersionProbe, stderr: String = "") -> VersionProbeOutcome {
        guard let markerRange = raw.range(of: httpCodeMarker, options: .backwards) else {
            let reason = firstLine(stderr) ?? "No HTTP response from version probe."
            return .unavailable(reason: "Version probe unavailable: \(reason)")
        }
        let codeText = String(raw[markerRange.upperBound...]).trimmingCharacters(in: .whitespacesAndNewlines)
        guard let code = Int(codeText), code != 0 else {
            let reason = firstLine(stderr) ?? "No answer from version probe."
            return .unavailable(reason: "Version probe unavailable: \(reason)")
        }
        guard (200...299).contains(code) else {
            return .unavailable(reason: "Version probe returned HTTP \(code).")
        }

        let payload = String(raw[..<markerRange.lowerBound])
        let (headers, body) = splitFinalHTTPHeadersAndBody(payload)

        let wantedHeader = probe.header.trimmingCharacters(in: .whitespacesAndNewlines)
        if !wantedHeader.isEmpty {
            guard let headerValue = headers[wantedHeader.lowercased()], !headerValue.isEmpty else {
                return .unavailable(reason: "Version probe header '\(wantedHeader)' was missing.")
            }
            guard let revision = extractRevision(from: headerValue, jsonPath: "", pattern: probe.pattern) else {
                return .unavailable(reason: "Version probe header '\(wantedHeader)' did not match.")
            }
            return .ok(revision: revision)
        }

        let boundedBody = String(body.prefix(bodyCapBytes))
        guard let revision = extractRevision(from: boundedBody, jsonPath: probe.jsonPath, pattern: probe.pattern) else {
            return .unavailable(reason: "Version probe response did not contain a revision.")
        }
        return .ok(revision: revision)
    }

    /// Splits one or more HTTP response header blocks (after redirects) from the response body.
    static func splitFinalHTTPHeadersAndBody(_ raw: String) -> (headers: [String: String], body: String) {
        var remaining = raw
        var lastHeaders: [String: String] = [:]

        while remaining.hasPrefix("HTTP/") {
            let crlf = remaining.range(of: "\r\n\r\n")
            let lf = remaining.range(of: "\n\n")
            let separator: Range<String.Index>?
            switch (crlf, lf) {
            case (let a?, let b?): separator = a.lowerBound <= b.lowerBound ? a : b
            case (let a?, nil): separator = a
            case (nil, let b?): separator = b
            case (nil, nil): separator = nil
            }
            guard let sep = separator else {
                lastHeaders = parseHeaderLines(remaining)
                remaining = ""
                break
            }
            let block = String(remaining[..<sep.lowerBound])
            lastHeaders = parseHeaderLines(block)
            remaining = String(remaining[sep.upperBound...])
        }

        return (lastHeaders, remaining)
    }

    private static func parseHeaderLines(_ block: String) -> [String: String] {
        var map: [String: String] = [:]
        for line in block.split(whereSeparator: \.isNewline).dropFirst() {
            guard let colon = line.firstIndex(of: ":") else { continue }
            let key = String(line[..<colon]).trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
            let value = String(line[line.index(after: colon)...]).trimmingCharacters(in: .whitespacesAndNewlines)
            if !key.isEmpty { map[key] = value }
        }
        return map
    }

    /// Extracts a revision string from response text using optional regex `pattern`, JSON dot-path `jsonPath`,
    /// common JSON keys, or plain single-line text.
    static func extractRevision(from text: String, jsonPath: String = "", pattern: String = "") -> String? {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return nil }

        let trimmedPath = jsonPath.trimmingCharacters(in: .whitespacesAndNewlines)
        let trimmedPattern = pattern.trimmingCharacters(in: .whitespacesAndNewlines)

        let candidate = revisionCandidate(in: trimmed, jsonPath: trimmedPath, hasPattern: !trimmedPattern.isEmpty)

        guard let value = candidate?.trimmingCharacters(in: .whitespacesAndNewlines), !value.isEmpty else {
            return nil
        }
        if trimmedPattern.isEmpty {
            return value
        }
        return applyRegex(trimmedPattern, to: value)
    }

    /// The part of a response that holds the revision, before the pattern is applied to it.
    private static func revisionCandidate(in text: String, jsonPath: String, hasPattern: Bool) -> String? {
        if !jsonPath.isEmpty { return extractJSONPath(jsonPath, from: text) }
        if text.hasPrefix("{") || text.hasPrefix("[") || text.hasPrefix("\"") { return extractDefaultJSONRevision(from: text) }
        if hasPattern { return text }
        // Plain text response: reject HTML pages so an error page is not mistaken for a revision.
        let lower = text.lowercased()
        if lower.hasPrefix("<!doctype") || lower.hasPrefix("<html") { return nil }
        return firstLine(text)
    }

    private static func extractJSONPath(_ path: String, from text: String) -> String? {
        guard let data = text.data(using: .utf8),
              let root = try? JSONSerialization.jsonObject(with: data) else {
            return nil
        }
        var current: Any = root
        for segment in path.split(separator: ".").map(String.init) where !segment.isEmpty {
            if let dict = current as? [String: Any], let next = dict[segment] {
                current = next
            } else if let array = current as? [Any], let idx = Int(segment), array.indices.contains(idx) {
                current = array[idx]
            } else {
                return nil
            }
        }
        return stringifyJSONScalar(current)
    }

    private static func extractDefaultJSONRevision(from text: String) -> String? {
        guard let data = text.data(using: .utf8),
              let root = try? JSONSerialization.jsonObject(with: data) else {
            return nil
        }
        if let scalar = stringifyJSONScalar(root) { return scalar }
        guard let dict = root as? [String: Any] else { return nil }
        for key in defaultJSONKeys {
            if let value = dict[key], let scalar = stringifyJSONScalar(value) {
                return scalar
            }
        }
        return nil
    }

    private static func stringifyJSONScalar(_ value: Any) -> String? {
        if let str = value as? String {
            let clean = str.trimmingCharacters(in: .whitespacesAndNewlines)
            return clean.isEmpty ? nil : clean
        }
        if let number = value as? NSNumber {
            // Exclude JSON booleans (CFBoolean).
            if CFGetTypeID(number) == CFBooleanGetTypeID() { return nil }
            return number.stringValue
        }
        return nil
    }

    private static func applyRegex(_ pattern: String, to text: String) -> String? {
        guard let regex = try? NSRegularExpression(pattern: pattern) else { return nil }
        let range = NSRange(text.startIndex..., in: text)
        guard let match = regex.firstMatch(in: text, range: range) else { return nil }
        let captureIndex = match.numberOfRanges > 1 && match.range(at: 1).location != NSNotFound ? 1 : 0
        guard let swiftRange = Range(match.range(at: captureIndex), in: text) else { return nil }
        let captured = String(text[swiftRange]).trimmingCharacters(in: .whitespacesAndNewlines)
        return captured.isEmpty ? nil : captured
    }

    private static func firstLine(_ text: String) -> String? {
        text.split(whereSeparator: \.isNewline)
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .first { !$0.isEmpty }
    }
}
