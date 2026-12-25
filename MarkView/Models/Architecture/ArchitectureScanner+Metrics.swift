import Foundation
import os
#if canImport(MarkViewCore)
import MarkViewCore
#endif

// MARK: - Metrics

extension ArchitectureScanner {
    static func isTestPath(_ path: String) -> Bool { CodePathTags.isTestPath(path) }

    /// The name a test file is about: `FooTests.swift`, `test_foo.py`, `foo.spec.ts` → "foo".
    private static func testedStem(_ path: String) -> String {
        var stem = ((path as NSString).lastPathComponent as NSString).deletingPathExtension
        for suffix in [".test", ".spec", "_test", "Tests", "Test", "Spec"] where stem.hasSuffix(suffix) {
            stem = String(stem.dropLast(suffix.count))
        }
        if stem.lowercased().hasPrefix("test_") { stem = String(stem.dropFirst(5)) }
        return stem.lowercased()
    }

    func computeMetrics(sources: [Source], contents: [String: String],
                        modules: ArchView, git: GitHistory, lineCoverage: [String: Double],
                        measurements: [String: AuditFileMeasurement] = [:]) -> [String: FileMetrics] {
        let tests = Set(sources.map(\.path).filter(Self.isTestPath))
        let testedBy = Self.testers(sources: sources, tests: tests, edges: modules.edges)
        let complexity = measureComplexity(sources: sources, contents: contents, measurements: measurements)

        var metrics: [String: FileMetrics] = [:]
        for (index, (path, _)) in sources.enumerated() {
            let text = contents[path] ?? ""
            let perFunction = complexity[index]
            let testers = testedBy[path] ?? []
            let coverage = lineCoverage[path]
            metrics["m:" + path] = FileMetrics(
                loc: text.isEmpty ? 0 : text.editorLines.count,
                complexity: perFunction.decisions,
                commits: git.commits[path] ?? 0,
                bugfixes: git.bugfixes[path] ?? 0,
                isTest: tests.contains(path),
                tested: !testers.isEmpty || (coverage ?? 0) > 0,
                testFiles: testers.sorted(),
                lineCoverage: coverage,
                lastChanged: git.times[path] ?? modificationTime(path),
                functions: perFunction.count,
                maxFunctionComplexity: perFunction.max,
                maxFunctionName: perFunction.maxName,
                complexFunctions: perFunction.over10)
        }
        return metrics
    }

    /// The history facts of a document; code-only measures stay empty.
    func documentMetrics(_ doc: String, contents: [String: String], git: GitHistory) -> FileMetrics {
        FileMetrics(loc: contents[doc].map { $0.editorLines.count } ?? 0, complexity: 0, commits: git.commits[doc] ?? 0,
                    bugfixes: 0, isTest: false, tested: false, testFiles: [], lineCoverage: nil,
                    lastChanged: git.times[doc] ?? modificationTime(doc))
    }

    /// Which test files test each source file.
    private static func testers(sources: [Source], tests: Set<String>, edges: [ArchEdge]) -> [String: Set<String>] {
        var testedBy: [String: Set<String>] = [:]
        // A test file that imports or references a file tests it…
        for edge in edges where edge.source.hasPrefix("m:") && edge.target.hasPrefix("m:") {
            let from = String(edge.source.dropFirst(2)), to = String(edge.target.dropFirst(2))
            if tests.contains(from), !tests.contains(to) { testedBy[to, default: []].insert(from) }
        }
        // …and so does one named after it.
        var byStem: [String: [String]] = [:]
        for (path, _) in sources where !tests.contains(path) {
            byStem[(((path as NSString).lastPathComponent as NSString).deletingPathExtension).lowercased(), default: []].append(path)
        }
        for test in tests {
            for candidate in byStem[testedStem(test)] ?? [] { testedBy[candidate, default: []].insert(test) }
        }
        return testedBy
    }

    /// One result per source, in order.
    private func measureComplexity(sources: [Source], contents: [String: String],
                                   measurements: [String: AuditFileMeasurement]) -> [Complexity] {
        // The regex work dominates the scan; files are independent, so use every core.
        let results = OSAllocatedUnfairLock(initialState: [Complexity](repeating: (0, 0, nil, 0, 0), count: sources.count))
        let finished = ProgressCounter()
        DispatchQueue.concurrentPerform(iterations: sources.count) { i in
            let (path, language) = sources[i]
            let value: Complexity
            if let measured = measurements[path], measured.file.hasFunctionReader {
                let functions = measured.functions
                let hardest = functions.max { $0.complexity < $1.complexity }
                value = (functions.count, hardest?.complexity ?? 0, hardest?.name,
                         functions.filter { $0.complexity > 10 }.count, max(0, measured.file.complexity - functions.count))
            } else {
                value = Self.functionComplexity(contents[path] ?? "", language: language)
            }
            results.withLock { $0[i] = value }
            let done = finished.increment()
            if done % 50 == 0 { onProgress?("Measuring complexity", done, sources.count) }
        }
        return results.withLock { $0 }
    }

    // MARK: - Line coverage

    /// Line coverage per source file from an lcov or Cobertura report, if the
    /// project has one in a usual place (reports are normally git-ignored).
    func lineCoverageReport(sourcePaths: Set<String>) -> (coverage: [String: Double], name: String?) {
        let candidates = ["coverage/lcov.info", "lcov.info", "coverage/lcov/lcov.info", "build/coverage/lcov.info",
                          "coverage.xml", "coverage/cobertura-coverage.xml", "cobertura.xml", "coverage/coverage.xml"]
        for candidate in candidates {
            let text = read(candidate)
            guard !text.isEmpty else { continue }
            let entries = candidate.hasSuffix(".info") ? Self.lcovEntries(text) : Self.coberturaEntries(text)
            var result: [String: Double] = [:]
            for entry in entries {
                if let file = sourcePath(reported: entry.path, in: sourcePaths) { result[file] = entry.rate }
            }
            if !result.isEmpty { return (result, candidate) }
        }
        return ([:], nil)
    }

    /// The source file a report's path stands for: reports may use absolute or partial paths.
    private func sourcePath(reported: String, in sourcePaths: Set<String>) -> String? {
        let clean = reported.hasPrefix(root.path + "/") ? String(reported.dropFirst(root.path.count + 1)) : reported
        if sourcePaths.contains(clean) { return clean }
        return sourcePaths.first { clean.hasSuffix("/" + $0) || $0.hasSuffix("/" + clean) }
    }

    private static func lcovEntries(_ text: String) -> [(path: String, rate: Double)] {
        var entries: [(path: String, rate: Double)] = []
        var file: String?, found = 0, hit = 0
        for line in text.split(separator: "\n") {
            if line.hasPrefix("SF:") { file = String(line.dropFirst(3)); found = 0; hit = 0 }
            else if line.hasPrefix("LF:") { found = Int(line.dropFirst(3)) ?? 0 }
            else if line.hasPrefix("LH:") { hit = Int(line.dropFirst(3)) ?? 0 }
            else if line == "end_of_record", let f = file, found > 0 { entries.append((f, Double(hit) / Double(found))) }
        }
        return entries
    }

    private static func coberturaEntries(_ text: String) -> [(path: String, rate: Double)] {
        let cls = pattern(#"<class[^>]*filename="([^"]+)"[^>]*line-rate="([0-9.]+)""#)
        return cls.matches(in: text, range: NSRange(text.startIndex..., in: text)).compactMap { m in
            guard let fr = Range(m.range(at: 1), in: text), let rr = Range(m.range(at: 2), in: text),
                  let rate = Double(text[rr]) else { return nil }
            return (String(text[fr]), rate)
        }
    }
}

/// Thread-safe count of finished items for progress reports from concurrent work.
private final class ProgressCounter: Sendable {
    private let value = OSAllocatedUnfairLock(initialState: 0)
    func increment() -> Int { value.withLock { $0 += 1; return $0 } }
}
