import Foundation

/// One mention of a database object: the schema that declares it, or code that works with it.
public struct SourceTableUse: Codable, Equatable, Sendable {
    public let line: Int
    /// Lowercased, without quotes: `chat.message`, or `users` for an unqualified name.
    public let table: String
}

/// Reads SQL: what a schema file declares and which tables SQL text works with. The same reader serves `.sql` files and
/// the queries written inside code, so both meet on the table's name.
enum SourceSQL {
    static func isSQL(_ path: String) -> Bool { (path as NSString).pathExtension.lowercased() == "sql" }

    private static let name = #"("?[A-Za-z_]\w*"?(?:\."?[A-Za-z_]\w*"?)?)"#
    private static let declaration = OrganismRegex.compile(
        #"(?i)\bCREATE\s+(?:OR\s+REPLACE\s+)?(?:UNLOGGED\s+)?(TABLE|VIEW|MATERIALIZED\s+VIEW|FUNCTION|PROCEDURE|TYPE)\s+(?:IF\s+NOT\s+EXISTS\s+)?"#
            + name)
    private static let statementUse = OrganismRegex.compile(
        #"(?i)\b(?:FROM|JOIN|INTO|UPDATE|REFERENCES|ON|TRUNCATE(?:\s+TABLE)?|(?:ALTER|DROP)\s+(?:TABLE|VIEW|TYPE)(?:\s+IF\s+EXISTS)?(?:\s+ONLY)?)\s+"#
            + name)
    /// Queries in code: SQL keywords in capitals, so an `import … from` is never one.
    private static let queryUse = OrganismRegex.compile(#"\b(?:FROM|JOIN|INSERT\s+INTO|UPDATE|DELETE\s+FROM)\s+"# + name)
    /// Query builders take the table as their argument: `selectFrom('chat.message as m')`, `.from("users")`.
    private static let builderUse = OrganismRegex.compile(
        #"\b(?:selectFrom|insertInto|updateTable|deleteFrom|mergeInto|innerJoin|leftJoin|rightJoin|fullJoin|from|table)\(\s*['"`]"#
            + #"([A-Za-z_]\w*(?:\.[A-Za-z_]\w*)?)(?:\s+as\s+\w+)?['"`]"#)

    /// The declarations of a `.sql` file and the objects its statements name.
    static func read(path: String, text: String) -> (symbols: [StaticSymbol], uses: [SourceTableUse]) {
        let lines = stripped(text)
        var symbols: [StaticSymbol] = []
        var uses: [SourceTableUse] = []
        for (offset, line) in lines.enumerated() {
            for match in matches(declaration, in: line) {
                let routine = ["FUNCTION", "PROCEDURE"].contains(match[0].uppercased())
                let end = lines[offset...].firstIndex { $0.contains(routine ? "$$;" : ";") } ?? offset
                // Every object is a block of its own: a table has no methods to stand for it.
                symbols.append(StaticSymbol(declaration: .init(name: normalized(match[1]), container: nil, kind: .function),
                                            path: path, lines: .init(start: offset + 1, end: end + 1)))
            }
            for match in matches(statementUse, in: line) {
                uses.append(.init(line: offset + 1, table: normalized(match[0])))
            }
        }
        return (symbols, uses)
    }

    /// The tables the queries of a source file name. `lines` have comments removed and strings kept.
    static func queries(lines: [String]) -> [SourceTableUse] {
        var uses: [SourceTableUse] = []
        for (offset, line) in lines.enumerated() {
            for pattern in [queryUse, builderUse] {
                for match in matches(pattern, in: line) { uses.append(.init(line: offset + 1, table: normalized(match[0]))) }
            }
        }
        return uses
    }

    static func normalized(_ name: String) -> String {
        let plain = name.replacingOccurrences(of: "\"", with: "").lowercased()
        return plain.hasPrefix("public.") ? String(plain.dropFirst("public.".count)) : plain
    }

    private static func matches(_ pattern: NSRegularExpression?, in line: String) -> [[String]] {
        guard let pattern, !line.isEmpty else { return [] }
        return pattern.matches(in: line, range: NSRange(line.startIndex..., in: line)).map { match in
            (1..<match.numberOfRanges).compactMap { Range(match.range(at: $0), in: line).map { String(line[$0]) } }
        }
    }

    /// Comments and string literals removed, line numbers kept. Function bodies between `$$` stay: they are SQL.
    private static func stripped(_ text: String) -> [String] {
        var out = String.UnicodeScalarView()
        var quoted = false, block = false, comment = false
        var previous: Unicode.Scalar = " "
        for scalar in text.unicodeScalars {
            defer { previous = scalar }
            if scalar == "\n" { comment = false; out.append(scalar); continue }
            if comment { continue }
            if block { if previous == "*" && scalar == "/" { block = false }; continue }
            if quoted { if scalar == "'" { quoted = false }; continue }
            if scalar == "'" { quoted = true; continue }
            if previous == "-" && scalar == "-" { out.removeLast(); comment = true; continue }
            if previous == "/" && scalar == "*" { out.removeLast(); block = true; continue }
            out.append(scalar)
        }
        return String(out).components(separatedBy: "\n")
    }
}
