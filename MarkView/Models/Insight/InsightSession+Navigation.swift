import Foundation
#if canImport(MarkViewCore)
import MarkViewCore
#endif

extension InsightSession {
    /// Pure UI navigation — switch to an existing in-tree node. Reads cached HTML from
    /// disk if available (Decision 4). Cancels the generation started by hand (the user
    /// explicitly switched away); an explore-all walk goes on in the background, and a node
    /// it is generating streams into the view once it is current. Async because
    /// cache.readNode is filesystem I/O.
    func navigateTo(nodeId: UUID) async {
        guard nodes[nodeId] != nil else {
            lastError = "node not found"
            lastErrorRetryable = false
            return
        }

        // Cancel pending stream — user is no longer watching it. Buffers preserve.
        activeTask?.cancel()
        activeTask = nil

        currentNodeId = nodeId
        skeleton = nodes[nodeId]?.skeleton
        skeletonReady = (skeleton != nil)
        currentNodeSections = nodes[nodeId]?.sectionStates ?? [:]
        allSectionsReady = (nodes[nodeId]?.status == .ready)
        lastError = nil
        lastErrorRetryable = true

        // Cache read — best-effort. Miss is OK (fresh node mid-stream, or cache cleaned).
        cachedNodeHTML = (try? cache.readNode(nodeId: nodeId))
        // Status message reflects whether we actually loaded HTML from disk cache.
        statusMessage = (cachedNodeHTML != nil) ? "Loaded from cache" : ""
    }

    /// Equivalent to clicking the parent breadcrumb. No-op when already at root.
    func up() async {
        guard let parentId = currentNode()?.parentId else { return }
        await navigateTo(nodeId: parentId)
    }

    // MARK: - Read accessors

    func currentNode() -> InsightNode? {
        return currentNodeId.flatMap { nodes[$0] }
    }

    /// Walk parentId chain from current up to root, return [root, ..., current].
    func breadcrumbs() -> [InsightNode] {
        breadcrumbs(to: currentNode())
    }

    /// Walk parentId chain from `node` up to root, return [root, ..., node]: the crumbs of that node's own page, whichever
    /// node is current (explore all writes the pages of nodes the person is not looking at).
    func breadcrumbs(to node: InsightNode?) -> [InsightNode] {
        var chain: [InsightNode] = []
        var cursor = node
        while let node = cursor {
            chain.append(node)
            if let parentId = node.parentId {
                cursor = nodes[parentId]
            } else {
                cursor = nil
            }
        }
        return chain.reversed()
    }

    /// Snapshot of current view state for bridge layer to forward to JS.
    func snapshot() -> InsightViewSnapshot {
        let crumbs = breadcrumbs().map {
            BreadcrumbEntry(nodeId: $0.id.uuidString, title: $0.title)
        }
        let cur = currentNode()
        let isStreaming = (cur?.status == .generatingSkeleton)
            || (cur?.status == .streamingContent)
        return InsightViewSnapshot(
            sessionId: id.uuidString,
            nodeId: cur?.id.uuidString ?? "",
            title: cur?.title ?? "",
            breadcrumbs: crumbs,
            skeleton: cur?.skeleton,
            isStreaming: isStreaming
        )
    }
}
