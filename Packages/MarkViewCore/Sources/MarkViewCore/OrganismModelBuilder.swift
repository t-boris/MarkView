import Foundation

/// Builds language-independent Code Organism models from Git revisions, captured source snapshots,
/// or in-memory files, and captures local-edit snapshots including untracked files (REQ-001, DEC-001, DEC-003, DEC-007).
public enum OrganismModelBuilder {
    /// Maximum file size read into the program model (512 KB, matching ArchitectureScanner).
    public static let maxFileBytes = 512 * 1024

    /// Directories skipped during Git tree, working-tree, and captured-directory traversal.
    public static let skippedDirectories: Set<String> = [
        "node_modules", "build", "dist", "out", "target", "Pods", "DerivedData", ".build",
        "vendor", "venv", ".venv", "__pycache__", "coverage", ".next", ".nuxt",
        ProjectPaths.localFolderName, ".git", ProjectPaths.insightFolderName,
        ".idea", ".vscode", "bower_components",
    ]

    static let staticSymbolLanguages: Set<String> = [
        "swift", "javascript", "typescript", "python", "go", "rust",
        "java", "kotlin", "csharp", "c", "cpp", "objectivec", "objectivecpp",
    ]

    static let extraFunctionLanguages: Set<String> = [
        "ruby", "php", "lua", "scala", "dart", "shell",
    ]


    /// All languages reaching `.filesAndFunctions` precision.
    public static let functionLanguages: Set<String> = staticSymbolLanguages.union(extraFunctionLanguages)

    // MARK: - Public Entry Points

    /// Resolves `gitRevision` in `repoRoot` and decodes all non-skipped UTF-8 text blobs at that revision (DEC-020).
    public static func readGitRevisionTextFiles(
        repoRoot: URL,
        gitRevision: String
    ) throws -> (commitSha: String, files: [String: String]) {
        let resolvedCommit = try OrganismSourceReader.resolveCommitHash(repoRoot: repoRoot, revision: gitRevision)
        let blobs = try OrganismSourceReader.readGitCommitBlobs(repoRoot: repoRoot, commit: resolvedCommit, maxBytes: maxFileBytes)
        let textFiles = OrganismSourceReader.decodeTextFiles(from: blobs)
        return (commitSha: resolvedCommit, files: textFiles)
    }

    /// Builds a program model from a committed Git revision in `repoRoot`.
    public static func buildFromGitRevision(
        repoRoot: URL,
        gitRevision: String,
        processEntryHints: [OrganismExternalEntryHint] = []
    ) throws -> OrganismProgramModel {
        let loaded = try readGitRevisionTextFiles(repoRoot: repoRoot, gitRevision: gitRevision)
        return buildFromFiles(
            snapshotId: OrganismSnapshotIdentity.committedId(gitRevision: loaded.commitSha),
            sourceKind: .committed,
            gitRevision: loaded.commitSha,
            files: loaded.files,
            processEntryHints: processEntryHints, indexRoot: repoRoot
        )
    }


    /// Pure in-memory program model builder from `[relativePath: utf8Text]`.
    public static func buildFromFiles(
        snapshotId: String,
        sourceKind: OrganismSourceKind,
        gitRevision: String,
        files: [String: String],
        processEntryHints: [OrganismExternalEntryHint] = [], indexRoot: URL? = nil
    ) -> OrganismProgramModel {
        buildIndexed(snapshotId: snapshotId, sourceKind: sourceKind, gitRevision: gitRevision, files: files,
                     processEntryHints: processEntryHints, indexRoot: indexRoot).model
    }

    /// Return the exact generation used by the inventory. A concurrent scan may already
    /// have advanced the stored workspace pointer by the time grouping starts.
    static func buildIndexed(
        snapshotId: String, sourceKind: OrganismSourceKind, gitRevision: String, files: [String: String],
        processEntryHints: [OrganismExternalEntryHint], indexRoot: URL?
    ) -> (model: OrganismProgramModel, index: SourceIndexSnapshot) {
        let sources = OrganismSources(files: files)
        let stored = indexRoot.flatMap { root in
            try? SourceCodeIndex.snapshot(root: root, texts: sources.texts,
                                          scope: "organism:" + snapshotId, historical: sourceKind != .liveWorkspace)
        }
        let index = stored ?? SourceCodeIndex.analyze(texts: sources.texts)
        var inventory = OrganismProgramInventory(sources: sources, indexed: index)
        inventory.addProcessEntryHints(processEntryHints, fileSet: sources.fileSet)
        // The presentation and recorded spans can address existing module IDs. Architectural membership is projected separately.
        let modules = inventory.modules()
        let (fileDeps, moduleVessels) = OrganismDependencyResolver.resolve(sources, index: index)

        var model = OrganismProgramModel(
            origin: OrganismSnapshotOrigin(snapshotId: snapshotId, sourceKind: sourceKind, gitRevision: gitRevision),
            contents: .init(
                modules: modules, files: inventory.files, functions: inventory.functions,
                languageReports: inventory.languageReports()
            ),
            dependencies: .init(files: fileDeps, modules: moduleVessels)
        )
        model.sourceIndexID = stored?.id
        model.sourceGroups = index.groups
        var packages = index.files.compactMapValues { $0.package?.name }.filter { $0.value != "main" }
        for group in index.groups where group.id.hasPrefix("package:") {
            for path in group.paths { packages[path] = group.name }
        }
        model.declaredPackages = packages
        return (model, index)
    }

    /// Captures exact working-tree file bytes (tracked + optionally untracked non-ignored files)
    /// and computes a distinct local-edit snapshot identity anchored at `baseCommit` (or `HEAD`).
    public static func captureWorkingTreeSnapshot(
        repoRoot: URL,
        baseCommit: String? = nil,
        includeUntracked: Bool = true,
        explicitFiles: [String]? = nil
    ) throws -> (snapshotId: String, gitRevision: String, files: [String: Data]) {
        let resolvedCommit = try OrganismSourceReader.resolveCommitHash(repoRoot: repoRoot, revision: baseCommit ?? "HEAD")
        let candidatePaths = try OrganismSourceReader.workingTreeCandidates(
            repoRoot: repoRoot, includeUntracked: includeUntracked, explicitFiles: explicitFiles
        )
        let captured = try OrganismSourceReader.readWorkingTreeFiles(repoRoot: repoRoot, paths: candidatePaths)

        let digest = OrganismSnapshotIdentity.computeCanonicalDigest(files: captured)
        let snapshotId = OrganismSnapshotIdentity.localEditsId(baseCommit: resolvedCommit, contentDigest: digest)
        return (snapshotId: snapshotId, gitRevision: resolvedCommit, files: captured)
    }

    /// Reads `baseCommit` from Git, overlays all files found under `overlayDirectory` (including untracked files),
    /// removes `deletedFiles`, and returns the combined snapshot identity and exact file bytes.
    public static func materializeLocalOverlaySnapshot(
        repoRoot: URL,
        baseCommit: String,
        overlayDirectory: URL,
        deletedFiles: [String] = []
    ) throws -> (snapshotId: String, files: [String: Data]) {
        let resolvedCommit = try OrganismSourceReader.resolveCommitHash(repoRoot: repoRoot, revision: baseCommit)
        var files = try OrganismSourceReader.readGitCommitBlobs(repoRoot: repoRoot, commit: resolvedCommit, maxBytes: nil)
        for deleted in deletedFiles { files.removeValue(forKey: normalizeRelativePath(deleted)) }

        var isDir: ObjCBool = false
        guard FileManager.default.fileExists(atPath: overlayDirectory.path, isDirectory: &isDir), isDir.boolValue else {
            throw OrganismError.sourceDirectoryNotFound(overlayDirectory.path)
        }
        for (relPath, data) in try OrganismSourceReader.readDirectoryFiles(directory: overlayDirectory, maxBytes: nil) {
            files[relPath] = data
        }

        let digest = OrganismSnapshotIdentity.computeCanonicalDigest(files: files)
        return (OrganismSnapshotIdentity.localEditsId(baseCommit: resolvedCommit, contentDigest: digest), files)
    }

    /// Builds a program model from a previously persisted captured-sources directory on disk.
    public static func buildFromCapturedDirectory(
        sourceDirectory: URL,
        snapshotId: String,
        gitRevision: String,
        processEntryHints: [OrganismExternalEntryHint] = [], indexRoot: URL? = nil
    ) throws -> OrganismProgramModel {
        var isDir: ObjCBool = false
        guard FileManager.default.fileExists(atPath: sourceDirectory.path, isDirectory: &isDir), isDir.boolValue else {
            throw OrganismError.sourceDirectoryNotFound(sourceDirectory.path)
        }
        let textFiles = OrganismSourceReader.decodeTextFiles(from: try OrganismSourceReader.readDirectoryFiles(directory: sourceDirectory, maxBytes: maxFileBytes))
        let sourceKind: OrganismSourceKind = snapshotId.hasPrefix("commit:") ? .committed : .localEdits
        return buildFromFiles(
            snapshotId: snapshotId, sourceKind: sourceKind, gitRevision: gitRevision,
            files: textFiles, processEntryHints: processEntryHints, indexRoot: indexRoot
        )
    }

    /// Detects unambiguous 1-to-1 file renames (`[oldPath: newPath]`) reported by Git between two commits.
    public static func detectGitRenames(repoRoot: URL, fromCommit: String, toCommit: String) -> [String: String] {
        OrganismRenameDetector.unambiguousRenames(repoRoot: repoRoot, fromCommit: fromCommit, toCommit: toCommit)
    }

    /// The language of a file, judged by its name first and its extension second; `"unknown"` when neither is known.
    public static func detectLanguage(for path: String) -> String {
        let url = URL(fileURLWithPath: path)
        let name = url.lastPathComponent
        if let byName = OrganismLanguageTable.codeFileNames[name] { return byName }
        let lowerName = name.lowercased()
        if lowerName == ".env" || lowerName.hasPrefix(".env.") || lowerName.hasSuffix(".env") { return "properties" }
        if [".npmrc", ".yarnrc", ".editorconfig", ".gitconfig", ".gitattributes"].contains(lowerName) { return "properties" }
        return OrganismLanguageTable.codeExtensions[url.pathExtension.lowercased()] ?? "unknown"
    }

    /// How deeply a language is analyzed: functions for the languages with an extractor, otherwise files only.
    public static func precision(for language: String) -> OrganismLanguagePrecision {
        functionLanguages.contains(language) ? .filesAndFunctions : .filesOnly
    }

    static func capturedIdentity(in directory: URL, baseCommit: String) throws -> String {
        let files = try OrganismSourceReader.readDirectoryFiles(directory: directory, maxBytes: nil)
        return OrganismSnapshotIdentity.localEditsId(
            baseCommit: baseCommit, contentDigest: OrganismSnapshotIdentity.computeCanonicalDigest(files: files)
        )
    }

    // MARK: - Paths & Identifiers

    static func staticCodeLanguage(for language: String) -> StaticCodeLanguage {
        switch language {
        case "swift": return .swift
        case "javascript": return .javascript
        case "typescript": return .typescript
        case "python": return .python
        case "go": return .go
        case "rust": return .rust
        case "java", "kotlin", "scala", "csharp", "dart", "c", "cpp", "objectivec", "objectivecpp": return .cFamily
        default: return .other
        }
    }

    static func modulePath(for filePath: String) -> String {
        let dir = (filePath as NSString).deletingLastPathComponent
        return dir.isEmpty ? "." : dir
    }

    static func moduleId(for modulePath: String) -> String { "mod:\(modulePath)" }
    static func fileId(for filePath: String) -> String { "file:\(filePath)" }

    static func normalizeRelativePath(_ rawPath: String) -> String {
        var parts: [String] = []
        for segment in rawPath.replacingOccurrences(of: "\\", with: "/").split(separator: "/") {
            let s = String(segment)
            if s.isEmpty || s == "." { continue }
            if s == ".." { if !parts.isEmpty { parts.removeLast() }; continue }
            parts.append(s)
        }
        return parts.joined(separator: "/")
    }

    static func isSafeRelativePath(_ rawPath: String) -> Bool {
        guard !rawPath.isEmpty, !rawPath.hasPrefix("/"), !rawPath.contains("\0") else { return false }
        for segment in rawPath.replacingOccurrences(of: "\\", with: "/").split(separator: "/", omittingEmptySubsequences: false) {
            if segment.isEmpty || segment == "." || segment == ".." { return false }
        }
        return true
    }

    static func isInSkippedDirectory(_ relPath: String) -> Bool {
        let components = relPath.split(separator: "/")
        return components.count > 1 && components.dropLast().contains { skippedDirectories.contains(String($0)) }
    }
}
