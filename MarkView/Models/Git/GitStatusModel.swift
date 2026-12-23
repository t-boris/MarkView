import Foundation

/// What Git says about one path. Foundation only, so the parser can be checked on its own
/// (`tools/tests/git-status-tests.sh`).
enum GitFileState: String, CaseIterable {
    case modified, added, deleted, renamed, copied, typeChanged, conflicted, untracked, ignored, tracked

    /// One-letter badge, as the file tree writes it (untracked is U, a conflict is !).
    var letter: String { Self.labels[self]?.letter ?? "" }

    var title: String { Self.labels[self]?.title ?? rawValue }

    private static let labels: [GitFileState: (letter: String, title: String)] = [
        .modified: ("M", "Modified"),
        .added: ("A", "Added"),
        .deleted: ("D", "Deleted"),
        .renamed: ("R", "Renamed"),
        .copied: ("C", "Copied"),
        .typeChanged: ("T", "Type changed"),
        .conflicted: ("!", "Conflict"),
        .untracked: ("U", "Untracked"),
        .ignored: ("I", "Ignored"),
        .tracked: ("·", "Tracked, unchanged"),
    ]

    /// `X` or `Y` of a porcelain entry ("." = unchanged).
    init?(code: Character) {
        switch code {
        case "M": self = .modified
        case "A": self = .added
        case "D": self = .deleted
        case "R": self = .renamed
        case "C": self = .copied
        case "T": self = .typeChanged
        case "U": self = .conflicted
        default: return nil
        }
    }
}

/// The groups of the Git tab.
enum GitStatusGroup: String, CaseIterable, Identifiable {
    case conflicts = "Conflicts"
    case staged = "Staged"
    case changes = "Changes"
    case untracked = "Untracked"
    case ignored = "Ignored"
    case tracked = "Tracked"

    var id: String { rawValue }
}

/// How the file tree decorates a path.
struct GitDecoration: Equatable {
    var state: GitFileState?
    /// Everything changed in the file is staged.
    var staged = false
    /// For a folder: how many changed files it holds.
    var inside = 0
    /// Tooltip.
    var detail = ""
}

/// One path of the working tree. A path changed in the index and again in the work tree has both
/// states and appears under Staged and under Changes.
struct GitStatusEntry: Identifiable, Hashable {
    var id: String { path }
    let path: String
    /// Where a rename or copy comes from.
    var origin: String?
    /// State in the index (staged), if any.
    var index: GitFileState?
    /// State in the work tree (not staged), if any.
    var worktree: GitFileState?
    /// Untracked, ignored or in conflict; `index`/`worktree` are nil for the first two.
    var special: GitFileState?

    var isConflict: Bool { special == .conflicted }

    /// The one state a row shows: a conflict, else the work tree's change, else the staged one.
    var displayState: GitFileState? { special ?? worktree ?? index }

    /// "Modified, not staged" / "Added, staged" / "Modified in the index and again in the work tree".
    var explanation: String {
        if let special { return special.title }
        switch (index, worktree) {
        case let (i?, w?): return "\(i.title) and staged, then \(w.title.lowercased()) again"
        case let (i?, nil): return "\(i.title), staged"
        case let (nil, w?): return "\(w.title), not staged"
        default: return ""
        }
    }
    var isDirectory: Bool { path.hasSuffix("/") }

    func state(in group: GitStatusGroup) -> GitFileState? {
        switch group {
        case .conflicts: return special == .conflicted ? .conflicted : nil
        case .staged: return index
        case .changes: return worktree
        case .untracked: return special == .untracked ? .untracked : nil
        case .ignored: return special == .ignored ? .ignored : nil
        case .tracked: return nil
        }
    }
}

/// The parsed state of a repository (`git status --porcelain=v2 -z --branch`).
struct GitRepoStatus: Equatable, Sendable {
    var head = ""
    var upstream: String?
    var ahead = 0
    var behind = 0
    var entries: [GitStatusEntry] = [] { didSet { index() } }

    static let empty = GitRepoStatus()

    // Lookups for the file tree, rebuilt whenever the entries change.
    private var byPath: [String: GitStatusEntry] = [:]
    private var inside: [String: (state: GitFileState, count: Int)] = [:]
    private var ignoredDirectories: [String] = []

    static func == (a: GitRepoStatus, b: GitRepoStatus) -> Bool {
        a.head == b.head && a.upstream == b.upstream && a.ahead == b.ahead && a.behind == b.behind && a.entries == b.entries
    }

    /// Strongest state first, for a folder that holds several.
    private static let urgency: [GitFileState] = [.conflicted, .deleted, .modified, .typeChanged, .renamed, .copied, .added, .untracked]

    private mutating func index() {
        byPath = [:]; inside = [:]; ignoredDirectories = []
        for entry in entries {
            if entry.special == .ignored {
                if entry.isDirectory { ignoredDirectories.append(entry.path) } else { byPath[entry.path] = entry }
                continue
            }
            byPath[entry.path] = entry
            guard let state = entry.displayState else { continue }
            var parts = entry.path.split(separator: "/").dropLast()
            while !parts.isEmpty {
                let folder = parts.joined(separator: "/")
                let known = inside[folder]
                let stronger = known.map { (Self.urgency.firstIndex(of: state) ?? 99) < (Self.urgency.firstIndex(of: $0.state) ?? 99) } ?? true
                inside[folder] = (stronger ? state : known!.state, (known?.count ?? 0) + 1)
                parts = parts.dropLast()
            }
        }
    }

    /// What the file tree shows for a file or folder (`path` relative to the repository, no trailing slash).
    func decoration(of path: String, isDirectory: Bool) -> GitDecoration {
        let ignored = byPath[path]?.special == .ignored || byPath[path + "/"]?.special == .ignored
            || ignoredDirectories.contains { $0 == path + "/" || path.hasPrefix($0) }
        if ignored { return GitDecoration(state: .ignored, staged: false, inside: 0, detail: "Ignored by Git") }
        if isDirectory {
            guard let summary = inside[path] else { return GitDecoration() }
            return GitDecoration(state: summary.state, staged: false, inside: summary.count,
                                 detail: "\(summary.count) changed file\(summary.count == 1 ? "" : "s") inside")
        }
        guard let entry = byPath[path], let state = entry.displayState else { return GitDecoration() }
        return GitDecoration(state: state, staged: entry.index != nil && entry.worktree == nil && entry.special == nil, inside: 0, detail: entry.explanation)
    }

    func entries(in group: GitStatusGroup) -> [GitStatusEntry] {
        entries.filter { $0.state(in: group) != nil }
    }

    func count(_ group: GitStatusGroup) -> Int { entries(in: group).count }

    /// Paths with a change, a conflict or no tracking (everything but ignored).
    var changedPaths: Set<String> {
        Set(entries.filter { $0.special != .ignored }.map(\.path))
    }

    /// Parse the output of `git status --porcelain=v2 -z --branch [--ignored]`.
    static func parse(_ output: String) -> GitRepoStatus {
        var status = GitRepoStatus()
        var collected: [GitStatusEntry] = []
        var records = output.split(separator: "\0", omittingEmptySubsequences: true).map(String.init).makeIterator()
        while let record = records.next() {
            if record.hasPrefix("# ") {
                status.readHeader(record.dropFirst(2))
            } else if let entry = entry(from: record, following: &records) {
                collected.append(entry)
            }
        }
        status.entries = collected
        return status
    }

    /// A `# branch.…` line.
    private mutating func readHeader(_ header: Substring) {
        let parts = header.split(separator: " ", maxSplits: 1).map(String.init)
        guard parts.count == 2 else { return }
        switch parts[0] {
        case "branch.head": head = parts[1]
        case "branch.upstream": upstream = parts[1]
        case "branch.ab": readAheadBehind(parts[1])
        default: break
        }
    }

    private mutating func readAheadBehind(_ counts: String) {
        for word in counts.split(separator: " ") {
            if word.hasPrefix("+") { ahead = Int(word.dropFirst()) ?? 0 }
            if word.hasPrefix("-") { behind = Int(word.dropFirst()) ?? 0 }
        }
    }

    /// The entry one record describes. A rename's record is followed by its original path, which is taken from `records`.
    private static func entry(from record: String, following records: inout IndexingIterator<[String]>) -> GitStatusEntry? {
        switch record.first {
        case "1":
            return changedEntry(record, pathField: 8).flatMap(listed)
        case "2":
            guard var entry = changedEntry(record, pathField: 9) else { return nil }
            entry.origin = records.next()
            return listed(entry)
        case "u":
            return conflictedEntry(record)
        case "?":
            return unlistedEntry(record, as: .untracked)
        case "!":
            return unlistedEntry(record, as: .ignored)
        default:
            return nil
        }
    }

    /// 1 XY sub mH mI mW hH hI path        2 XY sub mH mI mW hH hI Xscore path <NUL> origPath
    private static func changedEntry(_ record: String, pathField: Int) -> GitStatusEntry? {
        let fields = record.split(separator: " ", maxSplits: pathField, omittingEmptySubsequences: false)
        guard fields.count == pathField + 1, fields[1].count == 2 else { return nil }
        let xy = Array(fields[1])
        var entry = GitStatusEntry(path: String(fields[pathField]))
        entry.index = GitFileState(code: xy[0])
        entry.worktree = GitFileState(code: xy[1])
        return entry
    }

    /// A changed record counts only when it names a change.
    private static func listed(_ entry: GitStatusEntry) -> GitStatusEntry? {
        entry.index != nil || entry.worktree != nil ? entry : nil
    }

    /// u XY sub m1 m2 m3 mW h1 h2 h3 path
    private static func conflictedEntry(_ record: String) -> GitStatusEntry? {
        let fields = record.split(separator: " ", maxSplits: 10, omittingEmptySubsequences: false)
        guard fields.count == 11 else { return nil }
        var entry = GitStatusEntry(path: String(fields[10]))
        entry.special = .conflicted
        return entry
    }

    /// An untracked or ignored path: the mark, a space, the path.
    private static func unlistedEntry(_ record: String, as state: GitFileState) -> GitStatusEntry? {
        guard record.count > 2 else { return nil }
        var entry = GitStatusEntry(path: String(record.dropFirst(2)))
        entry.special = state
        return entry
    }

    /// Tracked files without any change: `git ls-files -z` minus the changed paths.
    static func cleanTracked(lsFiles: String, changed: Set<String>) -> [String] {
        lsFiles.split(separator: "\0", omittingEmptySubsequences: true).map(String.init).filter { !changed.contains($0) }
    }
}

/// One working copy of a repository (`git worktree list --porcelain`): the main checkout or a linked
/// worktree. Agents often work in a linked worktree on a branch of their own, so the folder MarkView has
/// open can stay on another branch than the work that is going on.
struct GitWorktree: Identifiable, Equatable {
    var path: String
    /// Short branch name; nil on a detached HEAD or a bare repository.
    var branch: String?
    var isDetached = false
    var isBare = false
    /// Filled in by the caller: number of changed paths (nil = not looked at).
    var changes: Int?
    var id: String { path }

    var folderName: String { (path as NSString).lastPathComponent }
    /// What to show as the branch.
    var branchLabel: String { branch ?? (isDetached ? "detached HEAD" : "bare") }

    static func parse(_ porcelain: String) -> [GitWorktree] {
        var result: [GitWorktree] = []
        var current: GitWorktree?
        for line in porcelain.components(separatedBy: "\n") {
            if line.hasPrefix("worktree ") {
                if let current { result.append(current) }
                current = GitWorktree(path: String(line.dropFirst("worktree ".count)))
            } else if line.hasPrefix("branch ") {
                let ref = String(line.dropFirst("branch ".count))
                current?.branch = ref.hasPrefix("refs/heads/") ? String(ref.dropFirst("refs/heads/".count)) : ref
            } else if line == "detached" {
                current?.isDetached = true
            } else if line == "bare" {
                current?.isBare = true
            }
        }
        if let current { result.append(current) }
        return result
    }
}
