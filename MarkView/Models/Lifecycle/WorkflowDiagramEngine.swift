import CoreGraphics
import Foundation

// Where the lanes, states and arrows of a `WorkflowDiagram` go (the rules of the picture are described in
// WorkflowDiagramLayout.swift). What each arrow is made of depends only on the statuses and rules and is decided once; the
// positions depend on how much taller than usual the drawing is asked to be.

extension WorkflowDiagram {
    struct Layout {
        private enum Side: Hashable { case left, right }
        private struct Slot: Hashable { let key: String; let side: Side }
        private struct End { let key: String; let side: Side; let slot: Int }
        private struct BranchPlan { var tails: [End]; var head: End; var entry: Bool }
        private struct ArrowPlan { let rule: Int; let kind: TransitionKind; let branches: [BranchPlan] }
        /// A source of an arrow, ordered by lane and then by status.
        private struct Tail { let key: String; let lane: Int; let order: Int }
        /// Where the lanes and states are: the rectangles by "l:role" and "n:status".
        private struct Placement { var rects: [String: CGRect] = [:]; var nodes: [Node] = []; var size: CGSize = .zero }

        private let rules: [LifecycleRule]
        private let width: CGFloat
        private let m: Metrics
        private let statuses: [WorkflowStatus]
        private var members: [LifecycleRole: [WorkflowStatus]] = [:]
        private var roles: [LifecycleRole] = []
        private var laneIndex: [LifecycleRole: Int] = [:]
        private var roleOf: [String: LifecycleRole] = [:]
        private var statusIndex: [String: Int] = [:]
        /// How many arrow ends meet each side of each state or lane.
        private var counts: [Slot: Int] = [:]
        private var plans: [ArrowPlan] = []
        private var unattached: [Int] = []
        private var entries: [LifecycleRole: [(rule: Int, node: String)]] = [:]

        init(statuses all: [WorkflowStatus], rules: [LifecycleRule], width: CGFloat, m: Metrics) {
            self.rules = rules
            self.width = width
            self.m = m
            var seen = Set<String>()
            statuses = all.filter { seen.insert($0.id).inserted }
            for status in statuses { members[status.role, default: []].append(status) }
            let order: [LifecycleRole] = [.notStarted, .active, .completed, .cancelled]
            roles = order.filter { !(members[$0] ?? []).isEmpty }
            for (i, role) in roles.enumerated() { laneIndex[role] = i }
            for (i, status) in statuses.enumerated() { roleOf[status.id] = status.role; statusIndex[status.id] = i }
            guard !roles.isEmpty else { return }
            for (r, rule) in rules.enumerated() { plan(rule, at: r) }
        }

        func drawing(growth: CGFloat) -> Drawing {
            guard !roles.isEmpty else { return Drawing(unattached: Array(rules.indices)) }
            // 2. Lanes and states.
            let placement = placement(growth: growth)
            // 3. Arrows.
            var barYs: [LifecycleRole: [CGFloat]] = [:]
            let arrows = plans.map { plan in
                Arrow(rule: plan.rule, kind: plan.kind, branches: plan.branches.map { branch($0, in: placement, barYs: &barYs) })
            }
            return Drawing(lanes: lanes(in: placement, barYs: barYs), nodes: placement.nodes, arrows: arrows,
                           unattached: unattached, size: placement.size)
        }

        // MARK: 1. What each rule is made of, and which side of which state or lane each of its ends meets

        private mutating func take(_ key: String, _ side: Side) -> End {
            let slot = Slot(key: key, side: side)
            let index = counts[slot, default: 0]
            counts[slot] = index + 1
            return End(key: key, side: side, slot: index)
        }

        private mutating func plan(_ rule: LifecycleRule, at r: Int) {
            guard let toRole = roleOf[rule.to], let toLane = laneIndex[toRole] else { unattached.append(r); return }
            var sources = rule.from.filter { roleOf[$0] != nil && $0 != rule.to }
            if sources.isEmpty { unattached.append(r); return }
            let collapsed = collapse(&sources, into: rule.to, role: toRole)

            var branches: [BranchPlan] = []
            if collapsed.entry {
                branches.append(BranchPlan(tails: [], head: take("n:" + rule.to, .left), entry: true))
                entries[toRole, default: []].append((r, rule.to))
            }
            // The tails, in the order of the lanes and statuses; a lane's own tail comes before the states of that lane.
            var tails = collapsed.barLanes.map { Tail(key: "l:" + $0.rawValue, lane: laneIndex[$0] ?? 0, order: -1) }
            for id in sources { tails.append(Tail(key: "n:" + id, lane: laneIndex[roleOf[id] ?? toRole] ?? 0, order: statusIndex[id] ?? 0)) }
            tails.sort { ($0.lane, $0.order) < ($1.lane, $1.order) }
            // A source to the left enters from the left; a source to the right, or in the same lane, enters from the right.
            func headSide(_ lane: Int) -> Side { lane < toLane ? .left : .right }
            func outSide(_ lane: Int) -> Side { lane > toLane ? .left : .right }
            for side in [Side.left, .right] {
                let group = tails.filter { headSide($0.lane) == side }
                guard !group.isEmpty else { continue }
                let ends = group.map { take($0.key, outSide($0.lane)) }
                branches.append(BranchPlan(tails: ends, head: take("n:" + rule.to, side), entry: false))
            }
            plans.append(ArrowPlan(rule: r, kind: rule.kind, branches: branches))
        }

        /// Takes out of `sources` the lanes that are drawn once: `entry` when the target's own lane becomes its bar, and the other
        /// lanes the rule covers completely.
        private func collapse(_ sources: inout Set<String>, into target: String,
                              role toRole: LifecycleRole) -> (barLanes: [LifecycleRole], entry: Bool) {
            var barLanes: [LifecycleRole] = []
            var entry = false
            for role in roles {
                let ids = Set((members[role] ?? []).map(\.id))
                if role == toRole {
                    // Entries from the lane's own bar replace the curves of a clique, which starts at three states.
                    if ids.count >= 3, ids.subtracting([target]).isSubset(of: sources) { entry = true; sources.subtract(ids) }
                } else if ids.count >= 2, ids.isSubset(of: sources) {
                    barLanes.append(role)
                    sources.subtract(ids)
                }
            }
            return (barLanes, entry)
        }

        // MARK: 2. Lanes and states

        private func leftPadding(_ role: LifecycleRole) -> CGFloat { entries[role] == nil ? m.lanePadding : m.entryPadding }

        private func placement(growth: CGFloat) -> Placement {
            // Room right of the last lane is kept only when an arrow meets a state of it on that side.
            let lastStates = Set((members[roles[roles.count - 1]] ?? []).map { "n:" + $0.id })
            let rightMargin = counts.keys.contains { $0.side == .right && lastStates.contains($0.key) } ? m.rightMargin : m.lanePadding
            let totalPadding = roles.reduce(CGFloat(0)) { $0 + leftPadding($1) + m.lanePadding }
            let laneCount = CGFloat(roles.count)
            let nodeWidth = min(m.maxNodeWidth, max(m.minNodeWidth, (width - rightMargin - (laneCount - 1) * m.gutter - totalPadding) / laneCount))
            let spare = width - rightMargin - laneCount * nodeWidth - totalPadding
            let gutter = roles.count > 1 ? min(m.maxGutter, max(m.gutter, spare / (laneCount - 1))) : m.gutter
            let tallest = roles.map { members[$0]?.count ?? 0 }.max() ?? 1
            // Growth spreads the states of the tallest lane further apart; when no lane has two states it only lets the lanes sit lower
            // one after the other.
            let gap = m.nodeGap + (tallest > 1 ? growth / CGFloat(tallest - 1) : 0)
            let content = CGFloat(tallest) * m.nodeHeight + CGFloat(tallest - 1) * gap + (tallest > 1 ? 0 : growth)
            let laneHeight = m.laneHeader + content + m.laneBottom
            var placement = Placement()
            var x: CGFloat = 0
            for (laneNumber, role) in roles.enumerated() {
                let list = members[role] ?? []
                let laneWidth = leftPadding(role) + nodeWidth + m.lanePadding
                placement.rects["l:" + role.rawValue] = CGRect(x: x, y: 0, width: laneWidth, height: laneHeight)
                let stack = CGFloat(list.count) * m.nodeHeight + CGFloat(list.count - 1) * gap
                // Each lane sits lower than the one before it, so the work reads from the top left to the bottom right and the arrows between
                // lanes are not drawn along one another (a lane's states all at the same height would put every arrow on one line).
                var y = m.laneHeader + (content - stack) * (roles.count > 1 ? CGFloat(laneNumber) / CGFloat(roles.count - 1) : 0.5)
                for status in list {
                    let frame = CGRect(x: x + leftPadding(role), y: y, width: nodeWidth, height: m.nodeHeight)
                    placement.rects["n:" + status.id] = frame
                    placement.nodes.append(Node(id: status.id, title: status.title, role: role, frame: frame))
                    y += m.nodeHeight + gap
                }
                x += laneWidth + gutter
            }
            placement.size = CGSize(width: x - gutter + rightMargin, height: laneHeight + 2)
            return placement
        }

        // MARK: 3. Arrows

        private func point(_ end: End, in placement: Placement) -> CGPoint {
            let rect = placement.rects[end.key] ?? .zero
            let n = max(1, counts[Slot(key: end.key, side: end.side)] ?? 1)
            let step = min(m.slot, max(2 * m.zoom, (rect.height - 6 * m.zoom) / CGFloat(n)))
            return CGPoint(x: end.side == .left ? rect.minX : rect.maxX,
                           y: rect.midY + (CGFloat(end.slot) - CGFloat(n - 1) / 2) * step)
        }

        private func branch(_ plan: BranchPlan, in placement: Placement, barYs: inout [LifecycleRole: [CGFloat]]) -> Branch {
            let tip = point(plan.head, in: placement)
            if plan.entry {
                let role = placement.nodes.first { "n:" + $0.id == plan.head.key }?.role ?? .notStarted
                let barX = (placement.rects["l:" + role.rawValue]?.minX ?? 0) + m.barInset
                let junction = CGPoint(x: barX, y: tip.y)
                barYs[role, default: []].append(tip.y)
                return Branch(tails: [], stub: [junction, tip], tip: tip, pointsRight: true, isEntry: true)
            }
            let right = plan.head.side == .left
            let junction = CGPoint(x: tip.x + (right ? -m.stub : m.stub), y: tip.y)
            let tails = plan.tails.map { end -> [CGPoint] in
                let start = point(end, in: placement)
                let away: CGFloat = end.side == .right ? 1 : -1
                let arrive: CGFloat = right ? 1 : -1
                let k = min(90 * m.zoom, max(24 * m.zoom, abs(junction.x - start.x) * 0.5))
                return Self.flatten(start, CGPoint(x: start.x + away * k, y: start.y), CGPoint(x: junction.x - arrive * k, y: junction.y), junction)
            }
            return Branch(tails: tails, stub: [junction, tip], tip: tip, pointsRight: right, isEntry: false)
        }

        private func lanes(in placement: Placement, barYs: [LifecycleRole: [CGFloat]]) -> [Lane] {
            roles.map { role -> Lane in
                let ys = barYs[role] ?? []
                return Lane(role: role, frame: placement.rects["l:" + role.rawValue] ?? .zero, entryRules: (entries[role] ?? []).map(\.rule),
                            bar: ys.isEmpty ? nil : ((ys.min() ?? 0) - 6 * m.zoom)...((ys.max() ?? 0) + 6 * m.zoom),
                            isClique: !ys.isEmpty && ys.count == (members[role] ?? []).count)
            }
        }

        private static func flatten(_ p0: CGPoint, _ c1: CGPoint, _ c2: CGPoint, _ p3: CGPoint, steps: Int = 18) -> [CGPoint] {
            (0...steps).map { i in
                let t = CGFloat(i) / CGFloat(steps), u = 1 - t
                let a = u * u * u, b = 3 * u * u * t, c = 3 * u * t * t, d = t * t * t
                return CGPoint(x: a * p0.x + b * c1.x + c * c2.x + d * p3.x, y: a * p0.y + b * c1.y + c * c2.y + d * p3.y)
            }
        }
    }
}
