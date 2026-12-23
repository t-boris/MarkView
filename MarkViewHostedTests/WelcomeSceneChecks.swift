// The stored backdrop choice and the generated scenes: Matrix Rain, aurora and network.
import Foundation
import XCTest

@testable import MarkView

private extension WelcomeBackdrop {
    static let matrix = WelcomeBackdrop(rawValue: "matrix")!, aurora = WelcomeBackdrop(rawValue: "aurora")!
}

/// The choice, and what a seed and a size generate.
enum WelcomeSceneChecks: WelcomeCheckGroup {
    static func choice() {
        check(WelcomeBackdrop.stored(nil) == .matrix, "no stored choice: Matrix Rain is the default")
        check(WelcomeBackdrop.stored("bogus") == .matrix, "a stored value that names nothing: the default")
        check(WelcomeBackdrop.stored("aurora") == .aurora, "a stored name is read back")
        check(WelcomeBackdrop.all.map(\.rawValue).count == Set(WelcomeBackdrop.all.map(\.rawValue)).count, "every backdrop has its own stored name")
        check(Set(WelcomeBackdrop.all.map(\.title)).count == WelcomeBackdrop.all.count, "every backdrop has its own title")
        let picked = Set((-9...30).map { WelcomeBackdrop.shuffle.scene(pick: $0) })
        check(picked == Set(WelcomeBackdrop.animated), "Shuffle reaches every animated backdrop and nothing else", "\(picked.map(\.rawValue).sorted())")
        check(WelcomeBackdrop.all.filter { $0 != .shuffle && $0 != .project }.allSatisfy { $0.scene(pick: 3) == $0 }, "a chosen backdrop is drawn as itself")
        check(!WelcomeBackdrop.animated.contains(.off) && !WelcomeBackdrop.animated.contains(.shuffle), "Off and Shuffle are not among the animated ones")
        var a = BackdropRandom(seed: 7), b = BackdropRandom(seed: 7), c = BackdropRandom(seed: 8)
        check((0..<20).map { _ in a.next() } == (0..<20).map { _ in b.next() }, "the same seed gives the same numbers")
        check((0..<20).map { _ in a.next() } != (0..<20).map { _ in c.next() }, "another seed gives other numbers")
        var r = BackdropRandom(seed: 1)
        let units = (0..<2000).map { _ in r.unit() }
        check(units.allSatisfy { $0 >= 0 && $0 < 1 }, "unit() stays in 0 ..< 1")
        check((0..<2000).allSatisfy { _ in r.int(7) < 7 }, "int(n) stays below n")
    }

    static func matrix() {
        matrixColumns()
        matrixDeterminism()
        matrixStrips()
    }

    private static func matrixColumns() {
        for size in [CGSize(width: 800, height: 600), CGSize(width: 1142, height: 1068), CGSize(width: 2600, height: 1400), CGSize(width: 300, height: 200)] { matrixColumns(at: size) }
    }

    private static func matrixColumns(at size: CGSize) {
        let cell = CGSize(width: 16, height: 19)
        let name = "\(Int(size.width))x\(Int(size.height))"
        let scene = MatrixScene.make(size: size, cell: cell, seed: 42)
        check(!scene.columns.isEmpty && scene.columns.count <= MatrixScene.maxColumns, "matrix \(name): \(scene.columns.count) columns, at most \(MatrixScene.maxColumns)")
        check(scene.columns.allSatisfy { $0.x >= 0 && $0.x + cell.width <= size.width + 0.01 }, "matrix \(name): every column lies inside the window")
        check(scene.columns.allSatisfy { $0.speed >= 70 && $0.speed <= 190 && $0.phase >= 0 && $0.phase < 1 }, "matrix \(name): speeds and phases are in range")
        matrixFalls(scene, name: name)
    }

    private static func matrixFalls(_ scene: MatrixScene, name: String) {
        check(scene.columns.allSatisfy { let s = scene.fallSeconds($0); return s.isFinite && s > 1 && s < 60 }, "matrix \(name): one fall takes between 1 and 60 seconds")
        check(scene.columns.allSatisfy {
            let y = scene.initialCenterY($0)
            return y <= scene.startCenterY($0) && y >= scene.endCenterY($0)
        }, "matrix \(name): the start position lies on the fall")
        check(scene.columns.allSatisfy { Set($0.variantOrder) == Set(0..<MatrixScene.variantsPerLength) && $0.variantSeconds > 0.3 }, "matrix \(name): every column shows every version of its symbols")
    }

    private static func matrixDeterminism() {
        let cell = CGSize(width: 16, height: 19)
        let scene = MatrixScene.make(size: CGSize(width: 800, height: 600), cell: cell, seed: 42)
        check(scene == MatrixScene.make(size: CGSize(width: 800, height: 600), cell: cell, seed: 42), "matrix: one seed, one scene")
        check(scene != MatrixScene.make(size: CGSize(width: 800, height: 600), cell: cell, seed: 43), "matrix: another seed, another scene")
        check(MatrixScene.make(size: CGSize(width: 10, height: 10), cell: cell, seed: 1).columns.isEmpty, "matrix: a window too small for a picture has no columns")
    }

    private static func matrixStrips() {
        let scene = MatrixScene.make(size: CGSize(width: 800, height: 600), cell: CGSize(width: 16, height: 19), seed: 42)
        check(scene.strips.count == MatrixScene.lengths.count && scene.strips.allSatisfy { $0.count == MatrixScene.variantsPerLength }, "matrix: every length has its versions")
        var allDiffer = true, someSame = true
        for (index, variants) in scene.strips.enumerated() {
            let length = MatrixScene.lengths[index]
            check(variants.allSatisfy { $0.count == length }, "matrix: every version of a \(length)-symbol strip has \(length) symbols")
            for pair in zip(variants, variants.dropFirst()) {
                let changed = zip(pair.0, pair.1).filter { $0 != $1 }.count
                if changed == 0 { allDiffer = false }
                if changed == length { someSame = false }
            }
        }
        check(allDiffer, "matrix: each version differs from the one before (the column flickers)")
        check(someSame, "matrix: and keeps some of its symbols (it is not rewritten)")
        check(Set(MatrixScene.alphabet).count == MatrixScene.alphabet.count, "matrix: the alphabet has no repeated symbol")
    }

    static func aurora() {
        let scene = AuroraScene.make(seed: 5)
        check(scene == AuroraScene.make(seed: 5), "aurora: one seed, one scene")
        check(scene.blobs.count >= 5 && scene.rays.count >= 20 && scene.stars.count >= 30, "aurora: bands, rays and stars", "\(scene.blobs.count)/\(scene.rays.count)/\(scene.stars.count)")
        auroraBands(scene)
        auroraRaysAndStars(scene)
    }

    private static func auroraBands(_ scene: AuroraScene) {
        check(scene.blobs.allSatisfy { $0.center.x >= 0 && $0.center.x <= 1 && $0.center.y >= 0 && $0.center.y <= 1 && $0.tint < AuroraScene.tintCount && $0.seconds > 5 },
              "aurora: bands lie in the window, use the theme's tints and drift slowly")
        check(scene.blobs.allSatisfy { $0.size.width > 0.2 && $0.size.height > 0.1 && $0.opacity > 0 && $0.opacity < 1 }, "aurora: bands have a size and are translucent")
    }

    private static func auroraRaysAndStars(_ scene: AuroraScene) {
        check(scene.rays.allSatisfy { $0.x >= 0 && $0.x <= 1 && $0.width > 0 && $0.height > 0 && $0.height < 1 && $0.seconds > 1 }, "aurora: rays are inside the window")
        check(scene.stars.allSatisfy { $0.point.x >= 0 && $0.point.x <= 1 && $0.point.y >= 0 && $0.point.y <= 1 && $0.radius > 0 }, "aurora: stars are inside the window")
    }

    static func network() {
        networkSizes()
        check(NetworkScene.make(size: CGSize(width: 800, height: 600), seed: 3) == NetworkScene.make(size: CGSize(width: 800, height: 600), seed: 3), "network: one seed, one scene")
        check(NetworkScene.make(size: CGSize(width: 10, height: 10), seed: 1).nodes.isEmpty, "network: a window too small has no nodes")
    }

    private static func networkSizes() {
        for size in [CGSize(width: 800, height: 600), CGSize(width: 1142, height: 1068), CGSize(width: 2600, height: 1400)] { network(at: size) }
    }

    private static func network(at size: CGSize) {
        let name = "\(Int(size.width))x\(Int(size.height))"
        let scene = NetworkScene.make(size: size, seed: 3)
        check(scene.nodes.count >= 8 && scene.nodes.count <= 220, "network \(name): \(scene.nodes.count) nodes")
        check(scene.nodes.allSatisfy { $0.point.x >= 0 && $0.point.x <= size.width && $0.point.y >= 0 && $0.point.y <= size.height }, "network \(name): nodes lie inside the window")
        check(scene.edges.allSatisfy { $0.a < $0.b && $0.b < scene.nodes.count }, "network \(name): every line joins two different nodes")
        check(Set(scene.edges.map { $0.a * scene.nodes.count + $0.b }).count == scene.edges.count, "network \(name): no line twice")
        var linked = Set<Int>()
        for edge in scene.edges { linked.insert(edge.a); linked.insert(edge.b) }
        check(linked.count == scene.nodes.count, "network \(name): every node is on a line")
        pulsesAndLengths(scene, size: size, name: name)
    }

    private static func pulsesAndLengths(_ scene: NetworkScene, size: CGSize, name: String) {
        check(!scene.pulses.isEmpty && scene.pulses.allSatisfy { $0.edge < scene.edges.count && $0.travel > 0 && $0.idle > 0 && $0.stillFraction > 0 && $0.stillFraction < 1 }, "network \(name): \(scene.pulses.count) pulses run on real lines")
        let longest = scene.edges.map { hypot(scene.nodes[$0.a].point.x - scene.nodes[$0.b].point.x, scene.nodes[$0.a].point.y - scene.nodes[$0.b].point.y) }.max() ?? 0
        let spacing = max(120, sqrt(size.width * size.height / 140))
        check(longest < spacing * 3.5, "network \(name): no line crosses the window", "longest \(Int(longest)) of spacing \(Int(spacing))")
    }
}
