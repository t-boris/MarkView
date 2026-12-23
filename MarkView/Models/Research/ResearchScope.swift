import Foundation
#if canImport(MarkViewCore)
import MarkViewCore
#endif

/// The analysis scope (DEC-016): files git lists (tracked and untracked, honouring .gitignore),
/// without vendor/generated directories, lock and minified files, binary files and files over
/// 1 MB. Target documents and attachments are always in it.
enum ResearchScope {
    static let maxBytes = 1_000_000
    private static let generatedNames: Set<String> = ["package-lock.json", "yarn.lock", "pnpm-lock.yaml", "Podfile.lock",
                                                      "Cargo.lock", "Gemfile.lock", "composer.lock", "poetry.lock"]

    /// Explicit folder targets expand recursively into readable files, never directory
    /// paths. Resolve symlinks at the boundary so a target cannot read outside the workspace.
    /// Runs off the main actor (the caller's task waits for it).
    static func targetFiles(root: URL, targets: [URL]) async -> [String] {
        var paths = Set<String>()
        for target in targets {
            guard ProjectPaths.contains(target, root: root) else { continue }
            if (try? target.resourceValues(forKeys: [.isDirectoryKey]).isDirectory) == true {
                paths.formUnion(textFiles(under: target, root: root))
            } else if let path = ResearchJobs.relative(target, to: root), isText(target) { paths.insert(path) }
        }
        return paths.sorted()
    }

    /// The readable files of a folder target, as workspace paths.
    private static func textFiles(under folder: URL, root: URL) -> [String] {
        guard let entries = FileManager.default.enumerator(at: folder, includingPropertiesForKeys: [.isRegularFileKey],
            options: [.skipsHiddenFiles, .skipsPackageDescendants]) else { return [] }
        var paths: [String] = []
        // `nextObject()`: an enumerator's iterator is unavailable in an async function.
        while let file = entries.nextObject() as? URL {
            guard ProjectPaths.containsStrictly(file, root: root),
                  (try? file.resourceValues(forKeys: [.isRegularFileKey]).isRegularFile) == true,
                  isText(file), let path = ResearchJobs.relative(file, to: root) else { continue }
            paths.append(path)
        }
        return paths
    }

    /// The files a research reads, listed off the main actor (the caller's task waits for it).
    static func files(root: URL, always: [String]) async -> [String] {
        var result = ArchitectureScanner.listFiles(root: root).filter { path in
            let name = (path as NSString).lastPathComponent
            if generatedNames.contains(name) || name.hasSuffix(".min.js") || name.hasSuffix(".min.css") || name.hasSuffix(".map")
                || path.hasPrefix(ResearchDocument.folder + "/assets/") { return false }
            return isText(root.appendingPathComponent(path))
        }
        for path in always where !result.contains(path) { result.append(path) }
        return result
    }

    /// Readable text: at most 1 MB and no NUL byte in the first 8 KB.
    static func isText(_ url: URL) -> Bool {
        guard let size = (try? url.resourceValues(forKeys: [.fileSizeKey]))?.fileSize, size <= maxBytes,
              let handle = try? FileHandle(forReadingFrom: url) else { return false }
        defer { try? handle.close() }
        let head = (try? handle.read(upToCount: 8192)) ?? Data()
        return !head.contains(0)
    }
}
