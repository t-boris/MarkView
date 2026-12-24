import Foundation

/// The state of reading a unified diff line by line, for `AuditChange.parse`.
struct DiffReader {
    private var files: [AuditChange.DiffFile] = []
    private var current: AuditChange.DiffFile?
    private var oldPath = ""
    /// Lines of the open hunk that are still to come, removed and added.
    private var pendingOld = 0, pendingNew = 0

    mutating func read(_ line: Substring) {
        if consumeHunkLine(line) { return }
        if line.hasPrefix("diff --git ") {
            openFile()
        } else if line.hasPrefix("new file mode") {
            current?.status = .added
        } else if line.hasPrefix("deleted file mode") {
            current?.status = .deleted
        } else if line.hasPrefix("--- ") {
            oldPath = Self.path(String(line.dropFirst(4)), prefix: "a/")
        } else if line.hasPrefix("+++ ") {
            let new = Self.path(String(line.dropFirst(4)), prefix: "b/")
            current?.path = new.isEmpty ? oldPath : new
        } else if line.hasPrefix("@@ ") {
            openHunk(line)
        }
    }

    mutating func finish() -> [AuditChange.DiffFile] {
        closeFile()
        return files
    }

    /// True for a line of the open hunk's body, which is never a header. Any other line ends the hunk.
    private mutating func consumeHunkLine(_ line: Substring) -> Bool {
        if pendingOld > 0, line.hasPrefix("-") { pendingOld -= 1; return true }
        if pendingNew > 0, line.hasPrefix("+") { pendingNew -= 1; return true }
        if line.hasPrefix("\\") { return true } // "\ No newline at end of file"
        pendingOld = 0
        pendingNew = 0
        return false
    }

    private mutating func openFile() {
        closeFile()
        current = AuditChange.DiffFile(path: "", status: .modified, ranges: [], added: 0, removed: 0)
        oldPath = ""
    }

    private mutating func closeFile() {
        if let file = current, !file.path.isEmpty { files.append(file) }
        current = nil
    }

    private mutating func openHunk(_ line: Substring) {
        guard let hunk = Self.hunk(line) else { return }
        pendingOld = hunk.oldCount
        pendingNew = hunk.newCount
        current?.added += hunk.newCount
        current?.removed += hunk.oldCount
        let first = max(1, hunk.newStart)
        current?.ranges.append(first...(hunk.newCount > 0 ? hunk.newStart + hunk.newCount - 1 : first))
    }

    /// The path of a `---` or `+++` line, or "" for `/dev/null`. git ends a path that holds a space with a tab.
    private static func path(_ text: String, prefix: String) -> String {
        var text = text
        if text.hasSuffix("\t") { text.removeLast() }
        if text == "/dev/null" { return "" }
        return text.hasPrefix(prefix) ? String(text.dropFirst(prefix.count)) : text
    }

    /// `@@ -12,3 +14,5 @@`; a count left out is 1.
    private static func hunk(_ line: Substring) -> (oldCount: Int, newStart: Int, newCount: Int)? {
        let parts = line.split(separator: " ")
        guard parts.count >= 3, parts[1].hasPrefix("-"), parts[2].hasPrefix("+") else { return nil }
        func numbers(_ part: Substring) -> (start: Int, count: Int)? {
            let values = part.dropFirst().split(separator: ",")
            guard let first = values.first, let start = Int(first) else { return nil }
            return (start, values.count > 1 ? Int(values[1]) ?? 1 : 1)
        }
        guard let old = numbers(parts[1]), let new = numbers(parts[2]) else { return nil }
        return (old.count, new.start, new.count)
    }
}
