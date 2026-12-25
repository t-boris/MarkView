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
        var found = Set(paths.map { selected in previous.filter { !selected.contains($0.source.filePath) } } ?? [])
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
            addCalls(source: source, files: files, imports: imports, packages: packages, to: &found)
        }
        return found.sorted {
            ($0.source.filePath, $0.source.line, $0.targetPath, $0.kind.rawValue, $0.name) <
                ($1.source.filePath, $1.source.line, $1.targetPath, $1.kind.rawValue, $1.name)
        }
    }

    private static func addCalls(
        source: IndexedSourceFile, files: [String: IndexedSourceFile], imports: [SourceImport],
        packages: [String: [String: [StaticSymbol]]], to found: inout Set<IndexedSourceRelation>
    ) {
        let callerByID = Dictionary(source.symbols.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        let packageImports = imports.reduce(into: [String: Set<String>]()) { names, item in
            guard case .folder(let target) = item.target, let package = files[target]?.package?.name else { return }
            let binding = item.binding ?? package
            guard binding != "_", binding != "." else { return }
            names[binding, default: []].insert((target as NSString).deletingLastPathComponent)
        }
        let local = Dictionary(grouping: source.symbols.filter { $0.kind == .function || $0.kind == .method }, by: \.name)
        for call in source.calls {
            guard let caller = callerByID[call.caller] else { continue }
            let targets: [StaticSymbol]
            if let receiver = call.receiver {
                if let known = packageImports[receiver], known.count == 1, let target = known.first {
                    targets = packages[target]?[call.name] ?? []
                } else {
                    targets = (local[call.name] ?? []).filter {
                        $0.container == (receiver == "self" ? caller.container : receiver) && $0.container != nil
                    }
                }
            } else {
                targets = (local[call.name] ?? []).filter { $0.container == nil || $0.container == caller.container }
            }
            guard targets.count == 1, let target = targets.first else { continue }
            found.insert(.init(kind: .calls, source: .init(filePath: caller.path, line: call.line),
                               sourceDeclaration: caller.id, targetPath: target.path, targetDeclaration: target.id, name: call.name))
        }
    }
}
