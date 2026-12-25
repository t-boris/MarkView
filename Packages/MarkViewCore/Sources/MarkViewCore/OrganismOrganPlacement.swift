import Foundation

/// Places modules organ by organ: the modules of an organ form one cluster with room between them, and the
/// organs are spread apart, pulled together only by the links between them.
enum OrganismOrganPlacement {
    /// Free space between two modules of one organ.
    static let moduleClearance = 4.4
    /// Free space between two organs: wide enough to read each organ as one body.
    static let organClearance = 12.0

    private struct Cluster {
        var id: String
        var moduleIds: [String]
    }

    /// Where a module of `system` sits inside its organ, as a direction from the organ's middle: interface on top,
    /// data below, shared ground behind, transport in front, runtime and adapters on the flanks. Every organ
    /// repeats this plan, so a system is found in the same place of each organ.
    static func systemDirection(_ system: OrganismPhysiologicalSystem) -> OrganismVec3 {
        switch system {
        case .sensory: return OrganismVec3(x: 0, y: 1, z: 0.35)
        case .nervous: return .zero
        case .circulatory: return OrganismVec3(x: 0, y: 0.15, z: 1)
        case .digestive: return OrganismVec3(x: 0, y: -1, z: 0.2)
        case .skeletal: return OrganismVec3(x: 0, y: -0.25, z: -1)
        case .connective: return OrganismVec3(x: 0, y: 0.35, z: -1)
        case .muscular: return OrganismVec3(x: 1, y: -0.2, z: 0)
        case .respiratory: return OrganismVec3(x: -1, y: -0.2, z: 0)
        case .immune: return OrganismVec3(x: 0, y: 0.7, z: 0.8)
        }
    }

    static func placements(
        modules: [OrganismModule],
        organs: [String: OrganismOrganAnatomy],
        vessels: [OrganismModuleVessel],
        groups: [OrganismOrganGroup],
        buses: [OrganismMessageBus]
    ) -> [String: OrganismNodePlacement] {
        guard !modules.isEmpty else { return [:] }
        let moduleById = Dictionary(uniqueKeysWithValues: modules.map { ($0.id, $0) })
        func radius(of id: String) -> Double { OrganismLayoutEngine.moduleRadius(loc: moduleById[id]?.loc ?? 1) }

        let clusters = clusters(of: modules, groups: groups)
        let linkWeight = linkWeights(vessels: vessels, buses: buses)

        // 1. Inside each organ.
        var locals: [[OrganismVec3]] = []
        var clusterRadii: [Double] = []
        for cluster in clusters {
            let radii = cluster.moduleIds.map(radius(of:))
            let systems = cluster.moduleIds.map { organs[$0]?.system ?? .nervous }
            let placed = placeModulesInsideOrgan(ids: cluster.moduleIds, radii: radii, systems: systems, linkWeight: linkWeight)
            locals.append(placed)
            var reach = 0.0
            for (i, local) in placed.enumerated() { reach = max(reach, local.length + radii[i]) }
            clusterRadii.append(reach)
        }

        // 2. The organs among themselves.
        let centers = placeOrganCenters(clusters: clusters, clusterRadii: clusterRadii, linkWeight: linkWeight, organs: organs)

        var result: [String: OrganismNodePlacement] = [:]
        result.reserveCapacity(modules.count)
        for (c, cluster) in clusters.enumerated() {
            for (i, id) in cluster.moduleIds.enumerated() {
                result[id] = OrganismNodePlacement(position: centers[c] + locals[c][i], radius: radius(of: id))
            }
        }
        return result
    }

    /// Every module in exactly one cluster; modules without an organ are clusters of their own.
    private static func clusters(of modules: [OrganismModule], groups: [OrganismOrganGroup]) -> [Cluster] {
        let known = Set(modules.map(\.id))
        var clusters: [Cluster] = []
        var clustered = Set<String>()
        for group in groups.sorted(by: { $0.id < $1.id }) where group.id != OrganismOrganGrouping.unassignedID {
            let ids = group.moduleIds.filter { known.contains($0) && !clustered.contains($0) }.sorted()
            guard !ids.isEmpty else { continue }
            ids.forEach { clustered.insert($0) }
            clusters.append(Cluster(id: group.id, moduleIds: ids))
        }
        for mod in modules where !clustered.contains(mod.id) {
            clusters.append(Cluster(id: "organ:\(mod.id)", moduleIds: [mod.id]))
        }
        return clusters
    }

    /// The key of an unordered pair of ids.
    private static func pairKey(_ a: String, _ b: String) -> String {
        a < b ? "\(a)|\(b)" : "\(b)|\(a)"
    }

    /// Link weights: imports and calls between modules, plus deliveries over a bus.
    private static func linkWeights(vessels: [OrganismModuleVessel], buses: [OrganismMessageBus]) -> [String: Double] {
        var linkWeight: [String: Double] = [:]
        func addLink(_ a: String, _ b: String, _ weight: Double) {
            guard a != b else { return }
            linkWeight[pairKey(a, b), default: 0] += weight
        }
        for vessel in vessels { addLink(vessel.sourceModuleId, vessel.targetModuleId, 1.0) }
        for bus in buses {
            for delivery in bus.deliveries { addLink(delivery.sourceModuleId, delivery.targetModuleId, 0.5) }
        }
        return linkWeight
    }

    private static func placeModulesInsideOrgan(
        ids: [String],
        radii: [Double],
        systems: [OrganismPhysiologicalSystem],
        linkWeight: [String: Double]
    ) -> [OrganismVec3] {
        let n = ids.count
        if n == 1 { return [.zero] }

        // The cluster is as wide as its modules need with their clearance.
        var volume = 0.0
        for r in radii { volume += pow(r + moduleClearance * 0.5, 3) }
        let spread = pow(volume, 1.0 / 3.0) * 1.15

        let targets = systems.map { system -> OrganismVec3 in
            let direction = systemDirection(system)
            return direction.lengthSquared > 1e-9 ? direction.normalized * (spread * 0.62) : .zero
        }
        // Start near the target, on a deterministic spiral so equal targets do not coincide.
        let start = targets.enumerated().map { i, target -> OrganismVec3 in
            let u = (Double(i) + 0.5) / Double(n)
            let angle = Double(i) * OrganismGeometry.goldenAngle
            return target + OrganismGeometry.spherePoint(radius: 1, height: 1.0 - 2.0 * u, angle: angle) * (spread * 0.45)
        }

        let relaxation = OrganismForceRelaxation(
            names: ids,
            radii: radii,
            springs: moduleSprings(ids: ids, linkWeight: linkWeight),
            rules: OrganismForceRelaxation.Rules(
                clearance: moduleClearance, reach: 1.25, overlapPush: 0.9, nearPush: 0.25,
                springSlack: 1.3, springPull: 0.08, iterations: 70, coolingDepth: 0.8,
                stepLimit: max(1.0, spread * 0.22), seedPrefix: "in"
            )
        )
        return relaxation.settle(start, separationSeed: "organ") { i, force, position in
            force + (targets[i] - position) * 0.10
        }
    }

    private static func moduleSprings(ids: [String], linkWeight: [String: Double]) -> [OrganismForceRelaxation.Spring] {
        var springs: [OrganismForceRelaxation.Spring] = []
        OrganismGeometry.forEachPair(ids.count) { i, j in
            guard let weight = linkWeight[pairKey(ids[i], ids[j])] else { return }
            springs.append(.init(a: i, b: j, strength: min(1.0, 0.35 + log2(1.0 + weight) * 0.2)))
        }
        return springs
    }

    private static func placeOrganCenters(
        clusters: [Cluster],
        clusterRadii: [Double],
        linkWeight: [String: Double],
        organs: [String: OrganismOrganAnatomy]
    ) -> [OrganismVec3] {
        let n = clusters.count
        if n == 1 { return [.zero] }

        let links = clusterLinks(clusters: clusters, linkWeight: linkWeight)

        var volume = 0.0
        for r in clusterRadii { volume += pow(r + organClearance * 0.5, 3) }
        let bodyRadius = pow(volume, 1.0 / 3.0) * 1.2

        let relaxation = OrganismForceRelaxation(
            names: clusters.map(\.id),
            radii: clusterRadii,
            springs: links.springs,
            rules: OrganismForceRelaxation.Rules(
                clearance: organClearance, reach: 1.3, overlapPush: 0.8, nearPush: 0.2,
                springSlack: 1.4, springPull: 0.05, iterations: 110, coolingDepth: 0.85,
                stepLimit: max(2.0, bodyRadius * 0.12), seedPrefix: "org"
            )
        )
        let start = startingCenters(ids: clusters.map(\.id), degree: links.degree, bodyRadius: bodyRadius)
        let targets = clusters.map { cluster in
            let directions = cluster.moduleIds.compactMap { organs[$0]?.system }.map(systemDirection)
            return OrganismGeometry.centroid(of: directions) * bodyRadius
        }
        return relaxation.settle(start, separationSeed: "body") { index, force, position in
            force + (targets[index] - position) * 0.06
        }
    }

    /// The springs between clusters, and how strongly each cluster is linked to the others.
    private static func clusterLinks(
        clusters: [Cluster],
        linkWeight: [String: Double]
    ) -> (springs: [OrganismForceRelaxation.Spring], degree: [Double]) {
        var clusterOfModule: [String: Int] = [:]
        for (idx, cluster) in clusters.enumerated() {
            for id in cluster.moduleIds { clusterOfModule[id] = idx }
        }

        var weights: [String: Double] = [:]
        var degree = Array(repeating: 0.0, count: clusters.count)
        for (key, weight) in linkWeight {
            let parts = key.split(separator: "|", maxSplits: 1).map(String.init)
            guard parts.count == 2, let a = clusterOfModule[parts[0]], let b = clusterOfModule[parts[1]], a != b else { continue }
            weights[a < b ? "\(a)|\(b)" : "\(b)|\(a)", default: 0] += weight
            degree[a] += weight
            degree[b] += weight
        }

        let springs = weights.keys.sorted().compactMap { key -> OrganismForceRelaxation.Spring? in
            let parts = key.split(separator: "|").compactMap { Int($0) }
            guard parts.count == 2, let weight = weights[key] else { return nil }
            return .init(a: parts[0], b: parts[1], strength: min(1.0, 0.25 + log2(1.0 + weight) * 0.15))
        }
        return (springs: springs, degree: degree)
    }

    /// The most connected organs start in the middle, the loosely connected ones on the outside.
    private static func startingCenters(ids: [String], degree: [Double], bodyRadius: Double) -> [OrganismVec3] {
        let n = ids.count
        let order = (0..<n).sorted { lhs, rhs in
            degree[lhs] != degree[rhs] ? degree[lhs] > degree[rhs] : ids[lhs] < ids[rhs]
        }
        var positions = Array(repeating: OrganismVec3.zero, count: n)
        for (rank, idx) in order.enumerated() {
            let u = (Double(rank) + 0.5) / Double(n)
            let radial = bodyRadius * pow(u, 1.0 / 3.0)
            let y = 1.0 - 2.0 * ((Double(rank) * 0.618033988749895).truncatingRemainder(dividingBy: 1.0))
            let angle = Double(rank) * OrganismGeometry.goldenAngle
            let point = OrganismGeometry.spherePoint(radius: radial, height: y, angle: angle)
            positions[idx] = OrganismVec3(x: point.x, y: point.y * 1.1, z: point.z * 0.7)
        }
        return positions
    }
}
