import Foundation

/// Deterministic two-sided unified diff parser extracting exact base/head line numbers
/// and contiguous change blocks per hunk.
public enum UnifiedDiffParser {
    /// The files of `diff` in the order it names them, each with its hunks; accepts git and plain unified diffs.
    public static func parse(_ diff: String) -> [UnifiedDiffFile] {
        guard !diff.isEmpty else { return [] }
        let normalized = diff
            .replacingOccurrences(of: "\r\n", with: "\n")
            .replacingOccurrences(of: "\r", with: "\n")
        var rawLines = normalized.components(separatedBy: "\n")
        if normalized.hasSuffix("\n"), rawLines.last == "" {
            rawLines.removeLast()
        }

        var reader = UnifiedDiffReader()
        for line in rawLines {
            reader.read(line)
        }
        return reader.finish()
    }
}

/// The line-by-line state of one parse: the finished files and the file and hunk still being read.
private struct UnifiedDiffReader {
    private var files: [UnifiedDiffFile] = []
    private var currentFile: DiffFileBuilder?
    private var currentHunk: DiffHunkBuilder?

    mutating func read(_ line: String) {
        if line.hasPrefix("diff --git ") {
            flushFile()
            var file = DiffFileBuilder()
            (file.oldPath, file.newPath) = UnifiedDiffParser.parseDiffGitHeader(line)
            currentFile = file
            return
        }
        if readHunkContent(line) { return }
        if line.hasPrefix("@@ "), let range = HunkRange(header: line) {
            startHunk(range, header: line)
            return
        }
        if readExtendedHeader(line) { return }
        readPathHeader(line)
    }

    mutating func finish() -> [UnifiedDiffFile] {
        flushFile()
        return files
    }

    /// Consumes `line` when it belongs to the hunk being read; otherwise ends that hunk and leaves the line to the headers.
    private mutating func readHunkContent(_ line: String) -> Bool {
        guard let hunk = currentHunk else { return false }
        // "\ No newline at end of file" must not break an active change block.
        if line.hasPrefix("\\") { return true }
        // Removed/added lines may start with "--- " or "+++ ": they are file headers only once the hunk expects no more lines.
        let isNextFileHeader = (line.hasPrefix("--- ") || line.hasPrefix("+++ ")) && hunk.isComplete
        if !isNextFileHeader, currentHunk?.append(line) == true { return true }
        // Any other line ends the hunk; a blank one is only a separator.
        flushHunk()
        return line.isEmpty
    }

    private mutating func readExtendedHeader(_ line: String) -> Bool {
        if line.hasPrefix("new file mode ") {
            updateFile { $0.isAdded = true }
        } else if line.hasPrefix("deleted file mode ") {
            updateFile { $0.isDeleted = true }
        } else if line.hasPrefix("rename from ") {
            updateFile { $0.renameFrom(String(line.dropFirst("rename from ".count))) }
        } else if line.hasPrefix("rename to ") {
            updateFile { $0.renameTo(String(line.dropFirst("rename to ".count))) }
        } else {
            return false
        }
        return true
    }

    private mutating func readPathHeader(_ line: String) {
        if line.hasPrefix("--- ") {
            // A plain unified diff has no "diff --git" line: a second "---" header starts the next file.
            if currentFile?.hasStartedBody == true { flushFile() }
            updateFile { $0.applyMinusHeader(line) }
        } else if line.hasPrefix("+++ ") {
            updateFile { $0.applyPlusHeader(line) }
        }
    }

    private mutating func updateFile(_ change: (inout DiffFileBuilder) -> Void) {
        var file = currentFile ?? DiffFileBuilder()
        change(&file)
        currentFile = file
    }

    private mutating func startHunk(_ range: HunkRange, header: String) {
        flushHunk()
        updateFile { _ in }
        currentHunk = DiffHunkBuilder(range: range, header: header)
    }

    private mutating func flushHunk() {
        guard var hunk = currentHunk else { return }
        currentFile?.hunks.append(hunk.finish())
        currentHunk = nil
    }

    private mutating func flushFile() {
        flushHunk()
        if let file = currentFile, file.hasContent {
            files.append(file.build())
        }
        currentFile = nil
    }
}
