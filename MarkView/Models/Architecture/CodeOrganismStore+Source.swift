import Foundation
import MarkViewCore

/// Source navigation from the organism.
extension CodeOrganismStore {
    /// Resolve a file from the bound organism snapshot (captured local-edit file or materialized Git commit blob)
    /// so source navigation always opens the exact version modeled or recorded, even after working-tree edits.
    func resolveSourceURL(snapshotId: String, path: String, root: URL) async -> URL? {
        let trimmed = path.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty,
              !trimmed.hasPrefix("/"),
              !trimmed.split(separator: "/").contains("..") else { return nil }
        let repoRoot = resolveContext(fallbackRoot: root).repoRoot
        let resolvedSnapshotId = snapshotId.isEmpty ? (state.currentSnapshotId ?? "") : snapshotId
        let activeSnap = activeArtifact

        return await Task.detached(priority: .userInitiated) {
            await OrganismSourceResolver.sourceURL(
                for: trimmed, snapshotId: resolvedSnapshotId, repoRoot: repoRoot, activeSnapshot: activeSnap
            )
        }.value
    }
}
