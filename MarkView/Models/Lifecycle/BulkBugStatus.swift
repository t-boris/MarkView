import Foundation

// Bulk bug status changes (issue #596, docs/features/bulk-bug-status-changes):
// - File-path-based selection separate from the Fix with AI basket (`BugBatch`).
// - Per-report workflow evaluation with one shared reason applied only where the transition requires one (DEC-001).
// - Per-report outcome accounting with three totals (changed, already at target, could not update) where `.unrecorded`
//   counts as changed with a pending-history warning (DEC-002).

/// Selected bug reports for bulk status changes, keyed by workspace-relative report path so reports with the same
/// displayed bug ID remain independent.
struct BugStatusSelection: Equatable, Sendable {
    private(set) var paths: Set<String> = []

    var count: Int { paths.count }
    var isEmpty: Bool { paths.isEmpty }

    func contains(_ path: String) -> Bool { paths.contains(path) }

    mutating func toggle(_ path: String) {
        if paths.contains(path) {
            paths.remove(path)
        } else {
            paths.insert(path)
        }
    }

    mutating func select(_ path: String) { paths.insert(path) }
    mutating func deselect(_ path: String) { paths.remove(path) }
    mutating func clear() { paths.removeAll() }

    /// Replaces the selection with every bug currently visible in the filtered results.
    mutating func selectAll(_ visiblePaths: [String]) {
        paths = Set(visiblePaths)
    }

    /// True when at least one bug is visible and every visible bug is selected.
    func allSelected(in visiblePaths: [String]) -> Bool {
        !visiblePaths.isEmpty && visiblePaths.allSatisfy(paths.contains)
    }

    /// Removes reports that are no longer visible after search, filter, or reload changes.
    /// Reordering the same visible set (sorting) leaves the selection intact.
    @discardableResult
    mutating func prune(keeping visiblePaths: Set<String>) -> Int {
        let before = paths.count
        paths.formIntersection(visiblePaths)
        return before - paths.count
    }

    /// Selected reports from `visibleBugs`, preserving the current display order.
    func selectedBugs(in visibleBugs: [BugReport], path: (BugReport) -> String) -> [BugReport] {
        visibleBugs.filter { paths.contains(path($0)) }
    }
}

/// Snapshot of one selected bug report before a bulk status change starts.
struct BulkBugStatusTarget: Equatable, Sendable {
    let reportPath: String
    let key: String
    let title: String
    let seenStatus: String
}

/// Why an individual report could not be updated in a bulk status change.
enum BulkBugStatusFailureKind: String, Equatable, Sendable {
    case blocked
    case stale
    case failed

    var label: String { rawValue }
}

/// A report whose new status was saved while its history write remained pending (DEC-002).
struct BulkBugStatusPendingHistory: Equatable, Identifiable, Sendable {
    var id: String { reportPath }
    let reportPath: String
    let key: String
    let title: String
    let detail: String
}

/// A report that could not be updated, with the specific reason it was skipped or failed.
struct BulkBugStatusFailure: Equatable, Identifiable, Sendable {
    var id: String { reportPath }
    let reportPath: String
    let key: String
    let title: String
    let kind: BulkBugStatusFailureKind
    let reason: String
}

/// Result summary for a bulk bug status change: every selected report is counted exactly once across `changedCount`,
/// `alreadyAtTargetCount`, and `failedCount`. Reports in `pendingHistory` are included inside `changedCount` (DEC-002).
struct BulkBugStatusSummary: Equatable, Identifiable, Sendable {
    let id: UUID
    let targetStatus: String
    let targetTitle: String
    let changedCount: Int
    let alreadyAtTargetCount: Int
    let pendingHistory: [BulkBugStatusPendingHistory]
    let failed: [BulkBugStatusFailure]

    init(id: UUID = UUID(), targetStatus: String, targetTitle: String, changedCount: Int,
         alreadyAtTargetCount: Int, pendingHistory: [BulkBugStatusPendingHistory], failed: [BulkBugStatusFailure]) {
        self.id = id
        self.targetStatus = targetStatus
        self.targetTitle = targetTitle
        self.changedCount = changedCount
        self.alreadyAtTargetCount = alreadyAtTargetCount
        self.pendingHistory = pendingHistory
        self.failed = failed
    }

    var failedCount: Int { failed.count }
    var totalCount: Int { changedCount + alreadyAtTargetCount + failedCount }
}

/// Evaluates and applies a single target status across a batch of selected bug reports without modal prompts or overrides.
enum BulkBugStatusRunner {
    /// Pure batch loop: checks whether each report's transition requires a reason, passes `sharedReason` only when required
    /// (DEC-001), continues past individual failures, and counts `.unrecorded` as changed with a pending-history warning (DEC-002).
    @MainActor
    static func apply(
        targets: [BulkBugStatusTarget],
        to targetStatus: String,
        targetTitle: String,
        sharedReason: String,
        requiresReason: (BulkBugStatusTarget) -> Bool,
        transition: (BulkBugStatusTarget, String?) async -> ApplyResult
    ) async -> BulkBugStatusSummary {
        var seenPaths = Set<String>()
        var changedCount = 0
        var alreadyAtTargetCount = 0
        var pendingHistory: [BulkBugStatusPendingHistory] = []
        var failed: [BulkBugStatusFailure] = []

        for target in targets where seenPaths.insert(target.reportPath).inserted {
            let reasonToUse: String? = requiresReason(target) ? sharedReason : nil
            let result = await transition(target, reasonToUse)
            switch result {
            case .applied:
                changedCount += 1
            case .unrecorded(_, let message):
                changedCount += 1
                pendingHistory.append(BulkBugStatusPendingHistory(
                    reportPath: target.reportPath, key: target.key, title: target.title, detail: message))
            case .unchanged, .duplicate:
                alreadyAtTargetCount += 1
            case .rejected(let rejection):
                failed.append(BulkBugStatusFailure(
                    reportPath: target.reportPath, key: target.key, title: target.title, kind: .blocked,
                    reason: rejectionReason(rejection, rawSharedReason: sharedReason, from: target.seenStatus, to: targetStatus)))
            case .stale(let current):
                failed.append(BulkBugStatusFailure(
                    reportPath: target.reportPath, key: target.key, title: target.title, kind: .stale,
                    reason: staleReason(current: current, seen: target.seenStatus)))
            case .failed(let message):
                failed.append(BulkBugStatusFailure(
                    reportPath: target.reportPath, key: target.key, title: target.title, kind: .failed, reason: message))
            }
        }

        return BulkBugStatusSummary(
            targetStatus: targetStatus,
            targetTitle: targetTitle,
            changedCount: changedCount,
            alreadyAtTargetCount: alreadyAtTargetCount,
            pendingHistory: pendingHistory,
            failed: failed
        )
    }

    /// Runs a bulk status change against `store`'s active bug workflow and refreshes the store once afterwards.
    @MainActor
    static func run(store: FeatureStore, bugs: [BugReport], to targetStatus: String, sharedReason: String) async -> BulkBugStatusSummary {
        let startedRoot = store.root
        let normalizedTarget = LifecycleVocabulary.normalize(targetStatus)
        let workflow = store.lifecycle.workflow
        let targetTitle = workflow.bug.status(normalizedTarget)?.title ?? FeatureVocabulary.label(normalizedTarget)
        let actor = LifecycleActor.human(store.lifecycleActor)
        let targets = bugs.map { bug in
            BulkBugStatusTarget(reportPath: store.relativePath(bug.url), key: bug.key, title: bug.title, seenStatus: bug.status)
        }
        let summary = await apply(
            targets: targets,
            to: normalizedTarget,
            targetTitle: targetTitle,
            sharedReason: sharedReason,
            requiresReason: { target in
                let variantID = store.lifecycle.assignedVariantID(.bug, target.key, reportPath: target.reportPath)
                let probe = TransitionRequest(kind: .bug, issue: target.key, from: target.seenStatus, to: normalizedTarget,
                                              actor: actor, workflow: workflow, variantID: variantID, reportPath: target.reportPath)
                return LifecyclePolicy.requiresReason(probe)
            },
            transition: { target, reason in
                guard !Task.isCancelled, store.root == startedRoot else {
                    return .failed("The project changed before this report was updated.")
                }
                return await store.lifecycle.request(
                    .bug, target.key, to: normalizedTarget, actor: actor,
                    with: TransitionRequestOptions(reason: reason, force: false, surface: false,
                                                   reportPath: target.reportPath, seen: target.seenStatus, reload: false))
            }
        )
        if store.root == startedRoot { store.reloadSync() }
        return summary
    }

    /// Explains why a report's transition was refused, distinguishing missing vs blank shared reasons (DEC-001).
    static func rejectionReason(_ rejection: Rejection, rawSharedReason: String, from: String, to: String) -> String {
        let normalizedFrom = LifecycleVocabulary.normalize(from)
        let normalizedTo = LifecycleVocabulary.normalize(to)
        let step = "\(normalizedFrom.isEmpty ? "(none)" : normalizedFrom) → \(normalizedTo)"
        if rejection.missing.contains(.reason) {
            let trimmed = rawSharedReason.trimmingCharacters(in: .whitespacesAndNewlines)
            let reasonNote: String
            if rawSharedReason.isEmpty {
                reasonNote = "A reason is required for \(step)."
            } else if trimmed.isEmpty {
                reasonNote = "The shared reason is invalid for \(step): enter a reason with text."
            } else {
                reasonNote = "The shared reason was not accepted for \(step)."
            }
            let otherMissing = rejection.missing.filter { $0 != .reason }
            if otherMissing.isEmpty { return reasonNote }
            return "\(reasonNote) Also missing: \(otherMissing.map(\.words).joined(separator: " and "))."
        }
        let usefulHints = rejection.hints.filter { !$0.lowercased().contains("use the override") }
        if let firstHint = usefulHints.first, !firstHint.isEmpty, firstHint != rejection.message {
            return "\(rejection.message) \(firstHint)"
        }
        return rejection.message
    }

    static func staleReason(current: String, seen: String) -> String {
        let shownCurrent = current.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !shownCurrent.isEmpty else { return "The report changed during the batch and was skipped." }
        return "The report changed during the batch (status is now \"\(shownCurrent)\", expected \"\(seen)\")."
    }
}
