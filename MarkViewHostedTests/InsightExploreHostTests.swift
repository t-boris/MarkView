import Foundation
import MarkViewCore
import XCTest
@testable import MarkView

extension EditorHostTests {
    /// Explore all at depth 2 over the root's five topics: the 15 nodes run side by side, three at a time over the whole walk;
    /// each node keeps its own order (skeleton, then sections) and each child's subtree waits for the child's skeleton; the
    /// topic named twice gets one child; every page carries its own breadcrumbs; and the view stays on the root.
    @MainActor func testInsightExploreAllRunsSiblingsSideBySide() async throws {
        let sandbox = FileManager.default.temporaryDirectory.appendingPathComponent("insight-explore-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: sandbox) }
        let fixture = InsightExploreFixture()
        AIAssistantRunner.setTestRunner { request, onDelta, _ in try await fixture.run(request, onDelta: onDelta) }
        defer { AIAssistantRunner.setTestRunner(nil) }
        let (session, cache, rootId) = try await exploreAllSession(in: sandbox)
        XCTAssertEqual(session.currentNodeId, rootId, "the root comes back from its snapshot")

        var shown: Set<UUID?> = []
        var statuses: [String] = []
        let watching = [session.$currentNodeId.sink { shown.insert($0) }, session.$statusMessage.sink { statuses.append($0) }]
        await session.expandAllTopicsOnCurrentNode(depth: 2)
        withExtendedLifetime(watching) {}

        let peak = await fixture.peak
        XCTAssertEqual(peak, CLICompletion.sideBySide, "three nodes are generated side by side, and never more")

        let root = try XCTUnwrap(session.nodes[rootId])
        XCTAssertEqual(root.children.compactMap { session.nodes[$0]?.title }.sorted(), ["A", "B", "C", "D", "E"],
                       "the topic named twice on the root has one child")
        await checkEveryNodeIsAskedOnceAndInOrder(fixture)

        checkEveryChildPageHasItsBreadcrumbs(session, cache: cache, rootId: rootId)

        XCTAssertEqual(shown, [rootId], "the view stays on the page the walk started from")
        XCTAssertTrue(statuses.contains { $0.hasPrefix("Explore all (depth 2): 3 running") },
                      "the status line counts the nodes running side by side (\(statuses.suffix(4)))")
        XCTAssertEqual(session.statusMessage, "Explore all (depth 2): done, 15/15 ready, 0 failed")
    }

    /// Stopping explore all mid-walk (closing the tab or the folder and Regenerate all come through `cancel()`): no assistant
    /// call starts after it, and the tree saved mid-walk holds the nodes that were ready, not those still streaming their text.
    @MainActor func testInsightExploreAllStopsOnCancel() async throws {
        let sandbox = FileManager.default.temporaryDirectory.appendingPathComponent("insight-explore-stop-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: sandbox) }
        let fixture = InsightExploreFixture(holdingSections: true)
        AIAssistantRunner.setTestRunner { request, onDelta, _ in try await fixture.run(request, onDelta: onDelta) }
        defer { AIAssistantRunner.setTestRunner(nil) }
        let (session, cache, rootId) = try await exploreAllSession(in: sandbox)

        func halfWritten() -> [InsightNode] {
            session.nodes.values.filter { node in
                node.status == .streamingContent && node.sectionStates.values.contains { !$0.buffer.isEmpty }
            }
        }
        func saved() -> Set<UUID> {
            let snapshot = cache.readSnapshotData().flatMap(InsightTreeSnapshot.decode)
            return Set(snapshot?.nodes?.map(\.nodeId) ?? [])
        }

        let walking = Task { await session.expandAllTopicsOnCurrentNode(depth: 2) }
        // One node is done and its tree saved; three others have their first section and hold their second.
        var releasedId: UUID?
        for _ in 0..<500 {
            let held = await fixture.held
            let released = await fixture.released
            releasedId = session.nodes.values.first { $0.title == released && $0.status == .ready }?.id
            if held == 3, halfWritten().count == 3, let releasedId, saved().contains(releasedId) { break }
            try await Task.sleep(nanoseconds: 20_000_000)
        }
        let held = await fixture.held
        XCTAssertEqual(held, 3, "three nodes are half written side by side when the walk is stopped")
        XCTAssertEqual(halfWritten().count, 3, "each of them has text and is not done")

        await session.cancel()
        let callsAtStop = await fixture.calls
        try await Task.sleep(nanoseconds: 600_000_000)
        let callsAfter = await fixture.calls
        XCTAssertEqual(callsAfter, callsAtStop, "no assistant call starts once the walk is stopped")

        var expectedSaved: Set<UUID> = [rootId]
        if let releasedId { expectedSaved.insert(releasedId) }
        XCTAssertEqual(saved(), expectedSaved, "the tree saved mid-walk holds the ready nodes, not the half-written ones (they would come back ready)")

        // Ends the walk whatever happened above, so the test never waits on a held section.
        walking.cancel()
        await session.cancel()
        await walking.value
    }

    @MainActor private func checkEveryNodeIsAskedOnceAndInOrder(_ fixture: InsightExploreFixture) async {
        var expectedSkeletons: [String: Int] = [:]
        for child in ["A", "B", "C", "D", "E"] {
            expectedSkeletons[child] = 1
            expectedSkeletons["\(child).1"] = 1
            expectedSkeletons["\(child).2"] = 1
        }
        let skeletonCalls = await fixture.skeletonCalls
        XCTAssertEqual(skeletonCalls, expectedSkeletons, "one skeleton per node of the two levels: the duplicated topic is reused, nothing deeper is asked")

        let started = await fixture.skeletonStarted
        let ended = await fixture.skeletonEnded
        let sections = await fixture.sectionsStarted
        for (node, end) in ended {
            let starts = sections[node] ?? []
            XCTAssertEqual(starts.count, 2, "\(node) asks for both of its sections")
            XCTAssertTrue(starts.allSatisfy { $0 > end }, "the sections of \(node) start after its own skeleton ends")
            guard let dot = node.lastIndex(of: ".") else { continue }
            let parent = String(node[..<dot])
            XCTAssertGreaterThan(started[node] ?? 0, ended[parent] ?? .max, "the skeleton of \(node) starts after the skeleton of \(parent) ends")
        }
    }

    @MainActor private func checkEveryChildPageHasItsBreadcrumbs(_ session: InsightSession, cache: InsightCache, rootId: UUID) {
        XCTAssertEqual(session.nodes.count, 16, "the root, five children and ten grandchildren")
        for node in session.nodes.values where node.id != rootId {
            XCTAssertEqual(node.status, .ready, "\(node.title) is generated")
            var chain = [node]
            while let parentId = chain[0].parentId, let parent = session.nodes[parentId] { chain.insert(parent, at: 0) }
            var crumbs = ""
            for ancestor in chain.dropLast() {
                crumbs += "<a class=\"crumb\" href=\"#\(ancestor.id.uuidString)\">\(ancestor.title)</a><span class=\"crumb-sep\"> / </span>"
            }
            crumbs += "<span class=\"crumb crumb-active\">\(node.title)</span>"
            let page = (try? cache.readNode(nodeId: node.id)) ?? ""
            XCTAssertTrue(page.contains(crumbs), "the cached page of \(node.title) carries its own breadcrumbs, not those of the page in view")
        }
    }
}
