import Foundation

/// A channel followed from its source module.
struct OrganismFlowEdge {
    let targetId: String
    let channel: OrganismProtocolChannel
    let vessel: OrganismModuleVessel?
}

/// A place a request enters the program.
struct OrganismFlowSeed {
    let moduleId: String
    let entryPointName: String
    let filePath: String
    let line: Int
    let priority: Int
}

/// Finds the static vital flows: the most telling chains of channels that start at an entry point.
struct OrganismVitalFlowDiscovery {
    private let index: OrganismModuleIndex
    private let organs: [String: OrganismOrganAnatomy]
    private let externalExchanges: [OrganismExternalExchange]
    private var adjacency: [String: [OrganismFlowEdge]] = [:]
    private var inCounts: [String: Int] = [:]
    /// Vessels already on a chosen path, so later paths prefer the others.
    private var usedEdges = Set<String>()

    init(index: OrganismModuleIndex, organs: [String: OrganismOrganAnatomy], externalExchanges: [OrganismExternalExchange]) {
        self.index = index
        self.organs = organs
        self.externalExchanges = externalExchanges
    }

    private struct Candidate {
        let seed: OrganismFlowSeed
        let edges: [OrganismFlowEdge]
        let score: Double
    }

    mutating func flows(vessels: [OrganismModuleVessel], channels: [OrganismProtocolChannel]) -> [OrganismVitalFlow] {
        guard !channels.isEmpty else { return [] }
        connect(vessels: vessels, channels: channels)
        var candidates: [Candidate] = []
        for seed in entrySeeds().prefix(20) {
            candidates.append(contentsOf: bestCandidates(from: seed))
        }
        let builder = OrganismVitalFlowBuilder(index: index, externalExchanges: externalExchanges)
        return chosen(candidates).enumerated().map { idx, candidate in
            builder.flow(number: idx + 1, seed: candidate.seed, edges: candidate.edges)
        }
    }

    private mutating func connect(vessels: [OrganismModuleVessel], channels: [OrganismProtocolChannel]) {
        let vesselById = Dictionary(uniqueKeysWithValues: vessels.map { ($0.id, $0) })
        for ch in channels where ch.sourceModuleId != ch.targetModuleId && ch.channelKind != .staticImport {
            adjacency[ch.sourceModuleId, default: []].append(
                OrganismFlowEdge(targetId: ch.targetModuleId, channel: ch, vessel: vesselById[ch.vesselId])
            )
            inCounts[ch.targetModuleId, default: 0] += 1
        }
        for key in adjacency.keys { adjacency[key]?.sort { $0.targetId < $1.targetId } }
    }

    // MARK: - Entry Seeds

    private var sources: [OrganismModule] {
        index.modules.filter { !(adjacency[$0.id] ?? []).isEmpty }
    }

    private func entrySeeds() -> [OrganismFlowSeed] {
        var seeds: [OrganismFlowSeed] = [], seenKeys = Set<String>()
        for module in sources.sorted(by: { $0.id < $1.id }) {
            for entry in module.entryPoints where seenKeys.insert("\(module.id)|\(entry.name)").inserted {
                seeds.append(OrganismFlowSeed(
                    moduleId: module.id, entryPointName: entry.name, filePath: entry.filePath,
                    line: entry.line, priority: Self.priority(ofEntryKind: entry.kind)
                ))
            }
            if organs[module.id]?.system == .sensory, seenKeys.insert("\(module.id)|\(module.name)").inserted {
                seeds.append(interfaceSeed(module))
            }
        }
        if seeds.isEmpty { seeds = rootSeeds() }
        return seeds.sorted {
            $0.priority != $1.priority ? $0.priority > $1.priority : ($0.moduleId != $1.moduleId ? $0.moduleId < $1.moduleId : $0.entryPointName < $1.entryPointName)
        }
    }

    private static func priority(ofEntryKind kind: String) -> Int {
        switch kind {
        case "processWorkflow": return 100
        case "handler": return 90
        case "programEntry": return 80
        default: return 65
        }
    }

    /// An interface module is entered through its largest file, whether or not it declares an entry point.
    private func interfaceSeed(_ module: OrganismModule) -> OrganismFlowSeed {
        let largestFile = (index.filesByModule[module.id] ?? []).sorted { $0.loc > $1.loc }.first
        return OrganismFlowSeed(
            moduleId: module.id, entryPointName: module.name, filePath: largestFile?.filePath ?? module.modulePath,
            line: 1, priority: (inCounts[module.id] ?? 0) == 0 ? 75 : 60
        )
    }

    /// Without any entry point, flows start at the modules fewest others call.
    private func rootSeeds() -> [OrganismFlowSeed] {
        let roots = sources.sorted {
            let li = inCounts[$0.id] ?? 0, ri = inCounts[$1.id] ?? 0
            return li != ri ? li < ri : $0.id < $1.id
        }
        return roots.prefix(6).map { module in
            OrganismFlowSeed(
                moduleId: module.id, entryPointName: module.name,
                filePath: (index.filesByModule[module.id] ?? []).first?.filePath ?? module.modulePath,
                line: 1, priority: 40
            )
        }
    }

    // MARK: - Path Search

    private struct Walk {
        let current: String
        let visited: Set<String>
        let edges: [OrganismFlowEdge]
        let score: Double
    }

    /// The best path from a seed, and the best one that ends elsewhere.
    private mutating func bestCandidates(from seed: OrganismFlowSeed) -> [Candidate] {
        var paths: [Walk] = []
        let start = Walk(current: seed.moduleId, visited: [seed.moduleId], edges: [], score: Double(seed.priority) * 0.1)
        explore(start, into: &paths)

        let ranked = Self.ranked(paths)
        var result: [Candidate] = []
        if let best = ranked.first {
            result.append(Candidate(seed: seed, edges: best.edges, score: best.score))
            markUsed(best.edges)
        }
        if let second = ranked.dropFirst().first(where: { $0.edges.last?.targetId != ranked.first?.edges.last?.targetId }) {
            result.append(Candidate(seed: seed, edges: second.edges, score: second.score * 0.92))
            markUsed(second.edges)
        }
        return result
    }

    private mutating func markUsed(_ edges: [OrganismFlowEdge]) {
        for edge in edges { usedEdges.insert(edge.channel.vesselId) }
    }

    /// Multi-hop paths when there are any, best score first.
    private static func ranked(_ paths: [Walk]) -> [Walk] {
        let multiHop = paths.filter { $0.edges.count >= 2 }
        return (multiHop.isEmpty ? paths : multiHop).sorted { lhs, rhs in
            if abs(lhs.score - rhs.score) > 1e-6 { return lhs.score > rhs.score }
            return lhs.edges.map(\.targetId).joined(separator: ",") < rhs.edges.map(\.targetId).joined(separator: ",")
        }
    }

    /// Depth-first over the three best channels of each module, up to six hops.
    private func explore(_ walk: Walk, into paths: inout [Walk]) {
        if walk.edges.count >= 2 { paths.append(walk) }
        if walk.edges.count >= 6 { return }
        let rankedOuts = (adjacency[walk.current] ?? []).sorted { lhs, rhs in
            let ls = score(lhs), rs = score(rhs)
            return ls != rs ? ls > rs : lhs.targetId < rhs.targetId
        }.prefix(3)
        var extended = false
        for edge in rankedOuts where !walk.visited.contains(edge.targetId) {
            extended = true
            let next = Walk(
                current: edge.targetId, visited: walk.visited.union([edge.targetId]),
                edges: walk.edges + [edge], score: walk.score + score(edge)
            )
            explore(next, into: &paths)
        }
        if !extended && walk.edges.count == 1 { paths.append(walk) }
    }

    /// How much a hop tells: crossing into another system, carrying a protocol, being new.
    private func score(_ edge: OrganismFlowEdge) -> Double {
        var score = 2.0
        score += crossingScore(edge.channel)
        if edge.channel.primaryProtocol != .inProcess {
            score += 3.5
        } else if edge.channel.channelKind == .runtimeCall {
            score += 1.5
        }
        if !usedEdges.contains(edge.channel.vesselId) { score += 2.5 }
        return score
    }

    private func crossingScore(_ channel: OrganismProtocolChannel) -> Double {
        switch (organs[channel.sourceModuleId]?.system, organs[channel.targetModuleId]?.system) {
        case (.sensory, .circulatory), (.sensory, .nervous): return 5.5
        case (.circulatory, .nervous), (.circulatory, .digestive), (.circulatory, .muscular), (.circulatory, .sensory): return 4.5
        case (.nervous, .digestive), (.nervous, .muscular), (.nervous, .circulatory): return 5.0
        case (.nervous, .skeletal): return 2.0
        default: return 1.5
        }
    }

    // MARK: - Selection

    /// Up to eight candidates with different module sequences, multi-hop ones first.
    private func chosen(_ candidates: [Candidate]) -> [Candidate] {
        var seenSequences = Set<String>(), result: [Candidate] = []
        let sorted = candidates.sorted { lhs, rhs in
            let lM = lhs.edges.count >= 2 ? 1 : 0, rM = rhs.edges.count >= 2 ? 1 : 0
            if lM != rM { return lM > rM }
            return abs(lhs.score - rhs.score) > 1e-6 ? lhs.score > rhs.score : lhs.seed.moduleId < rhs.seed.moduleId
        }
        for candidate in sorted {
            let sequence = ([candidate.seed.moduleId] + candidate.edges.map(\.targetId)).joined(separator: "->")
            if seenSequences.insert(sequence).inserted {
                result.append(candidate)
                if result.count >= 8 { break }
            }
        }
        return result
    }
}
