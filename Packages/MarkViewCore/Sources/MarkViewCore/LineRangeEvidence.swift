import Foundation

/// Judges whether a line correspondence is strong enough to move a cited range to the target revision.
struct LineRangeEvidence {
    /// How the lines of the correspondence were compared. Only `exact` allows partial and context-bracketed matches.
    enum Comparison {
        case exact
        case ignoringIndentation
    }

    /// A 1-based origin line and the target line it corresponds to.
    private typealias LinePair = (origin: Int, target: Int)

    let range: ClosedRange<Int>
    let originLines: [String]
    let targetLines: [String]
    let originToTarget: [Int: Int]
    let comparison: Comparison

    func reliableMapping() -> LineRangeMapper.MappedRange? {
        let citedIndices = Array(range)
        let nonBlankFiltered = citedIndices.filter { !isBlankLine(originLines[$0 - 1]) }
        let nonBlankIndices = nonBlankFiltered.isEmpty ? citedIndices : nonBlankFiltered
        let matched: [LinePair] = nonBlankIndices.compactMap { origin in
            originToTarget[origin].map { (origin: origin, target: $0) }
        }
        let totalCount = nonBlankIndices.count

        // Case A: 100% of non-blank cited lines match cleanly.
        if matched.count == totalCount, let first = matched.first, let last = matched.last {
            return completeMatch(first: first, last: last, citedCount: totalCount)
        }

        guard comparison == .exact else { return nil }

        // Case B: Partial match with strong anchor preservation.
        if totalCount >= 2, matched.count >= 2, matched.count * 2 >= totalCount,
           let first = matched.first, let last = matched.last {
            return partialMatch(first: first, last: last, fraction: Double(matched.count) / Double(totalCount))
        }

        // Case C: Single-line citation modified in place, bracketed by intact context.
        if totalCount == 1, matched.isEmpty {
            return bracketedReplacement()
        }

        return nil
    }

    private func completeMatch(first: LinePair, last: LinePair, citedCount: Int) -> LineRangeMapper.MappedRange? {
        guard last.target - first.target + 1 <= (range.count * 3 + 10) else { return nil }
        if citedCount == 1, isUncorroboratedTrivialLine(first) { return nil }
        let isContiguous = comparison == .exact
            && (last.target - first.target) == (last.origin - first.origin)
        return LineRangeMapper.MappedRange(
            range: first.target...last.target,
            exactBlockMove: isContiguous,
            matchedFraction: 1.0
        )
    }

    /// Guards single-line trivial-token matches (e.g. a stray "}") against spurious matches
    /// after a total rewrite where neither uniqueness nor surrounding context holds.
    private func isUncorroboratedTrivialLine(_ pair: LinePair) -> Bool {
        let lineText = originLines[pair.origin - 1]
        let minUncontestedLength = comparison == .exact ? 4 : 12
        guard lineText.trimmingCharacters(in: .whitespaces).count < minUncontestedLength else { return false }
        let isUnique = countOccurrences(of: lineText, in: originLines) == 1
            && countOccurrences(of: lineText, in: targetLines) == 1
        return !isUnique && !hasMatchingNeighbor(of: pair, radius: 5)
    }

    private func partialMatch(first: LinePair, last: LinePair, fraction: Double) -> LineRangeMapper.MappedRange? {
        let maxSpan = max(range.count * 3, range.count + 20)
        guard (last.target - first.target + 1) <= maxSpan else { return nil }

        var start = expandedStart(first: first) ?? first.target
        var end = expandedEnd(last: last) ?? last.target
        if (end - start + 1) > maxSpan {
            start = first.target
            end = last.target
        }
        return LineRangeMapper.MappedRange(range: start...end, exactBlockMove: false, matchedFraction: fraction)
    }

    /// Conservatively expands the start when leading cited lines were edited between `first` and
    /// an intact bracketing anchor within 2 lines before the range.
    private func expandedStart(first: LinePair) -> Int? {
        guard first.origin > range.lowerBound,
              let anchor = anchor(before: range.lowerBound, maxDistance: 2) else {
            return nil
        }
        let candidate = anchor.target + 1
        let gap = first.target - candidate
        let originSpan = first.origin - anchor.origin
        return candidate <= first.target && gap >= 0 && gap <= originSpan + 2 ? candidate : nil
    }

    /// Conservatively expands the end when trailing cited lines were edited between `last` and
    /// an intact bracketing anchor within 2 lines after the range.
    private func expandedEnd(last: LinePair) -> Int? {
        guard last.origin < range.upperBound,
              let anchor = anchor(after: range.upperBound, maxDistance: 2) else {
            return nil
        }
        let candidate = anchor.target - 1
        let gap = candidate - last.target
        let originSpan = anchor.origin - last.origin
        return candidate >= last.target && gap >= 0 && gap <= originSpan + 2 ? candidate : nil
    }

    private func bracketedReplacement() -> LineRangeMapper.MappedRange? {
        guard let before = anchor(before: range.lowerBound, maxDistance: 3),
              let after = anchor(after: range.upperBound, maxDistance: 3) else {
            return nil
        }
        let start = before.target + 1
        let end = after.target - 1
        guard start <= end, start >= 1, end <= targetLines.count, (end - start + 1) <= 8 else {
            return nil
        }
        return LineRangeMapper.MappedRange(range: start...end, exactBlockMove: false, matchedFraction: 0.0)
    }

    private func isBlankLine(_ line: String) -> Bool {
        line.trimmingCharacters(in: .whitespaces).isEmpty
    }

    private func countOccurrences(of line: String, in lines: [String]) -> Int {
        var count = 0
        for candidate in lines where candidate == line {
            count += 1
            if count > 1 { return count }
        }
        return count
    }

    /// The pair of origin line `line` when it can serve as context: not blank and matched.
    private func contextPair(at line: Int) -> LinePair? {
        guard !isBlankLine(originLines[line - 1]), let target = originToTarget[line] else { return nil }
        return (line, target)
    }

    private func hasMatchingNeighbor(of pair: LinePair, radius: Int) -> Bool {
        let lower = max(1, pair.origin - radius)
        let upper = min(originLines.count, pair.origin + radius)
        return (lower...upper).contains { line in
            guard line != pair.origin, let neighbor = contextPair(at: line) else { return false }
            let expectedDelta = line - pair.origin
            let actualDelta = neighbor.target - pair.target
            return abs(actualDelta - expectedDelta) <= 5
        }
    }

    private func anchor(before line: Int, maxDistance: Int) -> LinePair? {
        guard line > 1 else { return nil }
        let lower = max(1, line - maxDistance)
        return stride(from: line - 1, through: lower, by: -1).lazy.compactMap { contextPair(at: $0) }.first
    }

    private func anchor(after line: Int, maxDistance: Int) -> LinePair? {
        guard line < originLines.count else { return nil }
        let upper = min(originLines.count, line + maxDistance)
        return stride(from: line + 1, through: upper, by: 1).lazy.compactMap { contextPair(at: $0) }.first
    }
}
