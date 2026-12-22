import Foundation

// MARK: - Thresholds

/// How far a measured number is past its conventional limit.
public enum AuditLevel: Int, Codable, Comparable, Sendable {
    case ok, warning, high

    public static func < (lhs: AuditLevel, rhs: AuditLevel) -> Bool { lhs.rawValue < rhs.rawValue }
}

/// The two limits of one measure: over `warning` is worth a look, over `high` is a problem by any convention.
public struct AuditLimit: Equatable, Sendable {
    public let warning: Int
    public let high: Int

    public func level(of value: Int) -> AuditLevel {
        value > high ? .high : value > warning ? .warning : .ok
    }
}

/// The conventional Clean Code limits the audit compares with (REQ-002). One table, so the view, the totals and the report agree.
public enum AuditThresholds {
    public static let complexity = AuditLimit(warning: 10, high: 25)
    public static let functionLength = AuditLimit(warning: 50, high: 100)
    public static let parameters = AuditLimit(warning: 5, high: 8)
    public static let fileLines = AuditLimit(warning: 500, high: 1000)
    public static let typeLines = AuditLimit(warning: 300, high: 600)
}

// MARK: - Measured items

/// One function, method or computed property with a body.
public struct AuditFunction: Codable, Equatable, Hashable, Sendable {
    public let path: String
    public let name: String
    /// 1-based line of the declaration.
    public let line: Int
    /// Lines of the declaration and body that hold code (blank lines and comment-only lines are not counted).
    public let length: Int
    /// Cyclomatic complexity: 1 plus the decision points of the body. Nested functions and closures count toward it.
    public let complexity: Int
    public let parameters: Int

    public init(path: String, name: String, line: Int, length: Int, complexity: Int, parameters: Int) {
        self.path = path
        self.name = name
        self.line = line
        self.length = length
        self.complexity = complexity
        self.parameters = parameters
    }

    public var worstLevel: AuditLevel {
        max(AuditThresholds.complexity.level(of: complexity), AuditThresholds.functionLength.level(of: length),
            AuditThresholds.parameters.level(of: parameters))
    }
}

/// One type (class, struct, enum, protocol, interface...) with its size in code lines.
public struct AuditType: Codable, Equatable, Hashable, Sendable {
    public let path: String
    public let name: String
    public let line: Int
    public let length: Int

    public init(path: String, name: String, line: Int, length: Int) {
        self.path = path
        self.name = name
        self.line = line
        self.length = length
    }
}

/// One measured source file.
public struct AuditFile: Codable, Equatable, Hashable, Sendable {
    public let path: String
    /// The language's display name ("Swift", "TypeScript", "Kotlin"...).
    public let language: String
    /// All lines of the file, as `wc -l` counts them.
    public let lines: Int
    public let isTest: Bool
    /// False for a language MarkView has no function reader for: the file counts toward size only.
    public let hasFunctionReader: Bool
    public let functions: Int
    /// The summed complexity of the file's functions.
    public let complexity: Int

    public init(path: String, language: String, lines: Int, isTest: Bool, hasFunctionReader: Bool, functions: Int, complexity: Int) {
        self.path = path
        self.language = language
        self.lines = lines
        self.isTest = isTest
        self.hasFunctionReader = hasFunctionReader
        self.functions = functions
        self.complexity = complexity
    }
}

/// What measuring one file gives.
public struct AuditFileMeasurement: Equatable, Sendable {
    public let file: AuditFile
    public let functions: [AuditFunction]
    public let types: [AuditType]
    /// The last line of each of `functions`, in the same order: what a change is compared with (REQ-010).
    public let lastLines: [Int]
}

// MARK: - Languages

/// The languages the audit knows by file extension: the ones it reads functions of, and the ones it only sizes.
public enum AuditLanguage {
    /// The display name and whether functions are read, or nil for a file that is not source code.
    public static func describe(path: String) -> (name: String, hasFunctionReader: Bool)? {
        let ext = (path as NSString).pathExtension.lowercased()
        if let name = readable[ext] { return (name, true) }
        if let name = sizeOnly[ext] { return (name, false) }
        return nil
    }

    private static let readable: [String: String] = [
        "swift": "Swift",
        "js": "JavaScript", "mjs": "JavaScript", "cjs": "JavaScript", "jsx": "JavaScript",
        "ts": "TypeScript", "tsx": "TypeScript", "mts": "TypeScript", "cts": "TypeScript",
        "py": "Python", "pyi": "Python",
        "go": "Go", "rs": "Rust",
        "java": "Java", "kt": "Kotlin", "kts": "Kotlin", "cs": "C#",
        "c": "C", "h": "C", "cc": "C++", "cpp": "C++", "cxx": "C++", "hh": "C++", "hpp": "C++", "hxx": "C++",
        "m": "Objective-C", "mm": "Objective-C",
    ]

    private static let sizeOnly: [String: String] = [
        "rb": "Ruby", "php": "PHP", "sh": "Shell", "bash": "Shell", "zsh": "Shell", "scala": "Scala", "dart": "Dart",
        "lua": "Lua", "ex": "Elixir", "exs": "Elixir", "vue": "Vue", "svelte": "Svelte",
    ]
}

// MARK: - Measurement

/// The built-in Clean Code measurement (DEC-001): per-function length, cyclomatic complexity and parameter count, and the
/// size of files and types, from the comment-stripped lines and the symbol ranges the static symbol reader already produces.
public enum CodeAudit {
    /// Measures one source file, or returns nil for a file that is not source code.
    public static func measure(path: String, text: String) -> AuditFileMeasurement? {
        guard let described = AuditLanguage.describe(path: path) else { return nil }
        let isTest = OrganismAnatomyAnalyzer.isTestPath(path)
        // As `wc -l` counts, plus a last line that has no newline.
        let lineCount = text.utf8.reduce(0) { $1 == 0x0A ? $0 + 1 : $0 } + (text.isEmpty || text.hasSuffix("\n") ? 0 : 1)
        guard described.hasFunctionReader else {
            let file = AuditFile(path: path, language: described.name, lines: lineCount, isTest: isTest, hasFunctionReader: false,
                                 functions: 0, complexity: 0)
            return AuditFileMeasurement(file: file, functions: [], types: [], lastLines: [])
        }
        let language = StaticCodeLanguage.detect(path: path)
        let stripped = StaticDependencyTracer.stripCommentsAndStrings(text, language: language)
        let codeLines = StaticDependencyTracer.stripCommentsOnly(text, language: language)
        let imports = StaticImportParser.parseImports(commentStrippedLines: codeLines, fromPath: path, language: language, knownPaths: [])
        let symbols = StaticSymbolExtractor.extractSymbols(strippedLines: stripped, path: path, language: language,
                                                           importLines: imports.importLines).symbols

        var functions: [AuditFunction] = []
        var lastLines: [Int] = []
        var coveredUntil = 0
        for symbol in symbols.sorted(by: { ($0.startLine, -$0.endLine) < ($1.startLine, -$1.endLine) })
        where isCallable(symbol, stripped: stripped, language: language) {
            // A callable inside one already measured counts toward that one.
            if symbol.endLine <= coveredUntil { continue }
            coveredUntil = symbol.endLine
            lastLines.append(symbol.endLine)
            functions.append(AuditFunction(
                path: path, name: symbol.qualifiedName, line: symbol.startLine,
                length: codeLineCount(codeLines, from: symbol.startLine, to: symbol.endLine),
                complexity: 1 + decisions(stripped, from: symbol.startLine, to: symbol.endLine, language: language),
                parameters: parameterCount(of: symbol, stripped: stripped, language: language)
            ))
        }
        let types = symbols.filter { $0.kind == .type }.map {
            AuditType(path: path, name: $0.qualifiedName, line: $0.startLine,
                      length: codeLineCount(codeLines, from: $0.startLine, to: $0.endLine))
        }
        let file = AuditFile(path: path, language: described.name, lines: lineCount, isTest: isTest, hasFunctionReader: true,
                             functions: functions.count, complexity: functions.reduce(0) { $0 + $1.complexity })
        return AuditFileMeasurement(file: file, functions: functions, types: types, lastLines: lastLines)
    }

    // MARK: Callables

    /// Functions and methods, and a property whose body is code: a Swift computed property, a JavaScript arrow or
    /// function expression bound to a name.
    private static func isCallable(_ symbol: StaticSymbol, stripped: [String], language: StaticCodeLanguage) -> Bool {
        switch symbol.kind {
        case .function, .method: return true
        case .type: return false
        case .property:
            guard symbol.endLine > symbol.startLine else { return false }
            let signature = text(stripped, from: symbol.startLine, to: symbol.signatureEndLine)
            switch language {
            case .swift: return signature.contains("{") && !signature.contains("=")
            case .javascript, .typescript: return signature.contains("=>") || signature.contains("function")
            case .python, .go, .rust, .cFamily, .other: return false
            }
        }
    }

    // MARK: Length

    private static func codeLineCount(_ lines: [String], from start: Int, to end: Int) -> Int {
        guard start >= 1, start <= lines.count else { return 0 }
        return lines[(start - 1)..<min(end, lines.count)].reduce(0) { count, line in
            line.utf8.contains { $0 != 0x20 && $0 != 0x09 } ? count + 1 : count
        }
    }

    private static func text(_ lines: [String], from start: Int, to end: Int) -> String {
        guard start >= 1, start <= lines.count else { return "" }
        return lines[(start - 1)..<min(max(start, end), lines.count)].joined(separator: " ")
    }

    // MARK: Complexity

    private static func decisionWords(_ language: StaticCodeLanguage) -> Set<String> {
        switch language {
        case .swift: return ["if", "guard", "for", "while", "case", "catch"]
        case .javascript, .typescript, .cFamily: return ["if", "for", "while", "case", "catch"]
        case .python: return ["if", "elif", "for", "while", "except", "and", "or"]
        case .go: return ["if", "for", "case"]
        case .rust: return ["if", "for", "while"]
        case .other: return []
        }
    }

    /// The decision points on the lines `start...end` (1-based) of comment- and string-stripped source.
    static func decisions(_ stripped: [String], from start: Int, to end: Int, language: StaticCodeLanguage) -> Int {
        guard start >= 1, start <= stripped.count else { return 0 }
        let words = decisionWords(language)
        // `cond ? a : b`; a `?` glued to a name is an optional, not a branch.
        let countsTernary = language == .swift || language == .javascript || language == .typescript || language == .cFamily
        let countsMatchArms = language == .rust
        var total = 0
        for line in stripped[(start - 1)..<min(end, stripped.count)] {
            let bytes = Array(line.utf8)
            var index = 0
            var previousWord = ""
            while index < bytes.count {
                let byte = bytes[index]
                if isIdentifierByte(byte) {
                    let wordStart = index
                    while index < bytes.count, isIdentifierByte(bytes[index]) { index += 1 }
                    let word = String(decoding: bytes[wordStart..<index], as: UTF8.self)
                    let isDirective = wordStart > 0 && bytes[wordStart - 1] == 0x23 // #if
                    // `if case`, `guard case`, `for case`, `while case` are one decision, not two.
                    let isPatternOfDecision = word == "case" && ["if", "guard", "for", "while"].contains(previousWord)
                    if words.contains(word), !isDirective, !isPatternOfDecision { total += 1 }
                    previousWord = word
                    continue
                }
                let next: UInt8? = index + 1 < bytes.count ? bytes[index + 1] : nil
                let previous: UInt8? = index > 0 ? bytes[index - 1] : nil
                if (byte == 0x26 && next == 0x26) || (byte == 0x7C && next == 0x7C) { // && ||
                    if language != .python { total += 1 }
                    index += 2
                    continue
                }
                if countsTernary, byte == 0x3F, isSpace(previous), isSpace(next) { total += 1 } // ?
                if countsMatchArms, byte == 0x3D, next == 0x3E { total += 1; index += 2; continue } // =>
                index += 1
            }
        }
        return total
    }

    private static func isIdentifierByte(_ byte: UInt8) -> Bool {
        (byte >= 0x30 && byte <= 0x39) || (byte >= 0x41 && byte <= 0x5A) || (byte >= 0x61 && byte <= 0x7A) || byte == 0x5F || byte >= 0x80
    }

    private static func isSpace(_ byte: UInt8?) -> Bool { byte == 0x20 || byte == 0x09 }

    // MARK: Parameters

    /// The parameters between the first parentheses after the symbol's name. Python's `self` and `cls` are not counted.
    static func parameterCount(of symbol: StaticSymbol, stripped: [String], language: StaticCodeLanguage) -> Int {
        guard symbol.kind != .property || language == .javascript || language == .typescript else { return 0 }
        let signature = Array(text(stripped, from: symbol.startLine, to: symbol.signatureEndLine).utf8)
        let name = Array(symbol.name.utf8)
        var index = firstIndex(of: name, in: signature).map { $0 + name.count } ?? 0
        while index < signature.count, signature[index] != 0x28 { // (
            // A body or an arrow before any parenthesis: `x => x`, `var body: some View {`.
            if signature[index] == 0x7B { return 0 }
            if signature[index] == 0x3D, index + 1 < signature.count, signature[index + 1] == 0x3E {
                return language == .javascript || language == .typescript ? 1 : 0
            }
            index += 1
        }
        guard index < signature.count else { return 0 }
        index += 1
        var depth = 0, angles = 0, commas = 0
        var hasContent = false
        var first: [UInt8] = []
        while index < signature.count {
            let byte = signature[index]
            let previous = signature[index - 1]
            switch byte {
            case 0x28, 0x5B, 0x7B: depth += 1 // ( [ {
            case 0x29, 0x5D, 0x7D: // ) ] }
                if depth == 0 { index = signature.count; continue }
                depth -= 1
            case 0x3C where isIdentifierByte(previous): angles += 1 // generic <
            case 0x3E where angles > 0 && previous != 0x2D && previous != 0x3D: angles -= 1 // generic >, not -> or =>
            case 0x2C where depth == 0 && angles == 0: commas += 1
            default: break
            }
            if byte != 0x20, byte != 0x09 {
                hasContent = true
                if commas == 0, depth == 0 { first.append(byte) }
            }
            index += 1
        }
        guard hasContent else { return 0 }
        var count = commas + 1
        // A trailing comma adds no parameter.
        if let last = signature[..<min(index, signature.count)].last(where: { $0 != 0x20 && $0 != 0x09 && $0 != 0x29 }), last == 0x2C { count -= 1 }
        if language == .python {
            let firstName = String(decoding: first, as: UTF8.self).split(whereSeparator: { ":=,".contains($0) }).first.map(String.init)
            if firstName == "self" || firstName == "cls" { count -= 1 }
        }
        return max(0, count)
    }

    private static func firstIndex(of needle: [UInt8], in haystack: [UInt8]) -> Int? {
        guard !needle.isEmpty, needle.count <= haystack.count else { return nil }
        for start in 0...(haystack.count - needle.count) where Array(haystack[start..<(start + needle.count)]) == needle {
            let before = start > 0 ? haystack[start - 1] : 0x20
            let afterIndex = start + needle.count
            let after = afterIndex < haystack.count ? haystack[afterIndex] : 0x20
            if !isIdentifierByte(before), !isIdentifierByte(after) { return start }
        }
        return nil
    }
}
