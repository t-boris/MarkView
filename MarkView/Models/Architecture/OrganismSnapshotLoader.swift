import Foundation
import MarkViewCore

/// Everything the store shows after a snapshot was built or reopened.
struct OrganismLoadedSnapshot: Sendable {
    var artifact: OrganismSnapshotArtifact
    var snapshots: [OrganismSnapshotSummary]
    var branches: [CodeOrganismStore.BranchSummary]
    var commits: [CodeOrganismStore.CommitSummary]
    var recordings: [OrganismRecordingSummary]
    var mappings: OrganismMappingTable
    var status: String
    var activeGitRef: String?
    var revisionDiff: OrganismRevisionDiff?
}

/// Reopens saved snapshots and completes any snapshot before it is shown. Reads files and runs git: call it off the main thread.
enum OrganismSnapshotLoader {
    /// `artifact`, already prepared, with the lists the tab offers next to it.
    static func assemble(
        _ artifact: OrganismSnapshotArtifact, in repoRoot: URL, status: String, activeGitRef: String?,
        revisionDiff: OrganismRevisionDiff? = nil
    ) -> OrganismLoadedSnapshot {
        OrganismLoadedSnapshot(
            artifact: artifact,
            snapshots: OrganismStorage.listSnapshots(in: repoRoot),
            branches: OrganismGitQueries.branches(repoRoot: repoRoot),
            commits: OrganismGitQueries.recentCommits(repoRoot: repoRoot),
            recordings: OrganismTraceImporter.loadRecordings(in: repoRoot),
            mappings: OrganismTraceImporter.loadMappings(in: repoRoot),
            status: status,
            activeGitRef: activeGitRef,
            revisionDiff: revisionDiff
        )
    }

    static func load(
        snapshotId: String,
        repoRoot: URL,
        recordedRules: OrganismBoundaryRules? = nil
    ) -> Result<OrganismLoadedSnapshot, Error> {
        Result {
            guard let rawArtifact = try OrganismStorage.loadSnapshot(snapshotId: snapshotId, in: repoRoot) else {
                throw OrganismTraceImportError.snapshotNotFound(snapshotId)
            }
            let artifact = try prepared(rawArtifact, in: repoRoot, recordedRules: recordedRules)
            let label = artifact.model.sourceKind == .localEdits
                ? "local snapshot \(artifact.model.gitRevision.prefix(8))"
                : "commit \(artifact.model.gitRevision.prefix(8))"
            let status = "Restored \(label) (\(artifact.model.anatomy?.organGroups?.count ?? 0) organs, \(artifact.model.files.count) files)"
            return assemble(artifact, in: repoRoot, status: status, activeGitRef: restoredGitRef(artifact))
        }
    }

    static func restoredGitRef(_ artifact: OrganismSnapshotArtifact) -> String? {
        artifact.model.sourceKind == .committed ? String(artifact.model.gitRevision.prefix(8)) : nil
    }

    static func latestSavedArtifact(in repoRoot: URL) -> OrganismSnapshotArtifact? {
        guard let latest = OrganismStorage.listSnapshots(in: repoRoot).first else { return nil }
        return savedArtifact(snapshotId: latest.snapshotId, in: repoRoot)
    }

    /// A saved snapshot used only to carry a layout forward: when it cannot be read, the caller lays out without it.
    static func savedArtifact(snapshotId: String, in repoRoot: URL) -> OrganismSnapshotArtifact? {
        do {
            return try OrganismStorage.loadSnapshot(snapshotId: snapshotId, in: repoRoot)
        } catch {
            AppLog.store.error("OrganismSnapshotLoader could not read an earlier snapshot: \(error.localizedDescription)")
            return nil
        }
    }

    /// The artifact with its anatomy and the boundary rules that apply to it.
    static func prepared(
        _ artifact: OrganismSnapshotArtifact, in repo: URL, recordedRules: OrganismBoundaryRules? = nil
    ) throws -> OrganismSnapshotArtifact {
        let analyzed = ensureAnatomy(on: artifact, files: behaviorTexts(for: artifact, in: repo))
        let rules = try recordedRules ?? OrganismBoundaryStore.load(OrganismBoundaryRules.key(for: analyzed.model), in: repo)
        return try OrganismBoundaries.resolving(rules, on: analyzed)
    }

    /// The file texts an older analysis needs to gain behavior facts; none when it has them.
    private static func behaviorTexts(for artifact: OrganismSnapshotArtifact, in repo: URL) -> [String: String] {
        guard artifact.model.anatomy?.sites?.behavior == nil else { return [:] }
        do {
            return try OrganismContentSearch.loadTexts(for: artifact.model, repoRoot: repo)
        } catch {
            // The snapshot is shown without the upgrade: its saved facts stay as they are.
            AppLog.store.error("OrganismSnapshotLoader could not read the snapshot files: \(error.localizedDescription)")
            return [:]
        }
    }

    private static func ensureAnatomy(
        on artifact: OrganismSnapshotArtifact,
        files: [String: String]
    ) -> OrganismSnapshotArtifact {
        var copy = artifact
        if artifact.model.anatomy != nil {
            // Upgrade an older saved analysis only from the bound source snapshot.
            // Preserve its anatomy, ownership and layout.
            if artifact.model.anatomy?.sites?.behavior == nil, !files.isEmpty {
                let updated = OrganismAnatomyAnalyzer.enrich(model: artifact.model, files: files)
                copy.model.functions = updated.functions
                copy.model.anatomy?.sites = updated.anatomy?.sites
            }
            return copy
        }
        var enriched = OrganismAnatomyAnalyzer.enrich(model: copy.model, files: files)
        if var anatomy = enriched.anatomy {
            if let bounds = bodyBounds(of: copy.layout) {
                OrganismAnatomyLayout.settle(&anatomy, layout: copy.layout, spineAxis: anatomy.spineAxis, bodyBounds: bounds)
            }
            enriched.anatomy = anatomy
        }
        copy.model = enriched
        return copy
    }

    /// The envelope around the placed modules; nil when the layout places none.
    private static func bodyBounds(of layout: OrganismLayoutSnapshot) -> OrganismBodyEnvelope? {
        var minX = Double.greatestFiniteMagnitude, maxX = -Double.greatestFiniteMagnitude
        var minY = Double.greatestFiniteMagnitude, maxY = -Double.greatestFiniteMagnitude
        var minZ = Double.greatestFiniteMagnitude, maxZ = -Double.greatestFiniteMagnitude
        for placement in layout.modulePositions.values {
            minX = min(minX, placement.position.x - placement.radius)
            maxX = max(maxX, placement.position.x + placement.radius)
            minY = min(minY, placement.position.y - placement.radius)
            maxY = max(maxY, placement.position.y + placement.radius)
            minZ = min(minZ, placement.position.z - placement.radius)
            maxZ = max(maxZ, placement.position.z + placement.radius)
        }
        guard minX.isFinite, maxX.isFinite else { return nil }
        return OrganismBodyEnvelope(
            center: OrganismVec3(x: (minX + maxX) * 0.5, y: (minY + maxY) * 0.5, z: (minZ + maxZ) * 0.5),
            radii: OrganismVec3(
                x: max(8, (maxX - minX) * 0.5 + 3),
                y: max(10, (maxY - minY) * 0.5 + 3),
                z: max(8, (maxZ - minZ) * 0.5 + 3)
            )
        )
    }
}
