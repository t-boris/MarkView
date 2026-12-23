import CoreGraphics
import Foundation

// End-to-End QA (feature end-to-end-qa, REQ-001): where each step and connection of a scenario is drawn. The main line runs left to right
// along the top; each fork continues on a row of its own below the step it forks from. Pure (Foundation and CoreGraphics), so
// the app-hosted QA tests check it: nothing here draws.

struct QAGraphLayout {
    struct Metrics {
        var nodeWidth: CGFloat = 176
        var nodeHeight: CGFloat = 58
        var columnGap: CGFloat = 54
        var rowGap: CGFloat = 26
        var margin: CGFloat = 28
    }

    struct Node: Identifiable, Equatable {
        let id: String
        let frame: CGRect
        let column: Int
        let row: Int
        /// True for a step the start does not lead to; these are kept in rows below the graph.
        let loose: Bool
    }

    struct Edge: Identifiable, Equatable {
        let from: String
        let to: String
        let label: String?
        /// The start, the two control points and the end of one cubic curve.
        let curve: [CGPoint]
        let labelPoint: CGPoint
        var id: String { from + ">" + to }
    }

    let nodes: [Node]
    let edges: [Edge]
    let size: CGSize
    let metrics: Metrics

    func node(_ id: String) -> Node? { nodes.first { $0.id == id } }

    func node(at point: CGPoint) -> Node? { nodes.first { $0.frame.contains(point) } }

    /// The connection nearest to `point` within `tolerance`, for selecting it with a click.
    func edge(near point: CGPoint, tolerance: CGFloat = 8) -> Edge? {
        var best: (edge: Edge, distance: CGFloat)?
        for edge in edges {
            let line = QAGraphLayout.flatten(edge.curve)
            let distance = QAGraphLayout.distance(from: point, toPolyline: line)
            if distance <= tolerance, distance < (best?.distance ?? .infinity) { best = (edge, distance) }
        }
        return best?.edge
    }

    static func make(_ scenario: QAScenario, metrics m: Metrics = Metrics()) -> QAGraphLayout {
        let walk = Walk(scenario)
        let columns = Self.columns(of: walk, maxRounds: scenario.nodes.count)
        var rows = Rows()
        if let start = scenario.start, walk.reached.contains(start) {
            rows.place(start, at: 0)
            rows.descend(start, along: walk)
        }
        let nodes = placedNodes(scenario, walk: walk, columns: columns, rows: rows, metrics: m)
        let width = (nodes.map(\.frame.maxX).max() ?? 0) + m.margin
        let height = (nodes.map(\.frame.maxY).max() ?? 0) + m.margin + 44
        return QAGraphLayout(nodes: nodes, edges: routedEdges(scenario, between: nodes),
                             size: CGSize(width: max(width, 2 * m.margin), height: max(height, 2 * m.margin)), metrics: m)
    }

    /// Depth first from the start in the order the connections are written: the order of the rows, and the edges that close a loop.
    private struct Walk {
        private(set) var order: [String] = []
        private(set) var reached = Set<String>()
        private var next: [String: [String]] = [:]
        private var back = Set<String>()   // "from>to" of an edge that leads back to a step on the current line
        private var state: [String: Int] = [:]

        init(_ scenario: QAScenario) {
            let known = Set(scenario.nodes.map(\.id))
            for edge in scenario.edges where known.contains(edge.from) && known.contains(edge.to) && edge.from != edge.to {
                if !(next[edge.from] ?? []).contains(edge.to) { next[edge.from, default: []].append(edge.to) }
            }
            if let start = scenario.start, known.contains(start) { visit(start) }
        }

        /// The steps a step leads to, without the connections that close a loop.
        func forward(from id: String) -> [String] { (next[id] ?? []).filter { !back.contains(id + ">" + $0) } }

        private mutating func visit(_ id: String) {
            state[id] = 1
            order.append(id)
            reached.insert(id)
            for child in next[id] ?? [] {
                if state[child] == 1 { back.insert(id + ">" + child) } else if state[child] == nil { visit(child) }
            }
            state[id] = 2
        }
    }

    /// Column: the longest line from the start, loops ignored.
    private static func columns(of walk: Walk, maxRounds: Int) -> [String: Int] {
        var column: [String: Int] = [:]
        for id in walk.order { column[id] = 0 }
        var changed = true
        var rounds = 0
        while changed && rounds <= maxRounds {
            changed = false
            rounds += 1
            for id in walk.order where push(childrenOf: id, along: walk, in: &column) { changed = true }
        }
        return column
    }

    /// Moves every step `id` leads to at least one column right of it; true when one moved.
    private static func push(childrenOf id: String, along walk: Walk, in column: inout [String: Int]) -> Bool {
        var moved = false
        for child in walk.forward(from: id) where walk.reached.contains(child) {
            let wanted = (column[id] ?? 0) + 1
            if (column[child] ?? 0) < wanted { column[child] = wanted; moved = true }
        }
        return moved
    }

    /// Row: a step continues the row of the first line out of its parent; every other line starts a new row.
    /// A row is one chain: it starts at a step that gets a fresh row, and only the first unplaced child of a step continues the
    /// step's row. Every step on the chain has a larger column than its parent (back edges are ignored), so no two steps share a cell.
    private struct Rows {
        private(set) var row: [String: Int] = [:]
        private(set) var last = -1

        mutating func place(_ id: String, at preferred: Int) {
            row[id] = preferred
            last = max(last, preferred)
        }

        mutating func descend(_ id: String, along walk: Walk) {
            var first = true
            for child in walk.forward(from: id) where row[child] == nil {
                place(child, at: first ? (row[id] ?? 0) : last + 1)
                first = false
                descend(child, along: walk)
            }
        }
    }

    private static func placedNodes(_ scenario: QAScenario, walk: Walk, columns: [String: Int], rows: Rows, metrics m: Metrics) -> [Node] {
        func node(_ id: String, column: Int, row: Int, loose: Bool) -> Node {
            let frame = CGRect(x: m.margin + CGFloat(column) * (m.nodeWidth + m.columnGap), y: m.margin + CGFloat(row) * (m.nodeHeight + m.rowGap),
                               width: m.nodeWidth, height: m.nodeHeight)
            return Node(id: id, frame: frame, column: column, row: row, loose: loose)
        }
        var nodes: [Node] = []
        for step in scenario.nodes where walk.reached.contains(step.id) {
            nodes.append(node(step.id, column: columns[step.id] ?? 0, row: rows.row[step.id] ?? 0, loose: false))
        }
        // Steps nothing leads to: rows below the graph, side by side, so they can still be picked and connected.
        let looseRow = rows.last + 2
        var looseColumn = 0
        for step in scenario.nodes where !walk.reached.contains(step.id) && !nodes.contains(where: { $0.id == step.id }) {
            nodes.append(node(step.id, column: looseColumn, row: looseRow, loose: true))
            looseColumn += 1
        }
        return nodes
    }

    /// One curve for each connection between two placed steps, once.
    private static func routedEdges(_ scenario: QAScenario, between nodes: [Node]) -> [Edge] {
        let byID = Dictionary(nodes.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        var drawn = Set<String>()
        return scenario.edges.compactMap { edge -> Edge? in
            guard let from = byID[edge.from], let to = byID[edge.to], edge.from != edge.to, drawn.insert(edge.from + ">" + edge.to).inserted else { return nil }
            let curve = Self.curve(from: from.frame, to: to.frame)
            return Edge(from: edge.from, to: edge.to, label: edge.label, curve: curve, labelPoint: point(on: curve, at: 0.5))
        }
    }

    /// Left to right between the sides of the two steps; under them when the connection leads back.
    private static func curve(from: CGRect, to: CGRect) -> [CGPoint] {
        let back = from.maxX > to.minX
        let p0 = CGPoint(x: back ? from.midX : from.maxX, y: back ? from.maxY : from.midY)
        let p3 = CGPoint(x: back ? to.midX : to.minX, y: back ? to.maxY : to.midY)
        let reach = max(abs(p3.x - p0.x) * 0.5, 24)
        return back
            ? [p0, CGPoint(x: p0.x, y: p0.y + 40), CGPoint(x: p3.x, y: p3.y + 40), p3]
            : [p0, CGPoint(x: p0.x + reach, y: p0.y), CGPoint(x: p3.x - reach, y: p3.y), p3]
    }

    // MARK: Curves

    static func point(on curve: [CGPoint], at t: CGFloat) -> CGPoint {
        guard curve.count == 4 else { return curve.first ?? .zero }
        let u = 1 - t
        let x = u * u * u * curve[0].x + 3 * u * u * t * curve[1].x + 3 * u * t * t * curve[2].x + t * t * t * curve[3].x
        let y = u * u * u * curve[0].y + 3 * u * u * t * curve[1].y + 3 * u * t * t * curve[2].y + t * t * t * curve[3].y
        return CGPoint(x: x, y: y)
    }

    static func flatten(_ curve: [CGPoint], steps: Int = 18) -> [CGPoint] {
        (0...steps).map { point(on: curve, at: CGFloat($0) / CGFloat(steps)) }
    }

    static func distance(from p: CGPoint, toPolyline line: [CGPoint]) -> CGFloat {
        var best = CGFloat.greatestFiniteMagnitude
        for index in 0..<max(line.count - 1, 0) {
            let a = line[index], b = line[index + 1]
            let dx = b.x - a.x, dy = b.y - a.y
            let lengthSquared = dx * dx + dy * dy
            let t = lengthSquared == 0 ? 0 : max(0, min(1, ((p.x - a.x) * dx + (p.y - a.y) * dy) / lengthSquared))
            best = min(best, hypot(p.x - (a.x + t * dx), p.y - (a.y + t * dy)))
        }
        return best
    }
}
