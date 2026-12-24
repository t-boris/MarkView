import Foundation
#if canImport(MarkViewCore)
import MarkViewCore
#endif

extension InsightSession {
    /// User clicked "🤿×N Explore all": a page for EVERY deepDiveTopic of the current node, `depth` levels down (1 = the
    /// current page's topics; 2 = also each child's topics; 3 = three levels). No node's prompt holds a sibling's answer, so the
    /// nodes run side by side: at most `CLICompletion.sideBySide` pipelines at once over the whole walk, at every depth, through
    /// one set of slots. A child's own topics are its skeleton, so its subtree starts once its pipeline has ended. A topic that
    /// already has a child reuses it. The view stays on the page the walk started from, whose status line counts the nodes
    /// running, done and failed. Returns when the walk has ended; it runs on `exploreTask`, so `cancel()` (closing the tab or
    /// the folder, Regenerate) stops it, and so does cancelling the caller.
    func expandAllTopicsOnCurrentNode(depth: Int = 1) async {
        guard let start = currentNode() else {
            showError("no current node to expand from", retryable: false)
            return
        }
        let startId = start.id
        let actualDepth = max(1, min(3, depth))
        // One walk at a time: a new one replaces the one going (it ends before this one creates any node).
        while let previous = exploreTask {
            previous.cancel()
            await previous.value
            if exploreTask == previous { exploreTask = nil }
        }
        let board = ExploreBoard(startId: startId, depth: actualDepth)
        let slots = SideBySide.Slots(limit: CLICompletion.sideBySide)
        let walk = Task { [weak self] in
            guard let self else { return }
            await self.explore(from: startId, depth: actualDepth, slots: slots, board: board)
        }
        exploreTask = walk
        await withTaskCancellationHandler { await walk.value } onCancel: { walk.cancel() }
        if exploreTask == walk { exploreTask = nil }
        if !walk.isCancelled && currentNodeId == startId {
            statusMessage = "Explore all (depth \(actualDepth)): done, \(board.done)/\(board.total) ready, \(board.failed) failed"
        }
    }

    /// One level of the walk: the children of `parentId` for each of its deep-dive topics, side by side, each followed by its own
    /// subtree.
    private func explore(from parentId: UUID, depth: Int, slots: SideBySide.Slots, board: ExploreBoard) async {
        guard depth >= 1, let parent = nodes[parentId], let skeleton = parent.skeleton else { return }
        let children = deepDiveChildren(of: parent, skeleton: skeleton)
        guard !children.isEmpty else { return }
        board.total += children.count
        report(board)
        do {
            _ = try await SideBySide.map(children, limit: children.count, work: { @MainActor [weak self] id in
                try await self?.exploreChild(id, depth: depth, slots: slots, board: board)
            })
        } catch {
            // A stopped walk ends here by cancellation; what it has generated stays in the tree.
            AppLog.insight.notice("explore all: a level ended early: \(Self.sanitizeForLog(error.localizedDescription))")
        }
    }

    /// The child of `parent` for each deep-dive topic of its skeleton. The children are made here, before any of them runs, so
    /// two topics with the same label and hint share one child.
    private func deepDiveChildren(of parent: InsightNode, skeleton: InsightSkeleton) -> [UUID] {
        var children: [UUID] = []
        for topic in skeleton.sections.flatMap({ $0.deepDiveTopics ?? [] }) {
            let id = existingChild(of: parent, label: topic.label, hint: topic.hint)
                ?? addChild(of: parent, title: topic.label,
                            scope: .topic(label: topic.label, hint: topic.hint, files: validateScopeHint(topic.scopeHint)))
            if !children.contains(id) { children.append(id) }
        }
        return children
    }

    /// Generates one child of the walk and then its subtree. Only a child that never started is generated (a reused one keeps
    /// what it has, as a deep-dive click does), and it holds one of the walk's `slots` for its whole pipeline, which it frees
    /// before its subtree asks for slots of its own.
    private func exploreChild(_ id: UUID, depth: Int, slots: SideBySide.Slots, board: ExploreBoard) async throws {
        if nodes[id]?.status == .pending {
            try await slots.run {
                board.running += 1
                report(board)
                await runPipeline(id)
                board.running -= 1
            }
        }
        // A stopped walk counts nothing more and starts no subtree.
        if Task.isCancelled { return }
        let status = nodes[id]?.status
        if status == .ready { board.done += 1 }
        if status == .failed { board.failed += 1 }
        report(board)
        await explore(from: id, depth: depth - 1, slots: slots, board: board)
    }

    /// The walk's counts in the status line, while the person looks at the page it started from (the nodes it generates are not
    /// current, so nothing else writes there).
    private func report(_ board: ExploreBoard) {
        guard currentNodeId == board.startId else { return }
        statusMessage = "Explore all (depth \(board.depth)): \(board.running) running, \(board.done)/\(board.total) done, \(board.failed) failed"
    }
}

/// The counts of one explore-all walk, shown in the status line of the page it started from. Each walk has its own, so a walk
/// that was replaced never writes into the counts of the next.
@MainActor
private final class ExploreBoard {
    let startId: UUID
    let depth: Int
    /// The nodes the walk has reached so far (made or reused); it grows as each level's skeletons arrive.
    var total = 0
    var running = 0
    var done = 0
    var failed = 0

    init(startId: UUID, depth: Int) {
        self.startId = startId
        self.depth = depth
    }
}
