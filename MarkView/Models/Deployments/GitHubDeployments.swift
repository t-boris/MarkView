import Foundation
#if canImport(MarkViewCore)
import MarkViewCore
#endif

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
        guard let slug = await repositorySlug(in: root, provided: repoSlug) else {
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
        guard !DeploymentRevision.normalize(selected.sha).isEmpty else {
            return .none(reason: "Latest GitHub deployment #\(selected.id) for \(trimmedEnv) has no revision.")
        }
        return await statusResolution(of: selected, slug: slug, environment: trimmedEnv, in: root)
    }

    private static func repositorySlug(in root: URL, provided: String?) async -> String? {
        if let provided = provided?.trimmingCharacters(in: .whitespacesAndNewlines), !provided.isEmpty { return provided }
        return await GitHubClient.detectRepos(root: root).first?.slug
    }

    /// The newest status of the selected deployment, asked from GitHub.
    private static func statusResolution(of selected: GitHubDeploymentRecord, slug: String, environment: String, in root: URL) async -> GitHubDeploymentResolution {
        let statusesOutput = await GitHubClient.execute(
            ["api", "repos/\(slug)/deployments/\(selected.id)/statuses?per_page=30"],
            in: root,
            timeout: 20
        )
        if statusesOutput.status == 0, let parsedStatuses = try? parseStatusesJSON(statusesOutput.stdout) {
            return resolve(deployments: [selected], statusesByDeploymentID: [selected.id: parsedStatuses], environment: environment)
        }
        // Keep the expected revision even when the statuses endpoint transiently fails; status is reported as unknown.
        let target = GitHubDeploymentTarget(
            deploymentID: selected.id,
            sha: DeploymentRevision.normalize(selected.sha),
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
