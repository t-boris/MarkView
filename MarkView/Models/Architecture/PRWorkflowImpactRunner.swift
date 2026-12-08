import Foundation
import MarkViewCore

/// Off-main runner that gathers git/working-copy revision contents and saved origin revisions,
/// then delegates deterministic workflow impact calculation to `PRWorkflowImpactAnalyzer`.
enum PRWorkflowImpactRunner {
    static let maxIndexedFiles = 600
    static let maxFileBytes = ArchitectureScanner.maxParseBytes
    static let maxOriginCommitsPerFile = 40

    private static let batchChunkSize = 30
    private static let batchMaxOutputBytes = 16 * 1024 * 1024

    private struct GitObjectSpec {
        let key: String
        let path: String
        let commit: String

        var spec: String { "\(commit):\(path)" }
    }

    static func run(
        diffText: String,
        scenarios: [ProcessScenario],
        baseCommit: String?,
        headCommit: String?,
        modulesFiles: [String],
        currentSignatures: [String: String],
        root: URL,
        projectRoot: URL
    ) -> PRWorkflowImpactReport {
        let qaLinks = WorkflowQALinkStore.links(root: projectRoot)
        let qaScenarios = WorkflowQALinkStore.loadScenarios(root: projectRoot)
        if scenarios.isEmpty {
            return PRWorkflowImpactReport(coverageComplete: true, evaluatedWorkflowCount: 0)
        }

        let parsedDiff = UnifiedDiffParser.parse(diffText)
        let revisionsAvailable = baseCommit.map(isSafeGitRev) ?? false
        guard revisionsAvailable, let baseCommit else {
            return PRWorkflowImpactAnalyzer.analyze(PRWorkflowImpactAnalyzer.Input(
                diffText: diffText,
                scenarios: scenarios,
                baseFiles: [:],
                headFiles: [:],
                originFilesByPathAndHash: [:],
                currentSignatures: currentSignatures,
                revisionsAvailable: false,
                qaLinks: qaLinks,
                qaScenarios: qaScenarios
            ))
        }

        let allOldPaths = Set(parsedDiff.compactMap(\.oldPath).filter(isSafeRelativePath))
        let allNewPaths = Set(parsedDiff.compactMap(\.newPath).filter(isSafeRelativePath))
        let changedPaths = allOldPaths.union(allNewPaths)
        let removedFromHead = allOldPaths.subtracting(allNewPaths)

        let candidatePaths = collectCandidatePaths(
            scenarios: scenarios,
            changedPaths: changedPaths,
            modulesFiles: modulesFiles
        )

        var baseFiles: [String: RevisionFileContent] = [:]
        var headFiles: [String: RevisionFileContent] = [:]

        if let headCommit {
            guard isSafeGitRev(headCommit) else {
                return PRWorkflowImpactAnalyzer.analyze(PRWorkflowImpactAnalyzer.Input(
                    diffText: diffText,
                    scenarios: scenarios,
                    baseFiles: [:],
                    headFiles: [:],
                    originFilesByPathAndHash: [:],
                    currentSignatures: currentSignatures,
                    revisionsAvailable: false,
                    qaLinks: qaLinks,
                    qaScenarios: qaScenarios
                ))
            }
            baseFiles = readGitFiles(paths: candidatePaths, commit: baseCommit, root: root)
            headFiles = readGitFiles(paths: candidatePaths, commit: headCommit, root: root)
        } else {
            // Working copy IS head (`local`, `cmp:`, `at:`): read unchanged files once from disk.
            var basePathsToRead: [String] = []
            for path in candidatePaths {
                if Task.isCancelled { break }
                if !changedPaths.contains(path) {
                    if let file = readDiskFile(path: path, root: root) {
                        baseFiles[path] = file
                        headFiles[path] = file
                    }
                } else {
                    basePathsToRead.append(path)
                    if !removedFromHead.contains(path), let file = readDiskFile(path: path, root: root) {
                        headFiles[path] = file
                    }
                }
            }
            if !basePathsToRead.isEmpty, !Task.isCancelled {
                let readBase = readGitFiles(paths: basePathsToRead, commit: baseCommit, root: root)
                for (path, content) in readBase {
                    baseFiles[path] = content
                }
            }
        }

        let originFilesByPathAndHash = discoverOriginFiles(
            scenarios: scenarios,
            baseFiles: baseFiles,
            headFiles: headFiles,
            root: root
        )

        return PRWorkflowImpactAnalyzer.analyze(PRWorkflowImpactAnalyzer.Input(
            diffText: diffText,
            scenarios: scenarios,
            baseFiles: baseFiles,
            headFiles: headFiles,
            originFilesByPathAndHash: originFilesByPathAndHash,
            currentSignatures: currentSignatures,
            revisionsAvailable: true,
            qaLinks: qaLinks,
            qaScenarios: qaScenarios
        ))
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
            maxOutputBytes: maxFileBytes,
            stderrRouting: .discard,
            terminateOnOverflow: true
        ))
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

    // MARK: - Private Helpers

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

    private static func isIndexableCodeFile(_ path: String) -> Bool {
        let lower = path.lowercased()
        if lower.hasSuffix(".md") || lower.hasSuffix(".markdown") || lower.hasSuffix(".mdx") {
            return false
        }
        if lower.contains("/vendor/") || lower.hasPrefix("vendor/")
            || lower.contains("/node_modules/") || lower.hasPrefix("node_modules/")
            || lower.hasSuffix(".min.js") || lower.hasSuffix(".min.mjs") || lower.hasSuffix(".min.cjs")
            || lower.hasSuffix("/editor.bundle.js") || lower == "editor.bundle.js" {
            return false
        }
        return StaticCodeLanguage.detect(path: path) != .other
    }

    private static func isSafeRelativePath(_ path: String) -> Bool {
        guard !path.isEmpty, path.count <= 1000, !path.hasPrefix("/"),
              !path.contains("\\"), !path.contains("\0"), !path.contains("\n"), !path.contains("\r") else {
            return false
        }
        let parts = path.split(separator: "/", omittingEmptySubsequences: false)
        return !parts.contains(where: { $0.isEmpty || $0 == "." || $0 == ".." })
    }

    private static func isSafeGitRev(_ rev: String) -> Bool {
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
            if let parsed = readGitChunk(chunk, root: root) {
                for (key, content) in parsed {
                    results[key] = content
                }
            } else {
                for item in chunk {
                    if Task.isCancelled { break }
                    if let content = readGitFile(path: item.path, commit: item.commit, root: root) {
                        results[item.key] = content
                    }
                }
            }
        }
        return results
    }

    private static func readGitChunk(_ chunk: [GitObjectSpec], root: URL) -> [String: RevisionFileContent]? {
        let stdinText = chunk.map { "\($0.spec)\n" }.joined()
        let result = Subprocess.runBlocking(SubprocessSpec(
            executable: "/usr/bin/env",
            arguments: ["git", "-C", root.path, "cat-file", "--batch"],
            stdin: Data(stdinText.utf8),
            timeout: 15,
            maxOutputBytes: batchMaxOutputBytes,
            stderrRouting: .discard
        ))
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
        let nonObjectStatuses: Set<Substring> = ["missing", "ambiguous", "dangling", "notdir", "symlink", "loop"]

        for item in chunk {
            guard cursor < bytes.count,
                  let nlIndex = bytes[cursor...].firstIndex(of: lf) else {
                return nil
            }
            let headerLine = String(decoding: bytes[cursor..<nlIndex], as: UTF8.self)
            cursor = nlIndex + 1

            let specPrefix = item.spec + " "
            if headerLine.hasPrefix(specPrefix) {
                let status = headerLine.dropFirst(specPrefix.count)
                if nonObjectStatuses.contains(status) {
                    continue
                }
            }

            let parts = headerLine.split(separator: " ", omittingEmptySubsequences: false)
            guard parts.count == 3,
                  parts[0].count >= 40,
                  parts[0].allSatisfy(\.isHexDigit),
                  let size = Int(parts[2]),
                  size >= 0 else {
                return nil
            }
            let kind = parts[1]
            guard kind == "blob" || kind == "tree" || kind == "commit" || kind == "tag" else {
                return nil
            }
            guard cursor + size < bytes.count, bytes[cursor + size] == lf else {
                return nil
            }
            if kind == "blob", size <= maxFileBytes {
                let payload = bytes[cursor..<(cursor + size)]
                if !payload.contains(0), let content = RevisionFileContent(path: item.path, data: Data(payload)) {
                    results[item.key] = content
                }
            }
            cursor += size + 1
        }

        guard cursor == bytes.count else { return nil }
        return results
    }

    private static func discoverOriginFiles(
        scenarios: [ProcessScenario],
        baseFiles: [String: RevisionFileContent],
        headFiles: [String: RevisionFileContent],
        root: URL
    ) -> [String: [String: RevisionFileContent]] {
        var neededByPath: [String: Set<String>] = [:]
        for scenario in scenarios {
            for (path, savedHash) in scenario.sourceHashes {
                guard isSafeRelativePath(path), !savedHash.isEmpty else { continue }
                if baseFiles[path]?.sha256 == savedHash || headFiles[path]?.sha256 == savedHash {
                    continue
                }
                neededByPath[path, default: []].insert(savedHash)
            }
        }
        guard !neededByPath.isEmpty else { return [:] }

        var originFiles: [String: [String: RevisionFileContent]] = [:]
        for path in neededByPath.keys.sorted() {
            if Task.isCancelled { break }
            var remaining = neededByPath[path] ?? []
            if remaining.isEmpty { continue }

            // Check the local working copy first before scanning git history.
            if let disk = readDiskFile(path: path, root: root), remaining.contains(disk.sha256) {
                originFiles[path, default: [:]][disk.sha256] = disk
                remaining.remove(disk.sha256)
            }
            if remaining.isEmpty { continue }

            let commits = recentCommits(for: path, root: root)
            guard !commits.isEmpty else { continue }

            var idx = 0
            while idx < commits.count, !remaining.isEmpty {
                if Task.isCancelled { break }
                let end = min(idx + batchChunkSize, commits.count)
                let chunkCommits = Array(commits[idx..<end])
                idx = end
                let specs = chunkCommits.map { GitObjectSpec(key: $0, path: path, commit: $0) }
                let blobs = readGitSpecs(specs, root: root)
                for commit in chunkCommits {
                    guard let content = blobs[commit], remaining.contains(content.sha256) else { continue }
                    originFiles[path, default: [:]][content.sha256] = content
                    remaining.remove(content.sha256)
                    if remaining.isEmpty { break }
                }
            }
        }
        return originFiles
    }

    private static func recentCommits(for path: String, root: URL) -> [String] {
        guard isSafeRelativePath(path) else { return [] }
        let result = Subprocess.runBlocking(SubprocessSpec(
            executable: "/usr/bin/env",
            arguments: ["git", "-C", root.path, "log", "-n", "\(maxOriginCommitsPerFile)", "--format=%H", "--", path],
            timeout: 10,
            maxOutputBytes: 64 * 1024,
            stderrRouting: .discard
        ))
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
