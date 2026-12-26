import Foundation

/// A file's transient lexical analysis, shared by declaration, call and audit readers.
struct SourceFileSyntax {
    let language: StaticCodeLanguage
    let stripped: [String]
    let codeLines: [String]
    let imports: Set<Int>
    let symbols: [StaticSymbol]
    let propertyTypes: [String: [String: String]]

    init(path: String, text: String) {
        language = StaticCodeLanguage.detect(path: path)
        stripped = StaticDependencyTracer.stripCommentsAndStrings(text, language: language)
        codeLines = StaticDependencyTracer.stripCommentsOnly(text, language: language)
        imports = StaticImportParser.parseImports(
            commentStrippedLines: codeLines, fromPath: path, language: language, knownPaths: []
        ).importLines
        let extracted = StaticSymbolExtractor.extractSymbols(
            strippedLines: stripped, path: path, language: language, importLines: imports
        )
        symbols = extracted.symbols
        propertyTypes = extracted.containerPropertyTypes
    }
}

struct IndexedSourceFile: Codable, Sendable {
    let symbols: [StaticSymbol]
    let typeNames: SourceTypeNames?
    let audit: AuditFileMeasurement?
    let calls: [IndexedCallSite]
    let package: IndexedPackageDeclaration?
    let functions: [OrganismExtractedFunction]
    let supertypes: [String: [String]]
    let propertyTypes: [String: [String: String]]
    let isProgramEntry: Bool
    let callbacks: [String: [String]]
    /// The file imports a test framework: what it calls is checked by a test.
    let isTest: Bool
    /// The layer the code itself shows: what most of its lines touch, or nil when they touch nothing.
    let layerRole: String?
    /// The database objects the file's SQL names.
    let tables: [SourceTableUse]
    private static let testLibraries = ["node:test", "bun:test", "vitest", "@jest/globals", "@playwright/test"]

    init(path: String, text: String) {
        let language = OrganismModelBuilder.detectLanguage(for: path)
        guard !SourceSQL.isSQL(path) else {
            // A schema has no calls or callbacks: its declarations and the tables its statements name are all it says.
            let schema = SourceSQL.read(path: path, text: text)
            symbols = schema.symbols
            tables = schema.uses
            (typeNames, calls, package, functions, supertypes, propertyTypes) = (nil, [], nil, [], [:], [:])
            (isProgramEntry, callbacks, isTest, layerRole) = (false, [:], false, "data")
            audit = CodeAudit.measure(path: path, text: text)
            return
        }
        let syntax = SourceFileSyntax(path: path, text: text)
        tables = SourceSQL.queries(lines: syntax.codeLines)
        symbols = syntax.symbols
        propertyTypes = syntax.propertyTypes
        supertypes = SourceSupertypes.read(lines: syntax.stripped, symbols: syntax.symbols, language: syntax.language)
        callbacks = SourceEffects.callbacks(lines: syntax.stripped, symbols: syntax.symbols)
        isProgramEntry = syntax.symbols.contains { $0.kind == .function && $0.container == nil && $0.name == "main" }
            || syntax.stripped.contains { $0.trimmingCharacters(in: .whitespaces) == "@main" }
        isTest = syntax.stripped.contains { line in
            let trimmed = line.trimmingCharacters(in: .whitespaces)
            return trimmed.hasPrefix("import XCTest") || trimmed.hasPrefix("import Testing") || trimmed.hasPrefix("@testable import")
                || trimmed.hasPrefix("import pytest") || trimmed.hasPrefix("import unittest") || trimmed.hasPrefix("import org.junit")
        } || syntax.codeLines.contains { line in
            line.contains("\"testing\"") && language == "go"
                || Self.testLibraries.contains { line.contains("'\($0)'") || line.contains("\"\($0)\"") }
        }
        typeNames = SourceTypeNames.languages.contains(language) ? SourceTypeNames(lines: syntax.stripped, language: language) : nil
        layerRole = SourceEffects.layer(lines: syntax.stripped)
        calls = syntax.callSites()
        let lines = RevisionFileContent.normalizedLines(text)
        package = IndexedPackageDeclaration(path: path, language: language, lines: syntax.stripped)
        let source = OrganismSourceFile(path: path, language: language, rawLines: lines)
        functions = OrganismFunctionExtractor.functions(in: source, symbols: syntax.symbols)
        if let known = AuditLanguage.describe(path: path), known.hasFunctionReader {
            let lineCount = text.utf8.reduce(0) { $1 == 0x0A ? $0 + 1 : $0 } + (text.isEmpty || text.hasSuffix("\n") ? 0 : 1)
            audit = CodeAudit.measured(path: path, languageName: known.name, lines: lineCount,
                                       isTest: OrganismAnatomyAnalyzer.isTestPath(path), syntax: syntax)
        } else {
            audit = CodeAudit.measure(path: path, text: text)
        }
    }
}

struct IndexedPackageDeclaration: Codable, Equatable, Sendable {
    let name: String
    let site: OrganismSourceLocation
    private static let goPackage = OrganismRegex.compile(#"^\s*package[ \t]+([\p{L}_][\p{L}\p{Nd}_]*)\s*(?:;|$)"#)

    init?(path: String, language: String, lines: [String]) {
        guard language == "go", let regex = Self.goPackage,
              let first = lines.enumerated().first(where: { !$0.element.trimmingCharacters(in: .whitespaces).isEmpty }),
              let name = OrganismRegex.firstGroup(regex, in: first.element), name != "_" else { return nil }
        self.name = name
        site = .init(filePath: path, line: first.offset + 1)
    }
}

struct IndexedCallSite: Codable, Sendable {
    let caller: String
    let name: String
    let receiver: String?
    let line: Int
}

private extension SourceFileSyntax {
    private static let component = try? NSRegularExpression(pattern: #"(?<![\w$)\]])<([A-Z][A-Za-z0-9_$]*)(?=[\s/>]|$)"#)

    static func renderedComponents(in line: String) -> [String] {
        (component?.matches(in: line, range: NSRange(line.startIndex..., in: line)) ?? []).compactMap {
            Range($0.range(at: 1), in: line).map { String(line[$0]) }
        }
    }

    func callSites() -> [IndexedCallSite] {
        var filter = StaticCandidateFilter(skippedLines: imports)
        let callables = symbols.filter {
            $0.kind == .function || $0.kind == .method || ($0.kind == .property && $0.endLine > $0.signatureEndLine)
        }
        for symbol in symbols {
            for line in symbol.startLine..<symbol.signatureEndLine {
                filter.skippedLines.insert(line)
            }
            if symbol.bodyStartColumn > 0 { filter.maskedSignaturePrefixes[symbol.signatureEndLine] = symbol.bodyStartColumn }
            else { filter.skippedLines.insert(symbol.signatureEndLine) }
        }
        var calls: [IndexedCallSite] = []
        for symbol in callables {
            let candidates = StaticDependencyTracer.extractEdgeCandidates(
                strippedLines: stripped, language: language, lineRange: symbol.signatureEndLine...symbol.endLine, filter: filter
            )
            let bindings = StaticLocalBindingExtractor.extract(
                strippedLines: stripped, language: language, scopeRange: symbol.startLine...symbol.endLine,
                signatureRange: symbol.startLine...symbol.signatureEndLine, containerProperties: [:]
            ).localDeclaredNames
            for candidate in candidates where candidate.kind == .call {
                guard !bindings.contains(candidate.receiver ?? candidate.targetName) else { continue }
                guard !callables.contains(where: {
                    $0.id != symbol.id && $0.startLine > symbol.startLine && $0.endLine <= symbol.endLine
                        && ($0.startLine...$0.endLine).contains(candidate.line)
                }) else { continue }
                guard !candidate.isMemberAccess || candidate.receiverChain.count == 1 else { continue }
                calls.append(.init(caller: symbol.id, name: candidate.targetName, receiver: candidate.receiver, line: candidate.line))
            }
            // Rendering a component is how one React function calls another.
            if language == .javascript || language == .typescript {
                let lines = stripped[max(0, symbol.signatureEndLine - 1)..<min(stripped.count, symbol.endLine)]
                for (offset, line) in lines.enumerated() where line.contains("<") {
                    for name in Set(Self.renderedComponents(in: line)) where !bindings.contains(name) {
                        calls.append(.init(caller: symbol.id, name: name, receiver: nil,
                                           line: max(1, symbol.signatureEndLine) + offset))
                    }
                }
            }
        }
        return calls
    }
}
