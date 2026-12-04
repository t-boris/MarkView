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
        guard let data = try? JSONEncoder().encode(outline) else { return }
        let file = cacheFile(root: root, path: path)
        try? FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
        try? AtomicFile.write(data, to: file)
    }

    // MARK: - Code: declarations

    /// (kind, name) captures per language; nested declarations included.
    private static let codePatterns: [String: NSRegularExpression] = {
        func re(_ pattern: String) -> NSRegularExpression {
            try! NSRegularExpression(pattern: pattern, options: [.anchorsMatchLines])
        }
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
            if let marker = trimmed.first, marker == "`" || marker == "~",
               trimmed.prefix(3).allSatisfy({ $0 == marker }), trimmed.count >= 3 {
                if fence == nil { fence = marker } else if fence == marker { fence = nil }
                continue
            }
            guard fence == nil else { continue }
            let hashes = trimmed.prefix(while: { $0 == "#" }).count
            guard (1...6).contains(hashes), trimmed.dropFirst(hashes).first == " " else { continue }
            let name = trimmed.dropFirst(hashes).trimmingCharacters(in: .whitespaces)
                .replacingOccurrences(of: #"\s+#+\s*$"#, with: "", options: .regularExpression)
            guard !name.isEmpty else { continue }
            items.append(Item(name: name, line: index + 1, summary: nil, anchor: anchor(String(line))))
            if items.count == 300 { break }
        }
        guard items.count >= 2 else { return nil }
        return Outline(signature: signature,
                       collections: [Collection(name: "Sections", summary: nil,
                                                groups: [Group(name: "", items: items)])],
                       source: "structure")
    }

    private static let htmlRegion = try! NSRegularExpression(
        pattern: #"<(main|section|article|nav|aside|header|footer|div)\b[^>]*\bid\s*=\s*["']([^"']+)["']"#,
        options: .caseInsensitive)
    private static let htmlHeading = try! NSRegularExpression(
        pattern: #"<h[1-6]\b[^>]*>\s*([^<]+)"#, options: .caseInsensitive)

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

    // MARK: - Documents: the assistant

    static var documentSchema: [String: Any] { [
        "type": "object",
        "properties": [
            "collections": [
                "type": "array",
                "items": [
                    "type": "object",
                    "properties": [
                        "name": ["type": "string"],
                        "summary": ["type": "string"],
                        "groups": [
                            "type": "array",
                            "items": [
                                "type": "object",
                                "properties": [
                                    "name": ["type": "string"],
                                    "items": [
                                        "type": "array",
                                        "items": [
                                            "type": "object",
                                            "properties": [
                                                "name": ["type": "string"],
                                                "line": ["type": "integer"],
                                                "summary": ["type": "string"],
                                            ],
                                            "required": ["name", "line"],
                                        ],
                                    ],
                                ],
                                "required": ["name", "items"],
                            ],
                        ],
                    ],
                    "required": ["name", "groups"],
                ],
            ],
        ],
        "required": ["collections"],
    ] }

    /// Labels drawn on the diagram follow the file's language (English for code); only the
    /// summaries follow the AI language setting.
    static func languageLine(summaries: String) -> String {
        "Every name — collections, parts, types and items — is a label on the diagram: write it in the "
            + "language the file itself is written in (English for code and for English documents), item names "
            + "as they appear in the file. Write only the summaries in \(summaries)."
    }

    static func codeSystemPrompt(languageLine: String) -> String {
        """
        You split a long source file logically for a diagram that drills down from the file to \
        every function in it. Identify areas of responsibility a reader would name ("Terminal \
        sessions", "Prompt buttons", "Persistence"), not just "types" and "functions". Make a \
        separate PART only when it contains at least four elements; otherwise combine it with a \
        related part. Within each part, group elements by their role (e.g. "Model", "Public API", \
        "Event handlers", "Rendering", "Helpers", "Networking") only when a group contains at \
        least four elements. Use one group with an empty name for an unsplit part. One part is fine \
        when the file has too few elements to split usefully. List EVERY type, function, method \
        and notable property — never sample: its name as written in the code, the 1-based line \
        where it starts (lines are numbered), and what it does in at most 12 words. Put each \
        element in exactly one part, in file order. Return each PART as one collection (name = \
        the part, summary = what it is responsible for) whose groups are the element roles.
        \(languageLine)
        """
    }

    static func htmlSystemPrompt(languageLine: String) -> String {
        """
        Map the meaningful UI regions of this HTML file for a navigable diagram. Group related
        regions by responsibility only when the groups help navigation. Include significant
        elements with IDs, semantic sections, headings and script behavior, but skip repetitive
        styling wrappers. Use each element's ID or heading as its name when available. Give its
        1-based source line and a summary of at most 12 words. Put each item in one collection
        and list items in file order. Return collections, groups and items in the given schema.
        \(languageLine)
        """
    }

    static func documentSystemPrompt(languageLine: String) -> String {
        """
        You map what a document is made of, for a diagram that drills down from the document to \
        every single thing it lists. Find the COLLECTIONS of like things the document holds — for \
        example issues, bugs, tasks, user stories, requirements, decisions, risks, open questions, \
        features, API endpoints, commands, settings, people, glossary terms, test cases, meetings, \
        chapters. For each collection give a short name ("Issues") and a one-line summary, and split \
        its items into TYPES: use the categories the document itself uses (labels, kind, severity, \
        priority, status, the heading they sit under); if it uses none, choose the most useful \
        classification (2-8 types). Use a single group with an empty name only when a collection is \
        too small to split. List EVERY item — never sample or stop early: its name as written in the \
        document (short, at most 10 words), the 1-based line number where it starts (lines are \
        numbered), and a summary of at most 15 words (leave summaries out when a collection has more \
        than 150 items). A document that is plain prose with no collection gets one collection \
        "Sections" whose items are its main sections, typed by the part of the document they belong to.
        \(languageLine)
        """
    }

    /// The document with line numbers (clipped to `maxLines`), for the prompt.
    static func numbered(_ text: String, name: String) -> String {
        let lines = text.editorLines.map(String.init)
        var out = "File: \(name) (\(lines.count) lines)\n\n"
        for (index, line) in lines.prefix(maxLines).enumerated() { out += "\(index + 1)| \(line)\n" }
        if lines.count > maxLines { out += "… (\(lines.count - maxLines) more lines not shown)\n" }
        return out
    }

    /// The assistant's answer as an outline; lines are clamped to the file and anchors read
    /// from it.
    static func assistantOutline(from object: [String: Any], text: String, signature: String, language: String) -> Outline {
        let lines = text.editorLines.map(String.init)
        func clean(_ value: Any?) -> String { ((value as? String) ?? "").trimmingCharacters(in: .whitespacesAndNewlines) }
        var collections: [Collection] = []
        for raw in object["collections"] as? [[String: Any]] ?? [] {
            var groups: [Group] = []
            for rawGroup in raw["groups"] as? [[String: Any]] ?? [] {
                let items = (rawGroup["items"] as? [[String: Any]] ?? []).compactMap { rawItem -> Item? in
                    let name = clean(rawItem["name"])
                    guard !name.isEmpty else { return nil }
                    let line = min(max((rawItem["line"] as? Int) ?? 1, 1), max(lines.count, 1))
                    let summary = clean(rawItem["summary"])
                    return Item(name: name, line: line, summary: summary.isEmpty ? nil : summary,
                                anchor: lines.indices.contains(line - 1) ? anchor(lines[line - 1]) : nil)
                }
                if !items.isEmpty { groups.append(Group(name: clean(rawGroup["name"]), items: items)) }
            }
            let name = clean(raw["name"])
            if !groups.isEmpty, !name.isEmpty {
                let summary = clean(raw["summary"])
                collections.append(Collection(name: name, summary: summary.isEmpty ? nil : summary, groups: groups))
            }
        }
        return Outline(signature: signature, collections: collections, source: "ai", language: language)
    }

    /// A markdown line as rendered text: list markers, heading hashes, emphasis and table
    /// pipes removed.
    static func anchor(_ line: String) -> String? {
        var text = line.trimmingCharacters(in: .whitespaces)
        text = text.replacingOccurrences(of: #"^(#{1,6}|[-*+]|\d+[.)])\s+(\[[ xX]\]\s+)?"#, with: "", options: .regularExpression)
        text = text.replacingOccurrences(of: #"\[([^\]]*)\]\([^)]*\)"#, with: "$1", options: .regularExpression)
        text = text.filter { !"*_`|>".contains($0) }.trimmingCharacters(in: .whitespaces)
        guard text.count >= 3 else { return nil }
        return String(text.prefix(60))
    }

    // MARK: - Diagram nodes

    /// Nodes below the file box `fileId`. Sparse parts and type groups are skipped in
    /// the diagram, including for cached outlines, while every item keeps its stable ID.
    /// `idBase` prefixes the ids (the Logical view's `l:e:<path>#` unless given, e.g. a Book
    /// section's own id for the items under it).
    static func nodes(for outline: Outline, path: String, fileId: String, idBase: String? = nil) -> [ArchNode] {
        var nodes: [ArchNode] = []
        let base = idBase ?? ("l:e:" + path + "#")
        for (ci, collection) in outline.collections.enumerated() {
            let collectionId = base + "\(ci)"
            let itemCount = collection.groups.reduce(0) { $0 + $1.items.count }
            let showCollection = outline.collections.count > 1 && itemCount >= 4
            if showCollection {
                nodes.append(ArchNode(id: collectionId, parent: fileId, kind: "collection", name: collection.name,
                                      path: path, files: itemCount, summary: collection.summary))
            }
            let collectionParent = showCollection ? collectionId : fileId
            for (gi, group) in collection.groups.enumerated() {
                let groupId = collectionId + ".\(gi)"
                let showGroup = collection.groups.count > 1 && !group.name.isEmpty && group.items.count >= 4
                if showGroup {
                    nodes.append(ArchNode(id: groupId, parent: collectionParent, kind: "group",
                                          name: group.name.isEmpty ? "Other" : group.name,
                                          path: path, files: group.items.count))
                }
                let itemParent = showGroup ? groupId : collectionParent
                for (ii, item) in group.items.enumerated() {
                    var node = ArchNode(id: groupId + ".\(ii)", parent: itemParent, kind: "entity", name: item.name,
                                        path: path, summary: item.summary)
                    node.line = item.line
                    node.anchor = item.anchor
                    nodes.append(node)
                }
            }
        }
        return nodes
    }

    static func addingOutlines(to snapshot: ArchitectureSnapshot, outlines: [String: Outline]) -> ArchitectureSnapshot {
        guard !outlines.isEmpty, let index = snapshot.views.firstIndex(where: { $0.id == "logical" })
            ?? snapshot.views.firstIndex(where: { $0.id == "modules" }) else { return snapshot }
        var next = snapshot
        var added: [ArchNode] = []
        // What the assistant read first, then declarations; within a budget so a large
        // project stays quick to draw.
        let files = snapshot.views[index].nodes.filter { $0.kind == "file" && $0.path.flatMap { outlines[$0] } != nil }
            .sorted { a, b in
                let aiA = outlines[a.path!]?.source == "ai", aiB = outlines[b.path!]?.source == "ai"
                return aiA != aiB ? aiA : a.path! < b.path!
            }
        for node in files {
            let path = node.path!
            let nodes = XRayContent.nodes(for: outlines[path]!, path: path, fileId: node.id)
            guard added.count + nodes.count <= XRayContent.maxDrawnNodes else { break }
            added += nodes
        }
        next.views[index].nodes += added
        return next
    }
}
