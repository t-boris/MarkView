import Foundation
import MarkViewCore

/// The analysis behind the Development view's drill-down: the size, complexity and functions of a differing file
/// before and now, and the Organism's diff of the session. Pure work on texts already in memory: call it off the main
/// thread.
enum DevelopmentMeasures {
    /// The Organism's diff with the analysed baseline it was made from, kept for the next diff of the session.
    struct OrganismResult: Sendable {
        let diff: OrganismRevisionDiff
        let baseline: DevelopmentOrganismDiff.Side
    }

    /// The analysis of each change that can be analysed now, by path. A file whose text is half-written has no
    /// entry: the view keeps its last successful analysis.
    static func analyses(of changes: [ProjectChange]) -> [String: DevelopmentFileAnalysis] {
        var result: [String: DevelopmentFileAnalysis] = [:]
        for change in changes {
            if Task.isCancelled { break }
            if let analysis = analysis(of: change) { result[change.path] = analysis }
        }
        return result
    }

    static func analysis(of change: ProjectChange) -> DevelopmentFileAnalysis? {
        let language = FileType.codeLanguage(for: URL(fileURLWithPath: change.path)) ?? ""
        if let current = change.current, !isAnalysable(current, language: language) { return nil }
        return DevelopmentFileAnalysis(
            fingerprint: change.fingerprint,
            before: change.before.map { measure($0, language: language) },
            after: change.current.map { measure($0, language: language) })
    }

    /// A text in a brace language whose braces do not match is being written: its functions cannot be told yet.
    static func isAnalysable(_ text: String, language: String) -> Bool {
        guard ArchitectureScanner.measuredFunctions("", language: language) != nil,
              !ArchitectureScanner.isIndentBased(language) else { return true }
        return DevelopmentDetails.hasBalancedBraces(text)
    }

    /// The size of a text and, where its language is analysed, its cyclomatic complexity (one more than its decision
    /// points) and its functions.
    static func measure(_ text: String, language: String) -> DevelopmentFileMeasure {
        let loc = lineCount(text)
        guard let measured = ArchitectureScanner.measuredFunctions(text, language: language) else {
            return DevelopmentFileMeasure(language: language, loc: loc, complexity: nil, functions: nil)
        }
        let source = text as NSString
        let functions = measured.functions.map { function -> DevelopmentFunctionMeasure in
            let length = min(source.length, function.range.upperBound) - function.range.lowerBound
            let body = source.substring(with: NSRange(location: function.range.lowerBound, length: max(0, length)))
            return DevelopmentFunctionMeasure(name: function.name, loc: lineCount(body), complexity: function.complexity, body: body)
        }
        return DevelopmentFileMeasure(language: language, loc: loc, complexity: measured.decisions + 1, functions: functions)
    }

    private static func lineCount(_ text: String) -> Int {
        guard !text.isEmpty else { return 0 }
        var lines = 0
        for byte in text.utf8 where byte == UInt8(ascii: "\n") { lines += 1 }
        return text.utf8.last == UInt8(ascii: "\n") ? lines : lines + 1
    }

    /// The Organism's diff from the baseline texts to the texts now. The baseline is analysed once per session and
    /// passed back in as `baseline` afterwards.
    static func organismDiff(texts: (baseline: [String: String], current: [String: String]),
                             baseline: DevelopmentOrganismDiff.Side?, includeTestsAndDocs: Bool) -> OrganismResult {
        let base = baseline ?? DevelopmentOrganismDiff.side(
            files: texts.baseline, label: "Session baseline", includeTestsAndDocs: includeTestsAndDocs)
        let current = DevelopmentOrganismDiff.side(files: texts.current, label: "Working tree", includeTestsAndDocs: includeTestsAndDocs)
        return OrganismResult(
            diff: DevelopmentOrganismDiff.diff(baseline: base, current: current, includeTestsAndDocs: includeTestsAndDocs),
            baseline: base)
    }
}
