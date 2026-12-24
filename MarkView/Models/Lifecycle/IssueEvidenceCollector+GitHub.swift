import Foundation

/// What the evidence collector reads from GitHub: the repository, pull request descriptions, checks and releases.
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

    /// Read PR descriptions in bounded batches: a merge commit drops the description even when it has the association.
    static func pullRequestMatches(_ mainline: [GitWorkLog.Commit], subject: Subject, client: GitHubClient)
        async -> (matches: [Match], error: String?) {
        let pieces = client.repo.slug.split(separator: "/")
        guard pieces.count == 2, pieces.allSatisfy({ $0.range(of: #"^[A-Za-z0-9_.-]+$"#, options: .regularExpression) != nil }) else {
            return ([], "the GitHub repository name is invalid")
        }
        let candidates = mainline.compactMap { commit -> (GitWorkLog.Commit, Int)? in
            pullRequest(in: commit.message).map { (commit, $0) }
        }
        var found: [Match] = []
        for start in stride(from: 0, to: candidates.count, by: 40) {
            let batch = Array(candidates[start..<min(start + 40, candidates.count)])
            let fields = batch.map { "p\($0.1): pullRequest(number: \($0.1)) { body }" }.joined(separator: " ")
            let query = "query { repository(owner: \"\(pieces[0])\", name: \"\(pieces[1])\") { \(fields) } }"
            let result = await transport.execute(["api", "graphql", "-f", "query=" + query], in: client.root, timeout: 30)
            guard let bodies = pullRequestBodies(in: result, requested: batch.map(\.1)) else {
                return (found, "pull request descriptions could not be read")
            }
            for (commit, number) in batch {
                // A squash title can end in an issue number rather than a pull request number: it has no description here.
                guard let body = bodies[number] else { continue }
                if let association = association(in: WorkAssociationRules.deliveryDescription(body), subject: subject) {
                    found.append(Match(commit: commit, association: association, pullRequest: number))
                }
            }
        }
        return (found, nil)
    }

    /// The descriptions in the answer to a batch of `pN: pullRequest(number: N) { body }` fields, by number; nil when the
    /// answer cannot be trusted. A number that names an issue (a squash title ends in the issue it closes) or a deleted pull
    /// request makes GitHub answer NOT_FOUND for its field alone and `gh` exit with 1, although every other field has its
    /// data (BUG-104): such a field has no description and is skipped. No answer, no repository object, an error that is
    /// not NOT_FOUND on a requested field (authentication, rate limit, a malformed query), or a failed `gh` without errors
    /// in the answer is a failed read, never a silent absence of work.
    static func pullRequestBodies(in result: GitHubClient.Output, requested: [Int]) -> [Int: String]? {
        guard let object = json(result.stdout), let data = object["data"] as? [String: Any],
              let repo = data["repository"] as? [String: Any] else { return nil }
        let fields = Set(requested.map { "p\($0)" })
        var errors: [[String: Any]] = []
        if let raw = object["errors"] {
            guard let list = raw as? [[String: Any]] else { return nil }
            errors = list
        }
        guard errors.isEmpty ? result.status == 0 : errors.allSatisfy({ error in
            guard error["type"] as? String == "NOT_FOUND", let path = error["path"] as? [Any], path.count == 2,
                  path[0] as? String == "repository", let field = path[1] as? String else { return false }
            return fields.contains(field)
        }) else { return nil }
        var bodies: [Int: String] = [:]
        for number in requested {
            if let pr = repo["p\(number)"] as? [String: Any], let body = pr["body"] as? String { bodies[number] = body }
        }
        return bodies
    }

    // MARK: Checks

    static func unit(for match: Match, root: URL, client: GitHubClient?, checksRequired: Bool) async -> WorkUnit {
        let commit = match.commit
        let paths: [String]? = commit.pathsUnknown ? nil : commit.paths
        guard let client else {
            return WorkUnit(ref: match.pullRequest.map(WorkRef.pullRequest) ?? .commit(commit.sha), headSHA: commit.sha, mergedAt: commit.date,
                            changedPaths: paths, checks: .unknown("GitHub is not available"), association: match.association)
        }
        if let number = match.pullRequest {
            return await pullRequestUnit(number, match: match, root: root, client: client, checksRequired: checksRequired)
        }
        return WorkUnit(ref: .commit(commit.sha), headSHA: commit.sha, mergedAt: commit.date, changedPaths: paths,
                        checks: checksRequired ? await checks(of: commit.sha, client: client) : .noRuns(sha: commit.sha), association: match.association)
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
