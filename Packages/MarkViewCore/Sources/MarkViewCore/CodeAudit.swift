import Foundation

// MARK: - Thresholds

/// How far a measured number is past its conventional limit.
public enum AuditLevel: Int, Codable, Comparable, Sendable {
    case ok, warning, high

    /// Levels order by severity, so the worst of several is their maximum.
    public static func < (lhs: AuditLevel, rhs: AuditLevel) -> Bool { lhs.rawValue < rhs.rawValue }
}

/// The two limits of one measure: over `warning` is worth a look, over `high` is a problem by any convention.
public struct AuditLimit: Equatable, Sendable {
    public let warning: Int
    public let high: Int

    /// Where a measured value falls; a value equal to a limit is not over it.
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

/// What is measured of one function.
public struct AuditFunctionMeasures: Equatable, Sendable {
    public let length: Int
    public let complexity: Int
    public let parameters: Int

    /// The numbers as the measurement of one function found them.
    public init(length: Int, complexity: Int, parameters: Int) {
        self.length = length
        self.complexity = complexity
        self.parameters = parameters
    }
}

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

    /// The function declared at `line` of `path`, with its measures.
    public init(path: String, name: String, line: Int, measures: AuditFunctionMeasures) {
        self.path = path
        self.name = name
        self.line = line
        self.length = measures.length
        self.complexity = measures.complexity
        self.parameters = measures.parameters
    }

    /// The worst of the three measures: what the function is ranked and coloured by.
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

    /// The type declared at `line` of `path`, `length` code lines long.
    public init(path: String, name: String, line: Int, length: Int) {
        self.path = path
        self.name = name
        self.line = line
        self.length = length
    }
}

/// What a language's function reader found in one file, summed.
public struct AuditFunctionTotals: Equatable, Sendable {
    public let count: Int
    public let complexity: Int

    /// The totals of a file; both are zero for a file with no function.
    public init(count: Int = 0, complexity: Int = 0) {
        self.count = count
        self.complexity = complexity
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

    /// A measured file. `functionTotals` is nil for a language with no function reader.
    public init(path: String, language: String, lines: Int, isTest: Bool, functionTotals: AuditFunctionTotals?) {
        self.path = path
        self.language = language
        self.lines = lines
        self.isTest = isTest
        self.hasFunctionReader = functionTotals != nil
        self.functions = functionTotals?.count ?? 0
        self.complexity = functionTotals?.complexity ?? 0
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
            let file = AuditFile(path: path, language: described.name, lines: lineCount, isTest: isTest, functionTotals: nil)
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
            let measures = AuditFunctionMeasures(
                length: codeLineCount(codeLines, from: symbol.startLine, to: symbol.endLine),
                complexity: 1 + decisions(stripped, from: symbol.startLine, to: symbol.endLine, language: language),
                parameters: parameterCount(of: symbol, stripped: stripped, language: language)
            )
            functions.append(AuditFunction(path: path, name: symbol.qualifiedName, line: symbol.startLine, measures: measures))
        }
        let types = symbols.filter { $0.kind == .type }.map {
            AuditType(path: path, name: $0.qualifiedName, line: $0.startLine,
                      length: codeLineCount(codeLines, from: $0.startLine, to: $0.endLine))
        }
        let totals = AuditFunctionTotals(count: functions.count, complexity: functions.reduce(0) { $0 + $1.complexity })
        let file = AuditFile(path: path, language: described.name, lines: lineCount, isTest: isTest, functionTotals: totals)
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

    static func text(_ lines: [String], from start: Int, to end: Int) -> String {
        guard start >= 1, start <= lines.count else { return "" }
        return lines[(start - 1)..<min(max(start, end), lines.count)].joined(separator: " ")
    }
}
