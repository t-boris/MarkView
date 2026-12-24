import Foundation
#if canImport(MarkViewCore)
import MarkViewCore
#endif

extension CodeArchitecture {
    static func view(_ snapshot: ArchitectureSnapshot) -> ArchView {
        guard let modules = snapshot.view("modules") else { return ArchView(id: "code", nodes: [], edges: []) }
        let logical = snapshot.codeModel.map { modelView($0, modules: modules, contents: snapshot.view("logical") ?? modules) } ?? snapshot.view("logical")
        let semantic = snapshot.codeModel != nil || (!snapshot.logicalDraft && !snapshot.components.isEmpty)
        let source = logical ?? modules
        let root = ArchNode(id: "code:", kind: "root", name: snapshot.codeModel?.name ?? snapshot.systemName ?? "Code architecture",
                          summary: semantic ? (snapshot.codeModel?.purpose ?? snapshot.systemPurpose) : "Draft layers inferred from paths. Analyze reads source declarations and dependencies to name and group components.")
        var builder = CodeViewBuilder(root: root, source: source, semantic: semantic)
        builder.addFiles()
        builder.addLayers()
        builder.addFileContents()
        builder.addExternals(of: modules)
        var edges = builder.fileEdges()
        if let model = snapshot.codeModel { edges += builder.dependencyEdges(of: model) }
        builder.rollUpTotals()
        return ArchView(id: "code", nodes: builder.nodes, edges: edges)
    }

    private static func modelView(_ model: CodeArchitectureModel, modules: ArchView, contents: ArchView) -> ArchView {
        var nodes = [ArchNode(id: "cm:", kind: "root", name: model.name)]
        let componentIDs = Set(model.components.map(\.id))
        for component in model.components {
            nodes.append(ArchNode(id: "cm:c:" + component.id,
                                  parent: componentIDs.contains(component.parent) ? "cm:c:" + component.parent : "cm:",
                                  kind: "component", name: component.name, summary: component.purpose, role: component.layer, component: component.id))
        }
        let assignments = fileAssignments(model, paths: modules.nodes.filter { $0.kind == "file" }.compactMap(\.path))
        let moduleIndex = Dictionary(modules.nodes.map { ($0.id, $0) }, uniquingKeysWith: { a, _ in a })
        var folders = Set<String>()
        for file in modules.nodes where file.kind == "file" && file.language != "markdown" {
            guard let path = file.path else { continue }
            var copy = file
            if let owner = assignments[path] {
                copy.parent = "cm:c:" + owner
            } else {
                // A file no component owns keeps its folders, as in the draft: otherwise every such
                // file becomes a part of its layer of its own (hundreds of migrations in one band).
                copy.parent = modelFolder(file.parent, modules: moduleIndex, added: &folders, into: &nodes)
            }
            nodes.append(copy)
        }
        // Outlines refer to the old file ids; remap parents while retaining all symbol levels.
        let fileByPath = Dictionary(nodes.filter { $0.kind == "file" }.compactMap { n in n.path.map { ($0, n.id) } }, uniquingKeysWith: { a, _ in a })
        let contentIndex = Dictionary(contents.nodes.map { ($0.id, $0) }, uniquingKeysWith: { a, _ in a })
        for node in contents.nodes where ["collection", "group", "entity"].contains(node.kind) {
            guard let path = node.path, let fileID = fileByPath[path] else { continue }
            var copy = node
            if let parent = node.parent, contentIndex[parent]?.kind == "file" { copy.parent = fileID }
            nodes.append(copy)
        }
        return ArchView(id: "code-model", nodes: nodes, edges: modules.edges)
    }

    /// Where a file the code model does not own hangs: its nearest Modules folder, added once
    /// together with the folders above it, or the model root for a file at the project's top.
    private static func modelFolder(_ id: String?, modules: [String: ArchNode], added: inout Set<String>,
                                    into nodes: inout [ArchNode]) -> String {
        var chain: [ArchNode] = []
        var cursor = id, seen = Set<String>()
        while let current = cursor, seen.insert(current).inserted, let node = modules[current], node.kind != "root" {
            if node.kind == "dir" || node.kind == "package" { chain.append(node) }
            cursor = node.parent
        }
        var parent = "cm:"
        for folder in chain.reversed() {
            if added.insert(folder.id).inserted {
                var copy = folder
                copy.parent = parent
                nodes.append(copy)
            }
            parent = folder.id
        }
        return parent
    }

    /// Shared by drawing and dependency validation: a citation's real owner uses
    /// the same most-specific-path/deepest-component rule as the visible file.
    static func fileAssignments(_ model: CodeArchitectureModel, paths: [String]) -> [String: String] {
        let parents = Dictionary(model.components.map { ($0.id, $0.parent) }, uniquingKeysWith: { a, _ in a })
        func depth(_ id: String) -> Int {
            var cursor = id, seen = Set<String>()
            while !cursor.isEmpty, seen.insert(cursor).inserted { cursor = parents[cursor] ?? "" }
            return seen.count
        }
        var assignments: [String: String] = [:]
        for path in paths {
            var matches: [(id: String, specificity: Int, depth: Int)] = []
            for component in model.components {
                for owned in component.paths where path == owned || path.hasPrefix(owned + "/") {
                    matches.append((component.id, owned.count, depth(component.id)))
                }
            }
            matches.sort { a, b in
                if a.specificity != b.specificity { return a.specificity > b.specificity }
                if a.depth != b.depth { return a.depth > b.depth }
                return a.id < b.id
            }
            assignments[path] = matches.first?.id
        }
        return assignments
    }
}

/// The Code view being assembled from a source view: files under their layers, what the files contain, external systems,
/// the edges between them and the totals of every container.
private struct CodeViewBuilder {
    private let source: ArchView
    /// Whether components carry layers assigned from reading the code, rather than guessed from paths.
    private let semantic: Bool
    private let index: [String: ArchNode]
    private(set) var nodes: [ArchNode]
    private var added: Set<String>
    private var usedLayers = Set<String>()
    /// Source view id → Code view id, for the nodes edges and contents hang from.
    private var fileIDs: [String: String] = [:]

    init(root: ArchNode, source: ArchView, semantic: Bool) {
        self.source = source
        self.semantic = semantic
        index = Dictionary(source.nodes.map { ($0.id, $0) }, uniquingKeysWith: { a, _ in a })
        nodes = [root]
        added = [root.id]
    }

    private mutating func add(_ node: ArchNode) {
        if added.insert(node.id).inserted { nodes.append(node) }
    }

    mutating func addFiles() {
        let files = source.nodes.filter { $0.kind == "file" && $0.language != "markdown" && $0.language != nil }
        for file in files {
            guard let path = file.path else { continue }
            addFile(file, path: path)
        }
    }

    /// The components, folders and packages above `file`, nearest first.
    private func containers(of file: ArchNode) -> [ArchNode] {
        var ancestors: [ArchNode] = []
        var cursor = file.parent
        var seen = Set<String>()
        while let id = cursor, seen.insert(id).inserted, let node = index[id], node.kind != "root" {
            if node.kind == "component" || node.kind == "dir" || node.kind == "package" { ancestors.append(node) }
            cursor = node.parent
        }
        return ancestors
    }

    private mutating func addFile(_ file: ArchNode, path: String) {
        let ancestors = containers(of: file)
        let role = semantic ? ancestors.first(where: { $0.kind == "component" })?.role : nil
        let layerID = role.map(CodeArchitecture.layer) ?? CodeArchitecture.guessedLayer(path, language: file.language)
        usedLayers.insert(layerID)
        var parent = "code:layer:" + layerID
        // Clone by layer as a subsystem may contain files from several layers.
        for ancestor in ancestors.reversed() {
            var copy = ancestor
            copy.id = "code:" + layerID + ":" + ancestor.id
            copy.parent = parent
            copy.role = layerID
            add(copy)
            parent = copy.id
        }
        var copy = file
        copy.id = "code:f:" + path
        copy.parent = parent
        copy.role = layerID
        var tags = Set(file.tags ?? [])
        tags.formUnion(CodePathTags.tags(path, isFile: true, language: file.language))
        if layerID == "tests" { tags.insert("tests") }
        copy.tags = tags.sorted()
        add(copy)
        fileIDs[file.id] = copy.id
    }

    mutating func addLayers() {
        let componentParents = Set(nodes.filter { $0.kind == "component" }.compactMap(\.parent))
        for item in CodeArchitecture.layers where usedLayers.contains(item.id) {
            let names = nodes.filter { $0.kind == "component" && $0.role == item.id && !componentParents.contains($0.id) }.map(\.name)
            let summary = semantic && !names.isEmpty ? Set(names).sorted().prefix(3).joined(separator: " · ") : "Draft grouping from source paths"
            add(ArchNode(id: "code:layer:" + item.id, parent: "code:", kind: "layer", name: item.name,
                         summary: summary, role: item.id))
        }
    }

    /// File contents already carry source positions; retain every available level.
    mutating func addFileContents() {
        for node in source.nodes where ["collection", "group", "entity"].contains(node.kind) {
            guard let owner = owningFile(of: node) else { continue }
            var copy = node
            copy.id = "code:s:" + node.id
            copy.parent = node.parent == owner.sourceID ? owner.id : node.parent.map { "code:s:" + $0 }
            add(copy)
        }
    }

    /// The nearest node above `node` that is already in the Code view.
    private func owningFile(of node: ArchNode) -> (sourceID: String, id: String)? {
        var cursor = node.parent
        var seen = Set<String>()
        while let id = cursor, seen.insert(id).inserted, let ancestor = index[id] {
            if let file = fileIDs[id] { return (id, file) }
            cursor = ancestor.parent
        }
        return nil
    }

    mutating func addExternals(of modules: ArchView) {
        for external in modules.nodes where external.kind == "externalGroup" || external.kind == "external" {
            var copy = external
            copy.id = "code:" + external.id
            copy.parent = external.kind == "externalGroup" ? "code:" : external.parent.map { "code:" + $0 }
            add(copy)
            fileIDs[external.id] = copy.id
        }
    }

    /// The source view's edges between the nodes the Code view holds.
    func fileEdges() -> [ArchEdge] {
        let nodeIDs = Set(nodes.map(\.id))
        return source.edges.compactMap { edge -> ArchEdge? in
            guard let from = fileIDs[edge.source], let to = fileIDs[edge.target], nodeIDs.contains(from), nodeIDs.contains(to) else { return nil }
            var copy = edge; copy.source = from; copy.target = to; return copy
        }
    }

    /// The code model's dependencies, drawn between one box of each component: the one in the component's own layer when there is one.
    func dependencyEdges(of model: CodeArchitectureModel) -> [ArchEdge] {
        let layersByID = Dictionary(model.components.map { ($0.id, $0.layer) }, uniquingKeysWith: { first, _ in first })
        var representative: [String: ArchNode] = [:]
        for node in nodes where node.kind == "component" {
            guard let id = node.component else { continue }
            if representative[id] == nil || (node.role == layersByID[id] && representative[id]?.role != node.role) {
                representative[id] = node
            }
        }
        return (model.dependencies ?? []).compactMap { dependency -> ArchEdge? in
            guard let from = representative[dependency.source], let to = representative[dependency.target], from.id != to.id else { return nil }
            return ArchEdge(source: from.id, target: to.id, kind: "calls", label: dependency.label, evidence: dependency.evidence)
        }
    }

    mutating func rollUpTotals() {
        let parents = Dictionary(nodes.map { ($0.id, $0.parent) }, uniquingKeysWith: { a, _ in a })
        var totals: [String: (files: Int, loc: Int)] = [:]
        for node in nodes where node.kind == "file" {
            var cursor = node.parent
            var seen = Set<String>()
            while let id = cursor, seen.insert(id).inserted {
                totals[id, default: (0, 0)].files += 1
                totals[id, default: (0, 0)].loc += node.loc
                cursor = parents[id] ?? nil
            }
        }
        for i in nodes.indices where nodes[i].kind != "file" {
            guard let total = totals[nodes[i].id] else { continue }
            nodes[i].files = total.files; nodes[i].loc = total.loc
        }
    }
}
