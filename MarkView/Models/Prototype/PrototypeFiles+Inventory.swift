import Foundation
#if canImport(MarkViewCore)
import MarkViewCore
#endif

/// Which web-interface files a prototype from code is reconstructed from: the scope and its file listing.
extension PrototypeFiles {
    // MARK: - Scope (code mode)

    /// Whether a web app found at `appPath` (project-relative; "" for the root) belongs to the reconstruction
    /// scope `sources` (files or folders relative to the root). Nothing selected means the whole project
    /// (DEC-003); otherwise the app is in scope when it contains a selected source or lies inside a selected
    /// folder. The creator sheet lists the apps in scope and refuses to start when there are none.
    static func isInScope(appPath: String, sources: [String]) -> Bool {
        let app = normalizedRelative(appPath)
        let selected = sources.map(normalizedRelative).filter { !$0.isEmpty }
        guard !selected.isEmpty else { return true }
        return selected.contains { source in contains(folder: app, path: source) || contains(folder: source, path: app) }
    }

    /// Whether a web interface counts as detected in a scope (DEC-003): the project's web-app discovery found
    /// an app in it (`apps`), or the scope holds web-interface files by name (`inventory`), so a static site or
    /// an Electron renderer without a dev-server script qualifies. The creator sheet refuses to start otherwise.
    static func hasWebInterface<App>(inventory: Inventory, apps: [App]) -> Bool {
        !apps.isEmpty || !inventory.isEmpty
    }

    /// `path` is `folder` itself or inside it; the root ("") holds everything.
    private static func contains(folder: String, path: String) -> Bool {
        folder.isEmpty || folder == path || path.hasPrefix(folder + "/")
    }

    /// A project-relative path without surrounding whitespace, a leading `./` or trailing slashes; "." and "/" become "".
    static func normalizedRelative(_ raw: String) -> String {
        var path = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        while path.hasPrefix("./") { path.removeFirst(2) }
        while path.hasPrefix("/") { path.removeFirst() }
        while path.hasSuffix("/") { path.removeLast() }
        return path == "." ? "" : path
    }

    // MARK: - Inventory (code mode)

    /// One web-interface file of the reconstruction scope: its project-relative path and size. The
    /// content is never inlined; the assistant reads the files it needs with its own tools.
    struct InventoryEntry: Equatable, Sendable {
        var path: String
        var bytes: Int
    }

    /// The web-interface files under the selected sources, capped so a large project still fits a prompt.
    struct Inventory: Equatable, Sendable {
        var entries: [InventoryEntry] = []
        /// Files past the cap that are not in `entries`.
        var omitted = 0
        /// Test, story and mock files left out on purpose: they describe no screen, and in a large app they crowd out
        /// the interface (BUG-050: 143 of the first 400 files listed were tests, no widget was listed at all).
        var tests = 0
        /// How many files of each folder (by path, "" for the root) the cap dropped, so the listing can say where.
        var omittedByFolder: [String: Int] = [:]

        var isEmpty: Bool { entries.isEmpty }

        /// The listing the planner reads: one block per folder ("dir/ (n files, k KB)" and its files with their sizes),
        /// so no part of the tree is cut off by the alphabet and a long path is written once.
        var lines: [String] {
            var groups: [String: [InventoryEntry]] = [:]
            for entry in entries { groups[Self.folder(of: entry.path), default: []].append(entry) }
            var out: [String] = []
            for folder in Set(groups.keys).union(omittedByFolder.keys).sorted() {
                let files = (groups[folder] ?? []).sorted { $0.path < $1.path }
                let kilobytes = (files.reduce(0) { $0 + $1.bytes } + 512) / 1024
                out.append("\(folder.isEmpty ? "./" : folder + "/") (\(files.count) files, \(kilobytes) KB)")
                for file in files { out.append("- \((file.path as NSString).lastPathComponent) (\(file.bytes) bytes)") }
                if let more = omittedByFolder[folder], more > 0 { out.append("(+\(more) smaller files of this folder not listed)") }
            }
            if tests > 0 { out.append("Tests, stories and mocks left out: \(tests) files.") }
            if omitted > 0 { out.append("+\(omitted) more files not listed") }
            return out
        }

        static func folder(of path: String) -> String { (path as NSString).deletingLastPathComponent }
    }

    /// The most files one listing carries. Past it the smallest files go (stylesheets never do), folder by folder.
    static let inventoryLimit = 1200
    /// Files that describe a web interface; everything else (images, backend code, docs) is left out.
    static let inventoryExtensions: Set<String> = ["html", "htm", "css", "scss", "less", "js", "jsx", "ts", "tsx",
                                                   "vue", "svelte", "webmanifest"]
    /// The only `.json` files listed: package and app manifests, which name the framework and the entry points.
    static let inventoryJSONNames: Set<String> = ["package.json", "manifest.json", "app.json", "angular.json",
                                                  "tsconfig.json", "electron-builder.json"]
    private static let inventorySkippedFolders: Set<String> = ["node_modules", "dist", "build", "out", "target", "vendor",
                                                               "coverage", "Pods", "DerivedData", ".git", ProjectPaths.localFolderName]

    /// Folder names that hold tests, fixtures or mocks rather than the interface.
    private static let inventoryTestFolders: Set<String> = ["__tests__", "__mocks__", "__snapshots__", "__fixtures__", "tests", "test",
                                                            "e2e", "cypress", "fixtures", "mocks", "stories", "storybook"]

    /// A test, story, mock or type-declaration file: it describes no screen, so the planner is not shown it.
    static func isTestPath(_ path: String) -> Bool {
        let parts = path.lowercased().split(separator: "/").map(String.init)
        guard let name = parts.last else { return false }
        if parts.dropLast().contains(where: { inventoryTestFolders.contains($0) }) { return true }
        return [".test.", ".spec.", ".stories.", ".story.", ".mock.", ".mocks."].contains { name.contains($0) } || name.hasSuffix(".d.ts")
    }

    /// Whether a file name belongs in the inventory (web-interface formats; no minified bundles).
    static func isInventoryFile(_ name: String) -> Bool {
        let lower = name.lowercased()
        guard !lower.hasPrefix("."), !lower.hasSuffix(".min.js"), !lower.hasSuffix(".min.css") else { return false }
        let ext = (lower as NSString).pathExtension
        if ext == "json" { return inventoryJSONNames.contains(lower) }
        return inventoryExtensions.contains(ext)
    }

    /// The web-interface files under `sources` (files or folders relative to `root`; empty means the
    /// whole project), sorted by path, skipping dependency, build, VCS, `.dde` and hidden folders and the
    /// prototypes themselves (`docs/prototypes`). A source outside the root or that does not exist is
    /// ignored. Pure file-system reading; the caller keeps it off the main thread.
    static func inventory(root: URL, sources: [String], limit: Int = inventoryLimit,
                          fileManager: FileManager = .default) -> Inventory {
        let base = root.standardizedFileURL
        var scan = InventoryScan(base: base, fileManager: fileManager)
        for source in sources.isEmpty ? [""] : sources {
            let trimmed = source.trimmingCharacters(in: .whitespaces)
            let url = trimmed.isEmpty ? base : base.appendingPathComponent(trimmed).standardizedFileURL
            guard ProjectPaths.contains(url, root: base) else { continue }
            scan.add(source: url)
        }
        return capped(scan.entries.sorted { $0.path < $1.path }, limit: max(0, limit), tests: scan.tests)
    }

    /// The listing of `entries` (sorted by path) cut to `limit` files.
    private static func capped(_ entries: [InventoryEntry], limit: Int, tests: Int) -> Inventory {
        guard entries.count > limit else { return Inventory(entries: entries, tests: tests) }
        // Over the cap the stylesheets stay and the largest files fill the rest; the alphabet decides nothing (BUG-050).
        let ranked = entries.sorted { a, b in
            let styleA = a.path.lowercased().hasSuffix(".css"), styleB = b.path.lowercased().hasSuffix(".css")
            if styleA != styleB { return styleA }
            return a.bytes != b.bytes ? a.bytes > b.bytes : a.path < b.path
        }
        let kept = Array(ranked.prefix(limit)).sorted { $0.path < $1.path }
        var byFolder: [String: Int] = [:]
        for entry in ranked.dropFirst(limit) { byFolder[Inventory.folder(of: entry.path), default: 0] += 1 }
        return Inventory(entries: kept, omitted: entries.count - limit, tests: tests, omittedByFolder: byFolder)
    }

    /// The files found so far while the selected sources are walked; a file reached twice is counted once.
    private struct InventoryScan {
        private let basePath: String
        private let storagePath: String
        private let fileManager: FileManager
        private var seen = Set<String>()
        private(set) var entries: [InventoryEntry] = []
        private(set) var tests = 0

        init(base: URL, fileManager: FileManager) {
            basePath = base.path + "/"
            storagePath = PrototypeFiles.storage(root: base).standardizedFileURL.path
            self.fileManager = fileManager
        }

        /// One selected source: a folder is walked, a file is taken by itself, a missing one is skipped.
        mutating func add(source url: URL) {
            var isDirectory: ObjCBool = false
            guard fileManager.fileExists(atPath: url.path, isDirectory: &isDirectory) else { return }
            if isDirectory.boolValue { walk(url) } else { add(file: url) }
        }

        private mutating func add(file url: URL) {
            let full = url.standardizedFileURL.path
            guard full.hasPrefix(basePath), !full.hasPrefix(storagePath + "/"), !seen.contains(full),
                  PrototypeFiles.isInventoryFile(url.lastPathComponent) else { return }
            seen.insert(full)
            let relative = String(full.dropFirst(basePath.count))
            if PrototypeFiles.isTestPath(relative) { tests += 1; return }
            let size = (try? url.resourceValues(forKeys: [.fileSizeKey]))?.fileSize ?? 0
            entries.append(InventoryEntry(path: relative, bytes: size))
        }

        private mutating func walk(_ folder: URL) {
            let keys: [URLResourceKey] = [.isDirectoryKey, .isRegularFileKey, .nameKey]
            guard let walker = fileManager.enumerator(at: folder, includingPropertiesForKeys: keys, options: []) else { return }
            for case let url as URL in walker {
                let values = try? url.resourceValues(forKeys: Set(keys))
                if values?.isDirectory == true {
                    if isSkipped(folder: url, name: values?.name ?? url.lastPathComponent) { walker.skipDescendants() }
                    continue
                }
                if values?.isRegularFile == true { add(file: url) }
            }
        }

        private func isSkipped(folder url: URL, name: String) -> Bool {
            name.hasPrefix(".") || PrototypeFiles.inventorySkippedFolders.contains(name) || url.standardizedFileURL.path == storagePath
        }
    }
}
