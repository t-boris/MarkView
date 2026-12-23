import Combine
import Foundation
#if canImport(MarkViewCore)
import MarkViewCore
#endif

extension GitClient {
    // MARK: - Refresh

    func refresh() async {
        guard let dir = workingDirectory, !Task.isCancelled else { return }

        // Check if git repo
        let gitDir = dir.appendingPathComponent(".git")
        isGitRepo = FileManager.default.fileExists(atPath: gitDir.path)
        if !isGitRepo {
            // Check parent dirs
            var check = dir.deletingLastPathComponent()
            for _ in 0..<5 {
                if FileManager.default.fileExists(atPath: check.appendingPathComponent(".git").path) {
                    isGitRepo = true
                    break
                }
                check = check.deletingLastPathComponent()
            }
        }
        guard isGitRepo else { return }

        // Branch
        let current = (await run("git", "rev-parse", "--abbrev-ref", "HEAD", in: dir) ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        // The window closed or the folder changed while git was asked: the answer is of no one now.
        guard !Task.isCancelled else { return }
        branch = current
        branchReports.send(branch)
        await loadBranches(in: dir)
        await loadWorktrees(in: dir)

        await refreshStatus()

        await loadHistory(in: dir)

    }

    func loadMoreHistory() async {
        guard let dir = workingDirectory, !loadingHistory else { return }
        historyLimit += 200
        await loadHistory(in: dir)
    }

    private func loadHistory(in dir: URL) async {
        loadingHistory = true
        defer { loadingHistory = false }
        let limit = historyLimit, branchAtStart = branch
        let logOutput = await run("git", "log", "--all", "HEAD", "--topo-order", "--format=%H%x1f%s%x1f%an%x1f%ar%x1f%P%x1f%D%x1e", "-\(limit + 1)", in: dir) ?? ""
        guard !Task.isCancelled else { return }
        let commits: [GitCommit] = logOutput.components(separatedBy: "\u{1e}").compactMap { record in
            let parts = record.trimmingCharacters(in: .newlines).components(separatedBy: "\u{1f}")
            guard parts.count == 6, !parts[0].isEmpty else { return nil }
            return GitCommit(hash: parts[0], message: parts[1], author: parts[2], date: parts[3],
                             parents: parts[4].split(separator: " ").map(String.init), refs: parts[5])
        }
        guard workingDirectory == dir, historyLimit == limit, branch == branchAtStart else { return }
        hasMoreCommits = commits.count > limit
        commitLog = Array(commits.prefix(limit))
    }

    /// Only the work tree's state (no branches or log): cheap enough to repeat while the app is in front.
    func refreshStatus() async {
        guard let dir = workingDirectory, isGitRepo else { return }
        // Status — porcelain v2 with every untracked file and the ignored paths.
        // A background status must not contend with a branch switch for the index lock.
        let statusArgs = ["git", "--no-optional-locks", "status", "--porcelain=v2", "-z", "--branch", "--untracked-files=all", "--ignored=matching"]
        let parsed = GitRepoStatus.parse(await run(statusArgs, in: dir) ?? "")
        guard !Task.isCancelled else { return }
        apply(parsed)
        let current = Self.operation(in: dir)
        if current != operationInProgress { operationInProgress = current }
        await refreshStashCount(in: dir)
        guard !Task.isCancelled else { return }
        await refreshCleanTracked(in: dir, changed: parsed.changedPaths)
    }

    /// Publishes a new status, and follows a branch that moved.
    private func apply(_ parsed: GitRepoStatus) {
        let changed = parsed != repoStatus
        // The branch moved under us (an agent or a terminal switched it): the header, the branch lists and
        // the log follow, not just the file rows.
        let branchMoved = !repoStatus.head.isEmpty && !parsed.head.isEmpty && parsed.head != repoStatus.head
        if changed {
            repoStatus = parsed
            changedFiles = parsed.entries.compactMap(Self.changedFile)
        }
        if branchMoved {
            branch = parsed.head == "(detached)" ? "HEAD" : parsed.head
            branchReports.send(branch)
            tasks.store(Task { await refresh() }, for: "branch-moved")
        }
    }

    private func refreshStashCount(in dir: URL) async {
        let stashes = (await run(["git", "stash", "list"], in: dir) ?? "").split(separator: "\n").count
        guard !Task.isCancelled else { return }
        if stashes != stashCount { stashCount = stashes }
    }

    private func refreshCleanTracked(in dir: URL, changed: Set<String>) async {
        if showTracked {
            let listing = await run(["git", "ls-files", "-z"], in: dir) ?? ""
            guard !Task.isCancelled else { return }
            cleanTracked = GitRepoStatus.cleanTracked(lsFiles: listing, changed: changed)
        } else if !cleanTracked.isEmpty {
            cleanTracked = []
        }
    }

    /// A merge, rebase, cherry-pick or revert that stopped (its marker is in the repository's .git folder).
    nonisolated private static func operation(in dir: URL) -> String? {
        let git = dir.appendingPathComponent(".git")
        var isDirectory: ObjCBool = false
        guard FileManager.default.fileExists(atPath: git.path, isDirectory: &isDirectory), isDirectory.boolValue else { return nil }
        let markers = [("MERGE_HEAD", "merge"), ("rebase-merge", "rebase"), ("rebase-apply", "rebase"),
                       ("CHERRY_PICK_HEAD", "cherry-pick"), ("REVERT_HEAD", "revert")]
        return markers.first { FileManager.default.fileExists(atPath: git.appendingPathComponent($0.0).path) }?.1
    }

    // MARK: - Branches

    /// The repository's working copies, each with its number of changed paths. A single copy is not worth
    /// listing, so the list stays empty then.
    private func loadWorktrees(in dir: URL) async {
        var list = GitWorktree.parse(await run("git", "worktree", "list", "--porcelain", in: dir) ?? "")
        guard !Task.isCancelled else { return }
        guard list.count > 1 else { worktrees = []; return }
        for index in list.indices where !list[index].isBare {
            let status = await run("git", "--no-optional-locks", "status", "--porcelain", "--untracked-files=normal", in: URL(fileURLWithPath: list[index].path))
            list[index].changes = status?.split(separator: "\n").count
        }
        guard !Task.isCancelled else { return }
        worktrees = list
    }

    private func loadBranches(in dir: URL) async {
        let output = await run("git", "for-each-ref", "--sort=-committerdate", "--format=%(refname)",
                               "refs/heads", "refs/remotes", in: dir) ?? ""
        guard !Task.isCancelled else { return }
        var local: [String] = [], remote: [String] = []
        for ref in output.components(separatedBy: "\n") {
            if ref.hasPrefix("refs/heads/") {
                local.append(String(ref.dropFirst("refs/heads/".count)))
            } else if ref.hasPrefix("refs/remotes/"), !ref.hasSuffix("/HEAD") {
                remote.append(String(ref.dropFirst("refs/remotes/".count)))
            }
        }
        localBranches = local
        // A remote branch that already has a local one is reached through the local one.
        remoteBranches = remote.filter { name in
            guard let slash = name.firstIndex(of: "/") else { return false }
            return !local.contains(String(name[name.index(after: slash)...]))
        }
    }
}
