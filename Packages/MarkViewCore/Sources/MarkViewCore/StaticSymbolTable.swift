import Foundation

/// The symbols of one file while it is being scanned, and the stack of the declarations that are still open.
struct StaticSymbolTable {
    /// A symbol whose end line or export flag can still change.
    struct Entry {
        let name: String
        let container: String?
        let kind: StaticSymbol.Kind
        let startLine: Int
        var endLine: Int
        let signatureEndLine: Int
        let bodyStartColumn: Int
        var isDefaultExport = false
    }

    struct Scope {
        enum Kind {
            /// `symbolIndex` is nil for a scope that only names a container (an extension, `impl` or namespace).
            case typeContainer(name: String, symbolIndex: Int?)
            case callable(symbolIndex: Int)

            var symbolIndex: Int? {
                switch self {
                case .typeContainer(_, let index): return index
                case .callable(let index): return index
                }
            }
        }

        /// Where the scope was opened: the header's indentation, or the brace depth inside it.
        let level: Int
        let kind: Kind
    }

    let path: String
    private(set) var entries: [Entry] = []
    private(set) var scopes: [Scope] = []
    var containerPropertyTypes: [String: [String: String]] = [:]

    init(path: String) {
        self.path = path
    }

    var containerName: String? {
        let names = scopes.compactMap { scope -> String? in
            if case .typeContainer(let name, _) = scope.kind { return name }
            return nil
        }
        return names.isEmpty ? nil : names.joined(separator: ".")
    }

    var isInsideCallable: Bool {
        scopes.contains {
            if case .callable = $0.kind { return true }
            return false
        }
    }

    /// Adds a symbol and returns its index.
    @discardableResult
    mutating func add(_ entry: Entry) -> Int {
        entries.append(entry)
        return entries.count - 1
    }

    mutating func openScope(_ kind: Scope.Kind, level: Int) {
        scopes.append(Scope(level: level, kind: kind))
    }

    /// Closes the innermost scopes that `isClosed` accepts, ending their symbols on `endLine`.
    mutating func closeScopes(endLine: Int, where isClosed: (Scope) -> Bool) {
        while let top = scopes.last, isClosed(top) {
            scopes.removeLast()
            end(top, on: endLine)
        }
    }

    /// Marks every top-level symbol called `name` as the file's default export.
    mutating func markDefaultExport(named name: String) {
        for index in entries.indices where entries[index].name == name && entries[index].container == nil {
            entries[index].isDefaultExport = true
        }
    }

    /// Records `self.attr = TypeName(...)` found inside a method as the type of the container's property.
    mutating func recordSelfPropertyBinding(line: String) {
        guard let container = containerName, isInsideCallable else { return }
        let tokens = StaticLexer.tokenize(line: line)
        if let (property, typeName) = StaticLocalBindingExtractor.extractSelfPropertyBinding(tokens: tokens) {
            containerPropertyTypes[container, default: [:]][property] = typeName
        }
    }

    /// Ends whatever is still open at the end of the file and returns the finished symbols.
    mutating func finish(endLine: Int) -> SymbolExtractionResult {
        for scope in scopes {
            end(scope, on: endLine)
        }
        let symbols = entries.map {
            StaticSymbol(
                declaration: StaticSymbolDeclaration(
                    name: $0.name, container: $0.container, kind: $0.kind, isDefaultExport: $0.isDefaultExport),
                path: path,
                lines: StaticSymbolLines(
                    start: $0.startLine, end: $0.endLine,
                    signatureEnd: $0.signatureEndLine, bodyStartColumn: $0.bodyStartColumn)
            )
        }
        return SymbolExtractionResult(symbols: symbols, containerPropertyTypes: containerPropertyTypes)
    }

    private mutating func end(_ scope: Scope, on line: Int) {
        guard let index = scope.kind.symbolIndex else { return }
        entries[index].endLine = max(entries[index].startLine, line)
    }
}
