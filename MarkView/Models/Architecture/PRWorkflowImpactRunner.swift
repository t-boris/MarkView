import Foundation
import MarkViewCore

/// Off-main runner that gathers git/working-copy revision contents and saved origin revisions,
/// then delegates deterministic workflow impact calculation to `PRWorkflowImpactAnalyzer`.
enum PRWorkflowImpactRunner {
    static let maxIndexedFiles = 600
    static let maxFileBytes = ArchitectureScanner.maxParseBytes
    static let maxOriginCommitsPerFile = 40

    static let batchChunkSize = 30

    /// What one impact calculation is made from.
    struct Request: Sendable {
        let diffText: String
        let scenarios: [ProcessScenario]
        let baseCommit: String?
        /// nil when the working copy is the head side.
        let headCommit: String?
        let modulesFiles: [String]
        let currentSignatures: [String: String]
        let root: URL
        let projectRoot: URL
    }

    private struct RevisionContents {
        var base: [String: RevisionFileContent] = [:]
        var head: [String: RevisionFileContent] = [:]
    }

    static func run(_ request: Request) -> PRWorkflowImpactReport {
        let qa = WorkflowQAContext(
            links: WorkflowQALinkStore.links(root: request.projectRoot),
            scenarios: WorkflowQALinkStore.loadScenarios(root: request.projectRoot)
        )
        if request.scenarios.isEmpty {
            return PRWorkflowImpactReport(coverage: .init(isComplete: true, evaluatedWorkflowCount: 0))
        }
        return PRWorkflowImpactAnalyzer.analyze(PRWorkflowImpactAnalyzer.Input(
            diffText: request.diffText,
            scenarios: request.scenarios,
            revisions: revisionFiles(for: request),
            currentSignatures: request.currentSignatures,
            qa: qa
        ))
    }

    /// The contents of the candidate files on both sides of the diff, and the revisions the workflows were saved from.
    private static func revisionFiles(for request: Request) -> PRRevisionFiles {
        let parsedDiff = UnifiedDiffParser.parse(request.diffText)
        guard let baseCommit = request.baseCommit, isSafeGitRev(baseCommit) else {
            return PRRevisionFiles(available: false)
        }

        let allOldPaths = Set(parsedDiff.compactMap(\.oldPath).filter(isSafeRelativePath))
        let allNewPaths = Set(parsedDiff.compactMap(\.newPath).filter(isSafeRelativePath))
        let candidatePaths = collectCandidatePaths(
            scenarios: request.scenarios,
            changedPaths: allOldPaths.union(allNewPaths),
            modulesFiles: request.modulesFiles
        )

        let contents: RevisionContents
        if let headCommit = request.headCommit {
            guard isSafeGitRev(headCommit) else { return PRRevisionFiles(available: false) }
            contents = RevisionContents(
                base: readGitFiles(paths: candidatePaths, commit: baseCommit, root: request.root),
                head: readGitFiles(paths: candidatePaths, commit: headCommit, root: request.root)
            )
        } else {
            contents = workingCopyContents(
                paths: candidatePaths,
                changedPaths: allOldPaths.union(allNewPaths),
                removedFromHead: allOldPaths.subtracting(allNewPaths),
                baseCommit: baseCommit,
                root: request.root
            )
        }

        let origin = discoverOriginFiles(
            scenarios: request.scenarios,
            baseFiles: contents.base,
            headFiles: contents.head,
            root: request.root
        )
        return PRRevisionFiles(base: contents.base, head: contents.head, originByPathAndHash: origin)
    }

    /// Working copy IS head (`local`, `cmp:`, `at:`): read unchanged files once from disk.
    private static func workingCopyContents(
        paths: [String],
        changedPaths: Set<String>,
        removedFromHead: Set<String>,
        baseCommit: String,
        root: URL
    ) -> RevisionContents {
        var contents = RevisionContents()
        var basePathsToRead: [String] = []
        for path in paths {
            if Task.isCancelled { break }
            if changedPaths.contains(path) {
                basePathsToRead.append(path)
                if !removedFromHead.contains(path), let file = readDiskFile(path: path, root: root) {
                    contents.head[path] = file
                }
            } else if let file = readDiskFile(path: path, root: root) {
                contents.base[path] = file
                contents.head[path] = file
            }
        }
        if !basePathsToRead.isEmpty, !Task.isCancelled {
            for (path, content) in readGitFiles(paths: basePathsToRead, commit: baseCommit, root: root) {
                contents.base[path] = content
            }
        }
        return contents
    }

    /// Loads current QA links/scenarios for the web payload and refreshes `pr.workflowImpact` in place.
    static func applyQALinks(
        root: URL,
        to pr: inout PROverlay?
    ) -> (links: [WorkflowQALink], scenarios: [QAScenarioSummary]) {
        let links = WorkflowQALinkStore.links(root: root)
        let scenarios = WorkflowQALinkStore.loadScenarios(root: root)
        if let impact = pr?.workflowImpact {
            pr?.workflowImpact = impact.applyingQALinks(links, scenarios: scenarios)
        }
        return (links, scenarios)
    }

    private static func collectCandidatePaths(
        scenarios: [ProcessScenario],
        changedPaths: Set<String>,
        modulesFiles: [String]
    ) -> [String] {
        var ordered: [String] = []
        var seen = Set<String>()

        func append(_ path: String) {
            guard isSafeRelativePath(path), seen.insert(path).inserted else { return }
            ordered.append(path)
        }

        // 1. All cited paths from saved Process Explorer workflows.
        let citedPaths = scenarios
            .flatMap { $0.graph.sources.map(\.path) }
            .sorted()
        for path in citedPaths {
            append(path)
        }

        // 2. All changed paths from the PR diff (`oldPath` + `newPath`).
        for path in changedPaths.sorted() {
            append(path)
        }

        // 3. Project code files for static indirect dependency tracing, capped at `maxIndexedFiles`.
        guard ordered.count < maxIndexedFiles else { return ordered }
        let priorityDirs = Set(ordered.map { ($0 as NSString).deletingLastPathComponent })
        var sameDirFiles: [String] = []
        var otherFiles: [String] = []
        for path in modulesFiles {
            guard isSafeRelativePath(path), !seen.contains(path), isIndexableCodeFile(path) else { continue }
            let dir = (path as NSString).deletingLastPathComponent
            if priorityDirs.contains(dir) {
                sameDirFiles.append(path)
            } else {
                otherFiles.append(path)
            }
        }
        sameDirFiles.sort()
        otherFiles.sort()
        for path in sameDirFiles + otherFiles {
            guard ordered.count < maxIndexedFiles else { break }
            append(path)
        }
        return ordered
    }

    private static let vendoredFolders = ["vendor", "node_modules"]
    private static let nonSourceSuffixes = [".md", ".markdown", ".mdx", ".min.js", ".min.mjs", ".min.cjs", "/editor.bundle.js"]

    private static func isIndexableCodeFile(_ path: String) -> Bool {
        let lower = path.lowercased()
        let vendored = vendoredFolders.contains { lower.contains("/\($0)/") || lower.hasPrefix("\($0)/") }
        if vendored || nonSourceSuffixes.contains(where: { lower.hasSuffix($0) }) || lower == "editor.bundle.js" {
            return false
        }
        return StaticCodeLanguage.detect(path: path) != .other
    }
}
