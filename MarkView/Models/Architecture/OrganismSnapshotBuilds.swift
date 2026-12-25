import Foundation
import MarkViewCore

/// What an analysis of the repository is asked to read.
struct OrganismAnalysisRequest: Sendable {
    let repoRoot: URL
    let includeTestsAndDocs: Bool
    let processEntryHints: [OrganismExternalEntryHint]
    var architecture: ArchitectureSnapshot?
    var index: SourceIndexSnapshot?

    func proposals(in source: SourceIndexSnapshot?) -> [OrganismProposal] {
        guard let source, let map = architecture?.interpretation, map.signature == source.id else { return [] }
        var paths = Dictionary(uniqueKeysWithValues: source.groups.map { ($0.id, $0.paths) })
        if let modules = architecture?.view("modules"),
           let model = CodeArchitecture.currentModel(architecture?.codeModel, modules: modules) {
            for item in model.components { paths["technical:" + item.id] = item.paths }
        }
        return map.organs.compactMap { organ in
            let members = organ.members.compactMap { paths[$0] }
            guard members.count == organ.members.count else { return nil }
            return OrganismProposal(id: organ.id, name: organ.name, purpose: organ.purpose,
                                    paths: Set(members.joined()).sorted(), system: organ.system,
                                    role: organ.role.flatMap(OrganismPhysiologicalSystem.init(rawValue:)))
        }
    }
}

/// Builds snapshots from the working tree, a commit, or a plain folder. Reads files and runs git: call it off the main thread.
enum OrganismSnapshotBuilds {
    static func liveWorkspace(
        _ analysis: OrganismAnalysisRequest, previousArtifact: OrganismSnapshotArtifact?
    ) -> Result<OrganismLoadedSnapshot, Error> {
        Result {
            let repoRoot = analysis.repoRoot
            let source = analysis.index ?? (try? SourceCodeIndex.stored(root: repoRoot, scope: "xray"))
            let proposals = analysis.proposals(in: source)
            var built = try OrganismAnatomyAnalyzer.buildLiveWorkspace(
                repoRoot: repoRoot,
                includeTestsAndDocs: analysis.includeTestsAndDocs,
                processEntryHints: analysis.processEntryHints, proposals: proposals, source: source
            )
            if let prev = previousArtifact,
               prev.model.sourceKind == .liveWorkspace,
               prev.model.snapshotId == built.model.snapshotId {
                carryForwardAnatomy(&built.model, layout: &built.layout, from: prev.model, previousLayout: prev.layout)
            }
            let artifact = OrganismSnapshotArtifact(
                schemaVersion: OrganismConstants.snapshotSchemaVersion,
                model: built.model,
                layout: built.layout,
                capturedSourcesRelativePath: nil
            )
            let archetype = built.model.anatomy?.profile.archetypeLabel ?? "Application"
            let status = "\(archetype) · \(built.model.modules.count) modules, \(built.model.files.count) files (live local)"
            return OrganismSnapshotLoader.assemble(
                try OrganismSnapshotLoader.prepared(artifact, in: repoRoot), in: repoRoot, status: status, activeGitRef: nil
            )
        }
    }

    static func revision(
        _ requestedRevision: String?, _ analysis: OrganismAnalysisRequest, previousArtifact: OrganismSnapshotArtifact?
    ) -> Result<OrganismLoadedSnapshot, Error> {
        Result {
            let repoRoot = analysis.repoRoot
            let revInput = (requestedRevision?.trimmingCharacters(in: .whitespacesAndNewlines)).flatMap { $0.isEmpty ? nil : $0 } ?? "HEAD"
            let resolvedCommit = OrganismGitQueries.resolveCommit(revInput, repoRoot: repoRoot)
            let shortRevision = String((resolvedCommit ?? revInput).prefix(8))
            let displayRef = requestedRevision.flatMap { $0.isEmpty ? nil : $0 } ?? shortRevision

            let artifact: OrganismSnapshotArtifact
            let status: String
            if let commitSha = resolvedCommit {
                artifact = try committedArtifact(commitSha, analysis, previousArtifact: previousArtifact)
                let archetype = artifact.model.anatomy?.profile.archetypeLabel ?? "Application"
                status = "\(archetype) · \(displayRef) (\(artifact.model.modules.count) modules, \(artifact.model.files.count) files)"
            } else if requestedRevision == nil {
                // Non-Git repository fallback: model files directly from directory as a local snapshot.
                artifact = try directorySnapshot(
                    repoRoot: repoRoot,
                    previousArtifact: previousArtifact,
                    processEntryHints: analysis.processEntryHints
                )
                status = "Built snapshot from local folder (\(artifact.model.modules.count) modules, \(artifact.model.files.count) files)"
            } else {
                throw OrganismError.invalidGitRevision(revInput)
            }

            return OrganismSnapshotLoader.assemble(
                try OrganismSnapshotLoader.prepared(artifact, in: repoRoot), in: repoRoot, status: status, activeGitRef: displayRef
            )
        }
    }

    /// The saved snapshot of the commit when it is up to date, otherwise a new one that is saved.
    private static func committedArtifact(
        _ commitSha: String, _ analysis: OrganismAnalysisRequest, previousArtifact: OrganismSnapshotArtifact?
    ) throws -> OrganismSnapshotArtifact {
        let repoRoot = analysis.repoRoot
        let snapshotId = OrganismSnapshotIdentity.committedId(gitRevision: commitSha)
        let existing = try OrganismStorage.loadSnapshot(snapshotId: snapshotId, in: repoRoot)
        if let existing, isUpToDate(existing, includeTestsAndDocs: analysis.includeTestsAndDocs) {
            return existing
        }
        var builtRev = try OrganismAnatomyAnalyzer.buildGitRevision(
            repoRoot: repoRoot,
            gitRevision: commitSha,
            includeTestsAndDocs: analysis.includeTestsAndDocs,
            processEntryHints: analysis.processEntryHints
        )
        if let basePrevious = previousArtifact ?? OrganismSnapshotLoader.latestSavedArtifact(in: repoRoot),
           basePrevious.model.sourceKind != .liveWorkspace,
           basePrevious.model.gitRevision != commitSha {
            carryForwardAnatomy(&builtRev.model, layout: &builtRev.layout,
                                from: basePrevious.model, previousLayout: basePrevious.layout)
        }
        if let savedCam = existing?.layout.camera {
            builtRev.layout.camera = savedCam
        }
        let built = OrganismSnapshotArtifact(
            schemaVersion: OrganismConstants.snapshotSchemaVersion,
            model: builtRev.model,
            layout: builtRev.layout,
            capturedSourcesRelativePath: nil
        )
        _ = try OrganismStorage.saveSnapshot(built, in: repoRoot)
        return built
    }

    private static func isUpToDate(_ artifact: OrganismSnapshotArtifact, includeTestsAndDocs: Bool) -> Bool {
        artifact.model.analyzerVersion == OrganismConstants.analyzerVersion
            && artifact.layout.visualRulesVersion == OrganismConstants.visualRulesVersion
            && artifact.model.anatomy?.security != nil
            && artifact.model.anatomy?.profile.includesTestsAndDocs == includeTestsAndDocs
    }

    /// Keep what the previous layout placed where it was. A model without anatomy keeps its own layout.
    static func carryForwardAnatomy(
        _ model: inout OrganismProgramModel, layout: inout OrganismLayoutSnapshot,
        from previousModel: OrganismProgramModel, previousLayout: OrganismLayoutSnapshot
    ) {
        guard var anatomy = model.anatomy else { return }
        let carried = OrganismAnatomyLayout.carryForwardAnatomicalLayout(
            newModel: model,
            newAnatomy: anatomy,
            previousLayout: previousLayout,
            previousModel: previousModel
        )
        OrganismAnatomyLayout.settle(
            &anatomy,
            layout: carried.layout,
            spineAxis: carried.spineAxis,
            bodyBounds: carried.bodyBounds,
            files: model.files
        )
        model.anatomy = anatomy
        layout = carried.layout
    }
}
