import Foundation
#if canImport(MarkViewCore)
import MarkViewCore
#endif

// MARK: - Commit and storage

extension ArchitectureStore {
    func commit(_ next: ArchitectureSnapshot, db: SemanticDatabase?) {
        let graphsChanged = snapshot?.processGraphs != next.processGraphs
        snapshot = next
        showsUnsaved = false
        if let db {
            let previous = databaseSave
            databaseSave = Task {
                await previous?.value
                do { try await db.saveArchitecture(next) } catch {
                    self.error = "Could not save the architecture: \(error.localizedDescription)"
                }
            }
        }
        if db == nil, let file = persistenceFile { persist(next, to: file) }
        if graphsChanged, let root = rootPath { review.recomputeWorkflowImpact(root: URL(fileURLWithPath: root, isDirectory: true)) }
        revision += 1
    }

    /// Apply `change` to the snapshot on screen. The stages of Analyze run side by side and each changes only its own part, so none
    /// writes an older copy over what another found; the change cannot await, so no stage writes between its read and its write.
    func update(save: Bool, db: SemanticDatabase?, _ change: (inout ArchitectureSnapshot) -> Void) {
        guard var next = snapshot else { return }
        change(&next)
        guard !save else { return commit(next, db: db) }
        snapshot = next
        showsUnsaved = true
        revision += 1
    }

    /// Folder writes finish in commit order, including a save still in flight while the tab reopens.
    private func persist(_ snapshot: ArchitectureSnapshot, to file: URL) {
        let previous = databaseSave
        databaseSave = Task.detached(priority: .utility) {
            await previous?.value
            var stored = snapshot
            stored.ratings = stored.ratings.filter { !ImportanceRater.isTemporary($0.key) }
            let encoder = JSONEncoder()
            encoder.dateEncodingStrategy = .iso8601
            do {
                let data = try encoder.encode(stored)
                try FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
                try AtomicFile.write(data, to: file)
            } catch { AppLog.store.error("Could not save the folder X-Ray: \(error.localizedDescription)") }
        }
    }

    func storedSnapshot(db: SemanticDatabase?) async -> ArchitectureSnapshot? {
        if let stored = await db?.loadArchitecture() { return Self.sourceCompatible(stored) }
        guard let file = persistenceFile else { return nil }
        await databaseSave?.value
        return await Task.detached(priority: .userInitiated) {
            guard let data = try? Data(contentsOf: file) else { return nil as ArchitectureSnapshot? }
            let decoder = JSONDecoder()
            decoder.dateDecodingStrategy = .iso8601
            return StoredJSON.decode(ArchitectureSnapshot.self, from: data, using: decoder, owner: "X-Ray snapshot")
                .map(Self.sourceCompatible)
        }.value
    }

    private nonisolated static func sourceCompatible(_ stored: ArchitectureSnapshot) -> ArchitectureSnapshot {
        guard stored.logicalSignature?.hasPrefix("source-index:") != true else { return stored }
        var next = stored
        next.views.removeAll { $0.id == "logical" }
        next.components = []
        next.assignments = [:]
        next.logicalDraft = true
        return next
    }
}
