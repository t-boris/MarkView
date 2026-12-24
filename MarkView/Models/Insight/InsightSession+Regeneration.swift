import Foundation
#if canImport(MarkViewCore)
import MarkViewCore
#endif

extension InsightSession {
    /// Force regeneration: wipe snapshot, reset state, kick off fresh Phase 1+2.
    /// Called from InsightCoordinator when user clicks the ⟳ Regenerate button.
    /// Behaviour depends on what the user is currently looking at:
    ///   - At ROOT: regenerate the entire tree (children would no longer match
    ///     the new root skeleton's deep-dive topics anyway, so wipe everything
    ///     and run Phase 1+2 fresh).
    ///   - At a deep-dive CHILD: regenerate ONLY that child. The root and
    ///     siblings stay intact — user explicitly clicked Regenerate while
    ///     viewing the child, so they want THAT child redone, not the whole
    ///     tree thrown away.
    func regenerateRoot() async {
        guard let curId = currentNodeId, let curNode = nodes[curId] else {
            // No current node — full reset path.
            await fullResetAndGenerate()
            return
        }
        if curNode.parentId == nil {
            // At root → wipe + regenerate everything.
            await fullResetAndGenerate()
            return
        }
        // At child → re-run only this node's Phase 1+2.
        await regenerateNode(curId)
    }

    /// Full tree reset + fresh generateRoot. Wipes snapshot AND every cached
    /// node HTML on disk so no stale entries linger.
    private func fullResetAndGenerate() async {
        await cancel()
        cache.deleteSnapshot()
        // Delete every node's cached HTML file before dropping in-memory map.
        for id in nodes.keys { cache.deleteNode(nodeId: id) }
        nodes.removeAll()
        rootNodeId = nil
        currentNodeId = nil
        resetNodeView()
        await generateRoot()
    }

    /// Re-run Phase 1+2 for one node. Also drops ALL descendants of this node
    /// from the in-memory tree — old children were derived from the previous
    /// skeleton's deepDive topics, which may no longer match the new skeleton.
    /// Snapshot is rewritten by writeSnapshotForRoot after Phase 2 completes
    /// (it iterates `nodes` so dropped descendants naturally fall out of the
    /// snapshot too). Root + siblings of this node stay intact.
    private func regenerateNode(_ nodeId: UUID) async {
        await cancel()
        guard let node = nodes[nodeId] else { return }
        // Recursively collect descendant ids (DFS).
        var toRemove: [UUID] = []
        var stack: [UUID] = node.children
        while let id = stack.popLast() {
            toRemove.append(id)
            if let n = nodes[id] { stack.append(contentsOf: n.children) }
        }
        for id in toRemove {
            nodes.removeValue(forKey: id)
            // Best-effort delete of the on-disk cached HTML for this node.
            cache.deleteNode(nodeId: id)
        }
        // Also delete THIS node's cached HTML — it'll be regenerated.
        cache.deleteNode(nodeId: nodeId)
        // Reset this node so generation re-fills it.
        node.children = []
        node.skeleton = nil
        node.sectionStates = [:]
        node.status = .pending
        if currentNodeId == nodeId {
            skeleton = nil
            skeletonReady = false
            allSectionsReady = false
            currentNodeSections = [:]
            cachedNodeHTML = nil
            lastError = nil
            lastErrorRetryable = true
            statusMessage = "Phase 1: analyzing files for this node..."
        }
        startPipeline(nodeId)
    }
}
