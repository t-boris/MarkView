import Foundation
import MarkViewCore

/// Where the exact version of a snapshot's file lives on disk, and the way back from such a file to its repository path
/// (REQ-001, REQ-004, REQ-006). Reads files and runs git: call it off the main thread.
enum OrganismSourceResolver {
    static func sourceURL(
        for path: String, snapshotId: String, repoRoot: URL, activeSnapshot: OrganismSnapshotArtifact?
    ) async -> URL? {
        // 0. Live local workspace mode opens the live file directly on disk (DEC-014).
        if snapshotId.hasPrefix("live:")
            || (snapshotId.isEmpty && activeSnapshot?.model.sourceKind == .liveWorkspace) {
            return liveFile(path, repoRoot: repoRoot)
        }

        // 1. Captured local-edit file takes priority when present for this snapshot.
        if !snapshotId.isEmpty,
           let captured = OrganismStorage.capturedSourceFileURL(
               snapshotId: snapshotId,
               relativePath: path,
               in: repoRoot
           ) {
            return captured
        }

        // 2. Load snapshot metadata to find its exact Git revision.
        // 3. Committed snapshot: materialize exact blob at gitRevision into Caches/MarkView/organism/...
        if let artifact = boundArtifact(snapshotId: snapshotId, repoRoot: repoRoot, activeSnapshot: activeSnapshot),
           artifact.model.sourceKind == .committed,
           OrganismSnapshotIdentity.isValidCommitHash(artifact.model.gitRevision),
           let materialized = await materialize(path, at: artifact.model.gitRevision,
                                                snapshotId: artifact.model.snapshotId, repoRoot: repoRoot) {
            return materialized
        }

        // A local snapshot stores the entire effective tree. A missing captured
        // file cannot be reconstructed from its base revision.
        // 4. Direct commit:<sha> materialization (e.g. removed files inspected in a revision diff, DEC-020).
        guard snapshotId.hasPrefix("commit:") else { return nil }
        let sha = String(snapshotId.dropFirst("commit:".count))
        guard OrganismSnapshotIdentity.isValidCommitHash(sha) else { return nil }
        return await materialize(path, at: sha, snapshotId: snapshotId, repoRoot: repoRoot)
    }

    static func relativePath(for url: URL, repoRoot: URL) -> String? {
        let stdPath = ProjectPaths.canonical(url).path
        // Captured local-edits sources folder: .dde/organism/sources/<snapshotKey>/<relPath>
        // Committed blob cache: ~/Library/Caches/MarkView/organism/<repoId>/<snapshotKey>/<relPath>
        return pathBelowSnapshotKey(stdPath, in: ProjectPaths.organismSourcesFolder(repoRoot))
            ?? pathBelowSnapshotKey(stdPath, in: repoCacheRoot(repoRoot: repoRoot))
    }

    private static func pathBelowSnapshotKey(_ path: String, in folder: URL) -> String? {
        let prefix = ProjectPaths.canonical(folder).path + "/"
        guard path.hasPrefix(prefix) else { return nil }
        let tail = String(path.dropFirst(prefix.count))
        guard let slash = tail.firstIndex(of: "/") else { return nil }
        let rel = String(tail[tail.index(after: slash)...])
        return rel.isEmpty ? nil : rel
    }

    private static func liveFile(_ path: String, repoRoot: URL) -> URL? {
        let file = repoRoot.appendingPathComponent(path).standardizedFileURL
        guard ProjectPaths.containsStrictly(file, root: repoRoot),
              FileManager.default.fileExists(atPath: file.path) else { return nil }
        return file
    }

    /// The shown snapshot when it is the asked one (or none was named), otherwise the saved one.
    private static func boundArtifact(
        snapshotId: String, repoRoot: URL, activeSnapshot: OrganismSnapshotArtifact?
    ) -> OrganismSnapshotArtifact? {
        if let activeSnapshot, activeSnapshot.model.snapshotId == snapshotId || snapshotId.isEmpty {
            return activeSnapshot
        }
        guard !snapshotId.isEmpty else { return nil }
        do {
            return try OrganismStorage.loadSnapshot(snapshotId: snapshotId, in: repoRoot)
        } catch {
            // Resolution goes on without the metadata: a `commit:<sha>` id still names its revision.
            AppLog.store.error("OrganismSourceResolver could not load the snapshot: \(error.localizedDescription)")
            return nil
        }
    }

    private static func materialize(_ path: String, at commit: String, snapshotId: String, repoRoot: URL) async -> URL? {
        let cacheDir = repoCacheRoot(repoRoot: repoRoot)
            .appendingPathComponent(OrganismSnapshotIdentity.safeFilename(for: snapshotId), isDirectory: true)
        return await ChangeSource.materialize(path: path, at: commit, into: cacheDir, root: repoRoot)
    }

    private static func repoCacheRoot(repoRoot: URL) -> URL {
        let base = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask).first
            ?? FileManager.default.temporaryDirectory
        return base
            .appendingPathComponent("MarkView", isDirectory: true)
            .appendingPathComponent("organism", isDirectory: true)
            .appendingPathComponent(ProjectPaths.projectCacheIdentifier(for: repoRoot), isDirectory: true)
    }
}
