import Foundation

/// Communities of a weighted undirected graph (Louvain). The result does not depend on dictionary order.
enum SourceCommunities {
    /// Returns a community number for every node in `0..<count`. A node without edges keeps a community of its own.
    static func detect(count: Int, edges: [(Int, Int, Double)]) -> [Int] {
        var membership = Array(0..<count)
        var graph = Array(repeating: [Int: Double](), count: count)
        // Twice the weight inside a merged node; edges between different nodes are stored from both ends.
        var loops = Array(repeating: 0.0, count: count)
        for (left, right, weight) in edges where left != right {
            graph[left][right, default: 0] += weight
            graph[right][left, default: 0] += weight
        }
        while true {
            let community = move(graph, loops: loops)
            var number: [Int: Int] = [:]
            for value in community where number[value] == nil { number[value] = number.count }
            guard number.count < graph.count else { return membership }
            membership = membership.map { number[community[$0]] ?? 0 }
            var next = Array(repeating: [Int: Double](), count: number.count)
            var nextLoops = Array(repeating: 0.0, count: number.count)
            for (node, neighbours) in graph.enumerated() {
                let from = number[community[node]] ?? 0
                nextLoops[from] += loops[node]
                for (other, weight) in neighbours {
                    let to = number[community[other]] ?? 0
                    if from == to { nextLoops[from] += weight } else { next[from][to, default: 0] += weight }
                }
            }
            graph = next
            loops = nextLoops
        }
    }

    /// One level: each node joins the neighbouring community with the largest modularity gain until none moves.
    private static func move(_ graph: [[Int: Double]], loops: [Double]) -> [Int] {
        let degrees = graph.indices.map { graph[$0].values.reduce(loops[$0], +) }
        let total = degrees.reduce(0, +)
        var community = Array(graph.indices)
        guard total > 0 else { return community }
        var totals = degrees
        var moved = true
        var rounds = 0
        while moved && rounds < 32 {
            moved = false
            rounds += 1
            for node in graph.indices {
                var links: [Int: Double] = [:]
                for (other, weight) in graph[node] { links[community[other], default: 0] += weight }
                let current = community[node]
                totals[current] -= degrees[node]
                var best = current
                var gain = (links[current] ?? 0) - totals[current] * degrees[node] / total
                for candidate in links.keys.sorted() where candidate != current {
                    let value = (links[candidate] ?? 0) - totals[candidate] * degrees[node] / total
                    if value > gain + 1e-9 { (best, gain) = (candidate, value) }
                }
                totals[best] += degrees[node]
                community[node] = best
                if best != current { moved = true }
            }
        }
        return community
    }
}
