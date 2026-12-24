import Foundation
import MarkViewCore

/// Imported trace recordings: import, playback, comparison and removal.
extension CodeOrganismStore {
    /// Import a local OTLP recording bundle folder (`manifest.json` + `spans.json` + optional `source/`).
    @discardableResult
    func importTrace(bundleURL: URL, root: URL) -> Task<Void, Never>? {
        let context = resolveContext(fallbackRoot: root)
        let repoRoot = context.repoRoot
        let ticket = nextGeneration()
        state.importing = true
        state.error = nil
        state.status = "Importing recording \(bundleURL.lastPathComponent)…"
        revision += 1

        return runDetached(for: "organism-trace", ticket: ticket) {
            OrganismTraceLoader.importRecording(bundleURL: bundleURL, repoRoot: repoRoot)
        } apply: { store, outcome in
            store.state.importing = false
            switch outcome {
            case .success(let imported):
                var loaded = imported.loaded
                loaded.status = "Imported \(imported.recording.name) (\(imported.recording.spans.count) spans)"
                store.applyLoadedSnapshot(loaded, in: context, keepRecordingsIfSameSnapshot: false)
                store.state.activeRecording = imported.recording
                store.state.comparison = nil
                store.revision += 1
            case .failure(let error):
                store.state.status = nil
                store.showFailure(error)
            }
        }
    }

    /// Select a single imported recording for playback, reusing the bound snapshot's saved layout (REQ-003, REQ-005).
    @discardableResult
    func selectRecording(recordingId: String?, root: URL) -> Task<Void, Never>? {
        guard let recordingId, !recordingId.isEmpty else { return closeRecording(root: root) }
        let context = resolveContext(fallbackRoot: root)
        let repoRoot = context.repoRoot
        let currentArtifact = activeArtifact
        let ticket = nextGeneration()
        state.loading = true
        state.error = nil
        revision += 1

        return runDetached(for: "organism-trace", ticket: ticket) {
            OrganismTraceLoader.selectRecording(id: recordingId, repoRoot: repoRoot, currentArtifact: currentArtifact)
        } apply: { store, outcome in
            store.state.loading = false
            switch outcome {
            case .success(let selected):
                store.showRecording(selected.recording, comparison: nil, loaded: selected.loaded, in: context,
                                    status: "Loaded recording \(selected.recording.name)")
            case .failure(let error):
                store.showFailure(error)
            }
        }
    }

    /// Stop playback. A recording that froze boundary rules leaves its snapshot shown with them, so that snapshot is reloaded.
    private func closeRecording(root: URL) -> Task<Void, Never>? {
        let bound = state.activeRecording?.boundaryRules?.snapshotId
        state.activeRecording = nil
        state.comparison = nil
        state.error = nil
        revision += 1
        if let bound { return selectSnapshot(snapshotId: bound, root: root) }
        return nil
    }

    /// Compare two imported recordings that reference the exact same snapshot identity (REQ-006).
    @discardableResult
    func compareRecordings(recordingIdA: String, recordingIdB: String, root: URL) -> Task<Void, Never>? {
        let context = resolveContext(fallbackRoot: root)
        let currentArtifact = activeArtifact
        let ticket = nextGeneration()
        state.loading = true
        state.error = nil
        revision += 1

        return runDetached(for: "organism-trace", ticket: ticket) {
            OrganismTraceLoader.compareRecordings(
                ids: (recordingIdA, recordingIdB), folderScope: context.folderScope,
                repoRoot: context.repoRoot, currentArtifact: currentArtifact
            )
        } apply: { store, outcome in
            store.state.loading = false
            switch outcome {
            case .success(let compared):
                let comparison = compared.comparison
                store.showRecording(comparison.recordingA, comparison: comparison, loaded: compared.loaded, in: context,
                                    status: "Comparing \(comparison.recordingA.name) vs \(comparison.recordingB.name)")
            case .failure(let error):
                store.showFailure(error)
            }
        }
    }

    /// Show a recording, or a comparison led by it, on the snapshot it is bound to; `loaded` is nil when that one is shown already.
    private func showRecording(
        _ recording: OrganismImportedRecording, comparison: ComparisonPayload?, loaded: OrganismLoadedSnapshot?,
        in context: RepositoryContext, status: String
    ) {
        if var loaded {
            loaded.status = status
            applyLoadedSnapshot(loaded, in: context, keepRecordingsIfSameSnapshot: false)
        } else {
            state.status = status
        }
        state.activeRecording = recording
        state.comparison = comparison
        state.error = nil
        revision += 1
    }

    /// Delete an imported recording from local storage.
    @discardableResult
    func deleteRecording(recordingId: String, root: URL) -> Task<Void, Never>? {
        let repoRoot = resolveContext(fallbackRoot: root).repoRoot
        let ticket = nextGeneration()
        return runDetached(for: "organism-trace", ticket: ticket) {
            Result<[OrganismRecordingSummary], Error> {
                try OrganismTraceImporter.deleteRecording(id: recordingId, in: repoRoot)
                return OrganismTraceImporter.loadRecordings(in: repoRoot)
            }
        } apply: { store, outcome in
            switch outcome {
            case .success(let recordings):
                await store.showDeletion(of: recordingId, remaining: recordings, root: root)
            case .failure(let error):
                store.showFailure(error)
            }
        }
    }

    private func showDeletion(of recordingId: String, remaining: [OrganismRecordingSummary], root: URL) async {
        state.recordings = remaining
        if state.activeRecording?.recordingId == recordingId {
            await selectRecording(recordingId: nil, root: root)?.value
            return
        }
        if state.comparison?.recordingA.recordingId == recordingId
            || state.comparison?.recordingB.recordingId == recordingId {
            state.comparison = nil
        }
        state.error = nil
        state.status = "Deleted recording"
        revision += 1
    }
}
