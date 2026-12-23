import Foundation
import MarkViewCore

/// Preview and saving of the project's boundary rules.
extension CodeOrganismStore {
    /// Only the artifact previewed in this window can be committed. Never accept a
    /// replacement model, group IDs for new organs, or a storage path from the page.
    @discardableResult
    func changeBoundary(
        snapshotId: String, token: String, edit: OrganismBoundaryRules.Edit? = nil, root: URL
    ) -> Task<Void, Never>? {
        let repo = resolveContext(fallbackRoot: root).repoRoot
        guard isIdleForBoundaryChange,
              let current = activeArtifact, let base = current.model.boundaries, activeRepoRoot == repo,
              current.model.snapshotId == snapshotId,
              token == (edit == nil ? pendingBoundary?.model.boundaries?.token : base.token) else {
            showFailure(OrganismBoundaryRules.Problem.stale)
            return nil
        }
        let pending = pendingBoundary
        let document = base.document
        state.error = nil
        return runDetached(for: "organism-boundary", ticket: generation) {
            Result<OrganismSnapshotArtifact, Error> {
                if let edit {
                    let rules = try document.editing(edit, in: current.model)
                    return try OrganismBoundaries.resolving(rules, on: current)
                }
                guard let pending, let rules = pending.model.boundaries?.document else {
                    throw OrganismBoundaryRules.Problem.stale
                }
                try OrganismBoundaryStore.save(rules, replacing: document, in: repo)
                return pending
            }
        } apply: { store, outcome in
            switch outcome {
            case .success(let next):
                guard let result = next.model.boundaries else { return }
                if edit != nil {
                    store.previewBoundary(next, token: result.token, reviews: result.reviews)
                } else {
                    store.showSavedBoundary(next, snapshotId: snapshotId)
                }
            case .failure(let error):
                store.pendingBoundary = nil
                store.state.boundaryPreview = nil
                store.showFailure(error)
            }
        }
    }

    private var isIdleForBoundaryChange: Bool {
        !state.building && !state.loading && !state.importing && state.activeRecording == nil && state.comparison == nil
    }

    private func previewBoundary(_ next: OrganismSnapshotArtifact, token: String, reviews: [OrganismBoundaries.Review]) {
        pendingBoundary = next
        state.boundaryPreview = BoundaryPreview(token: token, groups: next.model.anatomy?.organGroups ?? [], reviews: reviews)
        revision += 1
    }

    private func showSavedBoundary(_ next: OrganismSnapshotArtifact, snapshotId: String) {
        var saved = next
        if let camera = activeArtifact?.layout.camera { saved.layout.camera = camera }
        pendingBoundary = nil
        state.boundaryPreview = nil
        activeArtifact = saved
        let scoped = OrganismAnatomyLayout.applyFolderScope(
            model: saved.model, layout: saved.layout, folderPath: state.folderScope
        )
        state.model = scoped.model
        state.layout = scoped.layout
        state.status = "Boundary rules saved for " + snapshotId
        revision += 1
    }
}
