import Foundation
#if canImport(MarkViewCore)
import MarkViewCore
#endif

/// Source facts and project context used by the X-Ray naming and deployment passes.
enum XRayDigest {
    enum Part: Hashable { case code, tests, docs }

    struct Unit {
        let path: String
        let nodeId: String
        let loc: Int
        var declarations: [String] = []
        var cyrillic = 0
        var latin = 0
        var part = Part.code
    }

    struct Plan {
        let units: [Unit]
        let overview: String
        let groups: [IndexedSourceGroup]
        let signature: String
        let integrations: [OrganismSystemSites.Port]

        var unitByPath: [String: Unit] { Dictionary(units.map { ($0.path, $0) }, uniquingKeysWith: { a, _ in a }) }
    }

    static func plan(root: URL, modules: ArchView, indexed: SourceIndexSnapshot? = nil) -> Plan {
        let source = indexed ?? (try? SourceCodeIndex.stored(root: root, scope: "xray"))
        let canonical = ProjectPaths.canonical(root)
        let units = modules.nodes.compactMap { node -> Unit? in
            guard node.kind == "file", let path = node.path else { return nil }
            var unit = Unit(path: path, nodeId: node.id, loc: node.loc)
            if node.language == "markdown" {
                unit.part = .docs
                if case .success(let text) = AuditSource.text(of: path, canonicalRoot: canonical) {
                    for scalar in text.unicodeScalars.prefix(4096) {
                        if (0x0400...0x04FF).contains(scalar.value) { unit.cyrillic += 1 }
                        else if (65...90).contains(scalar.value) || (97...122).contains(scalar.value) { unit.latin += 1 }
                    }
                }
            } else {
                unit.declarations = (source?.declarations(in: path) ?? []).prefix(8).map {
                    "\($0.qualifiedName) at \($0.startLine)"
                }
            }
            return unit
        }
        let count = units.filter { $0.part == .code }.count
        let ports = source.flatMap { try? SourceCodeIndex.integrationPorts(root: root, snapshot: $0.id, limit: 60) } ?? []
        return Plan(units: units, overview: "Source inventory: \(count) code files.",
                    groups: source?.groups ?? [], signature: "source-index:" + (source?.id ?? ""), integrations: ports)
    }

    /// "Russian" when Cyrillic makes up a real share of the letters, else "English".
    static func language(cyrillic: Int, latin: Int) -> String {
        cyrillic > 0 && Double(cyrillic) > Double(latin) * 0.3 ? "Russian" : "English"
    }

    // MARK: - File facts

    private static func read(_ url: URL, limit: Int = 64 * 1024) -> String? {
        guard let handle = try? FileHandle(forReadingFrom: url) else { return nil }
        defer { try? handle.close() }
        let data = (try? handle.read(upToCount: limit)) ?? Data()
        return String(decoding: data, as: UTF8.self)
    }

    static func configExcerpts(root: URL, paths: [String], perFile: Int = 4000, total: Int = 40000) -> String {
        var out = "", used = 0
        for path in paths {
            guard used < total, let text = read(root.appendingPathComponent(path), limit: perFile) else { continue }
            let body = text.count >= perFile ? text + "\n[…clipped]" : text
            out += "\n=== \(path) ===\n\(body)\n"
            used += body.count
        }
        return out
    }
}

// MARK: - Answers in progress

extension XRayDigest {
    /// Complete objects of the array `key` in a JSON answer that is still being written,
    /// e.g. the components already finished while the assistant writes the folders.
    /// Unfinished trailing objects are left out.
    static func completedObjects(in partial: String, key: String) -> [[String: Any]] {
        let chars = Array(partial.utf8)
        guard let start = arrayStart(of: key, in: chars) else { return [] }
        var objects: [[String: Any]] = []
        var i = start
        while i < chars.count {
            let c = chars[i]
            if c == UInt8(ascii: "]") { break }
            if c == UInt8(ascii: "{") {
                guard let end = objectEnd(chars, from: i) else { break }
                if let object = (try? JSONSerialization.jsonObject(with: Data(chars[i...end]))) as? [String: Any] {
                    objects.append(object)
                }
                i = end + 1
                continue
            }
            i += 1
        }
        return objects
    }

    /// The object value of `key`, once it is complete.
    static func completedObject(in partial: String, key: String) -> [String: Any]? {
        let chars = Array(partial.utf8)
        guard let colon = keyValueStart(of: key, in: chars) else { return nil }
        var i = colon
        while i < chars.count, chars[i] != UInt8(ascii: "{") { i += 1 }
        guard i < chars.count, let end = objectEnd(chars, from: i) else { return nil }
        return (try? JSONSerialization.jsonObject(with: Data(chars[i...end]))) as? [String: Any]
    }

    /// The string value of `key`, once its closing quote has been written.
    static func completedString(in partial: String, key: String) -> String? {
        let chars = Array(partial.utf8)
        guard var i = keyValueStart(of: key, in: chars) else { return nil }
        while i < chars.count, chars[i] != UInt8(ascii: "\"") { i += 1 }
        let open = i
        var escaped = false
        i += 1
        while i < chars.count {
            if escaped { escaped = false } else if chars[i] == UInt8(ascii: "\\") { escaped = true } else if chars[i] == UInt8(ascii: "\"") {
                return (try? JSONSerialization.jsonObject(with: Data(chars[open...i]), options: .fragmentsAllowed)) as? String
            }
            i += 1
        }
        return nil
    }

    /// Index just past `"key"` and its colon.
    private static func keyValueStart(of key: String, in chars: [UInt8]) -> Int? {
        let needle = Array("\"\(key)\"".utf8)
        guard chars.count >= needle.count else { return nil }
        var i = 0
        while i <= chars.count - needle.count {
            if chars[i] == needle[0] && Array(chars[i..<i + needle.count]) == needle {
                var j = i + needle.count
                while j < chars.count, chars[j] == UInt8(ascii: " ") || chars[j] == 10 || chars[j] == 13 || chars[j] == 9 { j += 1 }
                if j < chars.count, chars[j] == UInt8(ascii: ":") { return j + 1 }
            }
            i += 1
        }
        return nil
    }

    private static func arrayStart(of key: String, in chars: [UInt8]) -> Int? {
        guard var i = keyValueStart(of: key, in: chars) else { return nil }
        while i < chars.count, chars[i] != UInt8(ascii: "[") { i += 1 }
        return i < chars.count ? i + 1 : nil
    }

    /// Index of the `}` closing the object that opens at `from`, or nil if not written yet.
    private static func objectEnd(_ chars: [UInt8], from: Int) -> Int? {
        var depth = 0, inString = false, escaped = false
        var i = from
        while i < chars.count {
            let c = chars[i]
            if inString {
                if escaped { escaped = false } else if c == UInt8(ascii: "\\") { escaped = true } else if c == UInt8(ascii: "\"") { inString = false }
            } else if c == UInt8(ascii: "\"") {
                inString = true
            } else if c == UInt8(ascii: "{") {
                depth += 1
            } else if c == UInt8(ascii: "}") {
                depth -= 1
                if depth == 0 { return i }
            }
            i += 1
        }
        return nil
    }
}
