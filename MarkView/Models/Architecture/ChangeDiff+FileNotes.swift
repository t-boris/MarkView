import Foundation

/// How a diff's lines map onto a file as it is now, and what the code viewer shows of the change inside it.
extension ChangeDiff {
    /// New-file line numbers of a diff → lines of the file as it is now, matched by
    /// content (longest common subsequence over the diff's new-side lines).
    struct LineMap {
        let inSync: Bool
        private let mapped: [Int: Int]
        private let known: [Int]   // sorted diff positions that were matched

        init(inSync: Bool, mapped: [Int: Int]) {
            self.inSync = inSync
            self.mapped = mapped
            self.known = mapped.keys.sorted()
        }

        /// The current line for a diff line: its match, else shifted like the nearest match.
        func line(_ position: Int) -> Int {
            if inSync { return position }
            if let exact = mapped[position] { return exact }
            guard !known.isEmpty else { return position }
            var low = 0, high = known.count - 1
            while low < high {
                let mid = (low + high + 1) / 2
                if known[mid] <= position { low = mid } else { high = mid - 1 }
            }
            let anchor = known[low] <= position ? known[low] : known[0]
            return max(1, position + ((mapped[anchor] ?? anchor) - anchor))
        }

        func exists(_ position: Int) -> Bool { inSync || mapped[position] != nil }
    }

    /// A line of the diff's new side (context or added) and its new-file position.
    private typealias SideLine = (position: Int, text: Substring)

    static func lineMap(diff: String, current: String) -> LineMap {
        let side = newSide(of: diff)
        let lines = current.editorLines
        func same(_ a: Substring, _ b: Substring) -> Bool {
            a.trimmingCharacters(in: .whitespaces) == b.trimmingCharacters(in: .whitespaces)
        }
        if side.allSatisfy({ $0.position >= 1 && $0.position <= lines.count && same(lines[$0.position - 1], $0.text) }) {
            return LineMap(inSync: true, mapped: [:])
        }
        let n = side.count, m = lines.count
        guard n > 0, m > 0, n * m <= 8_000_000 else { return LineMap(inSync: false, mapped: [:]) }
        let pairs = commonSubsequence(side.map { $0.text.trimmingCharacters(in: .whitespaces) },
                                      lines.map { $0.trimmingCharacters(in: .whitespaces) })
        var mapped: [Int: Int] = [:]
        for (i, j) in pairs { mapped[side[i].position] = j + 1 }
        return LineMap(inSync: false, mapped: mapped)
    }

    private static func newSide(of diff: String) -> [SideLine] {
        var side: [SideLine] = []
        var newLine = 0
        for line in diff.split(separator: "\n", omittingEmptySubsequences: false) {
            if line.hasPrefix("@@") {
                if let start = newStart(ofHunk: line) { newLine = start }
            } else if line.hasPrefix("+") || line.hasPrefix(" ") {
                side.append((newLine, line.dropFirst()))
                newLine += 1
            }
        }
        return side
    }

    /// Index pairs of a longest common subsequence of two non-empty lists, in order.
    private static func commonSubsequence(_ a: [String], _ b: [String]) -> [(Int, Int)] {
        let n = a.count, m = b.count
        // LCS table (suffix lengths), then walk it forward.
        var table = [UInt16](repeating: 0, count: (n + 1) * (m + 1))
        let width = m + 1
        for i in stride(from: n - 1, through: 0, by: -1) {
            for j in stride(from: m - 1, through: 0, by: -1) {
                table[i * width + j] = a[i] == b[j]
                    ? table[(i + 1) * width + j + 1] &+ 1
                    : max(table[(i + 1) * width + j], table[i * width + j + 1])
            }
        }
        var pairs: [(Int, Int)] = []
        var i = 0, j = 0
        while i < n && j < m {
            if a[i] == b[j] {
                pairs.append((i, j))
                i += 1; j += 1
            } else if table[(i + 1) * width + j] >= table[i * width + j + 1] {
                i += 1
            } else {
                j += 1
            }
        }
        return pairs
    }

    /// What the code viewer shows of a change inside `file`: its logical changes placed at their current lines, the lines still
    /// added, the points where text was removed, and whether the file moved on since the diff was read (`remapped`). `overlay`
    /// carries the notes (see `ChangeReviewStore.withChangeNotes`); `focus` is set for a file opened from the Pull request X-Ray.
    static func fileNotes(overlay: PROverlay, file: PRFileChange, diff: String, content: String, focus: Bool) -> PRFileNotes {
        if file.deleted == true {
            return deletedFileNotes(overlay: overlay, file: file, diff: diff, content: content, focus: focus)
        }
        let map = ChangeDiff.lineMap(diff: diff, current: content)
        let walk = DiffWalk(diff)
        let changes = (file.changes ?? []).map { note -> PRFileNotes.Change in
            let own = walk.lines.filter { $0.position >= note.start && $0.position <= note.end }.map(\.text)
            let start = map.line(note.start)
            return PRFileNotes.Change(title: note.title, start: start, end: max(start, map.line(note.end)),
                                      kind: note.kind, why: note.why, diff: Array(own.prefix(60)))
        }
        return PRFileNotes(title: overlay.source.title, summary: file.changeSummary, explaining: file.explaining == true,
                           explained: file.changeSummary != nil, additions: file.additions, deletions: file.deletions,
                           changes: changes, added: currentRanges(of: walk.added, in: map),
                           removed: walk.removed.map { [map.line($0[0]), $0[1]] },
                           focus: focus, remapped: !map.inSync,
                           diffKey: String(ContentHash.of(diff).prefix(12)), reviewOutdated: overlay.reviewOutdated == true,
                           deletedLines: nil)
    }

    private static func deletedFileNotes(overlay: PROverlay, file: PRFileChange, diff: String, content: String,
                                         focus: Bool) -> PRFileNotes {
        // The whole file goes: every change is about the old text, from its first line.
        let lines = diff.split(separator: "\n", omittingEmptySubsequences: false)
        let body = lines.drop { !$0.hasPrefix("@@") }   // skip the file header ("--- a/…")
        let removedLines = body.filter { $0.hasPrefix("-") }.map(String.init)
        let count = max(content.editorLines.count, 1)
        let changes = (file.changes ?? []).map {
            PRFileNotes.Change(title: $0.title, start: 1, end: count, kind: $0.kind ?? "removed", why: $0.why,
                               diff: Array(removedLines.prefix(60)))
        }
        return PRFileNotes(title: overlay.source.title, summary: file.changeSummary, explaining: file.explaining == true,
                           explained: file.changeSummary != nil, additions: 0, deletions: file.deletions,
                           changes: changes, added: [], removed: [], focus: focus,
                           remapped: false, diffKey: String(ContentHash.of(diff).prefix(12)),
                           reviewOutdated: overlay.reviewOutdated == true, deletedLines: count)
    }

    /// One walk over a file's diff: added runs, removal points, and each line's new-file position.
    private struct DiffWalk {
        private(set) var added: [[Int]] = []
        /// [position, count] of each run of removed lines.
        private(set) var removed: [[Int]] = []
        private(set) var lines: [(position: Int, text: String)] = []
        private var newLine = 0

        init(_ diff: String) {
            for line in diff.split(separator: "\n", omittingEmptySubsequences: false) { read(line) }
        }

        private mutating func read(_ line: Substring) {
            if line.hasPrefix("@@") {
                if let start = ChangeDiff.newStart(ofHunk: line) { newLine = start }
            } else if line.hasPrefix("+") {
                if let last = added.last, last[1] == newLine - 1 { added[added.count - 1][1] = newLine } else { added.append([newLine, newLine]) }
                lines.append((newLine, String(line)))
                newLine += 1
            } else if line.hasPrefix("-") {
                let at = max(newLine, 1)
                if let last = removed.last, last[0] == at { removed[removed.count - 1][1] += 1 } else { removed.append([at, 1]) }
                lines.append((at, String(line)))
            } else if !line.hasPrefix("\\") {
                newLine += 1
            }
        }
    }

    /// Added lines still in the file, as ranges at their current lines.
    private static func currentRanges(of added: [[Int]], in map: LineMap) -> [[Int]] {
        var current: [[Int]] = []
        for range in added {
            for position in range[0]...range[1] where map.exists(position) {
                let line = map.line(position)
                if let last = current.last, last[1] == line - 1 { current[current.count - 1][1] = line } else { current.append([line, line]) }
            }
        }
        return current
    }
}
