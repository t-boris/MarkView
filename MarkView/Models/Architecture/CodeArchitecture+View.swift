import Foundation
import MarkViewCore

extension CodeArchitecture {
    static func view(_ snapshot: ArchitectureSnapshot, index: SourceIndexSnapshot? = nil) -> ArchView {
        guard var modules = snapshot.view("modules") else { return ArchView(id: "code", nodes: [], edges: []) }
        let model = withKnownLayers(displayModel(snapshot.codeModel, modules: modules, index: index), index: index)
        // A map saved before the next scan may still list previews and samples from the documentation folder.
        modules.nodes.removeAll { node in node.path.map(ProjectPaths.isNotProgramCode) ?? false }
        let logical = snapshot.view("logical") ?? modules
        let inventory = index.map { technicalInventory($0, modules: modules, contents: logical) } ?? logical
        let source = model.map { modelView($0, modules: modules, contents: inventory) } ?? inventory
        let root = ArchNode(id: "code:", kind: "root", name: model?.name ?? snapshot.systemName ?? "Code architecture",
                            summary: model?.purpose ?? snapshot.systemPurpose)
        var builder = CodeViewBuilder(root: root, source: source)
        builder.addFiles()
        if let index { builder.addDeclarations(index, model: model) }
        builder.addLayers()
        builder.addFileContents()
        builder.addExternals(of: modules)
        var edges = builder.fileEdges() + builder.calls
        if let model { edges += builder.dependencyEdges(of: model) }
        builder.rollUpTotals()
        return ArchView(id: "code", nodes: builder.nodes, edges: edges)
    }

    /// An older AI answer's ownership describes its own revision.
    static func currentModel(_ model: CodeArchitectureModel?, modules: ArchView) -> CodeArchitectureModel? {
        guard let model else { return nil }
        if let signature = model.signature, let current = modules.nodes.first(where: { $0.kind == "root" })?.signature,
           signature != current { return nil }
        return model
    }

    static func indexedPaths(_ snapshot: ArchitectureSnapshot, index: SourceIndexSnapshot? = nil) -> Set<String> {
        if let index, let modules = snapshot.view("modules") {
            var paths = Set(index.groups.flatMap(\.paths))
            for file in modules.nodes where file.kind == "file" && file.language != "markdown" {
                guard let path = file.path, !paths.contains(path) else { continue }
                let types = index.declarations(in: path).filter { $0.kind == .type && $0.container == nil }
                if types.count == 1 || index.technicalRole(in: path) != nil { paths.insert(path) }
            }
            return paths
        }
        let files = snapshot.view("logical")?.nodes ?? []
        return Set(files.compactMap { file in
            guard file.kind == "file", file.language != "markdown", let parent = file.parent,
                  parent.hasPrefix("l:c:"), parent != "l:c:_other" else { return nil }
            return file.path
        })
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
        let indexedComponents = contents.nodes.filter { $0.kind == "component" && $0.id != "l:c:_other" }
        let indexedIDs = Set(indexedComponents.map(\.id))
        let indexedOwners = Dictionary(contents.nodes.compactMap { node -> (String, String)? in
            guard node.kind == "file", let path = node.path, let parent = node.parent,
                  indexedIDs.contains(parent) else { return nil }
            return (path, parent)
        }, uniquingKeysWith: { first, _ in first })
        nodes += indexedComponents
        let unresolved = contents.nodes.first { $0.id == "l:c:_other" }
            ?? ArchNode(id: "cm:c:unassigned", parent: "cm:", kind: "component", name: "Unassigned code", role: "other")
        nodes.append(unresolved)
        for file in modules.nodes where file.kind == "file" && file.language != "markdown" {
            guard let path = file.path else { continue }
            var copy = file
            if let owner = assignments[path] { copy.parent = "cm:c:" + owner }
            else { copy.parent = indexedOwners[path] ?? unresolved.id }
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

    /// Shared by drawing and dependency validation: a citation's real owner uses
    /// the same most-specific-path/deepest-component rule as the visible file.
    static func fileAssignments(_ model: CodeArchitectureModel, paths: [String]) -> [String: String] {
        let parents = Dictionary(model.components.map { ($0.id, $0.parent) }, uniquingKeysWith: { a, _ in a })
        func depth(_ id: String) -> Int {
            var cursor = id, seen = Set<String>()
            while !cursor.isEmpty, seen.insert(cursor).inserted { cursor = parents[cursor] ?? "" }
            return seen.count
        }
        let wanted = Set(paths)
        let depths = parents.keys.reduce(into: [String: Int]()) { $0[$1] = depth($1) }
        let ranked = model.components.sorted { a, b in
            let left = depths[a.id] ?? 0, right = depths[b.id] ?? 0
            return left != right ? left > right : a.id < b.id
        }
        var assignments: [String: String] = [:]
        for component in ranked {
            for path in component.paths where wanted.contains(path) && assignments[path] == nil {
                assignments[path] = component.id
            }
        }
        return assignments
    }
}

/// The Code view being assembled from a source view: files under their layers, what the files contain, external systems,
/// the edges between them and the totals of every container.
struct CodeViewBuilder {
    let source: ArchView
    private let index: [String: ArchNode]
    var nodes: [ArchNode]
    private var added: Set<String>
    /// Source view id → Code view id, for the nodes edges and contents hang from.
    var calls: [ArchEdge] = []
    var declaredPaths = Set<String>()
    var fileIDs: [String: String] = [:]

    init(root: ArchNode, source: ArchView) {
        self.source = source
        index = Dictionary(source.nodes.map { ($0.id, $0) }, uniquingKeysWith: { a, _ in a })
        nodes = [root]
        added = [root.id]
    }

    mutating func add(_ node: ArchNode) {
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
            if node.kind == "component" { ancestors.append(node) }
            cursor = node.parent
        }
        return ancestors
    }

    private mutating func addFile(_ file: ArchNode, path: String) {
        let (parent, layerID) = placeContainers(of: file)
        var copy = file
        copy.id = "code:f:" + path
        copy.parent = parent
        copy.role = layerID
        var tags = Set(file.tags ?? [])
        if layerID == "tests" { tags.insert("tests") }
        copy.tags = tags.sorted()
        add(copy)
        fileIDs[file.id] = copy.id
    }

    mutating func placeContainers(of file: ArchNode) -> (String, String) {
        let ancestors = containers(of: file)
        var parent = "code:"
        var layerID = ""
        for ancestor in ancestors.reversed() {
            var role = CodeArchitecture.canonicalLayer(ancestor.role ?? (ancestor.id == "l:c:_other" ? "other" : ""))
            if role == "unclassified" { role = "other" }
            if role != layerID && !role.isEmpty {
                parent = addLayer(role, under: parent)
                layerID = role
            }
            var copy = ancestor
            copy.id = "code:component:" + ancestor.id
            copy.parent = parent
            copy.role = layerID
            add(copy)
            parent = copy.id
        }
        if ancestors.isEmpty { layerID = "other"; parent = addLayer(layerID, under: parent) }
        return (parent, layerID)
    }

    /// A role is scoped to its parent. A service remains one component even when its
    /// storage and presentation children have different responsibilities.
    mutating func addLayer(_ role: String, under parent: String) -> String {
        let canonical = CodeArchitecture.canonicalLayer(role)
        let base = "code:layer:" + canonical
        let id = parent == "code:" ? base : parent + "/" + base
        let label = CodeArchitecture.layers.first { $0.id == canonical }?.name ?? canonical
        add(ArchNode(id: id, parent: parent, kind: "layer", name: label, role: canonical))
        return id
    }

    mutating func addLayers() {
        let children = Dictionary(grouping: nodes.filter { $0.kind == "component" }, by: \.parent)
        for i in nodes.indices where nodes[i].kind == "layer" {
            let names = (children[nodes[i].id] ?? []).prefix(3).map(\.name)
            if !names.isEmpty { nodes[i].summary = names.joined(separator: " · ") }
        }
        // Order root-level layers in canonical architectural order (flow bands, custom layers, cross-cutting, other)
        // so deterministic consumers always see a stable architectural hierarchy.
        let order = Dictionary(uniqueKeysWithValues: CodeArchitecture.layers.enumerated().map { ($0.element.id, $0.offset) })
        let rootLayerIndices = nodes.indices.filter { nodes[$0].kind == "layer" && nodes[$0].parent == "code:" }
        let sortedRootLayers = rootLayerIndices.map { nodes[$0] }.sorted { a, b in
            let ra = order[a.role ?? ""] ?? 50
            let rb = order[b.role ?? ""] ?? 50
            return ra != rb ? ra < rb : a.name < b.name
        }
        for (slot, layerNode) in zip(rootLayerIndices, sortedRootLayers) {
            nodes[slot] = layerNode
        }
    }

    /// File contents already carry source positions; retain every available level.
    mutating func addFileContents() {
        for node in source.nodes where ["collection", "group", "entity"].contains(node.kind) {
            guard !declaredPaths.contains(node.path ?? ""), let owner = owningFile(of: node) else { continue }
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
