import Foundation

/// The structure of a JSON or YAML file for the Contents panel: its keys, nested, each with the line it
/// sits on so a click can jump there. Foundation only, checked by the core package tests.
public enum StructureOutline {
    /// A step of a key path: an object key or an array index (the tree viewer addresses nodes this way).
    public enum Step: Equatable, Sendable {
        case key(String)
        case index(Int)
    }

    /// One key or list entry of the outline.
    public struct Item: Equatable, Identifiable, Sendable {
        public let id: Int
        public let title: String
        /// 1-based line in the file.
        public let line: Int
        public let depth: Int
        /// Where the key sits from the root: `["services", "web", "ports", 0]`.
        var path: [Step] = []

        /// The path as JSON, as the page's tree viewer stores it in `data-path`.
        public var pathJSON: String {
            let parts: [Any] = path.map { step in
                switch step {
                case .key(let name): return name
                case .index(let number): return number
                }
            }
            guard let data = try? JSONSerialization.data(withJSONObject: parts), let text = String(data: data, encoding: .utf8) else { return "[]" }
            return text
        }
    }

    static let maximumItems = 3000
    static let jsonExtensions: Set<String> = ["json", "jsonc", "json5", "geojson"]
    static let yamlExtensions: Set<String> = ["yml", "yaml"]

    /// Whether the file's extension is one an outline can be read from.
    public static func supports(_ url: URL) -> Bool {
        let ext = url.pathExtension.lowercased()
        return jsonExtensions.contains(ext) || yamlExtensions.contains(ext)
    }

    /// The outline of `text`, read as YAML or JSON according to the file's extension.
    public static func items(for url: URL, text: String) -> [Item] {
        yamlExtensions.contains(url.pathExtension.lowercased()) ? yaml(text) : json(text)
    }

    // MARK: JSON

    /// Object keys down to `maxDepth` levels, and "[n]" for the objects and arrays inside an array.
    public static func json(_ text: String, maxDepth: Int = 5) -> [Item] {
        var scanner = JSONOutlineScanner(bytes: Array(text.utf8), maxDepth: maxDepth)
        return scanner.scan()
    }

    // MARK: YAML

    /// Mapping keys by indentation; block scalars (`|`, `>`) are skipped, so their text is not read as keys.
    public static func yaml(_ text: String) -> [Item] {
        var outline = YAMLOutline()
        for (offset, rawLine) in text.split(separator: "\n", omittingEmptySubsequences: false).enumerated() {
            if outline.items.count >= maximumItems { break }
            outline.read(String(rawLine), number: offset + 1)
        }
        return outline.items
    }

    /// The key at the start of a YAML line (`name:`, `"quoted key":`), or nil when the line is not a key.
    static func keyOf(_ line: Substring) -> String? {
        if let quote = line.first, quote == "\"" || quote == "'" {
            let body = line.dropFirst()
            guard let close = body.firstIndex(of: quote) else { return nil }
            let after = body[body.index(after: close)...].drop(while: { $0 == " " })
            guard after.hasPrefix(":") else { return nil }
            return String(body[..<close])
        }
        guard let colon = line.firstIndex(of: ":") else { return nil }
        let key = line[..<colon]
        guard !key.isEmpty, !key.hasPrefix("#"), !key.hasPrefix("{"), !key.hasPrefix("["),
              line.index(after: colon) == line.endIndex || line[line.index(after: colon)] == " " else { return nil }
        return String(key).trimmingCharacters(in: .whitespaces)
    }
}
