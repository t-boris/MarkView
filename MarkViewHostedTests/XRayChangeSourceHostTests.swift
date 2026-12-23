import Foundation
import XCTest
import MarkViewCore
@testable import MarkView

extension XRayContentHostTests {
    func testChangeSourcesOnTemporaryRepository() async throws {
        let fm = FileManager.default
        let sandbox = fm.temporaryDirectory.appendingPathComponent("change-source-tests-\(UUID().uuidString)", isDirectory: true)
        let repo = sandbox.appendingPathComponent("repo", isDirectory: true)
        try? fm.createDirectory(at: repo, withIntermediateDirectories: true)
        defer { try? fm.removeItem(at: sandbox) }

        let commits = XRayChangeSourceChecks.makeRepository(repo)
        let plain = sandbox.appendingPathComponent("plain", isDirectory: true)
        XRayChangeSourceChecks.sources(of: repo, plain: plain)
        let local = XRayChangeSourceChecks.localDiff(of: repo)
        XRayChangeSourceChecks.comparisons(in: repo, local: local)
        XRayChangeSourceChecks.loads(in: repo, local: local, commits: commits)
        await XRayChangeSourceChecks.materialized(at: commits.baseSha, repo: repo, sandbox: sandbox, plain: plain)
    }
}

/// Where a change can be read from: this checkout, another branch or a commit.
private enum XRayChangeSourceChecks {
    static func check(_ condition: Bool, _ message: String, line: UInt = #line) {
        XCTAssertTrue(condition, message, line: line)
    }

    @discardableResult
    static func git(_ arguments: [String], in directory: URL) -> String {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/env")
        process.arguments = ["git", "-c", "core.hooksPath=/dev/null", "-c", "commit.gpgsign=false", "-C", directory.path] + arguments
        var environment = ProcessInfo.processInfo.environment
        environment["GIT_CONFIG_GLOBAL"] = "/dev/null"
        environment["GIT_CONFIG_SYSTEM"] = "/dev/null"
        environment["GIT_TERMINAL_PROMPT"] = "0"
        process.environment = environment
        let pipe = Pipe()
        process.standardOutput = pipe
        process.standardError = FileHandle.nullDevice
        try? process.run()
        let data = pipe.fileHandleForReading.readDataToEndOfFile()
        process.waitUntilExit()
        return String(decoding: data, as: UTF8.self).trimmingCharacters(in: .whitespacesAndNewlines)
    }

    static func makeRepository(_ repo: URL) -> (baseSha: String, sideSha: String) {
        func write(_ text: String, _ name: String) { try? text.write(to: repo.appendingPathComponent(name), atomically: true, encoding: .utf8) }

        git(["init", "-q", "-b", "main", "."], in: repo)
        git(["config", "user.email", "t@t.test"], in: repo)
        git(["config", "user.name", "t"], in: repo)
        write("one\ntwo\nthree\n", "a.txt")
        git(["add", "-A"], in: repo)
        git(["commit", "-q", "-m", "base"], in: repo)
        let baseSha = git(["rev-parse", "HEAD"], in: repo)
        // A side branch off the base with its own file.
        git(["checkout", "-q", "-b", "side"], in: repo)
        write("side file\n", "s.txt")
        git(["add", "-A"], in: repo)
        git(["commit", "-q", "-m", "side"], in: repo)
        let sideSha = git(["rev-parse", "HEAD"], in: repo)
        // The feature branch: a committed change, then an uncommitted one and a new untracked file.
        git(["checkout", "-q", "main"], in: repo)
        git(["checkout", "-q", "-b", "feature"], in: repo)
        write("one\nTWO committed\nthree\n", "a.txt")
        git(["add", "-A"], in: repo)
        git(["commit", "-q", "-m", "feature"], in: repo)
        write("one\nTWO committed\nthree edited\n", "a.txt")
        write("brand new\n", "u.txt")
        write("binary\u{0}data", "bin.dat")
        try? Data(repeating: 0x61, count: 600 * 1024).write(to: repo.appendingPathComponent("big.txt"))
        return (baseSha, sideSha)
    }

    static func sources(of repo: URL, plain: URL) {
        let fm = FileManager.default
        print("=== sources of a change ===")
        let sources = ChangeSource.list(root: repo, repo: nil, gitHub: false)
        check(sources == [PRSource(id: "local", title: "feature: all changes vs main (commits + uncommitted)")],
              "a git checkout offers its changes against the base branch, named for both sides, and no GitHub entry while the integration is off (\(sources.map(\.title)))")
        try? fm.createDirectory(at: plain, withIntermediateDirectories: true)
        check(ChangeSource.list(root: plain, repo: nil, gitHub: false).isEmpty, "a folder that is not a git checkout offers nothing")
        check(ChangeSource.baseBranch(root: repo) == "main", "the base is the repository's main branch when there is no remote")
    }

    static func localDiff(of repo: URL) -> String {
        print("\n=== the change as a diff ===")
        let local = ChangeSource.diff(for: PRSource(id: "local", title: ""), root: repo, repo: nil, gitHub: false) ?? ""
        check(local.contains("+TWO committed") && local.contains("+three edited"), "this checkout against the base holds the committed and the uncommitted change")
        check(local.contains("+++ b/u.txt") && local.contains("+brand new"), "a new file git does not track yet is added")
        check(!local.contains("bin.dat") && !local.contains("big.txt"), "a binary file and a file over 512 KB are left out")
        let headers = local.split(separator: "\n").filter { $0.hasPrefix("diff --git ") }.map(String.init)
        check(headers == ["diff --git a/a.txt b/a.txt", "diff --git a/u.txt b/u.txt"], "it covers the changed file and the new one, nothing else (\(headers))")
        check(ChangeSource.diff(for: PRSource(id: "gh:12", title: ""), root: repo, repo: nil, gitHub: false) == nil,
              "a pull request cannot be read while the GitHub integration is off")
        check(ChangeSource.fetch(number: "12", root: repo, repo: nil, gitHub: false) == nil, "nor fetched")
        return local
    }

    static func comparisons(in repo: URL, local: String) {
        print("\n=== comparisons ===")
        check(ChangeSource.comparison("cmp:main")?.reverse == false && ChangeSource.comparison("cmp:main")?.ref == "main", "cmp:<ref> compares this checkout with the ref")
        check(ChangeSource.comparison("rev:side")?.reverse == true && ChangeSource.comparison("rev:side")?.ref == "side", "rev:<ref> reads what the ref has that this checkout lacks")
        check(ChangeSource.comparison("cmp:") == nil && ChangeSource.comparison("cmp:--output=x") == nil && ChangeSource.comparison("local") == nil,
              "an empty ref, a ref that looks like an option and other sources are no comparison")
        let cmp = ChangeSource.diff(for: PRSource(id: "cmp:main", title: ""), root: repo, repo: nil, gitHub: false) ?? ""
        check(cmp == local, "comparing with the base branch gives the same change as the checkout's own")
        let rev = ChangeSource.diff(for: PRSource(id: "rev:side", title: ""), root: repo, repo: nil, gitHub: false) ?? ""
        check(rev.contains("+++ b/s.txt") && rev.contains("+side file") && !rev.contains("a.txt"), "another branch's change is read from that branch, not from the working copy")
        check(ChangeSource.diff(for: PRSource(id: "cmp:no-such-ref", title: ""), root: repo, repo: nil, gitHub: false) == nil, "an unknown ref has no diff")
    }

    static func loads(in repo: URL, local: String, commits: (baseSha: String, sideSha: String)) {
        let (baseSha, sideSha) = commits
        print("\n=== what a load needs ===")
        let loadedLocal = ChangeSource.read(PRSource(id: "local", title: ""), root: repo, repo: nil, gitHub: false)
        check(loadedLocal.diff == local && loadedLocal.checkout == nil && loadedLocal.base == baseSha, "the local change starts at the merge base with the base branch")
        let loadedSide = ChangeSource.read(PRSource(id: "rev:side", title: ""), root: repo, repo: nil, gitHub: false)
        check(loadedSide.checkout?.number == "branch-side" && loadedSide.checkout?.head == sideSha && loadedSide.checkout?.mergeBase == baseSha && loadedSide.base == baseSha,
              "another branch is read at its own head, from where it left this one")
        let sinceId = HistoricalBaseline.sourceId(for: baseSha) ?? ""
        let loadedSince = ChangeSource.read(PRSource(id: sinceId, title: ""), root: repo, repo: nil, gitHub: false)
        check(loadedSince.base == baseSha && (loadedSince.diff ?? "").contains("+TWO committed") && (loadedSince.diff ?? "").contains("+brand new"),
              "a chosen commit is the baseline itself and the diff runs to the working copy")
    }

    static func materialized(at baseSha: String, repo: URL, sandbox: URL, plain: URL) async {
        print("\n=== a file as it was ===")
        let cache = sandbox.appendingPathComponent("cache", isDirectory: true)
        let old = await ChangeSource.materialize(path: "a.txt", at: baseSha, into: cache, root: repo)
        check(old?.path == cache.appendingPathComponent("a.txt").path && (try? String(contentsOf: old!, encoding: .utf8)) == "one\ntwo\nthree\n",
              "the version at a commit is written to the cache, not to the project")
        check(await ChangeSource.materialize(path: "a.txt", at: baseSha, into: cache, root: repo) == old, "asked again, the cached file is returned")
        check(await ChangeSource.materialize(path: "nope.txt", at: baseSha, into: cache, root: repo) == nil, "a file the commit does not have gives nothing")
        check(ChangeSource.cacheRoot(root: repo, label: "PR-1").path == ChangeSource.cacheRoot(root: repo, label: "PR-1").path
              && ChangeSource.cacheRoot(root: repo, label: "PR-1") != ChangeSource.cacheRoot(root: plain, label: "PR-1")
              && ChangeSource.cacheRoot(root: repo, label: "PR-1").path.contains("MarkView/pull-requests/"),
              "a project has its own folder in MarkView's cache")
    }
}
