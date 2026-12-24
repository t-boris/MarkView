import CoreGraphics
import Foundation

extension WorkflowDiagram {
    // MARK: Names of the arrows (BUG-116)

    /// The plate of a name: the text is about `0.58 × its size` wide per character (an over-estimate on purpose: the view draws the
    /// text itself, and a plate that is a little too large costs nothing), and a line high per line.
    static func labelSize(_ text: String, zoom: CGFloat) -> CGSize {
        let lines = text.split(separator: "\n", omittingEmptySubsequences: false)
        let longest = lines.map(\.count).max() ?? 0
        return CGSize(width: (CGFloat(longest) * 6.1 + 8) * zoom, height: (3 + 14 * CGFloat(lines.count)) * zoom)
    }

    /// A name on two lines, "Completion ·\nautomatic" → "Completion" over "automatic": half as wide, so it fits in the gap between
    /// two lanes where the one-line name would lie on a state. nil for a name that has no second part.
    static func twoLines(_ text: String) -> String? {
        guard let split = text.range(of: " · ") else { return nil }
        return text.replacingCharacters(in: split, with: "\n")
    }

    /// The air kept around a name, at the basic size: two names never touch.
    private static let labelMargin: CGFloat = 4

    /// A name still to be placed: the ways it can be written, the one-line one first, and the points of its branch.
    private struct PendingLabel {
        let rule: Int
        let variants: [(text: String, size: CGSize)]
        let tip: CGPoint
        let points: [CGPoint]
    }

    /// What a name has to keep clear of: the lane titles, the "any order" notes and the arrowheads never, the states if it can.
    private struct Obstacles {
        let bounds: CGRect
        let blocked: [CGRect]
        let nodes: [CGRect]
        let margin: CGFloat
        let zoom: CGFloat
    }

    private typealias Placed = (label: Label, cost: CGFloat, clear: Bool)

    /// Where each branch of each arrow carries its name. A name is centred on a point of its own arrow, so it is clear which arrow it
    /// names. Of the points that keep clear of the names already placed, the lane titles, the "any order" notes, the arrowheads and
    /// the edge of the drawing, it takes one that also keeps clear of the states, and the one nearest the arrowhead among those.
    /// `crowded` says that some name had no such point, so the caller makes the drawing taller and tries again.
    static func placeLabels(on drawing: Drawing, rules: [LifecycleRule], metrics: Metrics) -> (labels: [Label], crowded: Bool) {
        let obstacles = obstacles(of: drawing, metrics: metrics)
        var placed: [Label] = []
        var crowded = false
        for item in pendingLabels(of: drawing, rules: rules, zoom: metrics.zoom) {
            guard let chosen = bestPlace(for: item, avoiding: placed, obstacles: obstacles) else {
                crowded = true
                // Nothing is free: the name goes at the arrowhead, as it always did, so that it is drawn at all.
                placed.append(labelAtTip(item, zoom: metrics.zoom))
                continue
            }
            if !chosen.clear { crowded = true }
            placed.append(chosen.label)
        }
        // The names in the order of the rules, as the arrows are.
        placed.sort { ($0.rule, $0.frame.minY, $0.frame.minX) < ($1.rule, $1.frame.minY, $1.frame.minX) }
        return (placed, crowded)
    }

    private static func obstacles(of drawing: Drawing, metrics: Metrics) -> Obstacles {
        let zoom = metrics.zoom
        var blocked: [CGRect] = drawing.lanes.map { CGRect(x: $0.frame.minX, y: 0, width: $0.frame.width, height: metrics.laneHeader) }
        for lane in drawing.lanes where lane.isClique {
            blocked.append(CGRect(x: lane.frame.maxX - 70 * zoom, y: lane.frame.maxY - 24 * zoom, width: 70 * zoom, height: 24 * zoom))
        }
        for branch in drawing.arrows.flatMap(\.branches) {
            blocked.append(CGRect(x: branch.tip.x - 9 * zoom, y: branch.tip.y - 9 * zoom, width: 18 * zoom, height: 18 * zoom))
        }
        return Obstacles(bounds: CGRect(origin: .zero, size: drawing.size), blocked: blocked,
                         nodes: drawing.nodes.map { $0.frame.insetBy(dx: -2 * zoom, dy: -2 * zoom) },
                         margin: labelMargin * zoom, zoom: zoom)
    }

    /// The names to place; those with the fewest places to go choose first.
    private static func pendingLabels(of drawing: Drawing, rules: [LifecycleRule], zoom: CGFloat) -> [PendingLabel] {
        var pending: [PendingLabel] = []
        for arrow in drawing.arrows where rules.indices.contains(arrow.rule) {
            let rule = rules[arrow.rule]
            let text = TransitionStory.labelWords(for: rule, automatic: TransitionStory.isAutomatic(rule))
            let variants = ([text] + [twoLines(text)].compactMap { $0 }).map { (text: $0, size: labelSize($0, zoom: zoom)) }
            for branch in arrow.branches where !branch.isEntry {
                pending.append(PendingLabel(rule: arrow.rule, variants: variants, tip: branch.tip, points: anchorPoints(of: branch)))
            }
        }
        pending.sort { ($0.points.count, $0.rule) < ($1.points.count, $1.rule) }
        return pending
    }

    /// The points of a branch a name may be centred on.
    private static func anchorPoints(of branch: Branch) -> [CGPoint] {
        ([branch.stub] + branch.tails).flatMap { line -> [CGPoint] in
            guard line.count > 1 else { return [] }
            guard line.count == 2 else { return line }
            // The straight pieces are only their two ends; take points between them too.
            return (0...6).map { i in
                let t = CGFloat(i) / 6
                return CGPoint(x: line[0].x + (line[1].x - line[0].x) * t, y: line[0].y + (line[1].y - line[0].y) * t)
            }
        }
    }

    private static func bestPlace(for item: PendingLabel, avoiding placed: [Label], obstacles: Obstacles) -> Placed? {
        var best: Placed?
        for (variant, written) in item.variants.enumerated() {
            for point in item.points {
                let frame = CGRect(x: point.x - written.size.width / 2, y: point.y - written.size.height / 2,
                                   width: written.size.width, height: written.size.height)
                guard isFree(frame, of: placed, obstacles: obstacles) else { continue }
                let overlap = overlapArea(frame, with: obstacles.nodes)
                // Free of the states first, then the one-line name, then the point nearest the arrowhead.
                let cost = overlap * 1000 + CGFloat(variant) * 40 * obstacles.zoom + hypot(point.x - item.tip.x, point.y - item.tip.y)
                if best.map({ cost < $0.cost }) ?? true {
                    best = (Label(rule: item.rule, text: written.text, frame: frame, anchor: point), cost, overlap == 0)
                }
            }
        }
        return best
    }

    private static func isFree(_ frame: CGRect, of placed: [Label], obstacles: Obstacles) -> Bool {
        let margin = obstacles.margin
        return obstacles.bounds.contains(frame) && !obstacles.blocked.contains(where: { $0.intersects(frame) })
            && !placed.contains(where: { $0.frame.insetBy(dx: -margin, dy: -margin).intersects(frame) })
    }

    private static func overlapArea(_ frame: CGRect, with nodes: [CGRect]) -> CGFloat {
        var overlap: CGFloat = 0
        for node in nodes where node.intersects(frame) {
            let common = node.intersection(frame)
            overlap += common.width * common.height
        }
        return overlap
    }

    private static func labelAtTip(_ item: PendingLabel, zoom: CGFloat) -> Label {
        let written = item.variants[0]
        let frame = CGRect(x: item.tip.x - written.size.width / 2, y: item.tip.y - written.size.height - 4 * zoom,
                           width: written.size.width, height: written.size.height)
        return Label(rule: item.rule, text: written.text, frame: frame, anchor: item.tip)
    }
}
