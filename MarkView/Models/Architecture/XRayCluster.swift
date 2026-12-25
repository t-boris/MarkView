import Foundation

/// The X-Ray structure without AI: folders that belong together, found from how the
/// project is actually connected. The AI then only names the groups and fixes them,
/// instead of placing every folder itself — a short answer instead of a long one.
///
/// Graph: the digest's unit folders; edges from imports and note links, from files
/// changed in the same commit (co-change), and a weak tie between a folder and its
/// parent so unlinked folders still stay near their siblings, and a strong one between
/// folders of one name (Models/QA, Views/QA). Communities come from a deterministic Louvain
/// (modularity) pass over the code; one too large to be a part of the system is divided
/// again. All documents are one cluster, and all tests another.
enum XRayCluster {
    struct Cluster {
        let id: String
        /// Unit folder paths in this cluster, sorted.
        let units: [String]
        /// Suggested subsystem (a coarser community), e.g. "s2".
        let group: String
        /// Files in its folders.
        var files = 0
        /// All documents are one cluster and all tests another: each stands beside the subsystems of the code.
        var part = XRayDigest.Part.code
        /// The cluster the assistant divided to get this one.
        var origin: String?
    }

    /// At most this many clusters go to the AI; more would make its answer slow.
    static let maxClusters = 70

    // MARK: - Graph

    private struct Graph {
        var nodes: [String] = []
        var index: [String: Int] = [:]
        var weights: [[Int: Double]] = []

        mutating func node(_ key: String) -> Int {
            if let i = index[key] { return i }
            index[key] = nodes.count
            nodes.append(key)
            weights.append([:])
            return nodes.count - 1
        }

        mutating func connect(_ a: Int, _ b: Int, _ weight: Double) {
            guard a != b, weight > 0 else { return }
            weights[a][b, default: 0] += weight
            weights[b][a, default: 0] += weight
        }

        /// Connects the two folders of a `pairKey`; a folder that is not a node is left out.
        mutating func connect(pair key: String, _ weight: Double) {
            let pair = key.components(separatedBy: "\u{1}")
            guard pair.count == 2, let a = index[pair[0]], let b = index[pair[1]] else { return }
            connect(a, b, weight)
        }
    }

    private static func pairKey(_ a: String, _ b: String) -> String { a + "\u{1}" + b }

    /// Clusters of the plan's units (deterministic for the same project).
    static func clusters(plan: XRayDigest.Plan, modules: ArchView, root: URL) -> [Cluster] {
        let byPart = Dictionary(grouping: plan.units.sorted { $0.path < $1.path }, by: \.part)
        var graph = Graph()
        for unit in byPart[.code] ?? [] { _ = graph.node(unit.path) }
        let unitSet = Set(plan.units.map(\.path))

        func unit(ofFile path: String) -> String? {
            var candidate = (path as NSString).deletingLastPathComponent
            while true {
                if unitSet.contains(candidate) { return candidate }
                if candidate.isEmpty { return nil }
                candidate = (candidate as NSString).deletingLastPathComponent
            }
        }

        // Imports and note links (one edge per file pair; heavy use counts sub-linearly).
        for (key, weight) in links(modules, unit: unit).sorted(by: { $0.key < $1.key }) {
            graph.connect(pair: key, weight)
        }

        // Co-change: folders edited in the same (reasonably small) commit belong together.
        for (key, weight) in coChange(root: root, unit: unit).sorted(by: { $0.key < $1.key }) {
            graph.connect(pair: key, 2 * weight)
        }

        connectFamilies(&graph, plan: plan)
        connectNamesakes(&graph)
        let code = Partitioner(graph: graph, files: graph.nodes.map { plan.unitByPath[$0]?.files ?? 0 }).clusters()
        return code + [("tests", XRayDigest.Part.tests), ("docs", .docs)].compactMap { id, part in
            byPart[part].map { units in
                Cluster(id: id, units: units.map(\.path), group: id, files: units.reduce(0) { $0 + $1.files }, part: part)
            }
        }
    }

    /// Weight of the imports and note links between each pair of unit folders.
    private static func links(_ modules: ArchView, unit: (String) -> String?) -> [String: Double] {
        var links: [String: Double] = [:]
        for edge in modules.edges where edge.source.hasPrefix("m:") && edge.target.hasPrefix("m:") {
            guard let a = unit(String(edge.source.dropFirst(2))),
                  let b = unit(String(edge.target.dropFirst(2))), a != b else { continue }
            links[a < b ? pairKey(a, b) : pairKey(b, a), default: 0] += 1 + log2(Double(max(1, edge.weight)))
        }
        return links
    }

    /// Tree: a weak tie to the parent unit, so a folder with no links joins its family.
    /// The project root is not a family: tied to every top folder it would pull all the
    /// unlinked ones into one catch-all cluster.
    private static func connectFamilies(_ graph: inout Graph, plan: XRayDigest.Plan) {
        for (parent, children) in plan.children.sorted(by: { $0.key < $1.key }) where !parent.isEmpty {
            guard let p = graph.index[parent] else { continue }
            for c in children.compactMap({ graph.index[$0] }) { graph.connect(p, c, 0.5) }
        }
    }

    /// Folder names that say how code is built, not what it is about: two of them do not belong together for it.
    private static let commonNames: Set<String> = [
        "src", "source", "sources", "lib", "libs", "utils", "util", "helpers", "shared", "common", "core", "components", "types", "internal",
        "models", "views", "index", "api", "app", "main", "resources", "assets", "public", "pkg", "cmd", "handlers", "services", "service",
        "controllers", "hooks", "styles", "css", "js", "config", "scripts", "tools", "ui", "pages", "templates", "static", "store", "data", "domain",
    ]

    private static func name(of folder: String) -> String { (folder as NSString).lastPathComponent.lowercased() }

    /// Folders of one name in different layers ("Models/QA" and "Views/QA") are one part of the system: the tie weighs as much as
    /// all other links of the less connected one. A name used all over the project says nothing.
    private static func connectNamesakes(_ graph: inout Graph) {
        let degree = graph.weights.map { $0.values.reduce(0, +) }
        let named = Dictionary(grouping: graph.nodes.indices) { name(of: graph.nodes[$0]) }
        for (name, members) in named.sorted(by: { $0.key < $1.key }) where !commonNames.contains(name) && (2...5).contains(members.count) {
            for (offset, a) in members.enumerated() {
                for b in members[(offset + 1)...] { graph.connect(a, b, max(1, min(degree[a], degree[b])) / Double(members.count - 1)) }
            }
        }
    }

    /// Divides the code into parts of a size a person can take in.
    private struct Partitioner {
        let graph: Graph
        /// Files of each node.
        let files: [Int]
        /// A cluster with more files than this is divided again while it has several folders.
        private let limit: Int

        init(graph: Graph, files: [Int]) {
            self.graph = graph
            self.files = files
            limit = max(30, files.reduce(0, +) / 12)
        }

        func clusters() -> [Cluster] {
            let coarse = XRayCluster.communities(of: Array(graph.nodes.indices), in: graph, resolution: 1)
            var parts: [(members: [Int], group: Int)] = []
            for (group, members) in coarse.enumerated() { parts += divided(members).map { ($0, group) } }
            joinFragments(&parts)
            var groupIds: [Int: String] = [:]
            return parts.sorted { $0.members[0] < $1.members[0] }.enumerated().map { offset, part in
                let group = groupIds[part.group] ?? "s\(groupIds.count + 1)"
                groupIds[part.group] = group
                return Cluster(id: "c\(offset + 1)", units: part.members.map { graph.nodes[$0] }, group: group, files: size(part.members))
            }
        }

        private func size(_ members: [Int]) -> Int { members.reduce(0) { $0 + files[$1] } }

        /// The layers of one part of the system ("Models/QA" and "Views/QA") stay together whatever their size.
        private func isOnePart(_ members: [Int]) -> Bool {
            let names = Set(members.map { XRayCluster.name(of: graph.nodes[$0]) })
            return names.count == 1 && names.isDisjoint(with: commonNames)
        }

        /// A higher resolution finds smaller communities; it rises until the cluster falls apart.
        private func divided(_ members: [Int]) -> [[Int]] {
            guard size(members) > limit, members.count > 1, !isOnePart(members) else { return [members] }
            var resolution = 1.0
            while resolution < 40 {
                let parts = XRayCluster.communities(of: members, in: graph, resolution: resolution)
                if parts.count > 1 { return parts.flatMap(divided) }
                resolution *= 1.25
            }
            return [members]
        }

        /// A cluster of a file or two joins the one it is most linked with, and above `maxClusters` the smallest ones do too. One
        /// without any link stays: it belongs to nothing.
        private func joinFragments(_ parts: inout [(members: [Int], group: Int)]) {
            var settled = Set<Int>()
            while let index = parts.indices.filter({ !settled.contains(parts[$0].members[0]) })
                .min(by: { (size(parts[$0].members), $0) < (size(parts[$1].members), $1) }),
                size(parts[index].members) < 3 || parts.count > maxClusters {
                let small = parts[index]
                var links = [Double](repeating: 0, count: parts.count)
                for (other, part) in parts.enumerated() where other != index {
                    links[other] = small.members.reduce(0) { sum, a in sum + part.members.reduce(0) { $0 + (graph.weights[a][$1] ?? 0) } }
                }
                guard let best = links.indices.max(by: { (links[$0], -$0) < (links[$1], -$1) }), links[best] > 0 else {
                    settled.insert(small.members[0])
                    continue
                }
                parts[best].members = (parts[best].members + small.members).sorted()
                parts.remove(at: index)
            }
        }
    }

    /// Folder pairs changed together, weighted 1/(n-1) per commit of n folders.
    private static func coChange(root: URL, unit: (String) -> String?) -> [String: Double] {
        guard let log = ArchitectureScanner.runTool("/usr/bin/env", ["git", "-C", root.path, "log", "-n", "3000",
                                                                     "--format=>", "--name-only", "--no-renames", "--relative"])
        else { return [:] }
        var pairs: [String: Double] = [:]
        var current: Set<String> = []
        var files = 0
        func flush() {
            defer { current = []; files = 0 }
            guard files <= 25, current.count >= 2 else { return }   // mass edits say nothing
            let units = current.sorted()
            let share = 1.0 / Double(units.count - 1)
            for i in units.indices { for j in units.indices where j > i { pairs[pairKey(units[i], units[j]), default: 0] += share } }
        }
        for line in log.split(separator: "\n", omittingEmptySubsequences: true) {
            if line == ">" { flush(); continue }
            files += 1
            if let u = unit(String(line)) { current.insert(u) }
        }
        flush()
        return pairs
    }

    // MARK: - Louvain

    /// The communities among `members`, each sorted, by their first node. Deterministic: nodes are visited in index order and
    /// ties keep the lower community id. Above a `resolution` of 1 they get smaller.
    private static func communities(of members: [Int], in graph: Graph, resolution: Double) -> [[Int]] {
        let position = Dictionary(uniqueKeysWithValues: members.enumerated().map { ($1, $0) })
        var membership = Array(members.indices)
        var level = members.map { member in
            Dictionary(uniqueKeysWithValues: graph.weights[member].compactMap { node, weight in position[node].map { ($0, weight) } })
        }
        while level.count > 1 {
            let (assignment, moved) = localMoving(level, resolution: resolution)
            if !moved { break }
            // Renumber communities and aggregate.
            let (renumbered, count) = renumber(assignment)
            membership = membership.map { renumbered[$0] }
            level = aggregate(level, into: renumbered, count: count)
        }
        return Dictionary(grouping: members.indices, by: { membership[$0] }).values
            .map { $0.map { members[$0] }.sorted() }.sorted { $0[0] < $1[0] }
    }

    /// The communities numbered densely in order of first appearance, and how many there are.
    private static func renumber(_ assignment: [Int]) -> ([Int], Int) {
        var numbers: [Int: Int] = [:]
        let renumbered = assignment.map { community -> Int in
            if let known = numbers[community] { return known }
            let next = numbers.count
            numbers[community] = next
            return next
        }
        return (renumbered, numbers.count)
    }

    /// The graph whose nodes are the communities of `level`.
    private static func aggregate(_ level: [[Int: Double]], into community: [Int], count: Int) -> [[Int: Double]] {
        var next = Array(repeating: [Int: Double](), count: count)
        for (i, neighbours) in level.enumerated() {
            let ci = community[i]
            for (j, w) in neighbours {
                let cj = community[j]
                if ci != cj { next[ci][cj, default: 0] += w }
                else { next[ci][ci, default: 0] += w }   // internal weight as a self-loop: both directions of a link, and earlier loops
            }
        }
        return next
    }

    /// The assignment of nodes to communities while one pass moves them.
    private struct Partition {
        var community: [Int]
        var communityDegree: [Double]
        let degree: [Double]
        let total: Double
        let resolution: Double

        /// Moves node `i` to the neighbouring community with the best modularity gain; false when it stays.
        mutating func move(_ i: Int, neighbours: [Int: Double]) -> Bool {
            let current = community[i]
            var links: [Int: Double] = [:]
            for (j, w) in neighbours where j != i { links[community[j], default: 0] += w }
            communityDegree[current] -= degree[i]
            var best = current
            var bestGain = (links[current] ?? 0) - resolution * communityDegree[current] * degree[i] / total
            for (c, w) in links.sorted(by: { $0.key < $1.key }) {
                let gain = w - resolution * communityDegree[c] * degree[i] / total
                if gain > bestGain + 1e-12 { best = c; bestGain = gain }
            }
            communityDegree[best] += degree[i]
            community[i] = best
            return best != current
        }
    }

    /// One Louvain pass: move nodes to the neighbouring community with the best modularity gain.
    private static func localMoving(_ weights: [[Int: Double]], resolution: Double) -> ([Int], Bool) {
        let n = weights.count
        let degree = weights.map { $0.values.reduce(0, +) }
        let total = degree.reduce(0, +)
        var partition = Partition(community: Array(0..<n), communityDegree: degree, degree: degree, total: total, resolution: resolution)
        guard total > 0 else { return (partition.community, false) }
        var movedAny = false
        var improved = true
        var rounds = 0
        while improved && rounds < 20 {
            rounds += 1
            improved = false
            for i in 0..<n {
                improved = partition.move(i, neighbours: weights[i]) || improved
            }
            movedAny = movedAny || improved
        }
        return (partition.community, movedAny)
    }
}
