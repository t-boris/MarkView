import Foundation

/// Force-directed settling of spheres: overlapping ones repel, linked ones attract, and the caller adds its own pull.
struct OrganismForceRelaxation {
    /// A link between two bodies, by index.
    struct Spring {
        var a: Int
        var b: Int
        var strength: Double
    }

    struct Rules {
        /// Free space two bodies keep.
        var clearance: Double
        /// Repulsion starts at this multiple of the minimum distance.
        var reach: Double
        /// Push strength while bodies are closer than the minimum distance, and while they are only near.
        var overlapPush: Double
        var nearPush: Double
        /// A spring rests at both radii plus the clearance times this.
        var springSlack: Double
        var springPull: Double
        var iterations: Int
        /// Share of the step limit lost by the last iteration.
        var coolingDepth: Double
        /// Longest move of one body in the first iteration.
        var stepLimit: Double
        var seedPrefix: String
    }

    var names: [String]
    var radii: [Double]
    var springs: [Spring]
    var rules: Rules

    /// Relaxes `positions`, separates what still overlaps and returns them around their centroid.
    /// `settling` adds the caller's own pull on one body to the forces gathered so far.
    func settle(
        _ initial: [OrganismVec3],
        separationSeed: String,
        settling: (_ index: Int, _ force: OrganismVec3, _ position: OrganismVec3) -> OrganismVec3
    ) -> [OrganismVec3] {
        var positions = initial
        let n = positions.count
        for iter in 0..<rules.iterations {
            let cooling = 1.0 - Double(iter) / Double(rules.iterations) * rules.coolingDepth
            var forces = Array(repeating: OrganismVec3.zero, count: n)
            addRepulsion(to: &forces, at: positions)
            addSprings(to: &forces, at: positions)
            for i in 0..<n { forces[i] = settling(i, forces[i], positions[i]) }
            let stepLimit = rules.stepLimit * cooling
            for i in 0..<n {
                let len = forces[i].length
                positions[i] = positions[i] + (len > stepLimit ? forces[i] * (stepLimit / len) : forces[i])
            }
        }
        OrganismGeometry.separate(&positions, radii: radii, clearance: rules.clearance, seed: separationSeed)

        let middle = OrganismGeometry.centroid(of: positions)
        return positions.map { $0 - middle }
    }

    private func addRepulsion(to forces: inout [OrganismVec3], at positions: [OrganismVec3]) {
        OrganismGeometry.forEachPair(positions.count) { i, j in
            let delta = positions[j] - positions[i]
            let dist = delta.length
            let minDist = radii[i] + radii[j] + rules.clearance
            guard dist < minDist * rules.reach else { return }
            let dir = OrganismGeometry.direction(of: delta, length: dist, seed: "\(rules.seedPrefix)-\(names[i])-\(names[j])")
            let push = dir * ((minDist * rules.reach - dist) * (dist < minDist ? rules.overlapPush : rules.nearPush))
            forces[i] = forces[i] - push
            forces[j] = forces[j] + push
        }
    }

    private func addSprings(to forces: inout [OrganismVec3], at positions: [OrganismVec3]) {
        for spring in springs {
            let delta = positions[spring.b] - positions[spring.a]
            let dist = delta.length
            let ideal = radii[spring.a] + radii[spring.b] + rules.clearance * rules.springSlack
            guard dist > ideal, dist > 1e-6 else { continue }
            let pull = delta * (((dist - ideal) / dist) * rules.springPull * spring.strength)
            forces[spring.a] = forces[spring.a] + pull
            forces[spring.b] = forces[spring.b] - pull
        }
    }
}
