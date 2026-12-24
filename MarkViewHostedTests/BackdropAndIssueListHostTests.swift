import Foundation
import MarkViewCore
import os
import XCTest
@testable import MarkView


private extension WelcomeBackdrop {
    static let bugs = WelcomeBackdrop(rawValue: "bugs")!, blueprint = WelcomeBackdrop(rawValue: "blueprint")!, orbit = WelcomeBackdrop(rawValue: "orbit")!
    static let circuit = WelcomeBackdrop(rawValue: "circuit")!, launch = WelcomeBackdrop(rawValue: "launch")!, garden = WelcomeBackdrop(rawValue: "garden")!
}

extension EditorHostTests {
    func testProjectBackdropSelectionAndBoundedScan() async throws {
        checkBackdropSelection()

        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        let folder = ScratchFolder(root: root)
        try checkBackdropPlatformDetection(folder)
        try await checkBackdropScanBounds(folder)
    }

    func testIssueListingFiltersAndSort() {
        checkIssueStatusMapping()
        checkIssueFilterCombinations()
        checkStoredIssueListChoices()
        checkIssueDates()
        checkIssueDateSort()
        checkIssuePrioritySort()
        checkIssueStatusTone()
        checkIssueWorkflowRoles()
    }
}

private func issueIDs(_ items: [IssueFacts]) -> [String] { items.map(\.id) }

/// What a check may set about an issue besides its id and status.
private struct FactsDetail {
    /// A feature's priority, or a bug's severity.
    var priority = ""
    var updated = ""
    var created = ""
    var modified: Date?
    var title: String?
}

private func featureFacts(_ id: String, _ status: String, _ detail: FactsDetail = FactsDetail()) -> IssueFacts {
    IssueFacts(kind: .feature, id: id, title: detail.title ?? id, status: status, priority: detail.priority,
               updated: detail.updated, created: detail.created, modified: detail.modified)
}

private func bugFacts(_ id: String, _ status: String, _ detail: FactsDetail = FactsDetail()) -> IssueFacts {
    IssueFacts(kind: .bug, id: id, title: detail.title ?? id, status: status, priority: detail.priority,
               updated: detail.updated, created: detail.created, modified: detail.modified)
}

private func issueFilter(_ toggles: IssueFilterToggle...) -> IssueFilter { IssueFilter(Set(toggles)) }

private func shownIDs(_ f: IssueFilter, _ items: [IssueFacts]) -> [String] { issueIDs(items.filter(f.matches)) }

private func issueDay(_ s: String) -> Date { IssueSort.parseDate(s)! }

private extension EditorHostTests {
    func checkBackdropSelection() {
        var context = ProjectBackdropContext(identity: "/projects/mobile", signals: .init(platform: .ios, inspected: true), openBugs: 0, criticalBugs: 0, features: 4, completedFeatures: 1)
        expectTrue("iOS projects become a device blueprint", context.scene == .blueprint)
        context.openBugs = 9
        expectTrue("many open bugs override the platform", context.scene == .bugs && context.reason.contains("9 open bugs"))
        context.openBugs = 2; context.criticalBugs = 2
        expectTrue("multiple critical bugs surface even in a small backlog", context.scene == .bugs)
        context.criticalBugs = 0; context.openBugs = 0; context.signals.platform = .backend
        expectTrue("a backend has circuit flow", context.scene == .circuit)
        context.signals.platform = .web
        expectTrue("a web application has circuit flow", context.scene == .circuit)
        context.signals.sourceFiles = 220
        expectTrue("many moving parts form an orbital system", context.scene == .orbit)
        context.signals.platform = .ios
        expectTrue("a large mobile project keeps its device identity", context.scene == .blueprint)
        context.signals = .init(inspected: true); context.completedFeatures = 4
        expectTrue("completed work with no open bugs launches", context.scene == .launch)
        context.completedFeatures = 1
        expectTrue("a growing project has a code garden", context.scene == .garden)
        context.issuesKnown = false
        expectTrue("unloaded issues are not reported as zero bugs", !context.summary.contains("bugs"))
        let seed = context.seed
        context.openBugs = 10000; context.features = 20000
        expectTrue("project composition survives changing issue counts", context.seed == seed && context.detail == 4)
        context.identity = "/projects/other"
        expectTrue("another project has its own composition", context.seed != seed)
        expectTrue("By Project resolves to the current evidence", WelcomeBackdrop.project.scene(pick: 1, project: context) == context.scene)
        expectTrue("an empty window has a usable project-mode fallback", WelcomeBackdrop.project.scene(pick: 1) == .garden)
        expectTrue("all five new scenes can be restored", ["orbit", "blueprint", "circuit", "garden", "launch", "project"].allSatisfy { WelcomeBackdrop.stored($0).rawValue == $0 })
    }

    func checkBackdropPlatformDetection(_ folder: ScratchFolder) throws {
        let root = folder.root
        try folder.write("project.yml", "targets:\n  App:\n    platform: iOS\n")
        try folder.write("App/Scene.swift", "import UIKit\n")
        try folder.write("README.md", "# Project")
        var found = ProjectBackdropScanner.scan(root)
        expectTrue("scanner detects an iOS XcodeGen target", found.platform == .ios && found.sourceFiles == 1 && found.inspected)
        expectTrue("scanner counts languages and documentation", found.languages["Swift"] == 1 && found.documentationFiles == 1)
        try folder.write("project.yml", "targets:\n  App:\n    platform: macOS\n")
        found = ProjectBackdropScanner.scan(root)
        expectTrue("macOS does not become iOS merely because Swift is present", found.platform == .macOS)
        try FileManager.default.removeItem(at: root.appendingPathComponent("project.yml"))
        try folder.write("package.json", #"{"dependencies":{"react":"1"}}"#)
        expectTrue("web manifests are detected", ProjectBackdropScanner.scan(root).platform == .web)
        try folder.write("package.json", #"{"dependencies":{"express":"1"}}"#)
        expectTrue("backend manifests are detected", ProjectBackdropScanner.scan(root).platform == .backend)
    }

    func checkBackdropScanBounds(_ folder: ScratchFolder) async throws {
        let root = folder.root
        try FileManager.default.removeItem(at: root.appendingPathComponent("package.json"))
        try folder.write("node_modules/react-native/package.json", #"{"name":"react-native"}"#)
        try folder.write("build/ios/Generated.swift", "")
        try folder.write("Tests/Fixtures/ios/Scene.swift", "")
        let outside = root.appendingPathComponent("../outside-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: outside) }
        try FileManager.default.createDirectory(at: outside.appendingPathComponent("ios"), withIntermediateDirectories: true)
        try FileManager.default.createSymbolicLink(at: root.appendingPathComponent("linked"), withDestinationURL: outside)
        var found = ProjectBackdropScanner.scan(root)
        expectTrue("dependencies, generated output, tests and symlinks do not classify the project", found.platform == .unknown && found.sourceFiles == 1)
        try folder.write("package.json", String(repeating: " ", count: 33000) + #"{"dependencies":{"react":"1"}}"#)
        expectTrue("manifest reads are bounded", ProjectBackdropScanner.scan(root).platform == .unknown)
        try FileManager.default.removeItem(at: root.appendingPathComponent("package.json"))
        for index in 0..<2700 { try folder.write("Sources/f\(index).swift", "") }
        found = ProjectBackdropScanner.scan(root)
        expectTrue("large trees stop at the entry budget and disclose sampling", found.sampled && found.sourceFiles <= ProjectBackdropScanner.entryLimit && found.inspected)
        let cancelled = await Task {
            withUnsafeCurrentTask { $0?.cancel() }
            return ProjectBackdropScanner.scan(root)
        }.value
        expectTrue("cancelled scanning stops without publishing a completed inspection", !cancelled.inspected && cancelled.sourceFiles == 0)
    }

    /// Status mapping (REQ-001, DEC-002, DEC-005, user decision on verified/archived)
    func checkIssueStatusMapping() {
        expectTrue("bug fixed is Closed", IssueStatus.isClosed(bugFacts("b", "fixed")))
        expectTrue("bug closed is Closed", IssueStatus.isClosed(bugFacts("b", "closed")))
        expectTrue("bug fixed not under Open", !issueFilter(.open).matches(bugFacts("b", "fixed")))
        expectTrue("bug fixed under Closed", issueFilter(.closed).matches(bugFacts("b", "fixed")))
        expectTrue("bug fixing is Open", !IssueStatus.isClosed(bugFacts("b", "fixing")))
        expectTrue("feature done: Closed + Implemented", issueFilter(.closed).matches(featureFacts("f", "done")) && issueFilter(.implemented).matches(featureFacts("f", "done")))
        expectTrue("feature rejected: Closed + Not Implemented",
              issueFilter(.closed).matches(featureFacts("f", "rejected")) && issueFilter(.notImplemented).matches(featureFacts("f", "rejected")))
        expectTrue("feature verified: Closed + Implemented", IssueStatus.isClosed(featureFacts("f", "verified")) && IssueStatus.isImplemented(featureFacts("f", "verified")))
        expectTrue("feature archived: Closed, not Implemented", IssueStatus.isClosed(featureFacts("f", "archived")) && !IssueStatus.isImplemented(featureFacts("f", "archived")))
        expectTrue("feature implementing: Open", !IssueStatus.isClosed(featureFacts("f", "implementing")))
        expectTrue("missing feature status: Open", issueFilter(.open).matches(featureFacts("f", "")))
        expectTrue("missing bug status: Open", issueFilter(.open).matches(bugFacts("b", "")))
        expectTrue("unknown status: Open", issueFilter(.open).matches(featureFacts("f", "weird")) && issueFilter(.open).matches(bugFacts("b", "weird")))
        expectTrue("case-insensitive", IssueStatus.isClosed(bugFacts("b", "FIXED")) && IssueStatus.isImplemented(featureFacts("f", "Implemented")))
        expectTrue("whitespace and separators", IssueStatus.normalize("  In Progress ") == "in-progress" && IssueStatus.normalize("in_progress") == "in-progress")
        expectTrue("bug closed is not Implemented", !IssueStatus.isImplemented(bugFacts("b", "closed")))
    }

    /// Combination (DEC-006, DEC-009)
    func checkIssueFilterCombinations() {
        let all = [featureFacts("f-open", "draft"), featureFacts("f-done", "implemented"), featureFacts("f-rej", "rejected"),
                   bugFacts("b-open", "open"), bugFacts("b-fixed", "fixed")]
        expectTrue("default shows everything", shownIDs(IssueFilter(), all) == issueIDs(all))
        expectTrue("Open+Closed shows all", shownIDs(issueFilter(.open, .closed), all) == issueIDs(all))
        expectTrue("Bugs+Features shows all", shownIDs(issueFilter(.bugs, .features), all) == issueIDs(all))
        expectTrue("Bugs+Open = open bugs", shownIDs(issueFilter(.bugs, .open), all) == ["b-open"])
        expectTrue("Features+NotImplemented+Open", shownIDs(issueFilter(.features, .notImplemented, .open), all) == ["f-open"])
        expectTrue("Bugs+Implemented is empty", shownIDs(issueFilter(.bugs, .implemented), all).isEmpty)
        expectTrue("Implemented never shows bugs", !shownIDs(issueFilter(.implemented), all).contains { $0.hasPrefix("b-") })
        expectTrue("Not Implemented never shows bugs", !shownIDs(issueFilter(.notImplemented), all).contains { $0.hasPrefix("b-") })
        expectTrue("Implemented+NotImplemented = all features", shownIDs(issueFilter(.implemented, .notImplemented), all) == ["f-open", "f-done", "f-rej"])
        expectTrue("Closed+Implemented = implemented features", shownIDs(issueFilter(.closed, .implemented), all) == ["f-done"])
        expectTrue("summary", issueFilter(.bugs, .open).summary == "Open · Bugs")
        expectTrue("summary groups", issueFilter(.open, .closed, .features, .notImplemented).summary == "Open, Closed · Features · Not Implemented")
        expectTrue("default is default", IssueFilter().isDefault && !issueFilter(.open).isDefault)
        var toggled = IssueFilter(); toggled.toggle(.open); toggled.toggle(.bugs); toggled.toggle(.open)
        expectTrue("toggle", toggled == issueFilter(.bugs))
    }

    /// Persisted values (REQ-005, DEC-015)
    func checkStoredIssueListChoices() {
        expectTrue("filter round trip", IssueFilter(stored: issueFilter(.bugs, .open).storedValue) == issueFilter(.bugs, .open))
        expectTrue("filter stored in menu order", issueFilter(.bugs, .open).storedValue == ["open", "bugs"])
        expectTrue("unknown filter ids dropped", IssueFilter(stored: ["open", "gone", "bugs"]) == issueFilter(.open, .bugs))
        expectTrue("no stored filter = default", IssueFilter(stored: nil).isDefault)
        expectTrue("sort round trip", IssueSort(stored: IssueSort(field: .priority, descending: false).storedValue) == IssueSort(field: .priority, descending: false))
        expectTrue("sort stored format", IssueSort().storedValue == "date:desc")
        expectTrue("unknown sort = default", IssueSort(stored: "size:desc") == .default && IssueSort(stored: "date:up") == .default && IssueSort(stored: "garbage") == .default)
        expectTrue("no stored sort = date desc", IssueSort(stored: nil) == IssueSort(field: .date, descending: true))
    }

    /// Dates (REQ-002, DEC-011)
    func checkIssueDates() {
        expectTrue("YYYY-MM-DD parses", IssueSort.parseDate("2026-09-27") != nil)
        expectTrue("ISO date-time parses", IssueSort.parseDate("2026-09-27T10:00:00Z") != nil)
        expectTrue("ISO fractional parses", IssueSort.parseDate("2026-09-27T10:00:00.123+02:00") != nil)
        expectTrue("quoted date parses", IssueSort.parseDate("\"2026-09-27\"") != nil)
        let isoValues = ["2026-09-27T10:00:00Z", "2026-09-27T10:00:00.123+02:00"]
        let expectedDates = isoValues.map { IssueSort.parseDate($0)! }
        let dateMismatches = OSAllocatedUnfairLock(initialState: 0)
        DispatchQueue.concurrentPerform(iterations: 200) { index in
            if IssueSort.parseDate(isoValues[index % 2]) != expectedDates[index % 2] {
                dateMismatches.withLock { $0 += 1 }
            }
        }
        expectTrue("concurrent ISO date parsing remains stable", dateMismatches.withLock { $0 == 0 })
        expectTrue("invalid day rejected", IssueSort.parseDate("2026-02-31") == nil)
        expectTrue("garbage rejected", IssueSort.parseDate("yesterday") == nil && IssueSort.parseDate("") == nil)
        let mtime = issueDay("2020-01-01")
        expectTrue("updated wins", IssueSort.date(featureFacts("f", "", .init(updated: "2026-09-27", created: "2026-01-01", modified: mtime))) == issueDay("2026-09-27"))
        expectTrue("created next", IssueSort.date(featureFacts("f", "", .init(created: "2026-01-01", modified: mtime))) == issueDay("2026-01-01"))
        expectTrue("invalid updated falls through", IssueSort.date(featureFacts("f", "", .init(updated: "soon", created: "2026-01-01"))) == issueDay("2026-01-01"))
        expectTrue("mtime last", IssueSort.date(featureFacts("f", "", .init(modified: mtime))) == mtime)
    }

    func checkIssueDateSort() {
        let dated = [featureFacts("a", "", .init(updated: "2026-03-01")), featureFacts("b", "", .init(created: "2026-05-01")),
                     featureFacts("c", "", .init(modified: issueDay("2026-04-01"))), featureFacts("none", "")]
        expectTrue("date desc (default)", issueIDs(IssueSort().sorted(dated) { $0 }) == ["b", "c", "a", "none"])
        expectTrue("date asc, missing last", issueIDs(IssueSort(field: .date, descending: false).sorted(dated) { $0 }) == ["a", "c", "b", "none"])
        // BUG-017: a day's bugs tie on `created`; they keep their filing order, not their titles' order.
        let sameDay = [bugFacts("BUG-9", "", .init(created: "2026-01-01", title: "Zeta")), bugFacts("BUG-21", "", .init(created: "2026-01-01", title: "Alpha")),
                       bugFacts("BUG-10", "", .init(created: "2026-01-01", modified: issueDay("2026-02-01"), title: "Beta"))]
        expectTrue("same day: newest id first", issueIDs(IssueSort().sorted(sameDay) { $0 }) == ["BUG-21", "BUG-10", "BUG-9"])
        expectTrue("same day, oldest first: oldest id first", issueIDs(IssueSort(field: .date, descending: false).sorted(sameDay) { $0 }) == ["BUG-9", "BUG-10", "BUG-21"])
        expectTrue("same day ties ignore titles", issueIDs(IssueSort().sorted([featureFacts("a", "", .init(created: "2026-01-01", title: "zzz")),
                                                                    featureFacts("b", "", .init(created: "2026-01-01", title: "aaa"))]) { $0 }) == ["b", "a"])
    }

    /// Priority (REQ-002, DEC-007)
    func checkIssuePrioritySort() {
        expectTrue("bug scale", IssueSort.priorityRank(bugFacts("b", "", .init(priority: "Blocker"))) == 4 && IssueSort.priorityRank(bugFacts("b", "", .init(priority: "normal"))) == 2
              && IssueSort.priorityRank(bugFacts("b", "", .init(priority: "trivial"))) == 1)
        expectTrue("feature scale", IssueSort.priorityRank(featureFacts("f", "", .init(priority: "P0"))) == 4 && IssueSort.priorityRank(featureFacts("f", "", .init(priority: " High "))) == 3)
        expectTrue("unknown priority empty", IssueSort.priorityRank(featureFacts("f", "", .init(priority: "urgent-ish"))) == nil && IssueSort.priorityRank(bugFacts("b", "")) == nil)
        let prioritized = [bugFacts("low", "", .init(priority: "low")), featureFacts("none", ""), featureFacts("crit", "", .init(priority: "p0")),
                           bugFacts("high", "", .init(priority: "high")), bugFacts("unknown", "", .init(priority: "whatever"))]
        let desc = issueIDs(IssueSort(field: .priority, descending: true).sorted(prioritized) { $0 })
        let asc = issueIDs(IssueSort(field: .priority, descending: false).sorted(prioritized) { $0 })
        expectTrue("priority desc", Array(desc.prefix(3)) == ["crit", "high", "low"])
        expectTrue("priority asc reverses valued items", Array(asc.prefix(3)) == ["low", "high", "crit"])
        expectTrue("empty priority last both ways", Set(desc.suffix(2)) == ["none", "unknown"] && Set(asc.suffix(2)) == ["none", "unknown"])
        let samePriority = [bugFacts("old", "", .init(priority: "high", created: "2026-01-01")), bugFacts("new", "", .init(priority: "high", created: "2026-06-01"))]
        expectTrue("priority ties: newest first", issueIDs(IssueSort(field: .priority, descending: false).sorted(samePriority) { $0 }) == ["new", "old"])
        let samePriorityDay = [bugFacts("BUG-2", "", .init(priority: "high", created: "2026-01-01")), bugFacts("BUG-11", "", .init(priority: "high", created: "2026-01-01"))]
        expectTrue("priority and date ties: newest id first", issueIDs(IssueSort(field: .priority, descending: false).sorted(samePriorityDay) { $0 }) == ["BUG-11", "BUG-2"])
    }

    /// Badge tone
    func checkIssueStatusTone() {
        expectTrue("tone done", IssueStatus.tone(bugFacts("b", "fixed")) == .done && IssueStatus.tone(featureFacts("f", "verified")) == .done)
        expectTrue("tone dropped", IssueStatus.tone(featureFacts("f", "rejected")) == .dropped)
        expectTrue("tone active", IssueStatus.tone(featureFacts("f", "implementing")) == .active && IssueStatus.tone(bugFacts("b", "fixing")) == .active)
        expectTrue("tone open", IssueStatus.tone(bugFacts("b", "")) == .open)
    }

    /// A status of the project's workflow is read by its role, whatever it is called (feature-3).
    func checkIssueWorkflowRoles() {
        func roled(_ kind: IssueFacts.Kind, _ status: String, _ role: LifecycleRole) -> IssueFacts {
            var facts = kind == .feature ? featureFacts("f", status) : bugFacts("b", status)
            facts.role = role
            return facts
        }
        expectTrue("a completed role is closed and implemented under any name", IssueStatus.isClosed(roled(.feature, "shipped", .completed)) && IssueStatus.isImplemented(roled(.feature, "shipped", .completed)))
        expectTrue("a cancelled role is closed but not implemented", IssueStatus.isClosed(roled(.feature, "dropped", .cancelled)) && !IssueStatus.isImplemented(roled(.feature, "dropped", .cancelled)))
        expectTrue("an active role is open and active under any name", !IssueStatus.isClosed(roled(.bug, "in-review", .active)) && IssueStatus.tone(roled(.bug, "in-review", .active)) == .active)
        expectTrue("a not-started role is open even when the name sounds finished", !IssueStatus.isClosed(roled(.bug, "closed", .notStarted)) && IssueStatus.tone(roled(.bug, "closed", .notStarted)) == .open)
        expectTrue("the role beats the old name for active work too", IssueStatus.tone(roled(.feature, "implementing", .notStarted)) == .open)
        expectTrue("a completed bug and a completed feature are done, a cancelled feature is dropped",
              IssueStatus.tone(roled(.bug, "done", .completed)) == .done && IssueStatus.tone(roled(.feature, "live", .completed)) == .done && IssueStatus.tone(roled(.feature, "shelved", .cancelled)) == .dropped)
        expectTrue("a bug is never implemented", !IssueStatus.isImplemented(roled(.bug, "done", .completed)))
        expectTrue("a status without a role is still read by name", IssueStatus.isClosed(featureFacts("f", "rejected")))
    }
}
