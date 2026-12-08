import Foundation

// MARK: - Lightweight Local & Property Type Binding Extractor

struct LocalScopeInfo {
    let localTypes: [String: String]
    let localDeclaredNames: Set<String>
}

enum StaticLocalBindingExtractor {
    private static let primitiveTypes: Set<String> = [
        "String", "Int", "Int8", "Int16", "Int32", "Int64", "UInt", "UInt8", "UInt16",
        "UInt32", "UInt64", "Double", "Float", "Bool", "Character", "Array",
        "Dictionary", "Set", "Optional", "Any", "AnyObject", "Void", "Never", "Error",
        "Result", "Data", "URL", "Date", "UUID", "Number", "Object", "Promise",
        "Boolean", "Function", "Map", "RegExp", "List", "Dict", "Tuple", "Sequence"
    ]

    static func extract(
        strippedLines: [String],
        language: StaticCodeLanguage,
        scopeRange: ClosedRange<Int>,
        signatureRange: ClosedRange<Int>?,
        containerProperties: [String: String]
    ) -> LocalScopeInfo {
        var types = containerProperties
        var declaredNames = Set<String>()

        let low = max(1, scopeRange.lowerBound)
        let high = min(strippedLines.count, scopeRange.upperBound)
        guard low <= high else {
            return LocalScopeInfo(localTypes: types, localDeclaredNames: declaredNames)
        }

        // 1. Extract parameter names & types from the signature range
        if let sigRange = signatureRange {
            let sigLow = max(low, sigRange.lowerBound)
            let sigHigh = min(high, sigRange.upperBound)
            if sigLow <= sigHigh {
                let sigText = (sigLow...sigHigh).map { strippedLines[$0 - 1] }.joined(separator: " ")
                extractParameters(fromSignature: sigText, language: language, types: &types, declaredNames: &declaredNames)
            }
        }

        // 2. Scan body lines for local variable declarations and type bindings
        let bodyLow = signatureRange.map { $0.upperBound + 1 } ?? low
        if bodyLow <= high {
            for lineNum in bodyLow...high {
                let tokens = StaticLexer.tokenize(line: strippedLines[lineNum - 1])
                guard !tokens.isEmpty else { continue }
                extractLocalLineBindings(tokens: tokens, language: language, types: &types, declaredNames: &declaredNames)
            }
        }

        return LocalScopeInfo(localTypes: types, localDeclaredNames: declaredNames)
    }

    static func extractSelfPropertyBinding(tokens: [StaticToken]) -> (String, String)? {
        // Matches `self.prop = TypeName(...)` or `this.prop = new TypeName(...)`
        guard tokens.count >= 5,
              (tokens[0].kind == .identifier("self") || tokens[0].kind == .identifier("this")),
              tokens[1].kind == .dot,
              case .identifier(let propName) = tokens[2].kind,
              tokens[3].kind == .assign else { return nil }
        if let typeName = inferTypeFromRHS(tokens: tokens, rhsStart: 4) {
            return (propName, typeName)
        }
        return nil
    }

    static func inferPropertyTypeFromTokens(
        tokens: [StaticToken],
        propertyName: String,
        language: StaticCodeLanguage
    ) -> String? {
        guard let nameIdx = tokens.firstIndex(where: { $0.kind == .identifier(propertyName) }) else {
            return nil
        }
        if let inferred = inferTypeFromAssignment(tokens: tokens, nameIndex: nameIdx) {
            return inferred
        }
        // C/Java/C# `TypeName propName`
        if language == .cFamily && nameIdx >= 1,
           case .identifier(let typeCand) = tokens[nameIdx - 1].kind,
           isUserTypeName(typeCand) {
            return typeCand
        }
        return nil
    }

    static func inferTypeFromAssignment(tokens: [StaticToken], nameIndex: Int) -> String? {
        // Check explicit annotation `name: TypeName`
        if nameIndex + 2 < tokens.count && tokens[nameIndex + 1].kind == .colon {
            var typeIdx = nameIndex + 2
            while typeIdx < tokens.count && tokens[typeIdx].kind == .other { typeIdx += 1 }
            if typeIdx < tokens.count, case .identifier(let typeCand) = tokens[typeIdx].kind {
                if isUserTypeName(typeCand) {
                    return typeCand
                }
            }
        }
        // Check RHS constructor `name ... = [new] TypeName(...)` or `TypeName.shared`
        for idx in (nameIndex + 1)..<tokens.count where tokens[idx].kind == .assign {
            return inferTypeFromRHS(tokens: tokens, rhsStart: idx + 1)
        }
        return nil
    }

    private static func inferTypeFromRHS(tokens: [StaticToken], rhsStart: Int) -> String? {
        guard rhsStart < tokens.count else { return nil }
        var idx = rhsStart
        if tokens[idx].kind == .identifier("await") || tokens[idx].kind == .identifier("try") {
            idx += 1
        }
        if idx < tokens.count && tokens[idx].kind == .identifier("new") {
            idx += 1
        }
        guard idx < tokens.count, case .identifier(let cand) = tokens[idx].kind, isUserTypeName(cand) else {
            return nil
        }
        // `TypeName(...)` or `TypeName<T>(...)` or `TypeName{}` or `TypeName.shared`
        var next = idx + 1
        if next < tokens.count && tokens[next].kind == .langle {
            var depth = 0
            while next < tokens.count {
                if tokens[next].kind == .langle { depth += 1 }
                else if tokens[next].kind == .rangle {
                    depth -= 1
                    if depth == 0 { next += 1; break }
                }
                next += 1
            }
        }
        if next < tokens.count {
            if tokens[next].kind == .lparen || tokens[next].kind == .lbrace {
                return cand
            }
            if tokens[next].kind == .dot && next + 1 < tokens.count,
               case .identifier(let member) = tokens[next + 1].kind,
               ["shared", "default", "current", "standard", "instance"].contains(member) {
                return cand
            }
        }
        return nil
    }

    private static func extractParameters(
        fromSignature signature: String,
        language: StaticCodeLanguage,
        types: inout [String: String],
        declaredNames: inout Set<String>
    ) {
        let tokens = StaticLexer.tokenize(line: signature)
        guard let openIdx = tokens.firstIndex(where: { $0.kind == .lparen }) else { return }
        var depth = 0
        var closeIdx = tokens.count
        for i in openIdx..<tokens.count {
            if tokens[i].kind == .lparen { depth += 1 }
            else if tokens[i].kind == .rparen {
                depth -= 1
                if depth == 0 { closeIdx = i; break }
            }
        }
        guard openIdx + 1 < closeIdx else { return }

        // Split parameter list on top-level commas
        var segments: [[StaticToken]] = []
        var current: [StaticToken] = []
        var nested = 0
        for i in (openIdx + 1)..<closeIdx {
            let tok = tokens[i]
            switch tok.kind {
            case .lparen, .lbracket, .langle, .lbrace:
                nested += 1
                current.append(tok)
            case .rparen, .rbracket, .rangle, .rbrace:
                nested = max(0, nested - 1)
                current.append(tok)
            case .comma where nested == 0:
                if !current.isEmpty { segments.append(current); current = [] }
            default:
                current.append(tok)
            }
        }
        if !current.isEmpty { segments.append(current) }

        for seg in segments {
            // `name: Type` or `label name: Type` (Swift, TS, Python, Rust, Kotlin)
            if let colonIdx = seg.firstIndex(where: { $0.kind == .colon }), colonIdx >= 1 {
                if case .identifier(let paramName) = seg[colonIdx - 1].kind,
                   paramName != "_" && paramName != "self" && paramName != "this" {
                    declaredNames.insert(paramName)
                    var tIdx = colonIdx + 1
                    while tIdx < seg.count {
                        if case .identifier(let mod) = seg[tIdx].kind,
                           ["inout", "escaping", "some", "any", "mut"].contains(mod) {
                            tIdx += 1
                            continue
                        }
                        if seg[tIdx].kind == .other {
                            tIdx += 1
                            continue
                        }
                        break
                    }
                    if tIdx < seg.count, case .identifier(let typeCand) = seg[tIdx].kind, isUserTypeName(typeCand) {
                        types[paramName] = typeCand
                    }
                }
            } else if language == .go {
                // Go: `name *TypeName` or `name TypeName`
                if seg.count >= 2, case .identifier(let paramName) = seg[0].kind {
                    declaredNames.insert(paramName)
                    if case .identifier(let typeCand) = seg.last?.kind, isUserTypeName(typeCand) {
                        types[paramName] = typeCand
                    }
                }
            } else if language == .cFamily {
                // Java/C#/C++: `TypeName paramName`
                if seg.count >= 2, case .identifier(let paramName) = seg.last?.kind {
                    declaredNames.insert(paramName)
                    for tok in seg.dropLast().reversed() {
                        if case .identifier(let typeCand) = tok.kind, isUserTypeName(typeCand) {
                            types[paramName] = typeCand
                            break
                        }
                    }
                }
            } else if let first = seg.first, case .identifier(let paramName) = first.kind,
                      paramName != "self" && paramName != "this" && paramName != "cls" {
                declaredNames.insert(paramName)
            }
        }
    }

    private static func extractLocalLineBindings(
        tokens: [StaticToken],
        language: StaticCodeLanguage,
        types: inout [String: String],
        declaredNames: inout Set<String>
    ) {
        // `let x = ...`, `var x = ...`, `const x = ...`, `val x = ...`, `if let x = ...`, `guard let x = ...`
        var idx = 0
        if idx < tokens.count,
           case .identifier(let first) = tokens[idx].kind,
           first == "if" || first == "guard" || first == "while" {
            idx += 1
        }
        if idx + 1 < tokens.count,
           case .identifier(let declKw) = tokens[idx].kind,
           (declKw == "let" || declKw == "var" || declKw == "const" || declKw == "val"),
           case .identifier(let varName) = tokens[idx + 1].kind {
            declaredNames.insert(varName)
            if let inferred = inferTypeFromAssignment(tokens: tokens, nameIndex: idx + 1) {
                types[varName] = inferred
            }
            return
        }

        // Python / Go short assignment: `name = TypeName(...)` or `name := TypeName{}`
        if (language == .python || language == .go) && tokens.count >= 3,
           case .identifier(let varName) = tokens[0].kind,
           tokens[1].kind == .assign || tokens[1].kind == .colon {
            declaredNames.insert(varName)
            if let inferred = inferTypeFromAssignment(tokens: tokens, nameIndex: 0) {
                types[varName] = inferred
            }
        }
    }

    private static func isUserTypeName(_ name: String) -> Bool {
        guard let first = name.first, first.isUppercase else { return false }
        return !primitiveTypes.contains(name)
    }
}

// MARK: - Strict Target Resolution (Zero File-Level Guesswork)

enum StaticTargetResolver {
    static func resolve(
        candidate: StaticEdgeCandidate,
        fromPath: String,
        fromLanguage: StaticCodeLanguage,
        enclosingSymbolID: String?,
        enclosingContainer: String?,
        localTypes: [String: String],
        localDeclaredNames: Set<String>,
        fileImports: FileImports,
        index: StaticSymbolIndex
    ) -> [StaticSymbol] {
        let targetName = candidate.targetName

        // Tier 1: Explicit receiver (`Receiver.member` / `self.member` / `helper.method` / `ns.func`)
        if let receiver = candidate.receiver {
            // 1a. `self` / `this` / `Self`
            if (receiver == "self" || receiver == "this" || receiver == "Self") && candidate.receiverChain.count == 1 {
                guard let container = enclosingContainer else { return [] }
                return matchInContainer(
                    container: container,
                    name: targetName,
                    preferredPath: fromPath,
                    excludingID: enclosingSymbolID,
                    index: index
                )
            }

            // 1b. Local variable or property with statically inferred type
            if let resolvedType = localTypes[receiver] {
                let matches = matchInContainer(
                    container: resolvedType,
                    name: targetName,
                    preferredPath: fromPath,
                    excludingID: enclosingSymbolID,
                    index: index
                )
                if !matches.isEmpty { return matches }
                if index.typeNames.contains(resolvedType) { return [] }
            }

            // 1c. Imported module namespace alias (`import * as ns from './path'` or `import mod`)
            let fullPrefix = candidate.receiverChain.joined(separator: ".")
            if let importedPath = fileImports.namespaceBindings[fullPrefix] ?? fileImports.namespaceBindings[receiver] {
                return matchInImportedFile(
                    path: importedPath,
                    name: targetName,
                    kind: candidate.kind,
                    excludingID: enclosingSymbolID,
                    index: index
                )
            }

            // 1d. Explicitly imported type/object alias (`import { TaxCalc as Calc } from './tax'`, then `Calc.compute()`)
            if let importedBinding = fileImports.namedBindings[receiver] {
                let containerName: String?
                if importedBinding.isDefault {
                    containerName = index.symbols(in: importedBinding.targetPath)
                        .first(where: { $0.isDefaultExport && $0.kind == .type })?.name
                } else {
                    containerName = importedBinding.originalName
                }
                if let containerName {
                    let matches = index.symbols(in: importedBinding.targetPath).filter {
                        $0.id != enclosingSymbolID
                            && matchesContainer($0.container, target: containerName)
                            && $0.name == targetName
                    }
                    if !matches.isEmpty { return sortDeterministically(matches) }
                }
                return []
            }

            // 1e. Capitalized type / enum / struct / class receiver (`TaxCalculator.computeTax`, `Outer.Inner.run`)
            if let first = receiver.first, first.isUppercase {
                let qualifiedType = candidate.receiverChain.allSatisfy { $0.first?.isUppercase == true }
                    ? fullPrefix
                    : receiver
                let matches = matchInContainer(
                    container: qualifiedType,
                    name: targetName,
                    preferredPath: fromPath,
                    excludingID: enclosingSymbolID,
                    index: index
                )
                if !matches.isEmpty { return matches }

                if qualifiedType != receiver {
                    let shortMatches = matchInContainer(
                        container: receiver,
                        name: targetName,
                        preferredPath: fromPath,
                        excludingID: enclosingSymbolID,
                        index: index
                    )
                    if !shortMatches.isEmpty { return shortMatches }
                }
                // Capitalized receiver had no match: never speculate across unrelated types.
                return []
            }

            // 1f. Singleton pattern (`TypeName.shared.method()`)
            if candidate.receiverChain.count >= 2,
               let firstType = candidate.receiverChain.first,
               firstType.first?.isUppercase == true,
               ["shared", "default", "current", "standard", "instance"].contains(receiver) {
                let matches = matchInContainer(
                    container: firstType,
                    name: targetName,
                    preferredPath: fromPath,
                    excludingID: enclosingSymbolID,
                    index: index
                )
                if !matches.isEmpty { return matches }
            }

            // Fall through to Tier 3 for lowercase unknown receiver on `.call`
            return resolveTier3InstanceMethod(
                candidate: candidate,
                excludingID: enclosingSymbolID,
                index: index
            )
        }

        // Chained member call without direct receiver identifier (e.g. `getEngine().computeTax()`) -> Tier 3
        if candidate.isMemberAccess {
            return resolveTier3InstanceMethod(
                candidate: candidate,
                excludingID: enclosingSymbolID,
                index: index
            )
        }

        // Tier 2: Unqualified / bare call or reference
        if localDeclaredNames.contains(targetName) && fileImports.namedBindings[targetName] == nil {
            return []
        }

        // 2a. Same container
        if let container = enclosingContainer {
            let sameContainer = matchInContainer(
                container: container,
                name: targetName,
                preferredPath: fromPath,
                excludingID: enclosingSymbolID,
                index: index
            )
            if !sameContainer.isEmpty {
                return expandTypeInitializersIfCall(sameContainer, kind: candidate.kind, index: index)
            }
        }

        // 2b. Same file (top-level symbol)
        let sameFile = index.symbols(in: fromPath).filter {
            $0.id != enclosingSymbolID && $0.container == nil && $0.name == targetName
        }
        if !sameFile.isEmpty {
            return expandTypeInitializersIfCall(sortDeterministically(sameFile), kind: candidate.kind, index: index)
        }

        // 2c. Explicitly imported symbol binding (`import { a as b } from './x'`, `from utils import compute_fee`)
        if let binding = fileImports.namedBindings[targetName] {
            let fileSyms = index.symbols(in: binding.targetPath).filter { $0.id != enclosingSymbolID }
            let matched: [StaticSymbol]
            if binding.isDefault {
                let defaults = fileSyms.filter { $0.isDefaultExport }
                if !defaults.isEmpty {
                    matched = defaults
                } else {
                    matched = fileSyms.filter { $0.container == nil && $0.name == targetName }
                }
            } else if let origName = binding.originalName {
                let topLevel = fileSyms.filter { $0.container == nil && $0.name == origName }
                matched = topLevel.isEmpty ? fileSyms.filter { $0.name == origName } : topLevel
            } else {
                matched = []
            }
            return expandTypeInitializersIfCall(sortDeterministically(matched), kind: candidate.kind, index: index)
        }

        // 2d. Language-scoped cross-file resolution
        // File-import-scoped languages (JS/TS, Python): NEVER resolve unqualified cross-file symbols without explicit import!
        if fromLanguage.isFileImportScoped {
            return []
        }

        // Module-scoped languages (Swift, Go, Rust, C-family, Other):
        let named = index.symbols(named: targetName).filter { $0.id != enclosingSymbolID }
        guard !named.isEmpty else { return [] }

        let topLevel = named.filter { $0.container == nil }
        if !topLevel.isEmpty {
            return expandTypeInitializersIfCall(sortDeterministically(topLevel), kind: candidate.kind, index: index)
        }

        // Uniquely named symbol across the project
        if named.count == 1 {
            return expandTypeInitializersIfCall(named, kind: candidate.kind, index: index)
        }

        return []
    }

    // MARK: Tier 3 (Unknown-receiver instance method call)

    private static func resolveTier3InstanceMethod(
        candidate: StaticEdgeCandidate,
        excludingID: String?,
        index: StaticSymbolIndex
    ) -> [StaticSymbol] {
        guard candidate.kind == .call else { return [] }
        let targetName = candidate.targetName
        guard targetName.count >= 4 else { return [] }
        guard !commonStdlibMethods.contains(targetName) else { return [] }

        let methods = index.symbols(named: targetName).filter {
            $0.kind == .method && $0.id != excludingID
        }
        guard !methods.isEmpty else { return [] }

        if methods.count == 1 {
            return methods
        }

        // Allow overloads ONLY if every matching method belongs to the exact same non-nil container type.
        let containers = Set(methods.compactMap(\.container))
        if containers.count == 1 && methods.allSatisfy({ $0.container != nil }) {
            return sortDeterministically(methods)
        }
        return []
    }

    // MARK: Resolution Helpers

    private static func matchInContainer(
        container: String,
        name: String,
        preferredPath: String,
        excludingID: String?,
        index: StaticSymbolIndex
    ) -> [StaticSymbol] {
        let candidates = index.symbols(named: name).filter { $0.id != excludingID }
        let exact = candidates.filter { $0.container == container }
        let matched: [StaticSymbol]
        if !exact.isEmpty {
            matched = exact
        } else {
            let suffix = ".\(container)"
            matched = candidates.filter { $0.container?.hasSuffix(suffix) == true }
        }
        guard !matched.isEmpty else { return [] }
        let inPreferred = matched.filter { $0.path == preferredPath }
        return sortDeterministically(inPreferred.isEmpty ? matched : inPreferred)
    }

    private static func matchInImportedFile(
        path: String,
        name: String,
        kind: StaticChainLink.LinkKind,
        excludingID: String?,
        index: StaticSymbolIndex
    ) -> [StaticSymbol] {
        let fileSyms = index.symbols(in: path).filter { $0.id != excludingID && $0.name == name }
        let topLevel = fileSyms.filter { $0.container == nil }
        let chosen = topLevel.isEmpty ? fileSyms : topLevel
        return expandTypeInitializersIfCall(sortDeterministically(chosen), kind: kind, index: index)
    }

    private static func matchesContainer(_ actual: String?, target: String) -> Bool {
        guard let actual else { return false }
        return actual == target || actual.hasSuffix(".\(target)")
    }

    /// When a `.call` targets a `.type` (e.g., `TaxCalculator(...)`), include its explicit initializer(s)
    /// (`init`, `constructor`, `__init__`) alongside the type symbol so constructor bodies are traced.
    private static func expandTypeInitializersIfCall(
        _ symbols: [StaticSymbol],
        kind: StaticChainLink.LinkKind,
        index: StaticSymbolIndex
    ) -> [StaticSymbol] {
        guard kind == .call else { return symbols }
        var out: [StaticSymbol] = []
        var seen = Set<String>()
        for sym in symbols {
            if sym.kind == .type {
                let initNames = ["init", "constructor", "__init__", sym.name]
                let inits = initNames.flatMap { initName in
                    index.symbols(named: initName).filter {
                        $0.kind == .method && matchesContainer($0.container, target: sym.qualifiedName)
                    }
                }
                for initSym in sortDeterministically(inits) where seen.insert(initSym.id).inserted {
                    out.append(initSym)
                }
            }
            if seen.insert(sym.id).inserted {
                out.append(sym)
            }
        }
        return out
    }

    private static func sortDeterministically(_ symbols: [StaticSymbol]) -> [StaticSymbol] {
        symbols.sorted { lhs, rhs in
            if lhs.path != rhs.path { return lhs.path < rhs.path }
            if lhs.startLine != rhs.startLine { return lhs.startLine < rhs.startLine }
            return lhs.qualifiedName < rhs.qualifiedName
        }
    }

    private static let commonStdlibMethods: Set<String> = [
        "map", "filter", "reduce", "forEach", "compactMap", "flatMap",
        "append", "insert", "remove", "removeAll", "removeFirst", "removeLast",
        "contains", "count", "first", "last", "sorted", "reversed", "enumerated",
        "joined", "split", "trimmingCharacters", "prefix", "suffix",
        "hasPrefix", "hasSuffix", "lowercased", "uppercased", "replacingOccurrences", "components",
        "push", "pop", "shift", "unshift", "slice", "splice", "concat",
        "keys", "values", "entries", "items", "then", "catch", "finally",
        "toString", "valueOf", "format", "encode", "decode", "hash",
        "equal", "equals", "close", "open", "read", "write", "send", "load", "save",
        "trim", "replace", "match", "test", "includes", "indexOf", "find",
        "some", "every", "flat", "startsWith", "endsWith", "substring", "substr",
        "charAt", "stringify", "parse", "update", "strip", "lower", "upper",
        "startswith", "endswith", "extend", "clear", "copy", "get", "set", "add", "delete"
    ]
}
