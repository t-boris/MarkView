import Foundation

extension GitHubClient {
    // MARK: Pull requests

    enum PRFilter: String, CaseIterable, Sendable { case all = "All", mine = "Mine", reviewRequested = "Review requested" }

    func pullRequests(state: String, filter: PRFilter) async throws -> [GHPullRequest] {
        var args = ["pr", "list"] + r + ["--state", state, "--limit", "100", "--json", GHPullRequest.listFields]
        switch filter {
        case .all: break
        case .mine: args += ["--author", "@me"]
        case .reviewRequested: args += ["--search", "review-requested:@me"]
        }
        return try await decode([GHPullRequest].self, args)
    }

    func pullRequest(_ number: Int) async throws -> GHPullRequest {
        try await decode(GHPullRequest.self, ["pr", "view", String(number)] + r
            + ["--json", GHPullRequest.listFields + ",mergeable,headRefOid"])
    }

    /// The pull request's description and its whole conversation — comments, reviews and code
    /// comments — as GitHub renders them, oldest first.
    func pullRequestHTML(_ number: Int) async throws -> GHIssueHTML {
        let accept = ["-H", "Accept: application/vnd.github.full+json"]
        let body = try await gh(["api", "repos/\(repo.slug)/pulls/\(number)"] + accept + ["-q", ".body_html // \"\""])
        @Sendable func entries(_ path: String, _ shape: String) async throws -> [GHIssueHTML.Comment] {
            let lines = try await gh(["api", "repos/\(repo.slug)/\(path)?per_page=100", "--paginate"] + accept + ["-q", shape])
            return Self.renderedComments(lines)
        }
        let user = "author: .user.login, avatar: .user.avatar_url"
        async let comments = entries("issues/\(number)/comments",
            ".[] | {\(user), createdAt: .created_at, html: (.body_html // \"\")}")
        // A review without text only groups its code comments, which are listed on their own.
        async let reviews = entries("pulls/\(number)/reviews",
            ".[] | select(.state != \"PENDING\" and (.state != \"COMMENTED\" or ((.body // \"\") != \"\"))) | {\(user), createdAt: .submitted_at, label: .state, html: (.body_html // \"\")}")
        async let code = entries("pulls/\(number)/comments",
            ".[] | {\(user), createdAt: .created_at, label: (.path + \":\" + ((.line // .original_line // 0) | tostring)), html: (.body_html // \"\")}")
        let all = try await comments + reviews + code
        return GHIssueHTML(body: body.trimmingCharacters(in: .newlines),
                           comments: all.sorted { ($0.createdAt ?? "") < ($1.createdAt ?? "") })
    }

    /// Check the pull request out into the working copy (`gh pr checkout`).
    func checkout(_ number: Int) async throws {
        try await gh(["pr", "checkout", String(number)] + r)
    }

    /// approve | request-changes | comment
    func review(_ number: Int, action: String, body: String) async throws {
        guard ["approve", "request-changes", "comment"].contains(action) else { throw GitHubError(message: "Unknown review action.") }
        var args = ["pr", "review", String(number)] + r + ["--" + action]
        if !body.isEmpty { args += ["--body", body] }
        try await gh(args)
    }

    /// merge | squash | rebase
    static let mergeMethods: Set<String> = ["merge", "squash", "rebase"]

    func merge(_ number: Int, method: String) async throws {
        guard Self.mergeMethods.contains(method) else { throw GitHubError(message: "Unknown merge method \(method).") }
        try await gh(["pr", "merge", String(number)] + r + ["--" + method])
    }

    func closePR(_ number: Int) async throws {
        try await gh(["pr", "close", String(number)] + r)
    }

    func commentPR(_ number: Int, body: String) async throws {
        try await gh(["pr", "comment", String(number)] + r + ["--body", body])
    }

    /// A review comment on one line of the pull request's new code.
    func lineComment(_ number: Int, commit: String, path: String, line: Int, body: String) async throws {
        try await gh(["api", "repos/\(repo.slug)/pulls/\(number)/comments", "-X", "POST",
                      "-f", "body=\(body)", "-f", "commit_id=\(commit)", "-f", "path=\(path)",
                      "-F", "line=\(line)", "-f", "side=RIGHT"])
    }

    /// Open a pull request from `head` (already pushed); returns its URL.
    func createPR(title: String, body: String, base: String, head: String, draft: Bool) async throws -> String {
        var args = ["pr", "create"] + r + ["--title", title, "--body", body, "--base", base, "--head", head]
        if draft { args.append("--draft") }
        return try await gh(args).trimmingCharacters(in: .whitespacesAndNewlines)
    }
}
