import Foundation
import MarkViewCore
import XCTest
@testable import MarkView

extension EditorHostTests {
    // MARK: - Current / Closed exclusion & eligibility rules (AC1, AC2)

    @MainActor
    func testIssueArchiveCurrentAndClosedExclusionAndEligibility() throws {
        let suiteName = "issue-archive-eligibility-" + UUID().uuidString
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suiteName))
        defer { defaults.removePersistentDomain(forName: suiteName) }
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("issue-archive-eligibility-" + UUID().uuidString, isDirectory: true)
        defer { try? FileManager.default.removeItem(at: root) }

        try writeArchiveFeatureFixtures([
            ("open-backlog", "Open Backlog", "backlog", "high", "2026-12-20", "#101"),
            ("active-work", "Active Work", "in-progress", "critical", "2026-12-19", "#102"),
            ("verified-feat", "Verified Feature", "verified", "medium", "2026-12-18", "#103"),
            ("legacy-archived-status", "Legacy Archived Status", "archived", "low", "2026-12-17", "#104"),
            ("manual-done", "Manual Done", "done", "high", "2026-12-16", "#105"),
        ], under: root)
        try writeArchiveBugFixtures([
            ("BUG-001-open.md", "BUG-001", "Open Bug", "open", "high", "2026-12-20", "#201"),
            ("BUG-002-fixing.md", "BUG-002", "Fixing Bug", "fixing", "critical", "2026-12-19", "#202"),
            ("BUG-003-fixed.md", "BUG-003", "Fixed Bug", "fixed", "medium", "2026-12-18", "#203"),
            ("BUG-004-closed.md", "BUG-004", "Closed Bug", "closed", "low", "2026-12-17", "#204"),
        ], under: root)

        let store = FeatureStore(settings: Settings(defaults))
        store.setup(root: root)
        store.reloadSync()
        defer { store.reset() }

        // Default view is Current; existing closed records (including lifecycle status `archived`) remain in Current until explicitly archived.
        XCTAssertTrue(store.issueArchive.isEmpty)
        XCTAssertEqual(store.archivedIssueCount, 0)
        XCTAssertEqual(store.listedFeatures().count, 5)
        XCTAssertEqual(store.listedBugs().count, 4)

        // Open and in-progress records cannot be archived individually.
        let openFeature = try XCTUnwrap(store.feature("open-backlog"))
        let activeFeature = try XCTUnwrap(store.feature("active-work"))
        let openBug = try XCTUnwrap(store.bugs.first { $0.key == "BUG-001" })
        let fixingBug = try XCTUnwrap(store.bugs.first { $0.key == "BUG-002" })
        XCTAssertFalse(store.canArchive(openFeature))
        XCTAssertFalse(store.canArchive(activeFeature))
        XCTAssertFalse(store.canArchive(openBug))
        XCTAssertFalse(store.canArchive(fixingBug))
        XCTAssertFalse(store.archiveFeature(openFeature))
        XCTAssertFalse(store.archiveFeature(activeFeature))
        XCTAssertFalse(store.archiveBug(openBug))
        XCTAssertFalse(store.archiveBug(fixingBug))
        XCTAssertTrue(store.issueArchive.isEmpty)

        // Closed records (verified, archived status, done, fixed, closed) can be archived individually.
        let verifiedFeature = try XCTUnwrap(store.feature("verified-feat"))
        let legacyArchivedFeature = try XCTUnwrap(store.feature("legacy-archived-status"))
        let fixedBug = try XCTUnwrap(store.bugs.first { $0.key == "BUG-003" })
        XCTAssertTrue(store.archiveFeature(verifiedFeature))
        XCTAssertTrue(store.archiveFeature(legacyArchivedFeature))
        XCTAssertTrue(store.archiveBug(fixedBug))
        XCTAssertEqual(store.archivedIssueCount, 3)

        // Archived records are excluded from Current's default list.
        XCTAssertEqual(Set(store.listedFeatures().map(\.slug)), ["open-backlog", "active-work", "manual-done"])
        XCTAssertEqual(Set(store.listedBugs().map(\.key)), ["BUG-001", "BUG-002", "BUG-004"])

        // Archived records are ALSO excluded from Current's Closed filter.
        store.issueFilter = IssueFilter([.closed])
        XCTAssertEqual(store.listedFeatures().map(\.slug), ["manual-done"])
        XCTAssertEqual(store.listedBugs().map(\.key), ["BUG-004"])

        // Bulk archive ignores open/in-progress IDs and archives only selected eligible closed records.
        store.issueFilter = IssueFilter()
        let closedBug = try XCTUnwrap(store.bugs.first { $0.key == "BUG-004" })
        let manualDone = try XCTUnwrap(store.feature("manual-done"))
        let bulkAdded = store.archiveIssues([
            store.archiveID(for: openFeature),
            store.archiveID(for: activeFeature),
            store.archiveID(for: openBug),
            store.archiveID(for: fixingBug),
            store.archiveID(for: manualDone),
            store.archiveID(for: closedBug),
            store.archiveID(for: verifiedFeature), // already archived
        ])
        XCTAssertEqual(bulkAdded, 2)
        XCTAssertEqual(store.archivedIssueCount, 5)
        XCTAssertEqual(Set(store.listedFeatures().map(\.slug)), ["open-backlog", "active-work"])
        XCTAssertEqual(Set(store.listedBugs().map(\.key)), ["BUG-001", "BUG-002"])
    }

    // MARK: - Bulk selection: Select All / Select None across features & bugs (AC2, DEC-001)

    @MainActor
    func testIssueArchiveBulkSelectionSelectAllSelectNoneAndFilters() throws {
        let suiteName = "issue-archive-selection-" + UUID().uuidString
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suiteName))
        defer { defaults.removePersistentDomain(forName: suiteName) }
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("issue-archive-selection-" + UUID().uuidString, isDirectory: true)
        defer { try? FileManager.default.removeItem(at: root) }

        try writeArchiveFeatureFixtures([
            ("alpha-sort", "Alpha Sort", "verified", "high", "2026-12-20", "#11"),
            ("beta-open", "Beta Sort Open", "in-progress", "critical", "2026-12-19", "#12"),
            ("gamma-done", "Gamma Release", "implemented", "low", "2026-12-18", "#13"),
        ], under: root)
        try writeArchiveBugFixtures([
            ("BUG-010-sort.md", "BUG-010", "Sort direction resets", "fixed", "high", "2026-12-20", "#21"),
            ("BUG-011-open.md", "BUG-011", "Sort menu clips", "open", "medium", "2026-12-19", "#22"),
            ("BUG-012-other.md", "BUG-012", "Sidebar flickers", "closed", "low", "2026-12-18", "#23"),
        ], under: root)

        let store = FeatureStore(settings: Settings(defaults))
        store.setup(root: root)
        store.reloadSync()
        defer { store.reset() }

        func eligible(query: String) -> [IssueArchiveID] {
            let features = store.listedFeatures().filter { query.isEmpty || ($0.title + " " + $0.slug).localizedCaseInsensitiveContains(query) }
            let bugs = store.listedBugs().filter { query.isEmpty || ($0.title + " " + $0.key).localizedCaseInsensitiveContains(query) }
            return features.filter(store.isClosed).map(store.archiveID(for:))
                + bugs.filter(store.isClosed).map(store.archiveID(for:))
        }

        var selection = IssueArchiveSelection()

        // Open records cannot be toggled into selection.
        let openFeatureID = IssueArchiveID.feature(slug: "beta-open")
        let openBugID = IssueArchiveID.bug(reportPath: "docs/bugs/BUG-011-open.md")
        selection.toggle(openFeatureID, eligible: false)
        selection.toggle(openBugID, eligible: false)
        XCTAssertTrue(selection.isEmpty)

        // DEC-001: Select All replaces selection with all closed features and bugs matching current search & filters, without archiving.
        let sortEligible = eligible(query: "Sort")
        XCTAssertEqual(Set(sortEligible), [
            .feature(slug: "alpha-sort"),
            .bug(reportPath: "docs/bugs/BUG-010-sort.md"),
        ])
        selection.selectAll(eligible: sortEligible)
        XCTAssertEqual(selection.count, 2)
        XCTAssertTrue(selection.allSelected(in: sortEligible))
        XCTAssertTrue(store.issueArchive.isEmpty, "Select All must not archive records")

        // DEC-001: Select None clears the entire selection without changing filters or archiving.
        selection.selectNone()
        XCTAssertTrue(selection.isEmpty)
        XCTAssertTrue(store.issueArchive.isEmpty, "Select None must not archive records")

        // Select All under Current filter `Bugs` selects only closed bugs (replaces any prior selection).
        selection.toggle(.feature(slug: "gamma-done"), eligible: true)
        store.issueFilter = IssueFilter([.bugs])
        let bugEligible = eligible(query: "")
        selection.selectAll(eligible: bugEligible)
        XCTAssertEqual(selection.ids, [
            .bug(reportPath: "docs/bugs/BUG-010-sort.md"),
            .bug(reportPath: "docs/bugs/BUG-012-other.md"),
        ], "Select All replaces previous selection with matching eligible records")

        // Sorting preserves selection; switching filter to Open prunes hidden closed selections.
        store.issueSort = IssueSort(field: .priority, descending: false)
        XCTAssertEqual(selection.prune(keeping: Set(eligible(query: ""))), 0, "sorting preserves bulk archive selection")
        store.issueFilter = IssueFilter([.open])
        XCTAssertEqual(selection.prune(keeping: Set(eligible(query: ""))), 2)
        XCTAssertTrue(selection.isEmpty)

        // Archiving selected closed items across both sections moves only those records to Archive.
        store.issueFilter = IssueFilter()
        let filteredForBulk = eligible(query: "Sort")
        selection.selectAll(eligible: filteredForBulk)
        let moved = store.archiveIssues(selection.ids)
        selection.selectNone()
        XCTAssertEqual(moved, 2)
        XCTAssertEqual(store.archivedFeatures().map(\.slug), ["alpha-sort"])
        XCTAssertEqual(store.archivedBugs().map(\.key), ["BUG-010"])
        XCTAssertEqual(Set(store.listedFeatures().map(\.slug)), ["beta-open", "gamma-done"])
        XCTAssertEqual(Set(store.listedBugs().map(\.key)), ["BUG-011", "BUG-012"])
    }

    // MARK: - Archive sections, search, sort, open, restore, and DEC-002 reset (AC3, DEC-002)

    @MainActor
    func testIssueArchiveViewSearchSortOpenRestoreAndDEC002Reset() throws {
        let suiteName = "issue-archive-view-" + UUID().uuidString
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suiteName))
        defer { defaults.removePersistentDomain(forName: suiteName) }
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("issue-archive-view-" + UUID().uuidString, isDirectory: true)
        defer { try? FileManager.default.removeItem(at: root) }

        try writeArchiveFeatureFixtures([
            ("doc-contents", "Document Contents", "implemented", "low", "2026-12-10", "#84"),
            ("editor-search", "Editor Search", "verified", "critical", "2026-12-06", "#77"),
            ("current-open", "Current Open", "backlog", "medium", "2026-12-22", "#99"),
        ], under: root)
        try writeArchiveBugFixtures([
            ("BUG-017-date.md", "BUG-017", "Date sort shuffles rows", "fixed", "medium", "2026-12-08", "#82"),
            ("BUG-012-jump.md", "BUG-012", "Heading jumps on reopen", "closed", "critical", "2026-12-01", "#69"),
        ], under: root)

        let store = FeatureStore(settings: Settings(defaults))
        store.setup(root: root)
        store.reloadSync()
        defer { store.reset() }

        XCTAssertEqual(store.archiveIssues([
            .feature(slug: "doc-contents"),
            .feature(slug: "editor-search"),
            .bug(reportPath: "docs/bugs/BUG-017-date.md"),
            .bug(reportPath: "docs/bugs/BUG-012-jump.md"),
        ]), 4)

        // Current funnel filters (e.g. Closed or Open or Bugs) must NOT hide archived records in Archive.
        store.issueFilter = IssueFilter([.open, .bugs])
        XCTAssertEqual(store.archivedFeatures().count, 2)
        XCTAssertEqual(store.archivedBugs().count, 2)

        // Sorting applies inside Archive's Features and Bugs sections.
        store.issueSort = IssueSort(field: .date, descending: true)
        XCTAssertEqual(store.archivedFeatures().map(\.slug), ["doc-contents", "editor-search"])
        XCTAssertEqual(store.archivedBugs().map(\.key), ["BUG-017", "BUG-012"])

        store.issueSort = IssueSort(field: .priority, descending: true)
        XCTAssertEqual(store.archivedFeatures().map(\.slug), ["editor-search", "doc-contents"])
        XCTAssertEqual(store.archivedBugs().map(\.key), ["BUG-012", "BUG-017"])

        // Search inside Archive matches title/slug/key across sections.
        let query = "Search"
        let matchedFeatures = store.archivedFeatures().filter { ($0.title + " " + $0.slug).localizedCaseInsensitiveContains(query) }
        let matchedBugs = store.archivedBugs().filter { ($0.title + " " + $0.key).localizedCaseInsensitiveContains(query) }
        XCTAssertEqual(matchedFeatures.map(\.slug), ["editor-search"])
        XCTAssertTrue(matchedBugs.isEmpty)

        // DEC-002: With Closed selected in Current, an Archive search with no results triggers
        // "Clear Search and Reset Current Filters", clearing the query and resetting Current filters to default (persisted).
        store.issueFilter = IssueFilter([.closed])
        var archiveSearch = "workspace export"
        let noMatchFeatures = store.archivedFeatures().filter { ($0.title + " " + $0.slug).localizedCaseInsensitiveContains(archiveSearch) }
        let noMatchBugs = store.archivedBugs().filter { ($0.title + " " + $0.key).localizedCaseInsensitiveContains(archiveSearch) }
        XCTAssertTrue(noMatchFeatures.isEmpty && noMatchBugs.isEmpty)

        IssueArchive.clearSearchAndResetCurrentFilters(query: &archiveSearch, filter: &store.issueFilter)
        XCTAssertEqual(archiveSearch, "")
        XCTAssertTrue(store.issueFilter.isDefault, "Current filters must reset to default (DEC-002)")
        // Verify the reset persisted to per-project settings across restart.
        let reloaded = FeatureStore(settings: Settings(defaults))
        reloaded.setup(root: root)
        reloaded.reloadSync()
        defer { reloaded.reset() }
        XCTAssertTrue(reloaded.issueFilter.isDefault)
        XCTAssertEqual(reloaded.archivedIssueCount, 4)

        // Opening and restoring archived records preserves exact lifecycle status, ID, path, and links.
        let archivedFeature = try XCTUnwrap(store.feature("editor-search"))
        let archivedBug = try XCTUnwrap(store.bug(at: root.appendingPathComponent("docs/bugs/BUG-012-jump.md")))
        XCTAssertEqual(archivedFeature.status, "verified")
        XCTAssertEqual(archivedFeature.issueNumbers, [77])
        XCTAssertEqual(archivedBug.status, "closed")
        XCTAssertEqual(archivedBug.issueNumbers, [69])

        XCTAssertTrue(store.restoreFeature(archivedFeature))
        XCTAssertTrue(store.restoreBug(archivedBug))
        XCTAssertFalse(store.isArchived(archivedFeature))
        XCTAssertFalse(store.isArchived(archivedBug))
        XCTAssertTrue(store.listedFeatures().contains { $0.slug == "editor-search" && $0.status == "verified" })
        XCTAssertTrue(store.listedBugs().contains { $0.key == "BUG-012" && $0.status == "closed" })
        XCTAssertEqual(store.archivedIssueCount, 2)
    }

    // MARK: - Per-project persistence, restart, reopen auto-return, and custom workflows (AC4)

    @MainActor
    func testIssueArchivePerProjectPersistenceRestartAndReopen() async throws {
        let suiteName = "issue-archive-persist-" + UUID().uuidString
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suiteName))
        defer { defaults.removePersistentDomain(forName: suiteName) }
        let rootA = FileManager.default.temporaryDirectory.appendingPathComponent("issue-archive-projA-" + UUID().uuidString, isDirectory: true)
        let rootB = FileManager.default.temporaryDirectory.appendingPathComponent("issue-archive-projB-" + UUID().uuidString, isDirectory: true)
        defer {
            try? FileManager.default.removeItem(at: rootA)
            try? FileManager.default.removeItem(at: rootB)
        }

        // Give Project A and Project B the SAME feature slug and bug filename to prove strict per-project isolation.
        for root in [rootA, rootB] {
            try writeArchiveFeatureFixtures([
                ("shared-slug", "Shared Slug Feature", "verified", "high", "2026-12-15", "#50"),
            ], under: root)
            try writeArchiveBugFixtures([
                ("BUG-050-shared.md", "BUG-050", "Shared Bug", "closed", "medium", "2026-12-15", "#51"),
            ], under: root)
        }

        let settings = Settings(defaults)
        let storeA = FeatureStore(settings: settings)
        storeA.setup(root: rootA)
        storeA.reloadSync()
        XCTAssertTrue(storeA.archiveFeature(try XCTUnwrap(storeA.feature("shared-slug"))))
        XCTAssertTrue(storeA.archiveBug(try XCTUnwrap(storeA.bugs.first)))
        XCTAssertEqual(storeA.archivedIssueCount, 2)
        storeA.reset()

        // Project B must start with an empty archive despite having identical slug/filename.
        let storeB = FeatureStore(settings: settings)
        storeB.setup(root: rootB)
        storeB.reloadSync()
        XCTAssertEqual(storeB.archivedIssueCount, 0)
        XCTAssertEqual(storeB.listedFeatures().map(\.slug), ["shared-slug"])
        XCTAssertEqual(storeB.listedBugs().map(\.key), ["BUG-050"])
        storeB.reset()

        // Simulate app restart on Project A: archive membership survives.
        let restartedA = FeatureStore(settings: settings)
        restartedA.setup(root: rootA)
        restartedA.reloadSync()
        defer { restartedA.reset() }
        XCTAssertEqual(restartedA.archivedIssueCount, 2)
        XCTAssertTrue(restartedA.listedFeatures().isEmpty)
        XCTAssertTrue(restartedA.listedBugs().isEmpty)

        // Reopen the archived bug through MarkView lifecycle (`closed -> open` with reason):
        // MarkView detects reopening and returns it to Current automatically.
        let bugPath = "docs/bugs/BUG-050-shared.md"
        let reopenBug = await restartedA.lifecycle.request(
            .bug, "BUG-050", to: "open", actor: .human("Boris"),
            with: TransitionRequestOptions(reason: "Regression reproduced", force: false, surface: false, reportPath: bugPath, reload: true)
        )
        XCTAssertTrue(reopenBug.reachedStatus, reopenBug.explanation)
        XCTAssertFalse(restartedA.isArchived(try XCTUnwrap(restartedA.bugs.first)))
        XCTAssertEqual(restartedA.listedBugs().map(\.key), ["BUG-050"])
        XCTAssertEqual(restartedA.archivedIssueCount, 1)

        // Closing the reopened bug again must keep it in Current until explicitly archived.
        let recloseBug = await restartedA.lifecycle.request(
            .bug, "BUG-050", to: "closed", actor: .human("Boris"),
            with: TransitionRequestOptions(reason: "Fixed again", force: false, surface: false, reportPath: bugPath, reload: true)
        )
        XCTAssertTrue(recloseBug.reachedStatus, recloseBug.explanation)
        XCTAssertFalse(restartedA.isArchived(try XCTUnwrap(restartedA.bugs.first)), "reclosing must stay in Current until explicitly archived")
        XCTAssertEqual(restartedA.listedBugs().map(\.key), ["BUG-050"])

        // Reopen the archived feature externally on disk while MarkView is closed, then restart:
        // on load, MarkView detects reopening, removes it from archive, and persists the removal.
        restartedA.reset()
        let featureOverviewURL = rootA.appendingPathComponent("docs/features/shared-slug/overview.md")
        let updatedFeatureText = try String(contentsOf: featureOverviewURL, encoding: .utf8)
            .replacingOccurrences(of: "status: verified", with: "status: in-progress")
        try updatedFeatureText.write(to: featureOverviewURL, atomically: true, encoding: .utf8)

        let afterExternalReopen = FeatureStore(settings: settings)
        afterExternalReopen.setup(root: rootA)
        afterExternalReopen.reloadSync()
        defer { afterExternalReopen.reset() }
        XCTAssertEqual(afterExternalReopen.archivedIssueCount, 0)
        XCTAssertEqual(afterExternalReopen.listedFeatures().map(\.slug), ["shared-slug"])

        // Re-close the feature externally and reload: it must stay in Current until explicitly archived.
        let reclosedFeatureText = try String(contentsOf: featureOverviewURL, encoding: .utf8)
            .replacingOccurrences(of: "status: in-progress", with: "status: verified")
        try reclosedFeatureText.write(to: featureOverviewURL, atomically: true, encoding: .utf8)
        afterExternalReopen.reloadSync()
        XCTAssertFalse(afterExternalReopen.isArchived(try XCTUnwrap(afterExternalReopen.feature("shared-slug"))))
        XCTAssertEqual(afterExternalReopen.listedFeatures().map(\.slug), ["shared-slug"])
    }

    // MARK: - Custom project workflow roles and workflow reclassification (AC2, AC4)

    @MainActor
    func testIssueArchiveRespectsCustomWorkflowRolesAndReclassification() async throws {
        let suiteName = "issue-archive-custom-wf-" + UUID().uuidString
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suiteName))
        defer { defaults.removePersistentDomain(forName: suiteName) }
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("issue-archive-custom-wf-" + UUID().uuidString, isDirectory: true)
        defer { try? FileManager.default.removeItem(at: root) }

        try writeArchiveFeatureFixtures([
            ("shipped-custom", "Shipped Custom", "shipped", "high", "2026-12-15", "#601"),
            ("wip-custom", "WIP Custom", "building", "medium", "2026-12-14", "#602"),
        ], under: root)

        let custom = ProjectWorkflow(
            schema: ProjectWorkflow.currentSchema,
            revision: 1,
            name: "Custom Delivery",
            feature: IssueLifecycleDefinition(
                statuses: [
                    WorkflowStatus(id: "queued", title: "Queued", role: .notStarted),
                    WorkflowStatus(id: "building", title: "Building", role: .active),
                    WorkflowStatus(id: "shipped", title: "Shipped", role: .completed),
                ],
                rules: [
                    LifecycleRule(from: ["queued"], to: "building", kind: .start, needs: [.human: []]),
                    LifecycleRule(from: ["building"], to: "shipped", kind: .completion,
                                  needs: [.human: [.deliveryEvidence], .ai: [.deliveryEvidence], .system: [.deliveryEvidence]]),
                    LifecycleRule(from: ["shipped"], to: "building", kind: .reopen, needs: [.human: [.reason]]),
                ]
            ),
            bug: ProjectWorkflow.standard.bug,
            variants: ProjectWorkflow.standard.variants,
            defaultFeatureVariant: ProjectWorkflow.standard.defaultFeatureVariant,
            defaultBugVariant: ProjectWorkflow.standard.defaultBugVariant
        )
        _ = try ProjectWorkflowStore(projectRoot: root).save(custom, expectedRevision: 0)

        let store = FeatureStore(settings: Settings(defaults))
        store.setup(root: root)
        store.reloadSync()
        defer { store.reset() }

        let shipped = try XCTUnwrap(store.feature("shipped-custom"))
        let wip = try XCTUnwrap(store.feature("wip-custom"))
        XCTAssertTrue(store.canArchive(shipped), "custom completed role must be archivable")
        XCTAssertFalse(store.canArchive(wip), "custom active role must not be archivable")
        XCTAssertTrue(store.archiveFeature(shipped))
        XCTAssertEqual(store.archivedFeatures().map(\.slug), ["shipped-custom"])

        // Editing the workflow so `shipped` becomes `.active` must immediately return the archived feature to Current.
        var reclassified = store.lifecycle.workflow
        reclassified.feature = IssueLifecycleDefinition(
            statuses: [
                WorkflowStatus(id: "queued", title: "Queued", role: .notStarted),
                WorkflowStatus(id: "building", title: "Building", role: .active),
                WorkflowStatus(id: "shipped", title: "Shipped", role: .active),
                WorkflowStatus(id: "accepted", title: "Accepted", role: .completed),
            ],
            rules: [
                LifecycleRule(from: ["queued"], to: "building", kind: .start, needs: [.human: []]),
                LifecycleRule(from: ["queued", "building"], to: "shipped", kind: .start, needs: [.human: []]),
                LifecycleRule(from: ["building", "shipped"], to: "accepted", kind: .completion,
                              needs: [.human: [.deliveryEvidence], .ai: [.deliveryEvidence], .system: [.deliveryEvidence]]),
                LifecycleRule(from: ["accepted"], to: "building", kind: .reopen, needs: [.human: [.reason]]),
            ]
        )
        var saved = store.lifecycle.saveWorkflow(reclassified, by: .human("Boris"))
        for _ in 0..<50 {
            if case .failure(.notEditable) = saved {
                try await Task.sleep(nanoseconds: 20_000_000)
                saved = store.lifecycle.saveWorkflow(reclassified, by: .human("Boris"))
            } else {
                break
            }
        }
        if case .failure(let error) = saved {
            return XCTFail("Expected workflow save to succeed, got \(error)")
        }
        XCTAssertFalse(store.isArchived(shipped), "reclassifying status out of finished roles must return archived record to Current")
        XCTAssertEqual(Set(store.listedFeatures().map(\.slug)), ["shipped-custom", "wip-custom"])
    }

    // MARK: - Coexistence with #596, duplicate IDs, direct links, file immutability, and GitHub Sync (AC5)

    @MainActor
    func testIssueArchiveCoexistenceWithBulkBugStatusDirectLinksAndGitHubSync() async throws {
        let suiteName = "issue-archive-coexist-" + UUID().uuidString
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suiteName))
        defer { defaults.removePersistentDomain(forName: suiteName) }
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("issue-archive-coexist-" + UUID().uuidString, isDirectory: true)
        defer { try? FileManager.default.removeItem(at: root) }

        try writeArchiveFeatureFixtures([
            ("archived-feat", "Archived Feature", "verified", "high", "2026-12-15", "#501"),
        ], under: root)
        try writeArchiveBugFixtures([
            ("BUG-500-a.md", "BUG-500", "Duplicate ID A", "fixed", "high", "2026-12-15", "#502"),
            ("BUG-500-b.md", "BUG-500", "Duplicate ID B", "open", "medium", "2026-12-14", "#503"),
            ("BUG-501-open.md", "BUG-501", "Open Bug For Bulk Close", "open", "low", "2026-12-13", "#504"),
        ], under: root)

        let featureURL = root.appendingPathComponent("docs/features/archived-feat/overview.md")
        let bugAURL = root.appendingPathComponent("docs/bugs/BUG-500-a.md")
        let originalFeatureMarkdown = try String(contentsOf: featureURL, encoding: .utf8)
        let originalBugAMarkdown = try String(contentsOf: bugAURL, encoding: .utf8)

        let store = FeatureStore(settings: Settings(defaults))
        store.setup(root: root)
        store.reloadSync()
        defer { store.reset() }

        let feature = try XCTUnwrap(store.feature("archived-feat"))
        let bugA = try XCTUnwrap(store.bug(at: bugAURL))
        let bugB = try XCTUnwrap(store.bug(at: root.appendingPathComponent("docs/bugs/BUG-500-b.md")))

        // Archive feature and ONLY BUG-500-a (leaving twin BUG-500-b in Current).
        XCTAssertTrue(store.archiveFeature(feature))
        XCTAssertTrue(store.archiveBug(bugA))
        XCTAssertTrue(store.isArchived(bugA))
        XCTAssertFalse(store.isArchived(bugB), "archiving one duplicate-ID bug report must not archive its twin")
        XCTAssertEqual(Set(store.listedBugs().map { store.relativePath($0.url) }), [
            "docs/bugs/BUG-500-b.md",
            "docs/bugs/BUG-501-open.md",
        ])

        // #596 bulk status selection prunes archived bug A when it leaves Current, and closing remaining open bugs leaves them in Current.
        var bulkStatusSel = BugStatusSelection()
        bulkStatusSel.selectAll(["docs/bugs/BUG-500-a.md", "docs/bugs/BUG-500-b.md", "docs/bugs/BUG-501-open.md"])
        let pruned = bulkStatusSel.prune(keeping: Set(store.listedBugs().map { store.relativePath($0.url) }))
        XCTAssertEqual(pruned, 1)
        XCTAssertFalse(bulkStatusSel.contains("docs/bugs/BUG-500-a.md"))

        let selectedForClose = bulkStatusSel.selectedBugs(in: store.listedBugs()) { store.relativePath($0.url) }
        let summary = await BulkBugStatusRunner.run(store: store, bugs: selectedForClose, to: "closed", sharedReason: "Closing batch")
        XCTAssertEqual(summary.changedCount, 2)
        XCTAssertEqual(store.listedBugs().count, 2, "closing via #596 leaves bugs in Current until explicitly archived")
        XCTAssertTrue(store.canArchive(try XCTUnwrap(store.bug(at: bugB.url))))

        // Direct links and Markdown content remain completely intact for archived records.
        XCTAssertEqual(store.locate(featureURL)?.feature.slug, "archived-feat")
        XCTAssertEqual(store.bug(at: bugAURL)?.key, "BUG-500")
        XCTAssertEqual(try String(contentsOf: featureURL, encoding: .utf8), originalFeatureMarkdown)
        XCTAssertEqual(try String(contentsOf: bugAURL, encoding: .utf8), originalBugAMarkdown)

        // GitHub Sync operates on full `store.features` + `store.bugs` and therefore includes archived records.
        let syncItems = store.lifecycle.withRoles(
            IssueSyncLoader.items(features: store.features.map(\.folder), bugs: store.bugs.map(\.url))
        )
        let syncPlan = IssueSyncPlan(items: syncItems, origin: "t-boris/MarkView")
        let lookupNumbers = Set(syncPlan.lookups.map(\.number))
        XCTAssertEqual(lookupNumbers, [501, 502, 503, 504], "GitHub Sync must include archived features and bugs")

        // Restoring leaves Markdown files byte-for-byte identical.
        XCTAssertTrue(store.restoreFeature(feature))
        XCTAssertTrue(store.restoreBug(bugA))
        XCTAssertEqual(try String(contentsOf: featureURL, encoding: .utf8), originalFeatureMarkdown)
        XCTAssertEqual(try String(contentsOf: bugAURL, encoding: .utf8), originalBugAMarkdown)
    }

    // MARK: - Stored membership edge cases (AC4)

    /// A record whose file is briefly missing (moved away and back, or a read between writes) keeps its archive membership, and a
    /// stored archive holding keys this version does not understand loads only the valid ones and rewrites them on the next change.
    @MainActor
    func testIssueArchiveKeepsMembershipWhileRecordMissingAndDropsUnknownStoredKeys() throws {
        let suiteName = "issue-archive-edges-" + UUID().uuidString
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suiteName))
        defer { defaults.removePersistentDomain(forName: suiteName) }
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("issue-archive-edges-" + UUID().uuidString, isDirectory: true)
        let parked = FileManager.default.temporaryDirectory.appendingPathComponent("issue-archive-parked-" + UUID().uuidString, isDirectory: true)
        defer {
            try? FileManager.default.removeItem(at: root)
            try? FileManager.default.removeItem(at: parked)
        }
        try writeArchiveFeatureFixtures([
            ("done-feature", "Done Feature", "verified", "medium", "2026-12-10", "#60"),
        ], under: root)
        try writeArchiveBugFixtures([
            ("BUG-060-closed.md", "BUG-060", "Closed Bug", "closed", "low", "2026-12-10", "#61"),
            ("BUG-061-open.md", "BUG-061", "Open Bug", "open", "low", "2026-12-11", "#62"),
        ], under: root)

        let settings = Settings(defaults)
        let store = FeatureStore(settings: settings)
        store.setup(root: root)
        store.reloadSync()
        let closedBug = try XCTUnwrap(store.bugs.first { $0.key == "BUG-060" })
        let bugID = store.archiveID(for: closedBug)
        XCTAssertTrue(store.archiveFeature(try XCTUnwrap(store.feature("done-feature"))))
        XCTAssertTrue(store.archiveBug(closedBug))

        // The bug's file disappears for a moment: the reload neither lists it nor drops it from the archive.
        try FileManager.default.createDirectory(at: parked, withIntermediateDirectories: true)
        let parkedURL = parked.appendingPathComponent(closedBug.url.lastPathComponent)
        try FileManager.default.moveItem(at: closedBug.url, to: parkedURL)
        store.reloadSync()
        XCTAssertNil(store.bugs.first { $0.key == "BUG-060" })
        XCTAssertTrue(store.issueArchive.contains(bugID), "a record missing from one read keeps its archive membership")
        try FileManager.default.moveItem(at: parkedURL, to: closedBug.url)
        store.reloadSync()
        let returned = try XCTUnwrap(store.bugs.first { $0.key == "BUG-060" })
        XCTAssertTrue(store.isArchived(returned))
        XCTAssertEqual(store.listedBugs().map(\.key), ["BUG-061"])
        XCTAssertEqual(store.archivedBugs().map(\.key), ["BUG-060"])
        store.reset()

        // The stored value gains keys from another version or a hand edit; the restarted store keeps only the valid ones.
        let storedName = try XCTUnwrap(defaults.dictionaryRepresentation().keys.first { $0.hasPrefix("features.issues.archive.") })
        let valid = try XCTUnwrap(defaults.stringArray(forKey: storedName))
        XCTAssertEqual(valid, ["bug:" + "docs/bugs/BUG-060-closed.md", "feature:done-feature"])
        defaults.set(valid + ["", "bug:", "feature:", "task:legacy-item", "feature-done-feature"], forKey: storedName)
        let restarted = FeatureStore(settings: settings)
        restarted.setup(root: root)
        restarted.reloadSync()
        defer { restarted.reset() }
        XCTAssertEqual(restarted.issueArchive.count, 2)
        XCTAssertEqual(restarted.archivedIssueCount, 2)
        XCTAssertTrue(restarted.listedFeatures().isEmpty)
        XCTAssertEqual(restarted.listedBugs().map(\.key), ["BUG-061"])

        // The next change writes back the valid keys only.
        XCTAssertTrue(restarted.restoreFeature(try XCTUnwrap(restarted.feature("done-feature"))))
        XCTAssertEqual(defaults.stringArray(forKey: storedName), ["bug:" + "docs/bugs/BUG-060-closed.md"])
    }

    // MARK: - Helpers

    private func writeArchiveFeatureFixtures(_ fixtures: [(slug: String, title: String, status: String, priority: String, created: String, issue: String)],
                                             under root: URL) throws {
        for item in fixtures {
            let dir = root.appendingPathComponent("docs/features/\(item.slug)", isDirectory: true)
            try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
            let markdown = """
                ---
                type: feature
                id: \(item.slug)
                title: \(item.title)
                status: \(item.status)
                priority: \(item.priority)
                created: \(item.created)
                issue: "\(item.issue)"
                schema: 1
                ---

                # \(item.title)

                ## Idea

                Fixture for \(item.slug).
                """
            try markdown.write(to: dir.appendingPathComponent("overview.md"), atomically: true, encoding: .utf8)
        }
    }

    private func writeArchiveBugFixtures(_ fixtures: [(file: String, key: String, title: String, status: String, severity: String, created: String, issue: String)],
                                         under root: URL) throws {
        let dir = root.appendingPathComponent("docs/bugs", isDirectory: true)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        for item in fixtures {
            let markdown = """
                ---
                type: bug
                id: \(item.key)
                title: \(item.title)
                status: \(item.status)
                severity: \(item.severity)
                created: \(item.created)
                issue: "\(item.issue)"
                schema: 1
                ---

                # \(item.title)

                ## Summary

                Fixture for \(item.key).
                """
            try markdown.write(to: dir.appendingPathComponent(item.file), atomically: true, encoding: .utf8)
        }
    }
}
