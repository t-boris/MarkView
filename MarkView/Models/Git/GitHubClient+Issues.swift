import Foundation

extension GitHubClient {
    // MARK: Issues

    enum IssueFilter: String, CaseIterable, Sendable { case all = "All", assigned = "Assigned to me", created = "Created by me" }

    func issues(state: String, filter: IssueFilter, search: String = "") async throws -> [GHIssue] {
        var args = ["issue", "list"] + r + ["--state", state, "--limit", "100", "--json", GHIssue.listFields]
        if !search.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty { args += ["--search", search] }
        switch filter {
        case .all: break
        case .assigned: args += ["--assignee", "@me"]
        case .created: args += ["--author", "@me"]
        }
        return try await decode([GHIssue].self, args)
    }

    func issue(_ number: Int) async throws -> GHIssue {
        try await decode(GHIssue.self, ["issue", "view", String(number)] + r + ["--json", GHIssue.viewFields])
    }

    /// The issue's text and comments as GitHub renders them (HTML, sanitized by GitHub; image
    /// links are signed for a few minutes, so private repositories' images load too).
    func issueHTML(_ number: Int) async throws -> GHIssueHTML {
        let accept = ["-H", "Accept: application/vnd.github.full+json"]
        let body = try await gh(["api", "repos/\(repo.slug)/issues/\(number)"] + accept + ["-q", ".body_html // \"\""])
        // One JSON object per line, all pages.
        let lines = try await gh(["api", "repos/\(repo.slug)/issues/\(number)/comments?per_page=100", "--paginate"] + accept
            + ["-q", ".[] | {author: .user.login, avatar: .user.avatar_url, createdAt: .created_at, html: (.body_html // \"\")}"])
        return GHIssueHTML(body: body.trimmingCharacters(in: .newlines), comments: Self.renderedComments(lines))
    }

    func commentIssue(_ number: Int, body: String) async throws {
        try await gh(["issue", "comment", String(number)] + r + ["--body", body])
    }

    func setIssueOpen(_ number: Int, open: Bool) async throws {
        try await gh(["issue", open ? "reopen" : "close", String(number)] + r)
    }

    func editIssueContent(_ number: Int, title: String, body: String) async throws {
        try await gh(["issue", "edit", String(number)] + r + ["--title", title, "--body", body])
    }

    /// Add or remove labels and assignees.
    func editIssue(_ number: Int, addLabels: [String] = [], removeLabels: [String] = [],
                   addAssignees: [String] = [], removeAssignees: [String] = []) async throws {
        var args = ["issue", "edit", String(number)] + r
        for label in addLabels { args += ["--add-label", label] }
        for label in removeLabels { args += ["--remove-label", label] }
        for user in addAssignees { args += ["--add-assignee", user] }
        for user in removeAssignees { args += ["--remove-assignee", user] }
        try await gh(args)
    }

    /// Create an issue; returns its URL.
    func createIssue(title: String, body: String, labels: [String] = []) async throws -> String {
        var args = ["issue", "create"] + r + ["--title", title, "--body", body]
        for label in labels { args += ["--label", label] }
        return try await gh(args).trimmingCharacters(in: .whitespacesAndNewlines)
    }

    func labels() async throws -> [GHLabel] {
        try await decode([GHLabel].self, ["label", "list"] + r + ["--limit", "200", "--json", "name,color"])
    }

    /// People issues can be assigned to.
    func assignableUsers() async throws -> [String] {
        let text = try await gh(["api", "repos/\(repo.slug)/assignees", "--paginate", "--jq", ".[].login"])
        return text.split(separator: "\n").map(String.init)
    }
}
