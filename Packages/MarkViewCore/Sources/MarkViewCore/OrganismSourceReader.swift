import Foundation
import os

/// Reads the bytes a Code Organism model is built from: Git commits, the working tree and captured directories.
enum OrganismSourceReader {
    static func resolveCommitHash(repoRoot: URL, revision: String) throws -> String {
        let trimmed = revision.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, !trimmed.hasPrefix("-") else { throw OrganismError.invalidGitRevision(revision) }
        let res = Subprocess.runBlocking(SubprocessSpec(
            executable: "git", arguments: ["-C", repoRoot.path, "rev-parse", "--verify", "\(trimmed)^{commit}"], timeout: 15
        ))
        guard res.succeeded else { throw OrganismError.invalidGitRevision(revision) }
        let hash = res.stdout.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        guard OrganismSnapshotIdentity.isValidCommitHash(hash) else { throw OrganismError.invalidGitRevision(revision) }
        return hash
    }

    private struct GitTreeEntry { let oid: String; let path: String }

    static func readGitCommitBlobs(repoRoot: URL, commit: String, maxBytes: Int?) throws -> [String: Data] {
        let entries = try listGitTree(repoRoot: repoRoot, commit: commit, maxBytes: maxBytes)
        guard !entries.isEmpty else { return [:] }

        var uniqueOids: [String] = []
        var seenOids = Set<String>()
        for entry in entries where seenOids.insert(entry.oid).inserted { uniqueOids.append(entry.oid) }

        let batchOutput = try runRawBlocking(SubprocessSpec(
            executable: "git", arguments: ["-C", repoRoot.path, "cat-file", "--batch"],
            timeout: 60
        ).with { $0.stdin = Data((uniqueOids.joined(separator: "\n") + "\n").utf8) })
        let blobByOid = parseGitCatFileBatch(batchOutput)
        var result: [String: Data] = [:]
        result.reserveCapacity(entries.count)
        for entry in entries {
            if let data = blobByOid[entry.oid] { result[entry.path] = data }
        }
        return result
    }

    private static func listGitTree(repoRoot: URL, commit: String, maxBytes: Int?) throws -> [GitTreeEntry] {
        let treeRes = Subprocess.runBlocking(SubprocessSpec(
            executable: "git", arguments: ["-C", repoRoot.path, "ls-tree", "-r", "-l", "-z", commit],
            timeout: 30, maxOutputBytes: SubprocessSpec.unboundedOutput
        ))
        guard treeRes.succeeded else {
            throw OrganismError.gitCommandFailed(treeRes.stderr.trimmingCharacters(in: .whitespacesAndNewlines))
        }
        return treeRes.stdout.split(separator: "\0").compactMap { gitTreeEntry($0, maxBytes: maxBytes) }
    }

    /// One `ls-tree -l` record, or `nil` for anything that is not a readable source blob (symlinks, oversize, skipped).
    private static func gitTreeEntry(_ rawEntry: Substring, maxBytes: Int?) -> GitTreeEntry? {
        guard let tabIdx = rawEntry.firstIndex(of: "\t") else { return nil }
        let meta = rawEntry[..<tabIdx].split(whereSeparator: { $0 == " " })
        guard meta.count >= 4, meta[1] == "blob", meta[0] != "120000" else { return nil }
        if let maxBytes, (Int(meta[3]) ?? 0) > maxBytes { return nil }
        let relPath = OrganismModelBuilder.normalizeRelativePath(String(rawEntry[rawEntry.index(after: tabIdx)...]))
        guard !relPath.isEmpty, !OrganismModelBuilder.isInSkippedDirectory(relPath) else { return nil }
        return GitTreeEntry(oid: String(meta[2]), path: relPath)
    }

    private static func runRawBlocking(_ spec: SubprocessSpec) throws -> Data {
        struct State: Sendable { var stdout = Data(); var stderr = Data(); var exit: SubprocessExit? }
        let state = OSAllocatedUnfairLock(initialState: State())
        let finished = DispatchSemaphore(value: 0)
        _ = try Subprocess.start(
            spec,
            onStdout: { chunk in state.withLock { $0.stdout.append(chunk) } },
            onStderr: { chunk in state.withLock { $0.stderr.append(chunk) } },
            onExit: { _, exit in
                state.withLock { $0.exit = exit }
                finished.signal()
            }
        )
        finished.wait()
        let finalState = state.withLock { $0 }
        guard let exit = finalState.exit, !exit.timedOut, exit.status == 0 else {
            let errText = String(decoding: finalState.stderr, as: UTF8.self).trimmingCharacters(in: .whitespacesAndNewlines)
            throw OrganismError.gitCommandFailed(errText.isEmpty ? "exit \(finalState.exit?.status ?? -1)" : errText)
        }
        return finalState.stdout
    }

    private static func parseGitCatFileBatch(_ data: Data) -> [String: Data] {
        var result: [String: Data] = [:]
        let bytes = Array(data)
        let n = bytes.count
        var offset = 0
        while offset < n {
            var nl = offset
            while nl < n && bytes[nl] != 0x0A { nl += 1 }
            guard nl < n else { break }
            let parts = String(decoding: bytes[offset..<nl], as: UTF8.self).split(separator: " ")
            offset = nl + 1
            guard parts.count >= 2 else { break }
            if parts[1] == "missing" { continue }
            guard parts.count >= 3, let size = Int(parts[2]), size >= 0, offset + size <= n else { break }
            result[String(parts[0])] = Data(bytes[offset..<(offset + size)])
            offset += size
            if offset < n && bytes[offset] == 0x0A { offset += 1 }
        }
        return result
    }

    static func readDirectoryFiles(directory: URL, maxBytes: Int?) throws -> [String: Data] {
        let canonicalRoot = ProjectPaths.canonical(directory)
        let keys: Set<URLResourceKey> = [.isRegularFileKey, .isDirectoryKey, .isSymbolicLinkKey, .fileSizeKey]
        guard let enumerator = FileManager.default.enumerator(at: canonicalRoot, includingPropertiesForKeys: Array(keys)) else {
            return [:]
        }
        var files: [String: Data] = [:]
        while let url = enumerator.nextObject() as? URL {
            let values = try url.resourceValues(forKeys: keys)
            if values.isDirectory == true {
                let isLink = values.isSymbolicLink == true
                if isLink || OrganismModelBuilder.skippedDirectories.contains(url.lastPathComponent) { enumerator.skipDescendants() }
                continue
            }
            guard let path = capturablePath(of: url, values: values, root: canonicalRoot, maxBytes: maxBytes) else { continue }
            files[path] = try Data(contentsOf: url)
        }
        return files
    }

    /// The model-relative path of a regular file that belongs in a captured snapshot, or `nil` when it is left out.
    private static func capturablePath(of url: URL, values: URLResourceValues, root: URL, maxBytes: Int?) -> String? {
        guard values.isSymbolicLink != true, values.isRegularFile == true else { return nil }
        if let maxBytes, let size = values.fileSize, size > maxBytes { return nil }
        guard ProjectPaths.containsStrictly(url, root: root),
              let relPath = ProjectPaths.relativePath(of: url, under: root) else { return nil }
        let norm = OrganismModelBuilder.normalizeRelativePath(relPath)
        guard !norm.isEmpty, !OrganismModelBuilder.isInSkippedDirectory(norm) else { return nil }
        return norm
    }

    static func decodeTextFiles(from blobs: [String: Data]) -> [String: String] {
        var result: [String: String] = [:]
        result.reserveCapacity(blobs.count)
        for (path, data) in blobs where data.count <= OrganismModelBuilder.maxFileBytes && !data.contains(0) {
            let trimmed = data.starts(with: [0xEF, 0xBB, 0xBF]) ? Data(data.dropFirst(3)) : data
            if let text = String(data: trimmed, encoding: .utf8) { result[path] = text }
        }
        return result
    }

    // MARK: - Working Tree

    /// The files to capture: the caller's explicit list, or what Git lists for the working tree.
    static func workingTreeCandidates(repoRoot: URL, includeUntracked: Bool, explicitFiles: [String]?) throws -> [String] {
        guard let explicitFiles else { return try listedWorkingTreePaths(repoRoot: repoRoot, includeUntracked: includeUntracked) }
        var unique = Set<String>()
        for raw in explicitFiles {
            guard OrganismModelBuilder.isSafeRelativePath(raw) else { throw OrganismError.invalidRelativePath(raw) }
            unique.insert(OrganismModelBuilder.normalizeRelativePath(raw))
        }
        return unique.sorted()
    }

    private static func listedWorkingTreePaths(repoRoot: URL, includeUntracked: Bool) throws -> [String] {
        let lsArgs = includeUntracked
            ? ["-C", repoRoot.path, "ls-files", "-co", "--exclude-standard", "-z"]
            : ["-C", repoRoot.path, "ls-files", "-c", "-z"]
        let res = Subprocess.runBlocking(SubprocessSpec(
            executable: "git", arguments: lsArgs, timeout: 30, maxOutputBytes: SubprocessSpec.unboundedOutput
        ))
        guard res.succeeded else {
            throw OrganismError.gitCommandFailed(res.stderr.trimmingCharacters(in: .whitespacesAndNewlines))
        }
        return res.stdout.split(separator: "\0")
            .map { OrganismModelBuilder.normalizeRelativePath(String($0)) }
            .filter { !$0.isEmpty && !OrganismModelBuilder.isInSkippedDirectory($0) }
            .sorted()
    }

    static func readWorkingTreeFiles(repoRoot: URL, paths: [String]) throws -> [String: Data] {
        let fm = FileManager.default
        var captured: [String: Data] = [:]
        captured.reserveCapacity(paths.count)
        for relPath in paths {
            guard OrganismModelBuilder.isSafeRelativePath(relPath) else { continue }
            let fileURL = repoRoot.appendingPathComponent(relPath)
            guard ProjectPaths.containsStrictly(fileURL, root: repoRoot) else { continue }
            var isDir: ObjCBool = false
            guard fm.fileExists(atPath: fileURL.path, isDirectory: &isDir), !isDir.boolValue else { continue }
            captured[relPath] = try Data(contentsOf: fileURL)
        }
        return captured
    }
}
