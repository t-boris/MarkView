import Foundation

/// Reading a unified diff, with no git, no assistant and no state: the files and ranges a change touches, each file's own
/// part of it, how its lines map onto the file as it is now, and where in a file's X-Ray contents the changes fall.
/// The values it returns are in `ChangeReviewModel.swift`; the Pull request X-Ray (`ChangeReviewStore`) is its caller.
enum ChangeDiff {
    /// The path named by a `--- ` or `+++ ` header line without git's `a/` or `b/`, or nil for `/dev/null`.
    static func headerPath(_ line: Substring, side: String) -> String? {
        let path = String(line.dropFirst(4))
        if path == "/dev/null" { return nil }
        return path.hasPrefix(side) ? String(path.dropFirst(2)) : path
    }

    /// The first new-file line of a `@@ -a,b +c,d @@` header, or nil when it names no new side.
    static func newStart(ofHunk line: Substring) -> Int? {
        guard let plus = line.split(separator: " ").first(where: { $0.hasPrefix("+") }) else { return nil }
        return Int(plus.dropFirst().split(separator: ",").first ?? "0") ?? 0
    }

    /// `diff` cut to `limit` characters for a prompt, saying that it was.
    static func clipped(_ diff: String, to limit: Int) -> String {
        diff.count > limit ? String(diff.prefix(limit)) + "\n[diff truncated]" : diff
    }

    /// Added and removed lines of every file in a unified diff.
    static func lines(_ diff: String) -> [String: (added: String, removed: String)] {
        var out: [String: (added: String, removed: String)] = [:]
        var current: String?
        for line in diff.split(separator: "\n", omittingEmptySubsequences: false) {
            if line.hasPrefix("+++ ") {
                current = headerPath(line, side: "b/")
                if let current, out[current] == nil { out[current] = ("", "") }
            } else if line.hasPrefix("--- ") || line.hasPrefix("diff --git ") {
                continue
            } else if let path = current, line.hasPrefix("+") {
                out[path, default: ("", "")].added += line.dropFirst() + "\n"
            } else if let path = current, line.hasPrefix("-") {
                out[path, default: ("", "")].removed += line.dropFirst() + "\n"
            }
        }
        return out
    }

    /// Parse a unified diff into per-file line counts and touched new-file ranges.
    static func files(_ diff: String) -> [PRFileChange] {
        var reader = FileChangeReader()
        for line in diff.split(separator: "\n", omittingEmptySubsequences: false) { reader.read(line) }
        reader.finishFile()
        return reader.files
    }

    /// What `files` knows while it walks a diff line by line.
    private struct FileChangeReader {
        private(set) var files: [PRFileChange] = []
        private var current: PRFileChange?
        private var newLine = 0
        private var rangeStart: Int?
        private var oldPath: String?

        mutating func read(_ line: Substring) {
            if line.hasPrefix("diff --git ") {
                finishFile()
                current = nil
                oldPath = nil
            } else if line.hasPrefix("--- ") && current == nil {
                oldPath = ChangeDiff.headerPath(line, side: "a/")
            } else if line.hasPrefix("+++ ") && current == nil {
                startFile(line)
            } else if line.hasPrefix("@@") {
                closeRange()
                if let start = ChangeDiff.newStart(ofHunk: line) { newLine = start }
            } else if current != nil {
                count(line)
            }
        }

        mutating func finishFile() {
            closeRange()
            if let file = current { files.append(file) }
        }

        private mutating func startFile(_ line: Substring) {
            if let path = ChangeDiff.headerPath(line, side: "b/") {
                current = PRFileChange(path: path, additions: 0, deletions: 0, ranges: [])
            } else if let oldPath {
                // A removed file: kept, so it shows in the X-Ray and opens as it was.
                current = PRFileChange(path: oldPath, additions: 0, deletions: 0, ranges: [], deleted: true)
            }
        }

        private mutating func count(_ line: Substring) {
            if line.hasPrefix("+") {
                current?.additions += 1
                if rangeStart == nil { rangeStart = newLine }
                newLine += 1
            } else if line.hasPrefix("-") {
                current?.deletions += 1
                if rangeStart == nil { rangeStart = newLine }
            } else {
                closeRange()
                newLine += 1
            }
        }

        /// Ends the run of touched lines on the line before the current one.
        private mutating func closeRange() {
            if let start = rangeStart, current?.deleted != true { current?.ranges.append([start, max(start, newLine - 1)]) }
            rangeStart = nil
        }
    }

    /// Each file's part of a unified diff, keyed by its new path.
    static func split(_ diff: String) -> [String: String] {
        var out: [String: String] = [:]
        var current: String?
        var lines: [Substring] = []
        func flush() { if let current { out[current] = lines.joined(separator: "\n") }; lines = [] }
        for line in diff.split(separator: "\n", omittingEmptySubsequences: false) {
            if line.hasPrefix("diff --git ") {
                flush()
                current = nil
            } else if line.hasPrefix("+++ ") {
                current = headerPath(line, side: "b/") ?? current
            } else if line.hasPrefix("--- ") {
                // A deleted file keeps its old path.
                current = headerPath(line, side: "a/") ?? current
            } else if !isExtendedHeader(line) {
                lines.append(line)
            }
        }
        flush()
        return out
    }

    private static func isExtendedHeader(_ line: Substring) -> Bool {
        line.hasPrefix("index ") || line.hasPrefix("new file") || line.hasPrefix("deleted file") || line.hasPrefix("similarity")
    }

    /// Changed new-file line ranges of a file's diff: runs of added and removed lines
    /// (a removal alone marks the line where the text was).
    static func changedRanges(_ diff: String) -> [[Int]] {
        var ranges: [[Int]] = []
        var newLine = 0
        var run: [Int]?
        func close() { if let r = run { ranges.append(r) }; run = nil }
        for line in diff.split(separator: "\n", omittingEmptySubsequences: false) {
            if line.hasPrefix("@@") {
                close()
                if let start = newStart(ofHunk: line) { newLine = start }
            } else if line.hasPrefix("+") {
                run = [min(run?[0] ?? newLine, newLine), newLine]
                newLine += 1
            } else if line.hasPrefix("-") {
                let at = max(newLine, 1)
                run = [min(run?[0] ?? at, at), max(run?[1] ?? at, at)]
            } else if line.hasPrefix("\\") {
                continue
            } else {
                close()
                newLine += 1
            }
        }
        close()
        return ranges
    }

    /// Items of a file's X-Ray contents with the lines they cover (to the next item).
    static func itemSpans(_ outline: XRayContent.Outline?)
        -> [(part: String, name: String, start: Int, end: Int)] {
        guard let outline else { return [] }
        var items: [(part: String, name: String, start: Int)] = []
        for collection in outline.collections {
            for group in collection.groups {
                for item in group.items { items.append((collection.name, item.name, item.line)) }
            }
        }
        items.sort { $0.start < $1.start }
        return items.enumerated().map { index, item in
            let end = index + 1 < items.count ? max(item.start, items[index + 1].start - 1) : Int.max
            return (item.part, item.name, item.start, end)
        }
    }

    static func part(at line: Int, in spans: [(part: String, name: String, start: Int, end: Int)]) -> String? {
        spans.last { $0.start <= line }?.part
    }

    /// Changed ranges placed in the items they touch; outside any item, "Lines a–b".
    static func changeNotes(hunks: [[Int]],
                                                spans: [(part: String, name: String, start: Int, end: Int)]) -> [PRChangeNote] {
        var notes: [PRChangeNote] = []
        var index: [String: Int] = [:]
        for range in hunks {
            let (a, b) = (range[0], range[1])
            let touched = spans.filter { $0.start <= b && $0.end >= a }
            if touched.isEmpty {
                notes.append(PRChangeNote(part: nil, title: a == b ? "Line \(a)" : "Lines \(a)–\(b)", start: a, end: b))
                continue
            }
            for item in touched {
                let key = item.part + "\u{1}" + item.name
                let start = max(a, item.start), end = min(b, item.end)
                if let i = index[key] {
                    notes[i].start = min(notes[i].start, start)
                    notes[i].end = max(notes[i].end, end)
                } else {
                    index[key] = notes.count
                    notes.append(PRChangeNote(part: item.part, title: item.name, start: start, end: end))
                }
            }
            if notes.count >= 200 { break }
        }
        return notes
    }

    /// A file's diff with new-file line numbers on the left (clipped), for the prompt.
    static func numbered(_ diff: String, maxLines: Int = 1500) -> String {
        var out: [String] = []
        var newLine = 0
        for line in diff.split(separator: "\n", omittingEmptySubsequences: false) {
            if out.count >= maxLines { out.append("… (diff clipped)"); break }
            if line.hasPrefix("@@") {
                if let start = newStart(ofHunk: line) { newLine = start }
                out.append(String(line))
            } else if line.hasPrefix("+") {
                out.append("\(newLine) + " + line.dropFirst()); newLine += 1
            } else if line.hasPrefix("-") {
                out.append("     - " + line.dropFirst())
            } else if !line.hasPrefix("\\") {
                out.append("\(newLine)   " + line.dropFirst()); newLine += 1
            }
        }
        return out.joined(separator: "\n")
    }
}
