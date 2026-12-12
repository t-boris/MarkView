import Foundation
import os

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

    /// Languages whose import statements are resolved into `.confirmed` dependencies.
    public static let importLanguages: Set<String> = [
        "javascript", "typescript", "html", "python", "go", "rust",
        "c", "cpp", "objectivec", "objectivecpp", "ruby", "swift",
    ]

    /// Languages whose uniquely declared types are resolved into `.inferred` type-reference dependencies.
    public static let typeReferenceLanguages: Set<String> = [
        "swift", "java", "kotlin", "scala", "csharp", "dart", "objectivec", "objectivecpp",
    ]

    private static let staticSymbolLanguages: Set<String> = [
        "swift", "javascript", "typescript", "python", "go", "rust",
        "java", "kotlin", "csharp", "c", "cpp", "objectivec", "objectivecpp",
    ]

    private static let extraFunctionLanguages: Set<String> = [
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
        let resolvedCommit = try resolveCommitHash(repoRoot: repoRoot, revision: gitRevision)
        let blobs = try readGitCommitBlobs(repoRoot: repoRoot, commit: resolvedCommit, maxBytes: maxFileBytes)
        let textFiles = decodeTextFiles(from: blobs)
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
            processEntryHints: processEntryHints
        )
    }

    /// Pure in-memory program model builder from `[relativePath: utf8Text]`.
    public static func buildFromFiles(
        snapshotId: String,
        sourceKind: OrganismSourceKind,
        gitRevision: String,
        files: [String: String],
        processEntryHints: [OrganismExternalEntryHint] = []
    ) -> OrganismProgramModel {
        var normalizedFiles: [String: String] = [:]
        normalizedFiles.reserveCapacity(files.count)
        for (rawPath, text) in files {
            let path = normalizeRelativePath(rawPath)
            guard !path.isEmpty, !isInSkippedDirectory(path) else { continue }
            normalizedFiles[path] = text
        }

        let sortedPaths = normalizedFiles.keys.sorted()
        let fileSet = Set(sortedPaths)
        var rawLinesByPath: [String: [String]] = [:]
        var languageByPath: [String: String] = [:]
        var locByPath: [String: Int] = [:]
        var revisionContents: [String: RevisionFileContent] = [:]

        for path in sortedPaths {
            let text = normalizedFiles[path] ?? ""
            let lines = RevisionFileContent.normalizedLines(text)
            rawLinesByPath[path] = lines
            locByPath[path] = lineCount(of: lines, text: text)
            let lang = detectLanguage(for: path)
            languageByPath[path] = lang
            if staticSymbolLanguages.contains(lang) {
                revisionContents[path] = RevisionFileContent(path: path, text: text)
            }
        }

        let symbolIndex = StaticSymbolIndex(files: revisionContents)
        var organismFiles: [OrganismFile] = []
        organismFiles.reserveCapacity(sortedPaths.count)
        var organismFunctions: [OrganismFunction] = []
        var filesByModule: [String: [OrganismFile]] = [:]
        var functionsByFileId: [String: [Int]] = [:]
        var entryPointsByModuleId: [String: [OrganismEntryPoint]] = [:]
        var seenEntryPointIds = Set<String>()

        for path in sortedPaths {
            let modPath = modulePath(for: path)
            let modId = moduleId(for: modPath)
            let fId = fileId(for: path)
            let lang = languageByPath[path] ?? "unknown"
            let prec = precision(for: lang)
            let loc = locByPath[path] ?? 0
            var orgFile = OrganismFile(
                id: fId, moduleId: modId, modulePath: modPath, filePath: path,
                name: (path as NSString).lastPathComponent, language: lang, precision: prec,
                loc: loc, isParsed: prec == .filesAndFunctions,
                sourceLocation: OrganismSourceLocation(filePath: path, line: 1, endLine: max(1, loc))
            )
            orgFile.isProduction = !OrganismAnatomyAnalyzer.isNoisePath(path)
            organismFiles.append(orgFile)
            filesByModule[modPath, default: []].append(orgFile)

            let rawLines = rawLinesByPath[path] ?? []
            let extractedDecls = extractFunctions(path: path, language: lang, rawLines: rawLines, symbolIndex: symbolIndex)
            let swiftMainTypes = lang == "swift" ? detectSwiftAtMainTypes(rawLines: rawLines) : Set<String>()
            var baseIdCounts: [String: Int] = [:]

            for decl in extractedDecls {
                let baseId = "fn:\(modPath)|\(path)|\(decl.enclosingType ?? "")|\(decl.name)"
                let count = (baseIdCounts[baseId] ?? 0) + 1
                baseIdCounts[baseId] = count
                let fnId = count == 1 ? baseId : "\(baseId)#\(count)"
                let qualified = decl.enclosingType.map { "\($0).\(decl.name)" } ?? decl.name
                let entryKind = detectFunctionEntryKind(
                    name: decl.name, enclosingType: decl.enclosingType, language: lang,
                    filePath: path, startLine: decl.startLine, rawLines: rawLines, swiftMainTypes: swiftMainTypes
                )
                var fn = OrganismFunction(
                    id: fnId, fileId: fId, moduleId: modId, modulePath: modPath, filePath: path,
                    enclosingType: decl.enclosingType, name: decl.name, qualifiedName: qualified,
                    language: lang, loc: max(1, decl.endLine - decl.startLine + 1),
                    sourceLocation: OrganismSourceLocation(filePath: path, line: decl.startLine, endLine: decl.endLine),
                    isEntryPoint: entryKind != nil
                )
                if rawLines.indices.contains(decl.startLine - 1) {
                    let header = rawLines[decl.startLine - 1]
                    switch lang {
                    case "go": fn.isPublicInterface = decl.name.first?.isUppercase
                    case "swift", "kotlin", "java", "csharp", "rust", "typescript", "javascript", "php":
                        fn.isPublicInterface = header.contains(#/^\s*(?:(?:final|static|async|override)\s+)*(?:public|open|export|pub)\s+/#)
                    default: break
                    }
                }
                functionsByFileId[fId, default: []].append(organismFunctions.count)
                organismFunctions.append(fn)

                if let kind = entryKind {
                    let epId = "ep:\(kind)|\(fnId)"
                    if seenEntryPointIds.insert(epId).inserted {
                        entryPointsByModuleId[modId, default: []].append(OrganismEntryPoint(
                            id: epId, name: qualified, kind: kind, filePath: path, line: decl.startLine, functionId: fnId
                        ))
                    }
                }
            }

            detectNonFunctionEntryPoints(
                path: path, moduleId: modId, language: lang, rawLines: rawLines,
                fileFunctions: (functionsByFileId[fId] ?? []).map { organismFunctions[$0] },
                seenIds: &seenEntryPointIds, entryPointsByModuleId: &entryPointsByModuleId
            )
        }

        // Merge external Process workflow entry hints.
        for hint in processEntryHints {
            let normPath = normalizeRelativePath(hint.filePath)
            guard fileSet.contains(normPath) else { continue }
            let modId = moduleId(for: modulePath(for: normPath))
            let fnIndices = functionsByFileId[fileId(for: normPath)] ?? []
            var matchedFnId: String?
            if let bestIdx = fnIndices
                .filter({ organismFunctions[$0].sourceLocation.line <= hint.line && hint.line <= (organismFunctions[$0].sourceLocation.endLine ?? organismFunctions[$0].sourceLocation.line) })
                .min(by: { lhs, rhs in
                    let lSpan = (organismFunctions[lhs].sourceLocation.endLine ?? organismFunctions[lhs].sourceLocation.line) - organismFunctions[lhs].sourceLocation.line
                    let rSpan = (organismFunctions[rhs].sourceLocation.endLine ?? organismFunctions[rhs].sourceLocation.line) - organismFunctions[rhs].sourceLocation.line
                    return lSpan < rSpan
                }) {
                organismFunctions[bestIdx].isEntryPoint = true
                matchedFnId = organismFunctions[bestIdx].id
            }
            let epId = matchedFnId.map { "ep:processWorkflow|\($0)|\(hint.name)" } ?? "ep:processWorkflow|\(normPath)|\(hint.name)"
            if seenEntryPointIds.insert(epId).inserted {
                entryPointsByModuleId[modId, default: []].append(OrganismEntryPoint(
                    id: epId, name: hint.name, kind: "processWorkflow",
                    filePath: normPath, line: max(1, hint.line), functionId: matchedFnId
                ))
            }
        }

        let sortedModulePaths = filesByModule.keys.sorted()
        let modulePathSet = Set(sortedModulePaths)
        let modules: [OrganismModule] = sortedModulePaths.map { modPath in
            let modFiles = filesByModule[modPath] ?? []
            let modId = moduleId(for: modPath)
            let eps = (entryPointsByModuleId[modId] ?? []).sorted {
                $0.line != $1.line ? $0.line < $1.line : $0.id < $1.id
            }
            return OrganismModule(
                id: modId, modulePath: modPath,
                name: modPath == "." ? "." : (modPath as NSString).lastPathComponent,
                parentId: nearestParentModuleId(for: modPath, existingModules: modulePathSet),
                primaryLanguage: dominantLanguage(in: modFiles),
                loc: modFiles.reduce(0) { $0 + $1.loc },
                fileCount: modFiles.count, entryPoints: eps
            )
        }

        let (fileDeps, moduleVessels) = resolveDependencies(
            sortedPaths: sortedPaths, fileSet: fileSet, files: normalizedFiles,
            rawLinesByPath: rawLinesByPath, languageByPath: languageByPath
        )

        return OrganismProgramModel(
            snapshotId: snapshotId, sourceKind: sourceKind, gitRevision: gitRevision,
            analyzerVersion: OrganismConstants.analyzerVersion, createdAt: Date(),
            modules: modules, files: organismFiles, functions: organismFunctions,
            fileDependencies: fileDeps, moduleVessels: moduleVessels,
            languageReports: buildLanguageReports(files: organismFiles, functions: organismFunctions)
        )
    }

    /// Captures exact working-tree file bytes (tracked + optionally untracked non-ignored files)
    /// and computes a distinct local-edit snapshot identity anchored at `baseCommit` (or `HEAD`).
    public static func captureWorkingTreeSnapshot(
        repoRoot: URL,
        baseCommit: String? = nil,
        includeUntracked: Bool = true,
        explicitFiles: [String]? = nil
    ) throws -> (snapshotId: String, gitRevision: String, files: [String: Data]) {
        let resolvedCommit = try resolveCommitHash(repoRoot: repoRoot, revision: baseCommit ?? "HEAD")
        let candidatePaths: [String]
        if let explicitFiles {
            var unique: [String] = []
            var seen = Set<String>()
            for raw in explicitFiles {
                guard isSafeRelativePath(raw) else { throw OrganismError.invalidRelativePath(raw) }
                let norm = normalizeRelativePath(raw)
                if seen.insert(norm).inserted { unique.append(norm) }
            }
            candidatePaths = unique.sorted()
        } else {
            let lsArgs = includeUntracked
                ? ["-C", repoRoot.path, "ls-files", "-co", "--exclude-standard", "-z"]
                : ["-C", repoRoot.path, "ls-files", "-c", "-z"]
            let res = Subprocess.runBlocking(SubprocessSpec(
                executable: "git", arguments: lsArgs, timeout: 30, maxOutputBytes: SubprocessSpec.unboundedOutput
            ))
            guard res.succeeded else {
                throw OrganismError.gitCommandFailed(res.stderr.trimmingCharacters(in: .whitespacesAndNewlines))
            }
            candidatePaths = res.stdout.split(separator: "\0")
                .map { normalizeRelativePath(String($0)) }
                .filter { !$0.isEmpty && !isInSkippedDirectory($0) }
                .sorted()
        }

        let fm = FileManager.default
        var captured: [String: Data] = [:]
        captured.reserveCapacity(candidatePaths.count)
        for relPath in candidatePaths {
            guard isSafeRelativePath(relPath) else { continue }
            let fileURL = repoRoot.appendingPathComponent(relPath)
            guard ProjectPaths.containsStrictly(fileURL, root: repoRoot) else { continue }
            var isDir: ObjCBool = false
            guard fm.fileExists(atPath: fileURL.path, isDirectory: &isDir), !isDir.boolValue else { continue }
            captured[relPath] = try Data(contentsOf: fileURL)
        }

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
        let resolvedCommit = try resolveCommitHash(repoRoot: repoRoot, revision: baseCommit)
        var files = try readGitCommitBlobs(repoRoot: repoRoot, commit: resolvedCommit, maxBytes: nil)
        for deleted in deletedFiles { files.removeValue(forKey: normalizeRelativePath(deleted)) }

        var isDir: ObjCBool = false
        guard FileManager.default.fileExists(atPath: overlayDirectory.path, isDirectory: &isDir), isDir.boolValue else {
            throw OrganismError.sourceDirectoryNotFound(overlayDirectory.path)
        }
        for (relPath, data) in try readDirectoryFiles(directory: overlayDirectory, maxBytes: nil) {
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
        processEntryHints: [OrganismExternalEntryHint] = []
    ) throws -> OrganismProgramModel {
        var isDir: ObjCBool = false
        guard FileManager.default.fileExists(atPath: sourceDirectory.path, isDirectory: &isDir), isDir.boolValue else {
            throw OrganismError.sourceDirectoryNotFound(sourceDirectory.path)
        }
        let textFiles = decodeTextFiles(from: try readDirectoryFiles(directory: sourceDirectory, maxBytes: maxFileBytes))
        let sourceKind: OrganismSourceKind = snapshotId.hasPrefix("commit:") ? .committed : .localEdits
        return buildFromFiles(
            snapshotId: snapshotId, sourceKind: sourceKind, gitRevision: gitRevision,
            files: textFiles, processEntryHints: processEntryHints
        )
    }

    /// Detects unambiguous 1-to-1 file renames (`[oldPath: newPath]`) reported by Git between two commits.
    public static func detectGitRenames(repoRoot: URL, fromCommit: String, toCommit: String) -> [String: String] {
        let res = Subprocess.runBlocking(SubprocessSpec(
            executable: "git",
            arguments: ["-C", repoRoot.path, "diff", "--find-renames", "-M", "--name-status", "-z", fromCommit, toCommit],
            timeout: 30, maxOutputBytes: SubprocessSpec.unboundedOutput
        ))
        guard res.succeeded else { return [:] }
        var tokens = res.stdout.split(separator: "\0", omittingEmptySubsequences: false).map(String.init)
        if tokens.last?.isEmpty == true { tokens.removeLast() }

        var rawPairs: [(old: String, new: String)] = []
        var i = 0
        while i < tokens.count {
            let status = tokens[i]
            if status.hasPrefix("R") {
                if i + 2 < tokens.count {
                    let oldPath = normalizeRelativePath(tokens[i + 1])
                    let newPath = normalizeRelativePath(tokens[i + 2])
                    if !oldPath.isEmpty && !newPath.isEmpty && oldPath != newPath {
                        rawPairs.append((oldPath, newPath))
                    }
                }
                i += 3
            } else if status.hasPrefix("C") {
                i += 3
            } else {
                i += 2
            }
        }

        var oldCounts: [String: Int] = [:]
        var newCounts: [String: Int] = [:]
        for pair in rawPairs {
            oldCounts[pair.old, default: 0] += 1
            newCounts[pair.new, default: 0] += 1
        }
        var result: [String: String] = [:]
        for pair in rawPairs where oldCounts[pair.old] == 1 && newCounts[pair.new] == 1 {
            result[pair.old] = pair.new
        }
        return result
    }

    // MARK: - Language Detection & Precision

    public static func detectLanguage(for path: String) -> String {
        let url = URL(fileURLWithPath: path)
        let name = url.lastPathComponent
        if let byName = codeFileNames[name] { return byName }
        let lowerName = name.lowercased()
        if lowerName == ".env" || lowerName.hasPrefix(".env.") || lowerName.hasSuffix(".env") { return "properties" }
        if [".npmrc", ".yarnrc", ".editorconfig", ".gitconfig", ".gitattributes"].contains(lowerName) { return "properties" }
        return codeExtensions[url.pathExtension.lowercased()] ?? "unknown"
    }

    public static func precision(for language: String) -> OrganismLanguagePrecision {
        functionLanguages.contains(language) ? .filesAndFunctions : .filesOnly
    }

    private static let codeFileNames: [String: String] = [
        "Dockerfile": "dockerfile", "Containerfile": "dockerfile", "Makefile": "shell",
        "GNUmakefile": "shell", "Procfile": "shell", "CMakeLists.txt": "cmake",
        "Gemfile": "ruby", "Rakefile": "ruby", "Podfile": "ruby", "Fastfile": "ruby",
        "Brewfile": "ruby", "Vagrantfile": "ruby", "Jenkinsfile": "groovy",
    ]

    private static let codeExtensions: [String: String] = {
        var map: [String: String] = [:]
        func add(_ lang: String, _ exts: String...) { exts.forEach { map[$0] = lang } }
        add("javascript", "js", "mjs", "cjs", "jsx"); add("typescript", "ts", "tsx", "mts", "cts")
        add("python", "py", "pyi", "pyw"); add("go", "go"); add("rust", "rs"); add("swift", "swift")
        add("java", "java"); add("kotlin", "kt", "kts"); add("scala", "scala", "sc"); add("csharp", "cs")
        add("dart", "dart"); add("c", "c")
        add("cpp", "h", "cc", "cpp", "cxx", "hpp", "hh", "hxx", "ino", "cu")
        add("objectivec", "m"); add("objectivecpp", "mm")
        add("ruby", "rb", "rake", "gemspec", "ex", "exs"); add("php", "php"); add("lua", "lua")
        add("shell", "sh", "bash", "zsh", "fish", "ksh", "command")
        add("html", "html", "htm", "vue", "svelte", "xhtml")
        add("css", "css"); add("scss", "scss"); add("less", "less"); add("sass", "sass"); add("sql", "sql")
        add("markdown", "md", "markdown", "mdown", "mkd"); add("json", "json"); add("yaml", "yml", "yaml")
        add("xml", "xml", "plist", "xsd", "xsl", "xslt", "svg"); add("toml", "toml")
        add("perl", "pl", "pm"); add("r", "r"); add("powershell", "ps1", "psm1", "psd1")
        add("protobuf", "proto"); add("diff", "diff", "patch")
        add("properties", "properties", "ini", "cfg", "conf", "env", "editorconfig")
        add("cmake", "cmake"); add("haskell", "hs"); add("clojure", "clj", "cljs", "cljc", "edn")
        add("erlang", "erl", "hrl"); add("groovy", "groovy", "gradle"); add("julia", "jl")
        add("ocaml", "ml", "mli"); add("fsharp", "fs", "fsx", "fsi"); add("crystal", "cr")
        return map
    }()

    // MARK: - Git & Disk I/O Helpers

    private static func resolveCommitHash(repoRoot: URL, revision: String) throws -> String {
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

    private struct GitTreeEntry { let oid: String; let size: Int; let path: String }

    private static func readGitCommitBlobs(repoRoot: URL, commit: String, maxBytes: Int?) throws -> [String: Data] {
        let treeRes = Subprocess.runBlocking(SubprocessSpec(
            executable: "git", arguments: ["-C", repoRoot.path, "ls-tree", "-r", "-l", "-z", commit],
            timeout: 30, maxOutputBytes: SubprocessSpec.unboundedOutput
        ))
        guard treeRes.succeeded else {
            throw OrganismError.gitCommandFailed(treeRes.stderr.trimmingCharacters(in: .whitespacesAndNewlines))
        }

        var entries: [GitTreeEntry] = []
        for rawEntry in treeRes.stdout.split(separator: "\0") {
            guard let tabIdx = rawEntry.firstIndex(of: "\t") else { continue }
            let meta = rawEntry[..<tabIdx].split(whereSeparator: { $0 == " " })
            guard meta.count >= 4, meta[1] == "blob", meta[0] != "120000" else { continue }
            let size = Int(meta[3]) ?? 0
            if let maxBytes, size > maxBytes { continue }
            let relPath = normalizeRelativePath(String(rawEntry[rawEntry.index(after: tabIdx)...]))
            guard !relPath.isEmpty, !isInSkippedDirectory(relPath) else { continue }
            entries.append(GitTreeEntry(oid: String(meta[2]), size: size, path: relPath))
        }
        guard !entries.isEmpty else { return [:] }

        var uniqueOids: [String] = []
        var seenOids = Set<String>()
        for entry in entries where seenOids.insert(entry.oid).inserted { uniqueOids.append(entry.oid) }

        let batchOutput = try runRawBlocking(SubprocessSpec(
            executable: "git", arguments: ["-C", repoRoot.path, "cat-file", "--batch"],
            stdin: Data((uniqueOids.joined(separator: "\n") + "\n").utf8), timeout: 60, stderrRouting: .capture
        ))
        let blobByOid = parseGitCatFileBatch(batchOutput)
        var result: [String: Data] = [:]
        result.reserveCapacity(entries.count)
        for entry in entries {
            if let data = blobByOid[entry.oid] { result[entry.path] = data }
        }
        return result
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

    static func capturedIdentity(in directory: URL, baseCommit: String) throws -> String {
        let files = try readDirectoryFiles(directory: directory, maxBytes: nil)
        return OrganismSnapshotIdentity.localEditsId(
            baseCommit: baseCommit, contentDigest: OrganismSnapshotIdentity.computeCanonicalDigest(files: files)
        )
    }

    private static func readDirectoryFiles(directory: URL, maxBytes: Int?) throws -> [String: Data] {
        let canonicalRoot = ProjectPaths.canonical(directory)
        guard let enumerator = FileManager.default.enumerator(
            at: canonicalRoot,
            includingPropertiesForKeys: [.isRegularFileKey, .isDirectoryKey, .isSymbolicLinkKey, .fileSizeKey]
        ) else { return [:] }
        var files: [String: Data] = [:]
        while let url = enumerator.nextObject() as? URL {
            let values = try url.resourceValues(forKeys: [.isRegularFileKey, .isDirectoryKey, .isSymbolicLinkKey, .fileSizeKey])
            if values.isSymbolicLink == true {
                if values.isDirectory == true { enumerator.skipDescendants() }
                continue
            }
            if values.isDirectory == true {
                if skippedDirectories.contains(url.lastPathComponent) { enumerator.skipDescendants() }
                continue
            }
            guard values.isRegularFile == true else { continue }
            if let maxBytes, let size = values.fileSize, size > maxBytes { continue }
            guard ProjectPaths.containsStrictly(url, root: canonicalRoot),
                  let relPath = ProjectPaths.relativePath(of: url, under: canonicalRoot) else { continue }
            let norm = normalizeRelativePath(relPath)
            guard !norm.isEmpty, !isInSkippedDirectory(norm) else { continue }
            files[norm] = try Data(contentsOf: url)
        }
        return files
    }

    private static func decodeTextFiles(from blobs: [String: Data]) -> [String: String] {
        var result: [String: String] = [:]
        result.reserveCapacity(blobs.count)
        for (path, data) in blobs where data.count <= maxFileBytes && !data.contains(0) {
            let trimmed = data.starts(with: [0xEF, 0xBB, 0xBF]) ? Data(data.dropFirst(3)) : data
            if let text = String(data: trimmed, encoding: .utf8) { result[path] = text }
        }
        return result
    }

    // MARK: - Function Extraction

    private struct ExtractedFunction { let name: String; let enclosingType: String?; let startLine: Int; let endLine: Int }

    private static func extractFunctions(
        path: String, language: String, rawLines: [String], symbolIndex: StaticSymbolIndex
    ) -> [ExtractedFunction] {
        if staticSymbolLanguages.contains(language) {
            var results = symbolIndex.symbols(in: path)
                .filter { $0.kind == .function || $0.kind == .method }
                .map { ExtractedFunction(name: $0.name, enclosingType: $0.container, startLine: $0.startLine, endLine: max($0.startLine, $0.endLine)) }
            if language == "objectivec" || language == "objectivecpp" {
                let existingKeys = Set(results.map { "\($0.startLine):\($0.name)" })
                for m in extractObjectiveCMethods(rawLines: rawLines) where !existingKeys.contains("\(m.startLine):\(m.name)") {
                    results.append(m)
                }
            }
            return results.sorted { $0.startLine != $1.startLine ? $0.startLine < $1.startLine : $0.name < $1.name }
        }
        return extraFunctionLanguages.contains(language) ? extractExtraLanguageFunctions(language: language, rawLines: rawLines) : []
    }

    private static func extractObjectiveCMethods(rawLines: [String]) -> [ExtractedFunction] {
        guard let implRegex = compileRegex(#"^\s*@implementation\s+([A-Za-z_]\w*)"#),
              let methodRegex = compileRegex(#"^\s*[-+]\s*\([^)]+\)\s*([A-Za-z_]\w*)"#) else { return [] }
        var currentClass: String?
        var out: [ExtractedFunction] = []
        for (idx, line) in rawLines.enumerated() {
            let trimmed = line.trimmingCharacters(in: .whitespaces)
            if trimmed.hasPrefix("@end") { currentClass = nil; continue }
            if let cls = firstGroup(implRegex, in: line) { currentClass = cls; continue }
            if let sel = firstGroup(methodRegex, in: line), !trimmed.hasSuffix(";") {
                out.append(ExtractedFunction(name: sel, enclosingType: currentClass, startLine: idx + 1, endLine: findBraceBlockEndLine(lines: rawLines, startIndex: idx)))
            }
        }
        return out
    }

    private static func extractExtraLanguageFunctions(language: String, rawLines: [String]) -> [ExtractedFunction] {
        switch language {
        case "ruby": return extractRubyFunctions(rawLines: rawLines)
        case "php":
            return extractBraceExtraFunctions(
                rawLines: rawLines,
                typePattern: #"^\s*(?:abstract\s+|final\s+|readonly\s+)*(?:class|trait|interface|enum)\s+([A-Za-z_]\w*)"#,
                fnPattern: #"^\s*(?:(?:public|private|protected|static|final|abstract)\s+)*function\s+&?\s*([A-Za-z_]\w*)\s*\("#
            )
        case "scala":
            return extractBraceExtraFunctions(
                rawLines: rawLines,
                typePattern: #"^\s*(?:case\s+|sealed\s+|abstract\s+|final\s+)*(?:class|object|trait)\s+([A-Za-z_]\w*)"#,
                fnPattern: #"^\s*(?:(?:private|protected|override|final|implicit|inline)\s+)*def\s+([A-Za-z_]\w*)"#
            )
        case "dart":
            return extractBraceExtraFunctions(
                rawLines: rawLines,
                typePattern: #"^\s*(?:abstract\s+|base\s+|final\s+|sealed\s+|mixin\s+)*(?:class|mixin|extension)\s+([A-Za-z_]\w*)"#,
                fnPattern: #"^\s*(?:(?:static|external|late|const|final|Future<[^>]+>|[\w<>?]+)\s+)*([A-Za-z_]\w*)\s*\([^;{}]*\)\s*(?:async\s*)?\{"#
            )
        case "lua": return extractLuaFunctions(rawLines: rawLines)
        case "shell": return extractShellFunctions(rawLines: rawLines)
        default: return []
        }
    }

    private static func extractRubyFunctions(rawLines: [String]) -> [ExtractedFunction] {
        guard let typeRegex = compileRegex(#"^\s*(?:class|module)\s+([A-Za-z_][\w:]*)"#),
              let defRegex = compileRegex(#"^\s*def\s+(?:self\.)?([A-Za-z_][\w?!]*)"#) else { return [] }
        var typeStack: [(name: String, indent: Int)] = []
        var out: [ExtractedFunction] = []
        for (idx, line) in rawLines.enumerated() {
            let trimmed = line.trimmingCharacters(in: .whitespaces)
            if trimmed.isEmpty || trimmed.hasPrefix("#") { continue }
            let indent = leadingSpaces(of: line)
            if trimmed == "end" || trimmed.hasPrefix("end ") || trimmed.hasPrefix("end#") {
                while let top = typeStack.last, indent <= top.indent { typeStack.removeLast() }
                continue
            }
            if let typeName = firstGroup(typeRegex, in: line) { typeStack.append((typeName, indent)); continue }
            if let fnName = firstGroup(defRegex, in: line) {
                let container = typeStack.isEmpty ? nil : typeStack.map(\.name).joined(separator: ".")
                out.append(ExtractedFunction(name: fnName, enclosingType: container, startLine: idx + 1, endLine: findIndentEndLine(lines: rawLines, startIndex: idx, startIndent: indent, endKeyword: "end")))
            }
        }
        return out
    }

    private static func extractLuaFunctions(rawLines: [String]) -> [ExtractedFunction] {
        guard let fnRegex = compileRegex(#"^\s*(?:local\s+)?function\s+([A-Za-z_][\w.:]*)\s*\("#) else { return [] }
        var out: [ExtractedFunction] = []
        for (idx, line) in rawLines.enumerated() {
            let trimmed = line.trimmingCharacters(in: .whitespaces)
            if trimmed.isEmpty || trimmed.hasPrefix("--") { continue }
            if let rawName = firstGroup(fnRegex, in: line) {
                let parts = rawName.split(whereSeparator: { $0 == "." || $0 == ":" }).map(String.init)
                let container = parts.count > 1 ? parts.dropLast().joined(separator: ".") : nil
                out.append(ExtractedFunction(name: parts.last ?? rawName, enclosingType: container, startLine: idx + 1, endLine: findIndentEndLine(lines: rawLines, startIndex: idx, startIndent: leadingSpaces(of: line), endKeyword: "end")))
            }
        }
        return out
    }

    private static func extractShellFunctions(rawLines: [String]) -> [ExtractedFunction] {
        guard let fnRegex = compileRegex(#"^\s*(?:function\s+([A-Za-z_]\w*)(?:\s*\(\s*\))?|([A-Za-z_]\w*)\s*\(\s*\))\s*\{"#) else { return [] }
        var out: [ExtractedFunction] = []
        for (idx, line) in rawLines.enumerated() {
            let trimmed = line.trimmingCharacters(in: .whitespaces)
            if trimmed.isEmpty || trimmed.hasPrefix("#") { continue }
            if let match = fnRegex.firstMatch(in: line, range: NSRange(line.startIndex..., in: line)),
               let name = firstNonEmptyGroup(match, in: line) {
                out.append(ExtractedFunction(name: name, enclosingType: nil, startLine: idx + 1, endLine: findBraceBlockEndLine(lines: rawLines, startIndex: idx)))
            }
        }
        return out
    }

    private static func extractBraceExtraFunctions(rawLines: [String], typePattern: String, fnPattern: String) -> [ExtractedFunction] {
        guard let typeRegex = compileRegex(typePattern), let fnRegex = compileRegex(fnPattern) else { return [] }
        let skipKeywords: Set<String> = ["if", "for", "while", "switch", "catch", "return", "else", "when", "do"]
        var braceDepth = 0
        var typeStack: [(name: String, openDepth: Int)] = []
        var out: [ExtractedFunction] = []

        for (idx, line) in rawLines.enumerated() {
            let trimmed = line.trimmingCharacters(in: .whitespaces)
            if trimmed.isEmpty || trimmed.hasPrefix("//") || trimmed.hasPrefix("/*") || trimmed.hasPrefix("*") { continue }
            let opens = line.filter { $0 == "{" }.count
            let closes = line.filter { $0 == "}" }.count
            if let typeName = firstGroup(typeRegex, in: line), opens > 0 {
                typeStack.append((typeName, braceDepth + 1))
            } else if let fnName = firstGroup(fnRegex, in: line), !skipKeywords.contains(fnName) {
                let container = typeStack.isEmpty ? nil : typeStack.map(\.name).joined(separator: ".")
                out.append(ExtractedFunction(name: fnName, enclosingType: container, startLine: idx + 1, endLine: findBraceBlockEndLine(lines: rawLines, startIndex: idx)))
            }
            braceDepth = max(0, braceDepth + opens - closes)
            while let top = typeStack.last, top.openDepth > braceDepth { typeStack.removeLast() }
        }
        return out
    }

    private static func findBraceBlockEndLine(lines: [String], startIndex: Int) -> Int {
        var depth = 0
        var sawOpen = false
        for i in startIndex..<lines.count {
            for ch in lines[i] {
                if ch == "{" { depth += 1; sawOpen = true }
                else if ch == "}" { depth -= 1; if sawOpen && depth <= 0 { return i + 1 } }
            }
            if !sawOpen && i - startIndex > 5 { break }
        }
        return startIndex + 1
    }

    private static func findIndentEndLine(lines: [String], startIndex: Int, startIndent: Int, endKeyword: String) -> Int {
        for i in (startIndex + 1)..<lines.count {
            let trimmed = lines[i].trimmingCharacters(in: .whitespaces)
            if trimmed.isEmpty { continue }
            if leadingSpaces(of: lines[i]) <= startIndent && (trimmed == endKeyword || trimmed.hasPrefix(endKeyword + " ")) {
                return i + 1
            }
        }
        return startIndex + 1
    }

    // MARK: - Entry Point Detection

    private static func detectSwiftAtMainTypes(rawLines: [String]) -> Set<String> {
        guard let typeRegex = compileRegex(#"\b(?:struct|class|enum|actor)\s+([A-Za-z_]\w*)"#) else { return [] }
        var mainTypes = Set<String>()
        var pendingAtMain = false
        for line in rawLines {
            let trimmed = line.trimmingCharacters(in: .whitespaces)
            if trimmed.isEmpty || trimmed.hasPrefix("//") { continue }
            if trimmed.contains("@main") {
                if let typeName = firstGroup(typeRegex, in: trimmed) { mainTypes.insert(typeName); pendingAtMain = false }
                else { pendingAtMain = true }
            } else if pendingAtMain {
                if let typeName = firstGroup(typeRegex, in: trimmed) { mainTypes.insert(typeName); pendingAtMain = false }
                else if !trimmed.hasPrefix("@") { pendingAtMain = false }
            }
        }
        return mainTypes
    }

    private static func detectFunctionEntryKind(
        name: String, enclosingType: String?, language: String,
        filePath: String, startLine: Int, rawLines: [String], swiftMainTypes: Set<String>
    ) -> String? {
        if name == "main" {
            switch language {
            case "go", "python", "rust", "c", "cpp", "dart", "ruby", "php", "javascript", "typescript", "shell":
                if enclosingType == nil { return "programEntry" }
            case "swift":
                if enclosingType == nil || enclosingType.map({ swiftMainTypes.contains($0) }) == true { return "programEntry" }
            case "java", "kotlin", "csharp", "scala":
                return "programEntry"
            default: break
            }
        }
        if name == "ServeHTTP" || name == "serveHTTP" { return "handler" }
        if name.hasPrefix("Handle"), name.count > 6, name[name.index(name.startIndex, offsetBy: 6)].isUppercase { return "handler" }
        if hasRouteDecoratorAbove(startLine: startLine, rawLines: rawLines) { return "handler" }
        if name.hasPrefix("handle"), let nextChar = name.dropFirst(6).first, nextChar.isUppercase {
            let lower = filePath.lowercased()
            if lower.contains("handler") || lower.contains("router") || lower.contains("server") || lower.contains("controller") {
                return "handler"
            }
        }
        return nil
    }

    private static func hasRouteDecoratorAbove(startLine: Int, rawLines: [String]) -> Bool {
        let lowerBound = max(0, startLine - 4), upperBound = max(0, startLine - 1)
        guard lowerBound < upperBound else { return false }
        let markers = [
            "@app.route", "@app.get", "@app.post", "@app.put", "@app.delete", "@app.patch",
            "@router.get", "@router.post", "@router.put", "@router.delete", "@router.patch", "@router.route",
            "@bp.route", "@GetMapping", "@PostMapping", "@PutMapping", "@DeleteMapping", "@RequestMapping",
            "#[get(", "#[post(", "#[put(", "#[delete(",
        ]
        for idx in stride(from: upperBound - 1, through: lowerBound, by: -1) {
            let trimmed = rawLines[idx].trimmingCharacters(in: .whitespaces)
            if trimmed.isEmpty { continue }
            if markers.contains(where: { trimmed.contains($0) }) { return true }
            if !trimmed.hasPrefix("@") && !trimmed.hasPrefix("#[") { break }
        }
        return false
    }

    private static func detectNonFunctionEntryPoints(
        path: String, moduleId: String, language: String, rawLines: [String],
        fileFunctions: [OrganismFunction], seenIds: inout Set<String>,
        entryPointsByModuleId: inout [String: [OrganismEntryPoint]]
    ) {
        if language == "python" {
            for (idx, line) in rawLines.enumerated() {
                let trimmed = line.trimmingCharacters(in: .whitespaces)
                if trimmed.hasPrefix("if __name__") && (trimmed.contains("\"__main__\"") || trimmed.contains("'__main__'")) {
                    let epId = "ep:programEntry|\(path)|__main__"
                    if seenIds.insert(epId).inserted {
                        entryPointsByModuleId[moduleId, default: []].append(OrganismEntryPoint(
                            id: epId, name: "__main__", kind: "programEntry", filePath: path, line: idx + 1, functionId: nil
                        ))
                    }
                    break
                }
            }
        } else if language == "swift", !fileFunctions.contains(where: { $0.isEntryPoint && $0.name == "main" }) {
            for (idx, line) in rawLines.enumerated() {
                let trimmed = line.trimmingCharacters(in: .whitespaces)
                if trimmed == "@main" || trimmed.hasPrefix("@main ") {
                    let epId = "ep:programEntry|\(path)|@main"
                    if seenIds.insert(epId).inserted {
                        entryPointsByModuleId[moduleId, default: []].append(OrganismEntryPoint(
                            id: epId, name: "@main", kind: "programEntry", filePath: path, line: idx + 1, functionId: nil
                        ))
                    }
                    break
                }
            }
        }
    }

    // MARK: - Dependency Resolution (Confirmed Imports + Inferred Type References)

    private struct RawEdgeKey: Hashable { let source: String; let target: String; let confidence: OrganismDependencyConfidence }
    private struct ModuleVesselKey: Hashable { let source: String; let target: String; let confidence: OrganismDependencyConfidence }
    private struct ImportHit { let targetPath: String; let line: Int }

    private static func resolveDependencies(
        sortedPaths: [String], fileSet: Set<String>, files: [String: String],
        rawLinesByPath: [String: [String]], languageByPath: [String: String]
    ) -> ([OrganismFileDependency], [OrganismModuleVessel]) {
        var byBasename: [String: [String]] = [:]
        var filesByDir: [String: [String]] = [:]
        var swiftModuleDirs: [String: [String]] = [:]
        for path in sortedPaths {
            byBasename[(path as NSString).lastPathComponent, default: []].append(path)
            let dir = (path as NSString).deletingLastPathComponent
            filesByDir[dir, default: []].append(path)
            if languageByPath[path] == "swift", !dir.isEmpty {
                swiftModuleDirs[(dir as NSString).lastPathComponent, default: []].append(path)
            }
        }

        let goModules = extractGoModules(sortedPaths: sortedPaths, files: files)
        var evidenceByFileEdge: [RawEdgeKey: [OrganismDependencyEvidence]] = [:]
        var seenEvidenceKeys = Set<String>()

        func recordEvidence(source: String, target: String, line: Int, confidence: OrganismDependencyConfidence) {
            guard source != target, fileSet.contains(target) else { return }
            guard seenEvidenceKeys.insert("\(source)|\(target)|\(line)|\(confidence.rawValue)").inserted else { return }
            let rawLines = rawLinesByPath[source] ?? []
            let snippet = (line >= 1 && line <= rawLines.count) ? rawLines[line - 1].trimmingCharacters(in: .whitespacesAndNewlines) : ""
            evidenceByFileEdge[RawEdgeKey(source: source, target: target, confidence: confidence), default: []].append(
                OrganismDependencyEvidence(sourceFilePath: source, targetFilePath: target, line: line, snippet: snippet, confidence: confidence)
            )
        }

        // 1. Confirmed imports across all 12 import languages.
        for path in sortedPaths {
            let lang = languageByPath[path] ?? "unknown"
            guard importLanguages.contains(lang), let text = files[path] else { continue }
            let hits = resolveFileImports(
                path: path, language: lang, text: text, fileSet: fileSet,
                byBasename: byBasename, filesByDir: filesByDir, goModules: goModules, swiftModuleDirs: swiftModuleDirs
            )
            for hit in hits { recordEvidence(source: path, target: hit.targetPath, line: hit.line, confidence: .confirmed) }
        }

        // 2. Inferred type-name references across the 8 type-reference languages.
        let typeFiles = sortedPaths.filter { typeReferenceLanguages.contains(languageByPath[$0] ?? "") }
        if !typeFiles.isEmpty,
           let declRegex = compileRegex(#"\b(?:class|struct|enum|protocol|actor|interface|record|object|trait|typealias)\s+([A-Z][A-Za-z0-9_]*)\b"#),
           let objcDeclRegex = compileRegex(#"@(?:interface|protocol)\s+([A-Z][A-Za-z0-9_]*)\b"#),
           let identRegex = compileRegex(#"\b[A-Z][A-Za-z0-9_]{2,}\b"#) {
            var strippedByPath: [String: [String]] = [:]
            var declaredByFamily: [String: [String: Set<String>]] = [:]

            for path in typeFiles {
                guard let text = files[path] else { continue }
                let lang = languageByPath[path] ?? "unknown"
                let family = typeReferenceFamily(for: lang)
                let stripped = StaticDependencyTracer.stripCommentsAndStrings(text, language: staticCodeLanguage(for: lang))
                strippedByPath[path] = stripped
                for line in stripped {
                    for name in regexMatches(declRegex, in: line, group: 1) { declaredByFamily[family, default: [:]][name, default: []].insert(path) }
                    if lang == "objectivec" || lang == "objectivecpp" {
                        for name in regexMatches(objcDeclRegex, in: line, group: 1) { declaredByFamily[family, default: [:]][name, default: []].insert(path) }
                    }
                }
            }

            let uniqueByFamily = declaredByFamily.mapValues { map in map.compactMapValues { $0.count == 1 ? $0.first : nil } }
            for path in typeFiles {
                let family = typeReferenceFamily(for: languageByPath[path] ?? "unknown")
                guard let unique = uniqueByFamily[family], !unique.isEmpty, let stripped = strippedByPath[path] else { continue }
                for (idx, line) in stripped.enumerated() {
                    for name in regexMatches(identRegex, in: line, group: 0) {
                        if let owner = unique[name], owner != path {
                            recordEvidence(source: path, target: owner, line: idx + 1, confidence: .inferred)
                        }
                    }
                }
            }
        }

        var fileDeps: [OrganismFileDependency] = []
        fileDeps.reserveCapacity(evidenceByFileEdge.count)
        var vesselEvidence: [ModuleVesselKey: [OrganismDependencyEvidence]] = [:]

        for (key, rawEv) in evidenceByFileEdge {
            let sortedEv = rawEv.sorted { ($0.line, $0.sourceFilePath, $0.targetFilePath) < ($1.line, $1.sourceFilePath, $1.targetFilePath) }
            let srcFileId = fileId(for: key.source), tgtFileId = fileId(for: key.target)
            let srcModId = moduleId(for: modulePath(for: key.source)), tgtModId = moduleId(for: modulePath(for: key.target))
            fileDeps.append(OrganismFileDependency(
                id: "fdep:\(srcFileId)->\(tgtFileId):\(key.confidence.rawValue)",
                sourceFileId: srcFileId, targetFileId: tgtFileId,
                sourceModuleId: srcModId, targetModuleId: tgtModId,
                confidence: key.confidence, evidence: sortedEv
            ))
            if srcModId != tgtModId {
                vesselEvidence[ModuleVesselKey(source: srcModId, target: tgtModId, confidence: key.confidence), default: []].append(contentsOf: sortedEv)
            }
        }
        fileDeps.sort { $0.id < $1.id }

        let moduleVessels: [OrganismModuleVessel] = vesselEvidence.map { key, evList in
            let sortedEv = evList.sorted { ($0.sourceFilePath, $0.line, $0.targetFilePath) < ($1.sourceFilePath, $1.line, $1.targetFilePath) }
            let distinctLines = Set(sortedEv.map { "\($0.sourceFilePath):\($0.line)" }).count
            return OrganismModuleVessel(
                id: "vessel:\(key.source)->\(key.target):\(key.confidence.rawValue)",
                sourceModuleId: key.source, targetModuleId: key.target,
                confidence: key.confidence, distinctLineCount: distinctLines, evidence: sortedEv
            )
        }.sorted { $0.id < $1.id }

        return (fileDeps, moduleVessels)
    }

    private static func resolveFileImports(
        path: String, language: String, text: String, fileSet: Set<String>,
        byBasename: [String: [String]], filesByDir: [String: [String]],
        goModules: [(module: String, dir: String)], swiftModuleDirs: [String: [String]]
    ) -> [ImportHit] {
        let dir = (path as NSString).deletingLastPathComponent
        let commentStripped: [String]
        if language == "html" { commentStripped = stripHTMLComments(text) }
        else if language == "ruby" || language == "python" { commentStripped = StaticDependencyTracer.stripCommentsOnly(text, language: .python) }
        else { commentStripped = StaticDependencyTracer.stripCommentsOnly(text, language: staticCodeLanguage(for: language)) }

        switch language {
        case "javascript", "typescript", "html": return resolveJSTSImports(lines: commentStripped, dir: dir, isHTML: language == "html", fileSet: fileSet)
        case "python": return resolvePythonImports(lines: commentStripped, dir: dir, fileSet: fileSet)
        case "go": return resolveGoImports(lines: commentStripped, goModules: goModules, filesByDir: filesByDir)
        case "rust": return resolveRustImports(lines: commentStripped, path: path, dir: dir, fileSet: fileSet)
        case "c", "cpp", "objectivec", "objectivecpp": return resolveCIncludes(lines: commentStripped, dir: dir, fileSet: fileSet, byBasename: byBasename)
        case "ruby": return resolveRubyRequires(lines: commentStripped, dir: dir, fileSet: fileSet)
        case "swift": return resolveSwiftImports(lines: commentStripped, sourceDir: dir, swiftModuleDirs: swiftModuleDirs)
        default: return []
        }
    }

    private static func resolveJSTSImports(lines: [String], dir: String, isHTML: Bool, fileSet: Set<String>) -> [ImportHit] {
        guard let jsRegex = compileRegex(#"(?:import|export)\s[^'"`;]*?from\s*['"]([^'"]+)['"]|import\s*['"]([^'"]+)['"]|(?:require|import)\(\s*['"]([^'"]+)['"]\s*\)"#),
              let fromTailRegex = compileRegex(#"\bfrom\s*['"]([^'"]+)['"]"#),
              let htmlAssetRegex = compileRegex(#"(?:src|href)\s*=\s*['"]([^'"]+)['"]"#) else { return [] }
        var hits: [ImportHit] = []
        var inMultilineImport = false
        for (idx, line) in lines.enumerated() {
            let trimmed = line.trimmingCharacters(in: .whitespaces)
            var specifiers: [String] = isHTML ? regexMatches(htmlAssetRegex, in: line, group: 1) : []
            for match in jsRegex.matches(in: line, range: NSRange(line.startIndex..., in: line)) {
                if let spec = firstNonEmptyGroup(match, in: line) { specifiers.append(spec) }
            }
            if inMultilineImport {
                specifiers.append(contentsOf: regexMatches(fromTailRegex, in: line, group: 1))
                if line.contains(";") || line.contains(" from ") || trimmed.hasPrefix("from ") { inMultilineImport = false }
            } else if (trimmed.hasPrefix("import ") || trimmed.hasPrefix("import{") || trimmed.hasPrefix("export {") || trimmed.hasPrefix("export{")),
                      specifiers.isEmpty, !line.contains(";") {
                inMultilineImport = true
            }
            for spec in specifiers {
                if let target = resolveJSSpecifier(spec, dir: dir, fileSet: fileSet) { hits.append(ImportHit(targetPath: target, line: idx + 1)) }
            }
        }
        return hits
    }

    private static func resolveJSSpecifier(_ spec: String, dir: String, fileSet: Set<String>) -> String? {
        if spec.hasPrefix("./") || spec.hasPrefix("../") {
            return matchJSPath(normalizeRelativePath(dir.isEmpty ? spec : "\(dir)/\(spec)"), fileSet: fileSet)
        }
        if spec.hasPrefix("/") { return matchJSPath(normalizeRelativePath(String(spec.dropFirst())), fileSet: fileSet) }
        if spec.hasPrefix("@/") || spec.hasPrefix("~/") {
            let rest = String(spec.dropFirst(2))
            for rootPrefix in ["src", "app", ""] {
                if let hit = matchJSPath(normalizeRelativePath(rootPrefix.isEmpty ? rest : "\(rootPrefix)/\(rest)"), fileSet: fileSet) { return hit }
            }
        }
        return nil
    }

    private static func matchJSPath(_ base: String, fileSet: Set<String>) -> String? {
        if fileSet.contains(base) { return base }
        let extensions = ["ts", "tsx", "js", "jsx", "mjs", "cjs", "mts", "cts", "vue", "svelte"]
        for ext in extensions where fileSet.contains("\(base).\(ext)") { return "\(base).\(ext)" }
        for ext in extensions where fileSet.contains("\(base)/index.\(ext)") { return "\(base)/index.\(ext)" }
        if base.hasSuffix(".js") {
            let stem = String(base.dropLast(3))
            for ext in ["ts", "tsx"] where fileSet.contains("\(stem).\(ext)") { return "\(stem).\(ext)" }
        }
        return nil
    }

    private static func resolvePythonImports(lines: [String], dir: String, fileSet: Set<String>) -> [ImportHit] {
        guard let fromRegex = compileRegex(#"^\s*from\s+(\.*[\w.]*)\s+import\s+(.+)$"#),
              let importRegex = compileRegex(#"^\s*import\s+(.+)$"#) else { return [] }
        var hits: [ImportHit] = []
        var idx = 0
        while idx < lines.count {
            let line = lines[idx]
            let lineNum = idx + 1
            let range = NSRange(line.startIndex..., in: line)
            if let match = fromRegex.firstMatch(in: line, range: range),
               let modRange = Range(match.range(at: 1), in: line),
               let namesRange = Range(match.range(at: 2), in: line) {
                let moduleSpec = String(line[modRange])
                var namesChunk = String(line[namesRange])
                if namesChunk.contains("(") && !namesChunk.contains(")") {
                    var nextIdx = idx + 1
                    while nextIdx < lines.count {
                        namesChunk += " " + lines[nextIdx]
                        if lines[nextIdx].contains(")") { break }
                        nextIdx += 1
                    }
                    idx = nextIdx
                }
                let cleaned = namesChunk.replacingOccurrences(of: "(", with: "").replacingOccurrences(of: ")", with: "")
                let names = cleaned.split(separator: ",").compactMap { item -> String? in
                    let base = item.trimmingCharacters(in: .whitespaces).components(separatedBy: " as ").first?.trimmingCharacters(in: .whitespaces) ?? ""
                    return base.isEmpty || base == "*" ? nil : base
                }
                var matchedSubmodule = false
                for name in names {
                    let combined = moduleSpec.hasSuffix(".") ? "\(moduleSpec)\(name)" : "\(moduleSpec).\(name)"
                    if let target = resolvePythonModule(combined, fromDir: dir, fileSet: fileSet) {
                        hits.append(ImportHit(targetPath: target, line: lineNum))
                        matchedSubmodule = true
                    }
                }
                if !matchedSubmodule, let target = resolvePythonModule(moduleSpec, fromDir: dir, fileSet: fileSet) {
                    hits.append(ImportHit(targetPath: target, line: lineNum))
                }
            } else if let match = importRegex.firstMatch(in: line, range: range),
                      let listRange = Range(match.range(at: 1), in: line) {
                for rawPart in line[listRange].split(separator: ",") {
                    let mod = rawPart.trimmingCharacters(in: .whitespaces).components(separatedBy: " as ").first?.trimmingCharacters(in: .whitespaces) ?? ""
                    if let target = resolvePythonModule(mod, fromDir: dir, fileSet: fileSet) {
                        hits.append(ImportHit(targetPath: target, line: lineNum))
                    }
                }
            }
            idx += 1
        }
        return hits
    }

    private static func resolvePythonModule(_ module: String, fromDir dir: String, fileSet: Set<String>) -> String? {
        guard !module.isEmpty else { return nil }
        if module.hasPrefix(".") {
            var base = dir
            let dots = module.prefix(while: { $0 == "." }).count
            for _ in 1..<max(dots, 1) { base = (base as NSString).deletingLastPathComponent }
            let rest = module.dropFirst(dots).replacingOccurrences(of: ".", with: "/")
            let candidate = normalizeRelativePath(rest.isEmpty ? base : (base.isEmpty ? rest : "\(base)/\(rest)"))
            return firstExisting(["\(candidate).py", "\(candidate)/__init__.py"], in: fileSet)
        }
        let rel = module.replacingOccurrences(of: ".", with: "/")
        var roots = [""]
        var ancestor = dir
        while !ancestor.isEmpty { roots.append(ancestor); ancestor = (ancestor as NSString).deletingLastPathComponent }
        roots += ["src", "lib", "app"]
        for base in roots {
            let candidate = normalizeRelativePath(base.isEmpty ? rel : "\(base)/\(rel)")
            if let hit = firstExisting(["\(candidate).py", "\(candidate)/__init__.py"], in: fileSet) { return hit }
        }
        return nil
    }

    private static func extractGoModules(sortedPaths: [String], files: [String: String]) -> [(module: String, dir: String)] {
        var result: [(module: String, dir: String)] = []
        for path in sortedPaths where (path as NSString).lastPathComponent == "go.mod" {
            guard let text = files[path] else { continue }
            for rawLine in text.split(separator: "\n") {
                let trimmed = rawLine.trimmingCharacters(in: .whitespaces)
                if trimmed.hasPrefix("module ") {
                    let modName = trimmed.dropFirst("module ".count).trimmingCharacters(in: CharacterSet(charactersIn: " \t\""))
                    if !modName.isEmpty { result.append((modName, (path as NSString).deletingLastPathComponent)) }
                    break
                }
            }
        }
        return result
    }

    private static func resolveGoImports(
        lines: [String], goModules: [(module: String, dir: String)], filesByDir: [String: [String]]
    ) -> [ImportHit] {
        guard !goModules.isEmpty,
              let singleRegex = compileRegex(#"^\s*import\s+(?:[A-Za-z_.]\w*\s+)?"([^"]+)""#),
              let blockStartRegex = compileRegex(#"^\s*import\s*\("#),
              let blockLineRegex = compileRegex(#"^\s*(?:[A-Za-z_.]\w*\s+)?"([^"]+)""#) else { return [] }
        var inImportBlock = false
        var hits: [ImportHit] = []
        for (idx, line) in lines.enumerated() {
            let trimmed = line.trimmingCharacters(in: .whitespaces)
            var spec: String?
            if inImportBlock {
                if trimmed.hasPrefix(")") { inImportBlock = false; continue }
                spec = firstGroup(blockLineRegex, in: line)
                if trimmed.contains(")") { inImportBlock = false }
            } else if blockStartRegex.firstMatch(in: line, range: NSRange(line.startIndex..., in: line)) != nil {
                spec = firstGroup(blockLineRegex, in: line)
                if !trimmed.contains(")") { inImportBlock = true }
            } else {
                spec = firstGroup(singleRegex, in: line)
            }
            guard let importSpec = spec else { continue }
            for (moduleName, moduleDir) in goModules where importSpec == moduleName || importSpec.hasPrefix(moduleName + "/") {
                let rel = String(importSpec.dropFirst(moduleName.count)).trimmingCharacters(in: CharacterSet(charactersIn: "/"))
                let targetDir = normalizeRelativePath(moduleDir.isEmpty ? rel : (rel.isEmpty ? moduleDir : "\(moduleDir)/\(rel)"))
                if let targetFile = primaryFileInDirectory(targetDir, preferredExtension: "go", filesByDir: filesByDir) {
                    hits.append(ImportHit(targetPath: targetFile, line: idx + 1))
                }
                break
            }
        }
        return hits
    }

    private static func resolveRustImports(lines: [String], path: String, dir: String, fileSet: Set<String>) -> [ImportHit] {
        guard let modRegex = compileRegex(#"^\s*(?:pub(?:\([^)]*\))?\s+)?mod\s+(\w+)\s*;"#),
              let useRegex = compileRegex(#"^\s*(?:pub(?:\([^)]*\))?\s+)?use\s+([\w:]+)"#) else { return [] }
        var hits: [ImportHit] = []
        for (idx, line) in lines.enumerated() {
            let lineNum = idx + 1
            if let modName = firstGroup(modRegex, in: line) {
                let base = dir.isEmpty ? modName : "\(dir)/\(modName)"
                if let hit = firstExisting(["\(base).rs", "\(base)/mod.rs"], in: fileSet) { hits.append(ImportHit(targetPath: hit, line: lineNum)) }
            }
            if let usePath = firstGroup(useRegex, in: line) {
                let parts = usePath.split(separator: ":").filter { !$0.isEmpty }.map(String.init)
                guard let head = parts.first, head == "crate" || head == "super" || head == "self" else { continue }
                let base = head == "crate" ? rustCrateRoot(for: path) : (head == "super" ? (dir as NSString).deletingLastPathComponent : dir)
                var segments = Array(parts.dropFirst())
                while !segments.isEmpty {
                    let rel = base.isEmpty ? segments.joined(separator: "/") : "\(base)/\(segments.joined(separator: "/"))"
                    if let hit = firstExisting(["\(rel).rs", "\(rel)/mod.rs"], in: fileSet) {
                        hits.append(ImportHit(targetPath: hit, line: lineNum))
                        break
                    }
                    segments.removeLast()
                }
            }
        }
        return hits
    }

    private static func rustCrateRoot(for path: String) -> String {
        var dir = (path as NSString).deletingLastPathComponent
        while !dir.isEmpty {
            if (dir as NSString).lastPathComponent == "src" { return dir }
            dir = (dir as NSString).deletingLastPathComponent
        }
        return "src"
    }

    private static func resolveCIncludes(lines: [String], dir: String, fileSet: Set<String>, byBasename: [String: [String]]) -> [ImportHit] {
        guard let incRegex = compileRegex(#"^\s*#\s*(?:include|import)\s*"([^"]+)""#) else { return [] }
        var hits: [ImportHit] = []
        for (idx, line) in lines.enumerated() {
            guard let spec = firstGroup(incRegex, in: line) else { continue }
            if let hit = firstExisting([dir.isEmpty ? spec : "\(dir)/\(spec)", spec], in: fileSet) {
                hits.append(ImportHit(targetPath: hit, line: idx + 1))
            } else if let candidates = byBasename[(spec as NSString).lastPathComponent], candidates.count == 1 {
                hits.append(ImportHit(targetPath: candidates[0], line: idx + 1))
            }
        }
        return hits
    }

    private static func resolveRubyRequires(lines: [String], dir: String, fileSet: Set<String>) -> [ImportHit] {
        guard let reqRegex = compileRegex(#"^\s*require(_relative)?\s+['"]([^'"]+)['"]"#) else { return [] }
        var hits: [ImportHit] = []
        for (idx, line) in lines.enumerated() {
            guard let match = reqRegex.firstMatch(in: line, range: NSRange(line.startIndex..., in: line)),
                  let specRange = Range(match.range(at: 2), in: line) else { continue }
            let spec = String(line[specRange])
            let isRelative = match.range(at: 1).location != NSNotFound
            let base = normalizeRelativePath((isRelative && !dir.isEmpty) ? "\(dir)/\(spec)" : spec)
            if let hit = firstExisting(["\(base).rb", base, "lib/\(base).rb"], in: fileSet) {
                hits.append(ImportHit(targetPath: hit, line: idx + 1))
            }
        }
        return hits
    }

    private static func resolveSwiftImports(lines: [String], sourceDir: String, swiftModuleDirs: [String: [String]]) -> [ImportHit] {
        guard let importRegex = compileRegex(#"^\s*(?:@\w+\s+)*import\s+(?:class\s+|struct\s+|enum\s+|func\s+|protocol\s+)?([A-Za-z_]\w*)"#) else { return [] }
        var hits: [ImportHit] = []
        for (idx, line) in lines.enumerated() {
            guard let modName = firstGroup(importRegex, in: line), let candidates = swiftModuleDirs[modName] else { continue }
            if let target = candidates.filter({ ($0 as NSString).deletingLastPathComponent != sourceDir }).sorted().first {
                hits.append(ImportHit(targetPath: target, line: idx + 1))
            }
        }
        return hits
    }

    // MARK: - Language Reports & Utilities

    private static func buildLanguageReports(files: [OrganismFile], functions: [OrganismFunction]) -> [OrganismLanguageReport] {
        var fileCounts: [String: Int] = [:], parsedCounts: [String: Int] = [:], fnCounts: [String: Int] = [:]
        for file in files {
            fileCounts[file.language, default: 0] += 1
            if file.isParsed { parsedCounts[file.language, default: 0] += 1 }
        }
        for fn in functions { fnCounts[fn.language, default: 0] += 1 }
        return fileCounts.keys.sorted().map { lang in
            OrganismLanguageReport(
                language: lang, precision: precision(for: lang),
                fileCount: fileCounts[lang] ?? 0, functionCount: fnCounts[lang] ?? 0, parsedFileCount: parsedCounts[lang] ?? 0
            )
        }
    }

    private static func dominantLanguage(in files: [OrganismFile]) -> String {
        var locByLang: [String: Int] = [:]
        for file in files { locByLang[file.language, default: 0] += max(1, file.loc) }
        let nonUnknown = locByLang.filter { $0.key != "unknown" }
        let pool = nonUnknown.isEmpty ? locByLang : nonUnknown
        return pool.max { $0.value != $1.value ? $0.value < $1.value : $0.key > $1.key }?.key ?? "unknown"
    }

    private static func nearestParentModuleId(for modPath: String, existingModules: Set<String>) -> String? {
        guard modPath != "." else { return nil }
        var current = (modPath as NSString).deletingLastPathComponent
        while !current.isEmpty {
            if existingModules.contains(current) { return moduleId(for: current) }
            current = (current as NSString).deletingLastPathComponent
        }
        return existingModules.contains(".") ? moduleId(for: ".") : nil
    }

    private static func primaryFileInDirectory(_ dir: String, preferredExtension: String, filesByDir: [String: [String]]) -> String? {
        guard let candidates = filesByDir[dir], !candidates.isEmpty else { return nil }
        let matchingExt = candidates.filter { ($0 as NSString).pathExtension.lowercased() == preferredExtension }
        let pool = matchingExt.isEmpty ? candidates : matchingExt
        let nonTests = pool.filter { !$0.hasSuffix("_test.\(preferredExtension)") }
        return (nonTests.isEmpty ? pool : nonTests).sorted().first
    }

    private static func firstExisting(_ candidates: [String], in fileSet: Set<String>) -> String? {
        for candidate in candidates {
            let norm = normalizeRelativePath(candidate)
            if fileSet.contains(norm) { return norm }
        }
        return nil
    }

    private static func typeReferenceFamily(for language: String) -> String {
        switch language {
        case "java", "kotlin": return "jvm"
        case "objectivec", "objectivecpp": return "objc"
        default: return language
        }
    }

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

    private static func stripHTMLComments(_ text: String) -> [String] {
        let chars = Array(text.replacingOccurrences(of: "\r\n", with: "\n").replacingOccurrences(of: "\r", with: "\n"))
        var out = ""
        out.reserveCapacity(chars.count)
        var i = 0, inComment = false
        while i < chars.count {
            if !inComment, i + 3 < chars.count, chars[i] == "<", chars[i + 1] == "!", chars[i + 2] == "-", chars[i + 3] == "-" {
                inComment = true; out.append("    "); i += 4; continue
            }
            if inComment {
                if i + 2 < chars.count, chars[i] == "-", chars[i + 1] == "-", chars[i + 2] == ">" {
                    inComment = false; out.append("   "); i += 3
                } else {
                    out.append(chars[i] == "\n" ? "\n" : " "); i += 1
                }
                continue
            }
            out.append(chars[i]); i += 1
        }
        return out.components(separatedBy: "\n")
    }

    private static func lineCount(of lines: [String], text: String) -> Int {
        if text.isEmpty { return 0 }
        return (lines.count > 1 && lines.last?.isEmpty == true) ? lines.count - 1 : lines.count
    }

    private static func leadingSpaces(of line: String) -> Int {
        var count = 0
        for ch in line {
            if ch == " " { count += 1 } else if ch == "\t" { count += 4 } else { break }
        }
        return count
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

    private static func isInSkippedDirectory(_ relPath: String) -> Bool {
        let components = relPath.split(separator: "/")
        return components.count > 1 && components.dropLast().contains { skippedDirectories.contains(String($0)) }
    }

    private static func compileRegex(_ pattern: String, options: NSRegularExpression.Options = []) -> NSRegularExpression? {
        try? NSRegularExpression(pattern: pattern, options: options)
    }

    private static func firstGroup(_ regex: NSRegularExpression, in text: String, group: Int = 1) -> String? {
        guard let match = regex.firstMatch(in: text, range: NSRange(text.startIndex..., in: text)),
              match.numberOfRanges > group, let r = Range(match.range(at: group), in: text) else { return nil }
        return String(text[r])
    }

    private static func firstNonEmptyGroup(_ match: NSTextCheckingResult, in text: String) -> String? {
        for idx in 1..<match.numberOfRanges {
            if let r = Range(match.range(at: idx), in: text), !text[r].isEmpty { return String(text[r]) }
        }
        return nil
    }

    private static func regexMatches(_ regex: NSRegularExpression, in text: String, group: Int) -> [String] {
        regex.matches(in: text, range: NSRange(text.startIndex..., in: text)).compactMap { match in
            guard match.numberOfRanges > group, let r = Range(match.range(at: group), in: text) else { return nil }
            return String(text[r])
        }
    }
}
