import Foundation
import MarkViewCore

/// Search inside the files of the loaded snapshot.
extension CodeOrganismStore {
    private struct ContentSearchOutcome: Sendable {
        /// Nil when the files of the snapshot could not be read.
        var texts: [String: String]?
        /// Nil when the files could not be read, or the search was cancelled before it ran.
        var result: OrganismContentSearch.Result?
    }

    /// Find the files of the loaded snapshot whose text holds `query`. An empty query clears the result.
    func searchContent(query: String, root: URL) {
        tasks.cancel(key: "organism-content-search")
        guard let model = activeArtifact?.model, query.count >= OrganismContentSearch.minimumQueryLength else {
            contentSearch = nil
            contentSearchRevision += 1
            return
        }
        let repoRoot = resolveContext(fallbackRoot: root).repoRoot
        let key = "\(repoRoot.path)|\(model.snapshotId)|\(model.createdAt.timeIntervalSince1970)"
        let cached = contentSearchTexts?.key == key ? contentSearchTexts?.texts : nil
        let snapshotId = model.snapshotId
        tasks.store(Task { [weak self] in
            let outcome = await Task.detached(priority: .userInitiated) {
                Self.searchOffMain(query: query, model: model, repoRoot: repoRoot, cached: cached)
            }.value
            guard let self else { return }
            if let texts = outcome.texts { self.contentSearchTexts = (key, texts) }
            guard !Task.isCancelled, self.activeArtifact?.model.snapshotId == snapshotId else { return }
            self.publishContentSearch(outcome, query: query, snapshotId: snapshotId)
        }, for: "organism-content-search")
    }

    private nonisolated static func searchOffMain(
        query: String, model: OrganismProgramModel, repoRoot: URL, cached: [String: String]?
    ) -> ContentSearchOutcome {
        var texts = cached
        if texts == nil {
            do {
                texts = try OrganismContentSearch.loadTexts(for: model, repoRoot: repoRoot)
            } catch {
                // The page is told that the files could not be read; the cause is only logged.
                AppLog.store.error("CodeOrganismStore.searchContent could not read the files: \(error.localizedDescription)")
            }
        }
        guard let texts, !Task.isCancelled else { return ContentSearchOutcome(texts: texts, result: nil) }
        let paths = model.files.map(\.filePath)
        return ContentSearchOutcome(texts: texts, result: OrganismContentSearch.search(query: query, files: texts, paths: paths))
    }

    private func publishContentSearch(_ outcome: ContentSearchOutcome, query: String, snapshotId: String) {
        if let result = outcome.result {
            contentSearch = ContentSearchPayload(
                snapshotId: snapshotId, query: result.query, hits: result.hits, truncated: result.truncated, error: nil
            )
        } else if outcome.texts == nil {
            contentSearch = ContentSearchPayload(
                snapshotId: snapshotId, query: query, hits: [], truncated: false,
                error: "The files of this snapshot could not be read."
            )
        } else {
            return
        }
        contentSearchRevision += 1
    }
}
