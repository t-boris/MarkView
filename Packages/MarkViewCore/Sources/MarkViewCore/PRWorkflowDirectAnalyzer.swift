import Foundation

// MARK: - Unified Diff Parser

/// Deterministic two-sided unified diff parser extracting exact base/head line numbers
/// and contiguous change blocks per hunk.
public enum UnifiedDiffParser {
    private struct MutableFile {
        var oldPath: String?
        var newPath: String?
        var isDeleted = false
        var isAdded = false
        var isRenamed = false
        var sawMinusHeader = false
        var sawPlusHeader = false
        var hunks: [UnifiedDiffHunk] = []

        var hasContent: Bool {
            oldPath != nil || newPath != nil || !hunks.isEmpty || isAdded || isDeleted || isRenamed
        }

        func build() -> UnifiedDiffFile {
            let finalOldPath = isAdded ? nil : oldPath
            let finalNewPath = isDeleted ? nil : newPath
            let finalRenamed = isRenamed || (
                !isAdded && !isDeleted &&
                finalOldPath != nil && finalNewPath != nil &&
                finalOldPath != finalNewPath
            )
            return UnifiedDiffFile(
                oldPath: finalOldPath,
                newPath: finalNewPath,
                isDeleted: isDeleted,
                isAdded: isAdded,
                isRenamed: finalRenamed,
                hunks: hunks
            )
        }
    }

    private struct MutableHunk {
        let oldStart: Int
        let oldCount: Int
        let newStart: Int
        let newCount: Int
        let header: String
        var oldRemaining: Int
        var newRemaining: Int
        var currentOld: Int
        var currentNew: Int
        var lines: [UnifiedDiffLine] = []
        var changeBlocks: [UnifiedDiffChangeBlock] = []

        var activeBlock: MutableBlock?

        struct MutableBlock {
            let prevOldLine: Int
            let prevNewLine: Int
            var minDeletedOld: Int?
            var maxDeletedOld: Int?
            var minAddedNew: Int?
            var maxAddedNew: Int?
        }

        init(oldStart: Int, oldCount: Int, newStart: Int, newCount: Int, header: String) {
            self.oldStart = oldStart
            self.oldCount = oldCount
            self.newStart = newStart
            self.newCount = newCount
            self.header = header
            self.oldRemaining = oldCount
            self.newRemaining = newCount
            // When a side has count 0 (e.g. @@ -0,0 +1,5 @@ or -U0 pure insertion @@ -14,0 +15,2 @@),
            // git reports the preceding line number as start, so the next line on that side is start + 1.
            self.currentOld = oldCount == 0 ? (oldStart + 1) : oldStart
            self.currentNew = newCount == 0 ? (newStart + 1) : newStart
        }

        mutating func closeActiveBlock() {
            guard let block = activeBlock else { return }
            let deletedRange: ClosedRange<Int>? = if let lo = block.minDeletedOld, let hi = block.maxDeletedOld {
                lo...hi
            } else {
                nil
            }
            let addedRange: ClosedRange<Int>? = if let lo = block.minAddedNew, let hi = block.maxAddedNew {
                lo...hi
            } else {
                nil
            }
            if deletedRange != nil || addedRange != nil {
                changeBlocks.append(
                    UnifiedDiffChangeBlock(
                        deletedBaseLines: deletedRange,
                        addedHeadLines: addedRange,
                        prevOldLine: block.prevOldLine,
                        nextOldLine: currentOld,
                        prevNewLine: block.prevNewLine,
                        nextNewLine: currentNew,
                        hunkHeader: header
                    )
                )
            }
            activeBlock = nil
        }

        mutating func appendContext(_ text: String) {
            closeActiveBlock()
            lines.append(UnifiedDiffLine(kind: .context, oldLine: currentOld, newLine: currentNew, text: text))
            currentOld += 1
            currentNew += 1
            if oldRemaining > 0 { oldRemaining -= 1 }
            if newRemaining > 0 { newRemaining -= 1 }
        }

        mutating func appendRemoved(_ text: String) {
            if activeBlock == nil {
                activeBlock = MutableBlock(prevOldLine: currentOld - 1, prevNewLine: currentNew - 1)
            }
            lines.append(UnifiedDiffLine(kind: .removed, oldLine: currentOld, newLine: nil, text: text))
            if activeBlock?.minDeletedOld == nil {
                activeBlock?.minDeletedOld = currentOld
            }
            activeBlock?.maxDeletedOld = currentOld
            currentOld += 1
            if oldRemaining > 0 { oldRemaining -= 1 }
        }

        mutating func appendAdded(_ text: String) {
            if activeBlock == nil {
                activeBlock = MutableBlock(prevOldLine: currentOld - 1, prevNewLine: currentNew - 1)
            }
            lines.append(UnifiedDiffLine(kind: .added, oldLine: nil, newLine: currentNew, text: text))
            if activeBlock?.minAddedNew == nil {
                activeBlock?.minAddedNew = currentNew
            }
            activeBlock?.maxAddedNew = currentNew
            currentNew += 1
            if newRemaining > 0 { newRemaining -= 1 }
        }

        mutating func finish() -> UnifiedDiffHunk {
            closeActiveBlock()
            return UnifiedDiffHunk(
                oldStart: oldStart,
                oldCount: oldCount,
                newStart: newStart,
                newCount: newCount,
                header: header,
                lines: lines,
                changeBlocks: changeBlocks
            )
        }
    }

    public static func parse(_ diff: String) -> [UnifiedDiffFile] {
        guard !diff.isEmpty else { return [] }
        let normalized = diff
            .replacingOccurrences(of: "\r\n", with: "\n")
            .replacingOccurrences(of: "\r", with: "\n")
        var rawLines = normalized.components(separatedBy: "\n")
        if normalized.hasSuffix("\n"), rawLines.last == "" {
            rawLines.removeLast()
        }

        var files: [UnifiedDiffFile] = []
        var currentFile: MutableFile?
        var currentHunk: MutableHunk?

        func flushHunk() {
            guard var hunk = currentHunk else { return }
            currentFile?.hunks.append(hunk.finish())
            currentHunk = nil
        }

        func flushFile() {
            flushHunk()
            if let file = currentFile, file.hasContent {
                files.append(file.build())
            }
            currentFile = nil
        }

        for line in rawLines {
            if line.hasPrefix("diff --git ") {
                flushFile()
                var file = MutableFile()
                let (oldPath, newPath) = parseDiffGitHeader(line)
                file.oldPath = oldPath
                file.newPath = newPath
                currentFile = file
                continue
            }

            if let hunk = currentHunk {
                // Inside an active hunk, handle hunk content before file headers so that
                // removed/added lines starting with "--- " or "+++ " are parsed as diff lines
                // whenever the hunk still expects lines on that side.
                if line.hasPrefix("\\") {
                    // "\ No newline at end of file" must not break an active change block.
                    continue
                }
                if line.hasPrefix("@@ "), let spec = parseHunkHeader(line) {
                    flushHunk()
                    currentHunk = MutableHunk(
                        oldStart: spec.oldStart,
                        oldCount: spec.oldCount,
                        newStart: spec.newStart,
                        newCount: spec.newCount,
                        header: line
                    )
                    continue
                }
                if line.hasPrefix("--- ") && hunk.oldRemaining == 0 && hunk.newRemaining == 0 {
                    flushFile()
                    var file = MutableFile()
                    applyMinusHeader(line, to: &file)
                    currentFile = file
                    continue
                }
                if line.hasPrefix("+++ ") && hunk.oldRemaining == 0 && hunk.newRemaining == 0 {
                    flushHunk()
                    var file = currentFile ?? MutableFile()
                    applyPlusHeader(line, to: &file)
                    currentFile = file
                    continue
                }
                if line.hasPrefix(" ") {
                    currentHunk?.appendContext(String(line.dropFirst()))
                    continue
                }
                if line.hasPrefix("-") {
                    currentHunk?.appendRemoved(String(line.dropFirst()))
                    continue
                }
                if line.hasPrefix("+") {
                    currentHunk?.appendAdded(String(line.dropFirst()))
                    continue
                }
                if line.isEmpty {
                    if hunk.oldRemaining > 0 && hunk.newRemaining > 0 {
                        currentHunk?.appendContext("")
                    } else {
                        flushHunk()
                    }
                    continue
                }
                // Any other non-content line ends the hunk and is inspected as a header below.
                flushHunk()
            }

            if line.hasPrefix("@@ "), let spec = parseHunkHeader(line) {
                if currentFile == nil {
                    currentFile = MutableFile()
                }
                currentHunk = MutableHunk(
                    oldStart: spec.oldStart,
                    oldCount: spec.oldCount,
                    newStart: spec.newStart,
                    newCount: spec.newCount,
                    header: line
                )
                continue
            }

            if line.hasPrefix("new file mode ") {
                if currentFile == nil { currentFile = MutableFile() }
                currentFile?.isAdded = true
                continue
            }

            if line.hasPrefix("deleted file mode ") {
                if currentFile == nil { currentFile = MutableFile() }
                currentFile?.isDeleted = true
                continue
            }

            if line.hasPrefix("rename from ") {
                if currentFile == nil { currentFile = MutableFile() }
                let raw = String(line.dropFirst("rename from ".count))
                currentFile?.oldPath = unquoteGitPath(raw)
                currentFile?.isRenamed = true
                continue
            }

            if line.hasPrefix("rename to ") {
                if currentFile == nil { currentFile = MutableFile() }
                let raw = String(line.dropFirst("rename to ".count))
                currentFile?.newPath = unquoteGitPath(raw)
                currentFile?.isRenamed = true
                continue
            }

            if line.hasPrefix("--- ") {
                if let existing = currentFile, existing.sawMinusHeader || existing.sawPlusHeader || !existing.hunks.isEmpty {
                    flushFile()
                }
                var file = currentFile ?? MutableFile()
                applyMinusHeader(line, to: &file)
                currentFile = file
                continue
            }

            if line.hasPrefix("+++ ") {
                var file = currentFile ?? MutableFile()
                applyPlusHeader(line, to: &file)
                currentFile = file
                continue
            }
        }

        flushFile()
        return files
    }

    private static func applyMinusHeader(_ line: String, to file: inout MutableFile) {
        let raw = String(line.dropFirst("--- ".count))
        file.sawMinusHeader = true
        if let parsed = parseUnifiedHeaderPath(raw, prefixToStrip: "a/") {
            file.oldPath = parsed
        } else {
            file.oldPath = nil
            file.isAdded = true
        }
    }

    private static func applyPlusHeader(_ line: String, to file: inout MutableFile) {
        let raw = String(line.dropFirst("+++ ".count))
        file.sawPlusHeader = true
        if let parsed = parseUnifiedHeaderPath(raw, prefixToStrip: "b/") {
            file.newPath = parsed
        } else {
            file.newPath = nil
            file.isDeleted = true
        }
    }

    private static func parseHunkHeader(_ line: String) -> (oldStart: Int, oldCount: Int, newStart: Int, newCount: Int)? {
        guard line.hasPrefix("@@ -") else { return nil }
        let afterOpen = line.index(line.startIndex, offsetBy: 3)
        guard let closeRange = line.range(of: " @@", range: afterOpen..<line.endIndex) else { return nil }
        let spec = line[afterOpen..<closeRange.lowerBound].trimmingCharacters(in: .whitespaces)
        let parts = spec.split(whereSeparator: { $0 == " " || $0 == "\t" })
        guard parts.count >= 2, parts[0].hasPrefix("-"), parts[1].hasPrefix("+") else { return nil }
        guard let oldRange = parseRangeToken(parts[0].dropFirst()),
              let newRange = parseRangeToken(parts[1].dropFirst()) else {
            return nil
        }
        return (oldRange.start, oldRange.count, newRange.start, newRange.count)
    }

    private static func parseRangeToken(_ token: Substring) -> (start: Int, count: Int)? {
        if let comma = token.firstIndex(of: ",") {
            guard let start = Int(token[..<comma]),
                  let count = Int(token[token.index(after: comma)...]),
                  start >= 0, count >= 0 else {
                return nil
            }
            return (start, count)
        }
        guard let start = Int(token), start >= 0 else { return nil }
        return (start, 1)
    }

    private static func parseDiffGitHeader(_ line: String) -> (String?, String?) {
        let rest = String(line.dropFirst("diff --git ".count))
        guard !rest.isEmpty else { return (nil, nil) }

        if rest.hasPrefix("\"") {
            guard let (first, remainder) = readQuotedToken(rest) else { return (nil, nil) }
            let trimmedRemainder = remainder.trimmingCharacters(in: .whitespaces)
            let second: String
            if trimmedRemainder.hasPrefix("\""), let (parsedSecond, _) = readQuotedToken(trimmedRemainder) {
                second = parsedSecond
            } else {
                second = trimmedRemainder
            }
            return (stripGitPrefix(first, prefix: "a/"), stripGitPrefix(second, prefix: "b/"))
        }

        if rest.hasSuffix("\""), let quoteStart = rest.range(of: " \"", options: .backwards) {
            let first = String(rest[..<quoteStart.lowerBound])
            let secondRaw = String(rest[rest.index(after: quoteStart.lowerBound)...])
            let second = unquoteGitPath(secondRaw)
            return (stripGitPrefix(first, prefix: "a/"), stripGitPrefix(second, prefix: "b/"))
        }

        // Unquoted paths (which may contain spaces). Prefer an exact a/<p> b/<p> split first.
        var searchStart = rest.startIndex
        var fallbackSplit: Range<String.Index>?
        while let splitRange = rest.range(of: " b/", range: searchStart..<rest.endIndex) {
            let left = String(rest[..<splitRange.lowerBound])
            let right = String(rest[rest.index(after: splitRange.lowerBound)...])
            if left.hasPrefix("a/") {
                if left.dropFirst(2) == right.dropFirst(2) {
                    return (String(left.dropFirst(2)), String(right.dropFirst(2)))
                }
                fallbackSplit = splitRange
            }
            searchStart = splitRange.upperBound
        }

        if let splitRange = fallbackSplit {
            let left = String(rest[..<splitRange.lowerBound])
            let right = String(rest[rest.index(after: splitRange.lowerBound)...])
            return (stripGitPrefix(left, prefix: "a/"), stripGitPrefix(right, prefix: "b/"))
        }

        let parts = rest.split(separator: " ", maxSplits: 1, omittingEmptySubsequences: true)
        guard parts.count == 2 else { return (nil, nil) }
        return (
            stripGitPrefix(String(parts[0]), prefix: "a/"),
            stripGitPrefix(String(parts[1]), prefix: "b/")
        )
    }

    private static func parseUnifiedHeaderPath(_ raw: String, prefixToStrip: String) -> String? {
        let candidate: String
        if raw.hasPrefix("\""), let (quoted, _) = readQuotedToken(raw) {
            candidate = quoted
        } else if let tabIdx = raw.firstIndex(of: "\t") {
            candidate = String(raw[..<tabIdx])
        } else {
            candidate = raw
        }
        if candidate == "/dev/null" || candidate.isEmpty {
            return nil
        }
        return stripGitPrefix(candidate, prefix: prefixToStrip)
    }

    private static func stripGitPrefix(_ path: String, prefix: String) -> String {
        if path.hasPrefix(prefix) {
            return String(path.dropFirst(prefix.count))
        }
        return path
    }

    private static func unquoteGitPath(_ raw: String) -> String {
        guard raw.hasPrefix("\""), let (decoded, _) = readQuotedToken(raw) else {
            return raw
        }
        return decoded
    }

    /// Reads a C-quoted git path starting with `"` and decodes escape sequences including UTF-8 octals.
    private static func readQuotedToken(_ text: String) -> (String, String)? {
        guard text.hasPrefix("\"") else { return nil }
        var bytes: [UInt8] = []
        var idx = text.index(after: text.startIndex)
        while idx < text.endIndex {
            let ch = text[idx]
            if ch == "\"" {
                let decoded = String(decoding: bytes, as: UTF8.self)
                let remainder = String(text[text.index(after: idx)...])
                return (decoded, remainder)
            }
            if ch == "\\" {
                let nextIdx = text.index(after: idx)
                guard nextIdx < text.endIndex else { break }
                let esc = text[nextIdx]
                switch esc {
                case "\\":
                    bytes.append(0x5C)
                    idx = text.index(after: nextIdx)
                case "\"":
                    bytes.append(0x22)
                    idx = text.index(after: nextIdx)
                case "n":
                    bytes.append(0x0A)
                    idx = text.index(after: nextIdx)
                case "r":
                    bytes.append(0x0D)
                    idx = text.index(after: nextIdx)
                case "t":
                    bytes.append(0x09)
                    idx = text.index(after: nextIdx)
                case "b":
                    bytes.append(0x08)
                    idx = text.index(after: nextIdx)
                case "f":
                    bytes.append(0x0C)
                    idx = text.index(after: nextIdx)
                case "a":
                    bytes.append(0x07)
                    idx = text.index(after: nextIdx)
                case "v":
                    bytes.append(0x0B)
                    idx = text.index(after: nextIdx)
                case "0"..."7":
                    var octalStr = String(esc)
                    var cursor = text.index(after: nextIdx)
                    while octalStr.count < 3 && cursor < text.endIndex,
                          ("0"..."7").contains(text[cursor]) {
                        octalStr.append(text[cursor])
                        cursor = text.index(after: cursor)
                    }
                    if let val = UInt8(octalStr, radix: 8) {
                        bytes.append(val)
                    }
                    idx = cursor
                default:
                    bytes.append(contentsOf: String(esc).utf8)
                    idx = text.index(after: nextIdx)
                }
            } else {
                bytes.append(contentsOf: String(ch).utf8)
                idx = text.index(after: idx)
            }
        }
        return nil
    }
}

// MARK: - Deterministic Line Range Mapper

/// Deterministic Myers O(ND) line range mapper that either maps a cited origin range
/// reliably to a target revision or returns `nil` so unreliable matches are rejected (`DEC-001`).
public enum LineRangeMapper {
    public struct MappedRange: Equatable, Sendable {
        public let range: ClosedRange<Int>
        public let exactBlockMove: Bool
        public let matchedFraction: Double

        public init(range: ClosedRange<Int>, exactBlockMove: Bool, matchedFraction: Double) {
            self.range = range
            self.exactBlockMove = exactBlockMove
            self.matchedFraction = matchedFraction
        }
    }

    private static let maxMyersEdits = 4000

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

        if let exactMap = myersLineCorrespondence(from: originLines, to: targetLines),
           let mapped = evaluateReliability(
               range: range,
               originLines: originLines,
               targetLines: targetLines,
               originToTarget: exactMap,
               allowPartialAndContextFallback: true,
               exactLineEquality: true
           ) {
            return mapped
        }

        // Conservative fallback for indentation-only or trailing-whitespace moves:
        // require 100% of non-blank cited lines to match cleanly when trimmed.
        let trimmedOrigin = originLines.map { $0.trimmingCharacters(in: .whitespaces) }
        let trimmedTarget = targetLines.map { $0.trimmingCharacters(in: .whitespaces) }
        if let trimmedMap = myersLineCorrespondence(from: trimmedOrigin, to: trimmedTarget),
           let mapped = evaluateReliability(
               range: range,
               originLines: originLines,
               targetLines: targetLines,
               originToTarget: trimmedMap,
               allowPartialAndContextFallback: false,
               exactLineEquality: false
           ) {
            return MappedRange(
                range: mapped.range,
                exactBlockMove: false,
                matchedFraction: mapped.matchedFraction
            )
        }

        return nil
    }

    private static func evaluateReliability(
        range: ClosedRange<Int>,
        originLines: [String],
        targetLines: [String],
        originToTarget: [Int: Int],
        allowPartialAndContextFallback: Bool,
        exactLineEquality: Bool
    ) -> MappedRange? {
        let citedIndices = Array(range.lowerBound...range.upperBound)
        let nonBlankFiltered = citedIndices.filter { !isBlankLine(originLines[$0 - 1]) }
        let nonBlankIndices = nonBlankFiltered.isEmpty ? citedIndices : nonBlankFiltered

        var matchedPairs: [(origin: Int, target: Int)] = []
        matchedPairs.reserveCapacity(nonBlankIndices.count)
        for originIdx in nonBlankIndices {
            if let targetIdx = originToTarget[originIdx] {
                matchedPairs.append((originIdx, targetIdx))
            }
        }

        let matchedCount = matchedPairs.count
        let totalCount = nonBlankIndices.count
        let matchedFraction = Double(matchedCount) / Double(totalCount)

        // Case A: 100% of non-blank cited lines match cleanly.
        if matchedCount == totalCount, let firstPair = matchedPairs.first, let lastPair = matchedPairs.last {
            let minMapped = firstPair.target
            let maxMapped = lastPair.target
            let mappedLength = maxMapped - minMapped + 1
            guard mappedLength <= (range.count * 3 + 10) else {
                return nil
            }

            // Guard single-line trivial-token matches (e.g. a stray "}") against spurious matches
            // after a total rewrite where neither uniqueness nor surrounding context holds.
            if totalCount == 1 {
                let lineText = originLines[firstPair.origin - 1]
                let trimmed = lineText.trimmingCharacters(in: .whitespaces)
                let minUncontestedLength = exactLineEquality ? 4 : 12
                if trimmed.count < minUncontestedLength {
                    let isUnique = countOccurrences(of: lineText, in: originLines) == 1
                        && countOccurrences(of: lineText, in: targetLines) == 1
                    let hasCorroboratingNeighbor = hasMatchingNeighbor(
                        around: firstPair.origin,
                        mappedTarget: firstPair.target,
                        originLines: originLines,
                        originToTarget: originToTarget,
                        radius: 5
                    )
                    if !isUnique && !hasCorroboratingNeighbor {
                        return nil
                    }
                }
            }

            let isContiguous = exactLineEquality
                && (maxMapped - minMapped) == (lastPair.origin - firstPair.origin)
            return MappedRange(
                range: minMapped...maxMapped,
                exactBlockMove: isContiguous,
                matchedFraction: 1.0
            )
        }

        guard allowPartialAndContextFallback else {
            return nil
        }

        // Case B: Partial match with strong anchor preservation.
        if totalCount >= 2,
           matchedCount >= 2,
           matchedCount * 2 >= totalCount,
           let firstPair = matchedPairs.first,
           let lastPair = matchedPairs.last {
            let minMapped = firstPair.target
            let maxMapped = lastPair.target
            let maxSpan = max(range.count * 3, range.count + 20)
            guard (maxMapped - minMapped + 1) <= maxSpan else {
                return nil
            }

            var startTarget = minMapped
            var endTarget = maxMapped

            // Conservatively expand start boundary if leading cited lines were edited between
            // an intact bracketing anchor within 2 lines before range.lowerBound and firstPair.
            if firstPair.origin > range.lowerBound {
                if let beforeAnchor = nearestNonBlankAnchorBefore(
                    range.lowerBound,
                    maxDistance: 2,
                    originLines: originLines,
                    originToTarget: originToTarget
                ) {
                    let candidateStart = beforeAnchor.target + 1
                    let gap = minMapped - candidateStart
                    let originSpan = firstPair.origin - beforeAnchor.origin
                    if candidateStart <= minMapped, gap >= 0, gap <= originSpan + 2 {
                        startTarget = candidateStart
                    }
                }
            }

            // Conservatively expand end boundary if trailing cited lines were edited between
            // lastPair and an intact bracketing anchor within 2 lines after range.upperBound.
            if lastPair.origin < range.upperBound {
                if let afterAnchor = nearestNonBlankAnchorAfter(
                    range.upperBound,
                    maxDistance: 2,
                    originLines: originLines,
                    originToTarget: originToTarget
                ) {
                    let candidateEnd = afterAnchor.target - 1
                    let gap = candidateEnd - maxMapped
                    let originSpan = afterAnchor.origin - lastPair.origin
                    if candidateEnd >= maxMapped, gap >= 0, gap <= originSpan + 2 {
                        endTarget = candidateEnd
                    }
                }
            }

            if (endTarget - startTarget + 1) > maxSpan {
                startTarget = minMapped
                endTarget = maxMapped
            }

            return MappedRange(
                range: startTarget...endTarget,
                exactBlockMove: false,
                matchedFraction: matchedFraction
            )
        }

        // Case C: Single-line citation modified in place, bracketed by intact context.
        if totalCount == 1, matchedCount == 0 {
            guard let beforeAnchor = nearestNonBlankAnchorBefore(
                range.lowerBound,
                maxDistance: 3,
                originLines: originLines,
                originToTarget: originToTarget
            ),
            let afterAnchor = nearestNonBlankAnchorAfter(
                range.upperBound,
                maxDistance: 3,
                originLines: originLines,
                originToTarget: originToTarget
            ) else {
                return nil
            }

            let start = beforeAnchor.target + 1
            let end = afterAnchor.target - 1
            guard start <= end,
                  start >= 1,
                  end <= targetLines.count,
                  (end - start + 1) <= 8 else {
                return nil
            }

            return MappedRange(
                range: start...end,
                exactBlockMove: false,
                matchedFraction: 0.0
            )
        }

        return nil
    }

    private static func isBlankLine(_ line: String) -> Bool {
        line.trimmingCharacters(in: .whitespaces).isEmpty
    }

    private static func countOccurrences(of line: String, in lines: [String]) -> Int {
        var count = 0
        for candidate in lines where candidate == line {
            count += 1
            if count > 1 { return count }
        }
        return count
    }

    private static func hasMatchingNeighbor(
        around originLine: Int,
        mappedTarget: Int,
        originLines: [String],
        originToTarget: [Int: Int],
        radius: Int
    ) -> Bool {
        let lower = max(1, originLine - radius)
        let upper = min(originLines.count, originLine + radius)
        for neighbor in lower...upper where neighbor != originLine {
            guard !isBlankLine(originLines[neighbor - 1]),
                  let targetNeighbor = originToTarget[neighbor] else {
                continue
            }
            let expectedDelta = neighbor - originLine
            let actualDelta = targetNeighbor - mappedTarget
            if abs(actualDelta - expectedDelta) <= 5 {
                return true
            }
        }
        return false
    }

    private static func nearestNonBlankAnchorBefore(
        _ line: Int,
        maxDistance: Int,
        originLines: [String],
        originToTarget: [Int: Int]
    ) -> (origin: Int, target: Int)? {
        guard line > 1 else { return nil }
        let lower = max(1, line - maxDistance)
        var candidate = line - 1
        while candidate >= lower {
            if !isBlankLine(originLines[candidate - 1]),
               let mapped = originToTarget[candidate] {
                return (candidate, mapped)
            }
            candidate -= 1
        }
        return nil
    }

    private static func nearestNonBlankAnchorAfter(
        _ line: Int,
        maxDistance: Int,
        originLines: [String],
        originToTarget: [Int: Int]
    ) -> (origin: Int, target: Int)? {
        guard line < originLines.count else { return nil }
        let upper = min(originLines.count, line + maxDistance)
        var candidate = line + 1
        while candidate <= upper {
            if !isBlankLine(originLines[candidate - 1]),
               let mapped = originToTarget[candidate] {
                return (candidate, mapped)
            }
            candidate += 1
        }
        return nil
    }

    /// Computes a deterministic 1-based origin -> target line correspondence using
    /// common prefix/suffix trimming followed by bounded Myers O(ND) diff.
    /// Returns `nil` when edit distance exceeds `maxMyersEdits`.
    private static func myersLineCorrespondence(from origin: [String], to target: [String]) -> [Int: Int]? {
        let n = origin.count
        let m = target.count

        var prefix = 0
        while prefix < n && prefix < m && origin[prefix] == target[prefix] {
            prefix += 1
        }

        var suffix = 0
        while suffix < (n - prefix) && suffix < (m - prefix)
                && origin[n - 1 - suffix] == target[m - 1 - suffix] {
            suffix += 1
        }

        var mapping: [Int: Int] = [:]
        mapping.reserveCapacity(min(n, m))

        for i in 0..<prefix {
            mapping[i + 1] = i + 1
        }
        for i in 0..<suffix {
            mapping[n - suffix + i + 1] = m - suffix + i + 1
        }

        let midN = n - prefix - suffix
        let midM = m - prefix - suffix
        if midN == 0 || midM == 0 {
            return mapping
        }

        let aMid = Array(origin[prefix..<(n - suffix)])
        let bMid = Array(target[prefix..<(m - suffix)])

        let maxD = min(midN + midM, maxMyersEdits)
        var trace: [[Int32]] = []
        trace.reserveCapacity(min(maxD + 1, 256))

        var found = false
        for d in 0...maxD {
            var cur = [Int32](repeating: -1, count: d + 1)
            if d == 0 {
                var x = 0
                var y = 0
                while x < midN && y < midM && aMid[x] == bMid[y] {
                    x += 1
                    y += 1
                }
                cur[0] = Int32(x)
                trace.append(cur)
                if x == midN && y == midM {
                    found = true
                    break
                }
                continue
            }

            let prev = trace[d - 1]
            for idx in 0...d {
                let k = 2 * idx - d
                let canDown = idx < d && prev[idx] >= 0 && (Int(prev[idx]) - k) <= midM
                let canRight = idx > 0 && prev[idx - 1] >= 0 && (Int(prev[idx - 1]) + 1) <= midN
                if !canDown && !canRight {
                    continue
                }

                let choseDown = canDown && (!canRight || prev[idx - 1] < prev[idx])
                var x = choseDown ? Int(prev[idx]) : (Int(prev[idx - 1]) + 1)
                var y = x - k

                while x < midN && y < midM && aMid[x] == bMid[y] {
                    x += 1
                    y += 1
                }
                cur[idx] = Int32(x)
                if x == midN && y == midM {
                    found = true
                    break
                }
            }
            trace.append(cur)
            if found {
                break
            }
        }

        guard found else {
            return nil
        }

        var x = midN
        var y = midM
        if trace.count > 1 {
            for d in stride(from: trace.count - 1, through: 1, by: -1) {
                let prev = trace[d - 1]
                let k = x - y
                let idx = (k + d) / 2
                let canDown = idx < d && prev[idx] >= 0 && (Int(prev[idx]) - k) <= midM
                let canRight = idx > 0 && prev[idx - 1] >= 0 && (Int(prev[idx - 1]) + 1) <= midN
                let choseDown = canDown && (!canRight || prev[idx - 1] < prev[idx])

                let prevK = choseDown ? (k + 1) : (k - 1)
                let prevX = choseDown ? Int(prev[idx]) : Int(prev[idx - 1])
                let prevY = prevX - prevK

                let midX = choseDown ? prevX : (prevX + 1)
                let midY = choseDown ? (prevY + 1) : prevY

                while x > midX && y > midY {
                    x -= 1
                    y -= 1
                    mapping[prefix + x + 1] = prefix + y + 1
                }
                x = prevX
                y = prevY
            }
        }

        while x > 0 && y > 0 {
            x -= 1
            y -= 1
            mapping[prefix + x + 1] = prefix + y + 1
        }

        return mapping
    }
}

// MARK: - Direct Workflow Impact & Revision Verification Engine

/// Deterministic engine that verifies saved workflow step citations against PR base/head
/// revisions, rejects unreliable stale mappings (`DEC-001`), and computes exact direct hits.
public enum PRWorkflowDirectAnalyzer {
    public struct Input: Sendable {
        public var diffText: String
        public var scenarios: [ProcessScenario]
        public var baseFiles: [String: RevisionFileContent]
        public var headFiles: [String: RevisionFileContent]
        public var originFilesByPathAndHash: [String: [String: RevisionFileContent]]
        public var currentSignatures: [String: String]
        public var revisionsAvailable: Bool

        public init(
            diffText: String,
            scenarios: [ProcessScenario],
            baseFiles: [String: RevisionFileContent] = [:],
            headFiles: [String: RevisionFileContent] = [:],
            originFilesByPathAndHash: [String: [String: RevisionFileContent]] = [:],
            currentSignatures: [String: String] = [:],
            revisionsAvailable: Bool = true
        ) {
            self.diffText = diffText
            self.scenarios = scenarios
            self.baseFiles = baseFiles
            self.headFiles = headFiles
            self.originFilesByPathAndHash = originFilesByPathAndHash
            self.currentSignatures = currentSignatures
            self.revisionsAvailable = revisionsAvailable
        }
    }

    public struct Output: Equatable, Sendable {
        public var parsedDiff: [UnifiedDiffFile]
        public var evaluatedWorkflowCount: Int
        public var directHits: [WorkflowImpactHit]
        public var verifiedStepRanges: [VerifiedSourceRange]
        public var incompleteWorkflows: [IncompleteWorkflowCoverage]
        public var staleEvidence: [StaleWorkflowEvidence]

        public init(
            parsedDiff: [UnifiedDiffFile],
            evaluatedWorkflowCount: Int,
            directHits: [WorkflowImpactHit],
            verifiedStepRanges: [VerifiedSourceRange],
            incompleteWorkflows: [IncompleteWorkflowCoverage],
            staleEvidence: [StaleWorkflowEvidence]
        ) {
            self.parsedDiff = parsedDiff
            self.evaluatedWorkflowCount = evaluatedWorkflowCount
            self.directHits = directHits
            self.verifiedStepRanges = verifiedStepRanges
            self.incompleteWorkflows = incompleteWorkflows
            self.staleEvidence = staleEvidence
        }
    }

    private struct StepCitation {
        let stepID: String
        let stepTitle: String
        let stepSymbol: String?
        let source: ProcessGraph.Source
    }

    private struct CitationKey: Hashable {
        let stepID: String
        let path: String
        let line: Int
        let endLine: Int
    }

    private struct DirectHitKey: Hashable {
        let workflowID: String
        let stepID: String
        let path: String
        let line: Int
        let endLine: Int
    }

    private struct VerificationResult {
        let verification: WorkflowImpactHit.SourceVerification
        let isStale: Bool
        let evidenceNote: String?
        let baseRange: ClosedRange<Int>?
        let headRange: ClosedRange<Int>?
        let gapReason: String?
        let staleReason: String?
    }

    public static func analyze(_ input: Input) -> Output {
        let parsedDiff = UnifiedDiffParser.parse(input.diffText)
        let scenarios = deduplicateScenarios(input.scenarios)

        var diffByOldPath: [String: UnifiedDiffFile] = [:]
        var diffByNewPath: [String: UnifiedDiffFile] = [:]
        for file in parsedDiff {
            if let oldPath = file.oldPath {
                diffByOldPath[oldPath] = file
            }
            if let newPath = file.newPath {
                diffByNewPath[newPath] = file
            }
        }

        var directHitsByKey: [DirectHitKey: WorkflowImpactHit] = [:]
        var verifiedStepRanges: [VerifiedSourceRange] = []
        var incompleteWorkflows: [IncompleteWorkflowCoverage] = []
        var staleEvidenceSet: Set<StaleWorkflowEvidence> = []

        for scenario in scenarios {
            let workflowID = scenario.canonicalWorkflowID
            let workflowTitle = scenario.graph.title
            let citations = collectCitations(for: scenario.graph)

            var workflowGaps: [IncompleteWorkflowCoverage.Gap] = []
            var seenGapKeys: Set<CitationKey> = []

            for citation in citations {
                let source = citation.source
                let savedHash = scenario.sourceHashes[source.path].flatMap { $0.isEmpty ? nil : $0 }

                let diffFile = resolveDiffFile(
                    sourcePath: source.path,
                    savedHash: savedHash,
                    diffByOldPath: diffByOldPath,
                    diffByNewPath: diffByNewPath,
                    baseFiles: input.baseFiles,
                    headFiles: input.headFiles
                )

                let resolvedBasePath: String?
                let resolvedHeadPath: String?
                if let diffFile {
                    resolvedBasePath = diffFile.oldPath
                    resolvedHeadPath = diffFile.newPath
                } else {
                    resolvedBasePath = source.path
                    resolvedHeadPath = source.path
                }

                let baseContent = resolvedBasePath.flatMap { input.baseFiles[$0] }
                let headContent = resolvedHeadPath.flatMap { input.headFiles[$0] }

                let result = verifyCitation(
                    source: source,
                    savedHash: savedHash,
                    revisionsAvailable: input.revisionsAvailable,
                    basePath: resolvedBasePath,
                    headPath: resolvedHeadPath,
                    baseContent: baseContent,
                    headContent: headContent,
                    originFilesByPathAndHash: input.originFilesByPathAndHash
                )

                if let staleReason = result.staleReason {
                    staleEvidenceSet.insert(
                        StaleWorkflowEvidence(
                            workflowID: workflowID,
                            workflowTitle: workflowTitle,
                            stepID: citation.stepID,
                            stepTitle: citation.stepTitle,
                            path: source.path,
                            line: source.line,
                            endLine: source.endLine,
                            verification: result.verification,
                            reason: staleReason
                        )
                    )
                }

                if result.verification == .unverified {
                    let gapKey = CitationKey(
                        stepID: citation.stepID,
                        path: source.path,
                        line: source.line,
                        endLine: source.endLine
                    )
                    if seenGapKeys.insert(gapKey).inserted {
                        workflowGaps.append(
                            IncompleteWorkflowCoverage.Gap(
                                stepID: citation.stepID,
                                stepTitle: citation.stepTitle,
                                path: source.path,
                                line: source.line,
                                endLine: source.endLine,
                                reason: result.gapReason ?? "Saved source citation could not be verified."
                            )
                        )
                    }
                    continue
                }

                verifiedStepRanges.append(
                    VerifiedSourceRange(
                        workflowID: workflowID,
                        workflowTitle: workflowTitle,
                        stepID: citation.stepID,
                        stepTitle: citation.stepTitle,
                        stepSymbol: citation.stepSymbol,
                        citedSource: source,
                        verification: result.verification,
                        isStale: result.isStale,
                        evidenceNote: result.evidenceNote,
                        basePath: result.baseRange != nil ? resolvedBasePath : nil,
                        baseRange: result.baseRange,
                        headPath: result.headRange != nil ? resolvedHeadPath : nil,
                        headRange: result.headRange
                    )
                )

                guard let diffFile else { continue }

                let diffLocations = matchDiffLocations(
                    diffFile: diffFile,
                    verification: result.verification,
                    baseRange: result.baseRange,
                    headRange: result.headRange
                )

                for diffLocation in diffLocations {
                    let hitKey = DirectHitKey(
                        workflowID: workflowID,
                        stepID: citation.stepID,
                        path: diffLocation.path,
                        line: diffLocation.line,
                        endLine: diffLocation.endLine
                    )
                    let hit = WorkflowImpactHit(
                        id: "direct|\(workflowID)|\(citation.stepID)|\(diffLocation.path)|\(diffLocation.line)-\(diffLocation.endLine)",
                        kind: .direct,
                        workflowID: workflowID,
                        workflowTitle: workflowTitle,
                        stepID: citation.stepID,
                        stepTitle: citation.stepTitle,
                        stepSymbol: citation.stepSymbol,
                        citedPath: source.path,
                        citedLine: source.line,
                        citedEndLine: source.endLine,
                        verification: result.verification,
                        isStale: result.isStale,
                        evidenceNote: result.evidenceNote,
                        diff: diffLocation,
                        chain: [],
                        qaScenario: WorkflowImpactHit.QAScenarioLinkStatus(state: .noLink)
                    )
                    if let existing = directHitsByKey[hitKey] {
                        if shouldPreferHit(hit, over: existing) {
                            directHitsByKey[hitKey] = hit
                        }
                    } else {
                        directHitsByKey[hitKey] = hit
                    }
                }
            }

            if !workflowGaps.isEmpty {
                workflowGaps.sort { lhs, rhs in
                    if lhs.path != rhs.path { return lhs.path < rhs.path }
                    if lhs.line != rhs.line { return lhs.line < rhs.line }
                    if lhs.endLine != rhs.endLine { return lhs.endLine < rhs.endLine }
                    return (lhs.stepID ?? "") < (rhs.stepID ?? "")
                }
                incompleteWorkflows.append(
                    IncompleteWorkflowCoverage(
                        workflowID: workflowID,
                        workflowTitle: workflowTitle,
                        gaps: workflowGaps
                    )
                )
            }
        }

        let sortedHits = directHitsByKey.values.sorted { lhs, rhs in
            let titleOrder = lhs.workflowTitle.localizedCaseInsensitiveCompare(rhs.workflowTitle)
            if titleOrder != .orderedSame { return titleOrder == .orderedAscending }
            if lhs.workflowID != rhs.workflowID { return lhs.workflowID < rhs.workflowID }
            let stepOrder = lhs.stepTitle.localizedCaseInsensitiveCompare(rhs.stepTitle)
            if stepOrder != .orderedSame { return stepOrder == .orderedAscending }
            if lhs.stepID != rhs.stepID { return lhs.stepID < rhs.stepID }
            if lhs.diff.path != rhs.diff.path { return lhs.diff.path < rhs.diff.path }
            if lhs.diff.line != rhs.diff.line { return lhs.diff.line < rhs.diff.line }
            if lhs.diff.endLine != rhs.diff.endLine { return lhs.diff.endLine < rhs.diff.endLine }
            if lhs.citedPath != rhs.citedPath { return lhs.citedPath < rhs.citedPath }
            if lhs.citedLine != rhs.citedLine { return lhs.citedLine < rhs.citedLine }
            return lhs.citedEndLine < rhs.citedEndLine
        }

        let sortedStaleEvidence = staleEvidenceSet.sorted { lhs, rhs in
            let titleOrder = lhs.workflowTitle.localizedCaseInsensitiveCompare(rhs.workflowTitle)
            if titleOrder != .orderedSame { return titleOrder == .orderedAscending }
            if lhs.workflowID != rhs.workflowID { return lhs.workflowID < rhs.workflowID }
            if lhs.path != rhs.path { return lhs.path < rhs.path }
            if lhs.line != rhs.line { return lhs.line < rhs.line }
            if lhs.endLine != rhs.endLine { return lhs.endLine < rhs.endLine }
            return (lhs.stepID ?? "") < (rhs.stepID ?? "")
        }

        return Output(
            parsedDiff: parsedDiff,
            evaluatedWorkflowCount: scenarios.count,
            directHits: sortedHits,
            verifiedStepRanges: verifiedStepRanges,
            incompleteWorkflows: incompleteWorkflows,
            staleEvidence: sortedStaleEvidence
        )
    }

    // MARK: - Private Helpers

    private static func deduplicateScenarios(_ scenarios: [ProcessScenario]) -> [ProcessScenario] {
        var bestByCanonicalID: [String: ProcessScenario] = [:]
        for scenario in scenarios {
            let key = scenario.canonicalWorkflowID
            if let existing = bestByCanonicalID[key] {
                if shouldPreferScenario(scenario, over: existing) {
                    bestByCanonicalID[key] = scenario
                }
            } else {
                bestByCanonicalID[key] = scenario
            }
        }
        return bestByCanonicalID.values.sorted { lhs, rhs in
            let titleOrder = lhs.graph.title.localizedCaseInsensitiveCompare(rhs.graph.title)
            if titleOrder != .orderedSame { return titleOrder == .orderedAscending }
            if lhs.graph.title != rhs.graph.title { return lhs.graph.title < rhs.graph.title }
            return lhs.canonicalWorkflowID < rhs.canonicalWorkflowID
        }
    }

    private static func shouldPreferScenario(_ candidate: ProcessScenario, over existing: ProcessScenario) -> Bool {
        let candidateIsOriginal = candidate.originalID == nil || candidate.originalID?.isEmpty == true
        let existingIsOriginal = existing.originalID == nil || existing.originalID?.isEmpty == true
        if candidateIsOriginal != existingIsOriginal {
            return candidateIsOriginal
        }
        if candidate.createdAt != existing.createdAt {
            return candidate.createdAt > existing.createdAt
        }
        return candidate.id < existing.id
    }

    private static func collectCitations(for graph: ProcessGraph) -> [StepCitation] {
        let nodesByID = Dictionary(
            graph.nodes.map { ($0.id, $0) },
            uniquingKeysWith: { first, _ in first }
        )
        var citations: [StepCitation] = []
        var seen: Set<CitationKey> = []

        for node in graph.nodes {
            let trimmedSymbol = node.symbol.trimmingCharacters(in: .whitespacesAndNewlines)
            let symbol = trimmedSymbol.isEmpty ? nil : trimmedSymbol
            for source in node.sources {
                let key = CitationKey(
                    stepID: node.id,
                    path: source.path,
                    line: source.line,
                    endLine: source.endLine
                )
                if seen.insert(key).inserted {
                    citations.append(
                        StepCitation(
                            stepID: node.id,
                            stepTitle: node.title,
                            stepSymbol: symbol,
                            source: source
                        )
                    )
                }
            }
        }

        for edge in graph.edges {
            let attributedNode: ProcessGraph.Node?
            if let fromNode = nodesByID[edge.from], fromNode.kind != .external {
                attributedNode = fromNode
            } else if let toNode = nodesByID[edge.to] {
                attributedNode = toNode
            } else {
                attributedNode = nodesByID[edge.from]
            }

            let stepID = attributedNode?.id ?? edge.from
            let stepTitle = attributedNode?.title ?? (edge.label.isEmpty ? edge.id : edge.label)
            let trimmedSymbol = (attributedNode?.symbol ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
            let symbol = trimmedSymbol.isEmpty ? nil : trimmedSymbol

            for source in edge.sources {
                let key = CitationKey(
                    stepID: stepID,
                    path: source.path,
                    line: source.line,
                    endLine: source.endLine
                )
                if seen.insert(key).inserted {
                    citations.append(
                        StepCitation(
                            stepID: stepID,
                            stepTitle: stepTitle,
                            stepSymbol: symbol,
                            source: source
                        )
                    )
                }
            }
        }

        return citations
    }

    private static func resolveDiffFile(
        sourcePath: String,
        savedHash: String?,
        diffByOldPath: [String: UnifiedDiffFile],
        diffByNewPath: [String: UnifiedDiffFile],
        baseFiles: [String: RevisionFileContent],
        headFiles: [String: RevisionFileContent]
    ) -> UnifiedDiffFile? {
        let oldMatch = diffByOldPath[sourcePath]
        let newMatch = diffByNewPath[sourcePath]
        if let oldMatch, let newMatch, oldMatch != newMatch, let savedHash {
            if baseFiles[sourcePath]?.sha256 == savedHash {
                return oldMatch
            }
            if headFiles[sourcePath]?.sha256 == savedHash {
                return newMatch
            }
        }
        return oldMatch ?? newMatch
    }

    private static func verifyCitation(
        source: ProcessGraph.Source,
        savedHash: String?,
        revisionsAvailable: Bool,
        basePath: String?,
        headPath: String?,
        baseContent: RevisionFileContent?,
        headContent: RevisionFileContent?,
        originFilesByPathAndHash: [String: [String: RevisionFileContent]]
    ) -> VerificationResult {
        guard revisionsAvailable else {
            let reason = "PR base and head revisions are unavailable (patch-only diff)."
            return VerificationResult(
                verification: .unverified,
                isStale: true,
                evidenceNote: reason,
                baseRange: nil,
                headRange: nil,
                gapReason: reason,
                staleReason: reason
            )
        }

        guard source.line >= 1, source.endLine >= source.line else {
            let reason = "Saved workflow citation has an invalid line range (\(source.line)-\(source.endLine))."
            return VerificationResult(
                verification: .unverified,
                isStale: true,
                evidenceNote: reason,
                baseRange: nil,
                headRange: nil,
                gapReason: reason,
                staleReason: reason
            )
        }

        guard let savedHash else {
            let reason = "Saved workflow citation has no source hash for verification."
            return VerificationResult(
                verification: .unverified,
                isStale: true,
                evidenceNote: reason,
                baseRange: nil,
                headRange: nil,
                gapReason: reason,
                staleReason: reason
            )
        }

        let savedRange = source.line...source.endLine
        let baseExact = matchesExactRevision(baseContent, hash: savedHash, range: savedRange)
        let headExact = matchesExactRevision(headContent, hash: savedHash, range: savedRange)

        if baseExact && headExact {
            return VerificationResult(
                verification: .verifiedBoth,
                isStale: false,
                evidenceNote: nil,
                baseRange: savedRange,
                headRange: savedRange,
                gapReason: nil,
                staleReason: nil
            )
        }

        if baseExact {
            let mappedHead: ClosedRange<Int>?
            if let baseContent, let headContent {
                mappedHead = LineRangeMapper.mapRange(savedRange, from: baseContent.lines, to: headContent.lines)?.range
            } else {
                mappedHead = nil
            }
            let isStale = headContent == nil || headContent?.sha256 != savedHash
            let note = headContent == nil
                ? "Verified against PR base; file deleted in PR head."
                : "Verified against PR base; file changed in PR head."
            return VerificationResult(
                verification: .verifiedBase,
                isStale: isStale,
                evidenceNote: note,
                baseRange: savedRange,
                headRange: mappedHead,
                gapReason: nil,
                staleReason: isStale ? note : nil
            )
        }

        if headExact {
            let mappedBase: ClosedRange<Int>?
            if let baseContent, let headContent {
                mappedBase = LineRangeMapper.mapRange(savedRange, from: headContent.lines, to: baseContent.lines)?.range
            } else {
                mappedBase = nil
            }
            return VerificationResult(
                verification: .verifiedHead,
                isStale: false,
                evidenceNote: nil,
                baseRange: mappedBase,
                headRange: savedRange,
                gapReason: nil,
                staleReason: nil
            )
        }

        // Neither PR base nor PR head matches savedHash verbatim; attempt reliable line mapping from origin.
        let origin = lookupOrigin(
            sourcePath: source.path,
            basePath: basePath,
            headPath: headPath,
            savedHash: savedHash,
            savedRange: savedRange,
            originFilesByPathAndHash: originFilesByPathAndHash
        )

        guard let origin else {
            let reason = "Saved source file hash does not match PR base or head and original revision is unavailable."
            return VerificationResult(
                verification: .unverified,
                isStale: true,
                evidenceNote: reason,
                baseRange: nil,
                headRange: nil,
                gapReason: reason,
                staleReason: reason
            )
        }

        let mappedBase = baseContent.flatMap {
            LineRangeMapper.mapRange(savedRange, from: origin.lines, to: $0.lines)
        }
        let mappedHead = headContent.flatMap {
            LineRangeMapper.mapRange(savedRange, from: origin.lines, to: $0.lines)
        }

        if let mappedBase {
            let note = "Stale source evidence: reliably mapped from saved revision to PR base across line movement."
            return VerificationResult(
                verification: .mappedBase,
                isStale: true,
                evidenceNote: note,
                baseRange: mappedBase.range,
                headRange: mappedHead?.range,
                gapReason: nil,
                staleReason: note
            )
        }

        if let mappedHead {
            let note = "Stale source evidence: reliably mapped from saved revision to PR head across line movement."
            return VerificationResult(
                verification: .mappedHead,
                isStale: true,
                evidenceNote: note,
                baseRange: nil,
                headRange: mappedHead.range,
                gapReason: nil,
                staleReason: note
            )
        }

        let reason = "Saved source range could not be reliably mapped to PR base or head after code changes."
        return VerificationResult(
            verification: .unverified,
            isStale: true,
            evidenceNote: reason,
            baseRange: nil,
            headRange: nil,
            gapReason: reason,
            staleReason: reason
        )
    }

    private static func matchesExactRevision(
        _ content: RevisionFileContent?,
        hash: String,
        range: ClosedRange<Int>
    ) -> Bool {
        guard let content else { return false }
        return content.sha256 == hash
            && range.lowerBound >= 1
            && range.upperBound <= content.lines.count
    }

    private static func lookupOrigin(
        sourcePath: String,
        basePath: String?,
        headPath: String?,
        savedHash: String,
        savedRange: ClosedRange<Int>,
        originFilesByPathAndHash: [String: [String: RevisionFileContent]]
    ) -> RevisionFileContent? {
        let candidatePaths = [sourcePath, basePath, headPath].compactMap { $0 }
        for path in candidatePaths {
            if let candidate = originFilesByPathAndHash[path]?[savedHash],
               matchesExactRevision(candidate, hash: savedHash, range: savedRange) {
                return candidate
            }
        }
        return nil
    }

    private static func matchDiffLocations(
        diffFile: UnifiedDiffFile,
        verification: WorkflowImpactHit.SourceVerification,
        baseRange: ClosedRange<Int>?,
        headRange: ClosedRange<Int>?
    ) -> [WorkflowImpactHit.DiffLocation] {
        if diffFile.isDeleted, let bRange = baseRange {
            return [
                WorkflowImpactHit.DiffLocation(
                    path: diffFile.path,
                    line: bRange.lowerBound,
                    endLine: bRange.upperBound,
                    baseLine: bRange.lowerBound,
                    baseEndLine: bRange.upperBound,
                    hunkHeader: diffFile.hunks.first?.header,
                    deleted: true
                )
            ]
        }

        if diffFile.isAdded, let hRange = headRange {
            return [
                WorkflowImpactHit.DiffLocation(
                    path: diffFile.path,
                    line: hRange.lowerBound,
                    endLine: hRange.upperBound,
                    baseLine: nil,
                    baseEndLine: nil,
                    hunkHeader: diffFile.hunks.first?.header,
                    deleted: false
                )
            ]
        }

        var locations: [WorkflowImpactHit.DiffLocation] = []

        switch verification {
        case .verifiedBase, .mappedBase, .verifiedBoth:
            guard let bRange = baseRange else { return [] }
            for hunk in diffFile.hunks {
                for block in hunk.changeBlocks where block.overlapsBaseRange(bRange) {
                    let line = block.addedHeadLines?.lowerBound ?? block.headAnchorLine
                    let endLine = block.addedHeadLines?.upperBound ?? block.headAnchorEndLine
                    locations.append(
                        WorkflowImpactHit.DiffLocation(
                            path: diffFile.path,
                            line: line,
                            endLine: endLine,
                            baseLine: block.deletedBaseLines?.lowerBound,
                            baseEndLine: block.deletedBaseLines?.upperBound,
                            hunkHeader: block.hunkHeader,
                            deleted: false
                        )
                    )
                }
            }

        case .verifiedHead, .mappedHead:
            guard let hRange = headRange else { return [] }
            for hunk in diffFile.hunks {
                for block in hunk.changeBlocks where block.overlapsHeadRange(hRange) {
                    let line: Int
                    let endLine: Int
                    if let added = block.addedHeadLines, let overlap = overlapRange(added, hRange) {
                        line = overlap.lowerBound
                        endLine = overlap.upperBound
                    } else {
                        line = block.headAnchorLine
                        endLine = block.headAnchorEndLine
                    }
                    locations.append(
                        WorkflowImpactHit.DiffLocation(
                            path: diffFile.path,
                            line: line,
                            endLine: endLine,
                            baseLine: block.deletedBaseLines?.lowerBound,
                            baseEndLine: block.deletedBaseLines?.upperBound,
                            hunkHeader: block.hunkHeader,
                            deleted: false
                        )
                    )
                }
            }

        case .unverified:
            return []
        }

        return locations
    }

    private static func overlapRange(_ lhs: ClosedRange<Int>, _ rhs: ClosedRange<Int>) -> ClosedRange<Int>? {
        let lower = max(lhs.lowerBound, rhs.lowerBound)
        let upper = min(lhs.upperBound, rhs.upperBound)
        guard lower <= upper else { return nil }
        return lower...upper
    }

    private static func shouldPreferHit(_ candidate: WorkflowImpactHit, over existing: WorkflowImpactHit) -> Bool {
        if candidate.isStale != existing.isStale {
            return !candidate.isStale
        }
        let candidateRank = verificationRank(candidate.verification)
        let existingRank = verificationRank(existing.verification)
        if candidateRank != existingRank {
            return candidateRank > existingRank
        }
        if candidate.citedLine != existing.citedLine {
            return candidate.citedLine < existing.citedLine
        }
        return candidate.citedEndLine < existing.citedEndLine
    }

    private static func verificationRank(_ verification: WorkflowImpactHit.SourceVerification) -> Int {
        switch verification {
        case .verifiedBoth: return 5
        case .verifiedHead: return 4
        case .verifiedBase: return 3
        case .mappedHead: return 2
        case .mappedBase: return 1
        case .unverified: return 0
        }
    }
}
