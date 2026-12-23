import Foundation
import CoreGraphics

/// Ants and ladybugs that crawl along curved paths across the window, facing the way they go; the ants march in lines.
struct BugScene: Equatable {
    enum Kind: Equatable { case ant, ladybug }

    struct Bug: Equatable {
        var kind: Kind
        /// Seconds behind the leader of its colony.
        var lag: Double
        /// Points.
        var length: CGFloat
    }

    struct Segment: Equatable {
        var control1: CGPoint
        var control2: CGPoint
        var end: CGPoint
    }

    struct Colony: Equatable {
        /// The points the path goes through, from outside one edge to outside another.
        var points: [CGPoint]
        var curve: [Segment]
        /// The curve cut into short straight pieces, with the length along it of each point.
        var polyline: [CGPoint]
        var distances: [CGFloat]
        /// Seconds for one crossing.
        var seconds: Double
        /// 0 ..< 1: how far along its path the leader is when the screen appears.
        var phase: Double
        var tint: Int
        var bugs: [Bug]

        var pathLength: CGFloat { distances.last ?? 0 }

        /// Where the path is at `fraction` of its length (wraps around), and which way it points, in radians.
        func sample(_ fraction: Double) -> (point: CGPoint, heading: CGFloat) {
            guard polyline.count >= 2, pathLength > 0 else { return (polyline.first ?? .zero, 0) }
            var wrapped = fraction.truncatingRemainder(dividingBy: 1)
            if wrapped < 0 { wrapped += 1 }
            let target = CGFloat(wrapped) * pathLength
            var index = 1
            while index < distances.count - 1, distances[index] < target { index += 1 }
            let from = polyline[index - 1], to = polyline[index]
            let span = max(distances[index] - distances[index - 1], 0.0001)
            let t = min(1, max(0, (target - distances[index - 1]) / span))
            return (CGPoint(x: from.x + (to.x - from.x) * t, y: from.y + (to.y - from.y) * t),
                    atan2(to.y - from.y, to.x - from.x))
        }

        /// Fraction of the path a bug is at when the screen appears.
        func startFraction(of bug: Bug) -> Double {
            var fraction = (phase - bug.lag / seconds).truncatingRemainder(dividingBy: 1)
            if fraction < 0 { fraction += 1 }
            return fraction
        }
    }

    let size: CGSize
    let colonies: [Colony]

    static let tintCount = 3

    /// Catmull-Rom through the points, as cubic Bézier pieces.
    static func smooth(_ points: [CGPoint]) -> [Segment] {
        guard points.count >= 2 else { return [] }
        func point(_ index: Int) -> CGPoint { points[min(max(index, 0), points.count - 1)] }
        return (0..<(points.count - 1)).map { i in
            let p0 = point(i - 1), p1 = point(i), p2 = point(i + 1), p3 = point(i + 2)
            return Segment(control1: CGPoint(x: p1.x + (p2.x - p0.x) / 6, y: p1.y + (p2.y - p0.y) / 6),
                           control2: CGPoint(x: p2.x - (p3.x - p1.x) / 6, y: p2.y - (p3.y - p1.y) / 6),
                           end: p2)
        }
    }

    static func flatten(start: CGPoint, curve: [Segment], steps: Int = 18) -> (points: [CGPoint], distances: [CGFloat]) {
        var points = [start]
        var current = start
        for segment in curve {
            for step in 1...steps {
                let t = CGFloat(step) / CGFloat(steps), u = 1 - t
                let x = u * u * u * current.x + 3 * u * u * t * segment.control1.x + 3 * u * t * t * segment.control2.x + t * t * t * segment.end.x
                let y = u * u * u * current.y + 3 * u * u * t * segment.control1.y + 3 * u * t * t * segment.control2.y + t * t * t * segment.end.y
                points.append(CGPoint(x: x, y: y))
            }
            current = segment.end
        }
        var distances: [CGFloat] = [0]
        for index in 1..<points.count {
            distances.append(distances[index - 1] + hypot(points[index].x - points[index - 1].x, points[index].y - points[index - 1].y))
        }
        return (points, distances)
    }

    private static let margin: CGFloat = 36

    static func make(size: CGSize, seed: UInt64, intensity: Int = 1) -> BugScene {
        guard size.width >= 40, size.height >= 40 else { return BugScene(size: size, colonies: []) }
        var random = BackdropRandom(seed: seed)
        let count = min(9, max(3, Int(size.width * size.height / 140_000))) + min(3, max(0, intensity - 1))
        // Every third colony is ladybugs.
        let colonies = (0..<count).map { colony(ladybugs: $0 % 3 == 2, in: size, random: &random) }
        return BugScene(size: size, colonies: colonies)
    }

    private static func colony(ladybugs: Bool, in size: CGSize, random: inout BackdropRandom) -> Colony {
        let points = crossing(size, random: &random)
        let curve = smooth(points)
        let flat = flatten(start: points[0], curve: curve)
        let speed = random.range(ladybugs ? 26 : 38, ladybugs ? 46 : 72)
        let seconds = Double((flat.distances.last ?? 1) / speed)
        let bugs = ladybugs ? ladybugPair(random: &random) : antLine(speed: speed, random: &random)
        return Colony(points: points, curve: curve, polyline: flat.points, distances: flat.distances,
                      seconds: seconds, phase: Double(random.unit()),
                      tint: ladybugs ? 2 : random.int(2), bugs: bugs)
    }

    /// A point just outside `side` of the window: 0 top, 1 right, 2 bottom, 3 left.
    private static func edgePoint(_ size: CGSize, side: Int, along: CGFloat) -> CGPoint {
        switch side {
        case 0: return CGPoint(x: along * size.width, y: size.height + margin)
        case 1: return CGPoint(x: size.width + margin, y: along * size.height)
        case 2: return CGPoint(x: along * size.width, y: -margin)
        default: return CGPoint(x: -margin, y: along * size.height)
        }
    }

    /// The points of one crossing: from one edge to another (mostly the opposite one), swaying on the way.
    private static func crossing(_ size: CGSize, random: inout BackdropRandom) -> [CGPoint] {
        let startSide = random.int(4)
        let endSide = random.chance(0.7) ? (startSide + 2) % 4 : (startSide + (random.chance(0.5) ? 1 : 3)) % 4
        let start = edgePoint(size, side: startSide, along: random.range(0.1, 0.9))
        let end = edgePoint(size, side: endSide, along: random.range(0.1, 0.9))
        let direction = CGPoint(x: end.x - start.x, y: end.y - start.y)
        let length = max(hypot(direction.x, direction.y), 1)
        let normal = CGPoint(x: -direction.y / length, y: direction.x / length)
        let inner = 4 + random.int(3)
        var points = [start]
        for step in 1...inner {
            let t = CGFloat(step) / CGFloat(inner + 1)
            let sway = random.range(-0.22, 0.22) * min(size.width, size.height)
            points.append(CGPoint(x: start.x + direction.x * t + normal.x * sway, y: start.y + direction.y * t + normal.y * sway))
        }
        points.append(end)
        return points
    }

    /// One ladybug, sometimes followed by a second.
    private static func ladybugPair(random: inout BackdropRandom) -> [Bug] {
        var bugs = [Bug(kind: .ladybug, lag: 0, length: 28)]
        if random.chance(0.4) { bugs.append(Bug(kind: .ladybug, lag: Double(random.range(1.5, 3)), length: 24)) }
        return bugs
    }

    /// Ants in a line, the same gap between them.
    private static func antLine(speed: CGFloat, random: inout BackdropRandom) -> [Bug] {
        let gap = random.range(30, 40)
        let followers = 2 + random.int(4)
        return (0...followers).map { Bug(kind: .ant, lag: Double(CGFloat($0) * gap / speed), length: 22) }
    }
}
