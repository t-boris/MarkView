import Foundation
import MarkViewCore

extension CodeArchitecture {
    /// Carry the last confirmed hierarchy over a rescan, but only for surviving
    /// inventory paths. Stale citations never count toward current coverage.
    static func displayModel(_ saved: CodeArchitectureModel?, modules: ArchView,
                             index: SourceIndexSnapshot?) -> CodeArchitectureModel? {
        if let current = currentModel(saved, modules: modules) { return current }
        guard var model = saved, index != nil else { return nil }
        let paths = Set(modules.nodes.filter { $0.kind == "file" }.compactMap(\.path))
        model.dependencies = nil
        for i in model.components.indices {
            model.components[i].paths.removeAll { !paths.contains($0) }
            model.components[i].purpose = "Previous analysis · " + model.components[i].purpose
        }
        return model
    }

    /// Project only the source index and build declarations. Logical groupings,
    /// user overrides and feature descriptions cannot move a technical boundary.
    private static func boundaryRole(_ id: String) -> String {
        if id.hasPrefix("go:") { return "Go packages" }
        if id.hasPrefix("package:") { return "Declared packages" }
        return "Related declarations"
    }

    static func technicalInventory(_ index: SourceIndexSnapshot, modules: ArchView, contents: ArchView) -> ArchView {
        var nodes = [ArchNode(id: "cm:", kind: "root", name: "Code")]
        var owners: [String: String] = [:]
        for group in index.groups {
            let id = "l:c:c-" + group.id
            let evidence = ((group.layerEvidence ?? []) + group.evidence).prefix(4)
                .map { "\($0.filePath):\($0.line)" }.joined(separator: ", ")
            nodes.append(ArchNode(id: id, parent: "cm:", kind: "component", name: group.name,
                                  summary: evidence, role: group.layer ?? boundaryRole(group.id)))
            for path in group.paths { owners[path] = id }
        }
        nodes.append(ArchNode(id: "l:c:_other", parent: "cm:", kind: "component", name: "Unresolved implementation",
                              summary: "No unique owner in the build declarations, indexed types or resolved calls.", role: "other"))
        for file in modules.nodes where file.kind == "file" && file.language != "markdown" {
            guard let path = file.path else { continue }
            var copy = file
            copy.parent = owners[path] ?? "l:c:_other"
            let types = index.declarations(in: path).filter { $0.kind == .type && $0.container == nil }
            let role = index.technicalRole(in: path)
            if types.count == 1, let type = types.first {
                let id = "type:" + type.id
                nodes.append(ArchNode(id: id, parent: owners[path] ?? "cm:", kind: "component", name: type.name,
                                      path: path, role: role ?? (owners[path] == nil ? "Declarations" : ""), line: type.startLine))
                copy.parent = id
            } else if let role, owners[path] == nil {
                copy.parent = "api:" + role
            }
            nodes.append(copy)
        }
        let used = Set(nodes.compactMap(\.parent))
        for layer in layers where used.contains("api:" + layer.id) {
            nodes.append(ArchNode(id: "api:" + layer.id, parent: "cm:", kind: "component",
                                  name: layer.name + " APIs", role: layer.id))
        }
        let files = Dictionary(nodes.compactMap { node -> (String, String)? in
            guard node.kind == "file", let path = node.path else { return nil }
            return (path, node.id)
        }, uniquingKeysWith: { first, _ in first })
        for var node in contents.nodes where ["collection", "group", "entity"].contains(node.kind) {
            if node.parent?.hasPrefix("l:f:") == true { node.parent = files[node.path ?? ""] }
            nodes.append(node)
        }
        return ArchView(id: "technical", nodes: nodes, edges: modules.edges)
    }
}

extension CodeViewBuilder {
    /// A shared file keeps its canonical physical identity. Secondary owners get
    /// projections of their declarations, never extra copies in file totals.
    mutating func addDeclarations(_ index: SourceIndexSnapshot, model: CodeArchitectureModel?) {
        let components = model?.components ?? []
        var claimed: [String: String] = [:]
        for component in components {
            for id in component.declarations ?? [] { claimed[id] = "code:component:cm:c:" + component.id }
        }
        let files = nodes.filter { $0.kind == "file" }
        var symbols = Set<String>()
        for file in files {
            guard let path = file.path else { continue }
            let declarations = index.declarations(in: path)
            guard !declarations.isEmpty else { continue }
            declaredPaths.insert(path)
            var containers: [String: String] = [:]
            for symbol in declarations {
                guard symbols.insert(symbol.id).inserted else { continue }
                var parent = file.id
                if let owner = claimed[symbol.id], owner != file.parent {
                    var slice = file
                    slice.parent = String(owner.dropFirst("code:component:".count))
                    _ = placeContainers(of: slice)
                    parent = owner + "/file:" + path
                    add(ArchNode(id: parent, parent: owner, kind: "moduleRef", name: file.name, path: path))
                }
                if let type = symbol.container, let id = containers[parent + ":" + type] { parent = id }
                if symbol.kind == .type { containers[parent + ":" + symbol.qualifiedName] = "code:d:" + symbol.id }
                add(ArchNode(id: "code:d:" + symbol.id, parent: parent, kind: "entity", name: symbol.qualifiedName,
                             path: path, tech: symbol.kind.rawValue, line: symbol.startLine, endLine: symbol.endLine))
            }
        }
        calls = index.relations.compactMap { relation in
            guard relation.kind == .calls, let from = relation.sourceDeclaration, let to = relation.targetDeclaration,
                  symbols.contains(from), symbols.contains(to), from != to else { return nil }
            return ArchEdge(source: "code:d:" + from, target: "code:d:" + to, kind: "calls", label: relation.name,
                            evidence: "\(relation.source.filePath):\(relation.source.line)")
        }
    }
}
