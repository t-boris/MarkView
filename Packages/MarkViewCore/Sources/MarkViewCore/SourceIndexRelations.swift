import Foundation

enum SourceIndexRelations {
    static func affected(
        files: [String: IndexedSourceFile], paths: Set<String>, edited: Set<String>, old: [String: IndexedSourceFile],
        relations: [IndexedSourceRelation]
    ) -> Set<String> {
        if !edited.isEmpty && old.isEmpty { return Set(files.keys) }
        let changedTargets = edited.filter { old[$0]?.symbols != files[$0]?.symbols }
        let definitions = Set(changedTargets.flatMap { path in
            ((old[path]?.symbols ?? []) + (files[path]?.symbols ?? [])).map(\.name)
        })
        var affected = paths
        for relation in relations where changedTargets.contains(relation.targetPath) { affected.insert(relation.source.filePath) }
        if !definitions.isEmpty {
            for (path, file) in files where file.calls.contains(where: { definitions.contains($0.name) }) {
                affected.insert(path)
            }
        }
        return affected
    }

    static func make(
        files: [String: IndexedSourceFile], links: SourceLinks, paths: Set<String>? = nil,
        previous: [IndexedSourceRelation] = []
    ) -> [IndexedSourceRelation] {
        var packages: [String: [String: [StaticSymbol]]] = [:]
        for (path, file) in files where file.package != nil && !path.hasSuffix("_test.go") {
            let folder = (path as NSString).deletingLastPathComponent
            for symbol in file.symbols where symbol.kind == .function && symbol.container == nil {
                packages[folder, default: [:]][symbol.name, default: []].append(symbol)
            }
        }
        var members: [String: [StaticSymbol]] = [:]
        for file in files.values {
            for symbol in file.symbols where symbol.kind == .method {
                guard let container = symbol.container else { continue }
                members[container + "." + symbol.name, default: []].append(symbol)
            }
        }
        // Links to tables are read from every file each time: a schema change moves them in files that did not change.
        var found = Set(paths.map { selected in
            previous.filter { !selected.contains($0.source.filePath) && !SourceSQL.isSQL($0.targetPath) }
        } ?? [])
        addTableReferences(files: files, to: &found)
        for path in (paths ?? Set(files.keys)).sorted() {
            guard let source = files[path] else { continue }
            let imports = links.imports[path] ?? []
            for item in imports {
                guard let target = item.file, target != path else { continue }
                found.insert(.init(kind: .imports, source: .init(filePath: path, line: item.line),
                                   sourceDeclaration: nil, targetPath: target, targetDeclaration: nil, name: item.name))
            }
            for item in links.references[path] ?? [] {
                let declarations = files[item.file]?.symbols.filter { $0.kind == .type && $0.qualifiedName == item.name } ?? []
                let origin = source.symbols.filter { ($0.startLine...$0.endLine).contains(item.line) }
                    .min { ($0.endLine - $0.startLine, $0.id) < ($1.endLine - $1.startLine, $1.id) }
                found.insert(.init(kind: .references, source: .init(filePath: path, line: item.line),
                                   sourceDeclaration: origin?.id, targetPath: item.file,
                                   targetDeclaration: declarations.count == 1 ? declarations.first?.id : nil, name: item.name))
            }
            let own = packages[(path as NSString).deletingLastPathComponent] ?? [:]
            let spaces = CallSpaces(packages: packages, package: source.package == nil ? [:] : own, members: members)
            addCalls(source: source, files: files, imports: imports, links: links, spaces: spaces, to: &found)
        }
        return found.sorted {
            ($0.source.filePath, $0.source.line, $0.targetPath, $0.kind.rawValue, $0.name) <
                ($1.source.filePath, $1.source.line, $1.targetPath, $1.kind.rawValue, $1.name)
        }
    }

    /// Ties SQL text to the file that declares each table it names. A table declared more than once (a schema and its
    /// migrations) is reached at its first declaration.
    private static func addTableReferences(files: [String: IndexedSourceFile], to found: inout Set<IndexedSourceRelation>) {
        var declared: [String: StaticSymbol] = [:]
        for path in files.keys.sorted() where SourceSQL.isSQL(path) {
            for symbol in files[path]?.symbols ?? [] where declared[symbol.name] == nil { declared[symbol.name] = symbol }
        }
        guard !declared.isEmpty else { return }
        for (path, file) in files {
            for use in file.tables {
                guard let table = declared[use.table], table.path != path else { continue }
                let origin = file.symbols.filter { ($0.startLine...$0.endLine).contains(use.line) }
                    .min { ($0.endLine - $0.startLine, $0.id) < ($1.endLine - $1.startLine, $1.id) }
                found.insert(.init(kind: .references, source: .init(filePath: path, line: use.line),
                                   sourceDeclaration: origin?.id, targetPath: table.path, targetDeclaration: table.id,
                                   name: use.table))
            }
        }
    }

    /// Where a call may land outside its own file: an imported package, the caller's own package, or its own type.
    private struct CallSpaces {
        let packages: [String: [String: [StaticSymbol]]]
        let package: [String: [StaticSymbol]]
        let members: [String: [StaticSymbol]]
    }

    /// The declarations a script's call on an imported name stands for: in the imported file, or in the files that
    /// one passes on (a barrel).
    private static func scriptTargets(
        of call: IndexedCallSite, binding: (file: String, name: String), files: [String: IndexedSourceFile],
        passedOn: [SourceImport]
    ) -> [StaticSymbol] {
        func search(_ path: String) -> [StaticSymbol] {
            let symbols = (files[path]?.symbols ?? []).filter { $0.kind != .type }
            guard call.receiver == nil else {
                // `module.function()`, `object.method()` on an imported object, `Class.staticMethod()`.
                let named = symbols.filter { $0.name == call.name }
                let members = named.filter { $0.container == binding.name }
                return members.isEmpty ? named : members
            }
            if binding.name.isEmpty {
                let exported = symbols.filter { $0.isDefaultExport }
                return exported.isEmpty ? symbols.filter { $0.container == nil && $0.name == call.name } : exported
            }
            return symbols.filter { $0.container == nil && $0.name == binding.name }
        }
        let direct = search(binding.file)
        if !direct.isEmpty { return direct }
        return Set(passedOn.compactMap(\.file)).sorted().flatMap(search)
    }

    private static func addCalls(
        source: IndexedSourceFile, files: [String: IndexedSourceFile], imports: [SourceImport],
        links: SourceLinks, spaces: CallSpaces, to found: inout Set<IndexedSourceRelation>
    ) {
        let callerByID = Dictionary(source.symbols.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        let packageImports = imports.reduce(into: [String: Set<String>]()) { names, item in
            guard case .folder(let target) = item.target, let package = files[target]?.package?.name else { return }
            let binding = item.binding ?? package
            guard binding != "_", binding != "." else { return }
            names[binding, default: []].insert((target as NSString).deletingLastPathComponent)
        }
        let local = Dictionary(grouping: source.symbols.filter { $0.kind == .function || $0.kind == .method }, by: \.name)
        var imported: [String: (file: String, name: String)] = [:]
        for item in imports {
            guard let file = item.file else { continue }
            for (local, name) in item.names ?? [:] { imported[local] = (file, name) }
        }
        for call in source.calls {
            guard let caller = callerByID[call.caller] else { continue }
            var targets: [StaticSymbol]
            if let binding = imported[call.receiver ?? call.name], local[call.name] == nil || call.receiver != nil {
                targets = scriptTargets(of: call, binding: binding, files: files, passedOn: links.imports[binding.file] ?? [])
            } else if let receiver = call.receiver {
                if let known = packageImports[receiver], known.count == 1, let target = known.first {
                    targets = spaces.packages[target]?[call.name] ?? []
                } else {
                    let owner = receiver == "self" || receiver == "this" ? caller.container : receiver
                    targets = (local[call.name] ?? []).filter { $0.container == owner && $0.container != nil }
                    if targets.isEmpty, let owner { targets = spaces.members[owner + "." + call.name] ?? [] }
                }
            } else {
                targets = (local[call.name] ?? []).filter { $0.container == nil || $0.container == caller.container }
                if targets.isEmpty, let container = caller.container { targets = spaces.members[container + "." + call.name] ?? [] }
                if targets.isEmpty { targets = spaces.package[call.name] ?? [] }
            }
            guard targets.count == 1, let target = targets.first else { continue }
            found.insert(.init(kind: .calls, source: .init(filePath: caller.path, line: call.line),
                               sourceDeclaration: caller.id, targetPath: target.path, targetDeclaration: target.id, name: call.name))
        }
    }
}
