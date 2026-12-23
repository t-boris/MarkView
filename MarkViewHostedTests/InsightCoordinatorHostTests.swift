import XCTest
@testable import MarkView

extension EditorHostTests {
    @MainActor func testInsightCoordinatorRules() async {
        let fm = FileManager.default
        let sandbox = fm.temporaryDirectory.appendingPathComponent("insight-coordinator-tests-\(UUID().uuidString)", isDirectory: true)
        try? fm.createDirectory(at: sandbox, withIntermediateDirectories: true)
        defer { try? fm.removeItem(at: sandbox) }

        print("=== Recursive Insight coordinator (AR-14 step 2) ===")
        // 1. File names of the archive.
        print("\n-- archive file names")
        guard let scenario = InsightCoordinatorScenario(sandbox: sandbox) else { return }
        // 2. The archive on a real cache.
        scenario.checkArchiveFileNames()
        let liveRootBefore = await scenario.standaloneArchiveIsRewritten()
        // 3. The coordinator over a session restored from that cache.
        let rig = InsightCoordinatorRig(saved: scenario, session: await scenario.savedSession())
        await rig.deepDivesStartOnlyForWhatThePageShows()
        await rig.breadcrumbsAndUpNavigateInsideTheTree()
        rig.messagesWithoutATabStartNothing()
        rig.aSessionThatCannotStartSaysWhy()
        await rig.closingEndsTheSessionThenRemovesTheTab(keeping: liveRootBefore)
        // 4. FU-25: pages are served from the cache only under the policy the manifest names.
        await scenario.pagesAreServedOnlyUnderThePolicy(liveRootBefore)
    }
}
