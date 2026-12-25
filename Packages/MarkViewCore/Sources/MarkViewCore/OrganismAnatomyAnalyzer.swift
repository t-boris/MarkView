import Foundation

/// Analyzes production source files to build the Living Biological Anatomy of a codebase
/// (DEC-013, DEC-014): noise filtering, live working-tree reading, physiological system
/// classification, transport protocol detection, external boundary exchanges, vital flows,
/// and executive body profile synthesis.
public enum OrganismAnatomyAnalyzer {

    // MARK: - Production Noise Filtering

    /// Returns true if `relativePath` is test, documentation, fixture, vendor bundle, or build/config noise
    /// that should be excluded from the production organism by default (DEC-013).
    public static func isNoisePath(_ relativePath: String) -> Bool {
        OrganismNoisePaths.category(for: relativePath) != nil
    }

    /// True for a test, spec, mock or fixture file, by the same path rules that keep tests out of the organism.
    public static func isTestPath(_ relativePath: String) -> Bool {
        OrganismNoisePaths.category(for: relativePath) == .test
    }

    /// Filters non-production noise paths unless `includeTestsAndDocs` is true.
    /// Gracefully falls back to keeping all files if filtering would leave the organism empty.
    public static func filterProductionFiles(
        _ files: [String: String],
        includeTestsAndDocs: Bool
    ) -> (kept: [String: String], excludedCount: Int, excludedSummary: String) {
        if includeTestsAndDocs { return (files, 0, "") }

        var kept: [String: String] = [:]
        kept.reserveCapacity(files.count)
        var tally = OrganismNoiseTally()
        for (path, text) in files {
            if let category = OrganismNoisePaths.category(for: path) {
                tally.add(category)
            } else {
                kept[path] = text
            }
        }

        if kept.isEmpty && !files.isEmpty {
            return (files, 0, showingAllSummary(fileCount: files.count))
        }
        return (kept, tally.total, tally.summary)
    }

    private static func showingAllSummary(fileCount: Int) -> String {
        "Showing all \(fileCount) files (no non-doc source files found)"
    }

    // MARK: - Live Working-Tree Reading (DEC-014)

    /// Reads current working-tree text files directly from disk without creating any snapshots.
    /// Uses `git ls-files` when inside a Git repository and falls back to directory enumeration otherwise.
    public static func readLiveWorkingTreeFiles(repoRoot: URL) throws -> [String: String] {
        let canonicalRoot = ProjectPaths.canonical(repoRoot)
        let candidatePaths = try OrganismWorkingTree.candidatePaths(canonicalRoot: canonicalRoot)
        return OrganismWorkingTree.readTextFiles(relativePaths: candidatePaths, under: canonicalRoot)
    }

    /// Builds a complete live-workspace program model with Living Biological Anatomy and anatomical 3D layout
    /// directly from disk files without creating any snapshot files (DEC-013, DEC-014).
    public static func buildLiveWorkspace(
        repoRoot: URL,
        includeTestsAndDocs: Bool = false,
        processEntryHints: [OrganismExternalEntryHint] = [],
        proposals: [OrganismProposal] = [], source: SourceIndexSnapshot? = nil
    ) throws -> (model: OrganismProgramModel, layout: OrganismLayoutSnapshot) {
        let built = try buildLiveWorkspaceWithFiles(
            repoRoot: repoRoot,
            includeTestsAndDocs: includeTestsAndDocs,
            processEntryHints: processEntryHints, proposals: proposals, source: source
        )
        return (model: built.model, layout: built.layout)
    }

    /// Builds a complete live-workspace model, layout, and the kept source file texts (used for exact revision diffing, DEC-020).
    public static func buildLiveWorkspaceWithFiles(
        repoRoot: URL,
        includeTestsAndDocs: Bool = false,
        processEntryHints: [OrganismExternalEntryHint] = [],
        proposals: [OrganismProposal] = [], source: SourceIndexSnapshot? = nil
    ) throws -> (model: OrganismProgramModel, layout: OrganismLayoutSnapshot, files: [String: String]) {
        let canonicalRoot = ProjectPaths.canonical(repoRoot)
        let candidatePaths = try OrganismWorkingTree.candidatePaths(canonicalRoot: canonicalRoot)
        let selection = readSelectedFiles(candidatePaths, under: canonicalRoot, includeTestsAndDocs: includeTestsAndDocs)

        let headCommit = OrganismWorkingTree.resolveHeadCommit(repoRoot: canonicalRoot)
        let snapshotId = OrganismSnapshotIdentity.liveWorkspaceId(includeTestsAndDocs: includeTestsAndDocs)

        var baseModel = OrganismModelBuilder.buildFromFiles(
            snapshotId: snapshotId, sourceKind: .liveWorkspace, gitRevision: headCommit,
            files: selection.kept, processEntryHints: processEntryHints, indexRoot: repoRoot
        )

        if !proposals.isEmpty, let source,
           let live = try? SourceCodeIndex.stored(root: repoRoot, scope: "organism:" + snapshotId),
           live.id == baseModel.sourceIndexID {
            baseModel.organProposals = proposals.compactMap {
                $0.validated(from: source, against: live, productionOnly: selection.excludedCount > 0)
            }
        }
        let enriched = enrich(
            model: baseModel,
            files: selection.kept,
            excludedCount: selection.excludedCount,
            excludedSummary: selection.excludedSummary,
            includesTestsAndDocs: includeTestsAndDocs
        )
        SourceCodeIndex.recordIntegrations(root: repoRoot, model: enriched)
        let arranged = arrange(enriched)
        return (model: arranged.model, layout: arranged.layout, files: selection.kept)
    }

    /// Reads only the production files, and everything when that would leave nothing to read.
    private static func readSelectedFiles(
        _ candidatePaths: [String],
        under canonicalRoot: URL,
        includeTestsAndDocs: Bool
    ) -> (kept: [String: String], excludedCount: Int, excludedSummary: String) {
        func read(_ paths: [String]) -> [String: String] {
            OrganismWorkingTree.readTextFiles(relativePaths: paths, under: canonicalRoot)
        }
        if includeTestsAndDocs { return (read(candidatePaths), 0, "") }

        var productionPaths: [String] = []
        var tally = OrganismNoiseTally()
        for path in candidatePaths {
            if let category = OrganismNoisePaths.category(for: path) {
                tally.add(category)
            } else {
                productionPaths.append(path)
            }
        }
        let production = read(productionPaths)
        guard production.isEmpty && !candidatePaths.isEmpty else {
            return (production, tally.total, tally.summary)
        }
        let everything = read(candidatePaths)
        return (everything, 0, everything.isEmpty ? "" : showingAllSummary(fileCount: everything.count))
    }

    /// Builds a complete committed Git revision model with identical production noise filtering,
    /// protocol/channel/I/O/security enrichment over real commit blobs, and anatomical 3D layout (DEC-020).
    public static func buildGitRevision(
        repoRoot: URL,
        gitRevision: String,
        includeTestsAndDocs: Bool = false,
        processEntryHints: [OrganismExternalEntryHint] = []
    ) throws -> (model: OrganismProgramModel, layout: OrganismLayoutSnapshot, resolvedCommit: String) {
        let built = try buildGitRevisionWithFiles(
            repoRoot: repoRoot,
            gitRevision: gitRevision,
            includeTestsAndDocs: includeTestsAndDocs,
            processEntryHints: processEntryHints
        )
        return (model: built.model, layout: built.layout, resolvedCommit: built.resolvedCommit)
    }

    /// Builds a committed Git revision model, layout, resolved commit SHA, and filtered source texts (DEC-020).
    public static func buildGitRevisionWithFiles(
        repoRoot: URL,
        gitRevision: String,
        includeTestsAndDocs: Bool = false,
        processEntryHints: [OrganismExternalEntryHint] = []
    ) throws -> (model: OrganismProgramModel, layout: OrganismLayoutSnapshot, files: [String: String], resolvedCommit: String) {
        let loaded = try OrganismModelBuilder.readGitRevisionTextFiles(repoRoot: repoRoot, gitRevision: gitRevision)
        let filtered = filterProductionFiles(loaded.files, includeTestsAndDocs: includeTestsAndDocs)
        let snapshotId = OrganismSnapshotIdentity.committedId(gitRevision: loaded.commitSha)
        let baseModel = OrganismModelBuilder.buildFromFiles(
            snapshotId: snapshotId,
            sourceKind: .committed,
            gitRevision: loaded.commitSha,
            files: filtered.kept,
            processEntryHints: processEntryHints, indexRoot: repoRoot
        )
        let enriched = enrich(
            model: baseModel,
            files: filtered.kept,
            excludedCount: filtered.excludedCount,
            excludedSummary: filtered.excludedSummary,
            includesTestsAndDocs: includeTestsAndDocs
        )
        SourceCodeIndex.recordIntegrations(root: repoRoot, model: enriched)
        let arranged = arrange(enriched)
        return (model: arranged.model, layout: arranged.layout, files: filtered.kept, resolvedCommit: loaded.commitSha)
    }

    /// Lays the model out anatomically, and by the generic engine when it has no anatomy.
    static func arrange(_ model: OrganismProgramModel) -> (model: OrganismProgramModel, layout: OrganismLayoutSnapshot) {
        guard let anatomy = model.anatomy else {
            return (model, OrganismLayoutEngine.computeInitialLayout(model: model))
        }
        let arranged = OrganismAnatomyLayout.layoutAnatomy(model: model, anatomy: anatomy)
        var laidOut = model
        laidOut.anatomy = arranged.anatomy
        return (laidOut, arranged.layout)
    }

    // MARK: - Living Biological Anatomy Enrichment

    /// Enriches `model` with physiological organ classifications, protocol-classified channels,
    /// cross-boundary bridge/RPC vessels, external boundary exchanges, static vital flows,
    /// and an executive body profile (DEC-013, DEC-014).
    public static func enrich(
        model: OrganismProgramModel,
        files: [String: String],
        excludedCount: Int = 0,
        excludedSummary: String = "",
        includesTestsAndDocs: Bool? = nil
    ) -> OrganismProgramModel {
        var normalizedFiles: [String: String] = [:]
        normalizedFiles.reserveCapacity(files.count)
        for (rawPath, text) in files {
            let norm = OrganismModelBuilder.normalizeRelativePath(rawPath)
            if !norm.isEmpty { normalizedFiles[norm] = text }
        }
        let scope = OrganismSourceScope(
            excludedCount: excludedCount, excludedSummary: excludedSummary, includesTestsAndDocs: includesTestsAndDocs
        )
        return OrganismEnrichment(model: model, files: normalizedFiles, scope: scope).enrichedModel()
    }
}
