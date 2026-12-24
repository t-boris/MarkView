import CoreGraphics
import Foundation

// The state diagram of one transition table (BUG-112): the statuses of a type as states, the transitions as arrows. This file is the
// pure part, Foundation and CoreGraphics only, so tools/tests/workflow-diagram-tests.sh compiles it on its own: where each state and
// arrow is drawn, which arrow a click hit, and what an arrow drawn between two states means as a transition. Nothing here is stored:
// the diagram is another view of the same `LifecycleRule` values that `.dde/workflow/workflow.json` holds.
//
// Layout. One column ("lane") per status role, in the order of a piece of work's life: not started, active, completed, cancelled.
// The states of a lane are stacked in the order of the statuses. One rule is one arrow: a curve from each of its sources to a
// junction just before the target, and one arrowhead, so a step that may start from five statuses reads as one step. Two shapes
// would be unreadable if every pair were drawn, so they are drawn once:
//   * a lane (of two or more states) that a rule covers completely is one tail from the lane's frame, not one per state (the
//     cancellation of a feature starts from every specification stage);
//   * the states of a lane that may each be entered from every other state of that lane (the specification stages) are entered
//     from a bar on the lane's left edge, one short arrow per state, and the lane is marked "any order".

struct WorkflowDiagram {
    struct Metrics {
        var nodeHeight: CGFloat = 28
        /// The vertical gap between the states of a lane: the curves between the lanes fan out in it.
        var nodeGap: CGFloat = 22
        var lanePadding: CGFloat = 12
        /// The left padding of a lane that has a bar for entries from its own states.
        var entryPadding: CGFloat = 26
        var laneHeader: CGFloat = 30
        var laneBottom: CGFloat = 22
        var gutter: CGFloat = 84
        /// Wider windows widen the gaps between the lanes, where the curves and their names need room, up to this.
        var maxGutter: CGFloat = 190
        /// The straight last piece of an arrow, from its junction to the state.
        var stub: CGFloat = 34
        var minNodeWidth: CGFloat = 108
        var maxNodeWidth: CGFloat = 168
        /// How far apart arrows that meet the same side of a state are.
        var slot: CGFloat = 10
        /// Room right of the last lane for the curves that leave and enter its states on that side, and for their names.
        var rightMargin: CGFloat = 70
        /// Where the bar of a lane's own entries stands, from the lane's left edge.
        var barInset: CGFloat = 7
        /// How many times larger than the basic size this is drawn: the lengths above already include it; drawing code that has
        /// lengths of its own (text sizes, line widths) multiplies them by it.
        var zoom: CGFloat = 1

        init() {}

        /// The metrics of a drawing `zoom` times as large: every length grows and nothing else changes.
        init(zoom: CGFloat) {
            nodeHeight *= zoom; nodeGap *= zoom; lanePadding *= zoom; entryPadding *= zoom; laneHeader *= zoom; laneBottom *= zoom
            gutter *= zoom; maxGutter *= zoom; stub *= zoom; minNodeWidth *= zoom; maxNodeWidth *= zoom; slot *= zoom
            rightMargin *= zoom; barInset *= zoom
            self.zoom = zoom
        }
    }

    struct Node: Identifiable, Equatable {
        let id: String
        let title: String
        let role: LifecycleRole
        let frame: CGRect
    }

    struct Lane: Identifiable, Equatable {
        let role: LifecycleRole
        let frame: CGRect
        /// The rules whose arrows enter a state of this lane from the lane's own bar.
        let entryRules: [Int]
        /// The vertical extent of that bar, when there is one.
        let bar: ClosedRange<CGFloat>?
        /// Every state of the lane is entered from the bar: the states may be taken in any order.
        let isClique: Bool
        var id: LifecycleRole { role }
    }

    /// The part of an arrow that ends at one side of the target: the curves from its sources, the junction they meet in, and the
    /// last straight piece with the arrowhead.
    struct Branch: Equatable {
        let tails: [[CGPoint]]
        /// From the junction to the tip.
        let stub: [CGPoint]
        let tip: CGPoint
        /// Whether the arrow moves to the right at its tip (it enters the target from the left).
        let pointsRight: Bool
        /// A short arrow from the bar of the target's own lane (no tails).
        let isEntry: Bool
    }

    struct Arrow: Identifiable, Equatable {
        /// The index of the rule in the table.
        let rule: Int
        let kind: TransitionKind
        let branches: [Branch]
        var id: Int { rule }
    }

    /// The name of one branch of an arrow ("Completion · automatic") and where it is drawn: centred on a point of the arrow, clear of
    /// the other names, the states, the lane titles and the arrowheads (BUG-116).
    struct Label: Equatable {
        /// The index of the rule in the table.
        let rule: Int
        let text: String
        /// The plate the name sits on.
        let frame: CGRect
        /// The point of the arrow it is centred on.
        let anchor: CGPoint
    }

    let lanes: [Lane]
    let nodes: [Node]
    let arrows: [Arrow]
    /// One name for each branch of each arrow, except the short arrows from a lane's own bar.
    let labels: [Label]
    /// Rules that cannot be drawn: no source, or a status the type does not have. They are still edited from the list under the diagram.
    let unattached: [Int]
    let size: CGSize
    let metrics: Metrics

    /// The parts of a layout before its arrows are named.
    struct Drawing {
        var lanes: [Lane] = []
        var nodes: [Node] = []
        var arrows: [Arrow] = []
        let unattached: [Int]
        var size: CGSize = .zero
    }

    init(statuses: [WorkflowStatus], rules: [LifecycleRule], width: CGFloat, metrics: Metrics = Metrics()) {
        self = Self.build(statuses: statuses, rules: rules, width: width, m: metrics)
    }

    private init(_ drawing: Drawing, labels: [Label], metrics: Metrics) {
        self.metrics = metrics
        self.lanes = drawing.lanes
        self.nodes = drawing.nodes
        self.arrows = drawing.arrows
        self.labels = labels
        self.unattached = drawing.unattached
        self.size = drawing.size
    }

    /// How many times larger than the basic size the diagram is drawn in a tab `available` wide: as large as fits the width (and not
    /// taller than `maxHeight`, or larger than `maxZoom` times), or smaller when the tab is narrower than the basic size.
    static func zoom(statuses: [WorkflowStatus], rules: [LifecycleRule], available: CGFloat, maxHeight: CGFloat = 700, maxZoom: CGFloat = 2.2) -> CGFloat {
        // Width 0 asks for the narrowest layout there is: the smallest states and gaps.
        let basic = WorkflowDiagram(statuses: statuses, rules: rules, width: 0)
        guard basic.size.width > 0, basic.size.height > 0 else { return 1 }
        return max(0.4, min(available / basic.size.width, maxHeight / basic.size.height, maxZoom))
    }

    // MARK: Hit testing

    func node(at point: CGPoint) -> Node? { nodes.first { $0.frame.contains(point) } }

    /// The rule of the arrow nearest to `point`, when one passes within `tolerance`.
    func rule(near point: CGPoint, tolerance: CGFloat = 6) -> Int? {
        let lines = arrows.flatMap { arrow in
            arrow.branches.flatMap { branch in (branch.tails + [branch.stub]).map { (rule: arrow.rule, points: $0) } }
        }
        var best: (rule: Int, distance: CGFloat)?
        for line in lines {
            let d = Self.distance(from: point, toPolyline: line.points)
            if d <= tolerance, d < (best?.distance ?? .infinity) { best = (line.rule, d) }
        }
        return best?.rule
    }

    static func distance(from p: CGPoint, toPolyline line: [CGPoint]) -> CGFloat {
        guard line.count > 1 else { return line.first.map { hypot($0.x - p.x, $0.y - p.y) } ?? .infinity }
        var best = CGFloat.infinity
        for i in 1..<line.count {
            let a = line[i - 1], b = line[i]
            let dx = b.x - a.x, dy = b.y - a.y
            let length2 = dx * dx + dy * dy
            let t = length2 == 0 ? 0 : max(0, min(1, ((p.x - a.x) * dx + (p.y - a.y) * dy) / length2))
            best = min(best, hypot(a.x + t * dx - p.x, a.y + t * dy - p.y))
        }
        return best
    }

    // MARK: Layout

    /// The diagram with its arrows named. The lanes are as high as their states need; when the names of the arrows do not fit without
    /// lying on one another, on a state or on an arrowhead, the states are spread further apart, a little at a time, until they do
    /// (BUG-116): a flow with many transitions is taller than one with few.
    private static func build(statuses: [WorkflowStatus], rules: [LifecycleRule], width: CGFloat, m: Metrics) -> WorkflowDiagram {
        let layout = Layout(statuses: statuses, rules: rules, width: width, m: m)
        var growth: CGFloat = 0
        var drawn = layout.drawing(growth: growth)
        // Room for the arrows themselves: each named arrow gets a band of `arrowPitch` of the height, so that ten transitions between
        // two rows of states are not squeezed into the height of two states.
        let named = drawn.arrows.reduce(0) { $0 + $1.branches.filter { !$0.isEntry }.count }
        let wanted = m.laneHeader + m.laneBottom + CGFloat(named) * arrowPitch * m.zoom
        if drawn.size.height < wanted {
            growth = wanted - drawn.size.height
            drawn = layout.drawing(growth: growth)
        }
        var placed = placeLabels(on: drawn, rules: rules, metrics: m)
        var attempts = 0
        while placed.crowded, attempts < maxGrowthSteps {
            attempts += 1
            growth += growthStep * m.zoom
            drawn = layout.drawing(growth: growth)
            placed = placeLabels(on: drawn, rules: rules, metrics: m)
        }
        return WorkflowDiagram(drawn, labels: placed.labels, metrics: m)
    }

    /// How much taller the diagram gets at each try, at the basic size, and how many tries it has.
    private static let growthStep: CGFloat = 10
    private static let maxGrowthSteps = 24
    /// The height each named arrow is given, at the basic size.
    private static let arrowPitch: CGFloat = 26
}

