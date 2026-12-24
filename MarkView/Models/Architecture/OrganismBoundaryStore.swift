import Foundation
import MarkViewCore

/// Per-project sidecars leave source and cached analyzer artifacts intact. A second
/// window must preview again if the saved rules have changed in the meantime.
enum OrganismBoundaryStore {
    private static let lock = NSLock()

    private static func file(_ key: String, in repo: URL) throws -> URL {
        let root = ProjectPaths.canonical(repo)
        let folder = ProjectPaths.organismBoundariesFolder(root)
        let url = folder.appendingPathComponent(OrganismSnapshotIdentity.safeFilename(for: key) + ".json")
        var path = url
        while path.path != root.path {
            guard path.path != "/", (try? FileManager.default.destinationOfSymbolicLink(atPath: path.path)) == nil else {
                throw OrganismError.invalidRelativePath("organism/boundaries")
            }
            path.deleteLastPathComponent()
        }
        return url
    }

    static func load(_ key: String, in repo: URL) throws -> OrganismBoundaryRules {
        let result = SchemaVersionedStore<OrganismBoundaryRules>().load(from: try file(key, in: repo))
        if case .missing = result { return OrganismBoundaryRules(snapshotId: key) }
        let stored = try result.get()
        guard stored.snapshotId == key else { throw OrganismBoundaryRules.Problem.stale }
        return stored
    }

    static func save(_ rules: OrganismBoundaryRules, replacing base: OrganismBoundaryRules, in repo: URL) throws {
        lock.lock()
        defer { lock.unlock() }
        guard try load(rules.snapshotId, in: repo) == base else { throw OrganismBoundaryRules.Problem.stale }
        try SchemaVersionedStore<OrganismBoundaryRules>().save(rules, to: file(rules.snapshotId, in: repo))
    }

    static func freezeLiveRules(for snapshot: String, in repo: URL) throws {
        lock.lock()
        defer { lock.unlock() }
        let url = try file(snapshot, in: repo)
        guard !FileManager.default.fileExists(atPath: url.path) else { return }
        let live = try load(OrganismSnapshotIdentity.liveWorkspaceId(), in: repo)
        guard !live.rules.isEmpty else { return }
        try SchemaVersionedStore<OrganismBoundaryRules>().save(
            OrganismBoundaryRules(snapshotId: snapshot, rules: live.rules), to: url
        )
    }
}
