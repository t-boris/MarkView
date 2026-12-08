import Foundation

// MARK: - Symbol Extractor (Exact startLine...endLine & Container Stack)

struct SymbolExtractionResult {
    let symbols: [StaticSymbol]
    let containerPropertyTypes: [String: [String: String]]
}

enum StaticSymbolExtractor {
    static func extractSymbols(
        strippedLines: [String],
        path: String,
        language: StaticCodeLanguage,
        importLines: Set<Int>
    ) -> SymbolExtractionResult {
        if language.usesIndentationBlocks {
            return extractPythonSymbols(strippedLines: strippedLines, path: path, importLines: importLines)
        }
        return extractBraceSymbols(strippedLines: strippedLines, path: path, language: language, importLines: importLines)
    }

    // MARK: Python Indentation-Based Extractor

    private enum PyScopeKind {
        case typeContainer(name: String, symbolIndex: Int)
        case callable(symbolIndex: Int)
    }

    private struct PyScope {
        let headerIndent: Int
        let kind: PyScopeKind
    }

    private struct MutableSymbol {
        let name: String
        let container: String?
        let kind: StaticSymbol.Kind
        let path: String
        let startLine: Int
        var endLine: Int
        var signatureEndLine: Int
        var bodyStartColumn: Int
        var isDefaultExport: Bool
    }

    private struct PendingPyHeader {
        let name: String
        let container: String?
        let kind: StaticSymbol.Kind
        let isTypeContainer: Bool
        let startLine: Int
        let headerIndent: Int
        var parenBalance: Int
    }

    private static func extractPythonSymbols(
        strippedLines: [String],
        path: String,
        importLines: Set<Int>
    ) -> SymbolExtractionResult {
        var mutableSymbols: [MutableSymbol] = []
        var scopes: [PyScope] = []
        var containerPropTypes: [String: [String: String]] = [:]
        var pendingHeader: PendingPyHeader?
        var parenBalance = 0
        var lastNonEmptyLine = 0

        func currentContainerName() -> String? {
            let names = scopes.compactMap { scope -> String? in
                if case .typeContainer(let name, _) = scope.kind { return name }
                return nil
            }
            return names.isEmpty ? nil : names.joined(separator: ".")
        }

        func isInsideCallable() -> Bool {
            scopes.contains {
                if case .callable = $0.kind { return true }
                return false
            }
        }

        func closeScopes(atOrDeeperThan indent: Int) {
            while let top = scopes.last, indent <= top.headerIndent {
                scopes.removeLast()
                let end = max(lastNonEmptyLine, 1)
                switch top.kind {
                case .typeContainer(_, let idx), .callable(let idx):
                    mutableSymbols[idx].endLine = max(mutableSymbols[idx].startLine, end)
                }
            }
        }

        for idx in 0..<strippedLines.count {
            let lineNum = idx + 1
            let line = strippedLines[idx]
            let trimmed = line.trimmingCharacters(in: .whitespaces)
            if trimmed.isEmpty { continue }

            let indent = leadingIndentation(of: line)

            // Handle multi-line `def` / `class` header continuation
            if var pending = pendingHeader {
                let colonCol = findTopLevelColon(in: line, initialParenBalance: &pending.parenBalance)
                if let colonCol {
                    let symIdx = mutableSymbols.count
                    let afterColon = suffixAfterUTF8Column(line, column: colonCol + 1).trimmingCharacters(in: .whitespaces)
                    mutableSymbols.append(
                        MutableSymbol(
                            name: pending.name,
                            container: pending.container,
                            kind: pending.kind,
                            path: path,
                            startLine: pending.startLine,
                            endLine: lineNum,
                            signatureEndLine: lineNum,
                            bodyStartColumn: colonCol + 1,
                            isDefaultExport: false
                        )
                    )
                    if afterColon.isEmpty {
                        if pending.isTypeContainer {
                            scopes.append(PyScope(headerIndent: pending.headerIndent, kind: .typeContainer(name: pending.name, symbolIndex: symIdx)))
                        } else {
                            scopes.append(PyScope(headerIndent: pending.headerIndent, kind: .callable(symbolIndex: symIdx)))
                        }
                    }
                    pendingHeader = nil
                } else {
                    pendingHeader = pending
                }
                parenBalance = max(0, parenBalance + bracketParenBalanceDelta(line))
                lastNonEmptyLine = lineNum
                continue
            }

            if parenBalance == 0 {
                closeScopes(atOrDeeperThan: indent)
            }

            if importLines.contains(lineNum) {
                parenBalance = max(0, parenBalance + bracketParenBalanceDelta(line))
                lastNonEmptyLine = lineNum
                continue
            }

            let tokens = StaticLexer.tokenize(line: line)
            if !tokens.isEmpty {
                // Detect `self.attr = TypeName(...)` inside class methods (e.g. `__init__`) for property types
                if let container = currentContainerName(), isInsideCallable() {
                    if let (prop, typeName) = StaticLocalBindingExtractor.extractSelfPropertyBinding(tokens: tokens) {
                        containerPropTypes[container, default: [:]][prop] = typeName
                    }
                }

                if !isInsideCallable() {
                    // `class Name...:`
                    if tokens.count >= 2,
                       tokens[0].kind == .identifier("class"),
                       case .identifier(let className) = tokens[1].kind {
                        let container = currentContainerName()
                        var pBal = 0
                        if let colonCol = findTopLevelColon(in: line, initialParenBalance: &pBal) {
                            let symIdx = mutableSymbols.count
                            let afterColon = suffixAfterUTF8Column(line, column: colonCol + 1).trimmingCharacters(in: .whitespaces)
                            mutableSymbols.append(
                                MutableSymbol(
                                    name: className,
                                    container: container,
                                    kind: .type,
                                    path: path,
                                    startLine: lineNum,
                                    endLine: lineNum,
                                    signatureEndLine: lineNum,
                                    bodyStartColumn: colonCol + 1,
                                    isDefaultExport: false
                                )
                            )
                            if afterColon.isEmpty {
                                scopes.append(PyScope(headerIndent: indent, kind: .typeContainer(name: className, symbolIndex: symIdx)))
                            }
                        } else {
                            pendingHeader = PendingPyHeader(
                                name: className,
                                container: container,
                                kind: .type,
                                isTypeContainer: true,
                                startLine: lineNum,
                                headerIndent: indent,
                                parenBalance: pBal
                            )
                        }
                    }
                    // `def name(...):` or `async def name(...):`
                    else if let (fnName, _) = matchPythonDef(tokens: tokens) {
                        let container = currentContainerName()
                        let kind: StaticSymbol.Kind = (container != nil) ? .method : .function
                        var pBal = 0
                        if let colonCol = findTopLevelColon(in: line, initialParenBalance: &pBal) {
                            let symIdx = mutableSymbols.count
                            let afterColon = suffixAfterUTF8Column(line, column: colonCol + 1).trimmingCharacters(in: .whitespaces)
                            mutableSymbols.append(
                                MutableSymbol(
                                    name: fnName,
                                    container: container,
                                    kind: kind,
                                    path: path,
                                    startLine: lineNum,
                                    endLine: lineNum,
                                    signatureEndLine: lineNum,
                                    bodyStartColumn: colonCol + 1,
                                    isDefaultExport: false
                                )
                            )
                            if afterColon.isEmpty {
                                scopes.append(PyScope(headerIndent: indent, kind: .callable(symbolIndex: symIdx)))
                            }
                        } else {
                            pendingHeader = PendingPyHeader(
                                name: fnName,
                                container: container,
                                kind: kind,
                                isTypeContainer: false,
                                startLine: lineNum,
                                headerIndent: indent,
                                parenBalance: pBal
                            )
                        }
                    }
                    // Top-level or class-level assignment: `NAME [: Type] = expr`
                    else if parenBalance == 0,
                            case .identifier(let varName) = tokens[0].kind,
                            !StaticSymbolExtractor.pythonNonAssignmentKeywords.contains(varName),
                            let assignIdx = findFirstTopLevelAssign(tokens: tokens),
                            assignIdx >= 1 {
                        let container = currentContainerName()
                        if let container, let inferredType = StaticLocalBindingExtractor.inferTypeFromAssignment(tokens: tokens, nameIndex: 0) {
                            containerPropTypes[container, default: [:]][varName] = inferredType
                        }
                        let endLine = findExpressionEndLine(strippedLines: strippedLines, startIndex: idx)
                        mutableSymbols.append(
                            MutableSymbol(
                                name: varName,
                                container: container,
                                kind: .property,
                                path: path,
                                startLine: lineNum,
                                endLine: endLine,
                                signatureEndLine: lineNum,
                                bodyStartColumn: tokens[assignIdx].utf8End,
                                isDefaultExport: false
                            )
                        )
                    }
                }
            }

            parenBalance = max(0, parenBalance + bracketParenBalanceDelta(line))
            lastNonEmptyLine = lineNum
        }

        // Close any scopes open at EOF.
        let eofLine = max(lastNonEmptyLine, 1)
        for scope in scopes {
            switch scope.kind {
            case .typeContainer(_, let idx), .callable(let idx):
                mutableSymbols[idx].endLine = max(mutableSymbols[idx].startLine, eofLine)
            }
        }

        let finalized = mutableSymbols.map {
            StaticSymbol(
                name: $0.name,
                container: $0.container,
                kind: $0.kind,
                path: $0.path,
                startLine: $0.startLine,
                endLine: $0.endLine,
                signatureEndLine: $0.signatureEndLine,
                bodyStartColumn: $0.bodyStartColumn,
                isDefaultExport: $0.isDefaultExport
            )
        }
        return SymbolExtractionResult(symbols: finalized, containerPropertyTypes: containerPropTypes)
    }

    private static let pythonNonAssignmentKeywords: Set<String> = [
        "if", "elif", "else", "for", "while", "with", "try", "except", "finally",
        "return", "raise", "yield", "import", "from", "def", "async", "class",
        "assert", "pass", "break", "continue", "del", "global", "nonlocal"
    ]

    private static func matchPythonDef(tokens: [StaticToken]) -> (String, Int)? {
        if tokens.count >= 2, tokens[0].kind == .identifier("def"), case .identifier(let name) = tokens[1].kind {
            return (name, 1)
        }
        if tokens.count >= 3, tokens[0].kind == .identifier("async"), tokens[1].kind == .identifier("def"),
           case .identifier(let name) = tokens[2].kind {
            return (name, 2)
        }
        return nil
    }

    private static func findTopLevelColon(in line: String, initialParenBalance: inout Int) -> Int? {
        let bytes = Array(line.utf8)
        var bal = initialParenBalance
        var lastTopColon: Int?
        for i in 0..<bytes.count {
            let b = bytes[i]
            if b == 0x28 || b == 0x5B || b == 0x7B {
                bal += 1
            } else if b == 0x29 || b == 0x5D || b == 0x7D {
                bal = max(0, bal - 1)
            } else if b == 0x3A && bal == 0 {
                // Record the last top-level ':' on the header line (handles `def f(x: int) -> int:`)
                lastTopColon = i
            }
        }
        initialParenBalance = bal
        return lastTopColon
    }

    private static func leadingIndentation(of line: String) -> Int {
        var count = 0
        for ch in line {
            if ch == " " { count += 1 } else if ch == "\t" { count += 4 } else { break }
        }
        return count
    }

    // MARK: Brace-Delimited Extractor (Swift, JS, TS, Go, Rust, C-Family, Other)

    private enum BraceScopeKind {
        case typeContainer(name: String, symbolIndex: Int?)
        case callable(symbolIndex: Int)
    }

    private struct BraceScope {
        let openDepth: Int
        let kind: BraceScopeKind
    }

    private struct DetectedDecl {
        let name: String
        let explicitContainer: String?
        let kind: StaticSymbol.Kind
        let isTypeContainer: Bool
        let isExtension: Bool
        let isDefaultExport: Bool
        /// For stored properties or expression-bodied arrow functions that may not open `{ ... }`.
        let expressionBodyStartColumn: Int?
        let requiresBraceBody: Bool
    }

    private struct PendingBraceDecl {
        let decl: DetectedDecl
        let container: String?
        let startLine: Int
        let expectedDepth: Int
        var parenBalance: Int
    }

    private static func extractBraceSymbols(
        strippedLines: [String],
        path: String,
        language: StaticCodeLanguage,
        importLines: Set<Int>
    ) -> SymbolExtractionResult {
        var mutableSymbols: [MutableSymbol] = []
        var scopes: [BraceScope] = []
        var containerPropTypes: [String: [String: String]] = [:]
        var braceDepth = 0
        var pending: PendingBraceDecl?
        var lastNonEmptyLine = 0

        func currentContainerName() -> String? {
            let names = scopes.compactMap { scope -> String? in
                if case .typeContainer(let name, _) = scope.kind { return name }
                return nil
            }
            return names.isEmpty ? nil : names.joined(separator: ".")
        }

        func isInsideCallable() -> Bool {
            scopes.contains {
                if case .callable = $0.kind { return true }
                return false
            }
        }

        func finalizePendingWithoutBody(endLine: Int) {
            guard let p = pending else { return }
            pending = nil
            guard !p.decl.isExtension else { return }
            let end = max(p.startLine, endLine)
            mutableSymbols.append(
                MutableSymbol(
                    name: p.decl.name,
                    container: p.container,
                    kind: p.decl.kind,
                    path: path,
                    startLine: p.startLine,
                    endLine: end,
                    signatureEndLine: end,
                    bodyStartColumn: 0,
                    isDefaultExport: p.decl.isDefaultExport
                )
            )
        }

        func pushOpenedScope(
            decl: DetectedDecl,
            container: String?,
            startLine: Int,
            openLine: Int,
            openBraceColumn: Int,
            openDepth: Int
        ) {
            let bodyCol = decl.expressionBodyStartColumn ?? (openBraceColumn + 1)
            if decl.isExtension {
                let extName = decl.explicitContainer ?? decl.name
                scopes.append(BraceScope(openDepth: openDepth, kind: .typeContainer(name: extName, symbolIndex: nil)))
                return
            }
            let symIdx = mutableSymbols.count
            mutableSymbols.append(
                MutableSymbol(
                    name: decl.name,
                    container: container,
                    kind: decl.kind,
                    path: path,
                    startLine: startLine,
                    endLine: openLine,
                    signatureEndLine: openLine,
                    bodyStartColumn: bodyCol,
                    isDefaultExport: decl.isDefaultExport
                )
            )
            if decl.isTypeContainer {
                scopes.append(BraceScope(openDepth: openDepth, kind: .typeContainer(name: decl.name, symbolIndex: symIdx)))
            } else {
                scopes.append(BraceScope(openDepth: openDepth, kind: .callable(symbolIndex: symIdx)))
            }
        }

        for idx in 0..<strippedLines.count {
            let lineNum = idx + 1
            let line = strippedLines[idx]
            let trimmed = line.trimmingCharacters(in: .whitespaces)
            if trimmed.isEmpty { continue }

            let bytes = Array(line.utf8)

            // Handle `this.prop = new Type()` / `self.prop = Type()` inside constructors/methods
            if let container = currentContainerName(), isInsideCallable() {
                let tokens = StaticLexer.tokenize(line: line)
                if let (prop, typeName) = StaticLocalBindingExtractor.extractSelfPropertyBinding(tokens: tokens) {
                    containerPropTypes[container, default: [:]][prop] = typeName
                }
            }

            // Detect JS/TS `export default SymbolName` or `module.exports = SymbolName`
            if (language == .javascript || language == .typescript) && braceDepth == 0 && !importLines.contains(lineNum) {
                let tokens = StaticLexer.tokenize(line: line)
                if let defaultName = matchDefaultExportReference(tokens: tokens) {
                    for sIdx in mutableSymbols.indices where mutableSymbols[sIdx].name == defaultName && mutableSymbols[sIdx].container == nil {
                        mutableSymbols[sIdx].isDefaultExport = true
                    }
                }
            }

            // Check if a new declaration starts on this line (when outside callable bodies, not in a multi-line parameter list, and not an import line)
            var activeDeclForLine: (decl: DetectedDecl, container: String?, startLine: Int)? = nil
            let insidePendingParams = (pending?.parenBalance ?? 0) > 0
            if !importLines.contains(lineNum) && !isInsideCallable() && !insidePendingParams {
                let tokens = StaticLexer.tokenize(line: line)
                let curContainer = currentContainerName()
                if let detected = detectBraceDeclaration(
                    tokens: tokens,
                    line: line,
                    language: language,
                    container: curContainer
                ) {
                    // Close any stale signature-only pending declaration (e.g. protocol method)
                    if pending != nil {
                        finalizePendingWithoutBody(endLine: max(lastNonEmptyLine, 1))
                    }
                    let effectiveContainer = detected.explicitContainer ?? curContainer

                    // Record container property type bindings for field/property declarations
                    if detected.kind == .property, let container = effectiveContainer {
                        if let inferredType = StaticLocalBindingExtractor.inferPropertyTypeFromTokens(
                            tokens: tokens,
                            propertyName: detected.name,
                            language: language
                        ) {
                            containerPropTypes[container, default: [:]][detected.name] = inferredType
                        }
                    }

                    // Determine if this declaration opens a brace body on this line or is an expression/property.
                    let hasTopOpenBrace = findTopLevelOpenBraceColumn(in: line, initialParenBalance: 0) != nil
                    if !detected.requiresBraceBody && !hasTopOpenBrace {
                        // Single-line or multi-line stored property or expression-bodied arrow function.
                        let exprEndLine = findExpressionEndLine(strippedLines: strippedLines, startIndex: idx)
                        let bodyCol = detected.expressionBodyStartColumn ?? line.utf8.count
                        mutableSymbols.append(
                            MutableSymbol(
                                name: detected.name,
                                container: effectiveContainer,
                                kind: detected.kind,
                                path: path,
                                startLine: lineNum,
                                endLine: exprEndLine,
                                signatureEndLine: lineNum,
                                bodyStartColumn: bodyCol,
                                isDefaultExport: detected.isDefaultExport
                            )
                        )
                    } else if hasTopOpenBrace {
                        activeDeclForLine = (detected, effectiveContainer, lineNum)
                    } else {
                        // Multi-line header waiting for `{` on a subsequent line (or signature-only protocol method).
                        // `parenBalance` starts at 0 because the character loop below scans this line's parens.
                        pending = PendingBraceDecl(
                            decl: detected,
                            container: effectiveContainer,
                            startLine: lineNum,
                            expectedDepth: braceDepth,
                            parenBalance: 0
                        )
                    }
                }
            }

            // Scan braces across the line to maintain exact depth and open/close scopes
            var lineParen = activeDeclForLine != nil ? 0 : (pending?.parenBalance ?? 0)
            var lineBracket = 0
            for col in 0..<bytes.count {
                let b = bytes[col]
                if b == 0x28 {
                    lineParen += 1
                } else if b == 0x29 {
                    lineParen = max(0, lineParen - 1)
                } else if b == 0x5B {
                    lineBracket += 1
                } else if b == 0x5D {
                    lineBracket = max(0, lineBracket - 1)
                } else if b == 0x7B { // '{'
                    braceDepth += 1
                    if lineParen == 0 && lineBracket == 0 {
                        if let active = activeDeclForLine {
                            pushOpenedScope(
                                decl: active.decl,
                                container: active.container,
                                startLine: active.startLine,
                                openLine: lineNum,
                                openBraceColumn: col,
                                openDepth: braceDepth
                            )
                            activeDeclForLine = nil
                        } else if let p = pending, braceDepth - 1 == p.expectedDepth {
                            pushOpenedScope(
                                decl: p.decl,
                                container: p.container,
                                startLine: p.startLine,
                                openLine: lineNum,
                                openBraceColumn: col,
                                openDepth: braceDepth
                            )
                            pending = nil
                        }
                    }
                } else if b == 0x7D { // '}'
                    braceDepth = max(0, braceDepth - 1)
                    if let p = pending, braceDepth < p.expectedDepth {
                        finalizePendingWithoutBody(endLine: max(lastNonEmptyLine, 1))
                    }
                    while let top = scopes.last, top.openDepth > braceDepth {
                        scopes.removeLast()
                        switch top.kind {
                        case .typeContainer(_, let symIdx):
                            if let symIdx {
                                mutableSymbols[symIdx].endLine = max(mutableSymbols[symIdx].startLine, lineNum)
                            }
                        case .callable(let symIdx):
                            mutableSymbols[symIdx].endLine = max(mutableSymbols[symIdx].startLine, lineNum)
                        }
                    }
                }
            }

            if var p = pending {
                p.parenBalance = lineParen
                pending = p
            }

            lastNonEmptyLine = lineNum
        }

        if pending != nil {
            finalizePendingWithoutBody(endLine: max(lastNonEmptyLine, 1))
        }
        // Close any unclosed scopes at EOF safely.
        let eofLine = max(lastNonEmptyLine, 1)
        for scope in scopes {
            switch scope.kind {
            case .typeContainer(_, let symIdx):
                if let symIdx {
                    mutableSymbols[symIdx].endLine = max(mutableSymbols[symIdx].startLine, eofLine)
                }
            case .callable(let symIdx):
                mutableSymbols[symIdx].endLine = max(mutableSymbols[symIdx].startLine, eofLine)
            }
        }

        let finalized = mutableSymbols.map {
            StaticSymbol(
                name: $0.name,
                container: $0.container,
                kind: $0.kind,
                path: $0.path,
                startLine: $0.startLine,
                endLine: $0.endLine,
                signatureEndLine: $0.signatureEndLine,
                bodyStartColumn: $0.bodyStartColumn,
                isDefaultExport: $0.isDefaultExport
            )
        }
        return SymbolExtractionResult(symbols: finalized, containerPropertyTypes: containerPropTypes)
    }

    // MARK: Language-Specific Declaration Detection

    private static func detectBraceDeclaration(
        tokens: [StaticToken],
        line: String,
        language: StaticCodeLanguage,
        container: String?
    ) -> DetectedDecl? {
        guard !tokens.isEmpty else { return nil }
        switch language {
        case .swift:
            return detectSwiftDecl(tokens: tokens, line: line, container: container)
        case .javascript, .typescript:
            return detectJSTSDecl(tokens: tokens, line: line, container: container)
        case .go:
            return detectGoDecl(tokens: tokens, line: line)
        case .rust:
            return detectRustDecl(tokens: tokens, line: line, container: container)
        case .cFamily, .other:
            return detectCFamilyDecl(tokens: tokens, line: line, container: container)
        case .python:
            return nil
        }
    }

    private static func detectSwiftDecl(
        tokens: [StaticToken],
        line: String,
        container: String?
    ) -> DetectedDecl? {
        var idx = skipSwiftAttributesAndModifiers(tokens: tokens, lineBytes: Array(line.utf8))
        guard idx < tokens.count, case .identifier(let kw) = tokens[idx].kind else { return nil }

        // Handle `class func` / `class var` / `class let`
        if kw == "class", idx + 1 < tokens.count,
           case .identifier(let nextKw) = tokens[idx + 1].kind,
           nextKw == "func" || nextKw == "var" || nextKw == "let" {
            idx += 1
        }
        guard case .identifier(let keyword) = tokens[idx].kind else { return nil }

        switch keyword {
        case "class", "struct", "enum", "protocol", "actor":
            guard idx + 1 < tokens.count, case .identifier(let name) = tokens[idx + 1].kind else { return nil }
            return DetectedDecl(
                name: name,
                explicitContainer: nil,
                kind: .type,
                isTypeContainer: true,
                isExtension: false,
                isDefaultExport: false,
                expressionBodyStartColumn: nil,
                requiresBraceBody: true
            )
        case "extension":
            guard idx + 1 < tokens.count, case .identifier(let first) = tokens[idx + 1].kind else { return nil }
            var extParts = [first]
            var c = idx + 1
            while c + 2 < tokens.count,
                  tokens[c + 1].kind == .dot,
                  case .identifier(let next) = tokens[c + 2].kind {
                extParts.append(next)
                c += 2
            }
            let extName = extParts.joined(separator: ".")
            return DetectedDecl(
                name: extName,
                explicitContainer: extName,
                kind: .type,
                isTypeContainer: true,
                isExtension: true,
                isDefaultExport: false,
                expressionBodyStartColumn: nil,
                requiresBraceBody: true
            )
        case "func":
            guard idx + 1 < tokens.count, case .identifier(let name) = tokens[idx + 1].kind else { return nil }
            return DetectedDecl(
                name: name,
                explicitContainer: nil,
                kind: container != nil ? .method : .function,
                isTypeContainer: false,
                isExtension: false,
                isDefaultExport: false,
                expressionBodyStartColumn: nil,
                requiresBraceBody: true
            )
        case "init":
            guard container != nil else { return nil }
            return DetectedDecl(
                name: "init",
                explicitContainer: nil,
                kind: .method,
                isTypeContainer: false,
                isExtension: false,
                isDefaultExport: false,
                expressionBodyStartColumn: nil,
                requiresBraceBody: true
            )
        case "let", "var":
            guard idx + 1 < tokens.count, case .identifier(let name) = tokens[idx + 1].kind else { return nil }
            let assignIdx = findFirstTopLevelAssign(tokens: tokens, from: idx + 2)
            let exprCol = assignIdx.map { tokens[$0].utf8End }
            return DetectedDecl(
                name: name,
                explicitContainer: nil,
                kind: .property,
                isTypeContainer: false,
                isExtension: false,
                isDefaultExport: false,
                expressionBodyStartColumn: exprCol,
                requiresBraceBody: false
            )
        default:
            return nil
        }
    }

    private static func skipSwiftAttributesAndModifiers(tokens: [StaticToken], lineBytes: [UInt8]) -> Int {
        let swiftModifiers: Set<String> = [
            "public", "private", "fileprivate", "internal", "open", "package",
            "static", "final", "override", "mutating", "nonmutating", "async",
            "convenience", "required", "lazy", "weak", "unowned", "nonisolated",
            "indirect", "dynamic", "optional", "distributed", "consuming", "borrowing"
        ]
        var i = 0
        while i < tokens.count {
            if tokens[i].kind == .other,
               tokens[i].utf8Start < lineBytes.count,
               lineBytes[tokens[i].utf8Start] == 0x40 { // '@'
                // Skip `@Attribute` or `@Attribute(...)`
                if i + 1 < tokens.count, case .identifier = tokens[i + 1].kind {
                    i += 2
                    if i < tokens.count && tokens[i].kind == .lparen {
                        i = skipBalancedGroup(tokens: tokens, start: i, open: .lparen, close: .rparen)
                    }
                    continue
                }
                break
            }
            if case .identifier(let word) = tokens[i].kind, swiftModifiers.contains(word) {
                i += 1
                // Handle `private(set)`, `internal(set)`, `unowned(safe)`, etc.
                if i < tokens.count && tokens[i].kind == .lparen {
                    i = skipBalancedGroup(tokens: tokens, start: i, open: .lparen, close: .rparen)
                }
                continue
            }
            break
        }
        return i
    }

    private static func detectJSTSDecl(
        tokens: [StaticToken],
        line: String,
        container: String?
    ) -> DetectedDecl? {
        var idx = 0
        var isDefault = false
        let jsModifiers: Set<String> = [
            "export", "default", "declare", "abstract", "async",
            "public", "private", "protected", "readonly", "static", "override"
        ]
        while idx < tokens.count, case .identifier(let word) = tokens[idx].kind, jsModifiers.contains(word) {
            if word == "default" { isDefault = true }
            idx += 1
        }
        guard idx < tokens.count, case .identifier(let keyword) = tokens[idx].kind else { return nil }

        // Type container: class / interface / enum / namespace
        if keyword == "class" || keyword == "interface" || keyword == "enum" || keyword == "namespace" {
            guard idx + 1 < tokens.count, case .identifier(let name) = tokens[idx + 1].kind else { return nil }
            return DetectedDecl(
                name: name,
                explicitContainer: nil,
                kind: .type,
                isTypeContainer: true,
                isExtension: keyword == "namespace",
                isDefaultExport: isDefault,
                expressionBodyStartColumn: nil,
                requiresBraceBody: true
            )
        }

        // `function [ * ] name(...)`
        if keyword == "function" {
            var nameIdx = idx + 1
            if nameIdx < tokens.count && tokens[nameIdx].kind == .other { nameIdx += 1 } // generator `*`
            guard nameIdx < tokens.count, case .identifier(let name) = tokens[nameIdx].kind else { return nil }
            return DetectedDecl(
                name: name,
                explicitContainer: nil,
                kind: container != nil ? .method : .function,
                isTypeContainer: false,
                isExtension: false,
                isDefaultExport: isDefault,
                expressionBodyStartColumn: nil,
                requiresBraceBody: true
            )
        }

        // Top-level `const / let / var name = ...`
        if container == nil && (keyword == "const" || keyword == "let" || keyword == "var") {
            guard idx + 1 < tokens.count, case .identifier(let name) = tokens[idx + 1].kind else { return nil }
            guard let assignIdx = findFirstTopLevelAssign(tokens: tokens, from: idx + 2) else { return nil }
            let rhsStart = assignIdx + 1

            // Check for arrow function `= (...) => ...` or `= async (...) => ...` or `= x => ...`
            if let arrowIdx = findFirstTopLevelArrow(tokens: tokens, from: rhsStart) {
                let afterArrowIdx = arrowIdx + 1
                let opensBrace = afterArrowIdx < tokens.count && tokens[afterArrowIdx].kind == .lbrace
                return DetectedDecl(
                    name: name,
                    explicitContainer: nil,
                    kind: .function,
                    isTypeContainer: false,
                    isExtension: false,
                    isDefaultExport: isDefault,
                    expressionBodyStartColumn: opensBrace ? nil : tokens[arrowIdx].utf8End,
                    requiresBraceBody: opensBrace
                )
            }

            // Check for `= [async] function(...) { ... }`
            if rhsStart < tokens.count {
                let isFnExpr = tokens[rhsStart].kind == .identifier("function")
                    || (tokens[rhsStart].kind == .identifier("async")
                        && rhsStart + 1 < tokens.count
                        && tokens[rhsStart + 1].kind == .identifier("function"))
                if isFnExpr {
                    return DetectedDecl(
                        name: name,
                        explicitContainer: nil,
                        kind: .function,
                        isTypeContainer: false,
                        isExtension: false,
                        isDefaultExport: isDefault,
                        expressionBodyStartColumn: nil,
                        requiresBraceBody: true
                    )
                }
            }

            // Constant / property binding
            return DetectedDecl(
                name: name,
                explicitContainer: nil,
                kind: .property,
                isTypeContainer: false,
                isExtension: false,
                isDefaultExport: isDefault,
                expressionBodyStartColumn: tokens[assignIdx].utf8End,
                requiresBraceBody: false
            )
        }

        // Class members inside a JS/TS class
        if container != nil {
            var memberIdx = idx
            if (keyword == "get" || keyword == "set"),
               memberIdx + 1 < tokens.count,
               case .identifier = tokens[memberIdx + 1].kind {
                memberIdx += 1
            }
            guard case .identifier(let memberName) = tokens[memberIdx].kind else { return nil }
            let controlWords: Set<String> = [
                "if", "else", "for", "while", "switch", "try", "catch", "finally",
                "return", "throw", "case", "break", "continue", "delete", "typeof", "new"
            ]
            if controlWords.contains(memberName) { return nil }

            // Method: `memberName[<T>](...) [: Ret] {`
            var nextIdx = memberIdx + 1
            if nextIdx < tokens.count && tokens[nextIdx].kind == .langle {
                nextIdx = skipBalancedGroup(tokens: tokens, start: nextIdx, open: .langle, close: .rangle)
            }
            if nextIdx < tokens.count && tokens[nextIdx].kind == .lparen {
                return DetectedDecl(
                    name: memberName,
                    explicitContainer: nil,
                    kind: .method,
                    isTypeContainer: false,
                    isExtension: false,
                    isDefaultExport: false,
                    expressionBodyStartColumn: nil,
                    requiresBraceBody: true
                )
            }

            // Class field: `memberName [: Type] = ...`
            if let assignIdx = findFirstTopLevelAssign(tokens: tokens, from: memberIdx + 1) {
                if let arrowIdx = findFirstTopLevelArrow(tokens: tokens, from: assignIdx + 1) {
                    let opensBrace = (arrowIdx + 1 < tokens.count && tokens[arrowIdx + 1].kind == .lbrace)
                    return DetectedDecl(
                        name: memberName,
                        explicitContainer: nil,
                        kind: .method,
                        isTypeContainer: false,
                        isExtension: false,
                        isDefaultExport: false,
                        expressionBodyStartColumn: opensBrace ? nil : tokens[arrowIdx].utf8End,
                        requiresBraceBody: opensBrace
                    )
                }
                return DetectedDecl(
                    name: memberName,
                    explicitContainer: nil,
                    kind: .property,
                    isTypeContainer: false,
                    isExtension: false,
                    isDefaultExport: false,
                    expressionBodyStartColumn: tokens[assignIdx].utf8End,
                    requiresBraceBody: false
                )
            }

            // TypeScript typed field without initializer: `private engine: BillingEngine;`
            if memberIdx + 1 < tokens.count && tokens[memberIdx + 1].kind == .colon {
                return DetectedDecl(
                    name: memberName,
                    explicitContainer: nil,
                    kind: .property,
                    isTypeContainer: false,
                    isExtension: false,
                    isDefaultExport: false,
                    expressionBodyStartColumn: line.utf8.count,
                    requiresBraceBody: false
                )
            }
        }

        return nil
    }

    private static func matchDefaultExportReference(tokens: [StaticToken]) -> String? {
        // `export default foo`
        if tokens.count >= 3,
           tokens[0].kind == .identifier("export"),
           tokens[1].kind == .identifier("default"),
           case .identifier(let name) = tokens[2].kind,
           name != "function" && name != "class" && name != "async" && name != "abstract" {
            return name
        }
        // `module.exports = foo`
        if tokens.count >= 5,
           tokens[0].kind == .identifier("module"),
           tokens[1].kind == .dot,
           tokens[2].kind == .identifier("exports"),
           tokens[3].kind == .assign,
           case .identifier(let name) = tokens[4].kind {
            return name
        }
        return nil
    }

    private static func detectGoDecl(tokens: [StaticToken], line: String) -> DetectedDecl? {
        guard case .identifier(let kw) = tokens[0].kind else { return nil }
        switch kw {
        case "type":
            guard tokens.count >= 3, case .identifier(let name) = tokens[1].kind else { return nil }
            let hasBrace = findTopLevelOpenBraceColumn(in: line, initialParenBalance: 0) != nil
            return DetectedDecl(
                name: name,
                explicitContainer: nil,
                kind: .type,
                isTypeContainer: hasBrace,
                isExtension: false,
                isDefaultExport: false,
                expressionBodyStartColumn: hasBrace ? nil : line.utf8.count,
                requiresBraceBody: hasBrace
            )
        case "func":
            guard tokens.count >= 2 else { return nil }
            // Receiver method: `func (r *RecvType) MethodName(...)`
            if tokens[1].kind == .lparen {
                let afterRecv = skipBalancedGroup(tokens: tokens, start: 1, open: .lparen, close: .rparen)
                guard afterRecv < tokens.count, case .identifier(let methodName) = tokens[afterRecv].kind else { return nil }
                // Extract receiver type (last identifier before `)` ignoring type params `[T]`)
                var recvType: String?
                var j = 2
                while j < afterRecv - 1 {
                    if tokens[j].kind == .lbracket {
                        j = skipBalancedGroup(tokens: tokens, start: j, open: .lbracket, close: .rbracket)
                        continue
                    }
                    if case .identifier(let ident) = tokens[j].kind {
                        recvType = ident
                    }
                    j += 1
                }
                return DetectedDecl(
                    name: methodName,
                    explicitContainer: recvType,
                    kind: recvType != nil ? .method : .function,
                    isTypeContainer: false,
                    isExtension: false,
                    isDefaultExport: false,
                    expressionBodyStartColumn: nil,
                    requiresBraceBody: true
                )
            }
            if case .identifier(let fnName) = tokens[1].kind {
                return DetectedDecl(
                    name: fnName,
                    explicitContainer: nil,
                    kind: .function,
                    isTypeContainer: false,
                    isExtension: false,
                    isDefaultExport: false,
                    expressionBodyStartColumn: nil,
                    requiresBraceBody: true
                )
            }
            return nil
        case "const", "var":
            guard tokens.count >= 2, case .identifier(let name) = tokens[1].kind else { return nil }
            let assignIdx = findFirstTopLevelAssign(tokens: tokens, from: 2)
            return DetectedDecl(
                name: name,
                explicitContainer: nil,
                kind: .property,
                isTypeContainer: false,
                isExtension: false,
                isDefaultExport: false,
                expressionBodyStartColumn: assignIdx.map { tokens[$0].utf8End } ?? line.utf8.count,
                requiresBraceBody: false
            )
        default:
            return nil
        }
    }

    private static func detectRustDecl(
        tokens: [StaticToken],
        line: String,
        container: String?
    ) -> DetectedDecl? {
        var idx = 0
        while idx < tokens.count, case .identifier(let w) = tokens[idx].kind {
            if w == "pub" {
                idx += 1
                if idx < tokens.count && tokens[idx].kind == .lparen {
                    idx = skipBalancedGroup(tokens: tokens, start: idx, open: .lparen, close: .rparen)
                }
                continue
            }
            if w == "async" || w == "unsafe" || w == "extern" || w == "default" {
                idx += 1
                continue
            }
            if w == "const", idx + 1 < tokens.count, tokens[idx + 1].kind == .identifier("fn") {
                idx += 1
                continue
            }
            break
        }
        guard idx < tokens.count, case .identifier(let kw) = tokens[idx].kind else { return nil }

        switch kw {
        case "struct", "enum", "trait":
            guard idx + 1 < tokens.count, case .identifier(let name) = tokens[idx + 1].kind else { return nil }
            let hasBrace = findTopLevelOpenBraceColumn(in: line, initialParenBalance: 0) != nil
            return DetectedDecl(
                name: name,
                explicitContainer: nil,
                kind: .type,
                isTypeContainer: hasBrace,
                isExtension: false,
                isDefaultExport: false,
                expressionBodyStartColumn: hasBrace ? nil : line.utf8.count,
                requiresBraceBody: hasBrace
            )
        case "mod":
            guard idx + 1 < tokens.count, case .identifier(let name) = tokens[idx + 1].kind else { return nil }
            guard findTopLevelOpenBraceColumn(in: line, initialParenBalance: 0) != nil else { return nil }
            return DetectedDecl(
                name: name,
                explicitContainer: name,
                kind: .type,
                isTypeContainer: true,
                isExtension: true,
                isDefaultExport: false,
                expressionBodyStartColumn: nil,
                requiresBraceBody: true
            )
        case "impl":
            var j = idx + 1
            if j < tokens.count && tokens[j].kind == .langle {
                j = skipBalancedGroup(tokens: tokens, start: j, open: .langle, close: .rangle)
            }
            // Look for `for TypeName` (trait impl), else take first type identifier
            var targetType: String?
            var sawFor = false
            while j < tokens.count {
                if tokens[j].kind == .lbrace || tokens[j].kind == .identifier("where") { break }
                if tokens[j].kind == .langle {
                    j = skipBalancedGroup(tokens: tokens, start: j, open: .langle, close: .rangle)
                    continue
                }
                if tokens[j].kind == .identifier("for") {
                    sawFor = true
                    targetType = nil
                    j += 1
                    continue
                }
                if case .identifier(let ident) = tokens[j].kind {
                    if sawFor || targetType == nil {
                        targetType = ident
                    }
                }
                j += 1
            }
            guard let implType = targetType else { return nil }
            return DetectedDecl(
                name: implType,
                explicitContainer: implType,
                kind: .type,
                isTypeContainer: true,
                isExtension: true,
                isDefaultExport: false,
                expressionBodyStartColumn: nil,
                requiresBraceBody: true
            )
        case "fn":
            guard idx + 1 < tokens.count, case .identifier(let name) = tokens[idx + 1].kind else { return nil }
            return DetectedDecl(
                name: name,
                explicitContainer: nil,
                kind: container != nil ? .method : .function,
                isTypeContainer: false,
                isExtension: false,
                isDefaultExport: false,
                expressionBodyStartColumn: nil,
                requiresBraceBody: true
            )
        case "const", "static":
            guard idx + 1 < tokens.count, case .identifier(let name) = tokens[idx + 1].kind else { return nil }
            let assignIdx = findFirstTopLevelAssign(tokens: tokens, from: idx + 2)
            return DetectedDecl(
                name: name,
                explicitContainer: nil,
                kind: .property,
                isTypeContainer: false,
                isExtension: false,
                isDefaultExport: false,
                expressionBodyStartColumn: assignIdx.map { tokens[$0].utf8End } ?? line.utf8.count,
                requiresBraceBody: false
            )
        default:
            return nil
        }
    }

    private static func detectCFamilyDecl(
        tokens: [StaticToken],
        line: String,
        container: String?
    ) -> DetectedDecl? {
        let cModifiers: Set<String> = [
            "public", "private", "protected", "internal", "static", "final",
            "abstract", "virtual", "override", "sealed", "open", "data",
            "inline", "suspend", "async", "extern", "constexpr", "const",
            "readonly", "volatile", "synchronized", "native", "partial"
        ]
        let lineBytes = Array(line.utf8)
        var idx = 0
        while idx < tokens.count {
            if tokens[idx].kind == .other,
               tokens[idx].utf8Start < lineBytes.count,
               lineBytes[tokens[idx].utf8Start] == 0x40,
               idx + 1 < tokens.count,
               case .identifier = tokens[idx + 1].kind {
                idx += 2
                if idx < tokens.count && tokens[idx].kind == .lparen {
                    idx = skipBalancedGroup(tokens: tokens, start: idx, open: .lparen, close: .rparen)
                }
                continue
            }
            if case .identifier(let w) = tokens[idx].kind, cModifiers.contains(w) {
                idx += 1
                continue
            }
            break
        }
        guard idx < tokens.count, case .identifier(let first) = tokens[idx].kind else { return nil }

        let skipFirst: Set<String> = [
            "if", "else", "for", "while", "switch", "catch", "return", "do",
            "case", "throw", "try", "new", "delete", "using", "import", "package", "break", "continue"
        ]
        if skipFirst.contains(first) { return nil }

        // Type container: class / interface / struct / enum / record / object / namespace
        if first == "class" || first == "interface" || first == "struct" || first == "enum"
            || first == "record" || first == "object" || first == "namespace" {
            guard idx + 1 < tokens.count, case .identifier(let name) = tokens[idx + 1].kind else { return nil }
            let hasBrace = findTopLevelOpenBraceColumn(in: line, initialParenBalance: 0) != nil
            return DetectedDecl(
                name: name,
                explicitContainer: first == "namespace" ? name : nil,
                kind: .type,
                isTypeContainer: hasBrace,
                isExtension: first == "namespace",
                isDefaultExport: false,
                expressionBodyStartColumn: hasBrace ? nil : line.utf8.count,
                requiresBraceBody: hasBrace
            )
        }

        // Kotlin `fun [<T>] [Recv.]name(...)`
        if first == "fun" {
            var j = idx + 1
            if j < tokens.count && tokens[j].kind == .langle {
                j = skipBalancedGroup(tokens: tokens, start: j, open: .langle, close: .rangle)
            }
            if j + 2 < tokens.count,
               case .identifier(let recv) = tokens[j].kind,
               tokens[j + 1].kind == .dot,
               case .identifier(let name) = tokens[j + 2].kind {
                return DetectedDecl(
                    name: name,
                    explicitContainer: recv,
                    kind: .method,
                    isTypeContainer: false,
                    isExtension: false,
                    isDefaultExport: false,
                    expressionBodyStartColumn: nil,
                    requiresBraceBody: true
                )
            }
            if j < tokens.count, case .identifier(let name) = tokens[j].kind {
                return DetectedDecl(
                    name: name,
                    explicitContainer: nil,
                    kind: container != nil ? .method : .function,
                    isTypeContainer: false,
                    isExtension: false,
                    isDefaultExport: false,
                    expressionBodyStartColumn: nil,
                    requiresBraceBody: true
                )
            }
        }

        // Kotlin `val`/`var` property
        if (first == "val" || first == "var"), idx + 1 < tokens.count,
           case .identifier(let propName) = tokens[idx + 1].kind {
            let assignIdx = findFirstTopLevelAssign(tokens: tokens, from: idx + 2)
            return DetectedDecl(
                name: propName,
                explicitContainer: nil,
                kind: .property,
                isTypeContainer: false,
                isExtension: false,
                isDefaultExport: false,
                expressionBodyStartColumn: assignIdx.map { tokens[$0].utf8End } ?? line.utf8.count,
                requiresBraceBody: false
            )
        }

        // C / C++ / Java / C# method or function declaration: `[ReturnType] [Class::]name(...) {`
        if let lparenIdx = tokens.firstIndex(where: { $0.kind == .lparen }), lparenIdx >= idx + 1 {
            // Ensure no `=` before `(` (which would be a field initialized by a call, not a function decl)
            let hasAssignBeforeParen = tokens[idx..<lparenIdx].contains { $0.kind == .assign }
            let hasSemicolon = tokens.contains { $0.kind == .semicolon }
            if !hasAssignBeforeParen && !hasSemicolon,
               case .identifier(let fnName) = tokens[lparenIdx - 1].kind,
               !skipFirst.contains(fnName) {
                var explicitContainer: String?
                if lparenIdx >= 3 && tokens[lparenIdx - 2].kind == .dot,
                   case .identifier(let owner) = tokens[lparenIdx - 3].kind {
                    explicitContainer = owner
                }
                return DetectedDecl(
                    name: fnName,
                    explicitContainer: explicitContainer,
                    kind: (explicitContainer != nil || container != nil) ? .method : .function,
                    isTypeContainer: false,
                    isExtension: false,
                    isDefaultExport: false,
                    expressionBodyStartColumn: nil,
                    requiresBraceBody: true
                )
            }
        }

        // C / Java / C# constant or field declaration: `Type fieldName = expr;`
        if let assignIdx = findFirstTopLevelAssign(tokens: tokens, from: idx + 1),
           assignIdx >= idx + 2,
           case .identifier(let fieldName) = tokens[assignIdx - 1].kind {
            return DetectedDecl(
                name: fieldName,
                explicitContainer: nil,
                kind: .property,
                isTypeContainer: false,
                isExtension: false,
                isDefaultExport: false,
                expressionBodyStartColumn: tokens[assignIdx].utf8End,
                requiresBraceBody: false
            )
        }

        return nil
    }

    // MARK: Shared Declaration Helpers

    private static func skipBalancedGroup(
        tokens: [StaticToken],
        start: Int,
        open: StaticToken.Kind,
        close: StaticToken.Kind
    ) -> Int {
        var depth = 0
        var i = start
        while i < tokens.count {
            if tokens[i].kind == open {
                depth += 1
            } else if tokens[i].kind == close {
                depth -= 1
                if depth == 0 { return i + 1 }
            }
            i += 1
        }
        return tokens.count
    }

    private static func findFirstTopLevelAssign(tokens: [StaticToken], from start: Int = 0) -> Int? {
        var p = 0, b = 0, c = 0, a = 0
        var i = start
        while i < tokens.count {
            switch tokens[i].kind {
            case .lparen: p += 1
            case .rparen: p = max(0, p - 1)
            case .lbracket: b += 1
            case .rbracket: b = max(0, b - 1)
            case .lbrace: c += 1
            case .rbrace: c = max(0, c - 1)
            case .langle: a += 1
            case .rangle: a = max(0, a - 1)
            case .assign:
                if p == 0 && b == 0 && c == 0 && a == 0 {
                    return i
                }
            default:
                break
            }
            i += 1
        }
        return nil
    }

    private static func findFirstTopLevelArrow(tokens: [StaticToken], from start: Int) -> Int? {
        var p = 0, b = 0, c = 0
        var i = start
        while i < tokens.count {
            switch tokens[i].kind {
            case .lparen: p += 1
            case .rparen: p = max(0, p - 1)
            case .lbracket: b += 1
            case .rbracket: b = max(0, b - 1)
            case .lbrace: c += 1
            case .rbrace: c = max(0, c - 1)
            case .arrow:
                if p == 0 && b == 0 && c == 0 {
                    return i
                }
            default:
                break
            }
            i += 1
        }
        return nil
    }

    private static func findTopLevelOpenBraceColumn(in line: String, initialParenBalance: Int) -> Int? {
        let bytes = Array(line.utf8)
        var p = initialParenBalance
        var b = 0
        for col in 0..<bytes.count {
            switch bytes[col] {
            case 0x28: p += 1
            case 0x29: p = max(0, p - 1)
            case 0x5B: b += 1
            case 0x5D: b = max(0, b - 1)
            case 0x7B:
                if p == 0 && b == 0 { return col }
            default:
                break
            }
        }
        return nil
    }

    private static func bracketParenBalanceDelta(_ line: String) -> Int {
        var delta = 0
        for b in line.utf8 {
            if b == 0x28 || b == 0x5B || b == 0x7B {
                delta += 1
            } else if b == 0x29 || b == 0x5D || b == 0x7D {
                delta -= 1
            }
        }
        return delta
    }

    private static func findExpressionEndLine(strippedLines: [String], startIndex: Int) -> Int {
        var balance = 0
        var idx = startIndex
        while idx < strippedLines.count {
            let line = strippedLines[idx]
            balance += bracketParenBalanceDelta(line)
            let trimmed = line.trimmingCharacters(in: .whitespaces)
            let continues = balance > 0
                || trimmed.hasSuffix("=")
                || trimmed.hasSuffix("=>")
                || trimmed.hasSuffix("\\")
            if !continues {
                return idx + 1
            }
            idx += 1
        }
        return strippedLines.count
    }

    private static func suffixAfterUTF8Column(_ line: String, column: Int) -> String {
        let bytes = Array(line.utf8)
        guard column < bytes.count else { return "" }
        return String(decoding: bytes[column...], as: UTF8.self)
    }
}

