import Foundation

/// Line-preserving TOML reader and updater for Codex's `~/.codex/config.toml` `[mcp_servers.<name>]` sections.
/// Preserves comments, formatting, subtables (such as `[mcp_servers.<name>.env]`), and every unrelated section.
enum CodexTOMLMCPHelper {
    struct ParsedServer: Equatable, Sendable {
        let rawName: String
        let isEnabled: Bool
    }

    /// Parse all `[mcp_servers.<name>]` tables in `text` (ignoring subtables like `[mcp_servers.<name>.env]`).
    static func parseServers(in text: String) -> [ParsedServer] {
        let lines = splitLines(text)
        var order: [String] = []
        var enabledByName: [String: Bool] = [:]
        var activeServer: String?

        for line in lines {
            if let header = parseTableHeader(line) {
                activeServer = serverName(of: header)
                if let name = activeServer, enabledByName[name] == nil {
                    order.append(name)
                    enabledByName[name] = true
                }
            } else if let server = activeServer, let value = parseEnabledAssignment(line) {
                enabledByName[server] = value
            }
        }
        return order.map { ParsedServer(rawName: $0, isEnabled: enabledByName[$0] ?? true) }
    }

    /// Return `text` updated so every `[mcp_servers.<key>]` table whose key is in `targetKeys` has `enabled = <enabled>`.
    /// Does not add new tables if none match (Codex rejects an `[mcp_servers.<name>]` table without transport).
    static func updatingEnabled(_ enabled: Bool, forKeys targetKeys: Set<String>, in text: String) -> (updated: String, changed: Bool) {
        let hadTrailingNewline = text.hasSuffix("\n")
        var lines = splitLines(text)
        let sections = serverSections(in: lines, forKeys: targetKeys)

        guard !sections.isEmpty else { return (text, false) }
        var changed = false

        // Apply from bottom to top so inserted lines do not shift earlier indices.
        for section in sections.reversed() {
            if apply(enabled, to: section, in: &lines) { changed = true }
        }

        guard changed else { return (text, false) }
        var result = lines.joined(separator: "\n")
        if hadTrailingNewline || !result.hasSuffix("\n") {
            result += "\n"
        }
        return (result, true)
    }

    /// The server of an `[mcp_servers.<name>]` header; nil for every other table, subtables included.
    private static func serverName(of header: [String]) -> String? {
        header.count == 2 && header[0] == "mcp_servers" ? header[1] : nil
    }

    /// One server table: its header, the line after its last one and its `enabled` assignment.
    private struct ServerSection {
        let headerIndex: Int
        var endIndex: Int
        var enabledLineIndex: Int? = nil
    }

    private static func serverSections(in lines: [String], forKeys targetKeys: Set<String>) -> [ServerSection] {
        var sections: [ServerSection] = []
        var open: ServerSection?
        for (index, line) in lines.enumerated() {
            if let header = parseTableHeader(line) {
                if var finished = open {
                    finished.endIndex = index
                    sections.append(finished)
                }
                let wanted = serverName(of: header).map(targetKeys.contains) ?? false
                open = wanted ? ServerSection(headerIndex: index, endIndex: lines.count) : nil
            } else if open != nil, parseEnabledAssignment(line) != nil {
                open?.enabledLineIndex = index
            }
        }
        if let open { sections.append(open) }
        return sections
    }

    /// Sets `enabled` in one table; true when a line changed.
    private static func apply(_ enabled: Bool, to section: ServerSection, in lines: inout [String]) -> Bool {
        if let index = section.enabledLineIndex {
            let replacement = replacingEnabledValue(in: lines[index], with: enabled)
            guard replacement != lines[index] else { return false }
            lines[index] = replacement
            return true
        }
        // A table without the key is enabled already.
        guard !enabled else { return false }
        // Insert `enabled = false` after the last non-blank line inside this section.
        var insertAt = section.headerIndex + 1
        for cursor in (section.headerIndex + 1)..<section.endIndex
        where !lines[cursor].trimmingCharacters(in: .whitespaces).isEmpty {
            insertAt = cursor + 1
        }
        lines.insert("enabled = false", at: insertAt)
        return true
    }

    private static func splitLines(_ text: String) -> [String] {
        var normalized = text.replacingOccurrences(of: "\r\n", with: "\n")
        if normalized.hasSuffix("\n") {
            normalized.removeLast()
        }
        return normalized.isEmpty ? [] : normalized.components(separatedBy: "\n")
    }

    /// Parse a TOML `[a.b."c"]` table header (not `[[array]]`). Returns dotted key segments or nil.
    static func parseTableHeader(_ line: String) -> [String]? {
        let stripped = stripComment(line).trimmingCharacters(in: .whitespaces)
        guard stripped.hasPrefix("["), !stripped.hasPrefix("[["), stripped.hasSuffix("]") else { return nil }
        let inner = String(stripped.dropFirst().dropLast()).trimmingCharacters(in: .whitespaces)
        guard !inner.isEmpty else { return nil }
        return splitTOMLKeyPath(inner)
    }

    private static func parseEnabledAssignment(_ line: String) -> Bool? {
        let code = stripComment(line).trimmingCharacters(in: .whitespaces)
        guard let eq = code.firstIndex(of: "=") else { return nil }
        let key = code[..<eq].trimmingCharacters(in: .whitespaces)
        guard key == "enabled" else { return nil }
        let value = code[code.index(after: eq)...].trimmingCharacters(in: .whitespaces)
        if value == "true" { return true }
        if value == "false" { return false }
        return nil
    }

    private static func replacingEnabledValue(in line: String, with enabled: Bool) -> String {
        let leadingWhitespace = String(line.prefix(while: { $0 == " " || $0 == "\t" }))
        let comment: String
        if let hashIndex = commentStartIndex(in: line) {
            comment = " " + String(line[hashIndex...]).trimmingCharacters(in: .whitespaces)
        } else {
            comment = ""
        }
        return "\(leadingWhitespace)enabled = \(enabled ? "true" : "false")\(comment)"
    }

    private static func stripComment(_ line: String) -> String {
        if let idx = commentStartIndex(in: line) {
            return String(line[..<idx])
        }
        return line
    }

    private static func commentStartIndex(in line: String) -> String.Index? {
        var quote: Character?
        var escaped = false
        for index in line.indices {
            let c = line[index]
            if escaped {
                escaped = false
            } else if let open = quote {
                // Only a basic (double-quoted) string has escapes.
                if c == "\\" && open == "\"" { escaped = true }
                else if c == open { quote = nil }
            } else if c == "\"" || c == "'" {
                quote = c
            } else if c == "#" {
                return index
            }
        }
        return nil
    }

    private static func splitTOMLKeyPath(_ path: String) -> [String]? {
        var scanner = KeyPathScanner(path: path)
        var segments: [String] = []
        scanner.skipBlanks()
        while !scanner.atEnd {
            guard let segment = scanner.segment() else { return nil }
            segments.append(segment)
            scanner.skipBlanks()
            if !scanner.atEnd {
                guard scanner.consume(".") else { return nil }
                scanner.skipBlanks()
            }
        }
        return segments.isEmpty ? nil : segments
    }

    /// Reads the segments of a dotted TOML key: bare, "basic" or 'literal'.
    private struct KeyPathScanner {
        let path: String
        private var index: String.Index

        init(path: String) {
            self.path = path
            index = path.startIndex
        }

        var atEnd: Bool { index >= path.endIndex }

        private mutating func next() -> Character {
            defer { index = path.index(after: index) }
            return path[index]
        }

        mutating func consume(_ character: Character) -> Bool {
            guard !atEnd, path[index] == character else { return false }
            index = path.index(after: index)
            return true
        }

        mutating func skipBlanks() {
            while consume(" ") || consume("\t") {}
        }

        /// nil for an unterminated quoted key or an empty bare one.
        mutating func segment() -> String? {
            if consume("\"") { return quoted(by: "\"", escapes: true) }
            if consume("'") { return quoted(by: "'", escapes: false) }
            return bare()
        }

        private mutating func quoted(by quote: Character, escapes: Bool) -> String? {
            var token = ""
            var escaped = false
            while !atEnd {
                let c = next()
                if escaped {
                    token.append(c)
                    escaped = false
                } else if escapes && c == "\\" {
                    escaped = true
                } else if c == quote {
                    return token
                } else {
                    token.append(c)
                }
            }
            return nil
        }

        private mutating func bare() -> String? {
            var token = ""
            while !atEnd && path[index] != "." && path[index] != " " && path[index] != "\t" {
                token.append(next())
            }
            return token.isEmpty ? nil : token
        }
    }
}
