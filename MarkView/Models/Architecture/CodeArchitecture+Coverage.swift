import Foundation
#if canImport(MarkViewCore)
import MarkViewCore
#endif

extension CodeArchitecture {
    /// What was and was not understood, per language. Pure: callers run it off the
    /// main thread after a scan (no model: every language is at most partial) and
    /// after a code analysis. Levels per file:
    /// - not analyzed: skipped by the scanner, or not owned by any model component;
    /// - full: a model owns the file and its language has both a dependency
    ///   extractor and an outline pattern;
    /// - partial: otherwise (no model yet, or a scanner capability is missing).
    /// A language's level is the best level any of its files reached; the counts
    /// state how many files reached each level. `sourceFileCount` is the scanner's count
    /// behind the size cap of the automatic analysis (DEC-003), reported as a reason when
    /// it is exceeded; nil for a folder X-Ray, which is never analyzed automatically.
    static func coverage(modules: ArchView, model: CodeArchitectureModel?, skipped: [CodeCoverage.Skipped],
                         capabilities: CodeCoverage.Capabilities, sourceFileCount: Int? = nil,
                         indexedPaths: Set<String>? = nil) -> CodeCoverage {
        let files = modules.nodes.compactMap { node -> (path: String, language: String)? in
            guard node.kind == "file", node.language != "markdown", let language = node.language, let path = node.path else { return nil }
            return (path, language)
        }
        let assignments = model.map { fileAssignments($0, paths: files.map(\.path)) }
        var counts: [String: LanguageCount] = [:]
        var scanned: [String: Int] = [:]
        var unassigned = 0
        for file in files {
            scanned[file.language, default: 0] += 1
            let hasModelOwner = assignments?[file.path] != nil
            let hasIndexOwner = indexedPaths?.contains(file.path) == true
            if !hasModelOwner && !hasIndexOwner && (assignments != nil || indexedPaths != nil) { unassigned += 1 }
            if assignments != nil && !hasModelOwner && !hasIndexOwner {
                counts[file.language, default: LanguageCount()].notAnalyzed += 1
            } else if hasModelOwner && capabilities.covers(file.language) {
                counts[file.language, default: LanguageCount()].full += 1
            } else {
                counts[file.language, default: LanguageCount()].partial += 1
            }
        }
        for skip in skipped { counts[skip.language, default: LanguageCount()].notAnalyzed += skip.files }

        var reasons: [String] = []
        if model == nil, !files.isEmpty {
            reasons.append("No code model yet: components and their relationships come from the local scan only")
        }
        if unassigned > 0 {
            let reason = indexedPaths == nil ? " not owned by any component of the code model" : " without an evidenced component"
            reasons.append(plural(unassigned, "scanned file") + reason)
        }
        reasons += capabilityReasons(scanned: scanned, capabilities: capabilities)
        reasons += skipReasons(skipped)
        if let sourceFileCount, AutoAnalysisScheduler.exceedsSizeCap(sourceFileCount) {
            reasons.append(AutoAnalysisScheduler.sizeCapReason(sourceFileCount))
        }
        reasons += model?.scenarioNotes ?? []
        reasons += model?.traceNotes ?? []
        return CodeCoverage(version: CodeCoverage.currentVersion, languages: languages(counts), unassignedFiles: unassigned,
                            skipped: skipped, reasons: reasons, hasModel: model != nil, computedAt: Date())
    }

    /// How many files of one language reached each level.
    private struct LanguageCount {
        var full = 0
        var partial = 0
        var notAnalyzed = 0

        var level: CodeCoverage.Level { full > 0 ? .full : partial > 0 ? .partial : .notAnalyzed }
    }

    private static func languages(_ counts: [String: LanguageCount]) -> [CodeCoverage.Language] {
        counts.sorted { $0.key < $1.key }.map { language, count in
            CodeCoverage.Language(language: language, level: count.level, full: count.full, partial: count.partial,
                                  notAnalyzed: count.notAnalyzed)
        }
    }

    private static func plural(_ n: Int, _ noun: String) -> String { "\(n) \(noun)" + (n == 1 ? "" : "s") }

    /// The scanner capabilities the scanned languages lack.
    private static func capabilityReasons(scanned: [String: Int], capabilities: CodeCoverage.Capabilities) -> [String] {
        var reasons: [String] = []
        for (language, count) in scanned.sorted(by: { $0.key < $1.key }) {
            if !capabilities.dependencyLanguages.contains(language) {
                reasons.append("\(language): no import or type-reference extraction (" + plural(count, "file") + ")")
            }
            if !capabilities.outlineLanguages.contains(language) {
                reasons.append("\(language): no declaration outline (" + plural(count, "file") + ")")
            }
        }
        return reasons
    }

    /// Why the scanner left files out, one line per language and reason.
    private static func skipReasons(_ skipped: [CodeCoverage.Skipped]) -> [String] {
        let grouped = Dictionary(grouping: skipped) { $0.language + "|" + $0.reason.rawValue }
        return grouped.sorted { $0.key < $1.key }.compactMap { _, group -> String? in
            let total = group.reduce(0) { $0 + $1.files }
            guard total > 0, let first = group.first else { return nil }
            let what = plural(total, first.language + " file")
            switch first.reason {
            case .configFormat: return what + ": configuration, build or plain-text formats without a dependency graph"
            case .generatedBundle: return what + ": minified or bundled third-party code"
            case .tooLarge: return what + ": larger than the \(ArchitectureScanner.maxParseBytes / 1024) KB parse limit"
            }
        }
    }
}

private extension CodeCoverage.Capabilities {
    /// Both a dependency extractor and an outline pattern exist for `language`.
    func covers(_ language: String) -> Bool {
        dependencyLanguages.contains(language) && outlineLanguages.contains(language)
    }
}
