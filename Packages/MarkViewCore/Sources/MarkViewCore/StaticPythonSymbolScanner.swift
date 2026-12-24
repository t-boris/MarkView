import Foundation

/// Indentation-based symbol extraction for Python.
struct StaticPythonSymbolScanner {
    /// A `def` or `class` header, which may continue over several lines before its `:`.
    private struct Header {
        let name: String
        let container: String?
        let kind: StaticSymbol.Kind
        let startLine: Int
        let indent: Int
        var parenBalance = 0

        var isTypeContainer: Bool { kind == .type }
    }

    private let strippedLines: [String]
    private let importLines: Set<Int>
    private var table: StaticSymbolTable
    private var pendingHeader: Header?
    private var parenBalance = 0
    private var lastNonEmptyLine = 0

    init(strippedLines: [String], path: String, importLines: Set<Int>) {
        self.strippedLines = strippedLines
        self.importLines = importLines
        self.table = StaticSymbolTable(path: path)
    }

    mutating func scan() -> SymbolExtractionResult {
        for index in 0..<strippedLines.count {
            let line = strippedLines[index]
            if line.trimmingCharacters(in: .whitespaces).isEmpty { continue }
            scanLine(line, number: index + 1)
            parenBalance = max(0, parenBalance + StaticDeclarationSyntax.bracketBalanceDelta(line))
            lastNonEmptyLine = index + 1
        }
        return table.finish(endLine: max(lastNonEmptyLine, 1))
    }

    private mutating func scanLine(_ line: String, number: Int) {
        if let header = pendingHeader {
            pendingHeader = nil
            consume(header, line: line, number: number)
            return
        }

        let indent = leadingIndentation(of: line)
        if parenBalance == 0 {
            table.closeScopes(endLine: max(lastNonEmptyLine, 1)) { indent <= $0.level }
        }
        if importLines.contains(number) { return }

        let tokens = StaticLexer.tokenize(line: line)
        if tokens.isEmpty { return }
        // `self.attr = TypeName(...)` inside class methods (e.g. `__init__`) gives property types.
        table.recordSelfPropertyBinding(line: line)
        if table.isInsideCallable { return }

        if let header = header(tokens: tokens, indent: indent, number: number) {
            consume(header, line: line, number: number)
        } else {
            addAssignment(tokens: tokens, number: number)
        }
    }

    /// The `class Name...:` or `[async] def name(...):` header starting on this line.
    private func header(tokens: [StaticToken], indent: Int, number: Int) -> Header? {
        let container = table.containerName
        if tokens.kind(at: 0) == .identifier("class"), let name = tokens.identifier(at: 1) {
            return Header(name: name, container: container, kind: .type, startLine: number, indent: indent)
        }
        guard let name = definedFunctionName(tokens: tokens) else { return nil }
        let kind: StaticSymbol.Kind = (container != nil) ? .method : .function
        return Header(name: name, container: container, kind: kind, startLine: number, indent: indent)
    }

    private func definedFunctionName(tokens: [StaticToken]) -> String? {
        if tokens.kind(at: 0) == .identifier("def"), let name = tokens.identifier(at: 1) {
            return name
        }
        if tokens.kind(at: 0) == .identifier("async"), tokens.kind(at: 1) == .identifier("def") {
            return tokens.identifier(at: 2)
        }
        return nil
    }

    /// Adds the header's symbol once its `:` is on this line; otherwise keeps waiting for it.
    private mutating func consume(_ header: Header, line: String, number: Int) {
        var header = header
        guard let colon = findTopLevelColon(in: line, parenBalance: &header.parenBalance) else {
            pendingHeader = header
            return
        }
        let symbolIndex = table.add(StaticSymbolTable.Entry(
            name: header.name,
            container: header.container,
            kind: header.kind,
            startLine: header.startLine,
            endLine: number,
            signatureEndLine: number,
            bodyStartColumn: colon + 1
        ))
        let afterColon = StaticDeclarationSyntax.suffix(of: line, fromUTF8Column: colon + 1)
        guard afterColon.trimmingCharacters(in: .whitespaces).isEmpty else { return }
        let scope: StaticSymbolTable.Scope.Kind = header.isTypeContainer
            ? .typeContainer(name: header.name, symbolIndex: symbolIndex)
            : .callable(symbolIndex: symbolIndex)
        table.openScope(scope, level: header.indent)
    }

    /// A top-level or class-level assignment: `NAME [: Type] = expr`.
    private mutating func addAssignment(tokens: [StaticToken], number: Int) {
        guard parenBalance == 0,
              let name = tokens.identifier(at: 0),
              !Self.nonAssignmentKeywords.contains(name),
              let assign = StaticDeclarationSyntax.firstTopLevelAssign(tokens: tokens),
              assign >= 1 else { return }
        let container = table.containerName
        if let container, let type = StaticLocalBindingExtractor.inferTypeFromAssignment(tokens: tokens, nameIndex: 0) {
            table.containerPropertyTypes[container, default: [:]][name] = type
        }
        table.add(StaticSymbolTable.Entry(
            name: name,
            container: container,
            kind: .property,
            startLine: number,
            endLine: StaticDeclarationSyntax.expressionEndLine(strippedLines: strippedLines, startIndex: number - 1),
            signatureEndLine: number,
            bodyStartColumn: tokens[assign].utf8End
        ))
    }

    private static let nonAssignmentKeywords: Set<String> = [
        "if", "elif", "else", "for", "while", "with", "try", "except", "finally",
        "return", "raise", "yield", "import", "from", "def", "async", "class",
        "assert", "pass", "break", "continue", "del", "global", "nonlocal"
    ]

    /// The last top-level `:` of the line, so that `def f(x: int) -> int:` ends at its final colon.
    private func findTopLevelColon(in line: String, parenBalance: inout Int) -> Int? {
        var lastTopColon: Int?
        for (column, byte) in line.utf8.enumerated() {
            if byte == 0x28 || byte == 0x5B || byte == 0x7B {
                parenBalance += 1
            } else if byte == 0x29 || byte == 0x5D || byte == 0x7D {
                parenBalance = max(0, parenBalance - 1)
            } else if byte == 0x3A && parenBalance == 0 {
                lastTopColon = column
            }
        }
        return lastTopColon
    }

    private func leadingIndentation(of line: String) -> Int {
        var count = 0
        for character in line {
            if character == " " { count += 1 } else if character == "\t" { count += 4 } else { break }
        }
        return count
    }
}
