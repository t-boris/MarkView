import Foundation

/// Deterministic spatial primitives shared by the anatomy layout: the same input gives the same coordinates.
enum OrganismGeometry {
    static let goldenAngle = 2.39996322972865332 // 2 * pi * (1 - 1 / phi)

    /// The point of a sphere of `radius` around the origin at normalized `height` (-1...1) and `angle` around the Y axis.
    static func spherePoint(radius: Double, height: Double, angle: Double) -> OrganismVec3 {
        let ring = sqrt(max(0.0, 1.0 - height * height))
        return OrganismVec3(x: radius * ring * cos(angle), y: radius * height, z: radius * ring * sin(angle))
    }

    static func centroid(of points: [OrganismVec3]) -> OrganismVec3 {
        guard !points.isEmpty else { return .zero }
        var sum = OrganismVec3.zero
        for p in points { sum = sum + p }
        return sum * (1.0 / Double(points.count))
    }

    static func clampInsideSphere(_ vec: OrganismVec3, maxDistance: Double) -> OrganismVec3 {
        let len = vec.length
        guard len > maxDistance, len > 1e-12 else { return vec }
        return vec * (maxDistance / len)
    }

    static func deterministicUnitFloat(for key: String) -> Double {
        var hash: UInt64 = 14_695_981_039_346_656_037
        for byte in key.utf8 {
            hash ^= UInt64(byte)
            hash &*= 1_099_511_628_211
        }
        return Double(hash % 1_000_000) / 1_000_000.0
    }

    static func deterministicDirection(seed: String) -> OrganismVec3 {
        let u = deterministicUnitFloat(for: seed + ":u")
        let v = deterministicUnitFloat(for: seed + ":v")
        return spherePoint(radius: 1, height: 1.0 - 2.0 * u, angle: v * 2.0 * .pi).normalized
    }

    /// The unit direction from the first point of `delta` to the second; a seeded direction when they coincide.
    static func direction(of delta: OrganismVec3, length: Double, seed: @autoclosure () -> String) -> OrganismVec3 {
        length > 1e-6 ? delta * (1.0 / length) : deterministicDirection(seed: seed())
    }

    /// Visits every unordered pair of indices below `count`, in ascending order.
    static func forEachPair(_ count: Int, _ body: (Int, Int) -> Void) {
        for i in 0..<count {
            for j in (i + 1)..<count {
                body(i, j)
            }
        }
    }

    /// Pushes spheres apart until no two are closer than their radii plus `clearance`.
    static func separate(_ positions: inout [OrganismVec3], radii: [Double], clearance: Double, seed: String) {
        let n = positions.count
        for _ in 0..<80 {
            var moved = false
            forEachPair(n) { i, j in
                let delta = positions[j] - positions[i]
                let dist = delta.length
                let minDist = radii[i] + radii[j] + clearance
                guard dist < minDist - 1e-6 else { return }
                let dir = direction(of: delta, length: dist, seed: "\(seed)-\(i)-\(j)")
                let push = dir * ((minDist - dist) * 0.52)
                positions[i] = positions[i] - push
                positions[j] = positions[j] + push
                moved = true
            }
            if !moved { break }
        }
    }

    /// The free place closest to `anchor` for a sphere of `radius`, searched on growing shells around it.
    static func nearestFreePoint(
        to anchor: OrganismVec3,
        radius: Double,
        occupied: [OrganismNodePlacement],
        clearance: Double,
        seed: String
    ) -> OrganismVec3 {
        func isFree(_ pos: OrganismVec3) -> Bool {
            occupied.allSatisfy { pos.distance(to: $0.position) >= radius + $0.radius + clearance }
        }
        if isFree(anchor) { return anchor }
        let step = max(1.2, radius * 0.45)
        let seedPhase = deterministicUnitFloat(for: seed) * 2.0 * .pi
        var shell = step
        for _ in 0..<120 {
            if let found = firstOnShell(around: anchor, radius: shell, count: 32, phase: seedPhase, where: isFree) {
                return found
            }
            shell += step
        }
        return anchor + deterministicDirection(seed: seed) * shell
    }

    /// The first of `count` spiral points on the shell around `center` that satisfies `isFree`.
    static func firstOnShell(
        around center: OrganismVec3,
        radius: Double,
        count: Int,
        phase: Double,
        where isFree: (OrganismVec3) -> Bool
    ) -> OrganismVec3? {
        for k in 0..<count {
            let u = (Double(k) + 0.5) / Double(count)
            let candidate = center + spherePoint(radius: radius, height: 1.0 - 2.0 * u, angle: Double(k) * goldenAngle + phase)
            if isFree(candidate) { return candidate }
        }
        return nil
    }
}
