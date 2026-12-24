import Foundation
import MarkViewCore

/// Reading file revisions for the workflow impact: from disk, from git, and from the history a saved workflow points back to.
/// Paths and revisions are validated here, at the boundary to git and the file system.
extension PRWorkflowImpactRunner {
    private static let batchMaxOutputBytes = 16 * 1024 * 1024
    private static let gitObjectKinds: Set<Substring> = ["blob", "tree", "commit", "tag"]
    private static let nonObjectStatuses: Set<Substring> = ["missing", "ambiguous", "dangling", "notdir", "symlink", "loop"]

    private struct GitObjectSpec {
        let key: String
        let path: String
        let commit: String

        var spec: String { "\(commit):\(path)" }
    }

    /// The first line `git cat-file --batch` answers one spec with.
    private enum BatchHeader {
        /// No object follows.
        case unresolved
        /// `size` bytes of an object follow.
        case object(isBlob: Bool, size: Int)
        case malformed
    }

    static func readDiskFile(path: String, root: URL) -> RevisionFileContent? {
        guard isSafeRelativePath(path) else { return nil }
        let base = root.resolvingSymlinksInPath().standardizedFileURL
        let url = base.appendingPathComponent(path).resolvingSymlinksInPath().standardizedFileURL
        guard ProjectPaths.containsStrictly(url, root: base),
              let info = try? url.resourceValues(forKeys: [.isRegularFileKey, .fileSizeKey]),
              info.isRegularFile == true,
              let size = info.fileSize, size <= maxFileBytes,
              let data = try? Data(contentsOf: url),
              data.count <= maxFileBytes,
              !data.contains(0) else {
            return nil
        }
        return RevisionFileContent(path: path, data: data)
    }

    static func readGitFile(path: String, commit: String, root: URL) -> RevisionFileContent? {
        guard isSafeRelativePath(path), isSafeGitRev(commit) else { return nil }
        let result = Subprocess.runBlocking(SubprocessSpec(
            executable: "/usr/bin/env",
            arguments: ["git", "-C", root.path, "show", "\(commit):\(path)"],
            timeout: 10,
            maxOutputBytes: maxFileBytes
        ).with {
            $0.stderrRouting = .discard
            $0.terminateOnOverflow = true
        })
        guard result.succeeded, !result.truncated, !result.stdout.utf8.contains(0) else { return nil }
        return RevisionFileContent(path: path, text: result.stdout)
    }

    static func readGitFiles(paths: [String], commit: String, root: URL) -> [String: RevisionFileContent] {
        guard isSafeGitRev(commit), !paths.isEmpty else { return [:] }
        let specs = paths
            .filter(isSafeRelativePath)
            .map { GitObjectSpec(key: $0, path: $0, commit: commit) }
        return readGitSpecs(specs, root: root)
    }

    static func isSafeRelativePath(_ path: String) -> Bool {
        guard !path.isEmpty, path.count <= 1000, !path.hasPrefix("/"),
              !path.contains("\\"), !path.contains("\0"), !path.contains("\n"), !path.contains("\r") else {
            return false
        }
        let parts = path.split(separator: "/", omittingEmptySubsequences: false)
        return !parts.contains(where: { $0.isEmpty || $0 == "." || $0 == ".." })
    }

    static func isSafeGitRev(_ rev: String) -> Bool {
        !rev.isEmpty && rev.count <= 256 && !rev.hasPrefix("-")
            && !rev.contains(where: { $0.isWhitespace || $0.isNewline || $0 == "\0" })
    }

    private static func readGitSpecs(_ specs: [GitObjectSpec], root: URL) -> [String: RevisionFileContent] {
        var results: [String: RevisionFileContent] = [:]
        var index = 0
        while index < specs.count {
            if Task.isCancelled { break }
            let end = min(index + batchChunkSize, specs.count)
            let chunk = Array(specs[index..<end])
            index = end
            let contents = readGitChunk(chunk, root: root) ?? readOneByOne(chunk, root: root)
            for (key, content) in contents {
                results[key] = content
            }
        }
        return results
    }

    /// The fallback when a batch read fails: one `git show` per spec.
    private static func readOneByOne(_ specs: [GitObjectSpec], root: URL) -> [String: RevisionFileContent] {
        var results: [String: RevisionFileContent] = [:]
        for item in specs {
            if Task.isCancelled { break }
            if let content = readGitFile(path: item.path, commit: item.commit, root: root) {
                results[item.key] = content
            }
        }
        return results
    }

    private static func readGitChunk(_ chunk: [GitObjectSpec], root: URL) -> [String: RevisionFileContent]? {
        let stdinText = chunk.map { "\($0.spec)\n" }.joined()
        let result = Subprocess.runBlocking(SubprocessSpec(
            executable: "/usr/bin/env",
            arguments: ["git", "-C", root.path, "cat-file", "--batch"],
            timeout: 15,
            maxOutputBytes: batchMaxOutputBytes
        ).with {
            $0.stdin = Data(stdinText.utf8)
            $0.stderrRouting = .discard
        })
        guard result.succeeded, !result.truncated else { return nil }
        return parseCatFileBatch(stdout: result.stdout, chunk: chunk)
    }

    private static func parseCatFileBatch(
        stdout: String,
        chunk: [GitObjectSpec]
    ) -> [String: RevisionFileContent]? {
        let bytes = Array(stdout.utf8)
        let lf: UInt8 = 0x0A
        var cursor = 0
        var results: [String: RevisionFileContent] = [:]

        for item in chunk {
            guard cursor < bytes.count,
                  let nlIndex = bytes[cursor...].firstIndex(of: lf) else {
                return nil
            }
            let headerLine = String(decoding: bytes[cursor..<nlIndex], as: UTF8.self)
            cursor = nlIndex + 1

            switch batchHeader(headerLine, spec: item.spec) {
            case .unresolved:
                continue
            case .malformed:
                return nil
            case .object(let isBlob, let size):
                guard cursor + size < bytes.count, bytes[cursor + size] == lf else { return nil }
                if isBlob, let content = blobContent(bytes[cursor..<(cursor + size)], path: item.path) {
                    results[item.key] = content
                }
                cursor += size + 1
            }
        }

        guard cursor == bytes.count else { return nil }
        return results
    }

    private static func batchHeader(_ line: String, spec: String) -> BatchHeader {
        let specPrefix = spec + " "
        if line.hasPrefix(specPrefix), nonObjectStatuses.contains(line.dropFirst(specPrefix.count)) {
            return .unresolved
        }
        let parts = line.split(separator: " ", omittingEmptySubsequences: false)
        guard parts.count == 3,
              parts[0].count >= 40,
              parts[0].allSatisfy(\.isHexDigit),
              let size = Int(parts[2]),
              size >= 0,
              gitObjectKinds.contains(parts[1]) else {
            return .malformed
        }
        return .object(isBlob: parts[1] == "blob", size: size)
    }

    private static func blobContent(_ payload: ArraySlice<UInt8>, path: String) -> RevisionFileContent? {
        guard payload.count <= maxFileBytes, !payload.contains(0) else { return nil }
        return RevisionFileContent(path: path, data: Data(payload))
    }

    /// The revisions the saved workflows were traced from, when neither side of the diff still holds them.
    static func discoverOriginFiles(
        scenarios: [ProcessScenario],
        baseFiles: [String: RevisionFileContent],
        headFiles: [String: RevisionFileContent],
        root: URL
    ) -> [String: [String: RevisionFileContent]] {
        let neededByPath = missingSourceHashes(scenarios: scenarios, baseFiles: baseFiles, headFiles: headFiles)
        var originFiles: [String: [String: RevisionFileContent]] = [:]
        for path in neededByPath.keys.sorted() {
            if Task.isCancelled { break }
            let found = revisions(of: path, matching: neededByPath[path] ?? [], root: root)
            if !found.isEmpty { originFiles[path] = found }
        }
        return originFiles
    }

    private static func missingSourceHashes(
        scenarios: [ProcessScenario],
        baseFiles: [String: RevisionFileContent],
        headFiles: [String: RevisionFileContent]
    ) -> [String: Set<String>] {
        var neededByPath: [String: Set<String>] = [:]
        for (path, savedHash) in scenarios.flatMap({ Array($0.sourceHashes) }) {
            guard isSafeRelativePath(path), !savedHash.isEmpty else { continue }
            if baseFiles[path]?.sha256 == savedHash || headFiles[path]?.sha256 == savedHash {
                continue
            }
            neededByPath[path, default: []].insert(savedHash)
        }
        return neededByPath
    }

    /// The contents of `path` with the wanted hashes, by hash.
    private static func revisions(of path: String, matching hashes: Set<String>, root: URL) -> [String: RevisionFileContent] {
        var remaining = hashes
        var found: [String: RevisionFileContent] = [:]
        func keep(_ content: RevisionFileContent) {
            guard remaining.remove(content.sha256) != nil else { return }
            found[content.sha256] = content
        }

        // Check the local working copy first before scanning git history.
        if !remaining.isEmpty, let disk = readDiskFile(path: path, root: root) { keep(disk) }
        if remaining.isEmpty { return found }

        let commits = recentCommits(for: path, root: root)
        var index = 0
        while index < commits.count, !remaining.isEmpty {
            if Task.isCancelled { break }
            let end = min(index + batchChunkSize, commits.count)
            let chunk = Array(commits[index..<end])
            index = end
            let blobs = readGitSpecs(chunk.map { GitObjectSpec(key: $0, path: path, commit: $0) }, root: root)
            chunk.compactMap { blobs[$0] }.forEach(keep)
        }
        return found
    }

    private static func recentCommits(for path: String, root: URL) -> [String] {
        guard isSafeRelativePath(path) else { return [] }
        let result = Subprocess.runBlocking(SubprocessSpec(
            executable: "/usr/bin/env",
            arguments: ["git", "-C", root.path, "log", "-n", "\(maxOriginCommitsPerFile)", "--format=%H", "--", path],
            timeout: 10,
            maxOutputBytes: 64 * 1024
        ).with { $0.stderrRouting = .discard })
        guard result.succeeded else { return [] }
        var seen = Set<String>()
        var commits: [String] = []
        for raw in result.stdout.split(whereSeparator: \.isNewline) {
            let sha = String(raw).trimmingCharacters(in: .whitespacesAndNewlines)
            if isSafeGitRev(sha), seen.insert(sha).inserted {
                commits.append(sha)
            }
        }
        return commits
    }
}
