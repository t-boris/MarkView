import Foundation

/// Brace-delimited symbol extraction (Swift, JS, TS, Go, Rust, C-family and others).
struct StaticBraceSymbolScanner {
    /// A declaration found on some line, not yet turned into a symbol.
    private struct Header {
        let declaration: StaticDeclaration
        let container: String?
        let startLine: Int
    }

    /// A multi-line header waiting for its `{`, or a signature without a body (a protocol method).
    private struct Pending {
        let header: Header
        let depth: Int
        var parenBalance = 0
    }

    /// Bracket state while one line's braces are read.
    private struct LineState {
        let number: Int
        var opening: Header?
        var parens: Int
        var brackets = 0
    }

    private let strippedLines: [String]
    private let language: StaticCodeLanguage
    private let importLines: Set<Int>
    private var table: StaticSymbolTable
    private var braceDepth = 0
    private var pending: Pending?
    private var lastNonEmptyLine = 0

    init(strippedLines: [String], path: String, language: StaticCodeLanguage, importLines: Set<Int>) {
        self.strippedLines = strippedLines
        self.language = language
        self.importLines = importLines
        self.table = StaticSymbolTable(path: path)
    }

    mutating func scan() -> SymbolExtractionResult {
        for index in 0..<strippedLines.count {
            let line = strippedLines[index]
            if line.trimmingCharacters(in: .whitespaces).isEmpty { continue }
            scanLine(line, number: index + 1)
            lastNonEmptyLine = index + 1
        }
        finalizePendingWithoutBody()
        return table.finish(endLine: max(lastNonEmptyLine, 1))
    }

    private mutating func scanLine(_ line: String, number: Int) {
        // `this.prop = new Type()` / `self.prop = Type()` inside constructors and methods.
        table.recordSelfPropertyBinding(line: line)
        markDefaultExport(line: line, number: number)
        let opening = declare(line: line, number: number)
        scanBraces(line, state: LineState(
            number: number,
            opening: opening,
            parens: opening != nil ? 0 : (pending?.parenBalance ?? 0)
        ))
    }

    /// JS/TS `export default SymbolName` or `module.exports = SymbolName`.
    private mutating func markDefaultExport(line: String, number: Int) {
        guard language == .javascript || language == .typescript,
              braceDepth == 0, !importLines.contains(number) else { return }
        let tokens = StaticLexer.tokenize(line: line)
        if let name = StaticScriptDeclarations.defaultExportReference(tokens: tokens) {
            table.markDefaultExport(named: name)
        }
    }

    /// Handles a declaration starting on this line, outside callable bodies, parameter lists and imports.
    /// Returns it when its `{` is on this line.
    private mutating func declare(line: String, number: Int) -> Header? {
        let insidePendingParameters = (pending?.parenBalance ?? 0) > 0
        guard !importLines.contains(number), !table.isInsideCallable, !insidePendingParameters else { return nil }
        let tokens = StaticLexer.tokenize(line: line)
        let currentContainer = table.containerName
        guard let declaration = detect(tokens: tokens, line: line, container: currentContainer) else { return nil }
        // A signature-only declaration still waiting is stale once another one starts.
        finalizePendingWithoutBody()
        let header = Header(
            declaration: declaration,
            container: declaration.explicitContainer ?? currentContainer,
            startLine: number
        )
        recordPropertyType(header, tokens: tokens)

        if StaticDeclarationSyntax.topLevelOpenBraceColumn(in: line) != nil {
            return header
        }
        if declaration.requiresBraceBody {
            // The parameter balance starts at 0: the brace scan below counts this line's parentheses.
            pending = Pending(header: header, depth: braceDepth)
        } else {
            addExpression(header, line: line)
        }
        return nil
    }

    private func detect(tokens: [StaticToken], line: String, container: String?) -> StaticDeclaration? {
        guard !tokens.isEmpty else { return nil }
        switch language {
        case .swift:
            return StaticSwiftDeclarations.detect(tokens: tokens, line: line, container: container)
        case .javascript, .typescript:
            return StaticScriptDeclarations.detect(tokens: tokens, line: line, container: container)
        case .go:
            return StaticGoDeclarations.detect(tokens: tokens, line: line)
        case .rust:
            return StaticRustDeclarations.detect(tokens: tokens, line: line, container: container)
        case .cFamily, .other:
            return StaticCFamilyDeclarations.detect(tokens: tokens, line: line, container: container)
        case .python:
            return nil
        }
    }

    private mutating func recordPropertyType(_ header: Header, tokens: [StaticToken]) {
        guard header.declaration.kind == .property, let container = header.container else { return }
        let name = header.declaration.name
        if let type = StaticLocalBindingExtractor.inferPropertyTypeFromTokens(
            tokens: tokens, propertyName: name, language: language
        ) {
            table.containerPropertyTypes[container, default: [:]][name] = type
        }
    }

    /// A single-line or multi-line stored property or expression-bodied arrow function.
    private mutating func addExpression(_ header: Header, line: String) {
        let declaration = header.declaration
        table.add(StaticSymbolTable.Entry(
            name: declaration.name,
            container: header.container,
            kind: declaration.kind,
            startLine: header.startLine,
            endLine: StaticDeclarationSyntax.expressionEndLine(
                strippedLines: strippedLines, startIndex: header.startLine - 1),
            signatureEndLine: header.startLine,
            bodyStartColumn: declaration.expressionBodyStartColumn ?? line.utf8.count,
            isDefaultExport: declaration.isDefaultExport
        ))
    }

    /// Follows every bracket of the line to keep the depth exact and to open and close scopes.
    private mutating func scanBraces(_ line: String, state: LineState) {
        var state = state
        for (column, byte) in line.utf8.enumerated() {
            switch byte {
            case 0x28: state.parens += 1
            case 0x29: state.parens = max(0, state.parens - 1)
            case 0x5B: state.brackets += 1
            case 0x5D: state.brackets = max(0, state.brackets - 1)
            case 0x7B: openBrace(column: column, state: &state)
            case 0x7D: closeBrace(number: state.number)
            default: break
            }
        }
        pending?.parenBalance = state.parens
    }

    private mutating func openBrace(column: Int, state: inout LineState) {
        braceDepth += 1
        guard state.parens == 0, state.brackets == 0 else { return }
        if let header = state.opening {
            open(header, openLine: state.number, braceColumn: column)
            state.opening = nil
        } else if let waiting = pending, braceDepth - 1 == waiting.depth {
            open(waiting.header, openLine: state.number, braceColumn: column)
            pending = nil
        }
    }

    private mutating func closeBrace(number: Int) {
        braceDepth = max(0, braceDepth - 1)
        if let waiting = pending, braceDepth < waiting.depth {
            finalizePendingWithoutBody()
        }
        let depth = braceDepth
        table.closeScopes(endLine: number) { $0.level > depth }
    }

    /// Opens the scope of a declaration whose body starts at the brace just read.
    private mutating func open(_ header: Header, openLine: Int, braceColumn: Int) {
        let declaration = header.declaration
        if declaration.isExtension {
            let name = declaration.explicitContainer ?? declaration.name
            table.openScope(.typeContainer(name: name, symbolIndex: nil), level: braceDepth)
            return
        }
        let symbolIndex = table.add(StaticSymbolTable.Entry(
            name: declaration.name,
            container: header.container,
            kind: declaration.kind,
            startLine: header.startLine,
            endLine: openLine,
            signatureEndLine: openLine,
            bodyStartColumn: declaration.expressionBodyStartColumn ?? (braceColumn + 1),
            isDefaultExport: declaration.isDefaultExport
        ))
        let scope: StaticSymbolTable.Scope.Kind = declaration.isTypeContainer
            ? .typeContainer(name: declaration.name, symbolIndex: symbolIndex)
            : .callable(symbolIndex: symbolIndex)
        table.openScope(scope, level: braceDepth)
    }

    private mutating func finalizePendingWithoutBody() {
        guard let header = pending?.header else { return }
        pending = nil
        let declaration = header.declaration
        guard !declaration.isExtension else { return }
        let end = max(header.startLine, max(lastNonEmptyLine, 1))
        table.add(StaticSymbolTable.Entry(
            name: declaration.name,
            container: header.container,
            kind: declaration.kind,
            startLine: header.startLine,
            endLine: end,
            signatureEndLine: end,
            bodyStartColumn: 0,
            isDefaultExport: declaration.isDefaultExport
        ))
    }
}
