import Foundation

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

    /// Indexes every file of one revision; paths are visited in sorted order, so the result does not depend on `files`' order.
    public init(files: [String: RevisionFileContent]) {
        let sortedPaths = files.keys.sorted()
        var builder = Builder(knownPaths: Set(sortedPaths))
        for path in sortedPaths {
            guard let file = files[path] else { continue }
            builder.add(path: path, text: file.text)
        }

        self.allSymbols = builder.all
        self.symbolsByPath = builder.byPath
        self.symbolsByName = builder.byName
        self.symbolsByID = builder.byID
        self.typeNames = builder.types
        self.strippedLinesByPath = builder.strippedByPath
        self.languagesByPath = builder.languagesByPath
        self.importsByPath = builder.importsByPath
        self.containerPropertyTypes = builder.containerProperties
    }

    /// The tables of the index while the files are being read.
    private struct Builder {
        let knownPaths: Set<String>
        var all: [StaticSymbol] = []
        var byPath: [String: [StaticSymbol]] = [:]
        var byName: [String: [StaticSymbol]] = [:]
        var byID: [String: StaticSymbol] = [:]
        var types = Set<String>()
        var strippedByPath: [String: [String]] = [:]
        var languagesByPath: [String: StaticCodeLanguage] = [:]
        var importsByPath: [String: FileImports] = [:]
        var containerProperties: [String: [String: String]] = [:]

        mutating func add(path: String, text: String) {
            let language = StaticCodeLanguage.detect(path: path)
            languagesByPath[path] = language

            let strippedLines = StaticDependencyTracer.stripCommentsAndStrings(text, language: language)
            strippedByPath[path] = strippedLines

            let imports = StaticImportParser.parseImports(
                commentStrippedLines: StaticDependencyTracer.stripCommentsOnly(text, language: language),
                fromPath: path,
                language: language,
                knownPaths: knownPaths
            )
            importsByPath[path] = imports

            let extracted = StaticSymbolExtractor.extractSymbols(
                strippedLines: strippedLines,
                path: path,
                language: language,
                importLines: imports.importLines
            )
            byPath[path] = extracted.symbols
            extracted.symbols.forEach { register($0) }
            for (container, properties) in extracted.containerPropertyTypes {
                // The first file to give a property a type keeps it.
                containerProperties[container, default: [:]].merge(properties) { first, _ in first }
            }
        }

        private mutating func register(_ symbol: StaticSymbol) {
            all.append(symbol)
            byName[symbol.name, default: []].append(symbol)
            byID[symbol.id] = symbol
            if symbol.kind == .type {
                types.insert(symbol.name)
                types.insert(symbol.qualifiedName)
            }
        }
    }

    /// The symbols declared in `path`, in the order they were found.
    public func symbols(in path: String) -> [StaticSymbol] {
        symbolsByPath[path] ?? []
    }

    /// Every symbol of the revision with this simple name.
    public func symbols(named name: String) -> [StaticSymbol] {
        symbolsByName[name] ?? []
    }

    /// The lines of `path` with comments and string contents removed.
    public func strippedLines(for path: String) -> [String]? {
        strippedLinesByPath[path]
    }

    /// The language of `path`, detected from its name when the file was not indexed.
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
