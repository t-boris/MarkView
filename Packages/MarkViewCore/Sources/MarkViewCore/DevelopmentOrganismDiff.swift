import Foundation

/// The Organism's reading of a Development session: the Organism diff between the source texts of the session
/// baseline and the texts now. Both sides are built from texts already in memory; nothing is read or written.
public enum DevelopmentOrganismDiff {
    /// One side of the comparison, analysed: kept so the baseline is analysed once per session.
    public struct Side: Sendable {
        var snapshot: OrganismDiffSnapshot
        var layout: OrganismLayoutSnapshot
    }

    /// Analyse the source `files` (path to text) as the Organism does, under the name `label`.
    public static func side(files: [String: String], label: String, includeTestsAndDocs: Bool) -> Side {
        let filtered = OrganismAnatomyAnalyzer.filterProductionFiles(files, includeTestsAndDocs: includeTestsAndDocs)
        let base = OrganismModelBuilder.buildFromFiles(
            snapshotId: OrganismSnapshotIdentity.liveWorkspaceId(includeTestsAndDocs: includeTestsAndDocs),
            sourceKind: .liveWorkspace, gitRevision: String(repeating: "0", count: 40),
            files: filtered.kept, processEntryHints: [])
        let enriched = OrganismAnatomyAnalyzer.enrich(
            model: base, files: filtered.kept, excludedCount: filtered.excludedCount,
            excludedSummary: filtered.excludedSummary, includesTestsAndDocs: includeTestsAndDocs)
        let arranged = OrganismAnatomyAnalyzer.arrange(enriched)
        return Side(
            snapshot: OrganismDiffSnapshot(model: arranged.model, files: filtered.kept, label: label),
            layout: arranged.layout)
    }

    /// What changed in modules, files, functions, channels, external exchanges and security from `baseline` to `current`.
    public static func diff(baseline: Side, current: Side, includeTestsAndDocs: Bool) -> OrganismRevisionDiff {
        OrganismRevisionDiffAnalyzer.diff(
            base: baseline.snapshot, baseLayout: baseline.layout, target: current.snapshot,
            includeTestsAndDocs: includeTestsAndDocs)
    }
}
