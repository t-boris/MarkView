import Foundation
import MarkViewCore

/// Reads imported trace recordings together with the snapshots they are bound to. Call it off the main thread.
enum OrganismTraceLoader {
    private enum LoadError: LocalizedError, Sendable {
        case recordingNotFound(String)

        var errorDescription: String? {
            switch self {
            case .recordingNotFound(let id):
                return "Recording '\(id)' was not found."
            }
        }
    }

    struct Imported: Sendable {
        var recording: OrganismImportedRecording
        var loaded: OrganismLoadedSnapshot
    }

    struct Selected: Sendable {
        var recording: OrganismImportedRecording
        /// Nil when the bound snapshot is shown already.
        var loaded: OrganismLoadedSnapshot?
    }

    struct Compared: Sendable {
        var comparison: CodeOrganismStore.ComparisonPayload
        /// Nil when the bound snapshot is shown already.
        var loaded: OrganismLoadedSnapshot?
    }

    static func importRecording(bundleURL: URL, repoRoot: URL) -> Result<Imported, Error> {
        Result {
            let recording = try OrganismTraceImporter.importRecording(
                bundleURL: bundleURL,
                repoRoot: repoRoot,
                mappings: OrganismTraceImporter.loadMappings(in: repoRoot),
                boundaryRules: { try OrganismBoundaryStore.load($0, in: repoRoot) }
            )
            guard let rawArtifact = try OrganismStorage.loadSnapshot(snapshotId: recording.snapshotId, in: repoRoot) else {
                throw OrganismTraceImportError.snapshotNotFound(recording.snapshotId)
            }
            let artifact = try OrganismSnapshotLoader.prepared(rawArtifact, in: repoRoot, recordedRules: recording.boundaryRules)
            let loaded = OrganismSnapshotLoader.assemble(
                artifact, in: repoRoot, status: "Imported \(recording.name)",
                activeGitRef: OrganismSnapshotLoader.restoredGitRef(artifact)
            )
            return Imported(recording: recording, loaded: loaded)
        }
    }

    static func selectRecording(
        id: String, repoRoot: URL, currentArtifact: OrganismSnapshotArtifact?
    ) -> Result<Selected, Error> {
        Result {
            let recording = try recording(id, in: repoRoot)
            if currentArtifact?.model.snapshotId == recording.snapshotId,
               currentArtifact?.model.boundaries?.document == recording.boundaryRules {
                return Selected(recording: recording, loaded: nil)
            }
            let loaded = try OrganismSnapshotLoader.load(
                snapshotId: recording.snapshotId, repoRoot: repoRoot, recordedRules: recording.boundaryRules
            ).get()
            return Selected(recording: recording, loaded: loaded)
        }
    }

    static func compareRecordings(
        ids: (a: String, b: String), folderScope: String?, repoRoot: URL, currentArtifact: OrganismSnapshotArtifact?
    ) -> Result<Compared, Error> {
        Result {
            let recA = try recording(ids.a, in: repoRoot)
            let recB = try recording(ids.b, in: repoRoot)
            let comparison = try OrganismComparisonEngine.compare(recA, recB)
            var payload = CodeOrganismStore.ComparisonPayload(comparison: comparison, recordingA: recA, recordingB: recB)
            let loaded: OrganismLoadedSnapshot?
            if currentArtifact?.model.snapshotId == comparison.snapshotId,
               currentArtifact?.model.boundaries?.document == recA.boundaryRules {
                loaded = nil
            } else {
                loaded = try OrganismSnapshotLoader.load(
                    snapshotId: comparison.snapshotId, repoRoot: repoRoot, recordedRules: recA.boundaryRules
                ).get()
            }
            if recB.boundaryRules != recA.boundaryRules, let rules = recB.boundaryRules,
               let base = loaded?.artifact ?? currentArtifact {
                payload.placementB = try placement(of: rules, on: base, folderScope: folderScope)
            }
            return Compared(comparison: payload, loaded: loaded)
        }
    }

    private static func recording(_ id: String, in repoRoot: URL) throws -> OrganismImportedRecording {
        guard let recording = try OrganismTraceImporter.loadRecording(id: id, in: repoRoot) else {
            throw LoadError.recordingNotFound(id)
        }
        return recording
    }

    /// Where the second recording's boundary rules put the same source facts.
    private static func placement(
        of rules: OrganismBoundaryRules, on base: OrganismSnapshotArtifact, folderScope: String?
    ) throws -> CodeOrganismStore.ComparisonPayload.Placement {
        let other = try OrganismBoundaries.resolving(rules, on: base)
        let scoped = OrganismAnatomyLayout.applyFolderScope(
            model: other.model, layout: other.layout, folderPath: folderScope
        )
        guard let boundaries = other.model.boundaries, let groups = scoped.model.anatomy?.organGroups else {
            throw OrganismBoundaryRules.Problem.stale
        }
        return .init(groups: groups, boundaries: boundaries, layout: scoped.layout)
    }
}
