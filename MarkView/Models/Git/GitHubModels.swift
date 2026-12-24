import Foundation
import os

// MARK: - Models (the JSON `gh` prints)

struct GHUser: Codable, Hashable, Sendable {
    let login: String
}

struct GHLabel: Codable, Hashable, Sendable {
    let name: String
    var color: String?
}

struct GHComment: Codable, Hashable, Sendable {
    var author: GHUser?
    var body: String
    var createdAt: String?
}

/// A check on a pull request: a check run (status/conclusion) or a commit status (state).
struct GHCheck: Codable, Hashable, Sendable {
    var name: String?
    var context: String?
    var status: String?
    var conclusion: String?
    var state: String?

    var title: String { name ?? context ?? "check" }

    var outcome: GHOutcome {
        if let state {  // commit status
            switch state.uppercased() {
            case "SUCCESS": return .success
            case "PENDING", "EXPECTED": return .running
            default: return .failure
            }
        }
        if (status ?? "").uppercased() != "COMPLETED" { return .running }
        return GHOutcome(conclusion: conclusion)
    }
}

/// How something ended (or that it has not yet).
enum GHOutcome: Sendable {
    case success, failure, running, neutral

    init(conclusion: String?) {
        switch (conclusion ?? "").lowercased() {
        case "success": self = .success
        case "failure", "timed_out", "startup_failure", "action_required": self = .failure
        case "": self = .running
        default: self = .neutral  // cancelled, skipped, neutral, stale
        }
    }

    init(status: String?, conclusion: String?) {
        if (status ?? "").lowercased() != "completed" { self = .running } else { self.init(conclusion: conclusion) }
    }
}

struct GHPullRequest: Codable, Identifiable, Hashable, Sendable {
    var id: Int { number }
    let number: Int
    var title: String
    var author: GHUser?
    var headRefName: String
    var baseRefName: String
    var state: String
    var isDraft: Bool?
    var url: String
    var createdAt: String?
    var updatedAt: String?
    var reviewDecision: String?
    var statusCheckRollup: [GHCheck]?
    var comments: [GHComment]?
    var mergeable: String?
    var headRefOid: String?

    static let listFields = "number,title,author,headRefName,baseRefName,state,isDraft,url,createdAt,updatedAt,reviewDecision,statusCheckRollup,comments"

    var checks: [GHCheck] { statusCheckRollup ?? [] }
    var passedChecks: Int { checks.filter { $0.outcome == .success }.count }

    /// Worst outcome of the checks, nil without checks.
    var checksOutcome: GHOutcome? {
        guard !checks.isEmpty else { return nil }
        if checks.contains(where: { $0.outcome == .failure }) { return .failure }
        if checks.contains(where: { $0.outcome == .running }) { return .running }
        return .success
    }
}

struct GHIssue: Codable, Identifiable, Hashable, Sendable {
    var id: Int { number }
    let number: Int
    var title: String
    var state: String
    var author: GHUser?
    var labels: [GHLabel]?
    var assignees: [GHUser]?
    var createdAt: String?
    var updatedAt: String?
    var comments: [GHComment]?
    var url: String
    var body: String?

    static let listFields = "number,title,state,author,labels,assignees,createdAt,updatedAt,comments,url"
    static let viewFields = listFields + ",body"

    var isOpen: Bool { state.uppercased() == "OPEN" }
}

/// An issue's text and comments as HTML rendered by GitHub.
struct GHIssueHTML: Sendable {
    struct Comment: Codable, Hashable, Sendable {
        var author: String?
        var avatar: String?
        var createdAt: String?
        var html: String
        /// What a pull request entry is: a review verdict or the file and line of a code comment.
        var label: String?
    }
    var body: String
    var comments: [Comment]
}

struct GHRun: Codable, Identifiable, Hashable, Sendable {
    var id: Int { databaseId }
    let databaseId: Int
    var number: Int
    var name: String?
    var displayTitle: String
    var workflowName: String
    var workflowDatabaseId: Int?
    var status: String
    var conclusion: String?
    var headBranch: String
    var event: String
    var createdAt: String
    var startedAt: String?
    var updatedAt: String?
    var url: String
    var attempt: Int?

    static let fields = "databaseId,number,name,displayTitle,workflowName,workflowDatabaseId,status,conclusion,headBranch,event,createdAt,startedAt,updatedAt,url,attempt"

    var outcome: GHOutcome { GHOutcome(status: status, conclusion: conclusion) }
    var isActive: Bool { outcome == .running }

    /// Seconds the run took (or has taken so far).
    var duration: TimeInterval? {
        guard let start = GHDate.parse(startedAt ?? createdAt) else { return nil }
        let end = isActive ? Date() : (GHDate.parse(updatedAt) ?? Date())
        return max(0, end.timeIntervalSince(start))
    }
}

struct GHStep: Codable, Hashable, Sendable {
    var name: String
    var number: Int
    var status: String
    var conclusion: String?
    var startedAt: String?
    var completedAt: String?

    var outcome: GHOutcome { GHOutcome(status: status, conclusion: conclusion) }
    var duration: TimeInterval? { GHDate.span(startedAt, completedAt, running: outcome == .running) }
}

struct GHJob: Codable, Identifiable, Hashable, Sendable {
    var id: Int { databaseId }
    let databaseId: Int
    var name: String
    var status: String
    var conclusion: String?
    var startedAt: String?
    var completedAt: String?
    var url: String?
    var steps: [GHStep]?

    var outcome: GHOutcome { GHOutcome(status: status, conclusion: conclusion) }
    var duration: TimeInterval? { GHDate.span(startedAt, completedAt, running: outcome == .running) }
}

struct GHWorkflow: Codable, Identifiable, Hashable, Sendable {
    let id: Int
    var name: String
    var path: String
    var state: String
}

/// One `workflow_dispatch` input, read from the workflow file.
struct GHWorkflowInput: Hashable, Sendable {
    var name: String
    var description: String?
    var required: Bool
    var defaultValue: String?
    /// string | boolean | choice | number | environment
    var type: String
    var options: [String]
}

/// Dates as `gh` prints them (ISO 8601; the zero date for "not yet").
enum GHDate {
    // The formatters never leave their locks, so independent GitHub requests can parse dates concurrently.
    private static let formatter: OSAllocatedUnfairLock<ISO8601DateFormatter> = {
        let f = ISO8601DateFormatter()
        f.formatOptions = [.withInternetDateTime]
        return OSAllocatedUnfairLock(uncheckedState: f)
    }()
    private static let fractional: OSAllocatedUnfairLock<ISO8601DateFormatter> = {
        let f = ISO8601DateFormatter()
        f.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        return OSAllocatedUnfairLock(uncheckedState: f)
    }()

    static func parse(_ text: String?) -> Date? {
        guard let text, !text.isEmpty, !text.hasPrefix("0001-") else { return nil }
        return formatter.withLock { $0.date(from: text) } ?? fractional.withLock { $0.date(from: text) }
    }

    static func span(_ start: String?, _ end: String?, running: Bool) -> TimeInterval? {
        guard let from = parse(start) else { return nil }
        let to = parse(end) ?? (running ? Date() : nil)
        return to.map { max(0, $0.timeIntervalSince(from)) }
    }

    /// "4:12", "1:02:40"
    static func duration(_ seconds: TimeInterval?) -> String {
        guard let seconds else { return "" }
        let total = Int(seconds.rounded())
        let h = total / 3600, m = (total % 3600) / 60, s = total % 60
        return h > 0 ? String(format: "%d:%02d:%02d", h, m, s) : String(format: "%d:%02d", m, s)
    }

    /// "5m ago", "2h ago", "3d ago"
    static func ago(_ text: String?) -> String {
        guard let date = parse(text) else { return "" }
        let seconds = Int(Date().timeIntervalSince(date))
        switch seconds {
        case ..<60: return "now"
        case ..<3600: return "\(seconds / 60)m ago"
        case ..<86_400: return "\(seconds / 3600)h ago"
        case ..<2_592_000: return "\(seconds / 86_400)d ago"
        default: return "\(seconds / 2_592_000)mo ago"
        }
    }
}
