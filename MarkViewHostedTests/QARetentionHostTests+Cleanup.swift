import Foundation
import MarkViewCore
import XCTest
@testable import MarkView

extension QARetentionChecks {
    func cleanupChecks() async throws {
        let current = runName(40, suffix: "new1")

        try await checkPruningKeepsNamedAndNewest(current: current)
        try await checkUnreadableReportsDeleteNothing(current: current)
        try await checkUnfinishedRunStays(current: current)
        try await checkUnreadableRunsAreLeftAlone(current: current)
        try await checkDeletionPlan()
    }

    // Pruning keeps the newest places, the runs bugs name and the run that is starting; other scenarios are not touched.
    func checkPruningKeepsNamedAndNewest(current: String) async throws {
        let root = tempProject()
        defer { try? FileManager.default.removeItem(at: root) }
        for n in 1...8 { try makeRun(root, n) }
        for n in 11...18 { try makeRun(root, n, scenario: "signup") }
        let starting = QAStore.runFolder(root, runID: current)
        try FileManager.default.createDirectory(at: starting.appendingPathComponent("frames"), withIntermediateDirectories: true)
        try Data(repeating: 1, count: 500).write(to: starting.appendingPathComponent("frames/1.png"))

        let filer = QABugFiler(sink: QARetentionKeysSink([QABugDrafts.key(run: runName(1), branch: "n1>n2"), QABugDrafts.key(run: runName(2), finding: "f1"), "garbage", ""]))
        await QARunCleanup.prune(root: root, scenarioID: "checkout", runInProgress: current, filer: filer, links: CockpitRunLinks())
        check("prune: keeps the runs bugs name, and the newest 4 beside the run that is starting",
              ids(root).filter { names(Array(1...8)).contains($0) } == names([1, 2, 5, 6, 7, 8]).sorted())
        check("prune: another scenario's runs are not touched", names(Array(11...18)).allSatisfy { ids(root).contains($0) })
        check("prune: the run that is starting keeps its folder and files",
              exists(starting.appendingPathComponent("frames/1.png")))
        check("prune: what it deleted is gone from the disk, files and all",
              [3, 4].allSatisfy { !exists(QAStore.runFolder(root, runID: runName($0))) })

        // The same again deletes nothing more, and a second pass in a crowd of runs is quiet.
        await QARunCleanup.prune(root: root, scenarioID: "checkout", runInProgress: current, filer: filer, links: CockpitRunLinks())
        check("prune: pruning again changes nothing", ids(root).count == 6 + 8)
    }

    // Without a way to tell which runs bugs name, nothing is deleted.
    func checkUnreadableReportsDeleteNothing(current: String) async throws {
        let root = tempProject()
        defer { try? FileManager.default.removeItem(at: root) }
        for n in 1...8 { try makeRun(root, n) }
        let blind = QARetentionKeysSink([])
        await blind.setFailing(true)
        await QARunCleanup.prune(root: root, scenarioID: "checkout", runInProgress: current, filer: QABugFiler(sink: blind), links: CockpitRunLinks())
        check("prune: bug reports that cannot be read: nothing is deleted", ids(root).count == 8)
        await QARunCleanup.prune(root: root, scenarioID: "checkout", runInProgress: current, filer: nil, links: CockpitRunLinks())
        check("prune: no way to read the bug reports at all: nothing is deleted", ids(root).count == 8)
        await QARunCleanup.prune(root: root, scenarioID: "checkout", runInProgress: current, filer: QABugFiler(sink: QARetentionKeysSink([])), links: CockpitRunLinks())
        check("prune: bug reports read and none name a run: the older runs go", ids(root) == names([5, 6, 7, 8]).sorted())
    }

    // A run that has not ended is left alone, however old.
    func checkUnfinishedRunStays(current: String) async throws {
        let root = tempProject()
        defer { try? FileManager.default.removeItem(at: root) }
        try makeRun(root, 1, finished: false)
        for n in 2...9 { try makeRun(root, n) }
        await QARunCleanup.prune(root: root, scenarioID: "checkout", runInProgress: current, filer: QABugFiler(sink: QARetentionKeysSink([])), links: CockpitRunLinks())
        check("prune: a run that has not ended stays", ids(root).contains(runName(1)) && ids(root) == names([1, 6, 7, 8, 9]).sorted())
    }

    // Runs that cannot be read are not runs: they are not touched. A first run in a project has nothing to prune.
    func checkUnreadableRunsAreLeftAlone(current: String) async throws {
        let root = tempProject()
        defer { try? FileManager.default.removeItem(at: root) }
        await QARunCleanup.prune(root: root, scenarioID: "checkout", runInProgress: current, filer: QABugFiler(sink: QARetentionKeysSink([])), links: CockpitRunLinks())
        check("prune: a project with no runs is fine", !exists(QAStore.runsFolder(root)))
        for n in 1...7 { try makeRun(root, n) }
        let broken = QAStore.runFolder(root, runID: runName(50))
        try FileManager.default.createDirectory(at: broken, withIntermediateDirectories: true)
        try "{ not json".write(to: broken.appendingPathComponent("run.json"), atomically: true, encoding: .utf8)
        await QARunCleanup.prune(root: root, scenarioID: "checkout", runInProgress: current, filer: QABugFiler(sink: QARetentionKeysSink([])), links: CockpitRunLinks())
        check("prune: a run file that cannot be read is left alone", exists(broken) && ids(root) == names([4, 5, 6, 7]).sorted())
    }

    // The question put to the person.
    func checkDeletionPlan() async throws {
        let root = tempProject()
        defer { try? FileManager.default.removeItem(at: root) }
        let sizes = try (1...3).map { try makeRun(root, $0, files: RunFiles(video: 1000 * $0)) }
        let filer = QABugFiler(sink: QARetentionKeysSink([QABugDrafts.key(run: runName(2), branch: "n1"), QABugDrafts.key(run: runName(2), finding: "f1")]))
        let plan = await QARunCleanup.plan(deleting: names([1, 2, 3]), root: root, filer: filer, links: CockpitRunLinks())
        check("plan: how many runs, how many bytes, which runs a bug names", plan.runIDs == names([1, 2, 3]) && plan.bytes == sizes.reduce(0, +)
                  && plan.namedByBugs == [runName(2)] && plan.bugsChecked)
        let blind = QARetentionKeysSink([])
        await blind.setFailing(true)
        let unknown = await QARunCleanup.plan(deleting: names([1]), root: root, filer: QABugFiler(sink: blind), links: CockpitRunLinks())
        check("plan: when the bug reports cannot be read, the plan says it is not known", unknown.namedByBugs.isEmpty && !unknown.bugsChecked && unknown.bytes == sizes[0])
        let noFiler = await QARunCleanup.plan(deleting: names([1]), root: root, filer: nil, links: CockpitRunLinks())
        check("plan: with no bug filer it is not known either", !noFiler.bugsChecked)

        let result = await QARunCleanup.delete(plan, root: root, links: CockpitRunLinks())
        check("plan: deleting a plan deletes the runs of the plan, named ones too", result.deleted == 3 && result.failed == 0 && ids(root).isEmpty)
        let afterwards = await QARunCleanup.delete(plan, root: root, links: CockpitRunLinks())
        check("plan: deleting it again is not an error", afterwards == QARunDeletion())
    }
}
