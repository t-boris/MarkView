// Archive Closed Issues (issue #597, docs/features/archive-closed-issues):
// - Local per-project archive membership for closed features and bugs, independent of lifecycle status.
// - Features are keyed by slug (`feature:<slug>`) and bugs by project-relative Markdown path
//   (`bug:<relativePath>`) so duplicate displayed bug IDs stay independent and record files are never modified.
// - Bulk selection in Current supports Select All (all closed features and bugs matching current search and filters)
//   and Select None without archiving records (DEC-001).
// - Reopened records detected on load/reload/workflow update are automatically removed from Archive and returned to
//   Current; closing them again requires an explicit archive action.

/// Which list the Issues sidebar is showing; opens in `.current` by default.
enum IssueListViewMode: String, Equatable, CaseIterable, Sendable {
    case current
    case archive
}

/// Stable per-project archive key for a feature or a bug report.
enum IssueArchiveID: Hashable, Comparable, Sendable {
    case feature(slug: String)
    case bug(reportPath: String)

    var storedKey: String {
        switch self {
        case .feature(let slug): return "feature:" + slug
        case .bug(let reportPath): return "bug:" + reportPath
        }
    }

    init?(storedKey: String) {
        if storedKey.hasPrefix("feature:") {
            let slug = String(storedKey.dropFirst("feature:".count))
            guard !slug.isEmpty else { return nil }
            self = .feature(slug: slug)
        } else if storedKey.hasPrefix("bug:") {
            let reportPath = String(storedKey.dropFirst("bug:".count))
            guard !reportPath.isEmpty else { return nil }
            self = .bug(reportPath: reportPath)
        } else {
            return nil
        }
    }

    static func < (lhs: IssueArchiveID, rhs: IssueArchiveID) -> Bool {
        lhs.storedKey < rhs.storedKey
    }
}

/// Per-project archive membership for closed features and bugs.
struct IssueArchive: Equatable, Sendable {
    private(set) var entries: Set<IssueArchiveID> = []

    var isEmpty: Bool { entries.isEmpty }
    var count: Int { entries.count }

    func contains(_ id: IssueArchiveID) -> Bool { entries.contains(id) }

    /// Sorted, deduplicated keys for deterministic persistence in `Setting.archivedIssues(project:)`.
    var storedValue: [String] { entries.map(\.storedKey).sorted() }

    init(_ entries: Set<IssueArchiveID> = []) {
        self.entries = entries
    }

    /// Unknown or malformed keys (from another version) are dropped.
    init(stored: [String]?) {
        entries = Set((stored ?? []).compactMap(IssueArchiveID.init(storedKey:)))
    }

    /// Archives `id` only when `isClosed` is true. Returns true if it was newly added.
    @discardableResult
    mutating func archive(_ id: IssueArchiveID, isClosed: Bool) -> Bool {
        guard isClosed else { return false }
        return entries.insert(id).inserted
    }

    /// Archives all eligible (closed) candidates; open and in-progress items are ignored.
    /// Returns the number of newly archived records.
    @discardableResult
    mutating func archive(_ candidates: [(id: IssueArchiveID, isClosed: Bool)]) -> Int {
        var added = 0
        for item in candidates where item.isClosed {
            if entries.insert(item.id).inserted { added += 1 }
        }
        return added
    }

    /// Restores `id` back to Current. Returns true if it was archived.
    @discardableResult
    mutating func restore(_ id: IssueArchiveID) -> Bool {
        entries.remove(id) != nil
    }

    /// Removes any archived record that is currently loaded and no longer closed (reopened).
    /// Records absent from `loadedStates` are left alone so a transient or incomplete read cannot drop archive state.
    @discardableResult
    mutating func removeReopened(loadedStates: [IssueArchiveID: Bool]) -> Set<IssueArchiveID> {
        var removed = Set<IssueArchiveID>()
        for (id, isClosed) in loadedStates where !isClosed && entries.contains(id) {
            entries.remove(id)
            removed.insert(id)
        }
        return removed
    }

    /// DEC-002: clears the Archive search query and restores Current's filters to their defaults.
    static func clearSearchAndResetCurrentFilters(query: inout String, filter: inout IssueFilter) {
        query = ""
        filter = IssueFilter()
    }
}

/// Bulk archive selection in Current (DEC-001): selects closed features and bugs without archiving them.
struct IssueArchiveSelection: Equatable, Sendable {
    private(set) var ids: Set<IssueArchiveID> = []

    var count: Int { ids.count }
    var isEmpty: Bool { ids.isEmpty }

    func contains(_ id: IssueArchiveID) -> Bool { ids.contains(id) }

    /// Toggles selection of an eligible closed record; open and in-progress records cannot be selected.
    mutating func toggle(_ id: IssueArchiveID, eligible: Bool) {
        if ids.contains(id) {
            ids.remove(id)
        } else if eligible {
            ids.insert(id)
        }
    }

    /// Replaces the selection with all closed features and bugs matching the current search and filters (DEC-001).
    mutating func selectAll(eligible eligibleIDs: [IssueArchiveID]) {
        ids = Set(eligibleIDs)
    }

    /// Clears the entire selection without changing search or filters (DEC-001).
    mutating func selectNone() {
        ids.removeAll()
    }

    /// True when at least one eligible record is visible and every visible eligible record is selected.
    func allSelected(in eligibleIDs: [IssueArchiveID]) -> Bool {
        !eligibleIDs.isEmpty && eligibleIDs.allSatisfy(ids.contains)
    }

    /// Drops selections that are no longer visible or no longer eligible (closed and in Current).
    /// Reordering (sorting) the same visible set preserves the selection.
    @discardableResult
    mutating func prune(keeping eligibleIDs: Set<IssueArchiveID>) -> Int {
        let before = ids.count
        ids.formIntersection(eligibleIDs)
        return before - ids.count
    }
}
