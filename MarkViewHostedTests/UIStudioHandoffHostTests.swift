// The pull request UI Studio collects its changes in (DEC-018), on a real repository with a bare remote and a stand-in `gh`:
// a change becomes a commit on a branch built beside the working tree, which stays on its own branch with its files modified;
// the branch is pushed and one pull request collects the commits; a refused push or pull request is said and made up for by
// the next change; a merged pull request brings the working tree's branch up to it and a new one starts.
import Foundation
import MarkViewCore
import XCTest
@testable import MarkView

/// A stand-in for `gh`: one pull request per branch, kept as files beside the script, and every call written to a log.
let handoffStandInGH = """
#!/bin/sh
dir="$(cd "$(dirname "$0")" && pwd)"
echo "$*" >> "$dir/gh-calls.log"
call="$1 $2"
head=""
while [ $# -gt 0 ]; do
  if [ "$1" = "--head" ]; then head="$2"; fi
  shift
done
file="$dir/pr-$(echo "$head" | tr '/' '_').json"
case "$call" in
"pr list")
  if [ -f "$file" ]; then cat "$file"; else echo "[]"; fi ;;
"pr create")
  if [ -f "$dir/refuse-create" ]; then echo "the stand-in refuses to open a pull request" >&2; exit 1; fi
  n=$(( $(cat "$dir/pr-count" 2>/dev/null || echo 0) + 1 ))
  echo "$n" > "$dir/pr-count"
  echo "[{\\"number\\":$n,\\"url\\":\\"https://github.com/example/app/pull/$n\\",\\"state\\":\\"OPEN\\"}]" > "$file"
  echo "https://github.com/example/app/pull/$n" ;;
*)
  echo "unexpected gh call: $call" >&2; exit 1 ;;
esac
"""

/// A project in git with a bare remote it has pushed `main` to, and the stand-in `gh` beside them.
struct HandoffRepository {
    let base: URL
    let repo: URL
    let origin: URL
    let gitHub = GitHubRepo(slug: "example/app", remote: "origin", isUpstream: false)

    init(_ name: String, main: String = "main") throws {
        base = FileManager.default.temporaryDirectory.appendingPathComponent("handoff-\(name)-\(UUID().uuidString)", isDirectory: true)
            .resolvingSymlinksInPath()
        repo = base.appendingPathComponent("repo", isDirectory: true)
        origin = base.appendingPathComponent("origin.git", isDirectory: true)
        try FileManager.default.createDirectory(at: repo.appendingPathComponent("web"), withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: origin, withIntermediateDirectories: true)
        git(["init", "--bare", "-b", main], in: origin)
        git(["init", "-b", main])
        git(["config", "user.name", "Check"])
        git(["config", "user.email", "check@example.invalid"])
        git(["config", "commit.gpgsign", "false"])
        git(["remote", "add", "origin", origin.path])
        write("<h1>Items</h1>\n", to: "web/index.html")
        write(".title { color: #333; }\n", to: "web/app.css")
        write("my notes\n", to: "notes.txt")
        write("secret.local\n.dde/\n", to: ".gitignore")
        git(["add", "-A"])
        git(["commit", "-m", "first"])
        git(["push", "-u", "origin", main])
        let script = base.appendingPathComponent("gh")
        try handoffStandInGH.write(to: script, atomically: true, encoding: .utf8)
        try FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: script.path)
        GitHubClient.setTestGHExecutable(script)
    }

    func remove() {
        GitHubClient.setTestGHExecutable(nil)
        try? FileManager.default.removeItem(at: base)
    }

    /// Runs real git; the standard output, trimmed.
    @discardableResult
    func git(_ arguments: [String], in folder: URL? = nil) -> String {
        let result = Subprocess.runBlocking(SubprocessSpec(executable: "/usr/bin/env", arguments: ["git"] + arguments, cwd: folder ?? repo,
                                                           timeout: 30, maxOutputBytes: 1 << 20))
        return result.stdout.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    func write(_ text: String, to path: String) {
        let url = repo.appendingPathComponent(path)
        try? FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try? text.write(to: url, atomically: true, encoding: .utf8)
    }

    /// The calls of the stand-in `gh` that start with `prefix`.
    func calls(_ prefix: String) -> [String] {
        let log = (try? String(contentsOf: base.appendingPathComponent("gh-calls.log"), encoding: .utf8)) ?? ""
        return log.split(separator: "\n").map(String.init).filter { $0.hasPrefix(prefix) }
    }

    /// GitHub's side of a pull request that ended: merged into the base branch (a fast-forward of the bare remote), or closed.
    func end(_ record: StudioHandoffRecord, merged: Bool) {
        if merged { git(["update-ref", "refs/heads/" + record.base, "refs/heads/" + record.branch], in: origin) }
        let state = merged ? "MERGED" : "CLOSED"
        let file = base.appendingPathComponent("pr-" + record.branch.replacingOccurrences(of: "/", with: "_") + ".json")
        try? "[{\"number\":\(record.number ?? 0),\"url\":\"\(record.url ?? "")\",\"state\":\"\(state)\"}]".write(to: file, atomically: true, encoding: .utf8)
    }

    func add(_ paths: [String], _ subject: String, to records: [StudioHandoffRecord]) async -> StudioHandoffGit.Outcome {
        await StudioHandoffGit(root: repo, repo: gitHub)
            .add(StudioHandoffChange(paths: paths, subject: subject, body: "Passed: Application rebuilt and reloaded", title: "UI Studio: " + subject),
                 to: records)
    }
}

/// A stand-in for `gh` of a signed-in account: the account's own call answers, every list is empty.
private let signedInStandInGH = """
#!/bin/sh
if [ "$1 $2 $3" = "api -i user" ]; then
  printf 'HTTP/2.0 200 OK\\r\\nX-Oauth-Scopes: repo\\r\\n\\r\\n{"login":"someone"}'
else
  echo "[]"
fi
"""

final class UIStudioHandoffHostTests: XCTestCase {
    /// The window gives UI Studio a repository to push to only while the GitHub integration is on and its account is known;
    /// without one, UI Studio commits nothing.
    @MainActor func testTheWindowGivesARepositoryToPushToOnlyWhileGitHubIsOnAndSignedIn() async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("handoff-window-" + UUID().uuidString).resolvingSymlinksInPath()
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }
        for arguments in [["init", "-q", "-b", "main"], ["remote", "add", "origin", "https://github.com/example/app.git"],
                          ["remote", "add", "upstream", "https://github.com/source/app.git"]] {
            _ = await GitHubClient.execute(arguments, in: root, git: true, timeout: 15)
        }
        let script = root.appendingPathComponent("gh")
        try signedInStandInGH.write(to: script, atomically: true, encoding: .utf8)
        try FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: script.path)
        GitHubClient.setTestGHExecutable(script)
        defer { GitHubClient.setTestGHExecutable(nil) }
        let settings = Settings.standard
        let previous = settings.stored(Setting.gitHubEnabled)
        settings.set(true, for: Setting.gitHubEnabled)
        defer {
            if let previous { settings.set(previous, for: Setting.gitHubEnabled) } else { settings.remove(Setting.gitHubEnabled) }
        }
        let window = WorkspaceManager(prompts: QAPlayerPrompts(), recentFilesURL: root.appendingPathComponent("recent.json"))
        defer { window.flow.gitHub.reset(); window.composition.close() }
        let studio = window.toolTabs.uiStudio
        XCTAssertNil(studio.studioPushRepository(), "A window that has not looked at GitHub gives no repository")

        window.flow.gitHub.setup(root: root)
        for _ in 0..<500 where window.flow.gitHub.account == nil { try await Task.sleep(nanoseconds: 10_000_000) }
        XCTAssertEqual(window.flow.gitHub.account?.login, "someone")
        XCTAssertEqual(studio.studioPushRepository(), GitHubRepo(slug: "example/app", remote: "origin", isUpstream: false),
                       "The project's own repository, never the one it was forked from")

        settings.set(false, for: Setting.gitHubEnabled)
        XCTAssertNil(studio.studioPushRepository(), "The integration is off: nothing is committed or pushed")
        settings.set(true, for: Setting.gitHubEnabled)
        window.flow.gitHub.reset()
        XCTAssertNil(studio.studioPushRepository(), "No account is known: nothing is committed or pushed")
    }

    func testChangesAreCommitsOnABranchBesideTheWorkingTreeInOnePullRequest() async throws {
        let project = try HandoffRepository("collect")
        defer { project.remove() }
        let start = project.git(["rev-parse", "HEAD"])
        // The change, the person's own edit of another file, and files that must never be committed.
        project.write("<h1>All items</h1>\n", to: "web/index.html")
        project.write("my notes, continued\n", to: "notes.txt")
        project.write("token\n", to: "secret.local")
        project.write("{}\n", to: ".dde/studio/history.json")

        let first = await project.add(["web/index.html", "secret.local", ".dde/studio/history.json"], "Rename the heading", to: [])
        let record = try XCTUnwrap(first.record, first.problem ?? "no record")
        XCTAssertNil(first.problem)
        XCTAssertTrue(record.branch.hasPrefix("ui-studio/") && record.branch.hasSuffix("-1"), record.branch)
        XCTAssertEqual([record.base, String(record.changes), String(record.number ?? 0)], ["main", "1", "1"])
        XCTAssertEqual(first.records, [record])
        // The working tree is where it was: its branch, its commit, its modified files, nothing staged.
        XCTAssertEqual(project.git(["rev-parse", "--abbrev-ref", "HEAD"]), "main")
        XCTAssertEqual(project.git(["rev-parse", "HEAD"]), start)
        XCTAssertEqual(project.git(["status", "--porcelain"]), "M notes.txt\n M web/index.html")
        XCTAssertEqual(project.git(["diff", "--cached", "--name-only"]), "")
        // The commit holds the file of the change and nothing else, on top of the commit the tree is on, and is on the remote.
        XCTAssertEqual(project.git(["show", "--name-only", "--format=", record.branch]), "web/index.html")
        XCTAssertEqual(project.git(["show", record.branch + ":web/index.html"]), "<h1>All items</h1>")
        XCTAssertEqual(project.git(["show", record.branch + ":notes.txt"]), "my notes")
        XCTAssertEqual(project.git(["rev-parse", record.branch + "^"]), start)
        XCTAssertEqual(project.git(["log", "-1", "--format=%s%n%b", record.branch]), "Rename the heading\nPassed: Application rebuilt and reloaded")
        XCTAssertEqual(project.git(["rev-parse", "refs/heads/" + record.branch], in: project.origin), project.git(["rev-parse", record.branch]))
        XCTAssertEqual(first.commit, String(project.git(["rev-parse", record.branch]).prefix(7)))
        let created = project.calls("pr create")
        XCTAssertEqual(created.count, 1)
        XCTAssertTrue(created.first?.contains("--base main --head \(record.branch)") == true, created.first ?? "")

        // A second change is a second commit in the same pull request.
        project.write(".title { color: #000; }\n", to: "web/app.css")
        let second = await project.add(["web/app.css"], "Darker title", to: first.records)
        XCTAssertNil(second.problem)
        XCTAssertEqual([second.record?.branch, second.record?.number.map(String.init), second.record.map { String($0.changes) }],
                       [record.branch, "1", "2"])
        XCTAssertEqual(project.git(["rev-list", "--count", "main.." + record.branch]), "2")
        XCTAssertEqual(project.git(["show", "--name-only", "--format=", record.branch]), "web/app.css")
        XCTAssertEqual(project.calls("pr create").count, 1)

        // Undo is one more commit: the file as it is now.
        project.write("<h1>Items</h1>\n", to: "web/index.html")
        let undone = await project.add(["web/index.html"], "Undo: Rename the heading", to: second.records)
        XCTAssertNil(undone.problem)
        XCTAssertEqual(undone.record?.changes, 3)
        XCTAssertEqual(project.git(["show", record.branch + ":web/index.html"]), "<h1>Items</h1>")
        XCTAssertEqual(project.git(["rev-parse", "refs/heads/" + record.branch], in: project.origin), project.git(["rev-parse", record.branch]))

        // Files that are what the branch already has make no commit.
        let same = await project.add(["web/index.html"], "Nothing new", to: undone.records)
        XCTAssertNil(same.commit)
        XCTAssertNil(same.problem)
        XCTAssertEqual(same.record?.changes, 3)

        // A pull request closed without a merge is left alone, with its branch; the next change starts a new one.
        project.end(try XCTUnwrap(same.record), merged: false)
        project.write(".title { color: #111; }\n", to: "web/app.css")
        let after = await project.add(["web/app.css"], "Nearly black title", to: same.records)
        XCTAssertNil(after.problem)
        XCTAssertTrue(after.record?.branch.hasSuffix("-2") == true, after.record?.branch ?? "nil")
        XCTAssertEqual([after.record?.number, after.record?.changes], [2, 1])
        XCTAssertEqual(after.records.count, 1)
        XCTAssertFalse(project.git(["rev-parse", "--verify", "--quiet", "refs/heads/" + record.branch]).isEmpty)
        XCTAssertEqual(project.git(["rev-parse", "HEAD"]), start)
    }

    func testARefusedPushOrPullRequestIsSaidAndTheNextChangeMakesUpForIt() async throws {
        let project = try HandoffRepository("refused")
        defer { project.remove() }
        project.git(["remote", "set-url", "origin", project.base.appendingPathComponent("missing.git").path])
        project.write("<h1>All items</h1>\n", to: "web/index.html")
        let first = await project.add(["web/index.html"], "Rename the heading", to: [])
        let record = try XCTUnwrap(first.record, first.problem ?? "no record")
        XCTAssertTrue(first.problem?.hasPrefix("Committed on \(record.branch), not pushed: ") == true, first.problem ?? "nil")
        XCTAssertNotNil(first.commit)
        XCTAssertEqual([record.changes, record.number ?? 0], [1, 0])
        XCTAssertEqual(project.git(["show", "--name-only", "--format=", record.branch]), "web/index.html")
        XCTAssertTrue(project.calls("pr create").isEmpty)

        // The remote is back, GitHub refuses the pull request: both commits are pushed, and that is said.
        project.git(["remote", "set-url", "origin", project.origin.path])
        try "".write(to: project.base.appendingPathComponent("refuse-create"), atomically: true, encoding: .utf8)
        project.write(".title { color: #000; }\n", to: "web/app.css")
        let second = await project.add(["web/app.css"], "Darker title", to: first.records)
        XCTAssertTrue(second.problem?.hasPrefix("Pushed \(record.branch); the pull request was not opened: ") == true, second.problem ?? "nil")
        XCTAssertTrue(second.problem?.contains("the stand-in refuses to open a pull request") == true, second.problem ?? "nil")
        XCTAssertEqual(project.git(["rev-list", "--count", "main..refs/heads/" + record.branch], in: project.origin), "2")
        XCTAssertNil(second.record?.number)

        // The next change opens it.
        try FileManager.default.removeItem(at: project.base.appendingPathComponent("refuse-create"))
        project.write("my notes\nmore\n", to: "notes.txt")
        let third = await project.add(["notes.txt"], "More notes", to: second.records)
        XCTAssertNil(third.problem)
        XCTAssertEqual([third.record?.number, third.record?.changes], [1, 3])
        XCTAssertEqual(third.record?.url, "https://github.com/example/app/pull/1")
    }

    func testAMergedPullRequestBringsTheBranchUpToItAndANewOneStarts() async throws {
        let project = try HandoffRepository("merged")
        defer { project.remove() }
        project.write("<h1>All items</h1>\n", to: "web/index.html")
        project.write("my notes, continued\n", to: "notes.txt")
        let first = await project.add(["web/index.html"], "Rename the heading", to: [])
        let record = try XCTUnwrap(first.record, first.problem ?? "no record")
        project.end(record, merged: true)
        let merged = project.git(["rev-parse", "refs/heads/main"], in: project.origin)

        project.write(".title { color: #000; }\n", to: "web/app.css")
        let second = await project.add(["web/app.css"], "Darker title", to: first.records)
        XCTAssertNil(second.problem)
        XCTAssertEqual(second.notes, [])
        // main is where GitHub's main is; the merged file is no longer modified, the person's own edit still is.
        XCTAssertEqual(project.git(["rev-parse", "--abbrev-ref", "HEAD"]), "main")
        XCTAssertEqual(project.git(["rev-parse", "HEAD"]), merged)
        XCTAssertEqual(project.git(["status", "--porcelain"]), "M notes.txt\n M web/app.css")
        XCTAssertEqual(project.git(["diff", "--cached", "--name-only"]), "")
        // A new branch from the merged commit, a new pull request; the merged branch is gone here.
        let next = try XCTUnwrap(second.record)
        XCTAssertTrue(next.branch.hasSuffix("-2"), next.branch)
        XCTAssertEqual([next.number, next.changes], [2, 1])
        XCTAssertEqual(next.paths, ["web/app.css"])
        XCTAssertEqual(second.records, [next])
        XCTAssertEqual(project.git(["rev-parse", next.branch + "^"]), merged)
        XCTAssertEqual(project.git(["show", "--name-only", "--format=", next.branch]), "web/app.css")
        XCTAssertEqual(project.git(["rev-parse", "--verify", "--quiet", "refs/heads/" + record.branch]), "")
    }

    func testABranchThatCannotBeBroughtUpIsSaidAndTheChangeStillGoesToANewPullRequest() async throws {
        let project = try HandoffRepository("behind")
        defer { project.remove() }
        let start = project.git(["rev-parse", "HEAD"])
        project.write("<h1>All items</h1>\n", to: "web/index.html")
        let first = await project.add(["web/index.html"], "Rename the heading", to: [])
        let record = try XCTUnwrap(first.record, first.problem ?? "no record")
        project.end(record, merged: true)
        // The person went on in the merged file: a pull would overwrite it, so main stays.
        project.write("<h1>All items of the team</h1>\n", to: "web/index.html")
        project.write(".title { color: #000; }\n", to: "web/app.css")

        let second = await project.add(["web/app.css"], "Darker title", to: first.records)
        XCTAssertNil(second.problem)
        XCTAssertEqual(second.notes.count, 1)
        XCTAssertTrue(second.notes.first?.hasPrefix("main was not brought up to the merged pull request #1: ") == true, second.notes.first ?? "")
        XCTAssertEqual(project.git(["rev-parse", "HEAD"]), start)
        XCTAssertEqual(project.git(["status", "--porcelain"]), "M web/app.css\n M web/index.html")
        XCTAssertEqual(project.git(["diff", "--cached", "--name-only"]), "")
        XCTAssertEqual([second.record?.number, second.record?.changes], [2, 1])
        XCTAssertEqual(project.git(["show", "--name-only", "--format=", try XCTUnwrap(second.record).branch]), "web/app.css")
    }

    func testABranchThatIsNotOnGitHubAndADetachedTreeCollectNothing() async throws {
        let project = try HandoffRepository("local")
        defer { project.remove() }
        project.git(["switch", "-c", "feature/local"])
        project.write("<h1>All items</h1>\n", to: "web/index.html")
        let local = await project.add(["web/index.html"], "Rename the heading", to: [])
        XCTAssertTrue(local.problem?.hasPrefix("The branch feature/local is not on GitHub yet.") == true, local.problem ?? "nil")
        XCTAssertNil(local.commit)
        XCTAssertEqual(local.records, [])

        project.git(["switch", "--detach", "-q"])
        let detached = await project.add(["web/index.html"], "Rename the heading", to: [])
        XCTAssertEqual(detached.problem, "The working tree is not on a branch, so the change was not added to a pull request.")
        XCTAssertEqual(project.git(["for-each-ref", "refs/heads/ui-studio"]), "")
        XCTAssertTrue(project.calls("pr").isEmpty)

        // A pushed feature branch collects its own pull request, into itself.
        project.git(["switch", "-q", "feature/local"])
        project.git(["push", "-q", "-u", "origin", "feature/local"])
        let pushed = await project.add(["web/index.html"], "Rename the heading", to: [])
        XCTAssertNil(pushed.problem)
        XCTAssertEqual(pushed.record?.base, "feature/local")
        XCTAssertTrue(project.calls("pr create").first?.contains("--base feature/local") == true)
        XCTAssertEqual(project.git(["rev-parse", "--abbrev-ref", "HEAD"]), "feature/local")
    }
}
