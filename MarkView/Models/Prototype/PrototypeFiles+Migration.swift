import Foundation
#if canImport(MarkViewCore)
import MarkViewCore
#endif

/// The one-time move of prototypes from `.dde/prototypes/` to `docs/prototypes/` (DEC-006).
extension PrototypeFiles {
    // MARK: - Migration (DEC-006)

    /// What `migrateLegacy` did: the slugs it moved and the ones it left in place.
    struct MigrationReport: Equatable, Sendable {
        var moved: [String] = []
        /// Left in `.dde/prototypes/`: a prototype of the same slug already exists in `docs/prototypes/`.
        var conflicts: [String] = []
        /// Left in place because the move failed; each with the error text.
        var failed: [String] = []
        /// Implementation ZIPs moved out of the prototypes to `.dde/exports/prototypes/`, by file name: a
        /// derived binary never reaches the committed tree (DEC-006).
        var exports: [String] = []

        var isEmpty: Bool { moved.isEmpty && conflicts.isEmpty && failed.isEmpty && exports.isEmpty }

        /// One line for the log.
        var summary: String {
            var parts: [String] = []
            if !moved.isEmpty { parts.append("moved \(moved.joined(separator: ", ")) to \(PrototypeFiles.storageFolder)") }
            if !exports.isEmpty { parts.append("moved export archives to \(PrototypeFiles.exportsFolder): \(exports.joined(separator: ", "))") }
            if !conflicts.isEmpty { parts.append("left in \(PrototypeFiles.legacyStorageFolder) (slug already in \(PrototypeFiles.storageFolder)): \(conflicts.joined(separator: ", "))") }
            if !failed.isEmpty { parts.append("could not move: \(failed.joined(separator: "; "))") }
            return parts.isEmpty ? "nothing to migrate" : parts.joined(separator: "; ")
        }
    }

    private struct ExportConflict: LocalizedError {
        var path: String
        var errorDescription: String? { "\(path) already exists" }
    }

    /// Moves every folder of `.dde/prototypes/` to `docs/prototypes/`, once. A folder whose name already
    /// exists at the new place is left where it is and reported. The implementation ZIPs an earlier app wrote
    /// to `<slug>/export/` go to `.dde/exports/prototypes/` first (`moveLegacyExports`), so no archive is
    /// committed with the prototype. Nothing else is deleted or rewritten, so the call is idempotent and safe to
    /// repeat on every project open. Pure file-system work; the caller keeps it off the main thread.
    static func migrateLegacy(root: URL, fileManager: FileManager = .default) -> MigrationReport {
        let legacy = root.appendingPathComponent(legacyStorageFolder, isDirectory: true)
        var isDirectory: ObjCBool = false
        guard fileManager.fileExists(atPath: legacy.path, isDirectory: &isDirectory), isDirectory.boolValue,
              let names = try? fileManager.contentsOfDirectory(atPath: legacy.path) else { return MigrationReport() }
        var report = MigrationReport()
        for name in names.sorted() where !name.hasPrefix(".") {
            let source = legacy.appendingPathComponent(name, isDirectory: true)
            guard fileManager.fileExists(atPath: source.path, isDirectory: &isDirectory), isDirectory.boolValue else { continue }
            let target = folder(root: root, slug: name)
            if fileManager.fileExists(atPath: target.path) {
                report.conflicts.append(name)
                continue
            }
            do {
                try fileManager.createDirectory(at: storage(root: root), withIntermediateDirectories: true)
                report.exports += try moveLegacyExports(from: source, root: root, fileManager: fileManager)
                try fileManager.moveItem(at: source, to: target)
                report.moved.append(name)
            } catch {
                report.failed.append("\(name): \(error.localizedDescription)")
            }
        }
        return report
    }

    /// Moves the `*.zip` files of `<prototype>/export/` (where apps before DEC-006 wrote the implementation
    /// archive) to `.dde/exports/prototypes/` and removes the `export/` folder once only hidden files remain;
    /// returns the archive names. An archive that cannot move, because one of that name is already in the
    /// exports folder or the move fails, throws, so the prototype stays in `.dde/prototypes/` and is reported
    /// rather than committed with the archive.
    private static func moveLegacyExports(from prototype: URL, root: URL, fileManager: FileManager) throws -> [String] {
        let exportFolder = prototype.appendingPathComponent("export", isDirectory: true)
        var isDirectory: ObjCBool = false
        guard fileManager.fileExists(atPath: exportFolder.path, isDirectory: &isDirectory), isDirectory.boolValue else { return [] }
        let exports = root.appendingPathComponent(exportsFolder, isDirectory: true)
        var moved: [String] = []
        for name in try fileManager.contentsOfDirectory(atPath: exportFolder.path).sorted()
        where !name.hasPrefix(".") && name.lowercased().hasSuffix(".zip") {
            let target = exports.appendingPathComponent(name)
            guard !fileManager.fileExists(atPath: target.path) else { throw ExportConflict(path: "\(exportsFolder)/\(name)") }
            try fileManager.createDirectory(at: exports, withIntermediateDirectories: true)
            try fileManager.moveItem(at: exportFolder.appendingPathComponent(name), to: target)
            moved.append(name)
        }
        let remaining = try fileManager.contentsOfDirectory(atPath: exportFolder.path).filter { !$0.hasPrefix(".") }
        if remaining.isEmpty { try fileManager.removeItem(at: exportFolder) }
        return moved
    }
}
