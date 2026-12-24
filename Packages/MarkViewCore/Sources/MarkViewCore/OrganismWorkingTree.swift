import Foundation

/// Reads the source files of a working tree straight from disk, without creating any snapshots (DEC-014).
enum OrganismWorkingTree {
    /// The relative paths worth reading: `git ls-files` inside a Git repository, directory enumeration otherwise.
    static func candidatePaths(canonicalRoot: URL) throws -> [String] {
        var isDir: ObjCBool = false
        guard FileManager.default.fileExists(atPath: canonicalRoot.path, isDirectory: &isDir), isDir.boolValue else {
            throw OrganismError.sourceDirectoryNotFound(canonicalRoot.path)
        }
        return gitListedPaths(canonicalRoot: canonicalRoot) ?? enumeratedPaths(canonicalRoot: canonicalRoot)
    }

    static func resolveHeadCommit(repoRoot: URL) -> String {
        let res = Subprocess.runBlocking(SubprocessSpec(
            executable: "git", arguments: ["-C", repoRoot.path, "rev-parse", "--verify", "HEAD^{commit}"], timeout: 10
        ))
        if res.succeeded {
            let hash = res.stdout.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
            if OrganismSnapshotIdentity.isValidCommitHash(hash) { return hash }
        }
        return String(repeating: "0", count: 40)
    }

    static func readTextFiles(relativePaths: [String], under canonicalRoot: URL) -> [String: String] {
        var result: [String: String] = [:]
        result.reserveCapacity(relativePaths.count)
        for relPath in relativePaths {
            guard OrganismModelBuilder.isSafeRelativePath(relPath) else { continue }
            let fileURL = canonicalRoot.appendingPathComponent(relPath)
            guard ProjectPaths.containsStrictly(fileURL, root: canonicalRoot),
                  let values = try? fileURL.resourceValues(forKeys: [.isRegularFileKey, .isSymbolicLinkKey, .fileSizeKey]),
                  values.isRegularFile == true, values.isSymbolicLink != true else { continue }
            if let size = values.fileSize, size > OrganismModelBuilder.maxFileBytes { continue }
            if let text = readUTF8Text(from: fileURL) { result[relPath] = text }
        }
        return result
    }

    /// Nil when Git cannot list the folder, which is the case outside a repository.
    private static func gitListedPaths(canonicalRoot: URL) -> [String]? {
        let gitRes = Subprocess.runBlocking(SubprocessSpec(
            executable: "git", arguments: ["-C", canonicalRoot.path, "ls-files", "-co", "--exclude-standard", "-z"],
            timeout: 25, maxOutputBytes: SubprocessSpec.unboundedOutput
        ))
        guard gitRes.succeeded else { return nil }
        return gitRes.stdout.split(separator: "\0")
            .map { OrganismModelBuilder.normalizeRelativePath(String($0)) }
            .filter { !$0.isEmpty && !isInSkippedDirectory($0) }
            .sorted()
    }

    private static func enumeratedPaths(canonicalRoot: URL) -> [String] {
        let keys: [URLResourceKey] = [.isRegularFileKey, .isDirectoryKey, .isSymbolicLinkKey]
        guard let enumerator = FileManager.default.enumerator(at: canonicalRoot, includingPropertiesForKeys: keys) else {
            return []
        }
        var paths: [String] = []
        while let url = enumerator.nextObject() as? URL {
            // An entry whose attributes cannot be read is left out, like any other unreadable file.
            guard let values = try? url.resourceValues(forKeys: Set(keys)) else { continue }
            if values.isSymbolicLink == true {
                if values.isDirectory == true { enumerator.skipDescendants() }
                continue
            }
            if values.isDirectory == true {
                if OrganismModelBuilder.skippedDirectories.contains(url.lastPathComponent) { enumerator.skipDescendants() }
                continue
            }
            if values.isRegularFile == true, let path = includedPath(of: url, under: canonicalRoot) { paths.append(path) }
        }
        return paths.sorted()
    }

    /// The relative path of a file inside the root and outside the skipped directories.
    private static func includedPath(of url: URL, under canonicalRoot: URL) -> String? {
        guard ProjectPaths.containsStrictly(url, root: canonicalRoot),
              let relPath = ProjectPaths.relativePath(of: url, under: canonicalRoot) else { return nil }
        let norm = OrganismModelBuilder.normalizeRelativePath(relPath)
        return !norm.isEmpty && !isInSkippedDirectory(norm) ? norm : nil
    }

    private static func readUTF8Text(from url: URL) -> String? {
        // A file that cannot be read is absent from the organism, the same as a binary or oversized one.
        guard let data = try? Data(contentsOf: url), data.count <= OrganismModelBuilder.maxFileBytes, !data.contains(0) else { return nil }
        let trimmed = data.starts(with: [0xEF, 0xBB, 0xBF]) ? Data(data.dropFirst(3)) : data
        return String(data: trimmed, encoding: .utf8)
    }

    private static func isInSkippedDirectory(_ relPath: String) -> Bool {
        let components = relPath.split(separator: "/")
        return components.count > 1 && components.dropLast().contains { OrganismModelBuilder.skippedDirectories.contains(String($0)) }
    }
}
