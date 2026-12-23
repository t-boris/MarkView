import Foundation
#if canImport(MarkViewCore)
import MarkViewCore
#endif

extension InsightSession {
    /// Try to restore the root node + ALL cached deep-dive children from
    /// `<cacheRoot>/snapshot.json`. Populates `nodes` map so subsequent
    /// `expand(...)` calls find existing children (matched by topic
    /// label+hint) and `navigateTo(...)` succeeds for any saved nodeId.
    /// Returns true on success.
    @MainActor
    func tryRestoreRootFromSnapshot(rootId: UUID) -> Bool {
        guard let data = cache.readSnapshotData() else { return false }
        guard let snapshot = InsightTreeSnapshot.decode(data) else {
            AppLog.insight.error("snapshot decode failed — falling back to fresh generation")
            return false
        }
        guard snapshot.rootId == rootId else {
            AppLog.insight.notice("snapshot rootId mismatch — folder path collision? regenerating")
            return false
        }
        // The pre-existing root node (created in generateRoot before this call) is overwritten.
        guard let restored = snapshot.restoredNodes(rootTitle: folderURL.lastPathComponent) else { return false }
        for node in restored { nodes[node.id] = node }

        // Make root the current view.
        guard let rootNode = nodes[rootId], let rootSkel = rootNode.skeleton else { return false }
        currentNodeId = rootId
        skeleton = rootSkel
        skeletonReady = true
        currentNodeSections = rootNode.sectionStates
        allSectionsReady = true
        if cache.droppedStalePages { writeAllPagesToCache() }
        cachedNodeHTML = (try? cache.readNode(nodeId: rootId))
        AppLog.insight.notice("snapshot restored: \(restored.count) nodes total")
        return true
    }

    /// Write the WHOLE node tree (root + every ready deep-dive child; see
    /// `InsightTreeSnapshot`) to `cache.snapshot.json` after any node finishes Phase 2. Snapshot
    /// is rewritten in full each time — small (~100 KB per node) so the
    /// rewrite cost is negligible, and the alternative (incremental patch)
    /// is more complex than warranted. Failures swallowed (snapshot is a
    /// UX nicety, not a correctness invariant).
    nonisolated func writeSnapshotForRoot(nodeId: UUID) {
        Task { @MainActor [weak self] in
            guard let self else { return }
            guard let rootId = self.rootNodeId else { return }
            let snapshot = InsightTreeSnapshot(rootId: rootId, folderPath: self.folderURL.path, nodes: Array(self.nodes.values))
            do {
                let data = try snapshot.encoded()
                try self.cache.writeSnapshotData(data)
                AppLog.insight.notice("snapshot saved (\(snapshot.nodes?.count ?? 0) nodes, \(data.count) bytes)")
            } catch {
                AppLog.insight.error("snapshot save failed: \(String(describing: error))")
            }
        }
    }

    // MARK: - Cache write (deterministic HTML rebuild — no iframe round-trip)

    /// Rebuild the canonical HTML for the node from `(skeleton + section buffers + chrome)`
    /// and write atomically to `InsightCache`. NEVER reads from the iframe — the parent
    /// is the single source of truth (Decision 10 / tech-spec §"Disk cache write").
    ///
    /// Per Decision 10:
    ///   - All LLM-controlled skeleton string fields (title, section.title, deep-dive
    ///     label/hint, scopeHint paths displayed) are HTML-escaped via `InsightHTMLTemplate.escape`.
    ///   - Section buffer HTML is preserved verbatim — already inside the iframe trust
    ///     boundary; iframe sandbox isolates execution.
    ///   - Per-node 2 MB final-HTML cap (tech-spec acceptance criterion). Exceeding sets
    ///     node `.failed` and emits a non-retryable error.
    func writeFinalHTMLToCache(nodeId: UUID) throws {
        guard let node = nodes[nodeId] else {
            throw InsightSessionError.cacheWriteFailed("node evicted before cache write")
        }
        guard let skel = node.skeleton else {
            throw InsightSessionError.cacheWriteFailed("skeleton missing for node \(nodeId)")
        }

        let html = pageHTML(of: node, skeleton: skel)

        // Per-node final HTML cap (tech-spec acceptance "Per-node final HTML cap 2 MB").
        if html.utf8.count > Self.perFinalHTMLCapBytes {
            node.status = .failed
            if currentNodeId == nodeId {
                showError("final HTML too large (>2 MB)", retryable: false)
                statusMessage = ""
            }
            throw InsightSessionError.cacheWriteFailed("final HTML exceeds 2 MB cap")
        }

        // Write atomically.
        do {
            try cache.writeNode(nodeId: nodeId, html: html)
        } catch {
            throw InsightSessionError.cacheWriteFailed("writeNode failed: \(error.localizedDescription)")
        }

        try recordInManifest(node)

        // Cache the rebuilt HTML for instant local switching without re-reading from disk.
        if currentNodeId == nodeId {
            cachedNodeHTML = html
        }
    }

    /// The page of `node`. The chrome shows the node's own chain: explore all writes pages of nodes that are not current.
    private func pageHTML(of node: InsightNode, skeleton: InsightSkeleton) -> String {
        InsightHTMLTemplate.html(
            skeleton: skeleton,
            sectionStates: node.sectionStates,
            breadcrumbs: breadcrumbs(to: node).map { ($0.id.uuidString, $0.title) },
            cache: cache
        )
    }

    /// Appends (or replaces) the node's entry in the manifest; the load is best-effort (the first write seeds it).
    private func recordInManifest(_ node: InsightNode) throws {
        var manifest: InsightManifest
        if let loaded = try? cache.loadManifest() {
            manifest = loaded
        } else {
            manifest = InsightManifest(
                sessionId: id,
                folderName: folderURL.lastPathComponent,
                createdAt: Date(),
                nodes: []
            )
        }
        manifest.pagePolicy = cache.pagePolicy
        manifest.nodes.removeAll { $0.nodeId == node.id }
        manifest.nodes.append(
            InsightManifest.NodeManifestEntry(
                nodeId: node.id,
                parentId: node.parentId,
                title: node.title,
                level: node.level,
                createdAt: node.generatedAt ?? Date()
            )
        )
        do {
            try cache.updateManifest(manifest)
        } catch {
            throw InsightSessionError.cacheWriteFailed("updateManifest failed: \(error.localizedDescription)")
        }
    }

    /// Writes the page of every node that has a skeleton from the tree in memory: the pages are a pure function of it, so this
    /// is also how the cache gets them back after it dropped the pages of another policy (`InsightCache.droppedStalePages`) and
    /// how the ZIP export makes sure the archive holds the current pages. A node whose page cannot be written is left out.
    func writeAllPagesToCache() {
        for (id, node) in nodes {
            guard let skeleton = node.skeleton else { continue }
            do {
                try cache.writeNode(nodeId: id, html: pageHTML(of: node, skeleton: skeleton))
            } catch {
                AppLog.insight.error("page of node \(id) not written: \(Self.sanitizeForLog(error.localizedDescription))")
            }
        }
    }
}
