import Foundation
import MarkViewCore

/// The difference between a base commit and a target commit or the working tree (DEC-020).
/// Reads files and runs git: call it off the main thread.
enum OrganismRevisionComparison {
    private struct Side {
        var model: OrganismProgramModel
        var layout: OrganismLayoutSnapshot
        var files: [String: String]
        var label: String
        var gitRef: String?
    }

    /// A nil `target` is the local working tree.
    static func compare(
        base: String, target: String?, _ analysis: OrganismAnalysisRequest
    ) -> Result<OrganismLoadedSnapshot, Error> {
        Result {
            let repoRoot = analysis.repoRoot
            let baseSide = try preparedBase(base, analysis)
            var targetSide = try target.map { try commitSide($0, analysis) } ?? liveSide(analysis)

            // Carry forward base positions onto target so unchanged/modified modules stay in place during comparison.
            OrganismSnapshotBuilds.carryForwardAnatomy(
                &targetSide.model, layout: &targetSide.layout, from: baseSide.model, previousLayout: baseSide.layout
            )

            let diff = OrganismRevisionDiffAnalyzer.diff(
                base: OrganismDiffSnapshot(model: baseSide.model, files: baseSide.files, label: baseSide.label),
                baseLayout: baseSide.layout,
                target: OrganismDiffSnapshot(model: targetSide.model, files: targetSide.files, label: targetSide.label),
                includeTestsAndDocs: analysis.includeTestsAndDocs
            )
            let artifact = OrganismSnapshotArtifact(
                schemaVersion: OrganismConstants.snapshotSchemaVersion,
                model: targetSide.model,
                layout: targetSide.layout,
                capturedSourcesRelativePath: nil
            )
            return OrganismSnapshotLoader.assemble(
                try OrganismSnapshotLoader.prepared(artifact, in: repoRoot), in: repoRoot,
                status: "Diff \(baseSide.label) → \(targetSide.label): \(diff.summary)",
                activeGitRef: targetSide.gitRef, revisionDiff: diff
            )
        }
    }

    /// The base commit with the anatomy and boundary rules it is shown with.
    private static func preparedBase(_ revision: String, _ analysis: OrganismAnalysisRequest) throws -> Side {
        var side = try commitSide(revision, analysis)
        let prepared = try OrganismSnapshotLoader.prepared(OrganismSnapshotArtifact(
            schemaVersion: OrganismConstants.snapshotSchemaVersion, model: side.model,
            layout: side.layout, capturedSourcesRelativePath: nil
        ), in: analysis.repoRoot)
        side.model = prepared.model
        side.layout = prepared.layout
        return side
    }

    private static func commitSide(_ revision: String, _ analysis: OrganismAnalysisRequest) throws -> Side {
        guard let sha = OrganismGitQueries.resolveCommit(revision, repoRoot: analysis.repoRoot) else {
            throw OrganismError.invalidGitRevision(revision)
        }
        let built = try OrganismAnatomyAnalyzer.buildGitRevisionWithFiles(
            repoRoot: analysis.repoRoot,
            gitRevision: sha,
            includeTestsAndDocs: analysis.includeTestsAndDocs,
            processEntryHints: analysis.processEntryHints
        )
        return Side(model: built.model, layout: built.layout, files: built.files,
                    label: label(revision, sha: sha), gitRef: revision)
    }

    private static func liveSide(_ analysis: OrganismAnalysisRequest) throws -> Side {
        let built = try OrganismAnatomyAnalyzer.buildLiveWorkspaceWithFiles(
            repoRoot: analysis.repoRoot,
            includeTestsAndDocs: analysis.includeTestsAndDocs,
            processEntryHints: analysis.processEntryHints
        )
        return Side(model: built.model, layout: built.layout, files: built.files, label: "Live Local", gitRef: nil)
    }

    private static func label(_ ref: String, sha: String) -> String {
        if OrganismSnapshotIdentity.isValidCommitHash(ref) {
            return String(sha.prefix(7))
        }
        return ref.count > 28 ? String(ref.prefix(25)) + "…" : ref
    }
}
