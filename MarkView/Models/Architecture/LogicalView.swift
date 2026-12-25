import Foundation
#if canImport(MarkViewCore)
#endif

/// The Logical view of the X-Ray: source-backed components and exact file membership. Reads and writes the
/// snapshot only; the assistant calls that name the clusters stay with the store that runs them.
enum LogicalView {
    /// Limits the evidence sent in a single component description.
    private static let evidenceFilesPerCluster = 60

    /// Applies the source index's exact memberships and optional semantic names and subsystem assignments.
    static func applyClusters(_ clusters: [XRayCluster.Cluster], names: [String: [String: Any]],
                                          grouping: [String: Any]?, to base: ArchitectureSnapshot) -> ArchitectureSnapshot {
        var next = base
        let (clusters, names) = divided(clusters, names: names)
        let rawSubsystems = grouping?["subsystems"] as? [[String: Any]] ?? []
        let subsystems: Subsystems
        if rawSubsystems.isEmpty {
            subsystems = provisionalSubsystems(clusters)
        } else {
            subsystems = namedSubsystems(rawSubsystems, clusters: clusters.filter { $0.part == .code })
            if let system = grouping?["system"] as? [String: Any] {
                next.systemName = system["name"] as? String
                next.systemPurpose = system["purpose"] as? String
            }
        }
        let placed = placeClusters(clusters, names: names, in: subsystems)
        next.components = placed.components
        next.assignments = placed.assignments
        next.logicalDraft = names.isEmpty
        rate(&next, clusters: clusters, names: names, subsystems: rawSubsystems)
        return apply(next)
    }

    private struct Subsystems {
        var components: [LogicalComponent] = []
        /// The subsystem of each cluster that has one.
        var parentOf: [String: String] = [:]
    }

    private static func subsystemId(_ raw: [String: Any], at index: Int) -> String {
        "s-" + ((raw["id"] as? String).flatMap { $0.isEmpty ? nil : $0 } ?? String(index))
    }

    /// Applies splits to exact files in the component. A split cannot take a member from another component.
    static func divided(_ clusters: [XRayCluster.Cluster], names: [String: [String: Any]]) -> ([XRayCluster.Cluster], [String: [String: Any]]) {
        var names = names
        let result = clusters.flatMap { cluster -> [XRayCluster.Cluster] in
            guard cluster.part == .code, let parts = names[cluster.id]?["split"] as? [[String: Any]] else { return [cluster] }
            var left = cluster.units
            var found: [(cluster: XRayCluster.Cluster, name: [String: Any])] = []
            for part in parts {
                let asked = Set(part["files"] as? [String] ?? [])
                let units = left.filter(asked.contains)
                guard !units.isEmpty else { continue }
                left.removeAll(where: asked.contains)
                found.append((XRayCluster.Cluster(id: "\(cluster.id)-\(found.count + 1)", units: units, group: cluster.group, origin: cluster.id, name: cluster.name,
                                                       evidence: cluster.evidence), part))
            }
            guard found.count + (left.isEmpty ? 0 : 1) > 1 else { return [cluster] }
            for part in found { names[part.cluster.id] = part.name }
            let rest = left.isEmpty ? [] : [XRayCluster.Cluster(id: cluster.id, units: left, group: cluster.group, files: left.count,
                                                                        name: cluster.name, evidence: cluster.evidence)]
            return found.map(\.cluster) + rest
        }
        return (result, names)
    }

    private static func namedSubsystems(_ raws: [[String: Any]], clusters: [XRayCluster.Cluster]) -> Subsystems {
        var result = Subsystems()
        let clusterIds = Set(clusters.flatMap { [$0.id, $0.origin].compactMap(\.self) })
        for (index, raw) in raws.enumerated() {
            let id = subsystemId(raw, at: index)
            result.components.append(LogicalComponent(id: id, name: raw["name"] as? String ?? id, purpose: raw["purpose"] as? String ?? "",
                                                      parent: "", layer: raw["layer"] as? String ?? "application"))
            for member in raw["components"] as? [String] ?? [] where clusterIds.contains(member) && result.parentOf[member] == nil {
                result.parentOf[member] = id
            }
        }
        // The parts of a cluster the same answer grouped stay where the whole was put.
        for cluster in clusters where result.parentOf[cluster.id] == nil { result.parentOf[cluster.id] = cluster.origin.flatMap { result.parentOf[$0] } }
        return result
    }

    /// The source groups stay at the top until a supported subsystem is supplied.
    private static func provisionalSubsystems(_ clusters: [XRayCluster.Cluster]) -> Subsystems { Subsystems() }

    /// The cluster `id` ends up in: merges followed to their end (a → b → c) and never into itself.
    private static func mergeTarget(_ id: String, names: [String: [String: Any]], clusterIds: Set<String>) -> String {
        var current = id, seen = Set<String>()
        while seen.insert(current).inserted, let into = names[current]?["mergeInto"] as? String, clusterIds.contains(into) {
            current = into
        }
        return current
    }

    /// One component per cluster that was not merged away, after the subsystems, and the component of every folder.
    private static func placeClusters(
        _ clusters: [XRayCluster.Cluster], names: [String: [String: Any]], in subsystems: Subsystems
    ) -> (components: [LogicalComponent], assignments: [String: LogicalAssignment]) {
        let ids = Set(clusters.filter { $0.part == .code }.map(\.id))
        let mergeable = names.filter { ids.contains($0.key) }
        var components = subsystems.components
        var assignments: [String: LogicalAssignment] = [:]
        for cluster in clusters {
            let owner = mergeTarget(cluster.id, names: mergeable, clusterIds: ids)
            for unit in cluster.units { assignments[unit] = LogicalAssignment(component: "c-" + owner, tags: []) }
            guard owner == cluster.id else { continue }
            let parent = cluster.part == .code ? subsystems.parentOf[cluster.id] ?? subsystems.components.first?.id ?? "" : ""
            components.append(component(for: cluster, named: names[cluster.id], parent: parent))
        }
        // A subsystem whose components all went elsewhere is an empty box.
        let used = Set(components.map(\.parent)), subsystemIds = Set(subsystems.components.map(\.id))
        components.removeAll { subsystemIds.contains($0.id) && !used.contains($0.id) }
        return (components, assignments)
    }

    private static func component(for cluster: XRayCluster.Cluster, named item: [String: Any]?, parent: String) -> LogicalComponent {
        LogicalComponent(
            id: "c-" + cluster.id,
            name: (item?["name"] as? String).flatMap { $0.isEmpty ? nil : $0 } ?? cluster.name,
            purpose: item?["purpose"] as? String ?? cluster.evidence.joined(separator: ", "),
            parent: parent,
            layer: cluster.part == .code ? item?["layer"] as? String ?? "unclassified" : cluster.part == .tests ? "tests" : "docs")
    }

    /// Importance of components and subsystems comes with their names: the Importance
    /// filter is ready with the structure, without calls of its own.
    private static func rate(
        _ snapshot: inout ArchitectureSnapshot, clusters: [XRayCluster.Cluster], names: [String: [String: Any]],
        subsystems: [[String: Any]]
    ) {
        let levels = ImportanceRater.importance.levels
        var importance = snapshot.ratings[ImportanceRater.importance.id] ?? [:]
        for cluster in clusters {
            guard let level = names[cluster.id]?["importance"] as? String, levels.contains(level) else { continue }
            importance["c:c-" + cluster.id] = .init(level: level, reason: names[cluster.id]?["purpose"] as? String ?? "")
        }
        for (index, raw) in subsystems.enumerated() {
            guard let level = raw["importance"] as? String, levels.contains(level) else { continue }
            importance["c:" + subsystemId(raw, at: index)] = .init(level: level, reason: raw["purpose"] as? String ?? "")
        }
        snapshot.ratings[ImportanceRater.importance.id] = importance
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
            while let p = parent {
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

    /// Language a cluster's name should be in: the majority language of its documents
    /// (measured locally, never guessed by the model); code counts as English.
    static func nameLanguage(_ cluster: XRayCluster.Cluster, plan: XRayDigest.Plan) -> String {
        let units = cluster.units.compactMap { plan.unitByPath[$0] }
        return XRayDigest.language(cyrillic: units.reduce(0) { $0 + $1.cyrillic }, latin: units.reduce(0) { $0 + $1.latin })
    }

    /// The majority language of all the plan's documents: the language subsystem names use.
    static func projectNameLanguage(_ plan: XRayDigest.Plan) -> String {
        XRayDigest.language(cyrillic: plan.units.reduce(0) { $0 + $1.cyrillic }, latin: plan.units.reduce(0) { $0 + $1.latin })
    }

    /// Source declarations and their locations for the naming pass.
    static func clusterLine(_ cluster: XRayCluster.Cluster, plan: XRayDigest.Plan) -> String {
        let byPath = plan.unitByPath
        let samples = cluster.units.prefix(evidenceFilesPerCluster).compactMap { path -> String? in
            guard let unit = byPath[path], !unit.declarations.isEmpty else { return nil }
            return "\(path): \(unit.declarations.prefix(3).joined(separator: ", "))"
        }
        return "- \(cluster.id) (\(cluster.files) files, \(nameLanguage(cluster, plan: plan))): \(cluster.name)"
            + (samples.isEmpty ? "" : "\n  Declarations: " + samples.joined(separator: " | "))
    }
}
