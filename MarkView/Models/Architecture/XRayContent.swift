import CryptoKit
import Foundation
#if canImport(MarkViewCore)
import MarkViewCore
#endif

/// What a file is made of, shown under its box in the Logical X-Ray: the collections of
/// like things it holds (issues, requirements, decisions, endpoints; types and functions
/// in code), each split into types, down to the single item and the line it starts on.
///
/// Files get a fast local outline during a scan. A deeper assistant outline is made
/// only when requested for a file. Outlines are kept per file under
/// `.dde/cache/xray-content/` and dropped when the file changes.
enum XRayContent {
    struct Item: Codable, Hashable {
        var name: String
        /// 1-based line where the item starts.
        var line: Int
        var summary: String?
        /// Text of that line without markup, to find the item in rendered markdown.
        var anchor: String?
    }

    struct Group: Codable, Hashable {
        /// Type of the items ("Bug", "Feature"); empty when the collection has no types.
        var name: String
        var items: [Item]
    }

    struct Collection: Codable, Hashable {
        var name: String
        var summary: String?
        var groups: [Group]
    }

    struct Outline: Codable {
        /// Size and modification date of the file it was made from.
        var signature: String
        var collections: [Collection]
        /// "ai" (read by the assistant) or "structure" (code declarations).
        var source: String
        /// Output language setting it was written for (AI outlines).
        var language: String?
    }

    /// Most content nodes sent to the diagram at once.
    static let maxDrawnNodes = 20_000
    /// Longest document text sent, in lines.
    static let maxLines = 2500

    // MARK: - Files

    static func isDocument(_ language: String?) -> Bool { language == "markdown" }

    /// Size and modification date: cheap to check, changes with every edit.
    static func signature(of file: URL) -> String? {
        guard let values = try? file.resourceValues(forKeys: [.fileSizeKey, .contentModificationDateKey]),
              let size = values.fileSize, let date = values.contentModificationDate else { return nil }
        return "\(size)-\(Int(date.timeIntervalSince1970 * 1000))"
    }

    static func cacheDirectory(root: URL) -> URL {
        ProjectPaths.xrayContentFolder(root)
    }

    private static func cacheFile(root: URL, path: String) -> URL {
        let key = SHA256.hash(data: Data(root.appendingPathComponent(path).standardizedFileURL.path.utf8))
            .map { String(format: "%02x", $0) }.joined().prefix(24)
        return cacheDirectory(root: root).appendingPathComponent(key + ".json")
    }

    /// Stored outlines of `paths` that still match their files.
    static func loadFresh(root: URL, paths: [String]) -> [String: Outline] {
        var outlines: [String: Outline] = [:]
        let decoder = JSONDecoder()
        for path in paths {
            guard let data = try? Data(contentsOf: cacheFile(root: root, path: path)),
                  let outline = StoredJSON.decode(Outline.self, from: data, using: decoder, owner: "X-Ray outline cache"),
                  outline.signature == signature(of: root.appendingPathComponent(path)) else { continue }
            outlines[path] = outline
        }
        return outlines
    }

    static func save(_ outline: Outline, root: URL, path: String) {
        let file = cacheFile(root: root, path: path)
        do {
            let data = try JSONEncoder().encode(outline)
            try FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
            try AtomicFile.write(data, to: file)
        } catch {
            // Only a cache: the outline in memory stays, and the file is outlined again when it is next needed.
            AppLog.store.error("X-Ray outline cache was not saved: \(error.localizedDescription)")
        }
    }

    // MARK: - Code: declarations

    /// A regular expression written in the app's source: a pattern that does not compile is a programming error.
    static func pattern(_ pattern: String, options: NSRegularExpression.Options = [.anchorsMatchLines]) -> NSRegularExpression {
        do {
            return try NSRegularExpression(pattern: pattern, options: options)
        } catch {
            preconditionFailure("The built-in pattern \(pattern) does not compile: \(error.localizedDescription)")
        }
    }

    /// (kind, name) captures per language; nested declarations included.
    private static let codePatterns: [String: NSRegularExpression] = {
        func re(_ source: String) -> NSRegularExpression { pattern(source) }
        let script = re(#"^\s*(?:export\s+)?(?:default\s+)?(?:async\s+)?(function\*?|class|interface|type|enum)\s+([A-Za-z_$][\w$]*)"#)
        return [
            "javascript": script, "typescript": script,
            "swift": re(#"^\s*(?:@[\w.]+(?:\([^)]*\))?\s+)*(?:(?:public|private|fileprivate|internal|open|final|static|class|override|nonisolated|mutating|required|convenience|indirect|lazy)\s+)*(class|struct|enum|protocol|actor|extension|func)\s+([A-Za-z_][\w.]*)"#),
            "python": re(#"^\s*(class|def|async\s+def)\s+([A-Za-z_]\w*)"#),
            "go": re(#"^(func|type)\s+(?:\([^)]*\)\s*)?([A-Za-z_]\w*)"#),
            "rust": re(#"^\s*(?:pub(?:\([^)]*\))?\s+)?(?:async\s+)?(fn|struct|enum|trait|impl|mod)\s+([A-Za-z_]\w*)"#),
            "java": re(#"^\s*(?:(?:public|private|protected|static|abstract|final)\s+)*(class|interface|enum|record)\s+([A-Za-z_]\w*)"#),
            "kotlin": re(#"^\s*(?:(?:data|sealed|abstract|open|private|internal|public|override|suspend)\s+)*(class|interface|object|fun)\s+([A-Za-z_]\w*)"#),
            "csharp": re(#"^\s*(?:(?:public|private|protected|internal|static|abstract|sealed|partial)\s+)*(class|interface|enum|record|struct)\s+([A-Za-z_]\w*)"#),
            "ruby": re(#"^\s*(class|module|def)\s+([A-Za-z_][\w.:?!]*)"#),
            "php": re(#"^\s*(?:(?:abstract|final|public|private|protected|static)\s+)*(class|interface|trait|function)\s+([A-Za-z_]\w*)"#),
        ]
    }()

    private static func group(ofKeyword keyword: String) -> String {
        switch keyword {
        case "func", "function", "function*", "def", "async def", "fn", "fun": return "Functions"
        case "extension", "impl": return "Extensions"
        case "mod", "module": return "Modules"
        default: return "Types"
        }
    }

    /// Languages `localOutline` can outline: declaration patterns plus HTML regions.
    static var outlineLanguages: Set<String> { Set(codePatterns.keys).union(["html"]) }

    /// Declarations of a code file grouped by kind, or nil when the language has no pattern.
    static func codeOutline(text: String, language: String?, signature: String) -> Outline? {
        guard let language, let regex = codePatterns[language] else { return nil }
        let lines = text.editorLines.map(String.init)
        var groups: [String: [Item]] = [:]
        var count = 0
        for (index, line) in lines.enumerated() where count < 300 {
            let range = NSRange(line.startIndex..., in: line)
            guard let match = regex.firstMatch(in: line, range: range),
                  let kindRange = Range(match.range(at: 1), in: line),
                  let nameRange = Range(match.range(at: 2), in: line) else { continue }
            let keyword = line[kindRange].replacingOccurrences(of: "  ", with: " ")
            let name = String(line[nameRange])
            groups[group(ofKeyword: keyword), default: []].append(Item(name: name, line: index + 1, summary: keyword))
            count += 1
        }
        // A file declaring one thing is described by its own box.
        guard count >= 2 else { return nil }
        let order = ["Types", "Extensions", "Modules", "Functions"]
        let collection = Collection(name: "Declarations", summary: nil,
                                    groups: order.compactMap { name in groups[name].map { Group(name: name, items: $0) } })
        return Outline(signature: signature, collections: [collection], source: "structure")
    }

    static func indexedOutline(_ symbols: [StaticSymbol], signature: String) -> Outline? {
        let byKind = Dictionary(grouping: symbols.prefix(300), by: \.kind)
        let groups: [Group] = [(StaticSymbol.Kind.type, "Types"), (.function, "Functions"), (.method, "Methods"), (.property, "Properties")]
            .compactMap { kind, label in
                guard let items = byKind[kind] else { return nil }
                return Group(name: label, items: items.map {
                    Item(name: $0.qualifiedName, line: $0.startLine, summary: $0.kind.rawValue)
                })
            }
        guard !groups.isEmpty else { return nil }
        return Outline(signature: signature, collections: [Collection(name: "Declarations", groups: groups)], source: "structure")
    }

    /// Fast first pass for every supported file. Cached assistant outlines take
    /// precedence in the store; this only fills files without a reusable outline.
    static func localOutline(text: String, language: String?, signature: String) -> Outline? {
        if isDocument(language) { return markdownOutline(text: text, signature: signature) }
        if language == "html" { return htmlOutline(text: text, signature: signature) }
        return codeOutline(text: text, language: language, signature: signature)
    }

    private static func markdownOutline(text: String, signature: String) -> Outline? {
        var items: [Item] = []
        var fence: Character?
        for (index, line) in text.editorLines.enumerated() {
            let trimmed = line.trimmingCharacters(in: .whitespaces)
            if let marker = fenceMarker(of: trimmed) {
                if fence == nil { fence = marker } else if fence == marker { fence = nil }
                continue
            }
            guard fence == nil, let name = headingName(of: trimmed) else { continue }
            items.append(Item(name: name, line: index + 1, summary: nil, anchor: anchor(String(line))))
            if items.count == 300 { break }
        }
        guard items.count >= 2 else { return nil }
        return Outline(signature: signature,
                       collections: [Collection(name: "Sections", summary: nil,
                                                groups: [Group(name: "", items: items)])],
                       source: "structure")
    }

    /// The character of the code fence a trimmed line opens or closes, if it is one.
    private static func fenceMarker(of trimmed: String) -> Character? {
        guard let marker = trimmed.first, marker == "`" || marker == "~",
              trimmed.prefix(3).allSatisfy({ $0 == marker }), trimmed.count >= 3 else { return nil }
        return marker
    }

    /// The text of a trimmed markdown heading line, without its hashes.
    private static func headingName(of trimmed: String) -> String? {
        let hashes = trimmed.prefix(while: { $0 == "#" }).count
        guard (1...6).contains(hashes), trimmed.dropFirst(hashes).first == " " else { return nil }
        let name = trimmed.dropFirst(hashes).trimmingCharacters(in: .whitespaces)
            .replacingOccurrences(of: #"\s+#+\s*$"#, with: "", options: .regularExpression)
        return name.isEmpty ? nil : name
    }

    private static let htmlRegion = pattern(
        #"<(main|section|article|nav|aside|header|footer|div)\b[^>]*\bid\s*=\s*["']([^"']+)["']"#,
        options: .caseInsensitive)
    private static let htmlHeading = pattern(#"<h[1-6]\b[^>]*>\s*([^<]+)"#, options: .caseInsensitive)

    private static func htmlOutline(text: String, signature: String) -> Outline? {
        var items: [Item] = []
        for (index, line) in text.editorLines.enumerated() {
            let trimmed = line.trimmingCharacters(in: .whitespaces)
            guard trimmed.hasPrefix("<") else { continue }
            let range = NSRange(trimmed.startIndex..., in: trimmed)
            if let match = htmlRegion.firstMatch(in: trimmed, range: range),
               let idRange = Range(match.range(at: 2), in: trimmed),
               let tagRange = Range(match.range(at: 1), in: trimmed) {
                items.append(Item(name: String(trimmed[idRange]), line: index + 1,
                                  summary: String(trimmed[tagRange]).lowercased(), anchor: nil))
            } else if let match = htmlHeading.firstMatch(in: trimmed, range: range),
                      let nameRange = Range(match.range(at: 1), in: trimmed) {
                let name = trimmed[nameRange].trimmingCharacters(in: .whitespaces)
                if !name.isEmpty {
                    items.append(Item(name: name, line: index + 1, summary: "heading", anchor: nil))
                }
            }
            if items.count == 300 { break }
        }
        guard items.count >= 2 else { return nil }
        return Outline(signature: signature,
                       collections: [Collection(name: "Regions", summary: nil,
                                                groups: [Group(name: "", items: items)])],
                       source: "structure")
    }

    static func outlineFailureMessage(path: String, error: Error) -> String {
        "Could not outline \((path as NSString).lastPathComponent): \(error.localizedDescription) "
            + "The file remains available. Use its AI outline button to retry."
    }
}
