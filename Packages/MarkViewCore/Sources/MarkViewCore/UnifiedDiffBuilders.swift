import Foundation

/// A file of a unified diff while its headers and hunks are still being read.
struct DiffFileBuilder {
    var oldPath: String?
    var newPath: String?
    var isDeleted = false
    var isAdded = false
    var isRenamed = false
    var hunks: [UnifiedDiffHunk] = []
    private var sawMinusHeader = false
    private var sawPlusHeader = false

    var hasContent: Bool {
        oldPath != nil || newPath != nil || !hunks.isEmpty || isAdded || isDeleted || isRenamed
    }

    /// Whether the path headers or hunks of this file have been read already.
    var hasStartedBody: Bool { sawMinusHeader || sawPlusHeader || !hunks.isEmpty }

    mutating func renameFrom(_ rawPath: String) {
        oldPath = UnifiedDiffParser.unquoteGitPath(rawPath)
        isRenamed = true
    }

    mutating func renameTo(_ rawPath: String) {
        newPath = UnifiedDiffParser.unquoteGitPath(rawPath)
        isRenamed = true
    }

    mutating func applyMinusHeader(_ line: String) {
        sawMinusHeader = true
        oldPath = UnifiedDiffParser.parseUnifiedHeaderPath(String(line.dropFirst("--- ".count)), prefixToStrip: "a/")
        if oldPath == nil { isAdded = true }
    }

    mutating func applyPlusHeader(_ line: String) {
        sawPlusHeader = true
        newPath = UnifiedDiffParser.parseUnifiedHeaderPath(String(line.dropFirst("+++ ".count)), prefixToStrip: "b/")
        if newPath == nil { isDeleted = true }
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
            change: UnifiedDiffFile.Change(isDeleted: isDeleted, isAdded: isAdded, isRenamed: finalRenamed),
            hunks: hunks
        )
    }
}

/// The line numbers a hunk header (`@@ -a,b +c,d @@`) declares.
struct HunkRange {
    let oldStart: Int
    let oldCount: Int
    let newStart: Int
    let newCount: Int

    init?(header line: String) {
        guard line.hasPrefix("@@ -") else { return nil }
        let afterOpen = line.index(line.startIndex, offsetBy: 3)
        guard let closeRange = line.range(of: " @@", range: afterOpen..<line.endIndex) else { return nil }
        let spec = line[afterOpen..<closeRange.lowerBound].trimmingCharacters(in: .whitespaces)
        let parts = spec.split(whereSeparator: { $0 == " " || $0 == "\t" })
        guard parts.count >= 2, parts[0].hasPrefix("-"), parts[1].hasPrefix("+") else { return nil }
        guard let old = Self.parseToken(parts[0].dropFirst()),
              let new = Self.parseToken(parts[1].dropFirst()) else {
            return nil
        }
        (oldStart, oldCount) = old
        (newStart, newCount) = new
    }

    private static func parseToken(_ token: Substring) -> (start: Int, count: Int)? {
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
}

/// A hunk while its lines are read: numbers each line on both sides and groups adjacent edits into change blocks.
struct DiffHunkBuilder {
    /// The run of removed and added lines since the last context line.
    private struct OpenBlock {
        let prevOldLine: Int
        let prevNewLine: Int
        var deleted: ClosedRange<Int>?
        var added: ClosedRange<Int>?
    }

    private let range: HunkRange
    private let header: String
    private var oldRemaining: Int
    private var newRemaining: Int
    private var currentOld: Int
    private var currentNew: Int
    private var lines: [UnifiedDiffLine] = []
    private var changeBlocks: [UnifiedDiffChangeBlock] = []
    private var openBlock: OpenBlock?

    init(range: HunkRange, header: String) {
        self.range = range
        self.header = header
        oldRemaining = range.oldCount
        newRemaining = range.newCount
        // When a side has count 0 (e.g. @@ -0,0 +1,5 @@ or -U0 pure insertion @@ -14,0 +15,2 @@),
        // git reports the preceding line number as start, so the next line on that side is start + 1.
        currentOld = range.oldCount == 0 ? (range.oldStart + 1) : range.oldStart
        currentNew = range.newCount == 0 ? (range.newStart + 1) : range.newStart
    }

    /// Whether both sides have all the lines the header declared.
    var isComplete: Bool { oldRemaining == 0 && newRemaining == 0 }

    /// Adds a line of hunk content; false when `line` is not one.
    mutating func append(_ line: String) -> Bool {
        if line.hasPrefix(" ") {
            appendContext(String(line.dropFirst()))
        } else if line.hasPrefix("-") {
            appendRemoved(String(line.dropFirst()))
        } else if line.hasPrefix("+") {
            appendAdded(String(line.dropFirst()))
        } else if line.isEmpty && oldRemaining > 0 && newRemaining > 0 {
            appendContext("")
        } else {
            return false
        }
        return true
    }

    mutating func finish() -> UnifiedDiffHunk {
        closeOpenBlock()
        return UnifiedDiffHunk(
            old: UnifiedDiffHunk.Span(start: range.oldStart, count: range.oldCount),
            new: UnifiedDiffHunk.Span(start: range.newStart, count: range.newCount),
            header: header,
            lines: lines,
            changeBlocks: changeBlocks
        )
    }

    private mutating func appendContext(_ text: String) {
        closeOpenBlock()
        lines.append(UnifiedDiffLine(kind: .context, oldLine: currentOld, newLine: currentNew, text: text))
        currentOld += 1
        currentNew += 1
        if oldRemaining > 0 { oldRemaining -= 1 }
        if newRemaining > 0 { newRemaining -= 1 }
    }

    private mutating func appendRemoved(_ text: String) {
        var block = openBlock ?? newBlock()
        block.deleted = (block.deleted?.lowerBound ?? currentOld)...currentOld
        openBlock = block
        lines.append(UnifiedDiffLine(kind: .removed, oldLine: currentOld, newLine: nil, text: text))
        currentOld += 1
        if oldRemaining > 0 { oldRemaining -= 1 }
    }

    private mutating func appendAdded(_ text: String) {
        var block = openBlock ?? newBlock()
        block.added = (block.added?.lowerBound ?? currentNew)...currentNew
        openBlock = block
        lines.append(UnifiedDiffLine(kind: .added, oldLine: nil, newLine: currentNew, text: text))
        currentNew += 1
        if newRemaining > 0 { newRemaining -= 1 }
    }

    private func newBlock() -> OpenBlock {
        OpenBlock(prevOldLine: currentOld - 1, prevNewLine: currentNew - 1)
    }

    private mutating func closeOpenBlock() {
        guard let block = openBlock else { return }
        changeBlocks.append(
            UnifiedDiffChangeBlock(
                changed: UnifiedDiffChangeBlock.ChangedLines(deletedBase: block.deleted, addedHead: block.added),
                base: UnifiedDiffChangeBlock.Neighbors(previous: block.prevOldLine, next: currentOld),
                head: UnifiedDiffChangeBlock.Neighbors(previous: block.prevNewLine, next: currentNew),
                hunkHeader: header
            )
        )
        openBlock = nil
    }
}
