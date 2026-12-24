import Foundation

/// One file of a revision, with what is needed to extract and resolve the candidates of a line range in it.
struct StaticFileContext {
    let index: StaticSymbolIndex
    let path: String
    let strippedLines: [String]
    let language: StaticCodeLanguage
    let imports: FileImports
    let symbols: [StaticSymbol]

    init?(index: StaticSymbolIndex, path: String) {
        guard let strippedLines = index.strippedLines(for: path) else { return nil }
        self.index = index
        self.path = path
        self.strippedLines = strippedLines
        self.language = index.language(for: path)
        self.imports = index.importsByPath[path] ?? .empty
        self.symbols = index.symbols(in: path)
    }

    /// The local bindings and declarations inside `symbol`.
    func localScope(of symbol: StaticSymbol) -> LocalScopeInfo {
        let signature: ClosedRange<Int>? = (symbol.kind == .function || symbol.kind == .method)
            ? (symbol.startLine...symbol.signatureEndLine)
            : nil
        return StaticLocalBindingExtractor.extract(
            strippedLines: strippedLines,
            language: language,
            scopeRange: symbol.startLine...symbol.endLine,
            signatureRange: signature,
            containerProperties: index.propertyTypes(forContainer: Self.bindingContainer(of: symbol))
        )
    }

    /// The type whose properties are visible inside `symbol`.
    static func bindingContainer(of symbol: StaticSymbol) -> String? {
        symbol.kind == .type ? symbol.qualifiedName : symbol.container
    }

    /// Hides the declaration header of `symbol` on each of its lines that `included` accepts.
    func maskSignature(of symbol: StaticSymbol, into prefixes: inout [Int: Int], where included: (Int) -> Bool) {
        for line in symbol.startLine...symbol.signatureEndLine where included(line) {
            let prefixLength: Int
            if line < symbol.signatureEndLine {
                prefixLength = (line >= 1 && line <= strippedLines.count) ? strippedLines[line - 1].utf8.count : 0
            } else {
                prefixLength = symbol.bodyStartColumn
            }
            prefixes[line] = max(prefixes[line] ?? 0, prefixLength)
        }
    }

    func candidates(in lineRange: ClosedRange<Int>, filter: StaticCandidateFilter) -> [StaticEdgeCandidate] {
        var filter = filter
        filter.importedNamespaces = Set(imports.namespaceBindings.keys)
        return StaticDependencyTracer.extractEdgeCandidates(
            strippedLines: strippedLines, language: language, lineRange: lineRange, filter: filter)
    }

    /// The symbols `candidate` can stand for, seen from inside `enclosing` with `scope`'s bindings.
    func targets(
        of candidate: StaticEdgeCandidate,
        enclosing: StaticSymbol?,
        container: String?,
        scope: LocalScopeInfo
    ) -> [StaticSymbol] {
        StaticTargetResolver.resolve(
            candidate: candidate,
            in: StaticResolutionContext(
                fromPath: path,
                fromLanguage: language,
                enclosingSymbolID: enclosing?.id,
                enclosingContainer: container,
                scope: scope,
                fileImports: imports
            ),
            index: index
        )
    }

    /// Every resolvable call and reference made by `symbol` itself.
    func outgoingEdges(of symbol: StaticSymbol) -> [(StaticEdgeCandidate, [StaticSymbol])] {
        var filter = StaticCandidateFilter(skippedLines: imports.importLines)
        if symbol.kind == .type {
            // For a `.type` symbol, NEVER scan lines inside child methods/functions/nested types
            // (so referencing or instantiating a type never leaks calls from unrelated methods).
            for child in symbols where child.id != symbol.id
                && child.startLine >= symbol.startLine
                && child.endLine <= symbol.endLine
                && child.kind != .property {
                filter.skippedLines.formUnion(child.startLine...child.endLine)
            }
        }
        maskSignature(of: symbol, into: &filter.maskedSignaturePrefixes) { _ in true }

        let scope = localScope(of: symbol)
        filter.knownTypedReceivers = Set(scope.localTypes.keys)
        let container = Self.bindingContainer(of: symbol)
        return candidates(in: symbol.signatureEndLine...symbol.endLine, filter: filter).compactMap { candidate in
            let found = targets(of: candidate, enclosing: symbol, container: container, scope: scope)
            return found.isEmpty ? nil : (candidate, found)
        }
    }
}
