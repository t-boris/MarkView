import Foundation

/// What a run reads from the project folder: the source files to measure and what was left out, and the git facts
/// (measured commit, uncommitted files, change history). Reads only; nothing under the project is written (REQ-009).
public enum AuditSource {
    /// What was read from the project folder, and what was left out.
    public struct Files: Sendable {
        /// Project-relative path -> text of every source file to measure.
        public var texts: [String: String] = [:]
        /// Project-relative path -> text of the files that say how imports are resolved; they are read, not measured.
        public var configurations: [String: String] = [:]
        public var skipped: [AuditSkipReason: Int] = [:]
    }

    /// The git state a run is measured at.
    public struct GitFacts: Sendable {
        public var commit: String?
        public var uncommittedFiles: Int
        public var history: AuditHistory

        /// The measured commit (nil outside a repository or before the first commit), the changes not in it, and the history.
        public init(commit: String? = nil, uncommittedFiles: Int = 0, history: AuditHistory) {
            self.commit = commit
            self.uncommittedFiles = uncommittedFiles
            self.history = history
        }
    }

    /// Why a listed path is not measured, or nil when it is a source file to read.
    public static func skipReason(for path: String) -> AuditSkipReason? {
        let components = path.split(separator: "/").map(String.init)
        guard let name = components.last?.lowercased() else { return .notSource }
        let folders = components.dropLast()
        if folders.contains(where: isDependencyFolder) { return .dependenciesAndBuild }
        if isGenerated(name: name, folders: folders) { return .generatedOrMinified }
        return AuditLanguage.describe(path: path) == nil ? .notSource : nil
    }

    private static func isDependencyFolder(_ folder: String) -> Bool {
        OrganismModelBuilder.skippedDirectories.contains(folder) || folder == "third_party" || folder == "third-party"
    }

    private static func isGeneratedFolder(_ folder: String) -> Bool {
        ["generated", "__generated__", "gen"].contains(folder.lowercased())
    }

    /// Whether a file's lowercased name or one of its folders says a tool wrote it.
    private static func isGenerated(name: String, folders: ArraySlice<String>) -> Bool {
        let markers = [".min.", ".bundle.", ".bundled.", ".chunk.", ".generated.", ".pb."]
        return markers.contains(where: { name.contains($0) }) || name.hasSuffix(".g.dart") || folders.contains(where: isGeneratedFolder)
    }

    /// Folders a run skips that hold an editor's or MarkView's own settings: not generated and not vendored code.
    private static let settingsFolders: Set<String> = [".idea", ".vscode", ".git", ProjectPaths.localFolderName, ProjectPaths.insightFolderName]

    /// The folder that makes a path generated, minified or vendored: the dependency, build or generated folder above it,
    /// else the folder of a file whose name says a tool wrote it ("" is the project's root). Nil for any other path.
    static func generatedFolder(of path: String) -> String? {
        let components = path.split(separator: "/").map(String.init)
        guard let name = components.last?.lowercased() else { return nil }
        let folders = Array(components.dropLast())
        if folders.contains(where: settingsFolders.contains) { return nil }
        if let marker = folders.firstIndex(where: { isDependencyFolder($0) || isGeneratedFolder($0) }) {
            return folders[...marker].joined(separator: "/")
        }
        return isGenerated(name: name, folders: []) ? folders.joined(separator: "/") : nil
    }

    /// Lists the project the way git does (tracked and untracked, ignored files excluded), or walks the folder when it is
    /// not a repository, and reads every source file. A tracked file deleted on disk is left out.
    public static func readFiles(root: URL) async -> Files {
        let canonicalRoot = ProjectPaths.canonical(root)
        var result = Files()
        for path in await listPaths(canonicalRoot: canonicalRoot) {
            if Task.isCancelled { break }
            // MarkView's own local data is not part of the project.
            if path.hasPrefix(ProjectPaths.localFolderName + "/") { continue }
            // Previews and samples in the documentation folder are not the program.
            if ProjectPaths.isNotProgramCode(path) { continue }
            if SourceImportIndex.isConfiguration(path), !path.split(separator: "/").dropLast().contains(where: { isDependencyFolder(String($0)) }),
               case .success(let text) = text(of: path, canonicalRoot: canonicalRoot) {
                result.configurations[path] = text
            }
            if let reason = skipReason(for: path) {
                result.skipped[reason, default: 0] += 1
                continue
            }
            switch text(of: path, canonicalRoot: canonicalRoot) {
            case .success(let text): result.texts[path] = text
            case .failure(.skipped(let reason)): result.skipped[reason, default: 0] += 1
            case .failure(.notAFile): break
            }
        }
        return result
    }

    /// Why the text of a listed path was not read.
    public enum Unread: Error, Sendable {
        /// Deleted on disk, a folder, a link, or a path that leaves the project.
        case notAFile
        case skipped(AuditSkipReason)
    }

    /// The text of a file of the project, read the way a run reads it: a regular file inside the folder (no link),
    /// up to 512 KB, UTF-8.
    public static func text(of path: String, canonicalRoot: URL) -> Result<String, Unread> {
        let url = canonicalRoot.appendingPathComponent(path)
        guard OrganismModelBuilder.isSafeRelativePath(path), ProjectPaths.containsStrictly(url, root: canonicalRoot),
              let values = try? url.resourceValues(forKeys: [.isRegularFileKey, .isSymbolicLinkKey, .fileSizeKey]),
              values.isRegularFile == true, values.isSymbolicLink != true else { return .failure(.notAFile) }
        if let size = values.fileSize, size > OrganismModelBuilder.maxFileBytes { return .failure(.skipped(.tooLarge)) }
        guard let data = try? Data(contentsOf: url), let text = decoded(data) else { return .failure(.skipped(.unreadable)) }
        return .success(text)
    }

    /// Source text from bytes: UTF-8 without a byte-order mark, or nil for binary data.
    public static func decoded(_ data: Data) -> String? {
        guard !data.contains(0) else { return nil }
        return String(data: data.starts(with: [0xEF, 0xBB, 0xBF]) ? Data(data.dropFirst(3)) : data, encoding: .utf8)
    }

    /// The largest file a run reads.
    public static var maxFileBytes: Int { OrganismModelBuilder.maxFileBytes }

    /// The project-relative paths of every file that is there, source or not; ignored files and MarkView's own data left out.
    public static func listFiles(root: URL) async -> [String] {
        let canonicalRoot = ProjectPaths.canonical(root)
        return await listPaths(canonicalRoot: canonicalRoot).filter {
            !$0.hasPrefix(ProjectPaths.localFolderName + "/") && !ProjectPaths.isNotProgramCode($0)
                && FileManager.default.fileExists(atPath: canonicalRoot.appendingPathComponent($0).path)
        }
    }

    private static func listPaths(canonicalRoot: URL) async -> [String] {
        let listed = await Subprocess.run(SubprocessSpec(
            executable: "git", arguments: ["-C", canonicalRoot.path, "ls-files", "-co", "--exclude-standard", "-z"],
            timeout: 60, maxOutputBytes: SubprocessSpec.unboundedOutput
        ))
        if listed.succeeded {
            return listed.stdout.split(separator: "\0").map { OrganismModelBuilder.normalizeRelativePath(String($0)) }.filter { !$0.isEmpty }.sorted()
        }
        guard let enumerator = FileManager.default.enumerator(
            at: canonicalRoot, includingPropertiesForKeys: [.isRegularFileKey, .isDirectoryKey, .isSymbolicLinkKey]
        ) else { return [] }
        var paths: [String] = []
        while let url = enumerator.nextObject() as? URL {
            guard let values = try? url.resourceValues(forKeys: [.isRegularFileKey, .isDirectoryKey, .isSymbolicLinkKey]) else { continue }
            if values.isSymbolicLink == true || values.isDirectory == true {
                // A dependency folder is counted once, not walked.
                if values.isSymbolicLink == true || OrganismModelBuilder.skippedDirectories.contains(url.lastPathComponent) {
                    enumerator.skipDescendants()
                }
                continue
            }
            guard values.isRegularFile == true, let relative = ProjectPaths.relativePath(of: url, under: canonicalRoot) else { continue }
            paths.append(OrganismModelBuilder.normalizeRelativePath(relative))
        }
        return paths.sorted()
    }

    /// The measured commit, the number of uncommitted files and the change history. One `git log` reads the history, with
    /// no limit on its output and a 120 s timeout that is reported as such (REQ-003).
    public static func readGit(root: URL, now: Date = Date()) async -> GitFacts {
        let folder = ProjectPaths.canonical(root).path
        func git(_ arguments: [String], timeout: TimeInterval = 30, unbounded: Bool = false) async -> SubprocessResult {
            await Subprocess.run(SubprocessSpec(executable: "git", arguments: ["-C", folder] + arguments, timeout: timeout,
                                                  maxOutputBytes: unbounded ? SubprocessSpec.unboundedOutput : 4 * 1024 * 1024))
        }
        guard await git(["rev-parse", "--is-inside-work-tree"]).succeeded else {
            return GitFacts(history: .unavailable(.notARepository))
        }
        let head = await git(["rev-parse", "--short", "HEAD"])
        let commit = head.succeeded ? head.stdout.trimmingCharacters(in: .whitespacesAndNewlines) : nil
        // MarkView's own local data (the saved run among it) is not a change of the project.
        let status = await git(["status", "--porcelain", "--", ".", ":(exclude)" + ProjectPaths.localFolderName], unbounded: true)
        let uncommitted = status.succeeded ? status.stdout.split(separator: "\n").count : 0
        // A repository with no commit yet has no history to read.
        guard commit != nil else { return GitFacts(commit: nil, uncommittedFiles: uncommitted, history: .unavailable(.available)) }
        let log = await git(AuditHistory.logArguments, timeout: 120, unbounded: true)
        let history: AuditHistory = log.succeeded ? .parse(log: log.stdout, now: now) : .unavailable(log.timedOut ? .timedOut : .failed)
        return GitFacts(commit: commit, uncommittedFiles: uncommitted, history: history)
    }

    /// Measures the files concurrently on the cooperative pool; a cancelled task returns what it has.
    public static func measure(_ texts: [String: String]) async -> [AuditFileMeasurement] {
        let paths = texts.keys.sorted()
        let chunkSize = max(8, paths.count / max(1, ProcessInfo.processInfo.activeProcessorCount * 2) + 1)
        var measured: [AuditFileMeasurement] = []
        measured.reserveCapacity(paths.count)
        await withTaskGroup(of: [AuditFileMeasurement].self) { group in
            for start in stride(from: 0, to: paths.count, by: chunkSize) {
                let chunk = Array(paths[start..<min(start + chunkSize, paths.count)])
                group.addTask { measureChunk(chunk, texts: texts) }
            }
            for await part in group { measured.append(contentsOf: part) }
        }
        return measured.sorted { $0.file.path < $1.file.path }
    }

    private static func measureChunk(_ paths: [String], texts: [String: String]) -> [AuditFileMeasurement] {
        paths.compactMap { path in Task.isCancelled ? nil : texts[path].flatMap { CodeAudit.measure(path: path, text: $0) } }
    }
}
