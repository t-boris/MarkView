import Foundation

/// Reads single source lines: imports, calls, type references and the operations of a protocol.
enum OrganismSnippetReader {
    private static let importLinePrefixes: [String] = [
        "import ", "import(", "@testable import ", "@_exported import ", "from ",
        "#include", "#import", "use ", "pub use ", "mod ", "pub mod ",
        "require(", "require ", "require_relative ", "export ",
    ]
    /// Words that make a prefix an import only when the line also holds them.
    private static let requiredImportWords = ["export ": " from ", "from ": " import "]

    static func isPureImportSnippet(_ raw: String) -> Bool {
        let s = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        if s.isEmpty { return false }
        if let prefix = importLinePrefixes.first(where: { s.hasPrefix($0) }) {
            guard let word = requiredImportWords[prefix] else { return true }
            return s.contains(word)
        }
        return isGoBlockImport(s)
    }

    /// Go block import line: `"example.com/pkg/foo"` or `alias "example.com/pkg/foo"`.
    private static func isGoBlockImport(_ s: String) -> Bool {
        guard s.hasSuffix("\""), !s.contains("("), !s.contains("="), !s.contains("{") else { return false }
        let parts = s.split(whereSeparator: { $0 == " " || $0 == "\t" })
        if parts.count == 1 { return s.hasPrefix("\"") }
        return parts.count == 2 && parts[1].hasPrefix("\"")
    }

    private static let bridgeElementRegex = try? NSRegularExpression(
        pattern: #"(?:JS\.call|mvBridge\.\w+|A\.post|postMessage|evaluateJavaScript|callAsyncJavaScript)\s*\(\s*['"]?([A-Za-z0-9_.:/-]{2,48})"#,
        options: []
    )
    private static let httpElementRegex = try? NSRegularExpression(
        pattern: #"(?:http\.(?:HandleFunc|Handle|Get|Post|NewRequest)|fetch|axios\.\w+|requests\.\w+|@(?:app|router)\.(?:get|post|put|delete|patch|route))\s*\(\s*['"]([^'"]{1,72})['"]"#,
        options: [.caseInsensitive]
    )
    private static let grpcElementRegex = try? NSRegularExpression(
        pattern: #"(?:grpc\.(?:Dial|NewClient|NewServer)|New[A-Za-z0-9_]+Client)\s*\(\s*['"]?([^'",)]{2,60})"#,
        options: []
    )
    private static let ipcElementRegex = try? NSRegularExpression(
        pattern: #"(?:executable:\s*"([^"]{1,40})"|exec\.Command\(\s*"([^"]{1,40})"|subprocess\.(?:run|Popen)\(\s*\[?\s*['"]([^'"]{1,40})['"]|(markview_[a-z0-9_]+))"#,
        options: []
    )
    private static let sqlElementRegex = try? NSRegularExpression(
        pattern: #"\b(SELECT\s+.{1,36}?\s+FROM\s+[A-Za-z0-9_."]+|INSERT\s+INTO\s+[A-Za-z0-9_."]+|UPDATE\s+[A-Za-z0-9_."]+|DELETE\s+FROM\s+[A-Za-z0-9_."]+|CREATE\s+TABLE\s+(?:IF\s+NOT\s+EXISTS\s+)?[A-Za-z0-9_."]+)"#,
        options: [.caseInsensitive]
    )
    private static let callExprRegex = try? NSRegularExpression(
        pattern: #"\b([A-Za-z_][A-Za-z0-9_]*(?:\.[A-Za-z_][A-Za-z0-9_]*){0,2})\s*\("#,
        options: []
    )
    private static let typeRefRegex = try? NSRegularExpression(
        pattern: #"\b([A-Z][A-Za-z0-9_]{2,}(?:\.[A-Z][A-Za-z0-9_]+)?)\b"#,
        options: []
    )

    static let ignoredCallNames: Set<String> = [
        "if", "for", "while", "switch", "guard", "catch", "return", "sizeof", "typeof",
        "func", "def", "fn", "function", "class", "struct", "enum", "init", "super", "self",
        "print", "println", "fmt.Println", "console.log", "String", "Int", "Double", "Bool", "Array", "Set",
    ]

    private static func firstRegexGroup(_ regex: NSRegularExpression?, in text: String) -> String? {
        guard let regex else { return nil }
        let range = NSRange(text.startIndex..., in: text)
        guard let match = regex.firstMatch(in: text, range: range) else { return nil }
        for group in 1..<match.numberOfRanges {
            if let value = capture(group, of: match, in: text) { return value }
        }
        return nil
    }

    private static func capture(_ group: Int, of match: NSTextCheckingResult, in text: String) -> String? {
        let matched = match.range(at: group)
        guard matched.location != NSNotFound, let range = Range(matched, in: text) else { return nil }
        let value = String(text[range]).trimmingCharacters(in: .whitespacesAndNewlines)
        return value.isEmpty ? nil : value
    }

    static func typeReference(in snippet: String) -> String? {
        firstRegexGroup(typeRefRegex, in: snippet)
    }

    static func extractProtocolSpecificElement(from snippet: String, primary: OrganismTransportProtocol) -> (name: String, kind: String)? {
        if let m = firstRegexGroup(bridgeElementRegex, in: snippet) {
            return ("bridge: \(m)", "bridge")
        }
        if let m = firstRegexGroup(httpElementRegex, in: snippet) {
            return ("\(httpVerb(in: snippet)) \(m)", "http")
        }
        if let m = firstRegexGroup(grpcElementRegex, in: snippet) {
            return ("gRPC \(m)", "grpc")
        }
        if let m = firstRegexGroup(ipcElementRegex, in: snippet) {
            return ("IPC \(m)", "ipc")
        }
        if let m = firstRegexGroup(sqlElementRegex, in: snippet) {
            return (String(m.prefix(48)), "sql")
        }
        if primary == .storage, let call = storageCall(in: snippet) { return (call, "sql") }
        return nil
    }

    private static func httpVerb(in snippet: String) -> String {
        let lower = snippet.lowercased()
        return ["post", "delete", "put"].first { lower.contains($0) }?.uppercased() ?? "HTTP"
    }

    private static func storageCall(in snippet: String) -> String? {
        guard snippet.contains("sqlite3_") || snippet.contains("AtomicFile.") || snippet.contains("StoredJSON") else { return nil }
        return extractCallName(from: snippet)
    }

    /// Lines that start like this are comments or declarations, so their parentheses are not calls.
    private static let nonCallPrefixes = [
        "//", "#", "/*", "*",
        "func ", "public func ", "private func ", "internal func ", "static func ", "def ", "fn ", "function ",
    ]

    static func extractCallName(from snippet: String) -> String? {
        let s = snippet.trimmingCharacters(in: .whitespacesAndNewlines)
        if s.isEmpty || nonCallPrefixes.contains(where: { s.hasPrefix($0) }) { return nil }
        guard let regex = callExprRegex else { return nil }
        let matches = regex.matches(in: s, range: NSRange(s.startIndex..., in: s))
        for match in matches {
            guard match.numberOfRanges > 1, let r = Range(match.range(at: 1), in: s) else { continue }
            let candidate = String(s[r])
            if !isIgnoredCall(candidate) { return candidate }
        }
        return nil
    }

    private static func isIgnoredCall(_ candidate: String) -> Bool {
        if ignoredCallNames.contains(candidate) { return true }
        return candidate.split(separator: ".").last.map { ignoredCallNames.contains(String($0)) } ?? false
    }
}
