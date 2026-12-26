import Foundation

// MARK: - Text rules

extension AuditScan {
    /// The languages whose blocks are braces; Java, Kotlin, C#, C, C++ and Objective-C are the C family.
    private static let braceLanguages: Set<StaticCodeLanguage> = [.swift, .javascript, .typescript, .go, .rust, .cFamily]

    /// The deepest level of blocks inside a function's body: 1 is code directly in the body.
    static func nesting(_ stripped: [String], from start: Int, to end: Int, language: StaticCodeLanguage) -> Int {
        guard start >= 1, end <= stripped.count, start <= end else { return 0 }
        if language.rawValue == "python" { return indentedDepth(stripped[(start - 1)..<end]) }
        guard braceLanguages.contains(language) else { return 0 }
        return bracedDepth(stripped[(start - 1)..<end])
    }

    /// Python's blocks: how many indentation units the deepest line is past the declaration (the first line).
    private static func indentedDepth(_ lines: ArraySlice<String>) -> Int {
        func indent(_ line: String) -> Int? {
            guard line.contains(where: { !$0.isWhitespace }) else { return nil }
            return line.prefix { $0 == " " || $0 == "\t" }.reduce(0) { $0 + ($1 == "\t" ? 4 : 1) }
        }
        guard let base = lines.first.flatMap(indent) else { return 0 }
        // A line that continues an open bracket is not a block; a string removed from its start would read as indentation.
        let inner = statementStarts(lines).dropFirst().compactMap(indent).filter { $0 > base }
        guard let unit = inner.min().map({ $0 - base }), unit > 0 else { return 0 }
        return (inner.max() ?? base).advanced(by: -base) / unit
    }

    private static func statementStarts(_ lines: ArraySlice<String>) -> [String] {
        var open = 0
        return lines.filter { line in
            defer { open = bracketsOpen(after: line, from: open) }
            return open == 0
        }
    }

    private static func bracketsOpen(after line: String, from open: Int) -> Int {
        line.utf8.reduce(open) { count, byte in
            if "([{".utf8.contains(byte) { return count + 1 }
            return ")]}".utf8.contains(byte) ? max(0, count - 1) : count
        }
    }

    private static func bracedDepth(_ lines: ArraySlice<String>) -> Int {
        var depth = 0, deepest = 0
        for line in lines {
            for byte in line.utf8 {
                if byte == 0x7B { depth += 1; deepest = max(deepest, depth) } else if byte == 0x7D { depth -= 1 }
            }
        }
        return deepest
    }

    private static func regex(_ pattern: String) -> NSRegularExpression {
        // The patterns are literals of this file; one that does not compile is a programming error found by the tests.
        (try? NSRegularExpression(pattern: pattern, options: [.anchorsMatchLines])) ?? NSRegularExpression()
    }

    /// A catch that names a cancellation is left out: stopping quietly when the work was cancelled is not a lost failure.
    private static let emptyCatch = regex(#"(?<!\.)\bcatch\b(?![^{};]*(?:Cancell?ation|Cancell?ed|Abort))[^{};]*\{\s*\}"#)
    private static let emptyPromiseCatch = regex(#"\.catch\s*\(\s*(?:\(\s*\w*\s*\)|\w+)\s*=>\s*\{\s*\}\s*\)"#)
    private static let discardedTry = regex(#"^\s*(?:_\s*=\s*)?try\?\s(?!\s*await\s+Task\.sleep)"#)
    private static let pythonPass = regex(#"^\s*except\b[^:\n]*:\s*(?:\n\s*)?pass\s*$"#)
    private static let goEmptyCheck = regex(#"\bif\s+err\s*!=\s*nil\s*\{\s*\}"#)
    private static let swiftForced = regex(#"\btry!|\bas!|[A-Za-z0-9_\)\]]!(?![=A-Za-z0-9_])"#)
    /// An implicitly unwrapped type in a declaration (`navigation: WKNavigation!`): the API being implemented asks for it.
    private static let swiftUnwrappedType = regex(#":\s*[A-Za-z_][A-Za-z0-9_.<>\[\]]*!"#)
    private static let kotlinForced = regex(#"!!"#)
    private static let rustForced = regex(#"\.(?:unwrap|expect)\s*\("#)
    private static let swiftPublic = regex(#"^\s*(?:@\w+(?:\([^)]*\))?\s+)*(?:public|open)\s+(?:(?:final|static|class|override|nonisolated|mutating|indirect|convenience|required)\s+)*(?:func|init|struct|class|enum|protocol|actor)\b\s*([A-Za-z_][A-Za-z0-9_]*)?"#)

    /// The comment- and string-free text of a file as one string, with where each line starts in it.
    struct Joined {
        let text: NSString
        let starts: [Int]

        init(_ stripped: [String]) {
            let joined = stripped.joined(separator: "\n")
            var starts: [Int] = [0]
            var offset = 0
            for unit in joined.utf16 {
                offset += 1
                if unit == 0x0A { starts.append(offset) }
            }
            text = joined as NSString
            self.starts = starts
        }
    }

    private static func matches(_ expression: NSRegularExpression, in joined: Joined) -> [Int] {
        let starts = joined.starts
        return expression.matches(in: joined.text as String, range: NSRange(location: 0, length: joined.text.length)).map { match in
            // Binary search for the line that holds the match's first character.
            var low = 0, high = starts.count - 1
            while low < high {
                let middle = (low + high + 1) / 2
                if starts[middle] <= match.range.location { low = middle } else { high = middle - 1 }
            }
            return low + 1
        }
    }

    /// A handler whose author wrote in it why nothing is done: a comment first thing inside its block (or, for Python,
    /// on the `except` or `pass` line). `line` is 1-based in `raw`, the file with its comments.
    static func isExplained(_ line: Int, raw: [String], language: StaticCodeLanguage) -> Bool {
        guard line >= 1, line <= raw.count else { return false }
        let text = raw[(line - 1)..<min(raw.count, line + 7)].joined(separator: "\n")
        if language.rawValue == "python" {
            let handler = raw[(line - 1)..<min(raw.count, line + 2)]
            return handler.prefix { !$0.contains("pass") }.contains { $0.contains("#") }
                || handler.first { $0.contains("pass") }?.contains("#") == true
        }
        let start = ["catch", "if err"].compactMap { text.range(of: $0)?.upperBound }.min() ?? text.startIndex
        // The first `{` that opens an empty block or one that starts with a comment; `.catch((e) => {` included.
        guard let brace = text[start...].firstIndex(of: "{") else { return false }
        let inside = text[text.index(after: brace)...].drop { $0.isWhitespace }
        if inside.hasPrefix("//") || inside.hasPrefix("/*") { return true }
        guard inside.hasPrefix("}") else { return false }
        let after = inside.dropFirst().prefix { $0 != "\n" }.drop { $0 == ")" || $0 == ";" || $0.isWhitespace }
        return after.hasPrefix("//") || after.hasPrefix("/*")
    }

    static func swallowedErrors(_ stripped: Joined, language: StaticCodeLanguage) -> [(line: Int, what: String, level: AuditLevel)] {
        var found: [(Int, String, AuditLevel)] = []
        switch language.rawValue {
        case "python":
            found += matches(pythonPass, in: stripped).map { ($0, "the except block only passes", .high) }
        case "go":
            found += matches(goEmptyCheck, in: stripped).map { ($0, "the error check is empty", .high) }
        default:
            found += matches(emptyCatch, in: stripped).map { ($0, "the catch block is empty", .high) }
            if language == .javascript || language == .typescript {
                found += matches(emptyPromiseCatch, in: stripped).map { ($0, "the promise's catch does nothing", .high) }
            }
            if language == .swift {
                found += matches(discardedTry, in: stripped).map { ($0, "try? drops the error and the result", .warning) }
            }
        }
        return found.sorted { $0.0 < $1.0 }
    }

    /// How a value is forced in each language that can force one, by the language's name (`AuditFile.language`).
    private static let forced = ["Swift": swiftForced, "Kotlin": kotlinForced, "Rust": rustForced]
    /// The languages the forced-unwrap rule reads.
    static let forcedLanguages = Set(forced.keys)
    /// The language the rule for public declarations reads.
    static let documentedLanguage = "Swift"

    static func forcedUnwraps(_ joined: Joined, lines stripped: [String], language: String) -> [(line: Int, what: String)] {
        guard let expression = forced[language] else { return [] }
        var joined = joined
        if language == "Swift" {
            let text = swiftUnwrappedType.stringByReplacingMatches(in: joined.text as String, range: NSRange(location: 0, length: joined.text.length),
                                                                   withTemplate: "")
            // Only spaces and names are removed, never a newline: the lines keep their numbers.
            joined = Joined(text.components(separatedBy: "\n"))
        }
        var lines: [Int] = []
        // One problem a line: three forced values in one expression are one place to fix.
        for line in matches(expression, in: joined) where lines.last != line { lines.append(line) }
        return lines.map { line in
            let text = line <= stripped.count ? stripped[line - 1] : ""
            let what = text.contains("try!") ? "try! stops the program on an error"
                : text.contains("as!") ? "as! stops the program on another type"
                : language == "Rust" ? "unwrap stops the program on a missing value"
                : "the value is used as if it could not be missing"
            return (line, what)
        }
    }

    /// Public types and functions of a Swift file with no documentation comment above them.
    static func undocumentedPublic(raw: [String], stripped: [String]) -> [(line: Int, name: String)] {
        var found: [(Int, String)] = []
        for (index, line) in stripped.enumerated() where index < raw.count && (line.contains("public ") || line.contains("open ")) {
            let range = NSRange(location: 0, length: (line as NSString).length)
            guard let match = swiftPublic.firstMatch(in: line, range: range) else { continue }
            if isDocumented(index, in: raw) { continue }
            let nameRange = match.range(at: 1)
            let name = nameRange.location == NSNotFound ? "init" : (line as NSString).substring(with: nameRange)
            found.append((index + 1, name))
        }
        return found
    }

    /// Whether a comment ends above the line at `index`, past attributes on their own lines.
    private static func isDocumented(_ index: Int, in raw: [String]) -> Bool {
        var above = index - 1
        while above >= 0, raw[above].trimmingCharacters(in: .whitespaces).hasPrefix("@") { above -= 1 }
        let previous = above >= 0 ? raw[above].trimmingCharacters(in: .whitespaces) : ""
        return previous.hasPrefix("///") || previous.hasSuffix("*/")
    }
}
