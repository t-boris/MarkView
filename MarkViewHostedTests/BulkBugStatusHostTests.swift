import Foundation
import MarkViewCore
import XCTest
@testable import MarkView

/// Controllable transition log wrapper that can fail `.applied` (or other phases) for specific report paths
/// to exercise DEC-002 `.unrecorded` behavior against real Markdown files on disk.
private final class FaultInjectingTransitionStorage: TransitionStorage {
    let underlying: FileTransitionStorage
    var failingPhasesByPath: [String: Set<TransitionRecord.Phase>] = [:]
    struct Fault: LocalizedError { var errorDescription: String? { "simulated journal write failure" } }

    init(projectRoot: URL) {
        underlying = FileTransitionStorage(projectRoot: projectRoot)
    }

    func append(_ record: TransitionRecord) throws {
        if let path = record.reportPath, failingPhasesByPath[path]?.contains(record.phase) == true {
            throw Fault()
        }
        try underlying.append(record)
    }

    func load() throws -> [TransitionRecord] {
        try underlying.load()
    }
}

extension EditorHostTests {
    // MARK: - Selection, sorting, filtering, duplicate IDs, and Fix with AI separation (AC1, AC2, AC3)

    @MainActor
    func testBulkBugStatusSelectionRules() throws {
        let suiteName = "bulk-bug-selection-" + UUID().uuidString
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suiteName))
        defer { defaults.removePersistentDomain(forName: suiteName) }
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("bulk-bug-selection-" + UUID().uuidString, isDirectory: true)
        defer { try? FileManager.default.removeItem(at: root) }

        let fixtures: [(file: String, key: String, title: String, status: String, severity: String, created: String)] = [
            ("BUG-142-preview-clips-footer.md", "BUG-142", "Preview clips footer", "fixed", "medium", "2026-12-12"),
            ("BUG-141-status-menu-offscreen.md", "BUG-141", "Status menu opens offscreen", "fixed", "high", "2026-12-11"),
            ("BUG-140-scroll-resets.md", "BUG-140", "Preview scroll resets", "fixed", "low", "2026-12-10"),
            ("BUG-139-loses-active-tab.md", "BUG-139", "Preview loses active tab", "open", "critical", "2026-12-09"),
            ("BUG-138-sync-stalls.md", "BUG-138", "Sync stalls on renamed issue", "fixing", "high", "2026-12-08"),
            ("BUG-137-focus-stuck.md", "BUG-137", "Keyboard focus gets stuck", "fixed", "medium", "2026-12-07"),
            ("BUG-136-caret-reload.md", "BUG-136", "Editor loses caret on reload", "open", "medium", "2026-12-06"),
            ("BUG-135-broken-link.md", "BUG-135", "Broken link warning repeats", "closed", "low", "2026-12-05"),
            ("BUG-134-pane-width-resets.md", "BUG-134", "Preview pane width resets", "fixed", "high", "2026-12-04"),
            ("BUG-133-filter-keeps-text.md", "BUG-133", "Filter field keeps old text", "open", "low", "2026-12-03"),
            ("BUG-134-exporter-empty-file.md", "BUG-134", "Exporter writes empty file", "open", "critical", "2026-12-02"),
            ("BUG-131-blank-diagram.md", "BUG-131", "Preview shows blank diagram", "fixed", "medium", "2026-12-01"),
        ]
        try writeBugFixtures(fixtures, under: root)

        let store = FeatureStore(settings: Settings(defaults))
        store.setup(root: root)
        store.reloadSync()
        defer { store.reset() }

        let workflow = store.lifecycle.workflow
        func listed(query: String = "", filter: IssueFilter = IssueFilter(), sort: IssueSort = .default) -> [BugReport] {
            sort.sorted(store.bugs.filter { bug in
                (query.isEmpty || (bug.title + " " + bug.key).localizedCaseInsensitiveContains(query))
                    && filter.matches(bug.issueFacts(in: workflow))
            }, facts: { $0.issueFacts(in: workflow) })
        }

        let initial = listed()
        XCTAssertEqual(initial.count, 12)

        // Select 9 nonadjacent reports across different statuses (fixed, open, fixing, closed), including two sharing BUG-134.
        let nineIndices = [0, 1, 2, 4, 5, 7, 8, 10, 11]
        var selection = BugStatusSelection()
        for index in nineIndices {
            selection.toggle(store.relativePath(initial[index].url))
        }
        XCTAssertEqual(selection.count, 9)
        XCTAssertEqual(Set(selection.selectedBugs(in: initial) { store.relativePath($0.url) }.map(\.status)),
                       ["fixed", "fixing", "closed", "open"])

        // Deselect one individual row without clearing the rest.
        let paneWidthPath = "docs/bugs/BUG-134-pane-width-resets.md"
        let exporterPath = "docs/bugs/BUG-134-exporter-empty-file.md"
        selection.toggle(paneWidthPath)
        XCTAssertEqual(selection.count, 8)
        XCTAssertFalse(selection.contains(paneWidthPath))
        XCTAssertTrue(selection.contains(exporterPath), "deselecting one BUG-134 report leaves the other BUG-134 report selected")

        // Re-select it to restore 9, then verify sorting preserves exact selection by report identity.
        selection.select(paneWidthPath)
        XCTAssertEqual(selection.count, 9)
        let expectedPaths = selection.paths
        for sort in [IssueSort(field: .date, descending: false), IssueSort(field: .priority, descending: true), IssueSort(field: .priority, descending: false)] {
            let reordered = listed(sort: sort)
            let removed = selection.prune(keeping: Set(reordered.map { store.relativePath($0.url) }))
            XCTAssertEqual(removed, 0, "sorting must preserve selection")
            XCTAssertEqual(selection.paths, expectedPaths)
        }

        // Changing search query removes reports outside the new results.
        let searchResults = listed(query: "Preview")
        let prunedBySearch = selection.prune(keeping: Set(searchResults.map { store.relativePath($0.url) }))
        XCTAssertGreaterThan(prunedBySearch, 0)
        XCTAssertEqual(selection.paths, expectedPaths.intersection(Set(searchResults.map { store.relativePath($0.url) })))
        XCTAssertFalse(selection.contains(exporterPath), "BUG-134 exporter did not match search and was pruned")
        XCTAssertTrue(selection.contains(paneWidthPath), "BUG-134 pane width matched search and stayed selected")

        // Select All selects every bug in the current filtered results, and changing filter prunes hidden rows.
        let closedResults = listed(filter: IssueFilter([.closed]))
        selection.selectAll(closedResults.map { store.relativePath($0.url) })
        XCTAssertEqual(selection.count, closedResults.count)
        XCTAssertTrue(selection.allSelected(in: closedResults.map { store.relativePath($0.url) }))

        let openResults = listed(filter: IssueFilter([.open]))
        selection.prune(keeping: Set(openResults.map { store.relativePath($0.url) }))
        XCTAssertTrue(selection.isEmpty, "switching from Closed to Open prunes all closed selections")

        // Fix with AI basket (`BugBatch`) stays completely separate from bulk status selection.
        let batch = BugBatch(store: store)
        let openBug = try XCTUnwrap(store.bugs.first { $0.key == "BUG-139" })
        batch.toggle(openBug)
        XCTAssertTrue(batch.contains(openBug))
        XCTAssertFalse(selection.contains(store.relativePath(openBug.url)))

        selection.selectAll(initial.map { store.relativePath($0.url) })
        XCTAssertEqual(selection.count, 12)
        XCTAssertEqual(batch.basket.count, 1, "Select All for status changes must not alter the Fix with AI basket")

        selection.clear()
        XCTAssertTrue(selection.isEmpty)
        XCTAssertEqual(batch.basket.count, 1, "Clearing bulk status selection must not clear the Fix with AI basket")
    }

    // MARK: - Duplicate visible ID file-level isolation in status store and transition journal (AC3)

    @MainActor
    func testDuplicateBugIDStatusAndHistoryIsolation() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("bulk-bug-dup-id-" + UUID().uuidString, isDirectory: true)
        defer { try? FileManager.default.removeItem(at: root) }

        let pathA = "docs/bugs/BUG-134-a-pane-width.md"
        let pathB = "docs/bugs/BUG-134-b-exporter.md"
        try writeBugFixtures([
            ("BUG-134-a-pane-width.md", "BUG-134", "Preview pane width resets", "fixed", "high", "2026-12-04"),
            ("BUG-134-b-exporter.md", "BUG-134", "Exporter writes empty file", "open", "critical", "2026-12-02"),
        ], under: root)

        let statuses = MarkdownIssueStatusStore(root: root)
        let storage = FaultInjectingTransitionStorage(projectRoot: root)
        let service = IssueTransitionService(storage: storage, statuses: statuses)
        let person = LifecycleActor.human("Boris")

        // Path traversal / outside-folder paths must be refused.
        XCTAssertNil(statuses.bugFile(reportPath: "../BUG-134-a-pane-width.md"))
        XCTAssertNil(statuses.bugFile(reportPath: "/etc/passwd"))
        XCTAssertNil(statuses.bugFile(reportPath: "docs/features/demo/overview.md"))
        XCTAssertNil(statuses.status(kind: .bug, issue: "BUG-134", reportPath: "docs/bugs/BUG-134-missing.md"),
                     "missing explicit reportPath must not fall back to a twin file with the same ID")

        // Pre-existing legacy record (reportPath == nil) belongs only to the primary report (`isDefaultReport`).
        XCTAssertTrue(statuses.isDefaultReport(kind: .bug, issue: "BUG-134", reportPath: pathA))
        XCTAssertFalse(statuses.isDefaultReport(kind: .bug, issue: "BUG-134", reportPath: pathB))
        try storage.append(TransitionRecord(phase: .baseline, command: "legacy-baseline", kind: .bug, issue: "BUG-134",
                                            to: "fixed", actor: .system("MarkView"), verified: true))
        XCTAssertEqual(service.history(.bug, "BUG-134", reportPath: pathA).expectedStatus, "fixed")
        XCTAssertNil(service.history(.bug, "BUG-134", reportPath: pathB).expectedStatus,
                     "legacy unscoped record must not leak onto the second duplicate-ID report")

        // Update ONLY report B (`open` -> `closed` with reason); report A must stay `fixed` and keep separate history.
        let updateB = service.apply(TransitionRequest(kind: .bug, issue: "BUG-134", from: "open", to: "closed",
                                                      actor: person, reason: "Superseded export path", reportPath: pathB))
        XCTAssertTrue(updateB.isApplied, updateB.explanation)
        XCTAssertEqual(statuses.status(kind: .bug, issue: "BUG-134", reportPath: pathA), "fixed")
        XCTAssertEqual(statuses.status(kind: .bug, issue: "BUG-134", reportPath: pathB), "closed")
        XCTAssertEqual(service.history(.bug, "BUG-134", reportPath: pathB).lastChange?.reason, "Superseded export path")
        XCTAssertEqual(service.history(.bug, "BUG-134", reportPath: pathB).lastChange?.reportPath, pathB)
        XCTAssertEqual(service.history(.bug, "BUG-134", reportPath: pathA).expectedStatus, "fixed")
        XCTAssertFalse(service.history(.bug, "BUG-134", reportPath: pathA).records.contains { $0.reportPath == pathB })

        // Assign a custom variant ONLY to report B and verify report A keeps the default variant.
        var customWorkflow = ProjectWorkflow.standard
        let manualStartVariant = RuleVariant(id: "manual-bug", name: "Manual bug", kind: .bug, start: .agentOrNote,
                                             integration: .pullRequest, checks: true)
        customWorkflow.variants.append(manualStartVariant)
        _ = service.recordAssignment(.bug, "BUG-134", reportPath: pathB,
                                     VariantAssignment(variant: "manual-bug", previous: nil, workflowRevision: 1), actor: person)
        XCTAssertNil(service.history(.bug, "BUG-134", reportPath: pathA).assignedVariant)
        XCTAssertEqual(service.history(.bug, "BUG-134", reportPath: pathB).assignedVariant, "manual-bug")

        // Simulate an unrecorded write on report B (`closed` -> `open`) while report A stays `fixed`: recovery must check report B's file.
        storage.failingPhasesByPath[pathB] = [.applied]
        let unrecordedB = service.apply(TransitionRequest(kind: .bug, issue: "BUG-134", from: "closed", to: "open",
                                                          actor: person, reason: "Reopened for verification",
                                                          workflow: customWorkflow, reportPath: pathB))
        guard case .unrecorded = unrecordedB else {
            return XCTFail("Expected .unrecorded for report B, got \(unrecordedB)")
        }
        XCTAssertEqual(statuses.status(kind: .bug, issue: "BUG-134", reportPath: pathB), "open")
        XCTAssertEqual(statuses.status(kind: .bug, issue: "BUG-134", reportPath: pathA), "fixed")

        storage.failingPhasesByPath = [:]
        let recovered = service.recoverPending()
        XCTAssertEqual(recovered.count, 1)
        if case .finished(let record)? = recovered.first {
            XCTAssertEqual(record.reportPath, pathB)
            XCTAssertEqual(record.to, "open")
        } else {
            XCTFail("Expected pending operation on report B to recover as .finished, got \(recovered)")
        }
        XCTAssertTrue(service.history(.bug, "BUG-134", reportPath: pathB).pending.isEmpty)
        XCTAssertEqual(service.history(.bug, "BUG-134", reportPath: pathB).expectedStatus, "open")
        XCTAssertEqual(service.history(.bug, "BUG-134", reportPath: pathA).expectedStatus, "fixed")
    }

    // MARK: - Workflow evaluation and shared reason rules (DEC-001, AC4)

    @MainActor
    func testBulkBugStatusWorkflowAndSharedReason() async throws {
        let suiteName = "bulk-bug-workflow-" + UUID().uuidString
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suiteName))
        defer { defaults.removePersistentDomain(forName: suiteName) }
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("bulk-bug-workflow-" + UUID().uuidString, isDirectory: true)
        defer { try? FileManager.default.removeItem(at: root) }

        try writeBugFixtures([
            ("BUG-001-fixed-a.md", "BUG-001", "Fixed bug A", "fixed", "medium", "2026-12-10"),
            ("BUG-002-open-a.md", "BUG-002", "Open bug A", "open", "high", "2026-12-09"),
            ("BUG-003-fixing-a.md", "BUG-003", "Fixing bug A", "fixing", "high", "2026-12-08"),
            ("BUG-004-already-closed.md", "BUG-004", "Already closed", "closed", "low", "2026-12-07"),
            ("BUG-005-unselected-open.md", "BUG-005", "Unselected open", "open", "medium", "2026-12-06"),
            ("BUG-006-dup-fixed.md", "BUG-006", "Duplicate ID fixed", "fixed", "medium", "2026-12-05"),
            ("BUG-006-dup-open.md", "BUG-006", "Duplicate ID open", "open", "medium", "2026-12-04"),
        ], under: root)

        let store = FeatureStore(settings: Settings(defaults))
        store.setup(root: root)
        store.reloadSync()
        defer { store.reset() }

        func bug(at relative: String) throws -> BugReport {
            try XCTUnwrap(store.bugs.first { store.relativePath($0.url) == relative })
        }

        // 1. Missing shared reason (""): `fixed -> closed` succeeds (no reason needed), `open -> closed` is skipped with missing-reason detail.
        let missingBatch = try [bug(at: "docs/bugs/BUG-006-dup-fixed.md"), bug(at: "docs/bugs/BUG-006-dup-open.md")]
        let missingSummary = await BulkBugStatusRunner.run(store: store, bugs: missingBatch, to: "closed", sharedReason: "")
        XCTAssertEqual(missingSummary.changedCount, 1)
        XCTAssertEqual(missingSummary.alreadyAtTargetCount, 0)
        XCTAssertEqual(missingSummary.failedCount, 1)
        XCTAssertEqual(missingSummary.pendingHistory.count, 0)
        XCTAssertEqual(missingSummary.failed.first?.reportPath, "docs/bugs/BUG-006-dup-open.md")
        XCTAssertEqual(missingSummary.failed.first?.kind, .blocked)
        XCTAssertTrue(missingSummary.failed.first?.reason.contains("reason is required") == true, missingSummary.failed.first?.reason ?? "")
        XCTAssertEqual(try bug(at: "docs/bugs/BUG-006-dup-fixed.md").status, "closed")
        XCTAssertEqual(try bug(at: "docs/bugs/BUG-006-dup-open.md").status, "open")

        // 2. Invalid whitespace-only shared reason ("   "): skipped with invalid-reason explanation; status stays unchanged.
        let blankBatch = try [bug(at: "docs/bugs/BUG-006-dup-open.md")]
        let blankSummary = await BulkBugStatusRunner.run(store: store, bugs: blankBatch, to: "closed", sharedReason: "   ")
        XCTAssertEqual(blankSummary.changedCount, 0)
        XCTAssertEqual(blankSummary.failedCount, 1)
        XCTAssertTrue(blankSummary.failed.first?.reason.contains("invalid") == true, blankSummary.failed.first?.reason ?? "")
        XCTAssertEqual(try bug(at: "docs/bugs/BUG-006-dup-open.md").status, "open")

        // 3. Valid shared reason on mixed batch (`fixed`, `open`, `fixing`, `closed`):
        //    - `fixed -> closed`: changed, history must NOT record the unneeded shared reason.
        //    - `open -> closed` and `fixing -> closed`: changed, history MUST record the shared reason.
        //    - `closed -> closed`: counted as already at target.
        //    - Unselected `BUG-005`: untouched.
        let shared = "Superseded by the new importer."
        let mixedBatch = try [
            bug(at: "docs/bugs/BUG-001-fixed-a.md"),
            bug(at: "docs/bugs/BUG-002-open-a.md"),
            bug(at: "docs/bugs/BUG-003-fixing-a.md"),
            bug(at: "docs/bugs/BUG-004-already-closed.md"),
            bug(at: "docs/bugs/BUG-006-dup-open.md"),
        ]
        let mixedSummary = await BulkBugStatusRunner.run(store: store, bugs: mixedBatch, to: "closed", sharedReason: shared)
        XCTAssertEqual(mixedSummary.changedCount, 4)
        XCTAssertEqual(mixedSummary.alreadyAtTargetCount, 1)
        XCTAssertEqual(mixedSummary.failedCount, 0)
        XCTAssertEqual(mixedSummary.totalCount, 5)

        // Verify refreshed statuses and per-report reason recording (DEC-001).
        XCTAssertEqual(try bug(at: "docs/bugs/BUG-001-fixed-a.md").status, "closed")
        XCTAssertEqual(try bug(at: "docs/bugs/BUG-002-open-a.md").status, "closed")
        XCTAssertEqual(try bug(at: "docs/bugs/BUG-003-fixing-a.md").status, "closed")
        XCTAssertEqual(try bug(at: "docs/bugs/BUG-004-already-closed.md").status, "closed")
        XCTAssertEqual(try bug(at: "docs/bugs/BUG-006-dup-open.md").status, "closed")
        XCTAssertEqual(try bug(at: "docs/bugs/BUG-005-unselected-open.md").status, "open", "unselected report keeps its status")

        XCTAssertNil(store.lifecycle.history(.bug, "BUG-001", reportPath: "docs/bugs/BUG-001-fixed-a.md")?.lastChange?.reason,
                     "fixed -> closed does not require a reason and must not store the shared reason")
        XCTAssertEqual(store.lifecycle.history(.bug, "BUG-002", reportPath: "docs/bugs/BUG-002-open-a.md")?.lastChange?.reason, shared)
        XCTAssertEqual(store.lifecycle.history(.bug, "BUG-003", reportPath: "docs/bugs/BUG-003-fixing-a.md")?.lastChange?.reason, shared)
        XCTAssertEqual(store.lifecycle.history(.bug, "BUG-006", reportPath: "docs/bugs/BUG-006-dup-open.md")?.lastChange?.reason, shared)
        XCTAssertNil(store.lifecycle.history(.bug, "BUG-006", reportPath: "docs/bugs/BUG-006-dup-fixed.md")?.lastChange?.reason)

        // 4. Transition requiring start evidence (`open -> fixing`) is blocked and never forced.
        let startBlocked = await BulkBugStatusRunner.run(store: store, bugs: [try bug(at: "docs/bugs/BUG-005-unselected-open.md")],
                                                         to: "fixing", sharedReason: "Trying to start without evidence")
        XCTAssertEqual(startBlocked.changedCount, 0)
        XCTAssertEqual(startBlocked.failedCount, 1)
        XCTAssertEqual(startBlocked.failed.first?.kind, .blocked)
        XCTAssertTrue(startBlocked.failed.first?.reason.contains("start evidence") == true, startBlocked.failed.first?.reason ?? "")
        XCTAssertEqual(try bug(at: "docs/bugs/BUG-005-unselected-open.md").status, "open")

        // 5. Reopen (`closed -> open`) requires and records shared reason; already `open` counts separately.
        let reopenReason = "Regression found in v8.4 testing."
        let reopenBatch = try [bug(at: "docs/bugs/BUG-001-fixed-a.md"), bug(at: "docs/bugs/BUG-005-unselected-open.md")]
        let reopenSummary = await BulkBugStatusRunner.run(store: store, bugs: reopenBatch, to: "open", sharedReason: reopenReason)
        XCTAssertEqual(reopenSummary.changedCount, 1)
        XCTAssertEqual(reopenSummary.alreadyAtTargetCount, 1)
        XCTAssertEqual(reopenSummary.failedCount, 0)
        XCTAssertEqual(try bug(at: "docs/bugs/BUG-001-fixed-a.md").status, "open")
        XCTAssertEqual(store.lifecycle.history(.bug, "BUG-001", reportPath: "docs/bugs/BUG-001-fixed-a.md")?.lastChange?.reason, reopenReason)
    }

    // MARK: - Partial failures, stale reports, and `.unrecorded` pending history (DEC-002, AC4, AC5)

    @MainActor
    func testBulkBugStatusPartialFailuresStaleAndPendingHistory() async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("bulk-bug-partial-" + UUID().uuidString, isDirectory: true)
        defer { try? FileManager.default.removeItem(at: root) }

        try writeBugFixtures([
            ("BUG-201-normal.md", "BUG-201", "Normal transition", "fixed", "medium", "2026-12-06"),
            ("BUG-202-pending-history.md", "BUG-202", "Pending history write", "fixed", "medium", "2026-12-05"),
            ("BUG-203-already-closed.md", "BUG-203", "Already at target", "closed", "low", "2026-12-04"),
            ("BUG-204-stale.md", "BUG-204", "Changed externally", "fixed", "high", "2026-12-03"),
            ("BUG-205-deleted.md", "BUG-205", "Deleted before apply", "fixed", "medium", "2026-12-02"),
            ("BUG-206-blocked.md", "BUG-206", "Needs missing reason", "open", "high", "2026-12-01"),
        ], under: root)

        let statuses = MarkdownIssueStatusStore(root: root)
        let storage = FaultInjectingTransitionStorage(projectRoot: root)
        let pendingPath = "docs/bugs/BUG-202-pending-history.md"
        // Simulate `.applied` failing for BUG-202 (and keep `.recovered` failing during the batch so it remains pending).
        storage.failingPhasesByPath[pendingPath] = [.applied, .recovered]
        let service = IssueTransitionService(storage: storage, statuses: statuses)
        let person = LifecycleActor.human("Boris")

        // Snapshot all 6 targets as the UI saw them before Apply.
        let targets: [BulkBugStatusTarget] = [
            BulkBugStatusTarget(reportPath: "docs/bugs/BUG-201-normal.md", key: "BUG-201", title: "Normal transition", seenStatus: "fixed"),
            BulkBugStatusTarget(reportPath: pendingPath, key: "BUG-202", title: "Pending history write", seenStatus: "fixed"),
            BulkBugStatusTarget(reportPath: "docs/bugs/BUG-203-already-closed.md", key: "BUG-203", title: "Already at target", seenStatus: "closed"),
            BulkBugStatusTarget(reportPath: "docs/bugs/BUG-204-stale.md", key: "BUG-204", title: "Changed externally", seenStatus: "fixed"),
            BulkBugStatusTarget(reportPath: "docs/bugs/BUG-205-deleted.md", key: "BUG-205", title: "Deleted before apply", seenStatus: "fixed"),
            BulkBugStatusTarget(reportPath: "docs/bugs/BUG-206-blocked.md", key: "BUG-206", title: "Needs missing reason", seenStatus: "open"),
        ]

        // Mutate BUG-204 externally to `fixing` (stale) and delete BUG-205 (failed) right before applying.
        let staleURL = root.appendingPathComponent("docs/bugs/BUG-204-stale.md")
        let staleText = try String(contentsOf: staleURL, encoding: .utf8).replacingOccurrences(of: "status: fixed", with: "status: fixing")
        try staleText.write(to: staleURL, atomically: true, encoding: .utf8)
        try FileManager.default.removeItem(at: root.appendingPathComponent("docs/bugs/BUG-205-deleted.md"))

        let summary = await BulkBugStatusRunner.apply(
            targets: targets,
            to: "closed",
            targetTitle: "Closed",
            sharedReason: "",
            requiresReason: { target in
                LifecyclePolicy.requiresReason(TransitionRequest(kind: .bug, issue: target.key, from: target.seenStatus,
                                                                 to: "closed", actor: person, reportPath: target.reportPath))
            },
            transition: { target, reason in
                service.apply(TransitionRequest(kind: .bug, issue: target.key, from: target.seenStatus, to: "closed",
                                                actor: person, reason: reason, reportPath: target.reportPath))
            }
        )

        // Exact three-bucket accounting: 2 changed (normal + unrecorded), 1 already at target, 3 could not update (stale + failed + blocked).
        XCTAssertEqual(summary.changedCount, 2, "normal + pending-history report both count in changed (DEC-002)")
        XCTAssertEqual(summary.alreadyAtTargetCount, 1)
        XCTAssertEqual(summary.failedCount, 3)
        XCTAssertEqual(summary.totalCount, 6, "every selected report is counted exactly once")

        // Pending-history warning identifies BUG-202, and its new status IS saved on disk.
        XCTAssertEqual(summary.pendingHistory.count, 1)
        XCTAssertEqual(summary.pendingHistory.first?.key, "BUG-202")
        XCTAssertEqual(summary.pendingHistory.first?.reportPath, pendingPath)
        XCTAssertEqual(statuses.status(kind: .bug, issue: "BUG-201", reportPath: "docs/bugs/BUG-201-normal.md"), "closed")
        XCTAssertEqual(statuses.status(kind: .bug, issue: "BUG-202", reportPath: pendingPath), "closed")
        XCTAssertEqual(statuses.status(kind: .bug, issue: "BUG-204", reportPath: "docs/bugs/BUG-204-stale.md"), "fixing",
                       "stale report must not be overwritten")
        XCTAssertEqual(statuses.status(kind: .bug, issue: "BUG-206", reportPath: "docs/bugs/BUG-206-blocked.md"), "open")
        XCTAssertEqual(service.history(.bug, "BUG-202", reportPath: pendingPath).pending.count, 1)

        // Failure details identify each unsuccessful report with its kind and reason.
        let byPath = Dictionary(uniqueKeysWithValues: summary.failed.map { ($0.reportPath, $0) })
        XCTAssertEqual(byPath["docs/bugs/BUG-204-stale.md"]?.kind, .stale)
        XCTAssertTrue(byPath["docs/bugs/BUG-204-stale.md"]?.reason.contains("fixing") == true)
        XCTAssertEqual(byPath["docs/bugs/BUG-205-deleted.md"]?.kind, .failed)
        XCTAssertEqual(byPath["docs/bugs/BUG-206-blocked.md"]?.kind, .blocked)
        XCTAssertTrue(byPath["docs/bugs/BUG-206-blocked.md"]?.reason.contains("reason is required") == true)

        // Once the journal recovers, BUG-202's pending operation finishes cleanly.
        storage.failingPhasesByPath = [:]
        let recovered = service.recoverPending()
        XCTAssertEqual(recovered.count, 1)
        XCTAssertTrue(service.history(.bug, "BUG-202", reportPath: pendingPath).pending.isEmpty)
        XCTAssertEqual(service.history(.bug, "BUG-202", reportPath: pendingPath).expectedStatus, "closed")
    }

    // MARK: - Custom workflow rules (e.g. Kanban bug workflow)

    @MainActor
    func testBulkBugStatusRespectsCustomProjectWorkflow() async throws {
        let suiteName = "bulk-bug-custom-wf-" + UUID().uuidString
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suiteName))
        defer { defaults.removePersistentDomain(forName: suiteName) }
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("bulk-bug-custom-wf-" + UUID().uuidString, isDirectory: true)
        defer { try? FileManager.default.removeItem(at: root) }

        try writeBugFixtures([
            ("BUG-301-backlog.md", "BUG-301", "Backlog item", "backlog", "medium", "2026-12-03"),
            ("BUG-302-done.md", "BUG-302", "Done item", "done", "medium", "2026-12-02"),
            ("BUG-303-ready.md", "BUG-303", "Already ready", "ready", "low", "2026-12-01"),
        ], under: root)

        let custom = ProjectWorkflow(
            schema: ProjectWorkflow.currentSchema,
            revision: 1,
            name: "Custom Kanban",
            feature: ProjectWorkflow.standard.feature,
            bug: IssueLifecycleDefinition(
                statuses: [
                    WorkflowStatus(id: "backlog", title: "Backlog", role: .notStarted),
                    WorkflowStatus(id: "ready", title: "Ready", role: .active),
                    WorkflowStatus(id: "done", title: "Done", role: .completed),
                ],
                rules: [
                    LifecycleRule(from: ["backlog"], to: "ready", kind: .start, needs: [.human: []]),
                    LifecycleRule(from: ["ready"], to: "done", kind: .completion,
                                  needs: [.human: [.deliveryEvidence], .ai: [.deliveryEvidence], .system: [.deliveryEvidence]]),
                    LifecycleRule(from: ["done"], to: "ready", kind: .reopen, needs: [.human: [.reason]]),
                ]
            ),
            variants: ProjectWorkflow.standard.variants,
            defaultFeatureVariant: ProjectWorkflow.standard.defaultFeatureVariant,
            defaultBugVariant: ProjectWorkflow.standard.defaultBugVariant
        )
        _ = try ProjectWorkflowStore(projectRoot: root).save(custom, expectedRevision: 0)

        let store = FeatureStore(settings: Settings(defaults))
        store.setup(root: root)
        store.reloadSync()
        defer { store.reset() }

        let reason = "Needs follow-up in sprint."
        let summary = await BulkBugStatusRunner.run(store: store, bugs: store.bugs, to: "ready", sharedReason: reason)
        XCTAssertEqual(summary.targetTitle, "Ready")
        XCTAssertEqual(summary.changedCount, 2)
        XCTAssertEqual(summary.alreadyAtTargetCount, 1)
        XCTAssertEqual(summary.failedCount, 0)
        XCTAssertNil(store.lifecycle.history(.bug, "BUG-301", reportPath: "docs/bugs/BUG-301-backlog.md")?.lastChange?.reason,
                     "backlog -> ready needs no reason in custom workflow")
        XCTAssertEqual(store.lifecycle.history(.bug, "BUG-302", reportPath: "docs/bugs/BUG-302-done.md")?.lastChange?.reason, reason,
                       "done -> ready requires and records the shared reason in custom workflow")
    }

    /// End-to-end check for 9 nonadjacent bug reports in mixed statuses applied in one batch,
    /// leaving unselected reports untouched and preserving duplicate-ID independence.
    @MainActor
    func testBulkBugStatusNineNonadjacentMixedBatch() async throws {
        let suiteName = "bulk-bug-nine-" + UUID().uuidString
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suiteName))
        defer { defaults.removePersistentDomain(forName: suiteName) }
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("bulk-bug-nine-" + UUID().uuidString, isDirectory: true)
        defer { try? FileManager.default.removeItem(at: root) }

        let fixtures: [(file: String, key: String, title: String, status: String, severity: String, created: String)] = [
            ("BUG-401-a.md", "BUG-401", "Bug 401", "fixed", "medium", "2026-12-12"),
            ("BUG-402-b.md", "BUG-402", "Bug 402", "open", "high", "2026-12-11"),
            ("BUG-403-c.md", "BUG-403", "Bug 403", "fixed", "low", "2026-12-10"),
            ("BUG-404-d.md", "BUG-404", "Bug 404", "open", "critical", "2026-12-09"),
            ("BUG-405-e.md", "BUG-405", "Bug 405", "fixing", "high", "2026-12-08"),
            ("BUG-406-f.md", "BUG-406", "Bug 406", "fixed", "medium", "2026-12-07"),
            ("BUG-407-g.md", "BUG-407", "Bug 407", "open", "medium", "2026-12-06"),
            ("BUG-408-h.md", "BUG-408", "Bug 408", "closed", "low", "2026-12-05"),
            ("BUG-409-i.md", "BUG-409", "Bug 409 first", "fixed", "high", "2026-12-04"),
            ("BUG-410-j.md", "BUG-410", "Bug 410", "open", "low", "2026-12-03"),
            ("BUG-409-k.md", "BUG-409", "Bug 409 second", "open", "critical", "2026-12-02"),
            ("BUG-412-l.md", "BUG-412", "Bug 412", "fixed", "medium", "2026-12-01"),
        ]
        try writeBugFixtures(fixtures, under: root)

        let store = FeatureStore(settings: Settings(defaults))
        store.setup(root: root)
        store.reloadSync()
        defer { store.reset() }

        let listed = store.issueSort.sorted(store.bugs, facts: { $0.issueFacts(in: store.lifecycle.workflow) })
        let nineIndices = [0, 1, 2, 4, 5, 7, 8, 10, 11]
        var selection = BugStatusSelection()
        for index in nineIndices { selection.toggle(store.relativePath(listed[index].url)) }
        XCTAssertEqual(selection.count, 9)

        let selected = selection.selectedBugs(in: listed) { store.relativePath($0.url) }
        let reason = "Batch cleanup after v8.4 release."
        let summary = await BulkBugStatusRunner.run(store: store, bugs: selected, to: "closed", sharedReason: reason)

        // Of the 9 selected: 1 already closed (BUG-408), 5 fixed->closed (no reason recorded), 2 open/1 fixing->closed (reason recorded).
        XCTAssertEqual(summary.changedCount, 8)
        XCTAssertEqual(summary.alreadyAtTargetCount, 1)
        XCTAssertEqual(summary.failedCount, 0)
        XCTAssertEqual(summary.totalCount, 9)

        // Unselected reports (indices 3, 6, 9) must retain their original `open` status.
        for path in ["docs/bugs/BUG-404-d.md", "docs/bugs/BUG-407-g.md", "docs/bugs/BUG-410-j.md"] {
            XCTAssertEqual(store.bugs.first { store.relativePath($0.url) == path }?.status, "open", "\(path) was outside selection")
        }
        // Duplicate-ID pair: BUG-409-i (fixed->closed) records no reason; BUG-409-k (open->closed) records the shared reason.
        XCTAssertNil(store.lifecycle.history(.bug, "BUG-409", reportPath: "docs/bugs/BUG-409-i.md")?.lastChange?.reason)
        XCTAssertEqual(store.lifecycle.history(.bug, "BUG-409", reportPath: "docs/bugs/BUG-409-k.md")?.lastChange?.reason, reason)
    }

    // MARK: - Helpers

    private func writeBugFixtures(_ fixtures: [(file: String, key: String, title: String, status: String, severity: String, created: String)],
                                  under root: URL) throws {
        let bugsDir = root.appendingPathComponent("docs/bugs", isDirectory: true)
        try FileManager.default.createDirectory(at: bugsDir, withIntermediateDirectories: true)
        for item in fixtures {
            let markdown = """
                ---
                type: bug
                id: \(item.key)
                title: \(item.title)
                status: \(item.status)
                severity: \(item.severity)
                created: \(item.created)
                schema: 1
                ---

                # \(item.title)

                ## Summary

                Fixture for \(item.key).
                """
            try markdown.write(to: bugsDir.appendingPathComponent(item.file), atomically: true, encoding: .utf8)
        }
    }
}
