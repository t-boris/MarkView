import Foundation

/// Reads the delivery of a managed run's branch from git and GitHub (`CockpitDeliveryEvidence`): before a run starts or resumes, and
/// before each scheduled delivery action, so a step whose result exists already is not repeated (REQ-002, REQ-003). Every command
/// runs through `GitHubClient.execute` (`Subprocess`), off the main thread, never prompts, and has a timeout; a command that fails
/// leaves its part unknown rather than guessed.
enum CockpitDeliveryProbe {
    /// One checkout returned by `git worktree list --porcelain`.
    struct WorktreeEntry: Equatable, Sendable {
        var path: String
        var head: String?
        var branch: String?
        var isDetached: Bool = false
    }

    /// Parses `git worktree list --porcelain` without touching the filesystem.
    static func parseWorktrees(_ porcelain: String) -> [WorktreeEntry] {
        var entries: [WorktreeEntry] = []
        var current: WorktreeEntry?
        func flush() {
            if let entry = current, !entry.path.isEmpty { entries.append(entry) }
            current = nil
        }
        for rawLine in porcelain.split(separator: "\n", omittingEmptySubsequences: false) {
            let line = rawLine.trimmingCharacters(in: .whitespacesAndNewlines)
            if line.isEmpty { flush(); continue }
            if line.hasPrefix("worktree ") {
                flush()
                current = WorktreeEntry(path: String(line.dropFirst("worktree ".count)).trimmingCharacters(in: .whitespaces))
            } else if line.hasPrefix("HEAD "), var entry = current {
                entry.head = String(line.dropFirst("HEAD ".count)).trimmingCharacters(in: .whitespaces)
                current = entry
            } else if line.hasPrefix("branch "), var entry = current {
                let ref = String(line.dropFirst("branch ".count)).trimmingCharacters(in: .whitespaces)
                entry.branch = ref.hasPrefix("refs/heads/") ? String(ref.dropFirst("refs/heads/".count)) : ref
                current = entry
            } else if line == "detached", var entry = current {
                entry.isDetached = true
                current = entry
            }
        }
        flush()
        return entries
    }

    /// Resolves which checkout should be probed for `branch` (REQ-004 AC #1):
    /// prefers an explicitly approved worktree path when present on disk, then a linked worktree currently checked out
    /// on `branch`, and only falls back to `root` when no matching worktree exists.
    static func resolveCheckout(root: URL, branch: String, approvedWorktreePath: String? = nil) async -> URL {
        let fm = FileManager.default
        if let approved = approvedWorktreePath?.trimmingCharacters(in: .whitespacesAndNewlines), !approved.isEmpty {
            var isDir: ObjCBool = false
            if fm.fileExists(atPath: approved, isDirectory: &isDir), isDir.boolValue {
                return URL(fileURLWithPath: approved).standardizedFileURL
            }
        }
        let listed = await GitHubClient.execute(["worktree", "list", "--porcelain"], in: root, git: true, timeout: 15)
        if listed.status == 0 {
            let entries = parseWorktrees(listed.stdout)
            if let matched = entries.first(where: { $0.branch == branch }) {
                var isDir: ObjCBool = false
                if fm.fileExists(atPath: matched.path, isDirectory: &isDir), isDir.boolValue {
                    return URL(fileURLWithPath: matched.path).standardizedFileURL
                }
            }
        }
        return root.standardizedFileURL
    }

    /// The checkout's current commit, or nil outside a git repository. When `branch` or `worktreePath` is given,
    /// resolves the matching worktree so a different branch in the main checkout does not skew evidence.
    static func head(root: URL, branch: String? = nil, worktreePath: String? = nil) async -> String? {
        let target: URL
        if let branch, !branch.isEmpty {
            target = await resolveCheckout(root: root, branch: branch, approvedWorktreePath: worktreePath)
        } else if let worktreePath, !worktreePath.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            target = URL(fileURLWithPath: worktreePath).standardizedFileURL
        } else {
            target = root
        }
        let head = await GitHubClient.execute(["rev-parse", "HEAD"], in: target, git: true, timeout: 15)
        let value = head.stdout.trimmingCharacters(in: .whitespacesAndNewlines)
        return head.status == 0 && !value.isEmpty ? value : nil
    }

    /// Whether a list of changed paths touches only the project's records: every path lies in one of `folders`.
    static func isRecordOnly(_ paths: [String], folders: [String]) -> Bool {
        let prefixes = folders.map { $0.hasSuffix("/") ? $0 : $0 + "/" }
        return paths.allSatisfy { path in prefixes.contains { path.hasPrefix($0) } }
    }

    /// The folders that hold the records MarkView and the agents keep beside the code: the features (the parent of the run's feature
    /// folder) and the bugs. A commit that changes only them does not change what a review or a test examined.
    static func recordFolders(feature: CockpitFeatureContext) -> [String] {
        let features = (feature.folder as NSString).deletingLastPathComponent
        return [features.isEmpty ? feature.folder : features, "docs/bugs"]
    }

    /// The revisions among `candidates` whose difference from the checkout's `head` lies only in the project's records. A revision
    /// git cannot compare is left out, so its evidence does not count.
    static func sameSource(as head: String?, candidates: Set<String>, feature: CockpitFeatureContext, checkout: URL) async -> Set<String> {
        guard let head, !head.isEmpty else { return [] }
        let folders = recordFolders(feature: feature)
        var same: Set<String> = []
        for revision in candidates.sorted() where revision != head {
            let diff = await GitHubClient.execute(["diff", "--name-only", revision, head], in: checkout, git: true, timeout: 20)
            guard diff.status == 0 else { continue }
            let paths = diff.stdout.split(separator: "\n").map { String($0).trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }
            if isRecordOnly(paths, folders: folders) { same.insert(revision) }
        }
        return same
    }

    /// `probe`, with the revisions of the run's own evidence compared against the checkout (`sameSourceAsHead`).
    static func probe(root: URL, feature: CockpitFeatureContext, managed: CockpitManagedState?, targetEnvironment: String? = nil) async -> CockpitDeliveryEvidence {
        var evidence = await probe(root: root, branch: feature.branch, worktreePath: managed?.worktreePath ?? feature.worktreePath, targetEnvironment: targetEnvironment)
        if let managed, let path = evidence.checkoutPath {
            evidence.sameSourceAsHead = await sameSource(as: evidence.head, candidates: managed.evidenceRevisions, feature: feature,
                                                         checkout: URL(fileURLWithPath: path))
        }
        return evidence
    }

    static func probe(root: URL, branch: String, worktreePath: String? = nil, targetEnvironment: String? = nil) async -> CockpitDeliveryEvidence {
        let checkout = await resolveCheckout(root: root, branch: branch, approvedWorktreePath: worktreePath)
        var evidence = CockpitDeliveryEvidence()
        evidence.checkoutPath = checkout.path
        evidence.head = await head(root: checkout)
        let current = await GitHubClient.execute(["rev-parse", "--abbrev-ref", "HEAD"], in: checkout, git: true, timeout: 15)
        if current.status == 0 { evidence.currentBranch = current.stdout.trimmingCharacters(in: .whitespacesAndNewlines) }
        let exists = await GitHubClient.execute(["rev-parse", "--verify", "--quiet", "refs/heads/" + branch], in: checkout, git: true, timeout: 15)
        evidence.branchExists = exists.status == 0
        await readPullRequest(of: branch, in: checkout, into: &evidence)
        if let target = targetEnvironment, !CockpitStepPolicy.isDeploymentDisabled(target) {
            evidence.environmentVerification = await environmentVerification(root: root, checkout: checkout, target: target,
                                                                             deliveryRevision: evidence.deliveryRevision)
        }
        return evidence
    }

    /// The branch's pull request, its checks and, once merged, the release that contains it.
    private static func readPullRequest(of branch: String, in checkout: URL, into evidence: inout CockpitDeliveryEvidence) async {
        let listed = await GitHubClient.execute(["pr", "list", "--head", branch, "--state", "all", "--limit", "5",
                                                 "--json", "number,url,state,headRefOid,mergeCommit,statusCheckRollup"], in: checkout, timeout: 30)
        guard listed.status == 0 else { return }
        evidence.github = true
        guard let pr = pullRequest(fromJSON: listed.stdout) else { return }
        evidence.pullRequest = pr.pullRequest
        evidence.checks = pr.checks
        if let merge = pr.pullRequest.mergeCommit, pr.pullRequest.state == "MERGED" {
            evidence.release = await release(containing: merge, root: checkout)
        }
    }

    private static func environmentVerification(root: URL, checkout: URL, target: String,
                                                deliveryRevision: String?) async -> CockpitEnvironmentVerificationEvidence? {
        let observations = Array(DeploymentVerificationStore.load(root: root).values)
        let matching = CockpitEnvironmentVerificationEvidence.latestObservationsPerEnvironment(from: observations, matching: target)
        guard !matching.isEmpty else { return nil }
        let expected = await fetchCurrentExpectedRevisions(for: matching, in: checkout, targetEnvironment: target,
                                                           deliveryRevision: deliveryRevision)
        return resolveEnvironmentVerification(observations: observations, currentExpectedRevisions: expected,
                                              targetEnvironment: target, deliveryRevision: deliveryRevision)
    }

    /// Pure selector for qualifying environment verification evidence, exposed for deterministic unit testing.
    static func resolveEnvironmentVerification(
        observations: [EnvironmentVerificationObservation],
        currentExpectedRevisions: [String: String?]?,
        targetEnvironment: String?,
        deliveryRevision: String?
    ) -> CockpitEnvironmentVerificationEvidence? {
        CockpitEnvironmentVerificationEvidence.selectQualifying(
            from: observations,
            currentExpectedRevisions: currentExpectedRevisions,
            targetEnvironment: targetEnvironment,
            deliveryRevision: deliveryRevision
        )
    }

    /// Queries the live latest GitHub deployment revision for locally qualifying observations so a newly registered
    /// deployment supersedes any earlier Pass observation (REQ-001 AC #20). Fails closed (`nil`) when none or unavailable.
    private static func fetchCurrentExpectedRevisions(
        for observations: [EnvironmentVerificationObservation],
        in checkout: URL,
        targetEnvironment: String,
        deliveryRevision: String?
    ) async -> [String: String?] {
        var overrides: [String: String?] = [:]
        var fetchedByGitHubEnv: [String: String?] = [:]
        for obs in observations {
            guard CockpitEnvironmentVerificationEvidence.qualifying(
                observation: obs,
                currentExpectedRevision: obs.expectedRevision,
                targetEnvironment: targetEnvironment,
                deliveryRevision: deliveryRevision
            ) != nil else {
                overrides.updateValue(nil, forKey: obs.environmentID)
                continue
            }
            let ghEnv = obs.githubEnvironment.trimmingCharacters(in: .whitespacesAndNewlines)
            let cacheKey = ghEnv.lowercased()
            let resolvedSHA: String?
            if let cached = fetchedByGitHubEnv[cacheKey] {
                resolvedSHA = cached
            } else if ghEnv.isEmpty {
                resolvedSHA = nil
                fetchedByGitHubEnv.updateValue(nil, forKey: cacheKey)
            } else {
                switch await GitHubDeploymentResolver.fetchLatest(in: checkout, environment: ghEnv) {
                case .found(let dep):
                    resolvedSHA = dep.sha
                case .none, .unavailable:
                    resolvedSHA = nil
                }
                fetchedByGitHubEnv.updateValue(resolvedSHA, forKey: cacheKey)
            }
            overrides.updateValue(resolvedSHA, forKey: obs.environmentID)
        }
        return overrides
    }

    /// The newest pull request of `gh pr list --json number,url,state,headRefOid,mergeCommit,statusCheckRollup`, with the state of its
    /// head commit's checks: failed when any failed, pending while any runs, passed when all passed, none without checks.
    static func pullRequest(fromJSON text: String) -> (pullRequest: CockpitDeliveryEvidence.PullRequest, checks: CockpitDeliveryEvidence.Checks)? {
        guard let rows = try? JSONSerialization.jsonObject(with: Data(text.utf8)) as? [[String: Any]] else { return nil }
        let open = rows.first { ($0["state"] as? String) == "OPEN" }
        let merged = rows.first { ($0["state"] as? String) == "MERGED" }
        guard let row = merged ?? open ?? rows.first, let number = row["number"] as? Int else { return nil }
        let mergeCommit = (row["mergeCommit"] as? [String: Any])?["oid"] as? String
        let pr = CockpitDeliveryEvidence.PullRequest(number: number, url: row["url"] as? String ?? "", state: row["state"] as? String ?? "",
                                                     headSHA: row["headRefOid"] as? String ?? "", mergeCommit: mergeCommit)
        let rollup = row["statusCheckRollup"] as? [[String: Any]] ?? []
        return (pr, checks(rollup))
    }

    static func checks(_ rollup: [[String: Any]]) -> CockpitDeliveryEvidence.Checks {
        guard !rollup.isEmpty else { return .none }
        var pending = false
        for check in rollup {
            // A check run has status and conclusion; a commit status has state.
            let conclusion = ((check["conclusion"] as? String) ?? (check["state"] as? String) ?? "").uppercased()
            let status = ((check["status"] as? String) ?? "").uppercased()
            if ["FAILURE", "ERROR", "CANCELLED", "TIMED_OUT", "ACTION_REQUIRED", "STARTUP_FAILURE"].contains(conclusion) { return .failed }
            if ["SUCCESS", "NEUTRAL", "SKIPPED"].contains(conclusion) { continue }
            if status == "COMPLETED", conclusion.isEmpty { continue }
            pending = true
        }
        return pending ? .pending : .passed
    }

    /// The newest published (not draft) release whose tag contains `commit`, or nil.
    private static func release(containing commit: String, root: URL) async -> String? {
        let listed = await GitHubClient.execute(["release", "list", "--limit", "10", "--json", "tagName,isDraft"], in: root, timeout: 30)
        guard listed.status == 0, let rows = try? JSONSerialization.jsonObject(with: Data(listed.stdout.utf8)) as? [[String: Any]] else { return nil }
        _ = await GitHubClient.execute(["fetch", "--quiet", "--tags", "origin"], in: root, git: true, timeout: 60)
        for row in rows where (row["isDraft"] as? Bool) != true {
            guard let tag = row["tagName"] as? String, !tag.isEmpty, !tag.hasPrefix("-") else { continue }
            let contains = await GitHubClient.execute(["merge-base", "--is-ancestor", commit, "refs/tags/" + tag], in: root, git: true, timeout: 15)
            if contains.status == 0 { return tag }
        }
        return nil
    }
}
