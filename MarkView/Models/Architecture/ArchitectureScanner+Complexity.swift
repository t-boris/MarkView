import Foundation
#if canImport(MarkViewCore)
#endif

// MARK: - Function complexity

extension ArchitectureScanner {
    typealias Complexity = (count: Int, max: Int, maxName: String?, over10: Int, decisions: Int)

    /// A function body as UTF-16 offsets into its file.
    private struct FunctionBody {
        let start: Int
        let end: Int
        let name: String
    }

    private static let decisionPoint = pattern(
        #"\b(if|for|while|case|catch|guard|elif|except|when|foreach|switch|until|unless)\b|&&|\|\||\s\?\s"#)

    /// Function declarations per language family; group 1 is the name when available.
    private static let functionPatterns: [String: NSRegularExpression] = {
        func r(_ p: String) -> NSRegularExpression { pattern(p, options: [.anchorsMatchLines]) }
        let cFamily = r(#"^[ \t]*(?:[\w\*&:<>,\[\]]+[ \t]+)+\**(\w+)(?:::\w+)?[ \t]*\([^;{}]*\)[ \t\w]*\{"#)
        let javaLike = r(#"^[ \t]*(?:(?:public|private|protected|internal|static|final|override|abstract|async|virtual|sealed|open|suspend|synchronized)[ \t]+)*[\w<>\[\],.? ]+[ \t]+(\w+)[ \t]*\([^;{}]*\)[^;{}]*\{"#)
        return [
            "swift": r(#"\bfunc[ \t]+(\w+)|\b(init)[ \t]*[?!]?[ \t]*\(|\b(deinit)\b"#),
            "javascript": r(#"\bfunction\*?[ \t]*(\w*)|(\w+)[ \t]*(?::[^=\n]+)?=[ \t]*(?:async[ \t]*)?(?:\([^()]*\)|\w+)[ \t]*(?::[^=\n]+)?=>|^[ \t]*(?:async[ \t]+)?(\w+)[ \t]*\([^()]*\)[ \t]*\{"#),
            "python": r(#"^[ \t]*(?:async[ \t]+)?def[ \t]+(\w+)"#),
            "go": r(#"^func[ \t]+(?:\([^)]*\)[ \t]*)?(\w+)"#),
            "rust": r(#"\bfn[ \t]+(\w+)"#),
            "kotlin": r(#"\bfun[ \t]+(?:<[^>]*>[ \t]*)?(?:\w+\.)?(\w+)"#),
            "scala": r(#"\bdef[ \t]+(\w+)"#),
            "ruby": r(#"^[ \t]*def[ \t]+([\w.?!]+)"#),
            "php": r(#"\bfunction[ \t]+(\w+)"#),
            "lua": r(#"\bfunction[ \t]*([\w.:]*)"#),
            "shell": r(#"^[ \t]*(?:function[ \t]+)?(\w+)[ \t]*\(\)[ \t]*\{"#),
            "java": javaLike, "csharp": javaLike, "dart": javaLike,
            "c": cFamily, "cpp": cFamily, "objectivec": cFamily, "objectivecpp": cFamily,
        ]
    }()

    /// Per-function cyclomatic complexity (1 + decision points in the body). Each
    /// decision point belongs to the innermost function whose body contains it;
    /// bodies are found by brace matching (indentation for Python and Ruby).
    /// Declarations without a body (interfaces, `.d.ts`) are not functions.
    static func functionComplexity(_ text: String, language: String) -> Complexity {
        let family = language == "typescript" ? "javascript" : language
        let decisions = decisionPoint.matches(in: text, range: NSRange(text.startIndex..., in: text))

        guard let declaration = functionPatterns[family] else {
            return wholeFileComplexity(branches: decisions.count, decisions: decisions.count)
        }
        let bodies = functionBodies(in: text, declaration: declaration, indentBased: isIndentBased(family))
        guard !bodies.isEmpty else {
            // No functions: top-level code is one unit; enum `case` lines are not branches.
            let branches = decisions.filter { m in
                guard let r = Range(m.range, in: text) else { return true }
                return text[r] != "case"
            }.count
            return wholeFileComplexity(branches: branches, decisions: decisions.count)
        }
        let counts = branchCounts(of: decisions, in: bodies)
        let maxIndex = counts.indices.max { counts[$0] < counts[$1] } ?? 0
        return (bodies.count, counts[maxIndex], bodies[maxIndex].name, counts.filter { $0 > 10 }.count, decisions.count)
    }

    /// One function of a text: its name, where it is (UTF-16 offsets into the text) and its own cyclomatic complexity.
    struct MeasuredFunction {
        let name: String
        let range: Range<Int>
        let complexity: Int
    }

    /// Every function of a text, measured one by one as `functionComplexity` counts them, and the decision points of
    /// the whole text. Nil for a language whose functions are not recognised.
    static func measuredFunctions(_ text: String, language: String) -> (functions: [MeasuredFunction], decisions: Int)? {
        let family = language == "typescript" ? "javascript" : language
        guard let declaration = functionPatterns[family] else { return nil }
        let decisions = decisionPoint.matches(in: text, range: NSRange(text.startIndex..., in: text))
        let bodies = functionBodies(in: text, declaration: declaration, indentBased: isIndentBased(language))
        let counts = branchCounts(of: decisions, in: bodies)
        let functions = bodies.indices.map {
            MeasuredFunction(name: bodies[$0].name, range: bodies[$0].start..<max(bodies[$0].start, bodies[$0].end), complexity: counts[$0])
        }
        return (functions, decisions.count)
    }

    /// Whether a function's body is told by indentation (Python, Ruby) and not by braces.
    static func isIndentBased(_ language: String) -> Bool { language == "python" || language == "ruby" }

    private static func wholeFileComplexity(branches: Int, decisions: Int) -> Complexity {
        let c = branches + 1
        return (0, c, nil, c > 10 ? 1 : 0, decisions)
    }

    private static func functionBodies(in text: String, declaration: NSRegularExpression,
                                       indentBased: Bool) -> [FunctionBody] {
        let keywords: Set<String> = ["if", "for", "while", "switch", "catch", "return", "else", "guard", "when", "do"]
        let chars = Array(text.utf16)
        return declaration.matches(in: text, range: NSRange(text.startIndex..., in: text)).compactMap { match in
            let name = declaredName(of: match, in: text)
            if keywords.contains(name) { return nil }
            let start = match.range.location
            let end = indentBased
                ? indentedBlockEnd(chars, from: start)
                : braceBlockEnd(chars, from: start + match.range.length - 1)
            return end.map { FunctionBody(start: start, end: $0, name: name.isEmpty ? "anonymous" : name) }
        }
    }

    /// The first non-empty capture group of a declaration match, or "" when it names nothing.
    private static func declaredName(of match: NSTextCheckingResult, in text: String) -> String {
        for group in 1..<match.numberOfRanges {
            if let r = Range(match.range(at: group), in: text), !text[r].isEmpty { return String(text[r]) }
        }
        return ""
    }

    private static func branchCounts(of decisions: [NSTextCheckingResult], in bodies: [FunctionBody]) -> [Int] {
        var counts = Array(repeating: 1, count: bodies.count)
        for decision in decisions {
            let location = decision.range.location
            let containing = bodies.indices.filter { bodies[$0].start <= location && location < bodies[$0].end }
            let innermost = containing.min { bodies[$0].end - bodies[$0].start < bodies[$1].end - bodies[$1].start }
            if let innermost { counts[innermost] += 1 }
        }
        return counts
    }

    /// End (UTF-16 offset) of the `{…}` block whose opening brace is the first one at
    /// or after `from` before a `;` — nil for declarations without a body.
    private static func braceBlockEnd(_ chars: [UInt16], from: Int) -> Int? {
        guard var i = openingBrace(chars, from: max(0, from)) else { return nil }
        let open: UInt16 = 123, close: UInt16 = 125
        var depth = 0
        while i < chars.count {
            switch chars[i] {
            case 34, 39, 96:                                        // " ' `
                i = literalEnd(chars, openedAt: i)
                continue
            case 47 where i + 1 < chars.count && chars[i + 1] == 47:   // // comment
                i = lineEnd(chars, from: i)
                continue
            case open:
                depth += 1
            case close:
                depth -= 1
                if depth == 0 { return i + 1 }
            default:
                break
            }
            i += 1
        }
        return chars.count
    }

    /// The first `{` at or after `from`, unless a `;` or a seventh line break comes first.
    private static func openingBrace(_ chars: [UInt16], from: Int) -> Int? {
        let open: UInt16 = 123, semicolon: UInt16 = 59, newline: UInt16 = 10
        var i = from
        var lines = 0
        while i < chars.count, chars[i] != open {
            if chars[i] == semicolon { return nil }
            if chars[i] == newline { lines += 1; if lines > 6 { return nil } }
            i += 1
        }
        return i < chars.count ? i : nil
    }

    /// The offset after the string literal opened at `openedAt`; an unclosed one ends with its line.
    private static func literalEnd(_ chars: [UInt16], openedAt: Int) -> Int {
        let backslash: UInt16 = 92, newline: UInt16 = 10
        let quote = chars[openedAt]
        var i = openedAt + 1
        while i < chars.count {
            if chars[i] == backslash { i += 2; continue }
            if chars[i] == quote || chars[i] == newline { return i + 1 }
            i += 1
        }
        return i
    }

    /// The offset of the next line break at or after `from`, or the end of the text.
    private static func lineEnd(_ chars: [UInt16], from: Int) -> Int {
        let newline: UInt16 = 10
        var i = from
        while i < chars.count, chars[i] != newline { i += 1 }
        return i
    }

    /// How many spaces and tabs start at `from`.
    private static func indentWidth(_ chars: [UInt16], at from: Int) -> Int {
        let space: UInt16 = 32, tab: UInt16 = 9
        var i = from
        while i < chars.count, chars[i] == space || chars[i] == tab { i += 1 }
        return i - from
    }

    /// End of an indentation block (Python / Ruby) starting at the line of `from`.
    private static func indentedBlockEnd(_ chars: [UInt16], from: Int) -> Int {
        let newline: UInt16 = 10
        var lineStart = from
        while lineStart > 0, chars[lineStart - 1] != newline { lineStart -= 1 }
        let indent = indentWidth(chars, at: lineStart)
        var i = lineEnd(chars, from: from)
        while i < chars.count {
            let next = i + 1
            let width = indentWidth(chars, at: next)
            let content = next + width
            let blank = content >= chars.count || chars[content] == newline
            if !blank && width <= indent { return next }
            i = lineEnd(chars, from: content)
        }
        return chars.count
    }
}
