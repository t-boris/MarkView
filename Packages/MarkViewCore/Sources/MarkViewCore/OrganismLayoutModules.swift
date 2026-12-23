import Foundation

/// Module 3D force-directed placement.
extension OrganismLayoutEngine {

    static func layoutModules(
        modules: [OrganismModule],
        vessels: [OrganismModuleVessel]
    ) -> [String: OrganismNodePlacement] {
        let count = modules.count
        guard count > 0 else { return [:] }
        if count == 1 {
            let m = modules[0]
            return [m.id: OrganismNodePlacement(position: .zero, radius: moduleRadius(loc: m.loc))]
        }

        var bodies = ModuleBodies(modules: modules)
        var indexById: [String: Int] = [:]
        for (idx, mod) in modules.enumerated() {
            indexById[mod.id] = idx
        }
        let springs = vesselSprings(vessels, indexById: indexById, radii: bodies.radii)
            + familySprings(modules, indexById: indexById, radii: bodies.radii)
        bodies.relax(springs)
        bodies.separate()

        // Recenter organism centroid at the world origin.
        let center = centroid(of: bodies.positions)
        var result: [String: OrganismNodePlacement] = [:]
        result.reserveCapacity(count)
        for i in 0..<count {
            result[modules[i].id] = OrganismNodePlacement(position: bodies.positions[i] - center, radius: bodies.radii[i])
        }
        return result
    }

    // MARK: Springs

    private struct Spring {
        let a: Int
        let b: Int
        let strength: Double
        let idealDistance: Double
    }

    /// One weighted spring for each pair of modules joined by vessels.
    private static func vesselSprings(_ vessels: [OrganismModuleVessel], indexById: [String: Int],
                                      radii: [Double]) -> [Spring] {
        var pairWeights: [String: (a: Int, b: Int, weight: Double)] = [:]
        for vessel in vessels {
            guard let i = indexById[vessel.sourceModuleId],
                  let j = indexById[vessel.targetModuleId],
                  i != j else { continue }
            let lo = min(i, j)
            let hi = max(i, j)
            let key = "\(lo):\(hi)"
            let base = (vessel.confidence == .confirmed ? 1.0 : 0.65) * (1.0 + log2(1.0 + Double(max(1, vessel.distinctLineCount))))
            if var existing = pairWeights[key] {
                existing.weight += base
                pairWeights[key] = existing
            } else {
                pairWeights[key] = (lo, hi, base)
            }
        }
        return pairWeights.sorted { $0.key < $1.key }.map { _, item in
            let ideal = radii[item.a] + radii[item.b] + moduleClearance * 1.45
            return Spring(a: item.a, b: item.b, strength: min(3.5, 0.45 * item.weight), idealDistance: ideal)
        }
    }

    /// Sibling and parent folder cohesion.
    private static func familySprings(_ modules: [OrganismModule], indexById: [String: Int], radii: [Double]) -> [Spring] {
        var springs: [Spring] = []
        for i in modules.indices {
            if let parentId = modules[i].parentId, let pIdx = indexById[parentId], pIdx != i {
                let ideal = radii[i] + radii[pIdx] + moduleClearance * 1.8
                springs.append(Spring(a: i, b: pIdx, strength: 0.28, idealDistance: ideal))
            }
            for j in (i + 1)..<modules.count {
                if let p1 = modules[i].parentId, p1 == modules[j].parentId {
                    let ideal = radii[i] + radii[j] + moduleClearance * 2.0
                    springs.append(Spring(a: i, b: j, strength: 0.16, idealDistance: ideal))
                }
            }
        }
        return springs
    }

    // MARK: Simulation

    private struct ModuleBodies {
        let radii: [Double]
        private let averageRadius: Double
        private(set) var positions: [OrganismVec3] = []

        /// Deterministic initial Fibonacci sphere positions with deterministic radial jitter.
        init(modules: [OrganismModule]) {
            let count = modules.count
            radii = modules.map { moduleRadius(loc: $0.loc) }
            averageRadius = radii.reduce(0, +) / Double(count)
            let seedRadius = max(12.0, averageRadius * pow(Double(count), 1.0 / 3.0) * 2.7)
            positions.reserveCapacity(count)
            for i in 0..<count {
                let jitter = 0.88 + 0.24 * deterministicUnitFloat(for: modules[i].id)
                positions.append(spherePoint(radius: seedRadius * jitter, index: i, count: count))
            }
        }

        /// 3D force-directed iterations with deterministic cooling.
        mutating func relax(_ springs: [Spring]) {
            let iterations = 120
            for iter in 0..<iterations {
                let cooling = 1.0 - (Double(iter) / Double(iterations)) * 0.82
                let stepLimit = (averageRadius * 1.4) * cooling
                var forces = Array(repeating: OrganismVec3.zero, count: positions.count)
                addRepulsion(to: &forces)
                addAttraction(of: springs, to: &forces)
                // Gentle spherical centering gravity.
                for i in positions.indices {
                    forces[i] = forces[i] - positions[i] * 0.045
                }
                move(by: forces, limit: stepLimit)
            }
        }

        /// Pairwise repulsion and overlap push.
        private func addRepulsion(to forces: inout [OrganismVec3]) {
            for i in positions.indices {
                for j in (i + 1)..<positions.count {
                    let delta = positions[j] - positions[i]
                    let distSq = delta.lengthSquared
                    let dist = sqrt(max(distSq, 1e-12))
                    let dir = dist > 1e-6 ? delta * (1.0 / dist) : deterministicDirection(seed: "\(i)-\(j)")
                    let minDist = radii[i] + radii[j] + moduleClearance

                    var repel = (minDist * minDist) / max(distSq, 1.0) * 0.42
                    if dist < minDist {
                        repel += (minDist - dist) * 1.85
                    }
                    let f = dir * repel
                    forces[i] = forces[i] - f
                    forces[j] = forces[j] + f
                }
            }
        }

        /// Spring attraction along vessels and folder hierarchy.
        private func addAttraction(of springs: [Spring], to forces: inout [OrganismVec3]) {
            for spring in springs {
                let delta = positions[spring.b] - positions[spring.a]
                let dist = delta.length
                guard dist > 1e-6 else { continue }
                let dir = delta * (1.0 / dist)
                let stretch = dist - spring.idealDistance
                if stretch > 0 {
                    let pull = dir * (stretch * 0.12 * spring.strength)
                    forces[spring.a] = forces[spring.a] + pull
                    forces[spring.b] = forces[spring.b] - pull
                }
            }
        }

        private mutating func move(by forces: [OrganismVec3], limit stepLimit: Double) {
            for i in positions.indices {
                let len = forces[i].length
                if len > stepLimit {
                    positions[i] = positions[i] + forces[i] * (stepLimit / len)
                } else {
                    positions[i] = positions[i] + forces[i]
                }
            }
        }

        /// Hard non-overlap guarantee pass.
        mutating func separate() {
            for _ in 0..<24 {
                if !pushOverlapsApart() { break }
            }
        }

        private mutating func pushOverlapsApart() -> Bool {
            var moved = false
            for i in positions.indices {
                for j in (i + 1)..<positions.count {
                    let delta = positions[j] - positions[i]
                    let dist = delta.length
                    let minDist = radii[i] + radii[j] + moduleClearance * 0.75
                    if dist < minDist {
                        let dir = dist > 1e-6 ? delta * (1.0 / dist) : deterministicDirection(seed: "sep-\(i)-\(j)")
                        let push = dir * ((minDist - dist) * 0.52)
                        positions[i] = positions[i] - push
                        positions[j] = positions[j] + push
                        moved = true
                    }
                }
            }
            return moved
        }
    }
}
