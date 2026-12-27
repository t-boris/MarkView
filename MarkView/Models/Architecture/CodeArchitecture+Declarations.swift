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

    /// The assistant may answer with a layer name of its own, often in another language, which would stand beside the
    /// known layer it means. Such a component takes the layer most of its files show; with no evidence it keeps the name.
    static func withKnownLayers(_ model: CodeArchitectureModel?, index: SourceIndexSnapshot?) -> CodeArchitectureModel? {
        guard var model, let index else { return model }
        let known = Set(layers.map(\.id))
        // One name means one layer wherever it is used, so the files of every component that carries it decide together.
        var counts: [String: [String: Int]] = [:]
        // Only the top layers stand beside the known ones; a layer inside a component is that component's own.
        let ids = Set(model.components.map(\.id))
        let top = model.components.indices.filter { !ids.contains(model.components[$0].parent) }
        for component in top.map({ model.components[$0] }) {
            let layer = canonicalLayer(component.layer)
            guard !layer.isEmpty, !known.contains(layer) else { continue }
            for path in component.paths {
                let role = fileRole(path, index: index)
                if role != "other" { counts[layer.lowercased(), default: [:]][role, default: 0] += 1 }
            }
        }
        for i in top {
            let layer = canonicalLayer(model.components[i].layer).lowercased()
            if let best = counts[layer]?.max(by: { ($0.value, $1.key) < ($1.value, $0.key) }) { model.components[i].layer = best.key }
        }
        return model
    }

    /// The layer of one file, from what its own code shows; "other" (not determined) for a file that shows nothing.
    static func fileRole(_ path: String, index: SourceIndexSnapshot) -> String {
        if index.isTest(path) { return "tests" }
        switch (path as NSString).pathExtension.lowercased() {
        case "html", "css", "scss", "vue", "svelte", "tsx", "jsx": return "presentation"
        case "sh", "bash", "zsh", "ps1", "cmake", "gradle": return "tooling"
        default: return index.technicalRole(in: path) ?? "other"
        }
    }

    /// What a file with no evidence of its own works with decides its layer; a neighbour in the same folder counts
    /// twice. A folder without such links decides nothing.
    private static func neighbourRole(_ path: String, linked: Set<String>, roleOf: (String) -> String) -> String {
        let folder = (path as NSString).deletingLastPathComponent
        var counts: [String: Int] = [:]
        for other in linked {
            let role = roleOf(other)
            if role != "other", role != "tests" { counts[role, default: 0] += (other as NSString).deletingLastPathComponent == folder ? 2 : 1 }
        }
        return counts.max { ($0.value, $1.key) < ($1.value, $0.key) }?.key ?? "other"
    }

    private static func unlinkedName(_ path: String, index: SourceIndexSnapshot) -> String {
        if index.isTest(path) { return "Tests" }
        switch (path as NSString).pathExtension.lowercased() {
        case "js", "mjs", "cjs", "ts", "tsx", "jsx": return "JavaScript without resolved links"
        case "html", "css", "scss": return "Pages and styles"
        case "sh", "bash", "zsh", "ps1": return "Scripts"
        case "sql": return "Database schema no code uses"
        default: return "Files without resolved links"
        }
    }

    /// Project only the source index and build declarations. Logical groupings,
    /// user overrides and feature descriptions cannot move a technical boundary.
    static func technicalInventory(_ index: SourceIndexSnapshot, modules: ArchView, contents: ArchView) -> ArchView {
        var nodes = [ArchNode(id: "cm:", kind: "root", name: "Code")]
        var owners: [String: IndexedSourceGroup] = [:]
        for group in index.groups { for path in group.paths { owners[path] = group } }
        var added: Set<String> = []
        var linked: [String: Set<String>] = [:]
        for relation in index.relations where relation.source.filePath != relation.targetPath {
            linked[relation.source.filePath, default: []].insert(relation.targetPath)
            linked[relation.targetPath, default: []].insert(relation.source.filePath)
        }
        // A file's layer is read from its code once: a group asks for each of its files, and so does every neighbour.
        var roles: [String: String] = [:]
        func roleOf(_ path: String) -> String {
            if let known = roles[path] { return known }
            let found = fileRole(path, index: index)
            roles[path] = found
            return found
        }
        var spansLayers: [String: Bool] = [:]
        // A group stands in every layer it has files in: one screen in it does not make all of it presentation.
        for file in modules.nodes where file.kind == "file" && file.language != "markdown" {
            guard let path = file.path else { continue }
            var copy = file
            let group = owners[path]
            var role = roleOf(path)
            if role == "other", let shared = group?.layer { role = shared }
            if role == "other" { role = neighbourRole(path, linked: linked[path] ?? [], roleOf: roleOf) }
            let owner = group.map { "l:c:c-" + $0.id } ?? "l:c:u-" + unlinkedName(path, index: index)
            var split = true
            if let group {
                split = spansLayers[group.id] ?? (Set(group.paths.map(roleOf)).count > 1)
                spansLayers[group.id] = split
            }
            let id = split ? owner + "@" + role : owner
            if added.insert(id).inserted {
                let evidence = ((group?.layerEvidence ?? []) + (group?.evidence ?? [])).prefix(4)
                    .map { "\($0.filePath):\($0.line)" }.joined(separator: ", ")
                nodes.append(ArchNode(id: id, parent: "cm:", kind: "component", name: group?.name ?? unlinkedName(path, index: index),
                                      summary: group == nil ? "No resolved link ties these files to a part of the program." : evidence, role: role))
            }
            copy.parent = id
            let types = index.declarations(in: path).filter { $0.kind == .type && $0.container == nil }
            if types.count == 1, let type = types.first {
                let typeID = "type:" + type.id
                nodes.append(ArchNode(id: typeID, parent: id, kind: "component", name: type.name,
                                      path: path, role: role, line: type.startLine))
                copy.parent = typeID
            }
            nodes.append(copy)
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

extension CodeArchitecture {
    /// Reuse Code's actual parent chains. Audit still evaluates the user's rules
    /// independently, including when they divide a module across several layers.
    static func auditMap(_ state: AuditCheckState, saved: ArchitectureSnapshot?, root: URL) -> AuditCodeMap {
        let source = state.sourceIndex ?? SourceCodeIndex.analyze(texts: state.texts, configurations: state.configurations)
        let inventory = state.files.map {
            ArchNode(id: "m:" + $0.path, parent: "m:", kind: "file", name: $0.path, path: $0.path, language: $0.language)
        }
        let modules = ArchView(id: "modules", nodes: [ArchNode(id: "m:", kind: "root", name: "Code")] + inventory, edges: [])
        var snapshot = ArchitectureSnapshot(views: [modules], coverage: [:], deploymentHints: [], scannedAt: Date())
        if let saved, let original = saved.view("modules"), var model = currentModel(saved.codeModel, modules: original),
           let previous = try? SourceCodeIndex.stored(root: root, scope: "xray"),
           saved.logicalSignature == "source-index:" + previous.id {
            for i in model.components.indices {
                model.components[i].paths.removeAll { !previous.matches($0, in: source) }
                let surviving = Set(model.components[i].paths.flatMap { source.declarations(in: $0).map(\.id) })
                model.components[i].declarations?.removeAll { !surviving.contains($0) }
            }
            snapshot.codeModel = model
        }
        return auditMembership(view(snapshot, index: source), index: source)
    }

    static func auditMembership(_ view: ArchView, index: SourceIndexSnapshot) -> AuditCodeMap {
        let nodes = Dictionary(view.nodes.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        let parts = view.nodes.filter { $0.kind == "file" || $0.kind == "moduleRef" }
        let byFile = Dictionary(grouping: parts, by: \.path)
        let groups = Dictionary(index.groups.map { ("code:component:l:c:c-" + $0.id, $0) }, uniquingKeysWith: { first, _ in first })
        var result: [String: AuditCodeMap.Membership] = [:]
        for (key, files) in byFile {
            guard let path = key else { continue }
            let chains = files.map { file -> [ArchNode] in
                var chain: [ArchNode] = [], parent = file.parent
                while let id = parent, let node = nodes[id] { chain.append(node); parent = node.parent }
                return chain
            }
            let roles = Set(chains.compactMap { $0.first { $0.kind == "layer" }?.name })
            let parts = chains.map { $0.reversed().filter { $0.kind == "component" } }
            let owners = parts.compactMap(\.last).filter { $0.id != "code:component:l:c:_other" }
            guard !owners.isEmpty else { continue }
            let ids = Set(owners.map(\.id)).sorted()
            let names = Set(parts.map { $0.map(\.name).joined(separator: " › ") }).sorted()
            let sites = parts.flatMap { $0.flatMap { groups[$0.id]?.evidence.prefix(3).map { $0 } ?? [] } }
            let declarations = index.declarations(in: path).prefix(1).map { OrganismSourceLocation(filePath: path, line: $0.startLine) }
            result[path] = .init(id: ids.joined(separator: "+"), name: names.joined(separator: " / "),
                                 layer: roles.count == 1 ? roles.first : nil, evidence: sites + declarations)
        }
        return AuditCodeMap(members: result)
    }
}
