import Foundation

// MARK: - SQL policy

enum SQLPolicy {
    enum Risk: Equatable {
        case readOnly
        case needsConfirmation(String)
        case blocked(String)
    }

    /// The statements of `sql` with comments removed. nil when the text holds a psql meta-command (a backslash outside
    /// a string), which could run a shell command.
    static func statements(_ sql: String) -> [String]? {
        var splitter = SQLStatementSplitter(sql)
        return splitter.statements()
    }

    private static let readWords: Set<String> = ["select", "with", "show", "explain", "values", "table"]
    private static let heavyFunctions = ["pg_read_file", "pg_read_binary_file", "pg_ls_dir", "lo_import", "lo_export", "pg_terminate_backend", "pg_cancel_backend",
                                         "pg_reload_conf", "pg_rotate_logfile", "dblink", "set_config"]

    static func classify(_ sql: String) -> Risk {
        guard let parts = statements(sql) else {
            return .blocked("The query holds a psql meta-command (a backslash outside a string) or an unfinished quote. MarkView runs SQL only.")
        }
        if parts.isEmpty { return .blocked("There is no SQL to run.") }
        if parts.count > 1 { return .blocked("Run one statement at a time.") }
        let statement = parts[0]
        let lower = statement.lowercased()
        if lower.range(of: #"\bcopy\b[\s\S]*\b(program)\b"#, options: .regularExpression) != nil {
            return .blocked("COPY … PROGRAM runs a shell command on the database server.")
        }
        let word = lower.drop(while: { $0 == "(" || $0.isWhitespace }).prefix(while: { $0.isLetter })
        guard readWords.contains(String(word)) else {
            return .needsConfirmation("\(word.uppercased().isEmpty ? "This statement" : word.uppercased()) can change the data or the structure of the database")
        }
        if let reason = effectOfReading(lower, firstWord: String(word)) { return .needsConfirmation(reason) }
        return .readOnly
    }

    /// What a statement that starts like a read does beyond reading; nil when it only reads.
    private static func effectOfReading(_ lower: String, firstWord word: String) -> String? {
        func has(_ pattern: String) -> Bool { lower.range(of: pattern, options: .regularExpression) != nil }
        if word == "explain", has(#"\banalyze\b|\banalyse\b"#) { return "EXPLAIN ANALYZE runs the statement" }
        if let name = heavyFunctions.first(where: { has(#"\b"# + $0 + #"\b"#) }) { return "\(name)() reaches beyond reading data" }
        if has(#"\bfor\s+(update|share|no\s+key\s+update|key\s+share)\b"#) { return "FOR UPDATE locks rows" }
        if has(#"\binto\b\s+(?!strict)"#), word == "select" { return "SELECT … INTO creates a table" }
        return nil
    }

    static func quoteIdent(_ name: String) -> String { "\"" + name.replacingOccurrences(of: "\"", with: "\"\"") + "\"" }
    static func literal(_ text: String) -> String { "'" + text.replacingOccurrences(of: "'", with: "''") + "'" }
}

/// Cuts SQL text into its statements, reading comments and the three kinds of quotes.
private struct SQLStatementSplitter {
    private let chars: [Character]
    private var i = 0
    private var current = ""
    private var out: [String] = []

    init(_ sql: String) { chars = Array(sql) }

    /// nil for an unfinished quote or a backslash outside a string.
    mutating func statements() -> [String]? {
        while i < chars.count {
            guard takeNext() else { return nil }
        }
        flush()
        return out
    }

    private mutating func takeNext() -> Bool {
        let c = chars[i]
        let next: Character? = i + 1 < chars.count ? chars[i + 1] : nil
        if c == "-", next == "-" {
            skipLineComment()
        } else if c == "/", next == "*" {
            skipBlockComment()
        } else if c == "'" || c == "\"" {
            return takeQuoted(by: c)
        } else if c == "$" {
            return takeDollar()
        } else if c == "\\" {
            return false
        } else if c == ";" {
            flush(); i += 1
        } else {
            current.append(c); i += 1
        }
        return true
    }

    private mutating func flush() {
        let statement = current.trimmingCharacters(in: .whitespacesAndNewlines)
        if !statement.isEmpty { out.append(statement) }
        current = ""
    }

    private mutating func skipLineComment() {
        while i < chars.count, chars[i] != "\n" { i += 1 }
        current.append(" ")
    }

    /// Block comments nest in PostgreSQL.
    private mutating func skipBlockComment() {
        var depth = 1; i += 2
        while i < chars.count, depth > 0 {
            if pair("/", "*") { depth += 1; i += 2 }
            else if pair("*", "/") { depth -= 1; i += 2 }
            else { i += 1 }
        }
        current.append(" ")
    }

    private func pair(_ first: Character, _ second: Character) -> Bool {
        chars[i] == first && i + 1 < chars.count && chars[i + 1] == second
    }

    /// A string or a quoted identifier; a doubled quote inside stands for one.
    private mutating func takeQuoted(by quote: Character) -> Bool {
        current.append(quote); i += 1
        while i < chars.count {
            current.append(chars[i])
            if chars[i] == quote {
                if i + 1 < chars.count, chars[i + 1] == quote { current.append(quote); i += 2; continue }
                i += 1
                return true
            }
            i += 1
        }
        return false
    }

    /// `$tag$ ... $tag$`, or a "$" that opens nothing (a parameter such as `$1`).
    private mutating func takeDollar() -> Bool {
        guard let tag = dollarTag() else {
            current.append("$"); i += 1
            return true
        }
        current.append(tag); i += tag.count
        while i < chars.count {
            if chars[i] == "$", i + tag.count <= chars.count, String(chars[i..<(i + tag.count)]) == tag {
                current.append(tag); i += tag.count
                return true
            }
            current.append(chars[i]); i += 1
        }
        return false
    }

    private func dollarTag() -> String? {
        var j = i + 1
        while j < chars.count, chars[j].isLetter || chars[j].isNumber || chars[j] == "_" { j += 1 }
        guard j < chars.count, chars[j] == "$", !(chars[i + 1..<j].first?.isNumber ?? false) else { return nil }
        return String(chars[i...j])
    }
}

// MARK: - CSV

enum CSV {
    /// RFC 4180: quoted fields, doubled quotes, newlines inside quotes.
    static func parse(_ text: String) -> [[String]] {
        var reader = CSVReader(text)
        return reader.read()
    }
}

private struct CSVReader {
    private let chars: [Unicode.Scalar]
    private var i = 0
    private var rows: [[String]] = []
    private var row: [String] = []
    private var field = ""
    private var quoted = false
    /// Something of a row has been read that still has to be kept.
    private var pending = false

    init(_ text: String) { chars = Array(text.unicodeScalars) }

    mutating func read() -> [[String]] {
        while i < chars.count {
            if quoted { readQuoted(chars[i]) } else { readPlain(chars[i]) }
            i += 1
        }
        if pending || !field.isEmpty || !row.isEmpty { endRow() }
        return rows
    }

    private mutating func readQuoted(_ c: Unicode.Scalar) {
        guard c == "\"" else { field.unicodeScalars.append(c); return }
        if i + 1 < chars.count, chars[i + 1] == "\"" { field.unicodeScalars.append(c); i += 1 } else { quoted = false }
    }

    private mutating func readPlain(_ c: Unicode.Scalar) {
        switch c {
        case "\"": quoted = true; pending = true
        case ",": endField(); pending = true
        case "\n", "\r":
            if c == "\r", i + 1 < chars.count, chars[i + 1] == "\n" { i += 1 }
            endRow()
        default: field.unicodeScalars.append(c); pending = true
        }
    }

    private mutating func endField() { row.append(field); field = ""; pending = false }

    private mutating func endRow() { endField(); rows.append(row); row = [] }
}
