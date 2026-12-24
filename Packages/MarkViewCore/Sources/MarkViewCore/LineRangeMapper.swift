import Foundation

/// Deterministic Myers O(ND) line range mapper that either maps a cited origin range
/// reliably to a target revision or returns `nil` so unreliable matches are rejected (`DEC-001`).
public enum LineRangeMapper {
    /// Where a cited range was found in the target revision, and how surely.
    public struct MappedRange: Equatable, Sendable {
        public let range: ClosedRange<Int>
        public let exactBlockMove: Bool
        public let matchedFraction: Double

        /// A found range; `matchedFraction` is the share of the non-blank cited lines that matched.
        public init(range: ClosedRange<Int>, exactBlockMove: Bool, matchedFraction: Double) {
            self.range = range
            self.exactBlockMove = exactBlockMove
            self.matchedFraction = matchedFraction
        }
    }

    /// The 1-based lines of `range` in `originLines`, located in `targetLines`; nil when no match is reliable.
    public static func mapRange(
        _ range: ClosedRange<Int>,
        from originLines: [String],
        to targetLines: [String]
    ) -> MappedRange? {
        guard !originLines.isEmpty,
              !targetLines.isEmpty,
              range.lowerBound >= 1,
              range.lowerBound <= range.upperBound,
              range.upperBound <= originLines.count else {
            return nil
        }

        if originLines == targetLines {
            return MappedRange(range: range, exactBlockMove: true, matchedFraction: 1.0)
        }

        if let exactMap = MyersLineDiff.correspondence(from: originLines, to: targetLines) {
            let evidence = LineRangeEvidence(
                range: range, originLines: originLines, targetLines: targetLines,
                originToTarget: exactMap, comparison: .exact
            )
            if let mapped = evidence.reliableMapping() { return mapped }
        }

        // Conservative fallback for indentation-only or trailing-whitespace moves:
        // require 100% of non-blank cited lines to match cleanly when trimmed.
        let trimmedOrigin = originLines.map { $0.trimmingCharacters(in: .whitespaces) }
        let trimmedTarget = targetLines.map { $0.trimmingCharacters(in: .whitespaces) }
        guard let trimmedMap = MyersLineDiff.correspondence(from: trimmedOrigin, to: trimmedTarget) else {
            return nil
        }
        return LineRangeEvidence(
            range: range, originLines: originLines, targetLines: targetLines,
            originToTarget: trimmedMap, comparison: .ignoringIndentation
        ).reliableMapping()
    }
}
