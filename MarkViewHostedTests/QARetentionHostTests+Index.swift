import Foundation
import MarkViewCore
import XCTest
@testable import MarkView

extension QARetentionChecks {
    func indexChecks() async throws {
        let bugs = FileManager.default.temporaryDirectory.appendingPathComponent("qa-retention-bugs-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: bugs) }
        check("index: a bug folder that does not exist has no keys", (try? QABugIndex.allKeys(in: bugs)) == [])
        try FileManager.default.createDirectory(at: bugs, withIntermediateDirectories: true)

        try writeBugReports(in: bugs)
        try checkIndexedKeys(in: bugs)
        try await checkWholePath(bugs: bugs)
    }

    func writeBugReports(in bugs: URL) throws {
        /// A report as the app files it (BugReportWriter, with the fields QABugFiler.fields gives it) ...
        func filed(_ id: String, key: String, run: String) throws {
            var draft = BugReportDraft(title: "QA failed: \(id)", body: "# QA failed\n\nText", status: "open", severity: "high", reporter: "Tester", provenance: "Created by End-to-End QA")
            draft.fields = [(key: QABugIndex.keyField, value: key), (key: QABugIndex.runField, value: run), (key: QABugIndex.outcomeField, value: "failed")]
            try BugReportWriter.write(draft, id: id, slug: "qa-failed", created: "2026-11-10", in: bugs)
        }
        /// ... and a report written by hand.
        func report(_ file: String, _ front: [String]) throws {
            try (["---"] + front + ["---", "", "# A bug"]).joined(separator: "\n").write(to: bugs.appendingPathComponent(file), atomically: true, encoding: .utf8)
        }
        let old = runName(1), middle = runName(2), recent = runName(8)
        try filed("BUG-002", key: QABugDrafts.key(run: middle, finding: "f1"), run: middle)
        try filed("BUG-001", key: QABugDrafts.key(run: old, branch: "n1>n2"), run: old)
        try report("BUG-003-c.md", ["id: BUG-003", "title: Not from QA"])
        try report("BUG-004-d.md", ["id: BUG-004", "qa_key: garbage"])
        try report("BUG-005-e.md", ["id: BUG-005", "qa_key: "])
        try report("README.md", ["qa_key: \(QABugDrafts.key(run: recent, branch: "n1"))"])
        try "not a report".write(to: bugs.appendingPathComponent("notes.txt"), atomically: true, encoding: .utf8)
        try Data([0xFF, 0xFE, 0x00]).write(to: bugs.appendingPathComponent("BUG-006-binary.md"))
    }

    func checkIndexedKeys(in bugs: URL) throws {
        let old = runName(1), middle = runName(2)
        let keys = try QABugIndex.allKeys(in: bugs)
        check("index: the keys of the reports that have one, in file-name order, the README and other files left out",
              keys == [QABugDrafts.key(run: old, branch: "n1>n2"), QABugDrafts.key(run: middle, finding: "f1"), "garbage"])
        check("index: the runs those keys name (a malformed key names none)", QARunRetention.runIDs(inBugKeys: keys) == [old, middle])

        var notAFolder: Error?
        do { _ = try QABugIndex.allKeys(in: bugs.appendingPathComponent("BUG-001-qa-failed.md")) } catch let caught { notAFolder = caught }
        check("index: a file where the folder should be is an error, not an empty list", notAFolder != nil)
    }

    func checkWholePath(bugs: URL) async throws {
        // The whole path: bugs on disk, runs on disk, a run that starts.
        let root = tempProject()
        defer { try? FileManager.default.removeItem(at: root) }
        for n in 1...8 { try makeRun(root, n) }
        let filer = QABugFiler(sink: QARetentionDiskBugs(folder: bugs))
        await QARunCleanup.prune(root: root, scenarioID: "checkout", runInProgress: runName(40, suffix: "new1"), filer: filer, links: CockpitRunLinks())
        check("whole path: the runs two bug files name stay, the newest 4 stay, the rest go", ids(root) == names([1, 2, 5, 6, 7, 8]).sorted())
        check("whole path: the runs the bug files do not name are gone from the disk", [3, 4].allSatisfy { !exists(QAStore.runFolder(root, runID: runName($0))) })

        let before = ids(root)
        await QARunCleanup.prune(root: root, scenarioID: "checkout", runInProgress: runName(40, suffix: "new1"), filer: QABugFiler(sink: QARetentionDiskBugs(folder: bugs.appendingPathComponent("BUG-001-qa-failed.md"))), links: CockpitRunLinks())
        check("whole path: a bug folder that cannot be read: nothing is deleted", ids(root) == before)
    }
}
