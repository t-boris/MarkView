import Foundation

/// One source citation of a workflow step, taken from a node or an edge of its graph.
struct StepCitation {
    /// What makes two citations the same one.
    struct Key: Hashable {
        let stepID: String
        let path: String
        let line: Int
        let endLine: Int
    }

    let stepID: String
    let stepTitle: String
    let stepSymbol: String?
    let source: ProcessGraph.Source

    var key: Key { Key(stepID: stepID, path: source.path, line: source.line, endLine: source.endLine) }

    /// Every distinct citation of `graph`: the nodes' first, then the edges'.
    static func all(in graph: ProcessGraph) -> [StepCitation] {
        let nodesByID = Dictionary(
            graph.nodes.map { ($0.id, $0) },
            uniquingKeysWith: { first, _ in first }
        )
        let cited = graph.nodes.flatMap { citations(of: $0) }
            + graph.edges.flatMap { citations(of: $0, nodesByID: nodesByID) }
        var seen: Set<Key> = []
        return cited.filter { seen.insert($0.key).inserted }
    }

    private static func citations(of node: ProcessGraph.Node) -> [StepCitation] {
        let symbol = nonEmptySymbol(node.symbol)
        return node.sources.map {
            StepCitation(stepID: node.id, stepTitle: node.title, stepSymbol: symbol, source: $0)
        }
    }

    /// An edge's citations belong to the step it leaves, or to the one it enters when it leaves an external system.
    private static func citations(of edge: ProcessGraph.Edge, nodesByID: [String: ProcessGraph.Node]) -> [StepCitation] {
        let attributedNode: ProcessGraph.Node?
        if let fromNode = nodesByID[edge.from], fromNode.kind != .external {
            attributedNode = fromNode
        } else if let toNode = nodesByID[edge.to] {
            attributedNode = toNode
        } else {
            attributedNode = nodesByID[edge.from]
        }

        let stepID = attributedNode?.id ?? edge.from
        let stepTitle = attributedNode?.title ?? (edge.label.isEmpty ? edge.id : edge.label)
        let symbol = nonEmptySymbol(attributedNode?.symbol ?? "")
        return edge.sources.map {
            StepCitation(stepID: stepID, stepTitle: stepTitle, stepSymbol: symbol, source: $0)
        }
    }

    private static func nonEmptySymbol(_ symbol: String) -> String? {
        let trimmed = symbol.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.isEmpty ? nil : trimmed
    }
}
