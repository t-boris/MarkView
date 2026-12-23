import Foundation
import MarkViewCore
import os
import XCTest
@testable import MarkView

private func check(_ name: String, _ condition: Bool, line: UInt = #line) {
    XCTAssertTrue(condition, name, line: line)
}

@discardableResult
private func git(_ arguments: [String], in directory: URL) -> (status: Int32, out: String) {
    let process = Process()
    process.executableURL = URL(fileURLWithPath: "/usr/bin/git")
    process.arguments = ["-c", "user.name=Test", "-c", "user.email=test@example.com", "-c", "commit.gpgsign=false",
                         "-c", "init.defaultBranch=main", "-c", "protocol.file.allow=always"] + arguments
    process.currentDirectoryURL = directory
    var env = ProcessInfo.processInfo.environment
    env["GIT_CONFIG_GLOBAL"] = "/dev/null"; env["GIT_CONFIG_SYSTEM"] = "/dev/null"; env["GIT_TERMINAL_PROMPT"] = "0"
    process.environment = env
    let pipe = Pipe()
    process.standardOutput = pipe
    process.standardError = pipe
    try! process.run()
    let data = pipe.fileHandleForReading.readDataToEndOfFile()
    process.waitUntilExit()
    return (process.terminationStatus, String(decoding: data, as: UTF8.self).trimmingCharacters(in: .whitespacesAndNewlines))
}

/// The Git repositories of the validity tests, all below one temporary folder.
@MainActor final class BugValidityRepositories {
    let fm = FileManager.default
    let work: URL

    init(work: URL) { self.work = work }

    let runner: BugValidity.GitRunner = { arguments, directory, _ in
        let r = git(arguments, in: directory)
        return BugValidity.GitOutput(status: r.status, stdout: r.out, stderr: r.status == 0 ? "" : r.out)
    }

        func write(_ text: String, to path: String, in root: URL) {
            let url = root.appendingPathComponent(path)
            try! fm.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
            try! text.write(to: url, atomically: true, encoding: .utf8)
        }

        func repo(_ name: String) -> URL {
            let url = work.appendingPathComponent(name)
            try! fm.createDirectory(at: url, withIntermediateDirectories: true)
            git(["init", "-q", "-b", "main"], in: url)
            return url
        }

        func commit(_ message: String, in root: URL) {
            git(["add", "-A"], in: root)
            git(["commit", "-q", "-m", message], in: root)
        }

        func head(_ ref: String, in root: URL) -> String { git(["rev-parse", ref], in: root).out }

    // MARK: - Baseline: an identifiable revision of main (REQ-001, DEC-002)

    /// A project with a remote: origin/main is the baseline, and a local main commit that was never pushed is not.
    func makeProjectWithRemote() -> (project: URL, mainTip: String) {
        let upstream = work.appendingPathComponent("upstream.git")
        try! fm.createDirectory(at: upstream, withIntermediateDirectories: true)
        git(["init", "-q", "--bare", "-b", "main"], in: upstream)
        let project = repo("project")
        write("old behaviour\n", to: "Sources/Feature.swift", in: project)
        write("# BUG-001\n", to: "docs/bugs/BUG-001.md", in: project)
        commit("Initial commit", in: project)
        git(["remote", "add", "origin", upstream.path], in: project)
        git(["push", "-q", "-u", "origin", "main"], in: project)
        let pushed = head("HEAD", in: project)

        write("fixed behaviour on a pushed commit\n", to: "Sources/Fixed.swift", in: project)
        commit("Fix BUG-001: handle the empty list (#41)", in: project)
        git(["push", "-q", "origin", "main"], in: project)
        let mainTip = head("HEAD", in: project)

        // A local-only commit on main, a feature branch with a fix, and uncommitted work.
        write("only in an unpushed commit\n", to: "Sources/LocalOnly.swift", in: project)
        commit("Unpushed work", in: project)
        git(["checkout", "-q", "-b", "feature/other-fix"], in: project)
        write("only on a feature branch\n", to: "Sources/BranchFix.swift", in: project)
        commit("Fix only on a branch", in: project)
        write("modified but not committed\n", to: "Sources/Feature.swift", in: project)
        write("untracked file\n", to: "Sources/Untracked.swift", in: project)
        return (project, mainTip)
    }

    func checkBaseline(project: URL, mainTip: String) async -> BugValidity.Baseline? {
        let baseline = await BugValidity.resolveMain(root: project, git: runner)
        check("main is identified: origin/main wins over the local main", baseline?.ref == "origin/main")
        check("the baseline is one commit: the tip of origin/main, not the unpushed commit or the branch", baseline?.commit == mainTip && baseline?.commit != head("HEAD", in: project))
        check("the baseline carries the commit's date and subject", (baseline?.date.count ?? 0) == 10 && baseline?.subject == "Fix BUG-001: handle the empty list (#41)")
        check("the baseline label names the ref and the short commit", baseline?.label.contains("`origin/main`") == true && baseline?.label.contains(String(mainTip.prefix(10))) == true)
        return baseline
    }

    func checkExport(of baseline: BugValidity.Baseline, project: URL) async {
        let exported = await BugValidity.exportMain(baseline, root: project, git: runner)
        check("main is exported", exported != nil)
        if let exported {
            func has(_ path: String) -> Bool { fm.fileExists(atPath: exported.tree.appendingPathComponent(path).path) }
            check("the export holds what main holds", has("Sources/Fixed.swift") && has("docs/bugs/BUG-001.md"))
            check("a fix only on another branch cannot appear in the export", !has("Sources/BranchFix.swift"))
            check("a commit that was never pushed to main cannot appear in the export", !has("Sources/LocalOnly.swift"))
            check("uncommitted and untracked work cannot appear in the export", !has("Sources/Untracked.swift"))
            check("a modified file is exported as committed", (try? String(contentsOf: exported.tree.appendingPathComponent("Sources/Feature.swift"), encoding: .utf8)) == "old behaviour\n")
            check("the export is not the working tree", exported.tree.standardizedFileURL.path != project.standardizedFileURL.path
                  && !exported.tree.path.hasPrefix(project.path))
            let tree = exported.tree
            exported.remove()
            check("removing the export removes its folder", !fm.fileExists(atPath: tree.path))
        }
    }

    // The hints: commits on main that mention the report.
    func checkCommitHints(on baseline: BugValidity.Baseline, project: URL) async {
        let hints = await BugValidity.commitHints(key: "BUG-001", issues: [41, 99], baseline: baseline, root: project, git: runner)
        check("commit hints find the commits that mention the report or its issue", hints.count == 1 && hints[0].contains("Fix BUG-001"))
        check("no hint when nothing mentions it", await BugValidity.commitHints(key: "BUG-777", issues: [], baseline: baseline, root: project, git: runner).isEmpty)
    }

    // A repository with only a local main, one with only master, one without commits, and a folder that is no repository.
    func checkRepositoriesWithoutRemote() async {
        let localOnly = repo("local-only")
        write("a\n", to: "a.txt", in: localOnly)
        commit("one", in: localOnly)
        let local = await BugValidity.resolveMain(root: localOnly, git: runner)
        check("without a remote the local main is the baseline", local?.ref == "main" && local?.commit == head("main", in: localOnly))

        let masterRepo = work.appendingPathComponent("master-repo")
        try! fm.createDirectory(at: masterRepo, withIntermediateDirectories: true)
        git(["init", "-q", "-b", "master"], in: masterRepo)
        write("a\n", to: "a.txt", in: masterRepo)
        commit("one", in: masterRepo)
        check("a repository whose main branch is called master uses it", await BugValidity.resolveMain(root: masterRepo, git: runner)?.ref == "master")

        let onlyBranch = repo("only-branch")
        write("a\n", to: "a.txt", in: onlyBranch)
        commit("one", in: onlyBranch)
        git(["checkout", "-q", "-b", "work"], in: onlyBranch)
        git(["branch", "-q", "-D", "main"], in: onlyBranch)
        check("a repository without a main branch has no baseline: inconclusive, never a guess", await BugValidity.resolveMain(root: onlyBranch, git: runner) == nil)

        let empty = repo("empty")
        check("a repository without commits has no baseline", await BugValidity.resolveMain(root: empty, git: runner) == nil)
        let plain = work.appendingPathComponent("plain-folder")
        try! fm.createDirectory(at: plain, withIntermediateDirectories: true)
        check("a folder that is not a repository has no baseline", await BugValidity.resolveMain(root: plain, git: runner) == nil)
    }

    // A project below the repository root keeps project-relative paths.
    func checkProjectBelowRepositoryRoot() async {
        let mono = repo("mono")
        write("app\n", to: "app/Sources/App.swift", in: mono)
        write("other\n", to: "other/File.swift", in: mono)
        commit("mono", in: mono)
        let sub = await BugValidity.resolveMain(root: mono.appendingPathComponent("app"), git: runner)
        check("the project folder inside the repository is recorded", sub?.prefix == "app/")
        if let sub, let subExport = await BugValidity.exportMain(sub, root: mono.appendingPathComponent("app"), git: runner) {
            check("the export of a sub-project holds project-relative paths only",
                  fm.fileExists(atPath: subExport.tree.appendingPathComponent("Sources/App.swift").path)
                  && !fm.fileExists(atPath: subExport.tree.appendingPathComponent("other/File.swift").path))
            subExport.remove()
        } else { check("the export of a sub-project works", false) }
    }

    func checkFailedExport(project: URL) async {
        let runner = self.runner
        let missing = BugValidity.Baseline(ref: "origin/main", commit: String(repeating: "0", count: 40))
        let failedExportPath = OSAllocatedUnfairLock(initialState: Optional<URL>.none)
        let recordingRunner: BugValidity.GitRunner = { arguments, directory, timeout in
            if let output = arguments.first(where: { $0.hasPrefix("--output=") }) {
                let tar = URL(fileURLWithPath: String(output.dropFirst("--output=".count)))
                failedExportPath.withLock { $0 = tar.deletingLastPathComponent() }
            }
            return await runner(arguments, directory, timeout)
        }
        check("an export that fails is nil (the outcome is then inconclusive)", await BugValidity.exportMain(missing, root: project, git: recordingRunner) == nil)
        let failedContainer = failedExportPath.withLock { $0 }
        check("a failed export leaves nothing behind", failedContainer.map { !fm.fileExists(atPath: $0.path) } == true)
    }
}
