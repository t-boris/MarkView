import Foundation

/// Reads the file renames Git reports between two commits.
enum OrganismRenameDetector {
    private typealias RenamePair = (old: String, new: String)

    static func unambiguousRenames(repoRoot: URL, fromCommit: String, toCommit: String) -> [String: String] {
        let res = Subprocess.runBlocking(SubprocessSpec(
            executable: "git",
            arguments: ["-C", repoRoot.path, "diff", "--find-renames", "-M", "--name-status", "-z", fromCommit, toCommit],
            timeout: 30, maxOutputBytes: SubprocessSpec.unboundedOutput
        ))
        guard res.succeeded else { return [:] }
        return oneToOne(renamePairs(inNameStatus: res.stdout))
    }

    /// Parses `--name-status -z` output: renames and copies carry two paths, every other status one.
    private static func renamePairs(inNameStatus output: String) -> [RenamePair] {
        var tokens = output.split(separator: "\0", omittingEmptySubsequences: false).map(String.init)
        if tokens.last?.isEmpty == true { tokens.removeLast() }

        var pairs: [RenamePair] = []
        var i = 0
        while i < tokens.count {
            let status = tokens[i]
            let isRename = status.hasPrefix("R")
            if isRename, i + 2 < tokens.count, let pair = renamePair(from: tokens[i + 1], to: tokens[i + 2]) {
                pairs.append(pair)
            }
            i += isRename || status.hasPrefix("C") ? 3 : 2
        }
        return pairs
    }

    private static func renamePair(from old: String, to new: String) -> RenamePair? {
        let oldPath = OrganismModelBuilder.normalizeRelativePath(old)
        let newPath = OrganismModelBuilder.normalizeRelativePath(new)
        guard !oldPath.isEmpty, !newPath.isEmpty, oldPath != newPath else { return nil }
        return (oldPath, newPath)
    }

    /// Keeps only the pairs whose old and new paths each appear once.
    private static func oneToOne(_ pairs: [RenamePair]) -> [String: String] {
        var oldCounts: [String: Int] = [:]
        var newCounts: [String: Int] = [:]
        for pair in pairs {
            oldCounts[pair.old, default: 0] += 1
            newCounts[pair.new, default: 0] += 1
        }
        var result: [String: String] = [:]
        for pair in pairs where oldCounts[pair.old] == 1 && newCounts[pair.new] == 1 {
            result[pair.old] = pair.new
        }
        return result
    }
}
