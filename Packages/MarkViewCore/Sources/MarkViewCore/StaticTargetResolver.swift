// MARK: - Strict Target Resolution (Zero File-Level Guesswork)

/// Where a candidate was found: its file, the symbol around it and the names visible there.
struct StaticResolutionContext {
    let fromPath: String
    let fromLanguage: StaticCodeLanguage
    let enclosingSymbolID: String?
    let enclosingContainer: String?
    let scope: LocalScopeInfo
    let fileImports: FileImports
}

enum StaticTargetResolver {
    static func resolve(
        candidate: StaticEdgeCandidate,
        in context: StaticResolutionContext,
        index: StaticSymbolIndex
    ) -> [StaticSymbol] {
        StaticResolution(candidate: candidate, context: context, index: index).targets()
    }
}

/// The resolution of one candidate, tier by tier.
private struct StaticResolution {
    let candidate: StaticEdgeCandidate
    let context: StaticResolutionContext
    let index: StaticSymbolIndex

    private var targetName: String { candidate.targetName }

    func targets() -> [StaticSymbol] {
        // Tier 1: Explicit receiver (`Receiver.member` / `self.member` / `helper.method` / `ns.func`)
        if let receiver = candidate.receiver {
            return targets(onReceiver: receiver)
        }
        // Chained member call without direct receiver identifier (e.g. `getEngine().computeTax()`) -> Tier 3
        if candidate.isMemberAccess {
            return instanceMethodTargets()
        }
        // Tier 2: Unqualified / bare call or reference
        return unqualifiedTargets()
    }

    // MARK: Tier 1 (Explicit receiver)

    private func targets(onReceiver receiver: String) -> [StaticSymbol] {
        // 1a. `self` / `this` / `Self`
        if ["self", "this", "Self"].contains(receiver) && candidate.receiverChain.count == 1 {
            guard let container = context.enclosingContainer else { return [] }
            return members(of: container)
        }

        // 1b. Local variable or property with statically inferred type
        if let typed = inferredTypeTargets(receiver) { return typed }

        // 1c. Imported module namespace alias (`import * as ns from './path'` or `import mod`)
        let fullPrefix = candidate.receiverChain.joined(separator: ".")
        let namespaces = context.fileImports.namespaceBindings
        if let importedPath = namespaces[fullPrefix] ?? namespaces[receiver] {
            return targets(inImportedFile: importedPath)
        }

        // 1d. Explicitly imported type/object alias (`import { TaxCalc as Calc } from './tax'`, then `Calc.compute()`)
        if let binding = context.fileImports.namedBindings[receiver] {
            return targets(onImported: binding)
        }

        // 1e. Capitalized type / enum / struct / class receiver (`TaxCalculator.computeTax`, `Outer.Inner.run`)
        if receiver.first?.isUppercase == true {
            return targets(onType: receiver, fullPrefix: fullPrefix)
        }

        // 1f. Singleton pattern (`TypeName.shared.method()`)
        let singleton = singletonTargets(receiver)
        if !singleton.isEmpty { return singleton }

        // Fall through to Tier 3 for lowercase unknown receiver on `.call`
        return instanceMethodTargets()
    }

    /// nil when the receiver's type says nothing, so the next tier is tried. A project type without the member ends the search.
    private func inferredTypeTargets(_ receiver: String) -> [StaticSymbol]? {
        guard let type = context.scope.localTypes[receiver] else { return nil }
        let matches = members(of: type)
        if !matches.isEmpty { return matches }
        return index.typeNames.contains(type) ? [] : nil
    }

    private func targets(onImported binding: ImportedSymbolBinding) -> [StaticSymbol] {
        let imported = index.symbols(in: binding.targetPath)
        let containerName = binding.isDefault
            ? imported.first(where: { $0.isDefaultExport && $0.kind == .type })?.name
            : binding.originalName
        guard let containerName else { return [] }
        let matches = imported.filter {
            $0.id != context.enclosingSymbolID
                && Self.matchesContainer($0.container, target: containerName)
                && $0.name == targetName
        }
        return Self.sortDeterministically(matches)
    }

    /// A capitalized receiver without a match ends the search: never speculate across unrelated types.
    private func targets(onType receiver: String, fullPrefix: String) -> [StaticSymbol] {
        let qualifiedType = candidate.receiverChain.allSatisfy { $0.first?.isUppercase == true }
            ? fullPrefix
            : receiver
        let matches = members(of: qualifiedType)
        if !matches.isEmpty || qualifiedType == receiver { return matches }
        return members(of: receiver)
    }

    private func singletonTargets(_ receiver: String) -> [StaticSymbol] {
        guard candidate.receiverChain.count >= 2,
              let firstType = candidate.receiverChain.first,
              firstType.first?.isUppercase == true,
              ["shared", "default", "current", "standard", "instance"].contains(receiver) else { return [] }
        return members(of: firstType)
    }

    // MARK: Tier 2 (Unqualified call or reference)

    private func unqualifiedTargets() -> [StaticSymbol] {
        let binding = context.fileImports.namedBindings[targetName]
        if context.scope.localDeclaredNames.contains(targetName) && binding == nil {
            return []
        }

        // 2a. Same container
        if let container = context.enclosingContainer {
            let sameContainer = members(of: container)
            if !sameContainer.isEmpty { return expandTypeInitializersIfCall(sameContainer) }
        }

        // 2b. Same file (top-level symbol)
        let sameFile = index.symbols(in: context.fromPath).filter {
            $0.id != context.enclosingSymbolID && $0.container == nil && $0.name == targetName
        }
        if !sameFile.isEmpty {
            return expandTypeInitializersIfCall(Self.sortDeterministically(sameFile))
        }

        // 2c. Explicitly imported symbol binding (`import { a as b } from './x'`, `from utils import compute_fee`)
        if let binding {
            return expandTypeInitializersIfCall(Self.sortDeterministically(symbols(boundBy: binding)))
        }

        // 2d. Language-scoped cross-file resolution
        // File-import-scoped languages (JS/TS, Python): NEVER resolve unqualified cross-file symbols without explicit import!
        if context.fromLanguage.isFileImportScoped {
            return []
        }
        return moduleWideTargets()
    }

    private func symbols(boundBy binding: ImportedSymbolBinding) -> [StaticSymbol] {
        let fileSyms = index.symbols(in: binding.targetPath).filter { $0.id != context.enclosingSymbolID }
        if binding.isDefault {
            let defaults = fileSyms.filter { $0.isDefaultExport }
            return defaults.isEmpty ? fileSyms.filter { $0.container == nil && $0.name == targetName } : defaults
        }
        guard let originalName = binding.originalName else { return [] }
        let topLevel = fileSyms.filter { $0.container == nil && $0.name == originalName }
        return topLevel.isEmpty ? fileSyms.filter { $0.name == originalName } : topLevel
    }

    /// Module-scoped languages (Swift, Go, Rust, C-family, Other): a top-level symbol, or a name unique in the project.
    private func moduleWideTargets() -> [StaticSymbol] {
        let named = index.symbols(named: targetName).filter { $0.id != context.enclosingSymbolID }
        let topLevel = named.filter { $0.container == nil }
        if !topLevel.isEmpty {
            return expandTypeInitializersIfCall(Self.sortDeterministically(topLevel))
        }
        return named.count == 1 ? expandTypeInitializersIfCall(named) : []
    }

    // MARK: Tier 3 (Unknown-receiver instance method call)

    private func instanceMethodTargets() -> [StaticSymbol] {
        guard candidate.kind == .call, targetName.count >= 4,
              !Self.commonStdlibMethods.contains(targetName) else { return [] }

        let methods = index.symbols(named: targetName).filter {
            $0.kind == .method && $0.id != context.enclosingSymbolID
        }
        if methods.count <= 1 {
            return methods
        }

        // Allow overloads ONLY if every matching method belongs to the exact same non-nil container type.
        let containers = Set(methods.compactMap(\.container))
        if containers.count == 1 && methods.allSatisfy({ $0.container != nil }) {
            return Self.sortDeterministically(methods)
        }
        return []
    }

    // MARK: Resolution Helpers

    /// The members of `container` named like the target, those of the candidate's own file first.
    private func members(of container: String) -> [StaticSymbol] {
        let candidates = index.symbols(named: targetName).filter { $0.id != context.enclosingSymbolID }
        var matched = candidates.filter { $0.container == container }
        if matched.isEmpty {
            let suffix = ".\(container)"
            matched = candidates.filter { $0.container?.hasSuffix(suffix) == true }
        }
        let inPreferred = matched.filter { $0.path == context.fromPath }
        return Self.sortDeterministically(inPreferred.isEmpty ? matched : inPreferred)
    }

    private func targets(inImportedFile path: String) -> [StaticSymbol] {
        let fileSyms = index.symbols(in: path).filter { $0.id != context.enclosingSymbolID && $0.name == targetName }
        let topLevel = fileSyms.filter { $0.container == nil }
        let chosen = topLevel.isEmpty ? fileSyms : topLevel
        return expandTypeInitializersIfCall(Self.sortDeterministically(chosen))
    }

    /// When a `.call` targets a `.type` (e.g., `TaxCalculator(...)`), include its explicit initializer(s)
    /// (`init`, `constructor`, `__init__`) alongside the type symbol so constructor bodies are traced.
    private func expandTypeInitializersIfCall(_ symbols: [StaticSymbol]) -> [StaticSymbol] {
        guard candidate.kind == .call else { return symbols }
        var seen = Set<String>()
        let expanded = symbols.flatMap { symbol in
            symbol.kind == .type ? initializers(of: symbol) + [symbol] : [symbol]
        }
        return expanded.filter { seen.insert($0.id).inserted }
    }

    private func initializers(of type: StaticSymbol) -> [StaticSymbol] {
        let initializers = ["init", "constructor", "__init__", type.name].flatMap { name in
            index.symbols(named: name).filter {
                $0.kind == .method && Self.matchesContainer($0.container, target: type.qualifiedName)
            }
        }
        return Self.sortDeterministically(initializers)
    }

    private static func matchesContainer(_ actual: String?, target: String) -> Bool {
        guard let actual else { return false }
        return actual == target || actual.hasSuffix(".\(target)")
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
