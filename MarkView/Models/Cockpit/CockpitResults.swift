import Foundation
import Darwin
#if canImport(MarkViewCore)
import MarkViewCore
#endif

/// A result retains the reviewed plan and build even if the linked QA details are deliberately deleted.
struct CockpitResult: Codable, Equatable, Identifiable {
    var id: UUID = UUID()
    var plan: CockpitPlan
    var build: String
    var outcome: String
    var qaRunID: String?
    var scenarioID: String? = nil
}

struct CockpitLinkedResult: Identifiable {
    var result: CockpitResult
    var detailsDeleted: Bool
    var id: UUID { result.id }
}

/// Disk operations and QA cleanup share a process-wide file lock, including across MarkView windows and app instances.
enum CockpitResults {
    enum StoreError: Error { case lock, invalidRunID, missingRun }

    private static let fileStore = SchemaVersionedStore<CockpitResult>(dates: .referenceDate)

    private static func directory(_ root: URL) -> URL { ProjectPaths.cockpitResultsFolder(root) }

    static func withLock<T>(_ root: URL, _ body: () throws -> T) throws -> T {
        let parent = ProjectPaths.cockpitFolder(root)
        try FileManager.default.createDirectory(at: parent, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        try FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: parent.path)
        let fd = open(parent.appendingPathComponent("retention.lock").path, O_CREAT | O_RDWR, mode_t(0o600))
        guard fd >= 0 else { throw StoreError.lock }
        defer { close(fd) }
        guard flock(fd, LOCK_EX) == 0 else { throw StoreError.lock }
        defer { flock(fd, LOCK_UN) }
        return try body()
    }

    /// Call only while holding `withLock`; a malformed result fails closed so cleanup cannot discard linked evidence.
    static func linkedRunIDsLocked(_ root: URL) throws -> Set<String> {
        let folder = directory(root)
        guard FileManager.default.fileExists(atPath: folder.path) else { return [] }
        let urls = try FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil)
        var ids = Set<String>()
        for url in urls where url.pathExtension == "json" {
            let result = try fileStore.load(from: url).get()
            if let id = result.qaRunID {
                guard QARunRetention.runID(inBugKey: id + ":result") == id else { throw StoreError.invalidRunID }
                ids.insert(id)
            }
        }
        return ids
    }

    static func save(_ result: CockpitResult, root: URL) throws {
        try withLock(root) {
            if let id = result.qaRunID {
                guard QARunRetention.runID(inBugKey: id + ":result") == id else { throw StoreError.invalidRunID }
                guard FileManager.default.fileExists(atPath: QAStore.runFolder(root, runID: id).appendingPathComponent("run.json").path) else { throw StoreError.missingRun }
            }
            let folder = directory(root)
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
            try FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: folder.path)
            let url = folder.appendingPathComponent(result.id.uuidString + ".json")
            try fileStore.save(result, to: url, permissions: 0o600)
        }
    }

    static func loadAll(root: URL) throws -> [CockpitLinkedResult] {
        guard FileManager.default.fileExists(atPath: directory(root).path) else { return [] }
        return try withLock(root) {
            let folder = directory(root)
            guard FileManager.default.fileExists(atPath: folder.path) else { return [] }
            let urls = try FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil)
            return try urls.filter { $0.pathExtension == "json" }.sorted { $0.lastPathComponent < $1.lastPathComponent }
                .map { try linkedResult(at: $0, root: root) }
        }
    }

    private static func linkedResult(at url: URL, root: URL) throws -> CockpitLinkedResult {
        let result = try fileStore.load(from: url).get()
        guard let id = result.qaRunID else { return CockpitLinkedResult(result: result, detailsDeleted: false) }
        guard QARunRetention.runID(inBugKey: id + ":result") == id else { throw StoreError.invalidRunID }
        let deleted = !FileManager.default.fileExists(atPath: QAStore.runFolder(root, runID: id).appendingPathComponent("run.json").path)
        return CockpitLinkedResult(result: result, detailsDeleted: deleted)
    }
}

/// What QA's run cleanup asks of the Cockpit's results: the runs they link, read under the lock they are saved under (`QARunLinks`).
struct CockpitRunLinks: QARunLinks {
    func withLock<T>(_ root: URL, _ body: () throws -> T) throws -> T { try CockpitResults.withLock(root, body) }
    func linkedRunIDsLocked(_ root: URL) throws -> Set<String> { try CockpitResults.linkedRunIDsLocked(root) }
}
