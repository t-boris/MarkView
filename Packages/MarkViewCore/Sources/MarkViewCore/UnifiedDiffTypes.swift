import CryptoKit
import Foundation

// MARK: - Revision File Content & Two-Sided Unified Diff

/// Exact UTF-8 file content at a specific revision (base, head, or saved origin).
public struct RevisionFileContent: Equatable, Sendable {
    public let path: String
    public let text: String
    public let sha256: String
    public let lines: [String]

    /// For content whose hash the caller already knows.
    public init(path: String, text: String, sha256: String) {
        self.path = path
        self.text = text
        self.sha256 = sha256
        self.lines = Self.normalizedLines(text)
    }

    /// For text held in memory: the hash is taken from its UTF-8 bytes.
    public init(path: String, text: String) {
        let data = Data(text.utf8)
        self.init(path: path, text: text, sha256: Self.sha256Hex(data))
    }

    /// For bytes read from git or disk; nil when they are not UTF-8 text.
    public init?(path: String, data: Data) {
        guard let text = String(data: data, encoding: .utf8) else { return nil }
        self.init(path: path, text: text, sha256: Self.sha256Hex(data))
    }

    /// The lowercase hex form in which saved workflow citations record a file's hash.
    public static func sha256Hex(_ data: Data) -> String {
        SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined()
    }

    /// Splits on any line ending, so line numbers agree with git whatever the file uses.
    public static func normalizedLines(_ text: String) -> [String] {
        text.replacingOccurrences(of: "\r\n", with: "\n")
            .replacingOccurrences(of: "\r", with: "\n")
            .components(separatedBy: "\n")
    }
}

/// One line inside a unified diff hunk carrying both base (old) and head (new) line numbers.
public struct UnifiedDiffLine: Equatable, Hashable, Sendable {
    /// Which side of the diff a line belongs to: both, the base only or the head only.
    public enum Kind: String, Equatable, Hashable, Sendable {
        case context
        case removed
        case added
    }

    public let kind: Kind
    public let oldLine: Int?
    public let newLine: Int?
    public let text: String

    /// A removed line has no `newLine` and an added one no `oldLine`.
    public init(kind: Kind, oldLine: Int?, newLine: Int?, text: String) {
        self.kind = kind
        self.oldLine = oldLine
        self.newLine = newLine
        self.text = text
    }
}

/// One contiguous run of `-` and/or `+` lines within a unified diff hunk.
public struct UnifiedDiffChangeBlock: Equatable, Hashable, Sendable {
    /// 1-based base-file line range of removed lines, or nil for a pure addition.
    public let deletedBaseLines: ClosedRange<Int>?
    /// 1-based head-file line range of added lines, or nil for a pure deletion.
    public let addedHeadLines: ClosedRange<Int>?
    /// Last unchanged base line immediately preceding this block (0 if at start of file).
    public let prevOldLine: Int
    /// First unchanged base line immediately following this block (`Int.max` if at end of file).
    public let nextOldLine: Int
    /// Last unchanged head line immediately preceding this block (0 if at start of file).
    public let prevNewLine: Int
    /// First unchanged head line immediately following this block (`Int.max` if at end of file).
    public let nextNewLine: Int
    /// The `@@ ... @@` header of the enclosing hunk.
    public let hunkHeader: String

    /// The lines a block changes on each side; one side is nil for a pure addition or deletion.
    public struct ChangedLines: Equatable, Hashable, Sendable {
        let deletedBase: ClosedRange<Int>?
        let addedHead: ClosedRange<Int>?

        /// `deletedBase` is numbered in the base file, `addedHead` in the head file.
        public init(deletedBase: ClosedRange<Int>?, addedHead: ClosedRange<Int>?) {
            self.deletedBase = deletedBase
            self.addedHead = addedHead
        }
    }

    /// The unchanged lines that surround a block on one side of the diff.
    public struct Neighbors: Equatable, Hashable, Sendable {
        let previous: Int
        let next: Int

        /// `previous` is 0 at the start of the file, `next` is `Int.max` at its end.
        public init(previous: Int, next: Int) {
            self.previous = previous
            self.next = next
        }
    }

    /// A block of the hunk `hunkHeader`, placed between its unchanged neighbors on the base and head sides.
    public init(changed: ChangedLines, base: Neighbors, head: Neighbors, hunkHeader: String) {
        self.deletedBaseLines = changed.deletedBase
        self.addedHeadLines = changed.addedHead
        self.prevOldLine = base.previous
        self.nextOldLine = base.next
        self.prevNewLine = head.previous
        self.nextNewLine = head.next
        self.hunkHeader = hunkHeader
    }

    /// Head-side start line for diff navigation (anchor when pure deletion).
    public var headAnchorLine: Int {
        addedHeadLines?.lowerBound ?? max(prevNewLine, 1)
    }

    /// Head-side end line for diff navigation (anchor when pure deletion).
    public var headAnchorEndLine: Int {
        addedHeadLines?.upperBound ?? max(prevNewLine, 1)
    }

    /// Returns true if this change block overlaps `baseRange` on the base revision
    /// (deleted lines overlap `baseRange`, OR a pure insertion occurs strictly between two lines of `baseRange`).
    public func overlapsBaseRange(_ baseRange: ClosedRange<Int>) -> Bool {
        if let deleted = deletedBaseLines, deleted.overlaps(baseRange) {
            return true
        }
        if deletedBaseLines == nil, addedHeadLines != nil {
            // Pure insertion strictly inside baseRange (between two lines of the cited range).
            if prevOldLine >= baseRange.lowerBound && nextOldLine <= baseRange.upperBound {
                return true
            }
        }
        return false
    }

    /// Returns true if this change block overlaps `headRange` on the head revision
    /// (added lines overlap `headRange`, OR a pure deletion occurred strictly between two lines of `headRange`).
    public func overlapsHeadRange(_ headRange: ClosedRange<Int>) -> Bool {
        if let added = addedHeadLines, added.overlaps(headRange) {
            return true
        }
        if addedHeadLines == nil, deletedBaseLines != nil {
            // Pure deletion strictly inside headRange (between two surviving lines of the cited range).
            if prevNewLine >= headRange.lowerBound && nextNewLine <= headRange.upperBound {
                return true
            }
        }
        return false
    }
}

/// One hunk (`@@ -a,b +c,d @@`) of a unified diff file.
public struct UnifiedDiffHunk: Equatable, Hashable, Sendable {
    public let oldStart: Int
    public let oldCount: Int
    public let newStart: Int
    public let newCount: Int
    public let header: String
    public let lines: [UnifiedDiffLine]
    public let changeBlocks: [UnifiedDiffChangeBlock]

    /// The lines a hunk covers on one side: the `start,count` pair of its header.
    public struct Span: Equatable, Hashable, Sendable {
        let start: Int
        let count: Int

        /// `start` is 1-based; `count` is 0 when the side has no lines.
        public init(start: Int, count: Int) {
            self.start = start
            self.count = count
        }
    }

    /// A parsed hunk: what its header covers on both sides, its lines and the change blocks among them.
    public init(old: Span, new: Span, header: String, lines: [UnifiedDiffLine], changeBlocks: [UnifiedDiffChangeBlock]) {
        self.oldStart = old.start
        self.oldCount = old.count
        self.newStart = new.start
        self.newCount = new.count
        self.header = header
        self.lines = lines
        self.changeBlocks = changeBlocks
    }
}

/// One file entry parsed from a unified diff with both old and new paths and hunks.
public struct UnifiedDiffFile: Equatable, Hashable, Sendable {
    public let oldPath: String?
    public let newPath: String?
    public let isDeleted: Bool
    public let isAdded: Bool
    public let isRenamed: Bool
    public let hunks: [UnifiedDiffHunk]

    /// What happened to the file as a whole; all false for a plain modification.
    public struct Change: Equatable, Hashable, Sendable {
        let isDeleted: Bool
        let isAdded: Bool
        let isRenamed: Bool

        /// The flags read from the file's diff headers.
        public init(isDeleted: Bool = false, isAdded: Bool = false, isRenamed: Bool = false) {
            self.isDeleted = isDeleted
            self.isAdded = isAdded
            self.isRenamed = isRenamed
        }
    }

    /// A file of the diff; `oldPath` is nil for an added file and `newPath` for a deleted one.
    public init(oldPath: String?, newPath: String?, change: Change, hunks: [UnifiedDiffHunk]) {
        self.oldPath = oldPath
        self.newPath = newPath
        self.isDeleted = change.isDeleted
        self.isAdded = change.isAdded
        self.isRenamed = change.isRenamed
        self.hunks = hunks
    }

    /// Canonical display/navigation path (new path for modified/added/renamed files, old path for deleted files).
    public var path: String {
        newPath ?? oldPath ?? ""
    }
}
