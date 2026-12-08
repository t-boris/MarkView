import Foundation
#if canImport(MarkViewCore)
import MarkViewCore
#endif

/// Revision normalization and comparison helpers for environment verification.
enum DeploymentRevision {
    static func normalize(_ raw: String) -> String {
        raw.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    /// True when `text` looks like a short or full hexadecimal Git commit SHA (7..40 hex chars).
    static func isHexSHA(_ text: String) -> Bool {
        let count = text.count
        guard count >= 7, count <= 40 else { return false }
        return text.unicodeScalars.allSatisfy { scalar in
            (scalar.value >= 48 && scalar.value <= 57) // 0-9
                || (scalar.value >= 65 && scalar.value <= 70) // A-F
                || (scalar.value >= 97 && scalar.value <= 102) // a-f
        }
    }

    /// Compares two revision identifiers. Exact match (case-insensitive) always succeeds;
    /// when both are valid 7..40 character hex SHAs, a prefix match succeeds so a 7-12 char
    /// running SHA matches GitHub's 40-char deployment SHA.
    static func matches(_ lhs: String?, _ rhs: String?) -> Bool {
        guard let rawA = lhs, let rawB = rhs else { return false }
        let a = normalize(rawA).lowercased()
        let b = normalize(rawB).lowercased()
        guard !a.isEmpty, !b.isEmpty else { return false }
        if a == b { return true }
        if isHexSHA(a), isHexSHA(b) {
            return a.count <= b.count ? b.hasPrefix(a) : a.hasPrefix(b)
        }
        return false
    }

    /// Short display string for a revision (9 chars for hex SHAs >= 12 chars, otherwise verbatim).
    static func short(_ revision: String) -> String {
        let clean = normalize(revision)
        if isHexSHA(clean), clean.count >= 12 {
            return String(clean.prefix(9))
        }
        return clean
    }
}

// MARK: - GitHub Deployments (I-1, DEC-001)

/// Normalized state of a GitHub deployment status.
enum GitHubDeploymentStatusState: String, Codable, Equatable, Sendable {
    case queued
    case inProgress = "in_progress"
    case pending
    case success
    case failure
    case error
    case inactive
    case unknown

    init(githubState: String?) {
        switch (githubState ?? "").trimmingCharacters(in: .whitespacesAndNewlines).lowercased() {
        case "queued": self = .queued
        case "in_progress": self = .inProgress
        case "pending": self = .pending
        case "success": self = .success
        case "failure": self = .failure
        case "error": self = .error
        case "inactive": self = .inactive
        default: self = .unknown
        }
    }

    var displayTitle: String {
        switch self {
        case .queued: return "Queued"
        case .inProgress: return "In progress"
        case .pending: return "Pending"
        case .success: return "Success"
        case .failure: return "Failure"
        case .error: return "Error"
        case .inactive: return "Inactive"
        case .unknown: return "Unknown"
        }
    }

    var isInProgress: Bool {
        self == .inProgress || self == .queued || self == .pending
    }
}

/// One deployment object from GitHub's REST API (`GET /repos/{owner}/{repo}/deployments`).
struct GitHubDeploymentRecord: Codable, Equatable, Sendable {
    var id: Int64
    var sha: String
    var ref: String
    var environment: String
    var task: String = "deploy"
    var description: String = ""
    var createdAt: Date?
    var updatedAt: Date?
}

/// One deployment status object from GitHub's REST API (`GET /repos/{owner}/{repo}/deployments/{id}/statuses`).
struct GitHubDeploymentStatusRecord: Codable, Equatable, Sendable {
    var id: Int64
    var state: GitHubDeploymentStatusState
    var description: String = ""
    var environmentURL: String?
    var logURL: String?
    var createdAt: Date?
    var updatedAt: Date?
}

/// The selected GitHub deployment target for one configured environment (DEC-001).
struct GitHubDeploymentTarget: Codable, Equatable, Sendable {
    var deploymentID: Int64
    var sha: String
    var ref: String
    var environment: String
    var createdAt: Date?
    var status: GitHubDeploymentStatusState
    var statusDescription: String = ""
    var statusUpdatedAt: Date?
    var environmentURL: String?
    var logURL: String?
}

/// Outcome of resolving the latest registered GitHub deployment for one environment.
enum GitHubDeploymentResolution: Equatable, Sendable {
    case found(GitHubDeploymentTarget)
    case none(reason: String)
    case unavailable(reason: String)

    var target: GitHubDeploymentTarget? {
        if case .found(let target) = self { return target }
        return nil
    }

    var expectedRevision: String? {
        target?.sha
    }

    var status: GitHubDeploymentStatusState {
        target?.status ?? .unknown
    }

    var detail: String? {
        switch self {
        case .found: return nil
        case .none(let reason), .unavailable(let reason): return reason
        }
    }
}

/// Fetches the latest registered GitHub deployment for an environment (injected for deterministic tests).
protocol GitHubDeploymentFetching: Sendable {
    func fetchLatest(in root: URL, environment: String) async -> GitHubDeploymentResolution
}

struct GitHubCLIDeploymentFetcher: GitHubDeploymentFetching {
    func fetchLatest(in root: URL, environment: String) async -> GitHubDeploymentResolution {
        await GitHubDeploymentResolver.fetchLatest(in: root, environment: environment)
    }
}

/// Pure parsing, selection, and GitHub REST lookup for environment deployments (I-1, DEC-001).
enum GitHubDeploymentResolver {
    enum ParseError: Error, LocalizedError {
        case invalidJSON

        var errorDescription: String? { "Unexpected JSON response from GitHub deployments API." }
    }

    /// Parses RFC 3339 / ISO 8601 timestamps returned by GitHub (with or without fractional seconds).
    static func parseISO8601(_ text: String?) -> Date? {
        guard let raw = text?.trimmingCharacters(in: .whitespacesAndNewlines), !raw.isEmpty else { return nil }
        let withFractional = ISO8601DateFormatter()
        withFractional.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        if let parsed = withFractional.date(from: raw) { return parsed }
        let plain = ISO8601DateFormatter()
        plain.formatOptions = [.withInternetDateTime]
        return plain.date(from: raw)
    }

    static func parseDeploymentsJSON(_ text: String) throws -> [GitHubDeploymentRecord] {
        guard let data = text.data(using: .utf8),
              let rows = try JSONSerialization.jsonObject(with: data) as? [[String: Any]] else {
            throw ParseError.invalidJSON
        }
        return rows.compactMap { row in
            guard let id = int64Value(row["id"]) else { return nil }
            return GitHubDeploymentRecord(
                id: id,
                sha: (row["sha"] as? String ?? "").trimmingCharacters(in: .whitespacesAndNewlines),
                ref: (row["ref"] as? String ?? "").trimmingCharacters(in: .whitespacesAndNewlines),
                environment: (row["environment"] as? String ?? "").trimmingCharacters(in: .whitespacesAndNewlines),
                task: (row["task"] as? String ?? "deploy").trimmingCharacters(in: .whitespacesAndNewlines),
                description: (row["description"] as? String ?? "").trimmingCharacters(in: .whitespacesAndNewlines),
                createdAt: parseISO8601(row["created_at"] as? String),
                updatedAt: parseISO8601(row["updated_at"] as? String)
            )
        }
    }

    static func parseStatusesJSON(_ text: String) throws -> [GitHubDeploymentStatusRecord] {
        guard let data = text.data(using: .utf8),
              let rows = try JSONSerialization.jsonObject(with: data) as? [[String: Any]] else {
            throw ParseError.invalidJSON
        }
        return rows.compactMap { row in
            guard let id = int64Value(row["id"]) else { return nil }
            return GitHubDeploymentStatusRecord(
                id: id,
                state: GitHubDeploymentStatusState(githubState: row["state"] as? String),
                description: (row["description"] as? String ?? "").trimmingCharacters(in: .whitespacesAndNewlines),
                environmentURL: nonEmpty(row["environment_url"] as? String),
                logURL: nonEmpty(row["log_url"] as? String),
                createdAt: parseISO8601(row["created_at"] as? String),
                updatedAt: parseISO8601(row["updated_at"] as? String)
            )
        }
    }

    /// Selects the most recently **registered** GitHub deployment for `environment` (DEC-001).
    /// Orders strictly by registration time (`createdAt`) descending, then `id` descending — never by `updatedAt` —
    /// so GitHub status updates to older deployments leave the selected target unchanged (REQ-001 AC #6).
    /// Deployments for other environments are excluded (REQ-001 AC #5).
    static func selectLatestDeployment(from deployments: [GitHubDeploymentRecord], environment: String) -> GitHubDeploymentRecord? {
        let wanted = environment.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        guard !wanted.isEmpty else { return nil }
        let matching = deployments.filter {
            $0.environment.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() == wanted
        }
        return matching.max { lhs, rhs in
            let leftCreated = lhs.createdAt ?? .distantPast
            let rightCreated = rhs.createdAt ?? .distantPast
            if leftCreated != rightCreated { return leftCreated < rightCreated }
            return lhs.id < rhs.id
        }
    }

    /// Selects the newest status record for one deployment (by `createdAt`, breaking ties by `id`).
    static func selectLatestStatus(from statuses: [GitHubDeploymentStatusRecord]) -> GitHubDeploymentStatusRecord? {
        statuses.max { lhs, rhs in
            let leftCreated = lhs.createdAt ?? .distantPast
            let rightCreated = rhs.createdAt ?? .distantPast
            if leftCreated != rightCreated { return leftCreated < rightCreated }
            return lhs.id < rhs.id
        }
    }

    /// Resolves the expected revision and GitHub status from deployment and status records for `environment`.
    static func resolve(
        deployments: [GitHubDeploymentRecord],
        statusesByDeploymentID: [Int64: [GitHubDeploymentStatusRecord]],
        environment: String
    ) -> GitHubDeploymentResolution {
        let trimmedEnv = environment.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmedEnv.isEmpty else {
            return .none(reason: "No GitHub environment name is configured.")
        }
        guard let selected = selectLatestDeployment(from: deployments, environment: trimmedEnv) else {
            return .none(reason: "No GitHub deployment found for \(trimmedEnv).")
        }
        let sha = DeploymentRevision.normalize(selected.sha)
        guard !sha.isEmpty else {
            return .none(reason: "Latest GitHub deployment #\(selected.id) for \(trimmedEnv) has no revision.")
        }
        let latestStatus = selectLatestStatus(from: statusesByDeploymentID[selected.id] ?? [])
        let state = latestStatus?.state ?? .pending
        let statusDescription = latestStatus?.description ?? (latestStatus == nil ? "Registered (no status reported yet)" : "")
        let target = GitHubDeploymentTarget(
            deploymentID: selected.id,
            sha: sha,
            ref: selected.ref,
            environment: selected.environment,
            createdAt: selected.createdAt,
            status: state,
            statusDescription: statusDescription,
            statusUpdatedAt: latestStatus?.updatedAt ?? latestStatus?.createdAt,
            environmentURL: latestStatus?.environmentURL,
            logURL: latestStatus?.logURL
        )
        return .found(target)
    }

    /// Fetches the most recently registered GitHub deployment and its latest status via `gh api`.
    static func fetchLatest(in root: URL, environment: String, repoSlug: String? = nil) async -> GitHubDeploymentResolution {
        let trimmedEnv = environment.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmedEnv.isEmpty else {
            return .none(reason: "No GitHub environment name is configured.")
        }
        let slug: String
        if let provided = repoSlug?.trimmingCharacters(in: .whitespacesAndNewlines), !provided.isEmpty {
            slug = provided
        } else if let detected = await GitHubClient.detectRepos(root: root).first?.slug {
            slug = detected
        } else {
            return .unavailable(reason: "No GitHub repository detected for this project.")
        }

        let queryAllowed = CharacterSet.urlQueryAllowed.subtracting(CharacterSet(charactersIn: "&=?+#%"))
        let encodedEnv = trimmedEnv.addingPercentEncoding(withAllowedCharacters: queryAllowed) ?? trimmedEnv
        let deploymentsOutput = await GitHubClient.execute(
            ["api", "repos/\(slug)/deployments?environment=\(encodedEnv)&per_page=100"],
            in: root,
            timeout: 20
        )
        guard deploymentsOutput.status == 0 else {
            let reason = firstNonEmptyLine(deploymentsOutput.stderr) ?? "Could not query GitHub deployments."
            return .unavailable(reason: reason)
        }
        let deployments: [GitHubDeploymentRecord]
        do {
            deployments = try parseDeploymentsJSON(deploymentsOutput.stdout)
        } catch {
            return .unavailable(reason: error.localizedDescription)
        }

        guard let selected = selectLatestDeployment(from: deployments, environment: trimmedEnv) else {
            return .none(reason: "No GitHub deployment found for \(trimmedEnv).")
        }
        let sha = DeploymentRevision.normalize(selected.sha)
        guard !sha.isEmpty else {
            return .none(reason: "Latest GitHub deployment #\(selected.id) for \(trimmedEnv) has no revision.")
        }

        let statusesOutput = await GitHubClient.execute(
            ["api", "repos/\(slug)/deployments/\(selected.id)/statuses?per_page=30"],
            in: root,
            timeout: 20
        )
        if statusesOutput.status == 0, let parsedStatuses = try? parseStatusesJSON(statusesOutput.stdout) {
            return resolve(deployments: [selected], statusesByDeploymentID: [selected.id: parsedStatuses], environment: trimmedEnv)
        }
        // Keep the expected revision even when the statuses endpoint transiently fails; status is reported as unknown.
        let target = GitHubDeploymentTarget(
            deploymentID: selected.id,
            sha: sha,
            ref: selected.ref,
            environment: selected.environment,
            createdAt: selected.createdAt,
            status: .unknown,
            statusDescription: firstNonEmptyLine(statusesOutput.stderr) ?? "Deployment status unavailable."
        )
        return .found(target)
    }

    private static func int64Value(_ raw: Any?) -> Int64? {
        if let value = raw as? Int64 { return value }
        if let value = raw as? Int { return Int64(value) }
        if let value = raw as? NSNumber { return value.int64Value }
        return nil
    }

    private static func nonEmpty(_ text: String?) -> String? {
        guard let trimmed = text?.trimmingCharacters(in: .whitespacesAndNewlines), !trimmed.isEmpty else { return nil }
        return trimmed
    }

    private static func firstNonEmptyLine(_ text: String) -> String? {
        text.split(separator: "\n")
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .first { !$0.isEmpty }
            .map { String($0.prefix(200)) }
    }
}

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
        case .command:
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

        case .http:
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

        let candidate: String?
        if !trimmedPath.isEmpty {
            candidate = extractJSONPath(trimmedPath, from: trimmed)
        } else if trimmed.hasPrefix("{") || trimmed.hasPrefix("[") || trimmed.hasPrefix("\"") {
            candidate = extractDefaultJSONRevision(from: trimmed)
        } else if !trimmedPattern.isEmpty {
            candidate = trimmed
        } else {
            // Plain text response: reject HTML pages so an error page is not mistaken for a revision.
            let lower = trimmed.lowercased()
            if lower.hasPrefix("<!doctype") || lower.hasPrefix("<html") {
                return nil
            }
            candidate = firstLine(trimmed)
        }

        guard let value = candidate?.trimmingCharacters(in: .whitespacesAndNewlines), !value.isEmpty else {
            return nil
        }
        if trimmedPattern.isEmpty {
            return value
        }
        return applyRegex(trimmedPattern, to: value)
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

// MARK: - Smoke Checks (I-2, DEC-003)

/// Result of evaluating the owner-selected required smoke checks for one observation (DEC-003).
enum SmokeCheckOutcome: String, Codable, Equatable, Sendable {
    case pass = "Pass"
    case failed = "Failed"
    case unknown = "Unknown"
}

/// One check result captured in a single observation (never carried over from an earlier observation).
struct ObservedCheckResult: Codable, Equatable, Sendable {
    enum Status: String, Codable, Equatable, Sendable { case ok, fail, unknown }
    var id: String
    var status: Status
    var detail: String

    init(id: String, status: Status, detail: String = "") {
        self.id = id
        self.status = status
        self.detail = detail
    }

    init(_ result: SystemSnapshot.CheckResult) {
        self.id = result.id
        switch result.status {
        case .ok: self.status = .ok
        case .fail: self.status = .fail
        case .unknown: self.status = .unknown
        }
        self.detail = result.detail
    }
}

/// Detailed smoke-check evaluation for one observation (DEC-003, REQ-001 ACs #10–#15).
struct SmokeCheckEvaluation: Codable, Equatable, Sendable {
    var outcome: SmokeCheckOutcome
    var requiredCheckIDs: [String]
    var passedIDs: [String]
    var failedIDs: [String]
    var unavailableIDs: [String]
    var summary: String
}

/// Pure evaluator for owner-selected required smoke checks on one observation.
enum SmokeCheckEvaluator {
    /// Evaluates required smoke checks strictly from `currentResults` of this observation:
    /// - Empty required set -> `Unknown` (AC #13).
    /// - Any required check failed -> `Failed`, even if another required check is unavailable (AC #12).
    /// - No required check failed and at least one required check unavailable -> `Unknown` (AC #14).
    /// - Nonempty required set and every required check passed -> `Pass` (AC #11).
    /// - Checks outside `requiredCheckIDs` have no effect (AC #15).
    static func evaluate(
        requiredCheckIDs: [String],
        currentResults: [ObservedCheckResult],
        titlesByID: [String: String] = [:]
    ) -> SmokeCheckEvaluation {
        // Preserve order and deduplicate required IDs.
        var seen = Set<String>()
        let required = requiredCheckIDs.filter { !$0.isEmpty && seen.insert($0).inserted }

        guard !required.isEmpty else {
            return SmokeCheckEvaluation(
                outcome: .unknown,
                requiredCheckIDs: [],
                passedIDs: [],
                failedIDs: [],
                unavailableIDs: [],
                summary: "No required smoke checks selected."
            )
        }

        // Index only results from the current observation (latest entry wins if duplicated).
        var byID: [String: ObservedCheckResult] = [:]
        for result in currentResults {
            byID[result.id] = result
        }

        var passed: [String] = []
        var failed: [String] = []
        var unavailable: [String] = []

        for id in required {
            guard let result = byID[id] else {
                unavailable.append(id)
                continue
            }
            switch result.status {
            case .ok: passed.append(id)
            case .fail: failed.append(id)
            case .unknown: unavailable.append(id)
            }
        }

        func label(_ id: String) -> String {
            let title = (titlesByID[id] ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
            return title.isEmpty ? id : title
        }

        if !failed.isEmpty {
            let failedNames = failed.map(label).joined(separator: ", ")
            let suffix = unavailable.isEmpty ? "" : " (\(unavailable.count) unavailable)"
            return SmokeCheckEvaluation(
                outcome: .failed,
                requiredCheckIDs: required,
                passedIDs: passed,
                failedIDs: failed,
                unavailableIDs: unavailable,
                summary: "Required check\(failed.count == 1 ? "" : "s") failed: \(failedNames)\(suffix)."
            )
        }

        if !unavailable.isEmpty {
            let missingNames = unavailable.map(label).joined(separator: ", ")
            return SmokeCheckEvaluation(
                outcome: .unknown,
                requiredCheckIDs: required,
                passedIDs: passed,
                failedIDs: [],
                unavailableIDs: unavailable,
                summary: "Required check\(unavailable.count == 1 ? "" : "s") unavailable in current observation: \(missingNames)."
            )
        }

        return SmokeCheckEvaluation(
            outcome: .pass,
            requiredCheckIDs: required,
            passedIDs: passed,
            failedIDs: [],
            unavailableIDs: [],
            summary: "\(passed.count) of \(required.count) required smoke check\(required.count == 1 ? "" : "s") passed."
        )
    }
}

// MARK: - Environment Verification Observation & Persistence

/// Comparison between the expected revision (from GitHub Deployments) and observed running revision (from the version probe).
enum RevisionComparison: String, Codable, Equatable, Sendable {
    case matched
    case mismatch
    case unknownExpected
    case unknownObserved
    case unknownBoth

    static func compare(expected: String?, observed: String?) -> RevisionComparison {
        let exp = expected.map(DeploymentRevision.normalize).flatMap { $0.isEmpty ? nil : $0 }
        let obs = observed.map(DeploymentRevision.normalize).flatMap { $0.isEmpty ? nil : $0 }
        switch (exp, obs) {
        case (nil, nil): return .unknownBoth
        case (nil, _?): return .unknownExpected
        case (_?, nil): return .unknownObserved
        case (let e?, let o?):
            return DeploymentRevision.matches(e, o) ? .matched : .mismatch
        }
    }

    var displayTitle: String {
        switch self {
        case .matched: return "Matched"
        case .mismatch: return "Mismatch"
        case .unknownExpected, .unknownObserved, .unknownBoth: return "Unknown"
        }
    }
}

/// Complete, self-contained verification observation for one configured environment at a single point in time.
struct EnvironmentVerificationObservation: Codable, Equatable, Sendable {
    var id: UUID
    var environmentID: String
    var environmentName: String
    var githubEnvironment: String
    var observedAt: Date

    var expectedDeployment: GitHubDeploymentTarget?
    var expectedError: String?

    var observedRevision: String?
    var versionProbeOutcome: VersionProbeOutcome

    var requiredCheckIDs: [String]
    var checkResults: [ObservedCheckResult]
    var smokeCheck: SmokeCheckEvaluation

    var expectedRevision: String? { expectedDeployment?.sha }
    var deploymentStatus: GitHubDeploymentStatusState { expectedDeployment?.status ?? .unknown }
    var smokeCheckResult: SmokeCheckOutcome { smokeCheck.outcome }
    var comparison: RevisionComparison {
        RevisionComparison.compare(expected: expectedRevision, observed: observedRevision)
    }

    /// True when `target` names this environment by id, display name, or GitHub environment name (case-insensitive).
    func matchesEnvironment(_ target: String) -> Bool {
        let wanted = target.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        guard !wanted.isEmpty else { return false }
        let candidates = [environmentID, environmentName, githubEnvironment]
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() }
            .filter { !$0.isEmpty }
        return candidates.contains(wanted)
    }

    /// Builds a fresh observation from a GitHub deployment resolution, version probe outcome, and check results
    /// collected in THIS observation only.
    static func make(
        environment: DeploymentEnvironment,
        resolution: GitHubDeploymentResolution,
        probeOutcome: VersionProbeOutcome,
        currentCheckResults: [ObservedCheckResult],
        observedAt: Date = Date(),
        id: UUID = UUID()
    ) -> EnvironmentVerificationObservation {
        let titles = Dictionary(uniqueKeysWithValues: environment.checks.map { ($0.id, $0.title) })
        let required = environment.requiredSmokeCheckIDs
        let smoke = SmokeCheckEvaluator.evaluate(
            requiredCheckIDs: required,
            currentResults: currentCheckResults,
            titlesByID: titles
        )
        return EnvironmentVerificationObservation(
            id: id,
            environmentID: environment.id,
            environmentName: environment.name,
            githubEnvironment: environment.effectiveGitHubEnvironment,
            observedAt: observedAt,
            expectedDeployment: resolution.target,
            expectedError: resolution.detail,
            observedRevision: probeOutcome.revision,
            versionProbeOutcome: probeOutcome,
            requiredCheckIDs: required,
            checkResults: currentCheckResults,
            smokeCheck: smoke
        )
    }

    /// Re-evaluates the smoke check for this same observation when the owner edits the required-check selection,
    /// strictly using `checkResults` captured in this observation (never earlier observations).
    func reevaluatingSmokeChecks(for environment: DeploymentEnvironment) -> EnvironmentVerificationObservation {
        var copy = self
        copy.environmentName = environment.name
        copy.githubEnvironment = environment.effectiveGitHubEnvironment
        let titles = Dictionary(uniqueKeysWithValues: environment.checks.map { ($0.id, $0.title) })
        copy.requiredCheckIDs = environment.requiredSmokeCheckIDs
        copy.smokeCheck = SmokeCheckEvaluator.evaluate(
            requiredCheckIDs: copy.requiredCheckIDs,
            currentResults: copy.checkResults,
            titlesByID: titles
        )
        return copy
    }
}

/// Persisted latest environment verification observations per environment ID (`.dde/deployments-verification.json`).
struct DeploymentVerificationStateFile: Codable, Equatable, Sendable {
    var observations: [String: EnvironmentVerificationObservation] = [:]
}

enum DeploymentVerificationStore {
    private static let fileStore = SchemaVersionedStore<DeploymentVerificationStateFile>()

    static func fileURL(root: URL) -> URL {
        ProjectPaths.localFolder(root).appendingPathComponent("deployments-verification.json")
    }

    static func load(root: URL) -> [String: EnvironmentVerificationObservation] {
        let url = fileURL(root: root)
        return fileStore.load(from: url).value?.observations ?? [:]
    }

    static func save(_ observations: [String: EnvironmentVerificationObservation], root: URL) {
        let url = fileURL(root: root)
        do {
            try fileStore.save(DeploymentVerificationStateFile(observations: observations), to: url)
        } catch {
            AppLog.store.error("Could not save environment verification observations: \(error.localizedDescription)")
        }
    }
}
