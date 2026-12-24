import Foundation
#if canImport(MarkViewCore)
import MarkViewCore
#endif

/// Where a project's presentations are kept (interactive-project-presentation, DEC-006): `.dde/presentations/`, with an ignore file of
/// its own so version control reports nothing from it and the project's ignore rules are left alone. Each presentation has a folder
/// named by its identifier:
///
///     .dde/presentations/.gitignore
///     .dde/presentations/<id>/presentation.json   the name and the decks (text, markup of diagrams and animations)
///     .dde/presentations/<id>/reader.json         the reader's path and the slide position at each level
///     .dde/presentations/<id>/media/<file>.png    the generated illustrations
///
/// Everything here reads and writes files: call it off the main thread.
struct PresentationFiles: Sendable {
    let root: URL

    /// The reader's place in one presentation, saved apart from the decks: it changes with every slide, the decks rarely.
    struct ReaderPosition: Codable, Equatable {
        var path: [ReaderStep]
    }

    struct Loaded: Sendable {
        var presentations: [Presentation] = []
        var paths: [String: [ReaderStep]] = [:]
        /// One sentence for each file that is there but cannot be used.
        var problems: [String] = []
    }

    private static let documents = SchemaVersionedStore<Presentation>()
    private static let positions = SchemaVersionedStore<ReaderPosition>()

    var folder: URL { ProjectPaths.presentationsFolder(root) }

    /// The folder of one presentation; nil for an identifier that is not a plain folder name.
    func folder(of id: String) -> URL? {
        Self.isPlainName(id) ? folder.appendingPathComponent(id, isDirectory: true) : nil
    }

    /// The file of a generated illustration; nil for a name that is not a plain file name of the media folder.
    func mediaURL(_ file: String, of id: String) -> URL? {
        guard Self.isPlainName(file), let folder = folder(of: id) else { return nil }
        return folder.appendingPathComponent("media", isDirectory: true).appendingPathComponent(file)
    }

    /// A name that stays inside its folder: letters, digits, `.`, `_` and `-`, and not a dot name.
    static func isPlainName(_ name: String) -> Bool {
        !name.isEmpty && !name.hasPrefix(".") && name.count <= 120
            && name.unicodeScalars.allSatisfy { CharacterSet.alphanumerics.contains($0) || "._-".unicodeScalars.contains($0) }
    }

    /// Every presentation saved in the project, newest first, with the reader's saved path of each.
    func loadAll() -> Loaded {
        var loaded = Loaded()
        let names = ((try? FileManager.default.contentsOfDirectory(atPath: folder.path)) ?? []).filter(Self.isPlainName)
        for name in names {
            guard let home = folder(of: name) else { continue }
            let document = Self.documents.load(from: home.appendingPathComponent("presentation.json"))
            if let problem = document.problem { loaded.problems.append(problem) }
            // The folder's name is the identity: a file copied into another folder is not a second copy of the same presentation.
            guard let presentation = document.value, presentation.id == name, presentation.overview != nil else { continue }
            loaded.presentations.append(presentation)
            let position = Self.positions.load(from: home.appendingPathComponent("reader.json"))
            if let problem = position.problem { loaded.problems.append(problem) }
            loaded.paths[name] = position.value?.path ?? []
        }
        loaded.presentations.sort { $0.createdAt > $1.createdAt }
        return loaded
    }

    /// Makes the presentations folder and the ignore file that keeps it out of version control.
    func prepare() throws {
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let ignore = folder.appendingPathComponent(".gitignore")
        if !FileManager.default.fileExists(atPath: ignore.path) {
            try AtomicFile.write("# Presentations are each reader's own: they stay on this Mac and out of Git.\n*\n", to: ignore)
        }
    }

    func save(_ presentation: Presentation) throws {
        guard let home = folder(of: presentation.id) else { throw CocoaError(.fileWriteInvalidFileName) }
        try prepare()
        try Self.documents.save(presentation, to: home.appendingPathComponent("presentation.json"))
    }

    func save(path: [ReaderStep], of id: String) throws {
        guard let home = folder(of: id) else { throw CocoaError(.fileWriteInvalidFileName) }
        try prepare()
        try Self.positions.save(ReaderPosition(path: path), to: home.appendingPathComponent("reader.json"))
    }

    func saveMedia(_ data: Data, as file: String, of id: String) throws {
        guard let url = mediaURL(file, of: id) else { throw CocoaError(.fileWriteInvalidFileName) }
        try prepare()
        try AtomicFile.write(data, to: url)
    }

    /// Removes one presentation from the project: its decks, its pictures and the reader's place in it.
    func remove(_ id: String) throws {
        guard let home = folder(of: id) else { throw CocoaError(.fileWriteInvalidFileName) }
        guard FileManager.default.fileExists(atPath: home.path) else { return }
        try FileManager.default.removeItem(at: home)
    }

    /// Removes illustrations no slide shows any more (a regenerated deck's old ones).
    func removeMedia(_ files: [String], of id: String) {
        for file in files {
            guard let url = mediaURL(file, of: id), FileManager.default.fileExists(atPath: url.path) else { continue }
            do {
                try FileManager.default.removeItem(at: url)
            } catch {
                AppLog.store.error("Presentations: an unused illustration could not be removed: \(error.localizedDescription)")
            }
        }
    }
}

/// Reads the project for a presentation (DEC-010): the files version control does not ignore, never a secret-like one. A request
/// gets its whole knowledge of the project from the digest built here; the assistant itself is given no access to the folder.
enum PresentationProjectScan {
    /// The largest file whose text is read.
    static let maxFileBytes = 300_000

    /// The files of the project that version control does not ignore, relative to `root`. Git lists them when the folder is a
    /// repository; a folder without version control has no ignored files, so it is walked, less the folders that are never sources.
    static func listFiles(root: URL) async -> [String] {
        let canonical = ProjectPaths.canonical(root)
        let listed = await Subprocess.run(SubprocessSpec(
            executable: "git", arguments: ["-C", canonical.path, "ls-files", "-co", "--exclude-standard", "-z"],
            timeout: 60, maxOutputBytes: 64 * 1024 * 1024))
        if listed.succeeded, !listed.truncated {
            return listed.stdout.split(separator: "\0").map(String.init).filter { !$0.isEmpty }
        }
        return walk(canonical)
    }

    private static func walk(_ root: URL) -> [String] {
        let keys: [URLResourceKey] = [.isRegularFileKey, .isDirectoryKey, .isSymbolicLinkKey]
        guard let enumerator = FileManager.default.enumerator(at: root, includingPropertiesForKeys: keys) else { return [] }
        var paths: [String] = []
        while let url = enumerator.nextObject() as? URL, paths.count < 50_000 {
            guard let values = try? url.resourceValues(forKeys: Set(keys)) else { continue }
            if values.isSymbolicLink == true || values.isDirectory == true {
                if values.isSymbolicLink == true || PresentationSources.usable([url.lastPathComponent + "/x"]).isEmpty {
                    enumerator.skipDescendants()
                }
                continue
            }
            guard values.isRegularFile == true, let relative = ProjectPaths.relativePath(of: url, under: root) else { continue }
            paths.append(relative)
        }
        return paths
    }

    /// The text of a project file by its relative path: nil for a path that leaves the project, a link, a file that is too large,
    /// binary or unreadable.
    static func text(of path: String, root: URL) -> String? {
        let url = root.appendingPathComponent(path)
        guard !path.hasPrefix("/"), !path.split(separator: "/").contains(".."), ProjectPaths.containsStrictly(url, root: root),
              let values = try? url.resourceValues(forKeys: [.isRegularFileKey, .isSymbolicLinkKey, .fileSizeKey]),
              values.isRegularFile == true, values.isSymbolicLink != true, (values.fileSize ?? 0) <= maxFileBytes,
              let data = try? Data(contentsOf: url), !data.contains(0) else { return nil }
        return String(data: data, encoding: .utf8)
    }

    /// What a request for the overview (`topic` nil) or for a topic deck says about the project.
    static func digest(root: URL, topic: String?) async -> PresentationSources.Digest {
        let canonical = ProjectPaths.canonical(root)
        let paths = await listFiles(root: canonical)
        return PresentationSources.digest(paths: paths, topic: topic) { text(of: $0, root: canonical) }
    }

    /// The decks of `presentation` whose recorded sources changed since they were generated (DEC-005). A source that became ignored or
    /// secret-like counts as gone.
    static func staleDecks(of presentation: Presentation, root: URL) async -> Set<String> {
        let canonical = ProjectPaths.canonical(root)
        let allowed = Set(PresentationSources.usable(await listFiles(root: canonical)))
        var texts: [String: String?] = [:]
        func read(_ path: String) -> String? {
            if let known = texts[path] { return known }
            let text = allowed.contains(path) ? text(of: path, root: canonical) : nil
            texts[path] = .some(text)
            return text
        }
        return Set(presentation.decks.filter { !PresentationSources.changed($0.sources, read: read).isEmpty }.map(\.id))
    }

    /// The file of a project image or video a slide names, or nil when the slide may not show it: the path has to stay inside the
    /// project and must not be a secret-like file.
    static func mediaURL(_ path: String, root: URL) -> URL? {
        let url = root.appendingPathComponent(path)
        guard !path.hasPrefix("/"), !PresentationSources.isSecretLike(path), ProjectPaths.containsStrictly(url, root: root),
              FileManager.default.fileExists(atPath: url.path) else { return nil }
        return url
    }
}
