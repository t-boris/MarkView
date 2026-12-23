import AppKit
import QuartzCore

/// The lanes of the commit graph: how many there are, which is the main one and where each lies in a tile of `period` points.
private struct GitLanes {
    /// The margin at both ends of a tile.
    static let edge: CGFloat = 46
    var period, height: CGFloat
    var count, main: Int
    var spacing: CGFloat

    var mainY: CGFloat { y(main) }
    func y(_ lane: Int) -> CGFloat { height / 2 + (CGFloat(count - 1) / 2 - CGFloat(lane)) * spacing }
}

private struct GitBranch { var lane: Int; var a, b, r: CGFloat }
private struct GitDot { var x: CGFloat; var lane: Int }
private struct GitPing { var x: CGFloat; var lane: Int; var seconds: Double; var offset: Double }
private struct GitFlash { var branch: GitBranch; var seconds: Double; var offset: Double }

private struct GitGraph {
    var lanes: GitLanes
    var branches: [GitBranch]
    var dots: [GitDot]
    var pings: [GitPing]
    var flashes: [GitFlash]
}

/// Git Flow: a scene about versioning work (its companion about writing is Typewriter). Motion stays in the render server (Core
/// Animation); there is no display link and no SwiftUI frame timer.
extension BackdropBuilder {
    // MARK: - Git Flow

    /// A commit graph that drifts left. One tile as wide as the window is laid out twice side by side; the pair slides by exactly one
    /// tile and starts again, and because every lane and every animation of the second tile equals the first, the restart is invisible.
    func gitFlow() -> [CALayer] {
        let graph = gitGraph()
        let period = graph.lanes.period
        let container = CALayer()
        for copy in 0..<2 { for layer in gitTile(graph, offset: CGFloat(copy) * period) { container.addSublayer(layer) } }
        if animated {
            container.add(basic("position.x", from: 0, to: -Double(period), seconds: Double(period) / 26), forKey: "drift")
        }
        return [container]
    }

    /// Everything that is drawn from the generator for one tile: both copies of the tile show the same graph.
    private func gitGraph() -> GitGraph {
        var random = BackdropRandom(seed: seed)
        let lanes = gitLanes()
        let branches = gitBranches(lanes, random: &random)
        let dots = gitCommits(lanes, branches: branches, random: &random)
        // Commits that send out a ring now and then, and the glow where a branch joins the main lane.
        let pings: [GitPing] = (0..<(4 + detail * 2)).compactMap { _ in
            guard !dots.isEmpty else { return nil }
            let dot = dots[random.int(dots.count)]
            return GitPing(x: dot.x, lane: dot.lane, seconds: Double(random.range(3.2, 5.2)), offset: Double(random.range(0, 5)))
        }
        let flashes = branches.map { GitFlash(branch: $0, seconds: Double(random.range(5, 9)), offset: Double(random.range(0, 9))) }
        return GitGraph(lanes: lanes, branches: branches, dots: dots, pings: pings, flashes: flashes)
    }

    private func gitLanes() -> GitLanes {
        let count = min(5, max(3, Int(size.height / 150)))
        // Lanes sit close together around the middle of the window (at most 105 points apart), so the curves between them are short.
        let spacing = min(105, size.height * 0.7 / CGFloat(count - 1))
        return GitLanes(period: size.width, height: size.height, count: count, main: (count - 1) / 2, spacing: spacing)
    }

    private func gitTint(_ lane: Int, _ lanes: GitLanes) -> NSColor {
        let branchTints = [colors.green, colors.purple, colors.orange, colors.cyan, colors.yellow]
        return lane == lanes.main ? colors.blue : branchTints[lane % branchTints.count]
    }

    /// Branches leave the main lane, run along their own lane and come back (merge). Each one stays inside the tile.
    private func gitBranches(_ lanes: GitLanes, random: inout BackdropRandom) -> [GitBranch] {
        var branches: [GitBranch] = []
        for lane in 0..<lanes.count where lane != lanes.main {
            let slots = detail >= 3 && lanes.period > 900 ? 2 : 1
            let slotWidth = (lanes.period - 2 * GitLanes.edge) / CGFloat(slots)
            for slot in 0..<slots {
                let start = GitLanes.edge + CGFloat(slot) * slotWidth
                let a = start + slotWidth * random.range(0.02, 0.22)
                let b = start + slotWidth * random.range(0.78, 0.98)
                let r = min(abs(lanes.y(lane) - lanes.mainY) * 0.8 + 30, (b - a - 70) / 2)
                if r >= 24 { branches.append(GitBranch(lane: lane, a: a, b: b, r: r)) }
            }
        }
        return branches
    }

    private func gitCommits(_ lanes: GitLanes, branches: [GitBranch], random: inout BackdropRandom) -> [GitDot] {
        let main = lanes.main
        var dots: [GitDot] = []
        var x = GitLanes.edge + random.range(0, 24)
        while x <= lanes.period - GitLanes.edge {
            if !branches.contains(where: { abs($0.a - x) < 30 || abs($0.b - x) < 30 }) { dots.append(GitDot(x: x, lane: main)) }
            x += detail >= 3 ? random.range(44, 74) : random.range(58, 96)
        }
        for branch in branches {
            dots += [GitDot(x: branch.a, lane: main), GitDot(x: branch.b, lane: main),
                     GitDot(x: branch.a + branch.r, lane: branch.lane), GitDot(x: branch.b - branch.r, lane: branch.lane)]
            var along = branch.a + branch.r + random.range(50, 80)
            while along < branch.b - branch.r - 40 {
                dots.append(GitDot(x: along, lane: branch.lane))
                along += random.range(56, 96)
            }
        }
        return dots
    }

    private func gitTile(_ graph: GitGraph, offset: CGFloat) -> [CALayer] {
        var layers: [CALayer] = [gitMainLine(graph.lanes, offset: offset)]
        layers += gitBranchLines(graph, offset: offset)
        layers += gitCommitDots(graph, offset: offset)
        layers += graph.flashes.map { gitMergeFlash($0, lanes: graph.lanes, offset: offset) }
        layers += graph.pings.map { gitPingRing($0, lanes: graph.lanes, offset: offset) }
        return layers
    }

    private func gitMainLine(_ lanes: GitLanes, offset: CGFloat) -> CALayer {
        let mainPath = CGMutablePath()
        mainPath.move(to: CGPoint(x: offset, y: lanes.mainY)); mainPath.addLine(to: CGPoint(x: offset + lanes.period, y: lanes.mainY))
        let mainLine = shape(mainPath, stroke: colors.blue.withAlphaComponent(0.42 * colors.strength), width: 2.2)
        mainLine.lineCap = .butt
        return mainLine
    }

    private func gitBranchLines(_ graph: GitGraph, offset: CGFloat) -> [CALayer] {
        let lanes = graph.lanes, mainY = lanes.mainY
        func point(_ x: CGFloat, _ y: CGFloat) -> CGPoint { CGPoint(x: offset + x, y: y) }
        var layers: [CALayer] = []
        for lane in 0..<lanes.count where lane != lanes.main && graph.branches.contains(where: { $0.lane == lane }) {
            let path = CGMutablePath()
            for branch in graph.branches where branch.lane == lane {
                let y = lanes.y(lane)
                path.move(to: point(branch.a, mainY))
                path.addCurve(to: point(branch.a + branch.r, y), control1: point(branch.a + branch.r * 0.6, mainY), control2: point(branch.a + branch.r * 0.4, y))
                path.addLine(to: point(branch.b - branch.r, y))
                path.addCurve(to: point(branch.b, mainY), control1: point(branch.b - branch.r * 0.4, y), control2: point(branch.b - branch.r * 0.6, mainY))
            }
            layers.append(shape(path, stroke: gitTint(lane, lanes).withAlphaComponent(0.36 * colors.strength), width: 1.7))
        }
        return layers
    }

    private func gitCommitDots(_ graph: GitGraph, offset: CGFloat) -> [CALayer] {
        var layers: [CALayer] = []
        for lane in 0..<graph.lanes.count {
            let path = CGMutablePath()
            for dot in graph.dots where dot.lane == lane {
                let c = CGPoint(x: offset + dot.x, y: graph.lanes.y(lane))
                path.addEllipse(in: CGRect(x: c.x - 4.6, y: c.y - 4.6, width: 9.2, height: 9.2))
            }
            if path.isEmpty { continue }
            layers.append(shape(path, stroke: gitTint(lane, graph.lanes).withAlphaComponent(0.9 * colors.strength),
                                fill: colors.background.withAlphaComponent(0.95), width: 1.8))
        }
        return layers
    }

    private func gitMergeFlash(_ item: GitFlash, lanes: GitLanes, offset: CGFloat) -> CALayer {
        let flash = glow(at: CGPoint(x: offset + item.branch.b, y: lanes.mainY), radius: 24, tint: gitTint(item.branch.lane, lanes))
        if animated {
            flash.opacity = 0
            let pulse = CAKeyframeAnimation(keyPath: "opacity")
            pulse.values = [0, 0.95, 0, 0]
            pulse.keyTimes = [0, 0.06, 0.28, 1]
            pulse.duration = item.seconds
            pulse.timeOffset = item.offset
            pulse.repeatCount = .infinity
            pulse.isRemovedOnCompletion = false
            flash.add(pulse, forKey: "merge")
        } else {
            flash.opacity = 0.4
        }
        return flash
    }

    private func gitPingRing(_ ping: GitPing, lanes: GitLanes, offset: CGFloat) -> CALayer {
        let ring = CAShapeLayer()
        ring.bounds = CGRect(x: 0, y: 0, width: 24, height: 24)
        ring.position = CGPoint(x: offset + ping.x, y: lanes.y(ping.lane))
        ring.path = CGPath(ellipseIn: CGRect(x: 6, y: 6, width: 12, height: 12), transform: nil)
        ring.fillColor = nil
        ring.strokeColor = gitTint(ping.lane, lanes).withAlphaComponent(0.8 * colors.strength).cgColor
        ring.lineWidth = 1.5
        ring.contentsScale = scale
        if animated {
            let grow = CABasicAnimation(keyPath: "transform.scale")
            grow.fromValue = 0.6; grow.toValue = 2.3
            let fade = CABasicAnimation(keyPath: "opacity")
            fade.fromValue = 0.9; fade.toValue = 0
            let group = CAAnimationGroup()
            group.animations = [grow, fade]
            group.duration = ping.seconds
            group.timeOffset = ping.offset
            group.repeatCount = .infinity
            group.timingFunction = CAMediaTimingFunction(name: .easeOut)
            group.isRemovedOnCompletion = false
            ring.add(group, forKey: "commit")
        } else {
            ring.opacity = 0.45
            ring.transform = CATransform3DMakeScale(1.4, 1.4, 1)
        }
        return ring
    }
}

// MARK: - Registrations (AR-34)

final class GitFlowBackdrop: BackdropDrawing {
    static let descriptor = BackdropDescriptor.scene("gitflow", title: "Git Flow", symbol: "arrow.triangle.branch", order: 100)
    static func layers(_ builder: BackdropBuilder) -> [CALayer] { builder.gitFlow() }
}
