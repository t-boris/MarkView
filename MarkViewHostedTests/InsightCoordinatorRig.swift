import Foundation
import MarkViewCore
import XCTest
@testable import MarkView

/// A coordinator over the session restored from the scenario's cache, with the tab it shows and the page that listens to it.
@MainActor
struct InsightCoordinatorRig {
    let saved: InsightCoordinatorScenario
    let session: InsightSession
    let host = InsightFixtureHost()
    let tasks = TaskBag()
    let prompts = ScriptedPrompts()
    let coordinator: InsightCoordinator
    let page: InsightFixturePage
    let sid: String

    init(saved: InsightCoordinatorScenario, session: InsightSession) {
        self.saved = saved
        self.session = session
        let project = StubProject(aiProjectTracksRoot: true)
        project.root = saved.analysed
        host.sessions = [session]
        host.active = session
        coordinator = InsightCoordinator(host: host, project: project, tasks: tasks, prompts: prompts)
        page = InsightFixturePage(host: host, coordinator: coordinator)
        sid = session.id.uuidString
    }
}

/// Deep dives, navigation, start and close of the coordinator (AR-14 step 2, AR-22).
extension InsightCoordinatorRig {
    func deepDivesStartOnlyForWhatThePageShows() async {
            coordinator.didRequestInsightDeepDive(sessionId: UUID().uuidString, sectionId: "s1", topicIndex: 0)
            coordinator.didRequestInsightDeepDive(sessionId: sid, sectionId: "nope", topicIndex: 0)
            coordinator.didRequestInsightDeepDive(sessionId: sid, sectionId: "s1", topicIndex: 2)
            coordinator.didRequestInsightDeepDive(sessionId: sid, sectionId: "s1", topicIndex: -1)
            saved.check(tasks.activeCount == 0 && session.currentNodeId == saved.rootId,
                  "a deep dive for a closed session, an unknown section or an index out of range starts nothing")

            coordinator.didRequestInsightDeepDive(sessionId: sid, sectionId: "s1", topicIndex: 0)
            saved.check(tasks.contains(key: "insight.expand.\(session.id)"), "a valid deep dive runs on a task the window's bag owns")
            saved.check(await saved.waitUntil { session.currentNodeId == saved.childId }, "the deep dive of a topic that already has a child shows that child, no assistant call")
    }

    func breadcrumbsAndUpNavigateInsideTheTree() async {
            tasks.cancelAll()
            coordinator.didRequestInsightBreadcrumb(sessionId: sid, nodeId: "not-a-uuid")
            coordinator.didRequestInsightBreadcrumb(sessionId: sid, nodeId: UUID().uuidString)
            saved.check(tasks.activeCount == 0 && session.currentNodeId == saved.childId, "a breadcrumb with an invalid id or an id outside the manifest starts nothing")
            coordinator.didRequestInsightBreadcrumb(sessionId: sid, nodeId: saved.rootId.uuidString)
            saved.check(await saved.waitUntil { session.currentNodeId == saved.rootId }, "a breadcrumb to a node of the manifest navigates to it")

            tasks.cancelAll()
            coordinator.didRequestInsightUp()
            saved.check(tasks.activeCount == 0 && session.currentNodeId == saved.rootId, "↑ Up at the root does nothing")
            coordinator.didRequestInsightDeepDive(sessionId: sid, sectionId: "s1", topicIndex: 0)
            _ = await saved.waitUntil { session.currentNodeId == saved.childId }
            tasks.cancelAll()
            coordinator.didRequestInsightUp()
            saved.check(await saved.waitUntil { session.currentNodeId == saved.rootId }, "↑ Up at a child navigates to its parent")
    }

    func messagesWithoutATabStartNothing() {
            host.active = nil
            tasks.cancelAll()
            coordinator.didRequestInsightUp()
            coordinator.didRequestInsightRegenerate()
            coordinator.didRequestInsightExploreAll(depth: 1)
            coordinator.didRequestInsightCustomDeepDive(topic: "x")
            coordinator.didRequestInsightRetrySection(sectionId: "s1")
            coordinator.didRequestInsightSave()
            saved.check(tasks.activeCount == 0, "with no insight tab selected, none of the messages without a session id starts anything (and Save opens no panel)")
            host.active = session
    }

    func aSessionThatCannotStartSaysWhy() {
            let shownBefore = host.sessions.count
            let noFolder = StubProject(aiProjectTracksRoot: true)
            let unopened = InsightCoordinator(host: host, project: noFolder, tasks: tasks, prompts: prompts)
            prompts.script = [.press("OK")]
            unopened.start()
            saved.check(prompts.asked == [UserPrompt(title: "No folder open", detail: "Open a folder before starting Recursive Insight.")],
                  "starting with no folder open says so, with the text it always had (\(prompts.asked))")
            saved.check(host.sessions.count == shownBefore && tasks.activeCount == 0, "and shows no tab and starts no task")
            prompts.script = []
            coordinator.start()
            saved.check(prompts.asked.count == 2 && prompts.asked[1].buttons.isEmpty && host.sessions.count == shownBefore && tasks.activeCount == 0,
                  "a folder whose assistant or database is not ready is refused with one notice nobody has to answer (\(prompts.asked.last?.title ?? ""))")
    }

    func closingEndsTheSessionThenRemovesTheTab(keeping liveRootBefore: String) async {
            coordinator.cancelSessions()
            saved.check(tasks.contains(key: "insight.cancel.\(session.id)"), "cancelling the sessions of a closing folder runs on an owned task")
            tasks.cancelAll()
            saved.check(tasks.activeCount == 0, "the window's bag cancels everything the coordinator started")

            // Closing the tab: the page revokes its blob URLs first, the session ends, then the tab goes.
            coordinator.close(session)
            saved.check(tasks.contains(key: "insight.close.\(session.id)"), "closing a tab runs on an owned task")
            saved.check(await saved.waitUntil { host.sessions.isEmpty }, "the tab is removed once the session has ended")
            saved.check(host.events == ["release", "remove"], "the page releases its blobs before the tab is removed (events: \(host.events))")
            saved.check((try? saved.cache.readNode(nodeId: saved.rootId)) == liveRootBefore, "closing keeps the cache, so reopening the folder's insight reuses it")
            withExtendedLifetime(page) {}
    }
}
