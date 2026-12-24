import Foundation
#if canImport(MarkViewCore)
import MarkViewCore
#endif

/// Where things of the open project are: its roots, relative paths, document ids and the files they name.
extension ProjectContext {
    // MARK: - ProjectProviding

    var rootNode: FileNode? { fileTree.rootNode }
    var root: URL? { fileTree.rootNode?.url }
    /// The open project folder, the one that gets a project color; nil for a single file's folder.
    var projectFolder: URL? { rootOpenedAsFolder ? root : nil }
    var aiProject: URL? { projectFolder }
    var linkedFolderURLs: [URL] { linkedFolders.map(\.url) }
    var searchRoots: [URL] { (root.map { [$0] } ?? []) + linkedFolderURLs }

    /// Changes whenever the searchable roots change (the project or its linked folders).
    var searchRootsKey: String { ([root?.path ?? ""] + linkedFolders.map(\.path)).joined(separator: "\n") }

    func relativePath(of url: URL) -> String {
        let path = url.standardizedFileURL.path
        if let root = root?.standardizedFileURL.path, path.hasPrefix(root + "/") {
            return String(path.dropFirst(root.count + 1))
        }
        if linkedFolder(containing: url) != nil, let root {
            return LinkedFolders.documentId(for: url, root: root, linked: linkedFolders)
        }
        return path
    }

    func refreshFileTree() { fileTree.refresh() }

    func cacheDirectory(for url: URL) -> URL {
        let path = url.standardizedFileURL.path
        let base: URL
        if let folder = root, path.hasPrefix(folder.standardizedFileURL.path + "/") {
            base = folder
        } else {
            base = url.deletingLastPathComponent()
        }
        return ProjectPaths.cacheFolder(base)
    }

    /// Canonical document id for `url` in the project: its path relative to the root (the parent folder for a single-file workspace).
    /// Must be used by EVERY docId producer so same-named files in different folders never collide.
    func documentId(for url: URL) -> String {
        LinkedFolders.documentId(for: url, root: root ?? url.deletingLastPathComponent(), linked: linkedFolders)
    }

    /// The file a document id of this project names: a path inside the project, or `@linked/<name>/…` inside a linked folder
    /// (Task 59); nil when it is neither on disk.
    func fileURL(forDocumentId id: String) -> URL? {
        if let linked = LinkedFolders.resolve(documentId: id, in: linkedFolders) {
            return FileManager.default.fileExists(atPath: linked.path) ? linked : nil
        }
        guard let root else { return nil }
        let direct = root.appendingPathComponent(id)
        return FileManager.default.fileExists(atPath: direct.path) ? direct : nil
    }

    /// The file a search hit names: `filePath` as it is or relative to the root, else the file the document id names, else the first file
    /// in the folder with that name.
    func fileURL(filePath: String?, fallbackDocumentId: String?) -> URL? {
        let fm = FileManager.default

        if let filePath, !filePath.isEmpty {
            let directURL = URL(fileURLWithPath: filePath)
            if fm.fileExists(atPath: directURL.path) {
                return directURL
            }

            if let rootURL = root {
                let relativeURL = rootURL.appendingPathComponent(filePath)
                if fm.fileExists(atPath: relativeURL.path) {
                    return relativeURL
                }
            }
        }

        guard let rootURL = root,
              let fallbackDocumentId,
              !fallbackDocumentId.isEmpty else { return nil }

        if let resolved = fileURL(forDocumentId: fallbackDocumentId) { return resolved }

        guard let enumerator = fm.enumerator(at: rootURL, includingPropertiesForKeys: nil, options: [.skipsHiddenFiles]) else {
            return nil
        }

        while let url = enumerator.nextObject() as? URL {
            if url.lastPathComponent == fallbackDocumentId {
                return url
            }
        }

        return nil
    }

    /// The linked folder that contains `url`, if any.
    func linkedFolder(containing url: URL) -> LinkedFolder? {
        LinkedFolders.folder(containing: url, in: linkedFolders)
    }

    /// The root `url` belongs to: the project folder, or the linked folder containing it.
    func containerRoot(for url: URL) -> URL? {
        if let root {
            let path = url.standardizedFileURL.path
            let rootPath = root.standardizedFileURL.path
            if path == rootPath || path.hasPrefix(rootPath + "/") { return root }
        }
        return linkedFolder(containing: url)?.url
    }
}
