/// File membership retained for saved snapshots, PR reviews and file overlays.
/// The visible functional model is built independently by FunctionalArchitecture.
enum LogicalView {
    static func applyClusters(_ clusters: [XRayCluster.Cluster], to base: ArchitectureSnapshot) -> ArchitectureSnapshot {
        var next = base
        next.assignments = [:]
        next.components = clusters.map { cluster in
            let id = "c-" + cluster.id
            for path in cluster.units { next.assignments[path] = LogicalAssignment(component: id, tags: []) }
            return LogicalComponent(id: id, name: cluster.name, purpose: cluster.evidence.joined(separator: ", "),
                                    parent: "", layer: cluster.part == .docs ? "docs" : cluster.layer ?? "unclassified")
        }
        next.logicalDraft = true
        return apply(next)
    }

    static func apply(_ snapshot: ArchitectureSnapshot) -> ArchitectureSnapshot {
        var next = snapshot
        next.views.removeAll { $0.id == "logical" }
        guard let moduleIndex = next.views.firstIndex(where: { $0.id == "modules" }) else {
            return next
        }
        let componentIds = Set(snapshot.components.map(\.id))
        let modules = assigned(next.views[moduleIndex], from: snapshot, componentIds: componentIds)
        next.views[moduleIndex] = modules

        var nodes = componentNodes(snapshot, componentIds: componentIds)
        nodes += fileNodes(modules.nodes)
        nodes += modules.nodes.filter { $0.kind == "externalGroup" || $0.kind == "external" }
        measure(&nodes)
        next.views.insert(ArchView(id: "logical", nodes: nodes, edges: logicalEdges(modules.edges)), at: 0)
        return next
    }

    /// An explicit user override or the index's exact file assignment.
    private static func assignment(
        for path: String, in snapshot: ArchitectureSnapshot, componentIds: Set<String>
    ) -> (component: String?, tags: [String]) {
        let assigned = snapshot.assignments[path]
        let chosen = snapshot.overrides[path].flatMap { componentIds.contains($0) ? $0 : nil }
        return (chosen ?? assigned?.component, assigned?.tags ?? [])
    }

    /// The modules view with the component and tags of every folder and file.
    private static func assigned(_ view: ArchView, from snapshot: ArchitectureSnapshot, componentIds: Set<String>) -> ArchView {
        var modules = view
        for i in modules.nodes.indices where ["dir", "package", "file"].contains(modules.nodes[i].kind) {
            let node = modules.nodes[i]
            let resolved = assignment(for: node.path ?? "", in: snapshot, componentIds: componentIds)
            modules.nodes[i].component = resolved.component
            modules.nodes[i].tags = resolved.tags.isEmpty ? nil : resolved.tags
        }
        return modules
    }

    /// The system, its subsystems and their components.
    private static func componentNodes(_ snapshot: ArchitectureSnapshot, componentIds: Set<String>) -> [ArchNode] {
        var nodes = [ArchNode(id: "l:", parent: nil, kind: "root", name: snapshot.systemName ?? "System",
                              summary: snapshot.systemPurpose)]
        for component in snapshot.components {
            let parent = componentIds.contains(component.parent) && component.parent != component.id ? "l:c:" + component.parent : "l:"
            nodes.append(ArchNode(id: "l:c:" + component.id, parent: parent, kind: "component", name: component.name,
                                  summary: component.purpose, role: component.layer))
        }
        return nodes
    }

    /// The files under their components, and an "Unassigned" component when some have none.
    private static func fileNodes(_ moduleNodes: [ArchNode]) -> [ArchNode] {
        var needsOther = false
        var nodes = moduleNodes.filter { $0.kind == "file" }.map { file in
            var copy = file
            copy.id = "l:f:" + (file.path ?? "")
            if let component = file.component { copy.parent = "l:c:" + component }
            else { copy.parent = "l:c:_other"; needsOther = true }
            return copy
        }
        if needsOther {
            nodes.append(ArchNode(id: "l:c:_other", parent: "l:", kind: "component", name: "Unassigned code",
                                  summary: "The source index did not find a supported component boundary for these files."))
        }
        return nodes
    }

    /// Sizes of components (files and lines below them).
    private static func measure(_ nodes: inout [ArchNode]) {
        var totals: [String: (Int, Int)] = [:]
        let parentOf = Dictionary(nodes.map { ($0.id, $0.parent) }, uniquingKeysWith: { a, _ in a })
        for node in nodes where node.kind == "file" {
            var parent = node.parent
            var visited = Set<String>()
            while let p = parent, visited.insert(p).inserted {
                totals[p, default: (0, 0)].0 += 1
                totals[p, default: (0, 0)].1 += node.loc
                parent = parentOf[p] ?? nil
            }
        }
        for i in nodes.indices where nodes[i].kind == "component" || nodes[i].kind == "root" || nodes[i].kind == "dir" {
            nodes[i].files = totals[nodes[i].id]?.0 ?? 0
            nodes[i].loc = totals[nodes[i].id]?.1 ?? 0
        }
    }

    /// The module edges between the same files in the Logical view.
    private static func logicalEdges(_ edges: [ArchEdge]) -> [ArchEdge] {
        edges.map { edge in
            var e = edge
            if e.source.hasPrefix("m:") { e.source = "l:f:" + e.source.dropFirst(2) }
            if e.target.hasPrefix("m:") { e.target = "l:f:" + e.target.dropFirst(2) }
            return e
        }
    }
}
