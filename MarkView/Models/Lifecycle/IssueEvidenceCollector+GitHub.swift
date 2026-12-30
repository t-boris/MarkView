import Foundation

/// What the evidence collector reads from GitHub: the repository, the pull request of each commit, checks and releases.
extension IssueEvidenceCollector {
    // MARK: Repository

    /// The client of the project's GitHub repository, and what to report when the rules need GitHub and it cannot be read.
    static func connectGitHub(root: URL, enabled: Bool, needed: Bool) async -> (client: GitHubClient?, sources: [EvidenceSource]) {
        func missing(_ reason: String) -> [EvidenceSource] { needed ? [.unavailable("GitHub", reason)] : [] }
        guard enabled else { return (nil, missing("the GitHub integration is off, so required checks, pull requests or releases cannot be read")) }
        guard transport.available() else { return (nil, missing("the GitHub CLI (gh) is not installed")) }
        guard let repo = await transport.repos(root).first(where: { !$0.isUpstream }) else {
            return (nil, missing("this project has no GitHub remote"))
        }
        return (GitHubClient(root: root, repo: repo), [.available("GitHub")])
    }

    /// The files a commit changed, as GitHub lists them (against its first parent for a merge); nil when they cannot be read.
    /// GitHub lists at most 3000 files of a commit: a longer list may hide code behind documentation, so it counts as unreadable.
    static func changedPaths(of sha: String, client: GitHubClient) async -> [String]? {
        guard sha.range(of: #"^[0-9a-fA-F]{40}$"#, options: .regularExpression) != nil,
              client.repo.slug.range(of: #"^[A-Za-z0-9_.-]+/[A-Za-z0-9_.-]+$"#, options: .regularExpression) != nil else { return nil }
        let answer = await transport.execute(["api", "--paginate", "repos/\(client.repo.slug)/commits/\(sha)", "--jq", ".files[].filename"],
                                                in: client.root, timeout: 30)
        guard answer.status == 0 else { return nil }
        let paths = answer.stdout.split(whereSeparator: \.isNewline).map { String($0).trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }
        return paths.count < 3000 ? paths : nil
    }

    // MARK: Pull requests

    /// The merged pull request that brought a commit to the default branch, as GitHub answers.
    struct LandedPullRequest: Equatable, Sendable {
        var number: Int
        var body: String
    }

    /// Asks GitHub which merged pull request brought each commit, in bounded batches. The subject of a commit is not read: a merge
    /// carries whatever subject it was given (BUG-193), and a squash title may end in the number of an issue (BUG-104).
    static func landedPullRequests(of commits: [GitWorkLog.Commit], client: GitHubClient)
        async -> (byCommit: [String: LandedPullRequest], error: String?) {
        let pieces = client.repo.slug.split(separator: "/")
        guard pieces.count == 2, pieces.allSatisfy({ $0.range(of: #"^[A-Za-z0-9_.-]+$"#, options: .regularExpression) != nil }) else {
            return ([:], "the GitHub repository name is invalid")
        }
        let shas = commits.map(\.sha).filter { $0.range(of: #"^[0-9a-fA-F]{40}$"#, options: .regularExpression) != nil }
        var found: [String: LandedPullRequest] = [:]
        for start in stride(from: 0, to: shas.count, by: 40) {
            let batch = Array(shas[start..<min(start + 40, shas.count)])
            let fields = batch.enumerated().map { index, sha in
                "c\(index): object(oid: \"\(sha)\") { ... on Commit { associatedPullRequests(first: 5) { nodes { number body state mergeCommit { oid } } } } }"
            }.joined(separator: " ")
            let query = "query { repository(owner: \"\(pieces[0])\", name: \"\(pieces[1])\") { \(fields) } }"
            let result = await transport.execute(["api", "graphql", "-f", "query=" + query], in: client.root, timeout: 30)
            guard let landed = landedPullRequests(in: result, requested: batch) else {
                return (found, "the pull requests of the commits could not be read")
            }
            found.merge(landed) { first, _ in first }
        }
        return (found, nil)
    }

    /// The pull requests in the answer to a batch of `cN: object(oid:) { … associatedPullRequests … }` fields, by commit; nil when
    /// the answer cannot be trusted: no answer, a failed `gh`, any error in it (authentication, rate limit, a malformed query), no
    /// repository object or a requested field that is missing. That is a failed read, never a silent absence of work. A commit
    /// GitHub does not have (not pushed yet) answers null and a commit made straight on the branch answers an empty list: neither
    /// has a pull request. Of several merged pull requests, the one whose merge commit is the commit is taken.
    static func landedPullRequests(in result: GitHubClient.Output, requested: [String]) -> [String: LandedPullRequest]? {
        guard result.status == 0, let object = json(result.stdout), object["errors"] == nil,
              let data = object["data"] as? [String: Any], let repo = data["repository"] as? [String: Any] else { return nil }
        var found: [String: LandedPullRequest] = [:]
        for (index, sha) in requested.enumerated() {
            guard let answer = repo["c\(index)"] else { return nil }
            guard let commit = answer as? [String: Any],
                  let nodes = (commit["associatedPullRequests"] as? [String: Any])?["nodes"] as? [[String: Any]] else { continue }
            let merged = nodes.filter { $0["state"] as? String == "MERGED" && $0["number"] is Int }
            let landed = merged.first { (($0["mergeCommit"] as? [String: Any])?["oid"] as? String)?.lowercased() == sha.lowercased() } ?? merged.first
            if let landed, let number = landed["number"] as? Int {
                found[sha] = LandedPullRequest(number: number, body: landed["body"] as? String ?? "")
            }
        }
        return found
    }

    /// A merge commit drops the description of its pull request, which may be the only place that names the item.
    static func describedMatches(_ mainline: [GitWorkLog.Commit], landed: [String: LandedPullRequest], subject: Subject) -> [Match] {
        mainline.compactMap { commit in
            guard let pull = landed[commit.sha],
                  let association = association(in: WorkAssociationRules.deliveryDescription(pull.body), subject: subject) else { return nil }
            return Match(commit: commit, association: association)
        }
    }

    // MARK: Checks

    static func unit(for match: Match, root: URL, client: GitHubClient?, checksRequired: Bool) async -> WorkUnit {
        let commit = match.commit
        let paths: [String]? = commit.pathsUnknown ? nil : commit.paths
        // Without GitHub neither the pull request nor the checks of a commit are known.
        guard let client else {
            return WorkUnit(ref: .commit(commit.sha), headSHA: commit.sha, mergedAt: commit.date, changedPaths: paths,
                            checks: .unknown("GitHub is not available"), association: match.association,
                            pullRequestUnknown: "GitHub is not available")
        }
        var unread: String?
        switch match.landing {
        case .pullRequest(let number):
            return await pullRequestUnit(number, match: match, root: root, client: client, checksRequired: checksRequired)
        case .direct: unread = nil
        case .unknown(let reason): unread = reason
        }
        return WorkUnit(ref: .commit(commit.sha), headSHA: commit.sha, mergedAt: commit.date, changedPaths: paths,
                        checks: checksRequired ? await checks(of: commit.sha, client: client) : .noRuns(sha: commit.sha),
                        association: match.association, pullRequestUnknown: unread)
    }

    /// A pull request: its own head is judged; a repository that runs its workflows on push has none there, so the commit that
    /// landed on the default branch is judged instead.
    private static func pullRequestUnit(_ number: Int, match: Match, root: URL, client: GitHubClient, checksRequired: Bool) async -> WorkUnit {
        let commit = match.commit
        let view = await transport.execute(["pr", "view", String(number), "-R", client.repo.slug, "--json", "headRefOid,mergeCommit,mergedAt,state"],
                                           in: root, timeout: 30)
        var head = commit.sha
        var landed = commit.sha
        var verified = false
        if view.status == 0, let object = json(view.stdout) {
            head = object["headRefOid"] as? String ?? commit.sha
            landed = (object["mergeCommit"] as? [String: Any])?["oid"] as? String ?? commit.sha
            verified = (object["state"] as? String)?.uppercased() == "MERGED" && object["mergedAt"] is String
        }
        var state: CheckState = checksRequired ? await checks(of: head, client: client) : .noRuns(sha: head)
        var judged = head
        if checksRequired, case .noRuns = state, landed != head {
            state = await checks(of: landed, client: client)
            judged = landed
        }
        return WorkUnit(ref: .pullRequest(number), headSHA: judged, mergedAt: commit.date,
                        changedPaths: commit.pathsUnknown ? nil : commit.paths, checks: state,
                        association: match.association, landedSHA: landed, pullRequestVerified: verified)
    }

    private static func checks(of sha: String, client: GitHubClient) async -> CheckState {
        let runs = await transport.execute(["run", "list", "-R", client.repo.slug, "--commit", sha, "-L", "100", "--json", "status,conclusion"],
                                              in: client.root, timeout: 30)
        guard runs.status == 0 else { return .unknown("gh run list failed") }
        return RunsVerdict.state(runsJSON: Data(runs.stdout.utf8), sha: sha)
    }

    // MARK: Releases

    private static let releaseLimit = 30
    private static let releaseChecks = 6

    private struct PublishedRelease {
        var tag: String
        var publishedAt: Date
    }

    static func releaseStates(of work: [WorkUnit], client: GitHubClient?, root: URL) async -> [WorkRef: ReleaseState] {
        let codeUnits = work.filter { !$0.isDocumentationOnly && $0.mergedAt != nil && $0.association == .explicit }
        let all = await publishedReleases(client: client)
        var releases: [WorkRef: ReleaseState] = [:]
        for item in codeUnits {
            releases[item.ref] = await release(containing: item, among: all, client: client, root: root)
        }
        return releases
    }

    private static func publishedReleases(client: GitHubClient?) async -> [PublishedRelease]? {
        guard let client else { return nil }
        let list = await transport.execute(["release", "list", "-R", client.repo.slug, "-L", String(releaseLimit), "--json", "tagName,publishedAt,isDraft"],
                                              in: client.root, timeout: 30)
        guard list.status == 0, let rows = try? JSONSerialization.jsonObject(with: Data(list.stdout.utf8)) as? [[String: Any]] else { return nil }
        var out: [PublishedRelease] = []
        for row in rows where row["isDraft"] as? Bool != true {
            guard let tag = row["tagName"] as? String, let stamp = row["publishedAt"] as? String, let date = GitWorkLog.parseDate(stamp) else { continue }
            out.append(PublishedRelease(tag: tag, publishedAt: date))
        }
        return out.sorted { $0.publishedAt < $1.publishedAt }
    }

    /// The first published release made after the unit landed whose commit contains it; pending when none does.
    private static func release(containing unit: WorkUnit, among releases: [PublishedRelease]?, client: GitHubClient?, root: URL) async -> ReleaseState {
        guard let client, let releases else { return .unknown("the releases of GitHub could not be read") }
        let landed = unit.mergedAt ?? .distantFuture
        let candidates = releases.filter { $0.publishedAt >= landed }.prefix(releaseChecks)
        if candidates.isEmpty { return .pending }
        let sha = unit.landedSHA ?? unit.ref.commitSHA ?? unit.headSHA
        var unreadable = false
        for candidate in candidates {
            let compare = await transport.execute(["api", "repos/\(client.repo.slug)/compare/\(sha)...\(candidate.tag)", "--jq", ".status"],
                                                     in: root, timeout: 30)
            guard compare.status == 0 else { unreadable = true; continue }
            let status = compare.stdout.trimmingCharacters(in: .whitespacesAndNewlines)
            if status == "ahead" || status == "identical" { return .delivered(tag: candidate.tag) }
        }
        return unreadable ? .unknown("a release could not be compared with the work") : .pending
    }
}

private extension WorkRef {
    var commitSHA: String? {
        if case .commit(let sha) = self { return sha }
        return nil
    }
}
