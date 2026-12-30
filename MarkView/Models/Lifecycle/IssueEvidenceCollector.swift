import Foundation

/// The app side of the delivery evidence (issue-lifecycle-management, plan I-4, DEC-012): reads git and, when the GitHub
/// integration is on, GitHub, and hands the facts to `DeliveryEvaluator`. Everything runs off the main thread (`git` and `gh`
/// through `GitHubClient.execute`). A source that cannot be read is reported as unavailable, never skipped: the verdict is then
/// unknown, which is not completion. With the integration off `gh` is not started at all (optional integrations stay silent).
enum IssueEvidenceCollector {
    struct Transport: Sendable {
        let available: @Sendable () -> Bool
        let repos: @Sendable (URL) async -> [GitHubRepo]
        let run: @Sendable ([String], URL, Bool, TimeInterval) async -> GitHubClient.Output

        static let live = Transport(
            available: { GitHubClient.ghPath() != nil },
            repos: { await GitHubClient.detectRepos(root: $0) },
            run: { await GitHubClient.execute($0, in: $1, git: $2, timeout: $3) }
        )

        func execute(_ args: [String], in root: URL, git: Bool = false, timeout: TimeInterval = 60) async -> GitHubClient.Output {
            await run(args, root, git, timeout)
        }
    }

    @TaskLocal static var transport: Transport = .live

    struct Subject: Sendable {
        var kind: IssueKind
        /// The feature slug or the bug key.
        var issue: String
        /// GitHub issue numbers only this item links.
        var exclusiveNumbers: Set<Int>
        /// GitHub issue numbers that another feature or bug also links: naming only these cannot tie work to this item.
        var sharedNumbers: Set<Int>
        /// When the item was last reopened, if this is a new round of work.
        var since: Date?
        /// What the item's rule variant requires: the integration path, the checks and the delivery event (feature-3, DEC-027). The
        /// Definition of Done and the project guide are no longer read here (DEC-022).
        var rules: DeliveryRules
        /// A person's confirmation of the delivery event the rules name, since the work was last reopened; nil: not confirmed.
        var eventConfirmation: String?
    }

    /// Units read in full, newest first. More implementation work than this names the item only in a project that tracks it in
    /// a very long series of commits; the evidence is then reported as unreadable instead of silently ignoring the older part.
    private static let unitLimit = 30
    /// Commits of the default branch that are looked at (`GitWorkLog.arguments`).
    private static let logLimit = 400

    static func collect(_ subject: Subject, root: URL, githubEnabled: Bool) async -> DeliveryVerdict {
        await collectObserving(subject, root: root, githubEnabled: githubEnabled).verdict
    }

    /// The verdict and the work units it was judged on (the units are empty when git could not be read), so that the app can see
    /// which pull requests have been merged (event pull-request-merged, REQ-004 of the feature
    /// assistants-confirm-delivery-with-evidence-and-propose-workflow).
    static func collectObserving(_ subject: Subject, root: URL, githubEnabled: Bool) async -> (verdict: DeliveryVerdict, work: [WorkUnit]) {
        guard let ref = await defaultBranch(root: root) else { return unreadableGit("no default branch (origin/main or main) was found") }
        let log = await transport.execute(GitWorkLog.arguments(ref: ref, limit: logLimit) + ["--first-parent", "-m"], in: root, git: true, timeout: 30)
        guard log.status == 0 else { return unreadableGit("git log failed") }
        var history = GitWorkLog.commits(from: log.stdout)
        let rules = subject.rules
        let github = await connectGitHub(root: root, enabled: githubEnabled, needed: rules.needsGitHub)
        await resolveShallowFiles(&history, root: root, client: github.client)
        // Documentation-only commits are no implementation work (DEC-012) and are left out before anything is counted, so a run
        // of them cannot push the real work out of view. Work before a reopening belongs to an earlier round.
        // Git dates have whole seconds, so the start is compared to the second.
        let start = subject.since.map { Date(timeIntervalSince1970: $0.timeIntervalSince1970.rounded(.down)) }
        let candidates = history.filter { commit in
            (start.map { commit.date >= $0 } ?? true) && !commit.isDocumentationOnly
        }
        let named = await namingWork(candidates, subject: subject, ref: ref, root: root, client: github.client)
        var sources = [gitSource(history: history, start: start, ref: ref)] + github.sources + named.problems
        if named.matches.count > unitLimit {
            sources.append(.unavailable("git", "\(named.matches.count) commits name this item; only the newest \(unitLimit) can be read"))
        }

        var work: [WorkUnit] = []
        for match in named.matches.prefix(unitLimit) {
            work.append(await unit(for: match, root: root, client: github.client, checksRequired: rules.checksRequired))
        }
        let required = rules.githubReleaseRequired
        let releases = required ? await releaseStates(of: work, client: github.client, root: root) : [:]
        let verdict = DeliveryEvaluator.evaluate(DeliveryInput(sources: sources, work: work, releaseRequired: required, releases: releases, since: subject.since,
                                                               pullRequestRequired: rules.pullRequestRequired, checksRequired: rules.checksRequired,
                                                               confirmedEvent: rules.confirmedEventName, eventConfirmation: subject.eventConfirmation))
        return (verdict, work)
    }

    private static func unreadableGit(_ reason: String) -> (verdict: DeliveryVerdict, work: [WorkUnit]) {
        (DeliveryEvaluator.evaluate(DeliveryInput(sources: [.unavailable("git", reason)], work: [], releaseRequired: false)), [])
    }

    /// The log is a window: when it ends after the work started, work in between cannot be seen.
    private static func gitSource(history: [GitWorkLog.Commit], start: Date?, ref: String) -> EvidenceSource {
        let reachedStart = start.map { start in history.count < logLimit || history.last.map { $0.date <= start } ?? true } ?? true
        return reachedStart ? .available("git")
            : .unavailable("git", "the last \(logLimit) commits of \(ref) do not reach back to when the work started")
    }

    /// The commits that name the item, by every way of naming it, and the places that could not be read.
    private static func namingWork(_ candidates: [GitWorkLog.Commit], subject: Subject, ref: String, root: URL, client: GitHubClient?)
        async -> (matches: [Match], problems: [EvidenceSource]) {
        var problems: [EvidenceSource] = []
        var matches = matching(candidates, subject)
        matches = mergeMatches(matches, discussionMatches(candidates, subject: subject, root: root), order: candidates)
        // Merge commits normally contain only the PR title, not its body or the messages of the commits merged.
        // Read both sources before deciding that no implementation exists. Associate the evidence with the first-parent
        // commit, which is the work that actually landed, rather than treating an unmerged branch as delivered.
        let side = await sideBranchMatches(candidates, subject: subject, ref: ref, root: root)
        matches = mergeMatches(matches, side.matches, order: candidates)
        if let reason = side.error { problems.append(.unavailable("git branch history", reason)) }
        if let client {
            // GitHub says which merged pull request brought each commit: its description may name the item, and its number is the
            // unit of the work. Without GitHub no pull request is known.
            let landed = await landedPullRequests(of: candidates, client: client)
            matches = mergeMatches(matches, describedMatches(candidates, landed: landed.byCommit, subject: subject), order: candidates)
            matches = matches.map { match in
                var match = match
                if let pull = landed.byCommit[match.commit.sha] {
                    match.landing = .pullRequest(pull.number)
                } else {
                    match.landing = landed.error.map(Landing.unknown) ?? .direct
                }
                return match
            }
            if let reason = landed.error, subject.rules.needsGitHub { problems.append(.unavailable("GitHub pull requests", reason)) }
        }
        return (matches, problems)
    }

    // MARK: Git

    /// The oldest commit of a shallow clone has no parent as far as git can see, so its file list is its whole tree. Ask GitHub
    /// which files it really changed; without an answer its files are unknown, not "everything" (BUG-106).
    private static func resolveShallowFiles(_ history: inout [GitWorkLog.Commit], root: URL, client: GitHubClient?) async {
        let shallow = await shallowBoundary(root: root)
        for index in history.indices where shallow.contains(history[index].sha.lowercased()) {
            if let client, let paths = await changedPaths(of: history[index].sha, client: client) {
                history[index].paths = paths
            } else {
                history[index].pathsUnknown = true
            }
        }
    }

    /// The commits git has no parent for because the clone is shallow (`.git/shallow`). Their `git log --name-only` lists the
    /// whole tree as added; a real root commit is not listed there and keeps its files.
    private static func shallowBoundary(root: URL) async -> Set<String> {
        let probe = await transport.execute(["rev-parse", "--git-path", "shallow"], in: root, git: true, timeout: 10)
        let path = probe.stdout.trimmingCharacters(in: .whitespacesAndNewlines)
        guard probe.status == 0, !path.isEmpty,
              let text = try? String(contentsOf: path.hasPrefix("/") ? URL(fileURLWithPath: path) : root.appendingPathComponent(path), encoding: .utf8),
              text.utf8.count <= 1_000_000 else { return [] }
        return Set(text.split(whereSeparator: \.isNewline).map { $0.trimmingCharacters(in: .whitespaces).lowercased() }.filter { !$0.isEmpty })
    }

    private static func defaultBranch(root: URL) async -> String? {
        for candidate in ["origin/main", "main", "origin/master", "master"] {
            let probe = await transport.execute(["rev-parse", "--verify", "--quiet", candidate], in: root, git: true, timeout: 10)
            if probe.status == 0 { return candidate }
        }
        return nil
    }

    /// How a commit came to the default branch, as GitHub answers; unknown until it has.
    enum Landing: Equatable, Sendable {
        case pullRequest(Int)
        case direct
        case unknown(String)
    }

    struct Match {
        var commit: GitWorkLog.Commit
        var association: WorkAssociation
        var landing: Landing = .unknown("GitHub is not available")
    }

    static func association(in text: String, subject: Subject) -> WorkAssociation? {
        let explicit: Bool
        switch subject.kind {
        case .feature:
            explicit = WorkAssociationRules.mentionsFeature(text, slug: subject.issue, issues: subject.exclusiveNumbers)
        case .bug:
            explicit = WorkAssociationRules.mentionsBug(text, key: subject.issue, issues: subject.exclusiveNumbers)
        }
        if explicit { return .explicit }
        if WorkAssociationRules.mentionsIssueNumber(text, in: subject.sharedNumbers) {
            return .ambiguous("it names only a GitHub issue that more than one feature or bug links")
        }
        return nil
    }

    private static func matching(_ commits: [GitWorkLog.Commit], _ subject: Subject) -> [Match] {
        commits.compactMap { commit in
            association(in: commit.message, subject: subject).map { Match(commit: commit, association: $0) }
        }
    }

    /// A feature's own discussion may explicitly record the commit that landed on the default branch. Match only
    /// unambiguous hashes against the already verified first-parent history; text never makes an unmerged commit count.
    private static func discussionMatches(_ candidates: [GitWorkLog.Commit], subject: Subject, root: URL) -> [Match] {
        var found: [Match] = []
        for hash in discussionHashes(subject, root: root) {
            let matching = candidates.filter { $0.sha.lowercased().hasPrefix(hash) }
            guard matching.count == 1, let commit = matching.first else { continue }
            found.append(Match(commit: commit, association: .explicit))
        }
        return found
    }

    /// The commit hashes the feature's discussion names on a line about landed work.
    private static func discussionHashes(_ subject: Subject, root: URL) -> Set<String> {
        guard subject.kind == .feature, !subject.issue.isEmpty,
              subject.issue.allSatisfy({ $0.isLetter || $0.isNumber || $0 == "-" || $0 == "_" }) else { return [] }
        let url = root.appendingPathComponent("docs/features").appendingPathComponent(subject.issue).appendingPathComponent("discussion.md")
        guard let text = try? String(contentsOf: url, encoding: .utf8), text.utf8.count <= 1_000_000,
              let pattern = try? NSRegularExpression(pattern: #"(?i)(?<![0-9a-f])([0-9a-f]{7,40})(?![0-9a-f])"#) else { return [] }
        var hashes = Set<String>()
        for line in text.components(separatedBy: .newlines) {
            let lower = line.lowercased()
            guard ["commit", "коммит", "main", "merged", "слил", "push"].contains(where: lower.contains) else { continue }
            for match in pattern.matches(in: line, range: NSRange(line.startIndex..., in: line)) {
                if let range = Range(match.range(at: 1), in: line) { hashes.insert(String(line[range]).lowercased()) }
            }
        }
        return hashes
    }

    /// Merge several independent links without double-counting the same landed change. An explicit link wins over a shared number.
    private static func mergeMatches(_ left: [Match], _ right: [Match], order: [GitWorkLog.Commit]) -> [Match] {
        var bySHA: [String: Match] = [:]
        for match in left + right {
            if let previous = bySHA[match.commit.sha], previous.association == .explicit { continue }
            bySHA[match.commit.sha] = match
        }
        return order.compactMap { bySHA[$0.sha] }
    }

    /// Read messages in merged branches, then locate the first mainline commit containing each one. A bounded scan or a
    /// failed ancestry lookup is reported, never silently interpreted as absence of work.
    private static func sideBranchMatches(_ mainline: [GitWorkLog.Commit], subject: Subject, ref: String, root: URL)
        async -> (matches: [Match], error: String?) {
        guard !mainline.isEmpty else { return ([], nil) }
        let limit = 20_000
        let format = "--format=\(GitWorkLog.separator)%H%x1f%cI%x1f%B%x1f"
        let output = await transport.execute(["log", ref, "-n", String(limit), "--no-merges", format], in: root, git: true, timeout: 30)
        guard output.status == 0 else { return ([], "the merged commit messages could not be read") }
        let commits = GitWorkLog.commits(from: output.stdout)
        let firstParents = await transport.execute(["log", ref, "--first-parent", "--format=%H"],
                                                      in: root, git: true, timeout: 30)
        guard firstParents.status == 0 else { return ([], "the mainline commits could not be read") }
        let primary = Set(firstParents.stdout.split(whereSeparator: \.isNewline).map(String.init))
        let merges = await transport.execute(["log", ref, "-n", String(logLimit), "--first-parent", "--merges", "--format=%H"],
                                                in: root, git: true, timeout: 30)
        guard merges.status == 0 else { return ([], "the mainline merges could not be read") }
        let mergeSHAs = Set(merges.stdout.split(whereSeparator: \.isNewline).map(String.init))
        let related = matching(commits.filter { !primary.contains($0.sha) }, subject)
        guard related.count <= 300 else { return ([], "more than 300 commits name this item; their merges could not be located safely") }
        var found: [Match] = []
        for match in related {
            let ancestry = await transport.execute(["log", "--first-parent", "--ancestry-path", "--reverse", "--format=%H",
                                                        match.commit.sha + ".." + ref], in: root, git: true, timeout: 30)
            guard ancestry.status == 0 else { return (found, "a merged commit's mainline ancestry could not be read") }
            guard let landed = ancestry.stdout.split(whereSeparator: \.isNewline).first.map(String.init),
                  mergeSHAs.contains(landed), let commit = mainline.first(where: { $0.sha == landed }) else { continue }
            found.append(Match(commit: commit, association: match.association))
        }
        if commits.count == limit, let oldest = mainline.last?.date, let last = commits.last?.date, last > oldest {
            return (found, "the merged commit message scan did not reach the oldest mainline work")
        }
        return (found, nil)
    }

    static func json(_ text: String) -> [String: Any]? {
        (try? JSONSerialization.jsonObject(with: Data(text.utf8))) as? [String: Any]
    }
}
