import Foundation

/// The deterministic geometry shared by the layout steps.
extension OrganismLayoutEngine {
    private static let goldenAngle = 2.39996322972865332 // 2 * pi * (1 - 1 / phi)

    /// Point `index` of `count` on a Fibonacci sphere of `radius`, turned by `phase` around the vertical axis.
    static func spherePoint(radius: Double, index: Int, count: Int, phase: Double = 0) -> OrganismVec3 {
        let u = (Double(index) + 0.5) / Double(count)
        let y = 1.0 - 2.0 * u
        let rXY = sqrt(max(0.0, 1.0 - y * y))
        let theta = Double(index) * goldenAngle + phase
        return OrganismVec3(x: radius * rXY * cos(theta), y: radius * y, z: radius * rXY * sin(theta))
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

    /// Deterministic FNV-1a 64-bit hash mapped uniformly to `[0, 1)`.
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
        let y = 1.0 - 2.0 * u
        let rXY = sqrt(max(0.0, 1.0 - y * y))
        let theta = v * 2.0 * .pi
        return OrganismVec3(x: rXY * cos(theta), y: y, z: rXY * sin(theta)).normalized
    }
}
