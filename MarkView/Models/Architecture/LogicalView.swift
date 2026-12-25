import Foundation
#if canImport(MarkViewCore)
#endif

/// The Logical view of the X-Ray: the components and subsystems the project's folders were clustered into, how files and folders
/// are assigned to them (the analysis's choice, then the person's overrides), and the view that shows it. Reads and writes the
/// snapshot only; the assistant calls that name the clusters stay with the store that runs them.
enum LogicalView {
    /// Above this many files, a component in the Logical view lists its folders instead.
    static let folderGroupingThreshold = 30
    /// Folders listed for a cluster above that size, which the assistant may divide.
    private static let foldersPerLargeCluster = 60

    /// Components and folder assignments from the clusters: named (or provisional from
    /// their folders), merged where the AI said so, under the AI's subsystems (or the
    /// clustering's own groups until those arrive).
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
        next.logicalSignature = next.view("modules")?.nodes.first { $0.id == "m:" }?.signature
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

    /// The clusters after the assistant's answer divided some of them: it names the parts and says which folders each takes; folders
    /// it leaves out stay in the cluster under its own name. A division that takes folders from elsewhere or leaves one part is ignored.
    static func divided(_ clusters: [XRayCluster.Cluster], names: [String: [String: Any]]) -> ([XRayCluster.Cluster], [String: [String: Any]]) {
        var names = names
        let result = clusters.flatMap { cluster -> [XRayCluster.Cluster] in
            guard cluster.part == .code, let parts = names[cluster.id]?["split"] as? [[String: Any]] else { return [cluster] }
            var left = cluster.units
            var found: [(cluster: XRayCluster.Cluster, name: [String: Any])] = []
            for part in parts {
                let asked = Set((part["folders"] as? [String] ?? []).map { $0.hasSuffix("/") ? String($0.dropLast()) : $0 })
                let units = left.filter(asked.contains)
                guard !units.isEmpty else { continue }
                left.removeAll(where: asked.contains)
                found.append((XRayCluster.Cluster(id: "\(cluster.id)-\(found.count + 1)", units: units, group: cluster.group, origin: cluster.id), part))
            }
            guard found.count + (left.isEmpty ? 0 : 1) > 1 else { return [cluster] }
            for part in found { names[part.cluster.id] = part.name }
            let rest = left.isEmpty ? [] : [XRayCluster.Cluster(id: cluster.id, units: left, group: cluster.group, files: cluster.files)]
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

    /// Provisional subsystems: the clustering's coarse groups, named by their main top folder.
    private static func provisionalSubsystems(_ clusters: [XRayCluster.Cluster]) -> Subsystems {
        var result = Subsystems()
        let clusters = clusters.filter { $0.part == .code }
        for group in Set(clusters.map(\.group)).sorted() {
            let tops = clusters.filter { $0.group == group }.flatMap(\.units).map { String($0.split(separator: "/").first ?? "") }
            let main = Dictionary(grouping: tops, by: { $0 }).max { $0.value.count < $1.value.count || ($0.value.count == $1.value.count && $0.key > $1.key) }?.key ?? ""
            result.components.append(LogicalComponent(id: "s-" + group, name: main.isEmpty ? "Project root" : main, purpose: "",
                                                      parent: "", layer: "application"))
        }
        for cluster in clusters { result.parentOf[cluster.id] = "s-" + cluster.group }
        return result
    }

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
        // A large part, the documents and the tests are never merged into another one: that would hide them again.
        let ids = Set(clusters.filter { $0.part == .code }.map(\.id))
        let mergeable = names.filter { id, _ in clusters.contains { $0.id == id && $0.part == .code && $0.files <= folderGroupingThreshold } }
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
            name: (item?["name"] as? String).flatMap { $0.isEmpty ? nil : $0 } ?? folderName(of: cluster),
            purpose: item?["purpose"] as? String ?? "",
            parent: parent,
            layer: cluster.part == .code ? item?["layer"] as? String ?? "application" : cluster.part == .tests ? "tests" : "docs")
    }

    /// The name of a cluster nobody named: the folder its folders share, or its first one.
    private static func folderName(of cluster: XRayCluster.Cluster) -> String {
        let prefix = commonPrefix(cluster.units)
        let path = prefix.isEmpty ? cluster.units[0] : prefix
        return path.isEmpty ? "Project root" : (path as NSString).lastPathComponent
    }

    private static func commonPrefix(_ paths: [String]) -> String {
        guard var prefix = paths.first?.split(separator: "/").map(String.init) else { return "" }
        for path in paths.dropFirst() {
            let parts = path.split(separator: "/").map(String.init)
            prefix = Array(zip(prefix, parts).prefix { $0 == $1 }.map(\.0))
        }
        return prefix.joined(separator: "/")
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
        guard !snapshot.components.isEmpty, let moduleIndex = next.views.firstIndex(where: { $0.id == "modules" }) else {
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

    /// Nearest assignment for `path`, walking up its folders (user overrides first).
    private static func assignment(
        for path: String, in snapshot: ArchitectureSnapshot, componentIds: Set<String>
    ) -> (component: String?, tags: [String]) {
        var candidate = path
        var component: String?
        var tags: [String]?
        while true {
            if component == nil, let chosen = snapshot.overrides[candidate], componentIds.contains(chosen) { component = chosen }
            if let assignment = snapshot.assignments[candidate] {
                if component == nil { component = assignment.component }
                if tags == nil, !assignment.tags.isEmpty { tags = assignment.tags }
            }
            if (component != nil && tags != nil) || candidate.isEmpty { break }
            candidate = (candidate as NSString).deletingLastPathComponent
        }
        return (component, tags ?? [])
    }

    /// The modules view with the component and tags of every folder and file.
    private static func assigned(_ view: ArchView, from snapshot: ArchitectureSnapshot, componentIds: Set<String>) -> ArchView {
        var modules = view
        for i in modules.nodes.indices where ["dir", "package", "file"].contains(modules.nodes[i].kind) {
            let node = modules.nodes[i]
            let resolved = assignment(for: node.path ?? "", in: snapshot, componentIds: componentIds)
            modules.nodes[i].component = resolved.component
            // Tags from the path and file kind (what "Hide tests" and "Code only" use), plus any from the AI.
            var tags = CodePathTags.tags(node.path ?? "", isFile: node.kind == "file", language: node.language)
            for tag in resolved.tags where !tags.contains(tag) { tags.append(tag) }
            modules.nodes[i].tags = tags.isEmpty ? nil : tags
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
        var filesByComponent: [String: [ArchNode]] = [:]
        for file in moduleNodes where file.kind == "file" {
            var copy = file
            copy.id = "l:f:" + (file.path ?? "")
            if let component = file.component { copy.parent = "l:c:" + component } else { copy.parent = "l:c:_other"; needsOther = true }
            filesByComponent[copy.parent ?? "", default: []].append(copy)
        }
        var nodes: [ArchNode] = []
        for (component, files) in filesByComponent.sorted(by: { $0.key < $1.key }) {
            nodes += grouped(files, under: component)
        }
        if needsOther {
            nodes.append(ArchNode(id: "l:c:_other", parent: "l:", kind: "component", name: "Unassigned",
                                  summary: "Files the analysis did not place in a component."))
        }
        return nodes
    }

    /// A component with many files shows its folders, each inside the nearest one above it, instead of hundreds of file boxes at
    /// once. A folder that only leads to one other folder has no box of its own, and neither has the one that holds everything.
    private static func grouped(_ files: [ArchNode], under component: String) -> [ArchNode] {
        let folders = Dictionary(grouping: files) { (($0.path ?? "") as NSString).deletingLastPathComponent }
        guard files.count > folderGroupingThreshold, folders.count > 1 else { return files }
        var children: [String: Set<String>] = [:]
        for folder in folders.keys {
            var child = folder
            while !child.isEmpty {
                let parent = (child as NSString).deletingLastPathComponent
                children[parent, default: []].insert(child)
                child = parent
            }
        }
        var shown = Set(folders.keys).union(children.filter { $0.value.count > 1 }.keys)
        if let top = shown.min(by: { ($0.count, $0) < ($1.count, $1) }), folders[top] == nil { shown.remove(top) }
        let prefix = "l:d:" + component.dropFirst(4) + "|"
        func box(above folder: String) -> String {
            var above = folder
            while !above.isEmpty {
                above = (above as NSString).deletingLastPathComponent
                if shown.contains(above) { return prefix + above }
            }
            return component
        }
        return shown.sorted().flatMap { folder -> [ArchNode] in
            let id = prefix + folder
            let name = folder.isEmpty ? "(project root)" : folder.split(separator: "/").suffix(2).joined(separator: "/")
            return [ArchNode(id: id, parent: box(above: folder), kind: "dir", name: name, path: folder)]
                + (folders[folder] ?? []).map { var file = $0; file.parent = id; return file }
        }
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

    /// One prompt line per cluster: size, a few folders, packages, declared names.
    static func clusterLine(_ cluster: XRayCluster.Cluster, plan: XRayDigest.Plan) -> String {
        let byPath = plan.unitByPath
        let units = cluster.units.compactMap { byPath[$0] }
        // Every folder of a large cluster, for the assistant can divide only what it sees.
        let isLarge = units.reduce(0) { $0 + $1.files } > folderGroupingThreshold && cluster.part == .code
        let folders = isLarge
            ? units.prefix(foldersPerLargeCluster).map { ($0.path.isEmpty ? "(root)" : $0.path + "/") + " (\($0.files))" }
            : cluster.units.prefix(4).map { $0.isEmpty ? "(root)" : $0 + "/" }
        var line = "- \(cluster.id) (group \(cluster.group); name in \(nameLanguage(cluster, plan: plan))): \(units.count) folders, \(units.reduce(0) { $0 + $1.files }) files — "
            + folders.joined(separator: ", ")
        let packages = units.compactMap(\.package).prefix(2)
        if !packages.isEmpty { line += " | packages: " + packages.joined(separator: "; ") }
        let names = units.flatMap(\.declarations).prefix(8)
        if !names.isEmpty { line += " | defines: " + names.joined(separator: ", ") }
        if let readme = units.compactMap(\.readme).first { line += " | readme: " + readme }
        return line
    }
}
