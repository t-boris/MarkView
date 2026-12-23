import Foundation
import MarkViewCore
import XCTest
@testable import MarkView

extension EditorHostTests {
    @MainActor func testQARunArchiveOwnership() async throws {
        try await QAArchiveChecks().run()
    }

    func testQARetentionAndCleanup() async throws {
        // Checks for MarkView/Models/QA/QARunRetention.swift, QARunCleanup.swift and the run deletion of QAStore.swift (feature end-to-end-qa, Q-010),
        // using the app test host. The rule is checked on plain values, with deliberately wrong rules that the same checks must
        // reject; the deletion on real folders in a temp directory (including links that lead out of the runs folder); the whole path on a fake
        // bug sink and on bug files that are really on disk. Temp folders only.
        let checks = QARetentionChecks()
        checks.ruleChecks()
        checks.keyChecks()
        try checks.storeChecks()
        try await checks.cleanupChecks()
        try await checks.cockpitChecks()
        try await checks.indexChecks()
    }
}

@MainActor final class QAArchiveChecks {
    func check(_ condition: Bool, _ message: String, line: UInt = #line) {
        XCTAssertTrue(condition, message, line: line)
    }

    @MainActor func waitFor(_ seconds: Double = 10, _ condition: () -> Bool) async -> Bool {
        let end = Date().addingTimeInterval(seconds)
        while Date() < end {
            if condition() { return true }
            try? await Task.sleep(nanoseconds: 25_000_000)
        }
        return condition()
    }

    let base = Date(timeIntervalSince1970: 1_790_000_000)
    func runName(_ n: Int) -> String { String(format: "20261110-10%02d00-", n % 60) + "aa11" }

    func makeRun(_ root: URL, _ n: Int) throws {
        let record = QARunRecord(id: runName(n), scenarioID: "checkout", targetID: "local", targetKind: .local, selected: ["n1"],
                                 startedAt: base.addingTimeInterval(Double(n) * 60), finishedAt: base.addingTimeInterval(Double(n) * 60 + 30))
        try QAStore.saveRun(record, root: root)
    }

    func run() async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("qa-archive-\(UUID().uuidString)", isDirectory: true).resolvingSymlinksInPath()
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }
        for n in 1...3 { try makeRun(root, n) }
        let archive = QARunArchive()
        archive.root = root
        archive.runLinks = CockpitRunLinks()
        archive.bugFiler = QABugFiler(sink: QARetentionKeysSink([], slow: false))
        archive.reload(scenarioID: "checkout")
        check(await waitFor { archive.runs.count == 3 }, "the archive reads the runs of the scenario")

        await checkDeletionQuestion(archive, root: root)
        await checkEndingCancelsWork(root: root)
        await checkEndingDropsQuestion(archive)
    }

    func checkDeletionQuestion(_ archive: QARunArchive, root: URL) async {
        // Start: the size is worked out and the person is asked; one at a time.
        archive.startDeletionPlan([runName(1), runName(2)], title: "Delete two runs?", action: "Delete runs")
        check(archive.cleaning, "working out a deletion shows that it works")
        archive.startDeletionPlan([runName(3)], title: "Delete one run?", action: "Delete run")
        check(await waitFor { archive.deleteQuestion != nil && !archive.cleaning }, "the question appears when the work is done")
        check(archive.deleteQuestion?.plan.runIDs == [runName(1), runName(2)] && archive.deleteQuestion?.title == "Delete two runs?",
              "a second start while one works was dropped")
        check(archive.runs.count == 3, "nothing is deleted until the person says yes")

        // No: the question goes and the runs stay.
        archive.dismissDeleteQuestion()
        check(archive.deleteQuestion == nil && archive.runs.count == 3, "a no leaves the runs")

        // Yes: the runs go, the list is read again, the work ends.
        archive.startDeletionPlan([runName(1), runName(2)], title: "Delete two runs?", action: "Delete runs")
        check(await waitFor { archive.deleteQuestion != nil }, "asked again")
        if let asked = archive.deleteQuestion {
            archive.startDeletion(asked)
            check(archive.cleaning && archive.deleteQuestion == nil, "a yes shows that the deletion works and the question is gone")
        }
        check(await waitFor { !archive.cleaning && archive.runs.map(\.id) == [runName(3)] }, "the deletion removes the runs and the list is read again")
        check(archive.cleanupProblem == nil && QAStore.loadRuns(root).map(\.id) == [runName(3)], "and nothing went wrong")
    }

    func checkEndingCancelsWork(root: URL) async {
        // End: the work still under way stops and nothing it would have said comes after.
        let slow = QARunArchive()
        slow.root = root
        slow.runLinks = CockpitRunLinks()
        slow.bugFiler = QABugFiler(sink: QARetentionKeysSink([], slow: true))
        slow.reload(scenarioID: "checkout")
        check(await waitFor { slow.runs.count == 1 }, "a second archive reads the run")
        slow.startDeletionPlan([runName(3)], title: "Delete?", action: "Delete run")
        check(slow.cleaning, "the work under way shows that it works")
        slow.end()
        check(!slow.cleaning, "ending the archive ends what it showed as working")
        try? await Task.sleep(nanoseconds: 800_000_000)
        check(slow.deleteQuestion == nil && !slow.cleaning, "a cancelled work writes nothing after the end")
        check(QAStore.loadRuns(root).map(\.id) == [runName(3)], "and the run is still on disk")
    }

    func checkEndingDropsQuestion(_ archive: QARunArchive) async {
        // End drops a question that is on screen, and the archive can work again afterwards.
        archive.startDeletionPlan([runName(3)], title: "Delete one run?", action: "Delete run")
        check(await waitFor { archive.deleteQuestion != nil }, "a question is on screen")
        archive.end()
        check(archive.deleteQuestion == nil, "ending the archive takes the question away")
        archive.startDeletionPlan([runName(3)], title: "Delete one run?", action: "Delete run")
        check(await waitFor { archive.deleteQuestion != nil }, "and the archive asks again afterwards")
        archive.end()
    }
}

final class QARetentionChecks {
    func check(_ message: String, _ condition: Bool, line: UInt = #line) {
        XCTAssertTrue(condition, message, line: line)
    }

    let base = Date(timeIntervalSince1970: 1_790_000_000)

    /// A run id as the app makes them: `yyyyMMdd-HHmmss-xxxx`; `n` minutes after the first one.
    func runName(_ n: Int, suffix: String = "aa11") -> String { String(format: "20261110-10%02d00-", n % 60) + suffix }

    func entry(_ n: Int, finished: Bool = true, at: Date? = nil, suffix: String = "aa11") -> QARunRetention.Entry {
        QARunRetention.Entry(id: runName(n, suffix: suffix), startedAt: at ?? base.addingTimeInterval(Double(n) * 60), isFinished: finished)
    }

    func names(_ numbers: [Int]) -> [String] { numbers.map { runName($0) } }

    typealias Rule = (_ runs: [QARunRetention.Entry], _ named: Set<String>, _ running: String?, _ keep: Int) -> [String]

    var realRule: Rule {
        { runs, named, running, keep in QARunRetention.runsToDelete(runs, referencedByBugs: named, inProgress: running, keepNewest: keep) }
    }

    func tempProject() -> URL {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("qa-retention-\(UUID().uuidString)", isDirectory: true)
        try? FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        return url.resolvingSymlinksInPath()
    }

    func record(_ n: Int, scenario: String = "checkout", finished: Bool = true) -> QARunRecord {
        QARunRecord(id: runName(n), scenarioID: scenario, targetID: "local", targetKind: .local, selected: ["n1"],
                    startedAt: base.addingTimeInterval(Double(n) * 60), finishedAt: finished ? base.addingTimeInterval(Double(n) * 60 + 30) : nil)
    }

    /// The sizes of the recording and the frame a test run is given.
    struct RunFiles {
        var video = 4000
        var frame = 700
    }

    /// Saves a run the way a finished run is saved and puts a recording and a frame in its folder; returns the bytes it holds.
    @discardableResult
    func makeRun(_ root: URL, _ n: Int, scenario: String = "checkout", finished: Bool = true, files: RunFiles = RunFiles()) throws -> Int64 {
        let saved = record(n, scenario: scenario, finished: finished)
        try QAStore.saveRun(saved, root: root)
        let folder = QAStore.runFolder(root, runID: saved.id)
        try FileManager.default.createDirectory(at: folder.appendingPathComponent("frames"), withIntermediateDirectories: true)
        try Data(repeating: 7, count: files.video).write(to: folder.appendingPathComponent("branch-1.mp4"))
        try Data(repeating: 9, count: files.frame).write(to: folder.appendingPathComponent("frames/1.png"))
        let json = (try FileManager.default.attributesOfItem(atPath: QAStore.runURL(root, runID: saved.id).path)[.size] as? NSNumber)?.int64Value ?? 0
        return json + Int64(files.video + files.frame)
    }

    func exists(_ url: URL) -> Bool { (try? FileManager.default.attributesOfItem(atPath: url.path)) != nil }

    func runFolders(_ root: URL) -> [String] {
        ((try? FileManager.default.contentsOfDirectory(atPath: QAStore.runsFolder(root).path)) ?? []).filter { !$0.hasPrefix(".") }.sorted()
    }

    func ids(_ root: URL) -> [String] { QAStore.loadRuns(root).map(\.id).sorted() }
}
