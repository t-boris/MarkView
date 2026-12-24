// The paths the ants and ladybugs walk.
import Foundation
import XCTest

@testable import MarkView

/// Colonies, their paths and the even pace along them.
enum WelcomeBugSceneChecks: WelcomeCheckGroup {
    static func run() {
        for size in [CGSize(width: 800, height: 600), CGSize(width: 1142, height: 1068), CGSize(width: 2600, height: 1400)] { generated(at: size) }
        sampling()
    }

    private static func generated(at size: CGSize) {
        let name = "\(Int(size.width))x\(Int(size.height))"
        let scene = BugScene.make(size: size, seed: 9)
        colonies(scene, name: name)
        paths(scene, size: size, name: name)
        smoothness(scene, name: name)
        crowd(scene, name: name)
    }

    private static func colonies(_ scene: BugScene, name: String) {
        check((3...9).contains(scene.colonies.count), "bugs \(name): \(scene.colonies.count) colonies")
        check(scene.colonies.allSatisfy { $0.seconds > 8 && $0.seconds < 200 && $0.phase >= 0 && $0.phase < 1 && !$0.bugs.isEmpty }, "bugs \(name): a crossing takes 8 to 200 seconds")
    }

    private static func paths(_ scene: BugScene, size: CGSize, name: String) {
        let outside: (CGPoint) -> Bool = { $0.x < 0 || $0.y < 0 || $0.x > size.width || $0.y > size.height }
        check(scene.colonies.allSatisfy { outside($0.points.first!) && outside($0.points.last!) }, "bugs \(name): every path starts and ends outside the window")
        check(scene.colonies.allSatisfy { $0.points.allSatisfy { finite($0.x) && finite($0.y) } && $0.polyline.allSatisfy { finite($0.x) && finite($0.y) } }, "bugs \(name): no path point is NaN")
        check(scene.colonies.allSatisfy { colony in
            let reach = CGRect(x: -size.width, y: -size.height, width: size.width * 3, height: size.height * 3)
            return colony.polyline.allSatisfy { reach.contains($0) }
        }, "bugs \(name): no path wanders far from the window")
        check(scene.colonies.allSatisfy { colony in
            let straight = hypot(colony.points.last!.x - colony.points.first!.x, colony.points.last!.y - colony.points.first!.y)
            return colony.pathLength >= straight - 0.5
        }, "bugs \(name): a path is never shorter than the straight line")
    }

    private static func smoothness(_ scene: BugScene, name: String) {
        check(scene.colonies.allSatisfy { isSmooth($0.polyline) }, "bugs \(name): the paths are smooth curves")
    }

    private static func isSmooth(_ polyline: [CGPoint]) -> Bool {
        // No point of the path turns back on itself: the angle between neighbouring pieces stays below a right angle.
        var last: CGFloat?
        for index in 1..<polyline.count {
            let from = polyline[index - 1], to = polyline[index]
            guard hypot(to.x - from.x, to.y - from.y) > 0.001 else { continue }
            let heading = atan2(to.y - from.y, to.x - from.x)
            if let last, turn(from: last, to: heading) > .pi / 2 { return false }
            last = heading
        }
        return true
    }

    private static func turn(from last: CGFloat, to heading: CGFloat) -> CGFloat {
        let turn = abs(heading - last)
        return turn > .pi ? 2 * .pi - turn : turn
    }

    private static func crowd(_ scene: BugScene, name: String) {
        check(scene.colonies.flatMap(\.bugs).contains { $0.kind == .ant } && scene.colonies.flatMap(\.bugs).contains { $0.kind == .ladybug }, "bugs \(name): ants and ladybugs")
        check(scene.colonies.contains { $0.bugs.count >= 3 }, "bugs \(name): the ants march in a line")
        check(scene.colonies.allSatisfy { colony in colony.bugs.allSatisfy { $0.lag >= 0 && colony.startFraction(of: $0) >= 0 && colony.startFraction(of: $0) < 1 } }, "bugs \(name): followers are behind their leader")
    }

    private static func sampling() {
        let scene = BugScene.make(size: CGSize(width: 800, height: 600), seed: 9)
        check(scene == BugScene.make(size: CGSize(width: 800, height: 600), seed: 9), "bugs: one seed, one scene")
        let colony = scene.colonies[0]
        samplingEnds(of: colony)
        wrapping(of: colony)
        evenSteps(of: colony)
        check(BugScene.make(size: CGSize(width: 10, height: 10), seed: 1).colonies.isEmpty, "bugs: a window too small has no colonies")
    }

    private static func samplingEnds(of colony: BugScene.Colony) {
        let first = colony.sample(0), end = colony.sample(0.9999), wrapped = colony.sample(1.0)
        check(hypot(first.point.x - colony.points[0].x, first.point.y - colony.points[0].y) < 0.01, "bugs: sample(0) is the start of the path")
        check(hypot(end.point.x - colony.points.last!.x, end.point.y - colony.points.last!.y) < 3, "bugs: sample(1) is the end of the path")
        check(hypot(wrapped.point.x - first.point.x, wrapped.point.y - first.point.y) < 0.01, "bugs: the path wraps around")
    }

    private static func wrapping(of colony: BugScene.Colony) {
        let beyond = colony.sample(2.25), before = colony.sample(-0.75)
        let quarter = colony.sample(0.25), viaTwo = colony.sample(2.25), viaMinus = colony.sample(-0.75)
        check(hypot(beyond.point.x - quarter.point.x, beyond.point.y - quarter.point.y) < 0.01 && hypot(before.point.x - quarter.point.x, before.point.y - quarter.point.y) < 0.01
                && viaTwo.heading == beyond.heading && viaMinus.heading == before.heading, "bugs: fractions outside 0 ..< 1 wrap")
    }

    private static func evenSteps(of colony: BugScene.Colony) {
        var step = 0.0, maxJump: CGFloat = 0
        var previous = colony.sample(0).point
        while step + 0.002 < 1 {
            step += 0.002
            let point = colony.sample(step).point
            maxJump = max(maxJump, hypot(point.x - previous.x, point.y - previous.y))
            previous = point
        }
        check(maxJump < colony.pathLength * 0.004, "bugs: equal steps along the path move equal distances", "largest \(maxJump) of path \(colony.pathLength)")
    }
}
