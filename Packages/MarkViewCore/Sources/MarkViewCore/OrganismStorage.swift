import Foundation

/// Local persistence for Code Organism snapshots, layouts, camera states, and captured source files
/// under `.dde/organism/` (REQ-001, REQ-003, DEC-007).
public enum OrganismStorage {
    /// Saves `artifact` atomically under `.dde/organism/snapshots/<safeId>.json`.
    @discardableResult
    public static func saveSnapshot(_ artifact: OrganismSnapshotArtifact, in repoRoot: URL) throws -> URL {
        let snapshotsFolder = ProjectPaths.organismSnapshotsFolder(repoRoot)
        let safeKey = OrganismSnapshotIdentity.safeFilename(for: artifact.model.snapshotId)
        let fileURL = snapshotsFolder.appendingPathComponent("\(safeKey).json")
        guard ProjectPaths.containsStrictly(fileURL, root: snapshotsFolder) else {
            throw OrganismError.invalidRelativePath(safeKey)
        }
        let data = try makeEncoder().encode(artifact)
        try AtomicFile.write(data, to: fileURL)
        return fileURL
    }

    /// Loads the persisted snapshot artifact for `snapshotId`, or returns `nil` if no snapshot exists yet.
    /// Throws if an existing snapshot file is unreadable or corrupt.
    public static func loadSnapshot(snapshotId: String, in repoRoot: URL) throws -> OrganismSnapshotArtifact? {
        let snapshotsFolder = ProjectPaths.organismSnapshotsFolder(repoRoot)
        let safeKey = OrganismSnapshotIdentity.safeFilename(for: snapshotId)
        let fileURL = snapshotsFolder.appendingPathComponent("\(safeKey).json")
        guard ProjectPaths.containsStrictly(fileURL, root: snapshotsFolder) else {
            throw OrganismError.invalidRelativePath(safeKey)
        }
        guard FileManager.default.fileExists(atPath: fileURL.path) else { return nil }
        let data = try Data(contentsOf: fileURL)
        do {
            let artifact = try makeDecoder().decode(OrganismSnapshotArtifact.self, from: data)
            guard artifact.model.snapshotId == snapshotId else {
                throw OrganismError.snapshotIdMismatch(expected: snapshotId, actual: artifact.model.snapshotId)
            }
            return artifact
        } catch {
            AppLog.store.warning("OrganismStorage.loadSnapshot: failed to decode snapshot (\(StoredJSON.describe(error)))")
            throw error
        }
    }

    /// Lists all readable persisted organism snapshots in `repoRoot`, most recently updated first.
    public static func listSnapshots(in repoRoot: URL) -> [OrganismSnapshotSummary] {
        let snapshotsFolder = ProjectPaths.organismSnapshotsFolder(repoRoot)
        let fm = FileManager.default
        guard fm.fileExists(atPath: snapshotsFolder.path) else { return [] }
        let entries: [String]
        do {
            entries = try fm.contentsOfDirectory(atPath: snapshotsFolder.path)
        } catch {
            AppLog.store.warning("OrganismStorage.listSnapshots: could not list snapshots folder (\(error.localizedDescription))")
            return []
        }

        let decoder = makeDecoder()
        var summaries: [OrganismSnapshotSummary] = []
        for entry in entries.sorted() where entry.hasSuffix(".json") {
            let fileURL = snapshotsFolder.appendingPathComponent(entry)
            guard ProjectPaths.containsStrictly(fileURL, root: snapshotsFolder) else { continue }
            let data: Data
            do {
                data = try Data(contentsOf: fileURL)
            } catch {
                AppLog.store.warning("OrganismStorage.listSnapshots: could not read snapshot file (\(error.localizedDescription))")
                continue
            }
            guard let artifact = StoredJSON.decode(
                OrganismSnapshotArtifact.self,
                from: data,
                using: decoder,
                owner: "OrganismStorage.listSnapshots"
            ) else {
                continue
            }
            summaries.append(
                OrganismSnapshotSummary(
                    snapshotId: artifact.model.snapshotId,
                    sourceKind: artifact.model.sourceKind,
                    gitRevision: artifact.model.gitRevision,
                    updatedAt: artifact.layout.updatedAt,
                    counts: .init(
                        modules: artifact.model.modules.count,
                        files: artifact.model.files.count,
                        functions: artifact.model.functions.count
                    )
                )
            )
        }

        return summaries.sorted { lhs, rhs in
            if lhs.updatedAt != rhs.updatedAt { return lhs.updatedAt > rhs.updatedAt }
            return lhs.snapshotId < rhs.snapshotId
        }
    }

    /// Persists exact captured source file bytes under `.dde/organism/sources/<safeId>/` using atomic writes.
    /// Rejects any relative path that attempts `..` traversal or escapes the snapshot source root.
    @discardableResult
    public static func persistCapturedSources(
        _ files: [String: Data],
        snapshotId: String,
        in repoRoot: URL
    ) throws -> URL {
        let sourcesRoot = ProjectPaths.organismSourcesFolder(repoRoot)
        let safeKey = OrganismSnapshotIdentity.safeFilename(for: snapshotId)
        let snapshotSourceDir = sourcesRoot.appendingPathComponent(safeKey, isDirectory: true)
        guard ProjectPaths.containsStrictly(snapshotSourceDir, root: sourcesRoot) else {
            throw OrganismError.invalidRelativePath(safeKey)
        }

        // Validate every path up front before writing any file.
        for rawPath in files.keys {
            guard OrganismModelBuilder.isSafeRelativePath(rawPath) else {
                throw OrganismError.invalidRelativePath(rawPath)
            }
            let dest = snapshotSourceDir.appendingPathComponent(rawPath)
            guard ProjectPaths.containsStrictly(dest, root: snapshotSourceDir) else {
                throw OrganismError.invalidRelativePath(rawPath)
            }
        }

        try FileManager.default.createDirectory(at: snapshotSourceDir, withIntermediateDirectories: true)
        for relPath in files.keys.sorted() {
            guard let data = files[relPath] else { continue }
            let dest = snapshotSourceDir.appendingPathComponent(relPath)
            guard ProjectPaths.containsStrictly(dest, root: snapshotSourceDir) else {
                throw OrganismError.invalidRelativePath(relPath)
            }
            try AtomicFile.write(data, to: dest)
        }
        return snapshotSourceDir
    }

    /// Resolves a previously persisted captured source file URL, returning `nil` if the path escapes
    /// the snapshot root or the file does not exist.
    public static func capturedSourceFileURL(
        snapshotId: String,
        relativePath: String,
        in repoRoot: URL
    ) -> URL? {
        guard OrganismModelBuilder.isSafeRelativePath(relativePath) else { return nil }
        let sourcesRoot = ProjectPaths.organismSourcesFolder(repoRoot)
        let safeKey = OrganismSnapshotIdentity.safeFilename(for: snapshotId)
        let snapshotSourceDir = sourcesRoot.appendingPathComponent(safeKey, isDirectory: true)
        guard ProjectPaths.containsStrictly(snapshotSourceDir, root: sourcesRoot) else { return nil }

        let candidate = snapshotSourceDir.appendingPathComponent(relativePath)
        guard ProjectPaths.containsStrictly(candidate, root: snapshotSourceDir) else { return nil }
        var isDir: ObjCBool = false
        guard FileManager.default.fileExists(atPath: candidate.path, isDirectory: &isDir), !isDir.boolValue else {
            return nil
        }
        return candidate
    }

    /// Updates and atomically persists only the saved camera viewpoint for an existing snapshot.
    public static func updateCamera(
        _ camera: OrganismCameraState,
        snapshotId: String,
        in repoRoot: URL
    ) throws {
        guard var artifact = try loadSnapshot(snapshotId: snapshotId, in: repoRoot) else {
            throw OrganismError.snapshotNotFound(snapshotId)
        }
        artifact.layout.camera = camera
        artifact.layout.updatedAt = Date()
        try saveSnapshot(artifact, in: repoRoot)
    }

    /// Computes the project-relative path to a snapshot's captured-sources directory.
    public static func capturedSourcesRelativePath(for snapshotId: String, in repoRoot: URL) -> String {
        let dir = ProjectPaths.organismSourcesFolder(repoRoot)
            .appendingPathComponent(OrganismSnapshotIdentity.safeFilename(for: snapshotId), isDirectory: true)
        return ProjectPaths.relativePath(of: dir, under: repoRoot)
            ?? (ProjectPaths.localFolderName + "/organism/sources/" + OrganismSnapshotIdentity.safeFilename(for: snapshotId))
    }

    // MARK: - JSON Configuration

    private static func makeEncoder() -> JSONEncoder {
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        return encoder
    }

    private static func makeDecoder() -> JSONDecoder {
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        return decoder
    }
}
