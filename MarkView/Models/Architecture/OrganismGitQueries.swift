import Foundation
import MarkViewCore

/// The git facts a Code Organism tab offers. Each call runs git: call it off the main thread.
enum OrganismGitQueries {
    static func resolveCommit(_ rev: String, repoRoot: URL) -> String? {
        let result = Subprocess.runBlocking(SubprocessSpec(
            executable: "/usr/bin/env",
            arguments: ["git", "-C", repoRoot.path, "rev-parse", "--verify", "\(rev)^{commit}"],
            timeout: 10,
            maxOutputBytes: 4096
        ).with { $0.stderrRouting = .discard })
        guard result.succeeded else { return nil }
        let sha = result.stdout.trimmingCharacters(in: .whitespacesAndNewlines)
        return OrganismSnapshotIdentity.isValidCommitHash(sha) ? sha : nil
    }

    static func branches(repoRoot: URL) -> [CodeOrganismStore.BranchSummary] {
        let result = Subprocess.runBlocking(SubprocessSpec(
            executable: "/usr/bin/env",
            arguments: [
                "git", "-C", repoRoot.path, "for-each-ref",
                "--sort=-committerdate",
                "--format=%(HEAD)%1f%(refname:short)%1f%(objectname)%1f%(refname)",
                "refs/heads", "refs/remotes/origin"
            ],
            timeout: 10,
            maxOutputBytes: 64 * 1024
        ).with { $0.stderrRouting = .discard })
        guard result.succeeded else { return [] }
        var seenNames = Set<String>()
        var parsed: [CodeOrganismStore.BranchSummary] = []
        for line in result.stdout.split(separator: "\n", omittingEmptySubsequences: true) {
            guard let branch = branch(from: line), seenNames.insert(branch.name).inserted else { continue }
            parsed.append(branch)
        }
        // Keep primary branches (main/master, origin/main, current branch) near the top while preserving recency order.
        return parsed.enumerated().sorted { lhs, rhs in
            let lp = priority(lhs.element), rp = priority(rhs.element)
            return lp != rp ? lp < rp : lhs.offset < rhs.offset
        }.prefix(35).map(\.element)
    }

    private static func branch(from line: Substring) -> CodeOrganismStore.BranchSummary? {
        let parts = line.split(separator: "\u{1F}", maxSplits: 3, omittingEmptySubsequences: false)
        guard parts.count == 4 else { return nil }
        let name = String(parts[1]).trimmingCharacters(in: .whitespacesAndNewlines)
        let sha = String(parts[2]).trimmingCharacters(in: .whitespacesAndNewlines)
        guard !name.isEmpty, name != "origin/HEAD", !name.hasSuffix("/HEAD"),
              OrganismSnapshotIdentity.isValidCommitHash(sha) else { return nil }
        return CodeOrganismStore.BranchSummary(
            name: name,
            sha: sha,
            shortSha: String(sha.prefix(7)),
            isCurrent: parts[0] == "*",
            isRemote: String(parts[3]).hasPrefix("refs/remotes/")
        )
    }

    private static func priority(_ branch: CodeOrganismStore.BranchSummary) -> Int {
        if branch.name == "main" || branch.name == "master" { return 0 }
        if branch.name == "origin/main" || branch.name == "origin/master" { return 1 }
        if branch.isCurrent { return 2 }
        return branch.isRemote ? 4 : 3
    }

    static func recentCommits(repoRoot: URL) -> [CodeOrganismStore.CommitSummary] {
        let result = Subprocess.runBlocking(SubprocessSpec(
            executable: "/usr/bin/env",
            arguments: ["git", "-C", repoRoot.path, "log", "-n", "30", "--no-color", "--format=%H%x1f%ct%x1f%s"],
            timeout: 10,
            maxOutputBytes: 64 * 1024
        ).with { $0.stderrRouting = .discard })
        guard result.succeeded else { return [] }
        return result.stdout.split(separator: "\n", omittingEmptySubsequences: true).compactMap { line in
            let parts = line.split(separator: "\u{1F}", maxSplits: 2, omittingEmptySubsequences: false)
            guard parts.count == 3 else { return nil }
            let sha = String(parts[0])
            guard OrganismSnapshotIdentity.isValidCommitHash(sha),
                  let epoch = TimeInterval(parts[1]) else { return nil }
            return CodeOrganismStore.CommitSummary(
                sha: sha,
                shortSha: String(sha.prefix(8)),
                subject: String(parts[2]),
                date: Date(timeIntervalSince1970: epoch)
            )
        }
    }
}
