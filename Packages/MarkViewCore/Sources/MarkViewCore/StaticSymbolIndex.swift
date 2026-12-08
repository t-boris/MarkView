import Foundation


// MARK: - Language Detection

/// Source code language classification used by `StaticDependencyTracer`.
public enum StaticCodeLanguage: String, Equatable, Hashable, Sendable {
    case swift
    case javascript
    case typescript
    case python
    case go
    case rust
    case cFamily
    case other

    /// Infer the programming language from a project-relative file path.
    public static func detect(path: String) -> StaticCodeLanguage {
        let ext = URL(fileURLWithPath: path).pathExtension.lowercased()
        switch ext {
        case "swift":
            return .swift
        case "js", "mjs", "cjs", "jsx":
            return .javascript
        case "ts", "tsx", "mts", "cts":
            return .typescript
        case "py", "pyi":
            return .python
        case "go":
            return .go
        case "rs":
            return .rust
        case "java", "kt", "kts", "cs", "c", "cc", "cpp", "cxx", "h", "hh", "hpp", "hxx", "m", "mm":
            return .cFamily
        default:
            return .other
        }
    }

    /// True for languages where cross-file unqualified calls require explicit file imports (JS/TS, Python).
    public var isFileImportScoped: Bool {
        switch self {
        case .javascript, .typescript, .python:
            return true
        case .swift, .go, .rust, .cFamily, .other:
            return false
        }
    }

    var supportsNestedBlockComments: Bool {
        self == .swift || self == .rust
    }

    var usesHashLineComments: Bool {
        self == .python
    }

    var usesIndentationBlocks: Bool {
        self == .python
    }
}

// MARK: - Static Symbol & Edge Candidate Models

/// A statically extracted symbol declaration with exact 1-based line bounds.
public struct StaticSymbol: Equatable, Hashable, Sendable {
    public enum Kind: String, Equatable, Hashable, Sendable {
        case function
        case method
        case type
        case property
    }

    public let id: String
    public let name: String
    public let qualifiedName: String
    public let container: String?
    public let kind: Kind
    public let path: String
    public let startLine: Int
    public let endLine: Int
    public let signatureEndLine: Int
    let bodyStartColumn: Int
    let isDefaultExport: Bool

    public init(
        name: String,
        container: String?,
        kind: Kind,
        path: String,
        startLine: Int,
        endLine: Int,
        signatureEndLine: Int? = nil
    ) {
        self.init(
            name: name,
            container: container,
            kind: kind,
            path: path,
            startLine: startLine,
            endLine: endLine,
            signatureEndLine: signatureEndLine ?? startLine,
            bodyStartColumn: 0,
            isDefaultExport: false
        )
    }

    init(
        name: String,
        container: String?,
        kind: Kind,
        path: String,
        startLine: Int,
        endLine: Int,
        signatureEndLine: Int,
        bodyStartColumn: Int,
        isDefaultExport: Bool
    ) {
        let qualified = container.map { "\($0).\(name)" } ?? name
        self.id = "\(path):\(startLine):\(qualified)"
        self.name = name
        self.qualifiedName = qualified
        self.container = container
        self.kind = kind
        self.path = path
        self.startLine = startLine
        self.endLine = max(startLine, endLine)
        self.signatureEndLine = max(startLine, min(signatureEndLine, max(startLine, endLine)))
        self.bodyStartColumn = max(0, bodyStartColumn)
        self.isDefaultExport = isDefaultExport
    }
}

/// A syntactic call or reference candidate extracted from a specific source line.
public struct StaticEdgeCandidate: Equatable, Hashable, Sendable {
    public let line: Int
    public let receiver: String?
    public let receiverChain: [String]
    public let isMemberAccess: Bool
    public let targetName: String
    public let kind: StaticChainLink.LinkKind
    public let expression: String

    public init(
        line: Int,
        receiver: String?,
        receiverChain: [String] = [],
        isMemberAccess: Bool = false,
        targetName: String,
        kind: StaticChainLink.LinkKind,
        expression: String
    ) {
        self.line = line
        self.receiver = receiver
        self.receiverChain = receiverChain
        self.isMemberAccess = isMemberAccess
        self.targetName = targetName
        self.kind = kind
        self.expression = expression
    }
}

// MARK: - Parsed File Imports (Used strictly for scoping/resolution, never file-level edges)

struct ImportedSymbolBinding: Equatable, Hashable, Sendable {
    let targetPath: String
    let originalName: String?
    let isDefault: Bool
}

struct FileImports: Equatable, Sendable {
    /// Local identifier -> imported symbol binding (e.g., `import { a as b } from './x'`).
    let namedBindings: [String: ImportedSymbolBinding]
    /// Local module/namespace alias -> resolved target file path (e.g., `import * as ns from './x'`).
    let namespaceBindings: [String: String]
    /// 1-based line numbers belonging to import/require statements (skipped during call/reference extraction).
    let importLines: Set<Int>

    static let empty = FileImports(namedBindings: [:], namespaceBindings: [:], importLines: [])
}

// MARK: - Static Symbol Index

/// Whole-revision static symbol, import, and type-binding index built from file contents.
public struct StaticSymbolIndex: Sendable {
    public let allSymbols: [StaticSymbol]
    let symbolsByPath: [String: [StaticSymbol]]
    let symbolsByName: [String: [StaticSymbol]]
    let symbolsByID: [String: StaticSymbol]
    let typeNames: Set<String>
    let strippedLinesByPath: [String: [String]]
    let languagesByPath: [String: StaticCodeLanguage]
    let importsByPath: [String: FileImports]
    /// Container qualified/simple name -> property name -> inferred type name.
    let containerPropertyTypes: [String: [String: String]]

    public init(files: [String: RevisionFileContent]) {
        let sortedPaths = files.keys.sorted()
        let knownPaths = Set(sortedPaths)

        var all: [StaticSymbol] = []
        var byPath: [String: [StaticSymbol]] = [:]
        var byName: [String: [StaticSymbol]] = [:]
        var byID: [String: StaticSymbol] = [:]
        var types = Set<String>()
        var strippedByPath: [String: [String]] = [:]
        var langByPath: [String: StaticCodeLanguage] = [:]
        var impByPath: [String: FileImports] = [:]
        var containerProps: [String: [String: String]] = [:]

        for path in sortedPaths {
            guard let file = files[path] else { continue }
            let language = StaticCodeLanguage.detect(path: path)
            langByPath[path] = language

            let strippedLines = StaticDependencyTracer.stripCommentsAndStrings(file.text, language: language)
            strippedByPath[path] = strippedLines

            let commentStrippedLines = StaticDependencyTracer.stripCommentsOnly(file.text, language: language)
            let imports = StaticImportParser.parseImports(
                commentStrippedLines: commentStrippedLines,
                fromPath: path,
                language: language,
                knownPaths: knownPaths
            )
            impByPath[path] = imports

            let extracted = StaticSymbolExtractor.extractSymbols(
                strippedLines: strippedLines,
                path: path,
                language: language,
                importLines: imports.importLines
            )

            byPath[path] = extracted.symbols
            for sym in extracted.symbols {
                all.append(sym)
                byName[sym.name, default: []].append(sym)
                byID[sym.id] = sym
                if sym.kind == .type {
                    types.insert(sym.name)
                    types.insert(sym.qualifiedName)
                }
            }
            for (container, propMap) in extracted.containerPropertyTypes {
                var existing = containerProps[container] ?? [:]
                for (prop, typeName) in propMap where existing[prop] == nil {
                    existing[prop] = typeName
                }
                containerProps[container] = existing
            }
        }

        self.allSymbols = all
        self.symbolsByPath = byPath
        self.symbolsByName = byName
        self.symbolsByID = byID
        self.typeNames = types
        self.strippedLinesByPath = strippedByPath
        self.languagesByPath = langByPath
        self.importsByPath = impByPath
        self.containerPropertyTypes = containerProps
    }

    public func symbols(in path: String) -> [StaticSymbol] {
        symbolsByPath[path] ?? []
    }

    public func symbols(named name: String) -> [StaticSymbol] {
        symbolsByName[name] ?? []
    }

    public func strippedLines(for path: String) -> [String]? {
        strippedLinesByPath[path]
    }

    public func language(for path: String) -> StaticCodeLanguage {
        languagesByPath[path] ?? StaticCodeLanguage.detect(path: path)
    }

    /// Returns the innermost symbol enclosing `line` in `path` (preferring non-type members over enclosing types).
    public func innermostSymbol(in path: String, atLine line: Int) -> StaticSymbol? {
        let candidates = (symbolsByPath[path] ?? []).filter { $0.startLine <= line && line <= $0.endLine }
        guard !candidates.isEmpty else { return nil }
        let nonTypes = candidates.filter { $0.kind != .type }
        let pool = nonTypes.isEmpty ? candidates : nonTypes
        return pool.min { lhs, rhs in
            let lSpan = lhs.endLine - lhs.startLine
            let rSpan = rhs.endLine - rhs.startLine
            if lSpan != rSpan { return lSpan < rSpan }
            if lhs.startLine != rhs.startLine { return lhs.startLine > rhs.startLine }
            return lhs.qualifiedName < rhs.qualifiedName
        }
    }

    func propertyTypes(forContainer container: String?) -> [String: String] {
        guard let container else { return [:] }
        if let exact = containerPropertyTypes[container] {
            return exact
        }
        if let last = container.split(separator: ".").last.map(String.init),
           let short = containerPropertyTypes[last] {
            return short
        }
        return [:]
    }
}


// MARK: - Lightweight Lexer

struct StaticToken: Equatable {
    enum Kind: Equatable {
        case identifier(String)
        case dot          // . ?. !. :: ->
        case lparen       // (
        case rparen       // )
        case lbrace       // {
        case rbrace       // }
        case lbracket     // [
        case rbracket     // ]
        case langle       // <
        case rangle       // >
        case assign       // = (single)
        case colon        // : (single)
        case comma        // ,
        case question     // ?
        case arrow        // =>
        case semicolon    // ;
        case other
    }

    let kind: Kind
    let utf8Start: Int
    let utf8End: Int
}

enum StaticLexer {
    static func isIdentStart(_ byte: UInt8) -> Bool {
        (byte >= 0x41 && byte <= 0x5A) // A-Z
            || (byte >= 0x61 && byte <= 0x7A) // a-z
            || byte == 0x5F // _
            || byte == 0x24 // $
    }

    static func isIdentContinue(_ byte: UInt8) -> Bool {
        isIdentStart(byte) || (byte >= 0x30 && byte <= 0x39)
    }

    static func tokenize(line: String) -> [StaticToken] {
        let bytes = Array(line.utf8)
        let n = bytes.count
        var tokens: [StaticToken] = []
        var i = 0

        while i < n {
            let b = bytes[i]
            if b == 0x20 || b == 0x09 || b == 0x0D || b == 0x0A {
                i += 1
                continue
            }

            // Backtick-escaped Swift identifier like `default`
            if b == 0x60 {
                var j = i + 1
                while j < n && isIdentContinue(bytes[j]) { j += 1 }
                if j > i + 1 && j < n && bytes[j] == 0x60 {
                    let word = String(decoding: bytes[(i + 1)..<j], as: UTF8.self)
                    tokens.append(StaticToken(kind: .identifier(word), utf8Start: i, utf8End: j + 1))
                    i = j + 1
                    continue
                }
            }

            if isIdentStart(b) {
                var j = i + 1
                while j < n && isIdentContinue(bytes[j]) { j += 1 }
                let word = String(decoding: bytes[i..<j], as: UTF8.self)
                tokens.append(StaticToken(kind: .identifier(word), utf8Start: i, utf8End: j))
                i = j
                continue
            }

            // Numbers
            if b >= 0x30 && b <= 0x39 {
                var j = i + 1
                while j < n && ((bytes[j] >= 0x30 && bytes[j] <= 0x39) || bytes[j] == 0x5F || bytes[j] == 0x2E) {
                    j += 1
                }
                tokens.append(StaticToken(kind: .other, utf8Start: i, utf8End: j))
                i = j
                continue
            }

            switch b {
            case 0x2E: // .
                // Skip range operators `...` and `..<`
                if i + 1 < n && bytes[i + 1] == 0x2E {
                    let step = (i + 2 < n && (bytes[i + 2] == 0x2E || bytes[i + 2] == 0x3C)) ? 3 : 2
                    tokens.append(StaticToken(kind: .other, utf8Start: i, utf8End: i + step))
                    i += step
                } else {
                    tokens.append(StaticToken(kind: .dot, utf8Start: i, utf8End: i + 1))
                    i += 1
                }
            case 0x3F: // ?
                if i + 1 < n && bytes[i + 1] == 0x2E { // ?.
                    tokens.append(StaticToken(kind: .dot, utf8Start: i, utf8End: i + 2))
                    i += 2
                } else if i + 1 < n && bytes[i + 1] == 0x3F { // ??
                    tokens.append(StaticToken(kind: .other, utf8Start: i, utf8End: i + 2))
                    i += 2
                } else {
                    tokens.append(StaticToken(kind: .question, utf8Start: i, utf8End: i + 1))
                    i += 1
                }
            case 0x21: // !
                if i + 1 < n && bytes[i + 1] == 0x2E { // !.
                    tokens.append(StaticToken(kind: .dot, utf8Start: i, utf8End: i + 2))
                    i += 2
                } else if i + 1 < n && bytes[i + 1] == 0x3D { // !=
                    tokens.append(StaticToken(kind: .other, utf8Start: i, utf8End: i + 2))
                    i += 2
                } else {
                    tokens.append(StaticToken(kind: .other, utf8Start: i, utf8End: i + 1))
                    i += 1
                }
            case 0x3A: // :
                if i + 1 < n && bytes[i + 1] == 0x3A { // ::
                    tokens.append(StaticToken(kind: .dot, utf8Start: i, utf8End: i + 2))
                    i += 2
                } else if i + 1 < n && bytes[i + 1] == 0x3D { // := (Go short var decl)
                    tokens.append(StaticToken(kind: .assign, utf8Start: i, utf8End: i + 2))
                    i += 2
                } else {
                    tokens.append(StaticToken(kind: .colon, utf8Start: i, utf8End: i + 1))
                    i += 1
                }
            case 0x3D: // =
                if i + 1 < n && bytes[i + 1] == 0x3E { // =>
                    tokens.append(StaticToken(kind: .arrow, utf8Start: i, utf8End: i + 2))
                    i += 2
                } else if i + 1 < n && bytes[i + 1] == 0x3D { // == or ===
                    let step = (i + 2 < n && bytes[i + 2] == 0x3D) ? 3 : 2
                    tokens.append(StaticToken(kind: .other, utf8Start: i, utf8End: i + step))
                    i += step
                } else {
                    tokens.append(StaticToken(kind: .assign, utf8Start: i, utf8End: i + 1))
                    i += 1
                }
            case 0x2D: // -
                if i + 1 < n && bytes[i + 1] == 0x3E { // ->
                    tokens.append(StaticToken(kind: .other, utf8Start: i, utf8End: i + 2))
                    i += 2
                } else if i + 1 < n && bytes[i + 1] == 0x3D { // -=
                    tokens.append(StaticToken(kind: .other, utf8Start: i, utf8End: i + 2))
                    i += 2
                } else {
                    tokens.append(StaticToken(kind: .other, utf8Start: i, utf8End: i + 1))
                    i += 1
                }
            case 0x28: tokens.append(StaticToken(kind: .lparen, utf8Start: i, utf8End: i + 1)); i += 1
            case 0x29: tokens.append(StaticToken(kind: .rparen, utf8Start: i, utf8End: i + 1)); i += 1
            case 0x7B: tokens.append(StaticToken(kind: .lbrace, utf8Start: i, utf8End: i + 1)); i += 1
            case 0x7D: tokens.append(StaticToken(kind: .rbrace, utf8Start: i, utf8End: i + 1)); i += 1
            case 0x5B: tokens.append(StaticToken(kind: .lbracket, utf8Start: i, utf8End: i + 1)); i += 1
            case 0x5D: tokens.append(StaticToken(kind: .rbracket, utf8Start: i, utf8End: i + 1)); i += 1
            case 0x3C: // <
                if i + 1 < n && bytes[i + 1] == 0x3D {
                    tokens.append(StaticToken(kind: .other, utf8Start: i, utf8End: i + 2))
                    i += 2
                } else {
                    tokens.append(StaticToken(kind: .langle, utf8Start: i, utf8End: i + 1))
                    i += 1
                }
            case 0x3E: // >
                if i + 1 < n && bytes[i + 1] == 0x3D {
                    tokens.append(StaticToken(kind: .other, utf8Start: i, utf8End: i + 2))
                    i += 2
                } else {
                    tokens.append(StaticToken(kind: .rangle, utf8Start: i, utf8End: i + 1))
                    i += 1
                }
            case 0x2C: tokens.append(StaticToken(kind: .comma, utf8Start: i, utf8End: i + 1)); i += 1
            case 0x3B: tokens.append(StaticToken(kind: .semicolon, utf8Start: i, utf8End: i + 1)); i += 1
            default:
                // Multi-char compound assignment (+=, *=, /=, etc.)
                if (b == 0x2B || b == 0x2A || b == 0x2F || b == 0x25 || b == 0x26 || b == 0x7C || b == 0x5E)
                    && i + 1 < n && bytes[i + 1] == 0x3D {
                    tokens.append(StaticToken(kind: .other, utf8Start: i, utf8End: i + 2))
                    i += 2
                } else {
                    tokens.append(StaticToken(kind: .other, utf8Start: i, utf8End: i + 1))
                    i += 1
                }
            }
        }
        return tokens
    }
}

// MARK: - Import Parser (JS/TS and Python)

enum StaticImportParser {
    static func parseImports(
        commentStrippedLines: [String],
        fromPath: String,
        language: StaticCodeLanguage,
        knownPaths: Set<String>
    ) -> FileImports {
        switch language {
        case .javascript, .typescript:
            return parseJSTSImports(lines: commentStrippedLines, fromPath: fromPath, knownPaths: knownPaths)
        case .python:
            return parsePythonImports(lines: commentStrippedLines, fromPath: fromPath, knownPaths: knownPaths)
        default:
            return .empty
        }
    }

    // MARK: JS / TS Imports

    private static func parseJSTSImports(
        lines: [String],
        fromPath: String,
        knownPaths: Set<String>
    ) -> FileImports {
        var namedBindings: [String: ImportedSymbolBinding] = [:]
        var namespaceBindings: [String: String] = [:]
        var importLines = Set<Int>()

        var i = 0
        while i < lines.count {
            let trimmed = lines[i].trimmingCharacters(in: .whitespaces)
            if trimmed.isEmpty {
                i += 1
                continue
            }

            // ES import: `import ... from '...'` or side-effect `import '...'`
            if trimmed.hasPrefix("import ") || trimmed.hasPrefix("import{") || trimmed.hasPrefix("import\"") || trimmed.hasPrefix("import'") {
                var statement = trimmed
                let startIdx = i
                var endIdx = i
                let maxImportEnd = min(lines.count - 1, startIdx + 30)
                while endIdx < maxImportEnd && !statementContainsQuotePair(statement) {
                    let peek = lines[endIdx + 1].trimmingCharacters(in: .whitespaces)
                    if peek.hasPrefix("function ") || peek.hasPrefix("class ") || peek.hasPrefix("export ") {
                        break
                    }
                    endIdx += 1
                    statement += " " + peek
                    if statement.contains(";") { break }
                }
                for ln in (startIdx + 1)...(endIdx + 1) {
                    importLines.insert(ln)
                }

                if let fromRange = findESImportFromRange(in: statement),
                   let specifier = firstQuotedString(in: String(statement[fromRange.upperBound...])),
                   let resolved = resolveJSTSPath(specifier: specifier, fromPath: fromPath, knownPaths: knownPaths) {
                    var clause = String(statement[statement.startIndex..<fromRange.lowerBound])
                    if clause.hasPrefix("import") {
                        clause = String(clause.dropFirst("import".count)).trimmingCharacters(in: .whitespaces)
                    }
                    if clause.hasPrefix("type ") {
                        clause = String(clause.dropFirst("type ".count)).trimmingCharacters(in: .whitespaces)
                    }
                    parseESImportClause(
                        clause: clause,
                        targetPath: resolved,
                        namedBindings: &namedBindings,
                        namespaceBindings: &namespaceBindings
                    )
                    // Note: Side-effect `import './b.js'` has no `from` clause -> adds NO bindings!
                }

                i = endIdx + 1
                continue
            }

            // CommonJS require: `const { a, b: c } = require('./x')` or `const x = require('./x')`
            if (trimmed.hasPrefix("const ") || trimmed.hasPrefix("let ") || trimmed.hasPrefix("var "))
                && trimmed.contains("require(") {
                var statement = trimmed
                let startIdx = i
                var endIdx = i
                while endIdx + 1 < lines.count && !statement.contains(")") {
                    endIdx += 1
                    statement += " " + lines[endIdx].trimmingCharacters(in: .whitespaces)
                }
                for ln in (startIdx + 1)...(endIdx + 1) {
                    importLines.insert(ln)
                }
                if let specifier = extractRequireSpecifier(statement),
                   let resolved = resolveJSTSPath(specifier: specifier, fromPath: fromPath, knownPaths: knownPaths),
                   let eqIdx = statement.firstIndex(of: "=") {
                    let lhsRaw = String(statement[statement.startIndex..<eqIdx]).trimmingCharacters(in: .whitespaces)
                    let lhs = stripLeadingKeyword(lhsRaw, keywords: ["const", "let", "var"])
                    if lhs.hasPrefix("{"), let closeBrace = lhs.lastIndex(of: "}") {
                        let inner = String(lhs[lhs.index(after: lhs.startIndex)..<closeBrace])
                        for part in inner.split(separator: ",") {
                            let item = part.trimmingCharacters(in: .whitespaces)
                            guard !item.isEmpty else { continue }
                            if let colon = item.firstIndex(of: ":") {
                                let orig = String(item[item.startIndex..<colon]).trimmingCharacters(in: .whitespaces)
                                let alias = String(item[item.index(after: colon)...]).trimmingCharacters(in: .whitespaces)
                                if isValidIdentifier(orig) && isValidIdentifier(alias) {
                                    namedBindings[alias] = ImportedSymbolBinding(
                                        targetPath: resolved,
                                        originalName: orig,
                                        isDefault: false
                                    )
                                }
                            } else if isValidIdentifier(item) {
                                namedBindings[item] = ImportedSymbolBinding(
                                    targetPath: resolved,
                                    originalName: item,
                                    isDefault: false
                                )
                            }
                        }
                    } else if isValidIdentifier(lhs) {
                        namespaceBindings[lhs] = resolved
                        namedBindings[lhs] = ImportedSymbolBinding(
                            targetPath: resolved,
                            originalName: nil,
                            isDefault: true
                        )
                    }
                }
                i = endIdx + 1
                continue
            }

            i += 1
        }

        return FileImports(
            namedBindings: namedBindings,
            namespaceBindings: namespaceBindings,
            importLines: importLines
        )
    }

    private static func parseESImportClause(
        clause: String,
        targetPath: String,
        namedBindings: inout [String: ImportedSymbolBinding],
        namespaceBindings: inout [String: String]
    ) {
        var remaining = clause.trimmingCharacters(in: .whitespaces)
        guard !remaining.isEmpty else { return }

        // Named block `{ a, b as c }`
        if let openBrace = remaining.firstIndex(of: "{"),
           let closeBrace = remaining.lastIndex(of: "}"),
           openBrace < closeBrace {
            let inner = String(remaining[remaining.index(after: openBrace)..<closeBrace])
            for rawPart in inner.split(separator: ",") {
                var item = rawPart.trimmingCharacters(in: .whitespaces)
                if item.hasPrefix("type ") {
                    item = String(item.dropFirst("type ".count)).trimmingCharacters(in: .whitespaces)
                }
                guard !item.isEmpty else { continue }
                let pieces = item.components(separatedBy: " as ").map { $0.trimmingCharacters(in: .whitespaces) }
                if pieces.count == 2 && isValidIdentifier(pieces[0]) && isValidIdentifier(pieces[1]) {
                    namedBindings[pieces[1]] = ImportedSymbolBinding(
                        targetPath: targetPath,
                        originalName: pieces[0],
                        isDefault: pieces[0] == "default"
                    )
                } else if isValidIdentifier(item) {
                    namedBindings[item] = ImportedSymbolBinding(
                        targetPath: targetPath,
                        originalName: item,
                        isDefault: false
                    )
                }
            }
            remaining = String(remaining[remaining.startIndex..<openBrace])
                .trimmingCharacters(in: CharacterSet(charactersIn: " \t,"))
        }

        // Namespace import `* as ns`
        if let starRange = remaining.range(of: "* as ") {
            let alias = String(remaining[starRange.upperBound...])
                .trimmingCharacters(in: CharacterSet(charactersIn: " \t,"))
            if isValidIdentifier(alias) {
                namespaceBindings[alias] = targetPath
            }
            remaining = String(remaining[remaining.startIndex..<starRange.lowerBound])
                .trimmingCharacters(in: CharacterSet(charactersIn: " \t,"))
        }

        // Default import identifier
        if isValidIdentifier(remaining) {
            namedBindings[remaining] = ImportedSymbolBinding(
                targetPath: targetPath,
                originalName: nil,
                isDefault: true
            )
        }
    }

    private static func statementContainsQuotePair(_ text: String) -> Bool {
        let singleCount = text.filter { $0 == "'" }.count
        let doubleCount = text.filter { $0 == "\"" }.count
        return singleCount >= 2 || doubleCount >= 2
    }

    private static func findESImportFromRange(in statement: String) -> Range<String.Index>? {
        if let r = statement.range(of: " from ") { return r }
        if let r = statement.range(of: "}from ") {
            return statement.index(after: r.lowerBound)..<r.upperBound
        }
        return nil
    }

    private static func extractRequireSpecifier(_ statement: String) -> String? {
        guard let reqRange = statement.range(of: "require(") else { return nil }
        let tail = String(statement[reqRange.upperBound...])
        return firstQuotedString(in: tail)
    }

    private static func firstQuotedString(in text: String) -> String? {
        let chars = Array(text)
        var i = 0
        while i < chars.count {
            let ch = chars[i]
            if ch == "'" || ch == "\"" {
                var j = i + 1
                while j < chars.count && chars[j] != ch {
                    j += 1
                }
                if j < chars.count {
                    return String(chars[(i + 1)..<j])
                }
            }
            i += 1
        }
        return nil
    }

    private static func resolveJSTSPath(
        specifier: String,
        fromPath: String,
        knownPaths: Set<String>
    ) -> String? {
        let normalizedBase: String
        if specifier.hasPrefix("./") || specifier.hasPrefix("../") {
            let dir = directoryName(of: fromPath)
            normalizedBase = normalizePOSIXPath(dir.isEmpty ? specifier : "\(dir)/\(specifier)")
        } else if knownPaths.contains(specifier) {
            return specifier
        } else {
            return nil
        }

        if knownPaths.contains(normalizedBase) {
            return normalizedBase
        }

        let extensions = [".ts", ".tsx", ".js", ".jsx", ".mjs", ".cjs", ".mts", ".cts"]

        // TypeScript ESM imports often write './helper.js' for 'helper.ts'
        for jsExt in [".js", ".mjs", ".cjs", ".jsx"] where normalizedBase.hasSuffix(jsExt) {
            let stem = String(normalizedBase.dropLast(jsExt.count))
            for ext in extensions {
                let candidate = stem + ext
                if knownPaths.contains(candidate) { return candidate }
            }
        }

        for ext in extensions {
            let candidate = normalizedBase + ext
            if knownPaths.contains(candidate) { return candidate }
        }

        for ext in extensions {
            let candidate = normalizedBase + "/index" + ext
            if knownPaths.contains(candidate) { return candidate }
        }

        return nil
    }

    // MARK: Python Imports

    private static func parsePythonImports(
        lines: [String],
        fromPath: String,
        knownPaths: Set<String>
    ) -> FileImports {
        var namedBindings: [String: ImportedSymbolBinding] = [:]
        var namespaceBindings: [String: String] = [:]
        var importLines = Set<Int>()

        var i = 0
        while i < lines.count {
            let trimmed = lines[i].trimmingCharacters(in: .whitespaces)
            if trimmed.hasPrefix("from ") && trimmed.contains(" import ") {
                var statement = trimmed
                let startIdx = i
                var endIdx = i
                var parenDepth = parenDelta(statement)
                while endIdx + 1 < lines.count && (parenDepth > 0 || statement.hasSuffix("\\")) {
                    if statement.hasSuffix("\\") {
                        statement = String(statement.dropLast())
                    }
                    endIdx += 1
                    let next = lines[endIdx].trimmingCharacters(in: .whitespaces)
                    statement += " " + next
                    parenDepth += parenDelta(next)
                }
                for ln in (startIdx + 1)...(endIdx + 1) {
                    importLines.insert(ln)
                }

                if let importRange = statement.range(of: " import ") {
                    let moduleSpec = String(statement[statement.index(statement.startIndex, offsetBy: 5)..<importRange.lowerBound])
                        .trimmingCharacters(in: .whitespaces)
                    let namesPart = String(statement[importRange.upperBound...])
                        .replacingOccurrences(of: "(", with: "")
                        .replacingOccurrences(of: ")", with: "")
                    let resolvedModule = resolvePythonModule(moduleSpec: moduleSpec, fromPath: fromPath, knownPaths: knownPaths)

                    for rawItem in namesPart.split(separator: ",") {
                        let item = rawItem.trimmingCharacters(in: .whitespaces)
                        guard !item.isEmpty, item != "*" else { continue }
                        let pieces = item.components(separatedBy: " as ").map { $0.trimmingCharacters(in: .whitespaces) }
                        let origName = pieces[0]
                        let localName = pieces.count == 2 ? pieces[1] : origName
                        guard isValidIdentifier(origName), isValidIdentifier(localName) else { continue }

                        // Check if `from pkg import submod` refers to a submodule file `pkg/submod.py`.
                        let subSpec = moduleSpec.hasSuffix(".") ? "\(moduleSpec)\(origName)" : "\(moduleSpec).\(origName)"
                        if let subPath = resolvePythonModule(moduleSpec: subSpec, fromPath: fromPath, knownPaths: knownPaths) {
                            namespaceBindings[localName] = subPath
                        } else if let resolvedModule {
                            namedBindings[localName] = ImportedSymbolBinding(
                                targetPath: resolvedModule,
                                originalName: origName,
                                isDefault: false
                            )
                        }
                    }
                }
                i = endIdx + 1
                continue
            }

            if trimmed.hasPrefix("import ") {
                importLines.insert(i + 1)
                let rest = String(trimmed.dropFirst("import ".count))
                for rawItem in rest.split(separator: ",") {
                    let item = rawItem.trimmingCharacters(in: .whitespaces)
                    guard !item.isEmpty else { continue }
                    let pieces = item.components(separatedBy: " as ").map { $0.trimmingCharacters(in: .whitespaces) }
                    let moduleSpec = pieces[0]
                    let alias = pieces.count == 2 ? pieces[1] : moduleSpec
                    if let resolved = resolvePythonModule(moduleSpec: moduleSpec, fromPath: fromPath, knownPaths: knownPaths) {
                        namespaceBindings[alias] = resolved
                    }
                }
                i += 1
                continue
            }

            i += 1
        }

        return FileImports(
            namedBindings: namedBindings,
            namespaceBindings: namespaceBindings,
            importLines: importLines
        )
    }

    private static func resolvePythonModule(
        moduleSpec: String,
        fromPath: String,
        knownPaths: Set<String>
    ) -> String? {
        var dotCount = 0
        for ch in moduleSpec {
            if ch == "." { dotCount += 1 } else { break }
        }
        let remainder = String(moduleSpec.dropFirst(dotCount))
        let relModulePath = remainder.replacingOccurrences(of: ".", with: "/")

        var candidateBases: [String] = []
        if dotCount > 0 {
            var dirParts = directoryName(of: fromPath).split(separator: "/").map(String.init)
            let pops = max(0, dotCount - 1)
            if pops <= dirParts.count {
                dirParts.removeLast(pops)
            } else {
                dirParts.removeAll()
            }
            let prefix = dirParts.joined(separator: "/")
            let combined = relModulePath.isEmpty ? prefix : (prefix.isEmpty ? relModulePath : "\(prefix)/\(relModulePath)")
            if !combined.isEmpty { candidateBases.append(combined) }
        } else if !relModulePath.isEmpty {
            let dir = directoryName(of: fromPath)
            if !dir.isEmpty {
                candidateBases.append("\(dir)/\(relModulePath)")
            }
            candidateBases.append(relModulePath)
        }

        for base in candidateBases {
            if knownPaths.contains("\(base).py") { return "\(base).py" }
            if knownPaths.contains("\(base)/__init__.py") { return "\(base)/__init__.py" }
        }

        // Unique path suffix fallback (e.g., `src/utils.py` imported as `from utils import ...`)
        if dotCount == 0 && !relModulePath.isEmpty {
            let fileSuffix = "/\(relModulePath).py"
            let initSuffix = "/\(relModulePath)/__init__.py"
            let matches = knownPaths.filter { $0.hasSuffix(fileSuffix) || $0.hasSuffix(initSuffix) }
            if matches.count == 1, let only = matches.first {
                return only
            }
        }
        return nil
    }

    private static func parenDelta(_ line: String) -> Int {
        var delta = 0
        for ch in line {
            if ch == "(" { delta += 1 } else if ch == ")" { delta -= 1 }
        }
        return delta
    }

    private static func directoryName(of path: String) -> String {
        guard let slash = path.lastIndex(of: "/") else { return "" }
        return String(path[path.startIndex..<slash])
    }

    private static func normalizePOSIXPath(_ path: String) -> String {
        var stack: [String] = []
        for part in path.split(separator: "/") {
            let s = String(part)
            if s.isEmpty || s == "." { continue }
            if s == ".." {
                if !stack.isEmpty { stack.removeLast() }
            } else {
                stack.append(s)
            }
        }
        return stack.joined(separator: "/")
    }

    private static func stripLeadingKeyword(_ text: String, keywords: [String]) -> String {
        for kw in keywords where text.hasPrefix(kw + " ") {
            return String(text.dropFirst(kw.count + 1)).trimmingCharacters(in: .whitespaces)
        }
        return text
    }

    private static func isValidIdentifier(_ text: String) -> Bool {
        let bytes = Array(text.utf8)
        guard let first = bytes.first, StaticLexer.isIdentStart(first) else { return false }
        return bytes.dropFirst().allSatisfy { StaticLexer.isIdentContinue($0) }
    }
}

