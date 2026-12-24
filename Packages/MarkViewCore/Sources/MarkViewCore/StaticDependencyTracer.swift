import Foundation

// MARK: - Static Dependency Tracer (Public Entry Point)

/// Deterministic, traceable static dependency chain engine for indirect PR workflow impact (`DEC-003`).
public enum StaticDependencyTracer {

    // MARK: 1. Comment & String Stripping

    /// Replaces every non-newline byte of comments and string/char/template literals with ASCII spaces
    /// while preserving every `\n` 1-to-1 so line numbers match `RevisionFileContent.lines` exactly.
    public static func stripCommentsAndStrings(_ text: String, language: StaticCodeLanguage) -> [String] {
        StaticLexicalStripper.strip(text, language: language, stripStrings: true)
    }

    static func stripCommentsOnly(_ text: String, language: StaticCodeLanguage) -> [String] {
        StaticLexicalStripper.strip(text, language: language, stripStrings: false)
    }

    // MARK: 2. Call & Reference Extraction within a Line Range

    /// Extracts syntactic call and reference candidates strictly within `lineRange` (1-based inclusive).
    static func extractEdgeCandidates(
        strippedLines: [String],
        language: StaticCodeLanguage,
        lineRange: ClosedRange<Int>,
        filter: StaticCandidateFilter
    ) -> [StaticEdgeCandidate] {
        guard !strippedLines.isEmpty else { return [] }
        let low = max(1, lineRange.lowerBound)
        let high = min(strippedLines.count, lineRange.upperBound)
        guard low <= high else { return [] }

        var results: [StaticEdgeCandidate] = []
        for lineNumber in low...high {
            if filter.skippedLines.contains(lineNumber) { continue }
            results += StaticLineCandidates.candidates(
                in: strippedLines[lineNumber - 1], number: lineNumber, language: language, filter: filter)
        }
        return results
    }

    // MARK: 3. BFS Indirect Impact Tracer

    /// Traces deterministic static call/reference chains from each verified workflow step range
    /// to changed symbols in the PR diff. Emits an indirect hit ONLY when every link in the chain
    /// and the supporting diff location can be shown; file-level dependencies alone emit no hit.
    /// `maxDepth` is the longest chain followed from a step to a changed symbol.
    public static func traceIndirectHits(
        verifiedRanges: [VerifiedSourceRange],
        parsedDiff: [UnifiedDiffFile],
        revisions: PRRevisionFiles,
        directHits: [WorkflowImpactHit],
        maxDepth: Int = 6
    ) -> [WorkflowImpactHit] {
        guard !verifiedRanges.isEmpty, !parsedDiff.isEmpty else { return [] }

        let depth = max(1, maxDepth)

        let headIndex: StaticSymbolIndex? = revisions.head.isEmpty ? nil : StaticSymbolIndex(files: revisions.head)
        let baseIndex: StaticSymbolIndex? = revisions.base.isEmpty ? nil : StaticSymbolIndex(files: revisions.base)

        var head = headIndex.flatMap {
            StaticRevisionSearch(index: $0, otherIndex: baseIndex, parsedDiff: parsedDiff, side: .head)
        }
        var base = baseIndex.flatMap {
            StaticRevisionSearch(index: $0, otherIndex: headIndex, parsedDiff: parsedDiff, side: .base)
        }

        var hits = StaticIndirectHitCollector(directHits: directHits)

        // Trace head first (so equal-length chains prefer current head line numbers), then base (captures deletions/base-only hops).
        for verified in verifiedRanges where verified.verification != .unverified {
            if let path = verified.headPath, let range = verified.headRange {
                head?.trace(verified, from: path, range: range, maxDepth: depth, into: &hits)
            }
            if let path = verified.basePath, let range = verified.baseRange {
                base?.trace(verified, from: path, range: range, maxDepth: depth, into: &hits)
            }
        }

        return hits.sortedHits
    }
}
