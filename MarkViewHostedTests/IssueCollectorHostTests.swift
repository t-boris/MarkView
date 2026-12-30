import Foundation
import MarkViewCore
import XCTest
@testable import MarkView

private func check(_ message: String, _ condition: Bool, line: UInt = #line) {
    XCTAssertTrue(condition, message, line: line)
}

/// GitHub's side of the question "which merged pull request brought this commit", for the tests that stand in for it.
enum StandInGitHub {
    /// The answer to a batch of `cN: object(oid: "<sha>") { … associatedPullRequests … }` fields: for each commit the merged pull
    /// request `pullRequest` knows, or none.
    static func landedPullRequests(for query: String, pullRequest: (String) -> (number: Int, body: String)?) -> GitHubClient.Output {
        let fields = try! NSRegularExpression(pattern: #"(c\d+): object\(oid: "([0-9a-f]{40})"\)"#)
        var repository: [String: Any] = [:]
        for match in fields.matches(in: query, range: NSRange(query.startIndex..., in: query)) {
            let field = String(query[Range(match.range(at: 1), in: query)!])
            let sha = String(query[Range(match.range(at: 2), in: query)!])
            var nodes: [[String: Any]] = []
            if let pull = pullRequest(sha) {
                nodes = [["number": pull.number, "body": pull.body, "state": "MERGED", "mergeCommit": ["oid": sha]]]
            }
            repository[field] = ["associatedPullRequests": ["nodes": nodes]]
        }
        let data = try! JSONSerialization.data(withJSONObject: ["data": ["repository": repository]])
        return GitHubClient.Output(status: 0, stdout: String(decoding: data, as: UTF8.self), stderr: "")
    }
}

/// What the stand-in GitHub knows about the commits of the fixture repositories: the merged pull request that brought each one.
private final class FixturePullRequests: @unchecked Sendable {
    static let shared = FixturePullRequests()
    private let lock = NSLock()
    private var bySHA: [String: (number: Int, body: String)] = [:]

    func record(_ sha: String, number: Int, body: String) {
        lock.lock()
        bySHA[sha] = (number, body)
        lock.unlock()
    }

    func pullRequest(of sha: String) -> (number: Int, body: String)? {
        lock.lock()
        defer { lock.unlock() }
        return bySHA[sha]
    }
}

private enum CollectorTestTransport {
    static func run(_ args: [String], root: URL, git: Bool, timeout: TimeInterval) async -> GitHubClient.Output {
        if git { return await GitHubClient.execute(args, in: root, git: true, timeout: timeout) }
        if args.prefix(2) == ["api", "graphql"] {
            return StandInGitHub.landedPullRequests(for: args.last ?? "") { FixturePullRequests.shared.pullRequest(of: $0) }
        }
        if args.first == "api", args.count > 2, args[1] == "--paginate", args[2].contains("/commits/") {
            return commitFiles(in: root)
        }
        if args.prefix(2) == ["pr", "view"] {
            return GitHubClient.Output(status: 0, stdout: #"{"headRefOid":"pr-head","mergeCommit":{"oid":"squash-commit"},"state":"MERGED","mergedAt":"2026-11-01T00:00:00Z"}"#, stderr: "")
        }
        if args.prefix(2) == ["run", "list"] { return checkRuns(in: root) }
        if args.prefix(2) == ["release", "list"] {
            return GitHubClient.Output(status: 0, stdout: #"[{"tagName":"v1","publishedAt":"2099-01-01T00:00:00Z","isDraft":false}]"#, stderr: "")
        }
        if args.first == "api", args.count > 1, args[1].contains("/compare/") {
            let containsSquash = args[1].contains("/compare/squash-commit...v1")
            return GitHubClient.Output(status: 0, stdout: containsSquash ? "ahead" : "diverged", stderr: "")
        }
        return GitHubClient.Output(status: 1, stdout: "", stderr: "")
    }

    private static func checkRuns(in root: URL) -> GitHubClient.Output {
        let failed = FileManager.default.fileExists(atPath: root.appendingPathComponent(".failed-check").path)
        let result = failed ? #"[{"status":"completed","conclusion":"failure"}]"# : #"[{"status":"completed","conclusion":"success"}]"#
        return GitHubClient.Output(status: 0, stdout: result, stderr: "")
    }

    private static func commitFiles(in root: URL) -> GitHubClient.Output {
        // BUG-106: the files of a commit as GitHub lists them; the marker file holds the answer, no marker is an unreachable GitHub.
        let marker = root.appendingPathComponent(".gh-commit-files")
        guard let files = try? String(contentsOf: marker, encoding: .utf8) else { return GitHubClient.Output(status: 1, stdout: "", stderr: "gh: no route to host") }
        return GitHubClient.Output(status: 0, stdout: files, stderr: "")
    }
}

private enum CollectorChecks {
    static func gitOutput(_ args: [String], in root: URL) -> String {
        let env = ["GIT_CONFIG_GLOBAL": "/dev/null", "GIT_CONFIG_SYSTEM": "/dev/null", "GIT_CONFIG_NOSYSTEM": "1",
                   "GIT_CONFIG_COUNT": "2", "GIT_CONFIG_KEY_0": "core.hooksPath", "GIT_CONFIG_VALUE_0": "/dev/null",
                   "GIT_CONFIG_KEY_1": "commit.gpgsign", "GIT_CONFIG_VALUE_1": "false", "GIT_TERMINAL_PROMPT": "0"]
        let result = Subprocess.runBlocking(SubprocessSpec(executable: "/usr/bin/git", arguments: args, cwd: root).with { $0.environment = env })
        XCTAssertEqual(result.exitCode, 0, "git fixture failed")
        return result.stdout.trimmingCharacters(in: .whitespacesAndNewlines)
    }
    static func git(_ args: [String], in root: URL) { _ = gitOutput(args, in: root) }

    static func commit(_ name: String, _ body: String, in root: URL) {
        try! name.write(to: root.appendingPathComponent(name), atomically: true, encoding: .utf8)
        git(["add", name], in: root)
        git(["commit", "-m", body], in: root)
    }

    /// Merges `branch` as pull request `number`, with the subject the person or the tool gave the merge, and tells the stand-in GitHub.
    static func mergePullRequest(_ number: Int, branch: String, subject: String, body: String = "", in root: URL) {
        git(["merge", "--no-ff", branch, "-m", subject], in: root)
        FixturePullRequests.shared.record(gitOutput(["rev-parse", "HEAD"], in: root), number: number, body: body)
    }

    static func run() async {
        let fm = FileManager.default
        let root = fm.temporaryDirectory.appendingPathComponent("issue-collector-\(UUID().uuidString)")
        try! fm.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? fm.removeItem(at: root) }
        buildHistory(in: root)
        let project = CollectorProject(root: root)
        await project.checkAttribution()
        await project.checkDirectCommitAndReleaseRules()
        await project.checkDeliveryEvents()
        await project.checkSharedReopenedAndFailedWork()
        await project.checkPullRequestsAreGitHubsAnswer()
        checkLandedPullRequestAnswers()
        checkFailingPullRequestAnswers()
        await checkShallowClone(rules: project.standardBug)
    }

    private static func buildHistory(in root: URL) {
        let fm = FileManager.default
        git(["init", "-b", "main"], in: root)
        git(["config", "user.name", "Test"], in: root)
        git(["config", "user.email", "test@example.org"], in: root)
        commit("base.swift", "initial", in: root)
        git(["checkout", "-b", "feature-ci"], in: root)
        commit("ci.swift", "Improve pipeline\n\nFeature: ci", in: root)
        git(["checkout", "main"], in: root)
        mergePullRequest(1, branch: "feature-ci", subject: "Merge pull request #1 from example/feature-ci\n\nImprove pipeline", in: root)
        git(["checkout", "-b", "bug"], in: root)
        commit("bug.swift", "Fix bug without a trailer", in: root)
        git(["checkout", "main"], in: root)
        // BUG-193: a pull request merged with a subject of its own. Only its description names the bug.
        mergePullRequest(2, branch: "bug", subject: "Merge PR #2: fix the bug", body: "Fix for BUG-123, related to #77", in: root)
        try! fm.createDirectory(at: root.appendingPathComponent("docs"), withIntermediateDirectories: true)
        try! "notes".write(to: root.appendingPathComponent("docs/note.md"), atomically: true, encoding: .utf8)
        git(["add", "docs/note.md"], in: root)
        git(["commit", "-m", "Documentation\n\nFeature: docs-only"], in: root)
        git(["checkout", "-b", "unrelated"], in: root)
        commit("other.swift", "Another change", in: root)
        git(["checkout", "main"], in: root)
        mergePullRequest(3, branch: "unrelated", subject: "Merge pull request #3 from example/unrelated\n\nAnother change", body: "Feature: other", in: root)
        // A commit made straight on main whose title ends in an issue number, like "(#293)" on t-boris/MarkView (BUG-104).
        commit("note.swift", "A note about an issue (#4)\n\nFeature: note", in: root)
    }

    private static func answer(_ status: Int32, _ object: [String: Any]) -> GitHubClient.Output {
        GitHubClient.Output(status: status, stdout: String(decoding: try! JSONSerialization.data(withJSONObject: object), as: UTF8.self), stderr: "")
    }

    private static func pulls(_ nodes: [[String: Any]]) -> [String: Any] { ["associatedPullRequests": ["nodes": nodes]] }

    private static func pull(_ number: Int, _ state: String = "MERGED", body: String = "", mergeCommit: String? = nil) -> [String: Any] {
        ["number": number, "body": body, "state": state, "mergeCommit": mergeCommit.map { ["oid": $0] as Any } ?? NSNull()]
    }

    // Which pull request GitHub's answer gives each commit.
    private static func checkLandedPullRequestAnswers() {
        let (first, second, third, fourth) = (String(repeating: "a", count: 40), String(repeating: "b", count: 40),
                                              String(repeating: "c", count: 40), String(repeating: "d", count: 40))
        let repository: [String: Any] = [
            "c0": pulls([pull(7, body: "one", mergeCommit: first)]),
            "c1": NSNull(),
            "c2": pulls([]),
            "c3": pulls([pull(8, "OPEN"), pull(9, "CLOSED")])
        ]
        let read = IssueEvidenceCollector.landedPullRequests(in: answer(0, ["data": ["repository": repository]]), requested: [first, second, third, fourth])
        check("the merged pull request of a commit is read with its description", read?[first] == .init(number: 7, body: "one"))
        check("a commit GitHub does not have has no pull request", read != nil && read?[second] == nil)
        check("a commit made straight on the branch has no pull request", read?[third] == nil)
        check("an open or closed pull request did not bring the commit", read?[fourth] == nil)
        let several = IssueEvidenceCollector.landedPullRequests(
            in: answer(0, ["data": ["repository": ["c0": pulls([pull(3, mergeCommit: second), pull(4, mergeCommit: first)])]]]), requested: [first])
        check("of several merged pull requests the one whose merge commit is the commit is taken", several?[first]?.number == 4)
        let rebased = IssueEvidenceCollector.landedPullRequests(
            in: answer(0, ["data": ["repository": ["c0": pulls([pull(5, mergeCommit: second)])]]]), requested: [first])
        check("a commit a merged pull request brought without merging on it belongs to that pull request", rebased?[first]?.number == 5)
    }

    private static func checkFailingPullRequestAnswers() {
        let sha = String(repeating: "a", count: 40)
        let good: [String: Any] = ["c0": pulls([pull(7, mergeCommit: sha)])]
        let rateLimited = IssueEvidenceCollector.landedPullRequests(
            in: answer(0, ["data": ["repository": good], "errors": [["type": "RATE_LIMITED", "message": "limit"]]]), requested: [sha])
        check("an answer with an error fails the read", rateLimited == nil)
        let failedProcess = IssueEvidenceCollector.landedPullRequests(in: answer(1, ["data": ["repository": good]]), requested: [sha])
        check("a failed gh fails the read", failedProcess == nil)
        let noRepository = IssueEvidenceCollector.landedPullRequests(in: answer(0, ["data": NSNull()]), requested: [sha])
        check("an answer without the repository fails the read", noRepository == nil)
        let missingField = IssueEvidenceCollector.landedPullRequests(in: answer(0, ["data": ["repository": good]]), requested: [sha, sha])
        check("an answer that lacks a requested commit fails the read", missingField == nil)
        let offline = IssueEvidenceCollector.landedPullRequests(in: GitHubClient.Output(status: 1, stdout: "", stderr: "dial tcp: no route to host"), requested: [sha])
        check("no answer at all fails the read", offline == nil)
    }

    // BUG-106: the oldest commit of a shallow clone has no parent for git, so `--name-only` lists its whole tree.
    private static func checkShallowClone(rules standardBug: DeliveryRules) async {
        let fm = FileManager.default
        let source = fm.temporaryDirectory.appendingPathComponent("issue-collector-source-\(UUID().uuidString)")
        let shallow = fm.temporaryDirectory.appendingPathComponent("issue-collector-shallow-\(UUID().uuidString)")
        try! fm.createDirectory(at: source, withIntermediateDirectories: true)
        defer { try? fm.removeItem(at: source); try? fm.removeItem(at: shallow) }
        buildFixedBug(in: source)
        git(["clone", "-q", "--depth", "2", "--branch", "main", "file://\(source.path)", shallow.path], in: fm.temporaryDirectory)
        // A depth-2 clone of a merge has two roots (the record and the fix); the commit the collector sees is the end of the first-parent
        // chain, found by position so that the commit timestamps (which tie within one second) cannot change the answer.
        let recordSHA = gitOutput(["rev-list", "--first-parent", "HEAD"], in: shallow).split(separator: "\n").last.map(String.init) ?? ""
        let marker = shallow.appendingPathComponent(".gh-commit-files")
        let boundary = IssueEvidenceCollector.Subject(kind: .bug, issue: "BUG-200", exclusiveNumbers: [], sharedNumbers: [], since: nil, rules: standardBug)

        await checkEndOfShallowClone(boundary, in: shallow, recordSHA: recordSHA)

        // A complete clone keeps the files git reports: a documentation-only first commit stays documentation.
        let whole = fm.temporaryDirectory.appendingPathComponent("issue-collector-whole-\(UUID().uuidString)")
        defer { try? fm.removeItem(at: whole) }
        git(["clone", "-q", "file://\(source.path)", whole.path], in: fm.temporaryDirectory)
        let complete = await IssueEvidenceCollector.collect(boundary, root: whole, githubEnabled: true)
        check("a complete clone is judged by the files git reports", complete.isComplete && complete.lines.contains { $0.contains("PR #1") })
    }

    private static func buildFixedBug(in source: URL) {
        let fm = FileManager.default
        git(["init", "-b", "main"], in: source)
        git(["config", "user.name", "Test"], in: source)
        git(["config", "user.email", "test@example.org"], in: source)
        func sourceCommit(_ name: String, _ body: String) {
            let url = source.appendingPathComponent(name)
            try! fm.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
            try! body.write(to: url, atomically: true, encoding: .utf8)
            git(["add", name], in: source)
            git(["commit", "-m", body], in: source)
        }
        sourceCommit("app.swift", "initial code")
        sourceCommit("docs/bugs/BUG-200.md", "Record BUG-200 in the project records")
        git(["checkout", "-b", "fix-200"], in: source)
        sourceCommit("fix.swift", "Fix BUG-200")
        git(["checkout", "main"], in: source)
        mergePullRequest(1, branch: "fix-200", subject: "Merge pull request #1 from example/fix-200\n\nFix BUG-200", in: source)
    }

    private static func checkEndOfShallowClone(_ boundary: IssueEvidenceCollector.Subject, in shallow: URL, recordSHA: String) async {
        let fm = FileManager.default
        let marker = shallow.appendingPathComponent(".gh-commit-files")
        try! "docs/bugs/BUG-200.md\n".write(to: marker, atomically: true, encoding: .utf8)
        let recorded = await IssueEvidenceCollector.collect(boundary, root: shallow, githubEnabled: true)
        check("the documentation record at the end of a shallow clone is not code work", recorded.isComplete && recorded.lines.contains { $0.contains("PR #1") })
        check("the record is not listed as a work unit", !recorded.lines.contains { $0.contains(String(recordSHA.prefix(7))) })

        try! "app.swift\ndocs/bugs/BUG-200.md\n".write(to: marker, atomically: true, encoding: .utf8)
        let code = await IssueEvidenceCollector.collect(boundary, root: shallow, githubEnabled: true)
        check("a code commit at the end of a shallow clone is still code work", !code.isComplete && code.lines.contains { $0.contains(String(recordSHA.prefix(7))) })

        try! fm.removeItem(at: marker)
        let unreadable = await IssueEvidenceCollector.collect(boundary, root: shallow, githubEnabled: true)
        var unknownOnly = false
        if case .unknown(let reasons) = unreadable { unknownOnly = reasons.contains { $0.contains("changed files of commit") } }
        check("files GitHub cannot list leave the end of a shallow clone unknown, not a definite gap", unknownOnly)
        let off = await IssueEvidenceCollector.collect(boundary, root: shallow, githubEnabled: false)
        var offUnknown = false
        if case .unknown = off { offUnknown = true }
        check("with GitHub off the end of a shallow clone is unknown, not missing a pull request", offUnknown && !off.lines.contains { $0.contains("requires a merged pull request") })
    }
}

/// The collector asked about the fixture repository under the delivery rules of the standard workflow.
private struct CollectorProject {
    let root: URL
    // The delivery rules of the standard workflow, as they are when it is adopted in a project without a Definition of Done.
    let standardFeature = ProjectWorkflow.standard.variant(StandardWorkflow.featureVariantID)!.deliveryRules
    let standardBug = ProjectWorkflow.standard.variant(StandardWorkflow.bugVariantID)!.deliveryRules
    let releaseRules = DeliveryRules(integration: .directToMain, checksRequired: false, event: .githubRelease)

    func subject(_ kind: IssueKind, _ key: String, rules: DeliveryRules? = nil, confirmation: String? = nil) -> IssueEvidenceCollector.Subject {
        .init(kind: kind, issue: key, exclusiveNumbers: [], sharedNumbers: [], since: nil,
              rules: rules ?? (kind == .feature ? standardFeature : standardBug), eventConfirmation: confirmation)
    }

    func checkAttribution() async {
        let feature = await IssueEvidenceCollector.collect(subject(.feature, "ci"), root: root, githubEnabled: true)
        check("a branch commit trailer identifies its merged PR", feature.isComplete && feature.lines.contains { $0.contains("PR #1") })
        let bug = await IssueEvidenceCollector.collect(subject(.bug, "BUG-123"), root: root, githubEnabled: true)
        check("a PR body identifies its merged bug fix", bug.isComplete && bug.lines.contains { $0.contains("PR #2") })
        let missing = await IssueEvidenceCollector.collect(subject(.feature, "absent"), root: root, githubEnabled: true)
        check("unrelated merges do not complete another issue", !missing.isComplete)
        let docsOnly = await IssueEvidenceCollector.collect(subject(.feature, "docs-only"), root: root, githubEnabled: true)
        check("a documentation commit is not attributed to the next unrelated merge", !docsOnly.isComplete)
        let released = await IssueEvidenceCollector.collect(subject(.feature, "ci"), root: root, githubEnabled: true)
        check("a merged feature does not need a release under the standard feature variant", released.isComplete)
        let notReleased = await IssueEvidenceCollector.collect(subject(.feature, "ci", rules: releaseRules), root: root, githubEnabled: true)
        check("a variant that requires a GitHub release is complete once a release contains the work",
              notReleased.isComplete && notReleased.lines.contains { $0.contains("v1") })
    }

    func checkDirectCommitAndReleaseRules() async {
        let fm = FileManager.default
        // An actual direct-to-main commit is identified by the feature discussion, without a commit trailer.
        CollectorChecks.commit("direct.swift", "Implement work directly", in: root)
        let sha = CollectorChecks.gitOutput(["rev-parse", "HEAD"], in: root)
        let discussion = root.appendingPathComponent("docs/features/direct/discussion.md")
        try! fm.createDirectory(at: discussion.deletingLastPathComponent(), withIntermediateDirectories: true)
        try! "Implementation was pushed directly to main at \(sha.prefix(7)). Local regression tests passed."
            .write(to: discussion, atomically: true, encoding: .utf8)
        let direct = await IssueEvidenceCollector.collect(subject(.feature, "direct"), root: root, githubEnabled: false)
        check("a documented direct main commit completes when PR and CI are not required", direct.isComplete && direct.lines.contains { $0.contains("CI not required") })
        let pullRequestRules = DeliveryRules(integration: .pullRequest, checksRequired: false, event: .none)
        let requiredPR = await IssueEvidenceCollector.collect(subject(.feature, "direct", rules: pullRequestRules), root: root, githubEnabled: true)
        check("a direct commit on main is a gap when the variant requires a pull request", !requiredPR.isComplete)
        let viaPR = await IssueEvidenceCollector.collect(subject(.feature, "ci", rules: pullRequestRules), root: root, githubEnabled: true)
        check("a merged pull request satisfies a variant that requires one", viaPR.isComplete)
        let unreleased = await IssueEvidenceCollector.collect(subject(.feature, "direct", rules: releaseRules), root: root, githubEnabled: true)
        check("a variant that requires a release waits when no release contains the work", !unreleased.isComplete)
        let needsRelease = await IssueEvidenceCollector.collect(subject(.feature, "direct", rules: releaseRules), root: root, githubEnabled: false)
        check("without GitHub a variant that needs a release is not complete", !needsRelease.isComplete)
    }

    func checkDeliveryEvents() async {
        let eventRules = DeliveryRules(integration: .directToMain, checksRequired: false, event: .humanConfirmed(name: "installed"))
        let unconfirmed = await IssueEvidenceCollector.collect(subject(.feature, "direct", rules: eventRules), root: root, githubEnabled: false)
        check("a delivery event that a person confirms is missing until they do",
              !unconfirmed.isComplete && unconfirmed.lines.contains { $0.contains("\"installed\" has not been confirmed") })
        let confirmed = await IssueEvidenceCollector.collect(subject(.feature, "direct", rules: eventRules, confirmation: "on the other Mac"), root: root, githubEnabled: false)
        check("a person's confirmation completes it without GitHub", confirmed.isComplete && confirmed.lines.contains { $0.contains("confirmed by a person") })
        let unavailable = await IssueEvidenceCollector.collect(subject(.feature, "ci"), root: root, githubEnabled: false)
        check("a merged feature does not wait for unavailable checks", unavailable.isComplete)
    }

    // BUG-193: the pull request of a commit is what GitHub answers, whatever the subject of the commit says.
    func checkPullRequestsAreGitHubsAnswer() async {
        let pullRequestRules = DeliveryRules(integration: .pullRequest, checksRequired: false, event: .none)
        let ownSubject = await IssueEvidenceCollector.collect(subject(.bug, "BUG-123", rules: pullRequestRules), root: root, githubEnabled: true)
        check("a pull request merged with a subject of its own satisfies a variant that requires one",
              ownSubject.isComplete && ownSubject.lines.contains { $0.contains("PR #2") })
        let titled = await IssueEvidenceCollector.collect(subject(.feature, "note", rules: pullRequestRules), root: root, githubEnabled: true)
        check("a commit made straight on main is no pull request, whatever number its title ends in",
              !titled.isComplete && titled.lines.contains { $0.contains("requires a merged pull request") })
        let off = await IssueEvidenceCollector.collect(subject(.feature, "ci", rules: pullRequestRules), root: root, githubEnabled: false)
        check("without GitHub no pull request is known, and none is claimed from the text of a commit",
              !off.isComplete && !off.lines.contains { $0.contains("PR #1") })
    }

    func checkSharedReopenedAndFailedWork() async {
        let shared = IssueEvidenceCollector.Subject(kind: .feature, issue: "not-ci", exclusiveNumbers: [], sharedNumbers: [77], since: nil, rules: standardFeature)
        let ambiguous = await IssueEvidenceCollector.collect(shared, root: root, githubEnabled: true)
        check("a shared GitHub issue reference does not confirm a particular feature", !ambiguous.isComplete)
        let reopened = IssueEvidenceCollector.Subject(kind: .feature, issue: "ci", exclusiveNumbers: [], sharedNumbers: [], since: Date().addingTimeInterval(60), rules: standardFeature)
        let old = await IssueEvidenceCollector.collect(reopened, root: root, githubEnabled: true)
        check("work merged before a reopening cannot complete it", !old.isComplete)
        try! "".write(to: root.appendingPathComponent(".failed-check"), atomically: true, encoding: .utf8)
        let failed = await IssueEvidenceCollector.collect(subject(.feature, "ci"), root: root, githubEnabled: true)
        check("a merged associated feature does not wait for checks under the standard feature variant", failed.isComplete)
        let checkRules = DeliveryRules(integration: .directToMain, checksRequired: true, event: .none)
        let failedChecks = await IssueEvidenceCollector.collect(subject(.feature, "ci", rules: checkRules), root: root, githubEnabled: true)
        check("a variant that requires successful checks is incomplete when one failed", !failedChecks.isComplete)
    }
}

extension EditorHostTests {
    func testDeliveryEvidenceCollector() async {
        let transport = IssueEvidenceCollector.Transport(
            available: { true },
            repos: { _ in [GitHubRepo(slug: "example/project", remote: "origin", isUpstream: false)] },
            run: { await CollectorTestTransport.run($0, root: $1, git: $2, timeout: $3) }
        )
        await IssueEvidenceCollector.$transport.withValue(transport) { await CollectorChecks.run() }
    }
}

extension EditorHostTests {
    func testDeliveryCollectorUsesLiveTransportByDefault() async {
        let result = await IssueEvidenceCollector.transport.execute(["--version"], in: FileManager.default.temporaryDirectory, git: true)
        XCTAssertEqual(result.status, 0)
        XCTAssertTrue(result.stdout.hasPrefix("git version "))
    }
}
