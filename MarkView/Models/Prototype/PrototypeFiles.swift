import Foundation
import os
#if canImport(MarkViewCore)
import MarkViewCore
#endif

/// File-level rules of Prototype Studio: where a prototype lives, which paths an agent answer may
/// touch, how edits apply, and the version snapshots. Pure Foundation, so `tools/tests/prototype-tests.sh`
/// compiles it on its own.
///
/// A prototype is `<project>/docs/prototypes/<slug>/` with `prototype.json`, the live `site/` and one
/// `versions/vN/` copy of `site/` per accepted change. The folder is part of the project, so a prototype
/// can be committed and shared through the repository (DEC-006); `migrateLegacy` moves prototypes made
/// before that from `.dde/prototypes/`.
enum PrototypeFiles {

    struct File: Equatable {
        var path: String
        var content: String
    }

    /// Replaces the one occurrence of `find` in `path`.
    struct Edit: Equatable {
        var path: String
        var find: String
        var replace: String
    }

    struct Change: Equatable {
        var files: [File] = []
        var edits: [Edit] = []
        var deletes: [String] = []
        var isEmpty: Bool { files.isEmpty && edits.isEmpty && deletes.isEmpty }
    }

    enum Failure: LocalizedError, Equatable {
        case badPath(String)
        case tooLarge(String)
        /// Edits that could not be applied, one message each; nothing was written.
        case edits([String])

        var errorDescription: String? {
            switch self {
            case .badPath(let path): return "The assistant named a path outside the prototype: \(path)"
            case .tooLarge(let path): return "\(path) is too large for a prototype file."
            case .edits(let problems): return problems.joined(separator: "\n")
            }
        }
    }

    struct Entry: Codable, Equatable {
        var version: Int
        var instruction: String
        var summary: String
        var date: Date
    }

    /// How a prototype was made: designed from requirement documents, or reconstructed from the
    /// project's existing web-interface code (Previews from Existing Code).
    enum Mode: String, Codable, Sendable {
        case requirements, code
    }

    /// A source component a code-mode prototype reproduces (REQ-007, DEC-005): a component file of the
    /// sources (React, Vue, Svelte or Angular component; the template or HTML file of a plain page).
    /// The reconstruction marks the outermost element it reproduces with `data-mv-component="<path>"`.
    struct Component: Codable, Equatable, Sendable {
        /// The component file, relative to the project root.
        var path: String
        /// The file name without its extension ("OrderList").
        var label: String
        /// Names of the screens that use it, in plan order.
        var screens: [String] = []
        /// The isolated view, relative to `site/` (`components/<slug>.html`), when the generation produced one.
        var page: String? = nil
    }

    struct Manifest: Codable, Equatable {
        var title: String
        var slug: String
        var brief: String
        /// Sources (files or folders), relative to the project root: requirement documents in
        /// `.requirements` mode, the implementation that was reconstructed in `.code` mode. Empty
        /// means the whole project.
        var sources: [String]
        var version = 0
        var approved = false
        var screens: [String] = []
        var assumptions: [String] = []
        var history: [Entry] = []
        var mode = Mode.requirements
        /// Behaviour of the original code that the reconstruction does not reproduce (backend calls,
        /// authentication, Electron preload APIs, native dialogs…). Recorded once, at generation;
        /// review edits never change it (DEC-004).
        var gaps: [String] = []
        /// Code mode: the source components the prototype reproduces, from the plan and the markers
        /// in the generated files (`components(in:screens:)`). Recorded at generation and at each sync.
        var components: [Component] = []
        /// Code mode: the themes of the original found in the copied stylesheets, and the one the preview shows. Refreshed by
        /// a build and by a sync; the choice is the reviewer's and survives both (`PrototypeThemes`).
        var themes: ThemeRecord?
    }

    /// The themes of an original application that a root attribute selects, e.g. `data-theme` with dark and light.
    struct ThemeRecord: Codable, Equatable, Sendable {
        /// The attribute of the root element, e.g. `data-theme`.
        var attribute: String
        /// The values the stylesheets select, in order of first appearance, without repeats.
        var ids: [String]
        /// The theme the application starts with, as the build recorded it from the source; nil when it recorded none.
        var defaultID: String?
        /// The theme the reviewer chose for the preview; nil keeps the default (or, with no default, the look the prototype has),
        /// the empty string is "original look": no attribute at all.
        var chosen: String?

        /// The id applied to the preview's root element, nil for none.
        var effective: String? {
            if let chosen {
                if chosen.isEmpty { return nil }
                if ids.contains(chosen) { return chosen }
            }
            if let defaultID, ids.contains(defaultID) { return defaultID }
            return nil
        }
    }

    /// One message of the review conversation as saved in `conversation.json`; images are file names in `attachments/`.
    struct StoredMessage: Codable, Equatable {
        var role: String
        var text: String
        var images: [String] = []
    }

    /// Text formats only: the agent answers with text, and the export stays reviewable.
    static let allowedExtensions: Set<String> = ["html", "css", "js", "json", "svg", "txt", "md", "csv"]
    static let maxFileBytes = 600_000

    // MARK: - Locations

    /// Where prototypes live, relative to the project root: committed with the project (DEC-006). The
    /// single source of truth for every path producer and consumer, `PrototypeReference` included.
    static let storageFolder = "docs/prototypes"
    /// Where prototypes lived before DEC-006; `migrateLegacy` moves them once, `PrototypeReference` still reads the path.
    static let legacyStorageFolder = ProjectPaths.legacyPrototypesRelativePath

    static func storage(root: URL) -> URL {
        root.appendingPathComponent(storageFolder, isDirectory: true)
    }

    static func folder(root: URL, slug: String) -> URL {
        storage(root: root).appendingPathComponent(slug, isDirectory: true)
    }
    static func site(of folder: URL) -> URL { folder.appendingPathComponent("site", isDirectory: true) }
    static func versionFolder(of folder: URL, _ version: Int) -> URL {
        folder.appendingPathComponent("versions/v\(version)", isDirectory: true)
    }
    static func manifestURL(of folder: URL) -> URL { folder.appendingPathComponent("prototype.json") }

    /// Where the implementation ZIP of an approved prototype goes, relative to the project root: a derived,
    /// binary artifact that is not review material, so it stays outside the committed `docs/` tree (DEC-006).
    static let exportsFolder = ProjectPaths.prototypeExportsRelativePath

    /// `<root>/.dde/exports/prototypes/<slug>-v<version>.zip`.
    static func exportArchive(root: URL, slug: String, version: Int) -> URL {
        root.appendingPathComponent(exportsFolder, isDirectory: true).appendingPathComponent("\(slug)-v\(version).zip")
    }

    /// Lowercase words joined by dashes, unique among the existing prototypes.
    static func slug(for title: String, existing: Set<String>) -> String {
        let base = title.lowercased().map { $0.isLetter || $0.isNumber ? String($0) : "-" }.joined()
            .split(separator: "-").prefix(6).joined(separator: "-")
        let stem = base.isEmpty ? "prototype" : base
        var candidate = stem, n = 2
        while existing.contains(candidate) { candidate = "\(stem)-\(n)"; n += 1 }
        return candidate
    }

    static func existingSlugs(root: URL) -> [String] {
        let names = (try? FileManager.default.contentsOfDirectory(atPath: storage(root: root).path)) ?? []
        return names.filter { FileManager.default.fileExists(atPath: manifestURL(of: folder(root: root, slug: $0)).path) }
            .sorted()
    }

    // MARK: - Conversation

    static func conversationURL(of folder: URL) -> URL { folder.appendingPathComponent("conversation.json") }

    /// The saved conversation; nil when there is none or it cannot be read (logged; the next save copies it to a backup first).
    static func loadConversation(_ folder: URL) -> [StoredMessage]? {
        PlainJSONFile.read([StoredMessage].self, from: conversationURL(of: folder), owner: "prototype conversation").value
    }

    static func saveConversation(_ messages: [StoredMessage], in folder: URL) {
        do {
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            try PlainJSONFile.write(JSONEncoder().encode(messages), replacing: [StoredMessage].self, at: conversationURL(of: folder),
                                    owner: "prototype conversation")
        } catch {
            AppLog.store.error("The prototype conversation was not saved: \(error.localizedDescription)")
        }
    }

    // MARK: - Manifest

    private static var manifestDecoder: JSONDecoder {
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        return decoder
    }

    /// The prototype's manifest; nil when there is none or it cannot be read (logged; the file stays and the next save copies it
    /// to a backup first).
    static func loadManifest(_ folder: URL) -> Manifest? {
        PlainJSONFile.read(Manifest.self, from: manifestURL(of: folder), using: manifestDecoder, owner: "prototype manifest").value
    }

    static func saveManifest(_ manifest: Manifest, in folder: URL) throws {
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        encoder.dateEncodingStrategy = .iso8601
        try PlainJSONFile.write(encoder.encode(manifest), replacing: Manifest.self, at: manifestURL(of: folder),
                                checking: .init(decoder: manifestDecoder), owner: "prototype manifest")
    }

    // MARK: - Paths and files

    /// The normalised relative path, or `badPath` for anything absolute, hidden, climbing out of the
    /// site or not a text format.
    static func validate(path raw: String) throws -> String {
        let path = raw.trimmingCharacters(in: .whitespaces)
        let parts = path.split(separator: "/", omittingEmptySubsequences: true).map(String.init)
        guard !path.isEmpty, !path.hasPrefix("/"), !path.contains("\\"), let first = parts.first, let last = parts.last,
              !isReserved(first: first),
              !parts.contains(where: { $0 == ".." || $0 == "." || $0.hasPrefix(".") }),
              allowedExtensions.contains((last as NSString).pathExtension.lowercased()) else {
            throw Failure.badPath(raw)
        }
        return parts.joined(separator: "/")
    }

    /// Where the app's own stylesheets, fonts and images are copied, unchanged, with their folder layout (BUG-050). The
    /// assistant neither reads nor writes it: a copied theme is hundreds of kilobytes, and editing it would stop it being the original.
    static let originalFolder = "original"

    /// Where MarkView keeps the files it owns in a prototype from code (BUG-060): the page structure the shell links. Like
    /// `original/`, the assistant neither reads nor writes it, so a rule that must not vary cannot be edited away by a revision.
    static let ownedFolder = "markview"

    /// Folders of `site` that are not the assistant's: it neither reads nor writes what is in them.
    static let reservedFolders: Set<String> = [originalFolder, ownedFolder]

    private static func isReserved(first component: String) -> Bool { reservedFolders.contains(component) }

    /// Every text file under `site`, sorted by path; the copied originals and the files MarkView owns are not part of it.
    static func read(site: URL) -> [File] {
        guard let walker = FileManager.default.enumerator(at: site, includingPropertiesForKeys: [.isRegularFileKey]) else { return [] }
        var files: [File] = []
        let base = site.standardizedFileURL.path + "/"
        for case let url as URL in walker {
            let full = url.standardizedFileURL.path
            guard full.hasPrefix(base), !reservedFolders.contains(where: { full.hasPrefix(base + $0 + "/") }),
                  (try? url.resourceValues(forKeys: [.isRegularFileKey]))?.isRegularFile == true,
                  let text = try? String(contentsOf: url, encoding: .utf8) else { continue }
            files.append(File(path: String(full.dropFirst(base.count)), content: text))
        }
        return files.sorted { $0.path < $1.path }
    }

    /// Applies `change` to `site`. Files replace, edits patch (each `find` must occur exactly once),
    /// deletes remove. Nothing is written unless every part is valid.
    @discardableResult
    static func apply(_ change: Change, to site: URL) throws -> [String] {
        let applied = try applying(change, to: Dictionary(uniqueKeysWithValues: read(site: site).map { ($0.path, $0.content) }))
        let state = applied.state
        let removed = applied.removed
        let fm = FileManager.default
        for path in applied.touched.sorted() {
            guard let text = state[path] else { continue }
            let url = site.appendingPathComponent(path)
            try fm.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
            try AtomicFile.write(text, to: url)
        }
        for path in removed { try? fm.removeItem(at: site.appendingPathComponent(path)) }
        return applied.touched.sorted()
    }

    /// What a change does to a set of files, before anything is written.
    struct Applied: Equatable {
        /// Every file (path → text) after the change.
        var state: [String: String]
        /// The files the change wrote or patched.
        var touched: Set<String>
        /// The files it deleted that existed.
        var removed: [String]
    }

    /// The rules of `apply` on files held in memory (path → text): the same validation, the same exactly-once
    /// edits. A revise run that owns one file is checked with this, so a bad answer is retried before the run
    /// that needs the whole prototype writes anything.
    static func applying(_ change: Change, to files: [String: String]) throws -> Applied {
        var state = files
        var touched = Set<String>()
        for file in change.files {
            let path = try validate(path: file.path)
            guard file.content.utf8.count <= maxFileBytes else { throw Failure.tooLarge(path) }
            state[path] = file.content
            touched.insert(path)
        }
        try apply(change.edits, to: &state, touched: &touched)
        var removed: [String] = []
        for path in change.deletes {
            let path = try validate(path: path)
            if state.removeValue(forKey: path) != nil { removed.append(path) }
        }
        return Applied(state: state, touched: touched, removed: removed)
    }

    /// Patches the files in memory; the problems of all edits that cannot apply are thrown together.
    private static func apply(_ edits: [Edit], to state: inout [String: String], touched: inout Set<String>) throws {
        var problems: [String] = []
        for edit in edits {
            let path = try validate(path: edit.path)
            guard let text = state[path] else { problems.append("\(path): the file does not exist"); continue }
            guard !edit.find.isEmpty else { problems.append("\(path): empty text to find"); continue }
            let count = text.components(separatedBy: edit.find).count - 1
            guard count == 1 else {
                problems.append("\(path): the text to find occurs \(count) times (it must occur exactly once): \(edit.find.prefix(80))")
                continue
            }
            let patched = text.replacingOccurrences(of: edit.find, with: edit.replace)
            guard patched.utf8.count <= maxFileBytes else { throw Failure.tooLarge(path) }
            state[path] = patched
            touched.insert(path)
        }
        if !problems.isEmpty { throw Failure.edits(problems) }
    }

    // MARK: - Agent answers

    /// A change from the structured answer of the assistant (`files`, `edits`, `delete`; each optional).
    static func change(from answer: Any?) -> Change {
        guard let object = answer as? [String: Any] else { return Change() }
        func text(_ item: [String: Any], _ key: String) -> String { item[key] as? String ?? "" }
        let files = (object["files"] as? [[String: Any]] ?? []).map { File(path: text($0, "path"), content: text($0, "content")) }
        let edits = (object["edits"] as? [[String: Any]] ?? []).map {
            Edit(path: text($0, "path"), find: text($0, "find"), replace: text($0, "replace"))
        }
        return Change(files: files, edits: edits, deletes: object["delete"] as? [String] ?? [])
    }

    /// Replaces the line `<!--SCREENS-->` of the foundation's index.html with one script tag per screen; nil when
    /// the line is missing. The tags are the program's, not the assistant's, so a screen can never be left unloaded.
    static func insertScreenScripts(into html: String, ids: [String]) -> String? {
        let marker = "<!--SCREENS-->"
        guard html.contains(marker) else { return nil }
        let tags = ids.map { "<script src=\"screens/\($0).js\"></script>" }.joined(separator: "\n")
        return html.replacingOccurrences(of: marker, with: marker + "\n" + tags)
    }

    // MARK: - Versions

    /// Copies `site` to `versions/v<version>`.
    static func snapshot(folder: URL, version: Int) throws {
        let target = versionFolder(of: folder, version)
        let fm = FileManager.default
        try removeIfPresent(target)
        try fm.createDirectory(at: target.deletingLastPathComponent(), withIntermediateDirectories: true)
        try fm.copyItem(at: site(of: folder), to: target)
    }

    /// Makes `site` equal to `versions/v<version>`.
    static func restore(folder: URL, version: Int) throws {
        let source = versionFolder(of: folder, version)
        let fm = FileManager.default
        guard fm.fileExists(atPath: source.path) else { throw Failure.badPath("versions/v\(version)") }
        let live = site(of: folder)
        try removeIfPresent(live)
        try fm.copyItem(at: source, to: live)
    }

    /// Clears the way for a copy. Nothing at `url` is the ordinary case; any other failure is the caller's.
    private static func removeIfPresent(_ url: URL) throws {
        do {
            try FileManager.default.removeItem(at: url)
        } catch CocoaError.fileNoSuchFile {
            return
        }
    }
}

extension PrototypeFiles.Manifest {
    /// Lenient decoding, in an extension so the memberwise initializer stays: a `prototype.json`
    /// written before `mode`, `gaps` and `components` existed (or by a newer app with a mode this one
    /// does not know) still opens, with the defaults for what is missing.
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        title = try c.decode(String.self, forKey: .title)
        slug = try c.decode(String.self, forKey: .slug)
        brief = try c.decodeIfPresent(String.self, forKey: .brief) ?? ""
        sources = try c.decodeIfPresent([String].self, forKey: .sources) ?? []
        version = try c.decodeIfPresent(Int.self, forKey: .version) ?? 0
        approved = try c.decodeIfPresent(Bool.self, forKey: .approved) ?? false
        screens = try c.decodeIfPresent([String].self, forKey: .screens) ?? []
        assumptions = try c.decodeIfPresent([String].self, forKey: .assumptions) ?? []
        history = try c.decodeIfPresent([PrototypeFiles.Entry].self, forKey: .history) ?? []
        let rawMode = try c.decodeIfPresent(String.self, forKey: .mode) ?? ""
        mode = PrototypeFiles.Mode(rawValue: rawMode) ?? .requirements
        gaps = try c.decodeIfPresent([String].self, forKey: .gaps) ?? []
        components = try c.decodeIfPresent([PrototypeFiles.Component].self, forKey: .components) ?? []
        // A damaged theme record must not stop the prototype from opening: the themes are found again from the stylesheets.
        themes = (try? c.decodeIfPresent(PrototypeFiles.ThemeRecord.self, forKey: .themes)) ?? nil
    }
}
