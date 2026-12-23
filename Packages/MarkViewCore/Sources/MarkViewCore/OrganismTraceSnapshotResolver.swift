import Foundation

/// Verifies the source a recording claims and returns the snapshot it is bound to, building it if needed.
enum OrganismTraceSnapshotResolver {
    static func verifyGitCommitExists(_ gitCommit: String, in repoRoot: URL) throws {
        let res = Subprocess.runBlocking(SubprocessSpec(
            executable: "git", arguments: ["-C", repoRoot.path, "rev-parse", "--verify", "\(gitCommit)^{commit}"], timeout: 15
        ))
        let resolved = res.stdout.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        guard res.succeeded, resolved == gitCommit else {
            throw OrganismTraceImportError.missingOrInvalidGitCommit(gitCommit)
        }
    }

    static func checkCapture(_ snapshotId: String, gitCommit: String, in repoRoot: URL) throws {
        let root = ProjectPaths.organismSourcesFolder(repoRoot)
        let directory = root.appendingPathComponent(OrganismSnapshotIdentity.safeFilename(for: snapshotId), isDirectory: true)
        guard ProjectPaths.containsStrictly(directory, root: root), directoryExists(directory) else {
            throw OrganismTraceImportError.snapshotNotFound(snapshotId)
        }
        let actual = try OrganismModelBuilder.capturedIdentity(in: directory, baseCommit: gitCommit)
        guard actual == snapshotId else {
            throw OrganismTraceImportError.sourceDigestMismatch(expected: snapshotId, actual: actual)
        }
    }

    static func resolveOrBuild(
        manifest: OrganismTraceManifest,
        bundleURL: URL,
        repoRoot: URL
    ) throws -> OrganismSnapshotArtifact {
        switch manifest.sourceKind {
        case .committed:
            return try committedSnapshot(gitCommit: manifest.gitCommit, in: repoRoot)
        case .localEdits:
            return try localEditsSnapshot(manifest: manifest, bundleURL: bundleURL, repoRoot: repoRoot)
        case .liveWorkspace:
            throw OrganismTraceImportError.invalidOTLPJSON("Live workspace mode cannot be imported as a recorded trace snapshot.")
        }
    }

    private static func committedSnapshot(gitCommit: String, in repoRoot: URL) throws -> OrganismSnapshotArtifact {
        let snapshotId = OrganismSnapshotIdentity.committedId(gitRevision: gitCommit)
        if let existing = try loadVerifiedSnapshot(snapshotId: snapshotId, gitCommit: gitCommit, in: repoRoot) {
            return existing
        }
        let model = try OrganismModelBuilder.buildFromGitRevision(repoRoot: repoRoot, gitRevision: gitCommit)
        let layout = computeCarriedOrInitialLayout(for: model, preferredBaseSnapshotId: nil, in: repoRoot)
        let artifact = OrganismSnapshotArtifact(model: model, layout: layout, capturedSourcesRelativePath: nil)
        try OrganismStorage.saveSnapshot(artifact, in: repoRoot)
        return artifact
    }

    private static func localEditsSnapshot(
        manifest: OrganismTraceManifest,
        bundleURL: URL,
        repoRoot: URL
    ) throws -> OrganismSnapshotArtifact {
        guard let snapshotId = manifest.sources.sourceSnapshotId, !snapshotId.isEmpty else {
            throw OrganismTraceImportError.missingSourceSnapshotId
        }
        let overlayDir = bundleURL.appendingPathComponent("source", isDirectory: true)
        let capturedDir = ProjectPaths.organismSourcesFolder(repoRoot)
            .appendingPathComponent(OrganismSnapshotIdentity.safeFilename(for: snapshotId), isDirectory: true)

        if directoryExists(overlayDir) {
            try captureOverlay(overlayDir, snapshotId: snapshotId, manifest: manifest, repoRoot: repoRoot)
        } else {
            try checkCapture(snapshotId, gitCommit: manifest.gitCommit, in: repoRoot)
        }
        if let existing = try loadVerifiedSnapshot(snapshotId: snapshotId, gitCommit: manifest.gitCommit, in: repoRoot) {
            return existing
        }
        return try buildAndSaveCapturedSnapshot(
            capturedDir: capturedDir, snapshotId: snapshotId, gitCommit: manifest.gitCommit, in: repoRoot
        )
    }

    /// Checks the bundle's `source/` overlay against the declared identity and keeps a verified copy of it.
    private static func captureOverlay(
        _ overlayDir: URL,
        snapshotId: String,
        manifest: OrganismTraceManifest,
        repoRoot: URL
    ) throws {
        try validateOverlayDirectory(overlayDir, capturedFiles: manifest.sources.capturedFiles)
        let (computedId, effectiveFiles) = try OrganismModelBuilder.materializeLocalOverlaySnapshot(
            repoRoot: repoRoot, baseCommit: manifest.gitCommit,
            overlayDirectory: overlayDir, deletedFiles: manifest.sources.deletedFiles
        )
        guard computedId == snapshotId else {
            throw OrganismTraceImportError.sourceDigestMismatch(expected: snapshotId, actual: computedId)
        }
        let capturedDir = ProjectPaths.organismSourcesFolder(repoRoot)
            .appendingPathComponent(OrganismSnapshotIdentity.safeFilename(for: snapshotId), isDirectory: true)
        if directoryExists(capturedDir) {
            try checkCapture(snapshotId, gitCommit: manifest.gitCommit, in: repoRoot)
        } else {
            try OrganismStorage.persistCapturedSources(effectiveFiles, snapshotId: snapshotId, in: repoRoot)
        }
    }

    private static func loadVerifiedSnapshot(
        snapshotId: String,
        gitCommit: String,
        in repoRoot: URL
    ) throws -> OrganismSnapshotArtifact? {
        guard let existing = try OrganismStorage.loadSnapshot(snapshotId: snapshotId, in: repoRoot) else { return nil }
        guard existing.model.gitRevision == gitCommit else {
            throw OrganismTraceImportError.snapshotBaseCommitMismatch(snapshotId: snapshotId, gitCommit: gitCommit)
        }
        return existing
    }

    private static func buildAndSaveCapturedSnapshot(
        capturedDir: URL,
        snapshotId: String,
        gitCommit: String,
        in repoRoot: URL
    ) throws -> OrganismSnapshotArtifact {
        let model = try OrganismModelBuilder.buildFromCapturedDirectory(
            sourceDirectory: capturedDir, snapshotId: snapshotId, gitRevision: gitCommit
        )
        let baseSnapshotId = OrganismSnapshotIdentity.committedId(gitRevision: gitCommit)
        let layout = computeCarriedOrInitialLayout(for: model, preferredBaseSnapshotId: baseSnapshotId, in: repoRoot)
        let artifact = OrganismSnapshotArtifact(
            model: model, layout: layout,
            capturedSourcesRelativePath: OrganismStorage.capturedSourcesRelativePath(for: snapshotId, in: repoRoot)
        )
        try OrganismStorage.saveSnapshot(artifact, in: repoRoot)
        return artifact
    }

    private static func validateOverlayDirectory(_ overlayDir: URL, capturedFiles: [String]) throws {
        let fm = FileManager.default
        let canonicalOverlay = ProjectPaths.canonical(overlayDir)
        for relPath in capturedFiles {
            let candidate = canonicalOverlay.appendingPathComponent(relPath)
            guard fm.fileExists(atPath: candidate.path) else {
                throw OrganismTraceImportError.invalidOTLPJSON("Captured source file missing under source/: \(relPath)")
            }
            let values = try candidate.resourceValues(forKeys: [.isRegularFileKey, .isSymbolicLinkKey])
            guard values.isSymbolicLink != true, values.isRegularFile == true,
                  ProjectPaths.containsStrictly(candidate, root: canonicalOverlay) else {
                throw OrganismTraceImportError.invalidOTLPJSON("Captured source file invalid or escapes source/: \(relPath)")
            }
        }
        if let enumerator = fm.enumerator(at: canonicalOverlay, includingPropertiesForKeys: [.isSymbolicLinkKey]) {
            while let item = enumerator.nextObject() as? URL {
                let values = try item.resourceValues(forKeys: [.isSymbolicLinkKey])
                if values.isSymbolicLink == true && !ProjectPaths.containsStrictly(item, root: canonicalOverlay) {
                    throw OrganismTraceImportError.invalidOTLPJSON("Bundle source/ contains a symbolic link escaping bundle root.")
                }
            }
        }
    }

    private static func computeCarriedOrInitialLayout(
        for model: OrganismProgramModel,
        preferredBaseSnapshotId: String?,
        in repoRoot: URL
    ) -> OrganismLayoutSnapshot {
        guard let prev = previousSnapshot(for: model, preferredBaseSnapshotId: preferredBaseSnapshotId, in: repoRoot) else {
            return OrganismLayoutEngine.computeInitialLayout(model: model)
        }
        let renames = prev.model.gitRevision == model.gitRevision
            ? [:]
            : OrganismModelBuilder.detectGitRenames(repoRoot: repoRoot, fromCommit: prev.model.gitRevision, toCommit: model.gitRevision)
        return OrganismLayoutEngine.carryForwardLayout(
            newModel: model, previousLayout: prev.layout, previousModel: prev.model, gitRenames: renames
        )
    }

    /// The snapshot whose layout the new one keeps: the preferred base, else the first other one that loads.
    private static func previousSnapshot(
        for model: OrganismProgramModel,
        preferredBaseSnapshotId: String?,
        in repoRoot: URL
    ) -> OrganismSnapshotArtifact? {
        if let preferred = preferredBaseSnapshotId {
            do {
                if let base = try OrganismStorage.loadSnapshot(snapshotId: preferred, in: repoRoot) { return base }
            } catch {
                AppLog.store.warning("OrganismTraceImporter: could not load base snapshot (\(StoredJSON.describe(error)))")
            }
        }
        for summary in OrganismStorage.listSnapshots(in: repoRoot) where summary.snapshotId != model.snapshotId {
            do {
                if let loaded = try OrganismStorage.loadSnapshot(snapshotId: summary.snapshotId, in: repoRoot) {
                    return loaded
                }
            } catch { continue }
        }
        return nil
    }

    private static func directoryExists(_ url: URL) -> Bool {
        var isDir: ObjCBool = false
        return FileManager.default.fileExists(atPath: url.path, isDirectory: &isDir) && isDir.boolValue
    }
}
