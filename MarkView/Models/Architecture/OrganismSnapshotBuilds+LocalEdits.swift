import Foundation
import MarkViewCore

/// Local-edits snapshots: a capture of the working tree, or of a folder that is no git repository.
extension OrganismSnapshotBuilds {
    static func localCapture(
        repoRoot: URL,
        previousArtifact: OrganismSnapshotArtifact?,
        processEntryHints: [OrganismExternalEntryHint]
    ) -> Result<OrganismLoadedSnapshot, Error> {
        Result {
            let captured = try OrganismModelBuilder.captureWorkingTreeSnapshot(
                repoRoot: repoRoot,
                baseCommit: nil,
                includeUntracked: true,
                explicitFiles: nil
            )
            let artifact: OrganismSnapshotArtifact
            if let existing = try OrganismStorage.loadSnapshot(snapshotId: captured.snapshotId, in: repoRoot) {
                artifact = existing
            } else {
                let sourceDir = try OrganismStorage.persistCapturedSources(
                    captured.files,
                    snapshotId: captured.snapshotId,
                    in: repoRoot
                )
                let model = try OrganismModelBuilder.buildFromCapturedDirectory(
                    sourceDirectory: sourceDir,
                    snapshotId: captured.snapshotId,
                    gitRevision: captured.gitRevision,
                    processEntryHints: processEntryHints, indexRoot: repoRoot
                )
                let basePrevious = previousArtifact
                    ?? OrganismSnapshotLoader.savedArtifact(
                        snapshotId: OrganismSnapshotIdentity.committedId(gitRevision: captured.gitRevision),
                        in: repoRoot
                    )
                    ?? OrganismSnapshotLoader.latestSavedArtifact(in: repoRoot)
                artifact = try saveLocalEdits(model, previous: basePrevious, in: repoRoot)
            }
            let status = "Captured local snapshot at \(artifact.model.gitRevision.prefix(8)) (\(artifact.model.files.count) files)"
            return OrganismSnapshotLoader.assemble(
                try OrganismSnapshotLoader.prepared(artifact, in: repoRoot), in: repoRoot, status: status, activeGitRef: nil
            )
        }
    }

    /// The local snapshot of a folder that is no git repository, built from the text files in it.
    static func directorySnapshot(
        repoRoot: URL,
        previousArtifact: OrganismSnapshotArtifact?,
        processEntryHints: [OrganismExternalEntryHint]
    ) throws -> OrganismSnapshotArtifact {
        let syntheticBase = String(repeating: "0", count: 40)
        let files = textFiles(under: repoRoot)
        let rawFiles = files.mapValues(\.data)
        let digest = OrganismSnapshotIdentity.computeCanonicalDigest(files: rawFiles)
        let snapshotId = OrganismSnapshotIdentity.localEditsId(baseCommit: syntheticBase, contentDigest: digest)
        if let existing = try OrganismStorage.loadSnapshot(snapshotId: snapshotId, in: repoRoot) {
            return existing
        }
        _ = try OrganismStorage.persistCapturedSources(rawFiles, snapshotId: snapshotId, in: repoRoot)
        let model = OrganismModelBuilder.buildFromFiles(
            snapshotId: snapshotId,
            sourceKind: .localEdits,
            gitRevision: syntheticBase,
            files: files.mapValues(\.text),
            processEntryHints: processEntryHints, indexRoot: repoRoot
        )
        return try saveLocalEdits(model, previous: previousArtifact, in: repoRoot)
    }

    private static func saveLocalEdits(
        _ model: OrganismProgramModel, previous: OrganismSnapshotArtifact?, in repoRoot: URL
    ) throws -> OrganismSnapshotArtifact {
        let layout = previous.map {
            OrganismLayoutEngine.carryForwardLayout(
                newModel: model, previousLayout: $0.layout, previousModel: $0.model, gitRenames: [:]
            )
        } ?? OrganismLayoutEngine.computeInitialLayout(model: model)
        let artifact = OrganismSnapshotArtifact(
            schemaVersion: OrganismConstants.snapshotSchemaVersion,
            model: model,
            layout: layout,
            capturedSourcesRelativePath: OrganismStorage.capturedSourcesRelativePath(for: model.snapshotId, in: repoRoot)
        )
        try OrganismBoundaryStore.freezeLiveRules(for: model.snapshotId, in: repoRoot)
        _ = try OrganismStorage.saveSnapshot(artifact, in: repoRoot)
        return artifact
    }

    /// The UTF-8 files of up to 512 KB under `repoRoot`, by repository path, without dependency and build folders.
    private static func textFiles(under repoRoot: URL) -> [String: (data: Data, text: String)] {
        let canonicalRoot = ProjectPaths.canonical(repoRoot)
        let skipped: Set<String> = [
            "node_modules", "build", "dist", "out", "target", "Pods", "DerivedData",
            ".build", "venv", ".venv", "__pycache__", ".git", ProjectPaths.localFolderName,
            ProjectPaths.insightFolderName
        ]
        var files: [String: (data: Data, text: String)] = [:]
        guard let enumerator = FileManager.default.enumerator(
            at: canonicalRoot,
            includingPropertiesForKeys: [.isDirectoryKey, .isRegularFileKey, .fileSizeKey],
            options: [.skipsHiddenFiles]
        ) else { return files }
        for case let fileURL as URL in enumerator {
            let values = try? fileURL.resourceValues(forKeys: [.isDirectoryKey, .isRegularFileKey, .fileSizeKey])
            if values?.isDirectory == true {
                if skipped.contains(fileURL.lastPathComponent) { enumerator.skipDescendants() }
                continue
            }
            guard values?.isRegularFile == true,
                  (values?.fileSize ?? 0) <= 512 * 1024,
                  let rel = ProjectPaths.relativePath(of: fileURL, under: canonicalRoot),
                  !rel.isEmpty,
                  let data = try? Data(contentsOf: fileURL),
                  !data.contains(0),
                  let text = String(data: data, encoding: .utf8) else { continue }
            files[rel] = (data, text)
        }
        return files
    }
}
