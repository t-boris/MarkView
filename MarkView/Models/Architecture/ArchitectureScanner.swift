import Foundation
import CryptoKit
#if canImport(MarkViewCore)
import MarkViewCore
#endif

/// Deterministic architecture scan of a project folder — no AI.
///
/// Produces the Modules view (folders → files, file-level dependency edges, external
/// packages), the Docs view (markdown files and the links between them), per-file
/// documentation coverage and the list of deployment config files. Runs off the main
/// thread; call `run()` from a detached task.
struct ArchitectureScanner {
    let root: URL
    /// Progress for large folders: (phase, done, total); total 0 = no count for the phase.
    /// Called from the scanning thread, at most every few dozen files.
    var onProgress: (@Sendable (String, Int, Int) -> Void)? = nil

    static let maxParseBytes = 512 * 1024

    /// A code file that takes part in the Modules view.
    typealias Source = (path: String, language: String)

    struct Result {
        var modules: ArchView
        var docs: ArchView
        var coverage: [String: CoverageEntry]
        var metrics: [String: FileMetrics]
        var coverageReport: String?
        var deploymentHints: [String]
        var deploymentSignature: String
        var gitHead: String?
        var sourceFileCount: Int
        /// Recognized code files left out of the Modules view, per language and reason.
        var skipped: [CodeCoverage.Skipped]
        var sourceIndex: SourceIndexSnapshot? = nil
    }

    /// Raised when the Deployment map asks for something new, so a stored map is made again.
    static let deploymentMapVersion = "deployment-2"

    /// Languages drawn in the Modules view; config and plain text are left out.
    static let nonGraphLanguages: Set<String> = ["", "properties", "diff", "toml", "cmake", "dockerfile"]
    /// Build scripts recognized as shell but never part of the dependency graph.
    private static let buildScriptNames: Set<String> = ["Makefile", "GNUmakefile", "Procfile"]
    /// Folders the scan never enters; `ProjectChangeWatcher` ignores changes inside them too.
    static let skippedDirectories: Set<String> = [
        "node_modules", "build", "dist", "out", "target", "Pods", "DerivedData", ".build",
        "venv", ".venv", "__pycache__", "coverage", ".next", ".nuxt", ProjectPaths.localFolderName, ".git",
        ProjectPaths.insightFolderName, ".idea", ".vscode", "bower_components",
    ]
    static let manifestNames: Set<String> = [
        "package.json", "Package.swift", "go.mod", "Cargo.toml", "pyproject.toml", "setup.py",
        "pom.xml", "build.gradle", "build.gradle.kts", "Gemfile", "composer.json", "project.yml",
    ]

    func run() -> Result {
        onProgress?("Listing files", 0, 0)
        let allFiles = listFiles()
        onProgress?("Reading git history", 0, 0)
        let git = gitHistory()

        let inventory = inventory(of: allFiles)
        let documents = inventory.docs + inventory.textDocs
        let sourcePaths = Set(inventory.sources.map(\.path))
        let contents = readContents(sources: inventory.sources, documents: documents)
        onProgress?("Building the structure", 0, 0)

        let configurations = allFiles.filter(SourceImportIndex.isConfiguration)
            .reduce(into: [String: String]()) { $0[$1] = read($1) }
        let code = contents.filter { sourcePaths.contains($0.key) }
        let sourceIndex = (try? SourceCodeIndex.snapshot(root: root, texts: code, configurations: configurations, scope: "xray"))
            ?? SourceCodeIndex.analyze(texts: code, configurations: configurations)
        var modules = modulesView(of: inventory, allFiles: allFiles, contents: contents, sourceIndex: sourceIndex)
        let (docsView, docRefs) = buildDocsView(docs: documents, sourcePaths: sourcePaths, contents: contents)
        modules.edges += Self.documentLinkEdges(in: docsView, documents: Set(inventory.docs))
        let coverage = computeCoverage(sources: inventory.sources.map(\.path), docRefs: docRefs, times: git.times)
        let report = lineCoverageReport(sourcePaths: sourcePaths)
        onProgress?("Measuring complexity", 0, inventory.sources.count)
        var metrics = computeMetrics(sources: inventory.sources, contents: contents, modules: modules, git: git,
                                     lineCoverage: report.coverage, measurements: sourceIndex.measurements)
        // Documents get history facts too, so Freshness also colours the Book view.
        for doc in documents {
            metrics["m:" + doc] = documentMetrics(doc, contents: contents, git: git)
        }

        let hints = inventory.hints.sorted()
        return Result(modules: modules, docs: docsView, coverage: coverage, metrics: metrics,
                      coverageReport: report.name, deploymentHints: hints,
                      deploymentSignature: Self.signature(of: [Self.deploymentMapVersion, sourceIndex.id]
                        + hints.map { fileSignature($0) }),
                      gitHead: git.head, sourceFileCount: inventory.sources.count, skipped: inventory.skipped, sourceIndex: sourceIndex)
    }

    // MARK: - Inventory

    /// The project's files, sorted into what each view reads.
    private struct Inventory {
        var sources: [Source] = []      // source files for the Modules view
        var docs: [String] = []         // Markdown: the Structure and Logical views and the Book
        var textDocs: [String] = []     // other text documents (.txt, .rst, .adoc, .org): the Book only
        var hints: [String] = []        // deployment config files
        var skipped: [CodeCoverage.Skipped] = []
    }

    private func inventory(of allFiles: [String]) -> Inventory {
        var inventory = Inventory()
        var skipped: [String: [CodeCoverage.SkipReason: Int]] = [:]   // language → reason → files
        for path in allFiles {
            let url = root.appendingPathComponent(path)
            let name = url.lastPathComponent
            if FileType.markdownExtensions.contains(url.pathExtension.lowercased()) {
                inventory.docs.append(path)
                continue
            }
            if BookBuilder.isTextDocument(path) {
                inventory.textDocs.append(path)
                continue
            }
            if ProjectOperationDiscovery.isDeploymentHint(path) || ProjectOperationDiscovery.shipsSoftware(path, root: root) {
                inventory.hints.append(path)
            }
            guard let language = FileType.codeLanguage(for: url) else { continue }
            if let reason = Self.skipReason(name: name, url: url, language: language) {
                skipped[language.isEmpty ? "text" : language, default: [:]][reason, default: 0] += 1
                continue
            }
            inventory.sources.append((path, language))
        }
        inventory.skipped = skipped.sorted { $0.key < $1.key }.flatMap { language, reasons in
            reasons.sorted { $0.key.rawValue < $1.key.rawValue }
                .map { CodeCoverage.Skipped(language: language, reason: $0.key, files: $0.value) }
        }
        return inventory
    }

    private func readContents(sources: [Source], documents: [String]) -> [String: String] {
        var contents: [String: String] = [:]
        for (index, source) in sources.enumerated() {
            contents[source.path] = read(source.path)
            if index % 50 == 0 { onProgress?("Reading files", index, sources.count) }
        }
        // Documents are project content too (a notes vault is mostly markdown): they join
        // the Structure and Logical views. Metrics that only mean something for code
        // (complexity, tests, doc coverage) still use `sources` alone.
        for (index, doc) in documents.enumerated() {
            contents[doc] = read(doc)
            if index % 50 == 0 { onProgress?("Reading documents", index, documents.count) }
        }
        return contents
    }

    private func modulesView(of inventory: Inventory, allFiles: [String], contents: [String: String],
                             sourceIndex: SourceIndexSnapshot) -> ArchView {
        let manifests = Set(allFiles.filter { Self.manifestNames.contains(($0 as NSString).lastPathComponent) })
        let declaredDeps = declaredDependencies(manifests: manifests)
        return ModulesViewBuilder(root: root, sources: inventory.sources + inventory.docs.map { ($0, "markdown") },
                                  contents: contents, manifests: manifests, declaredDeps: declaredDeps,
                                  read: sourceIndex.links).build()
    }

    /// Links between documents are their dependencies (section links count for their documents).
    private static func documentLinkEdges(in docsView: ArchView, documents: Set<String>) -> [ArchEdge] {
        var docLinks: [String: Int] = [:]
        var docLinkOrder: [String] = []
        for edge in docsView.edges where edge.kind == "links" {
            let from = String(edge.source.dropFirst(2).prefix { $0 != "#" }), to = String(edge.target.dropFirst(2).prefix { $0 != "#" })
            guard documents.contains(from), documents.contains(to), from != to else { continue }
            let key = from + "→" + to
            if docLinks[key] == nil { docLinkOrder.append(key) }
            docLinks[key, default: 0] += edge.weight
        }
        return docLinkOrder.map { key in
            let parts = key.components(separatedBy: "→")
            return ArchEdge(source: "m:" + parts[0], target: "m:" + parts[1], kind: "links", weight: docLinks[key] ?? 1)
        }
    }

    // MARK: - Signatures and commands

    private func fileSignature(_ path: String) -> String {
        Self.fileSignature(path, root: root)
    }

    private static func fileSignature(_ path: String, root: URL) -> String {
        let values = try? root.appendingPathComponent(path).resourceValues(forKeys: [.fileSizeKey, .contentModificationDateKey])
        return "\(path):\(values?.fileSize ?? 0):\(Int(values?.contentModificationDate?.timeIntervalSince1970 ?? 0))"
    }

    static func sourceSignature(_ path: String, root: URL) -> String {
        signature(of: [fileSignature(path, root: root)])
    }

    static func signature(of parts: [String]) -> String {
        var hasher = SHA256()
        for part in parts { hasher.update(data: Data(part.utf8)); hasher.update(data: Data([0])) }
        return hasher.finalize().prefix(12).map { String(format: "%02x", $0) }.joined()
    }

    /// Run a command and return stdout, or nil when it cannot start or exits non-zero (stderr is dropped, nothing is cut,
    /// no time limit). Blocks the calling thread: the scanner and its callers run on background threads, never the main thread.
    static func runTool(_ executable: String, _ arguments: [String]) -> String? {
        let result = Subprocess.runBlocking(SubprocessSpec(
            executable: executable, arguments: arguments, timeout: 0, maxOutputBytes: SubprocessSpec.unboundedOutput
        ).with { $0.stderrRouting = .discard })
        return result.succeeded ? result.stdout : nil
    }

    /// A folder that is a software project: a build manifest at its root, or at
    /// least ten source files within the first few levels.
    static func looksLikeCodeProject(_ root: URL) -> Bool {
        if hasBuildManifest(root) { return true }
        let fm = FileManager.default
        guard let enumerator = fm.enumerator(at: root, includingPropertiesForKeys: nil,
                                             options: [.skipsHiddenFiles, .skipsPackageDescendants]) else { return false }
        var code = 0, seen = 0
        while let url = enumerator.nextObject() as? URL, seen < 2000 {
            seen += 1
            if skippedDirectories.contains(url.lastPathComponent) || enumerator.level > 4 {
                enumerator.skipDescendants(); continue
            }
            if let language = FileType.codeLanguage(for: url), !nonGraphLanguages.contains(language) {
                code += 1
                if code >= 10 { return true }
            }
        }
        return false
    }

    private static func hasBuildManifest(_ root: URL) -> Bool {
        guard let names = try? FileManager.default.contentsOfDirectory(atPath: root.path) else { return false }
        return names.contains { manifestNames.contains($0) || $0.hasSuffix(".xcodeproj") || $0.hasSuffix(".sln") }
    }

    /// Why a recognized code file stays out of the Modules view: configuration and
    /// build formats have no dependency graph, and minified or bundled third-party
    /// code (or anything over the parse limit) is not the project's own architecture.
    static func skipReason(name: String, url: URL, language: String) -> CodeCoverage.SkipReason? {
        if nonGraphLanguages.contains(language) || buildScriptNames.contains(name) { return .configFormat }
        let lower = name.lowercased()
        if lower.contains(".min.") || lower.contains(".bundle.") || lower.contains(".bundled.") { return .generatedBundle }
        let size = (try? url.resourceValues(forKeys: [.fileSizeKey]).fileSize) ?? 0
        return size > maxParseBytes ? .tooLarge : nil
    }

    // MARK: - Patterns

    /// Compiles a pattern written as a literal in this scanner; a typo in one is a programming error.
    static func pattern(_ source: String, options: NSRegularExpression.Options = []) -> NSRegularExpression {
        do {
            return try NSRegularExpression(pattern: source, options: options)
        } catch {
            preconditionFailure("Invalid built-in scanner pattern \(source): \(error)")
        }
    }

    static func matches(_ regex: NSRegularExpression, in text: String, group: Int = 1) -> [String] {
        let range = NSRange(text.startIndex..., in: text)
        return regex.matches(in: text, range: range).compactMap { match in
            guard match.numberOfRanges > group, let r = Range(match.range(at: group), in: text) else { return nil }
            return String(text[r])
        }
    }
}

extension CodeCoverage.Capabilities {
    /// What the shipping scanner and the local outline pass understand.
    static let current = CodeCoverage.Capabilities(
        dependencyLanguages: SourceLinks.languages,
        outlineLanguages: XRayContent.outlineLanguages)
}
