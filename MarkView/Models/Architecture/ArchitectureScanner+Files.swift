import Foundation
import MarkViewCore
#if canImport(MarkViewCore)
#endif

// MARK: - Reading the project

extension ArchitectureScanner {
    /// Tracked and untracked-but-not-ignored files when the folder is a git work
    /// tree (so .gitignore is honoured); a filtered directory walk otherwise.
    func listFiles() -> [String] { Self.listFiles(root: root) }

    /// The project's files, relative to `root` (see `listFiles()`); also used by the topic lens.
    static func listFiles(root: URL) -> [String] {
        if let output = Self.runTool("/usr/bin/env", ["git", "-C", root.path, "ls-files", "-co", "--exclude-standard", "-z"]),
           !output.isEmpty {
            return output.split(separator: "\0").map(String.init).filter { path in
                !path.split(separator: "/").dropLast().contains { Self.skippedDirectories.contains(String($0)) }
                    && !ProjectPaths.isNotProgramCode(path)
            }
        }
        var result: [String] = []
        let fm = FileManager.default
        guard let enumerator = fm.enumerator(at: root, includingPropertiesForKeys: [.isDirectoryKey]) else { return [] }
        let base = root.standardizedFileURL.path + "/"
        while let url = enumerator.nextObject() as? URL {
            let name = url.lastPathComponent
            let isDir = (try? url.resourceValues(forKeys: [.isDirectoryKey]).isDirectory) ?? false
            if isDir {
                if Self.skippedDirectories.contains(name) || (name.hasPrefix(".") && name != ".github") {
                    enumerator.skipDescendants()
                }
                continue
            }
            let full = url.standardizedFileURL.path
            guard full.hasPrefix(base) else { continue }
            result.append(String(full.dropFirst(base.count)))
        }
        return result
    }

    func read(_ path: String) -> String {
        let url = root.appendingPathComponent(path)
        guard let handle = try? FileHandle(forReadingFrom: url) else { return "" }
        defer { try? handle.close() }
        let data = (try? handle.read(upToCount: Self.maxParseBytes)) ?? Data()
        return String(decoding: data, as: UTF8.self)
    }

    struct GitHistory {
        var times: [String: Int] = [:]
        var commits: [String: Int] = [:]
        var bugfixes: [String: Int] = [:]
        var head: String?
    }

    private static let fixSubject = pattern(
        #"\b(fix(e[sd])?|bug(fix)?|hotfix|regression|crash(es)?|defect)\b"#, options: [.caseInsensitive])

    /// Latest commit time, commit count and fix-commit count per path, plus HEAD,
    /// from one `git log` pass.
    func gitHistory() -> GitHistory {
        var history = GitHistory()
        history.head = Self.runTool("/usr/bin/env", ["git", "-C", root.path, "rev-parse", "HEAD"])?
            .trimmingCharacters(in: .whitespacesAndNewlines)
        guard let log = Self.runTool("/usr/bin/env", ["git", "-C", root.path, "log", "-n", "20000",
                                                      "--format=>%ct\u{1f}%s", "--name-only", "--no-renames", "--relative"]) else {
            return history
        }
        var current = 0
        var isFix = false
        for line in log.split(separator: "\n") {
            if line.hasPrefix(">") {
                let parts = line.dropFirst().split(separator: "\u{1f}", maxSplits: 1)
                current = Int(parts.first ?? "") ?? 0
                let subject = parts.count > 1 ? String(parts[1]) : ""
                isFix = Self.fixSubject.firstMatch(in: subject, range: NSRange(subject.startIndex..., in: subject)) != nil
            } else {
                let path = String(line)
                if history.times[path] == nil { history.times[path] = current }   // newest first
                history.commits[path, default: 0] += 1
                if isFix { history.bugfixes[path, default: 0] += 1 }
            }
        }
        return history
    }

    func modificationTime(_ path: String) -> Int {
        let date = try? root.appendingPathComponent(path).resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate
        return Int(date?.timeIntervalSince1970 ?? 0)
    }
}
