import Foundation

/// File and function spherical packing.
extension OrganismLayoutEngine {

    static func packFiles(
        _ files: [OrganismFile],
        inside modulePlacement: OrganismNodePlacement
    ) -> [String: OrganismNodePlacement] {
        let count = files.count
        guard count > 0 else { return [:] }
        let innerRadius = modulePlacement.radius * 0.82
        if count == 1 {
            let r = min(innerRadius * 0.65, max(0.35, modulePlacement.radius * 0.45))
            return [files[0].id: OrganismNodePlacement(position: modulePlacement.position, radius: r)]
        }

        let weights = files.map { 0.55 + 0.45 * log2(1.0 + Double(max($0.loc, 1)) / 20.0) }
        let cubeSum = weights.reduce(0.0) { $0 + $1 * $1 * $1 }
        let scale = pow((0.30 * pow(innerRadius, 3)) / max(cubeSum, 1e-6), 1.0 / 3.0)
        let radii = weights.map { min(innerRadius * 0.46, max(0.18, $0 * scale)) }

        var locals: [OrganismVec3] = []
        locals.reserveCapacity(count)
        for i in 0..<count {
            let u = (Double(i) + 0.5) / Double(count)
            let maxOffset = max(0.0, innerRadius - radii[i])
            let radial = maxOffset * pow(u, 1.0 / 3.0) * 0.90
            locals.append(spherePoint(radius: radial, index: i, count: count))
        }

        relaxInsideSphere(locals: &locals, radii: radii, containerRadius: innerRadius, iterations: 28, anchors: nil)

        var result: [String: OrganismNodePlacement] = [:]
        result.reserveCapacity(count)
        for i in 0..<count {
            result[files[i].id] = OrganismNodePlacement(
                position: modulePlacement.position + locals[i],
                radius: radii[i]
            )
        }
        return result
    }

    static func packFunctions(
        _ functions: [OrganismFunction],
        inside filePlacement: OrganismNodePlacement
    ) -> [String: OrganismNodePlacement] {
        let count = functions.count
        guard count > 0 else { return [:] }
        let innerRadius = filePlacement.radius * 0.80
        if count == 1 {
            let r = max(0.04, innerRadius * 0.50)
            return [functions[0].id: OrganismNodePlacement(position: filePlacement.position, radius: r)]
        }

        let clusters = TypeClusters(functions)
        let weights = clusters.functions.map { 0.60 + 0.40 * log2(1.0 + Double(max($0.loc, 1)) / 10.0) }
        let cubeSum = weights.reduce(0.0) { $0 + $1 * $1 * $1 }
        let scale = pow((0.28 * pow(innerRadius, 3)) / max(cubeSum, 1e-6), 1.0 / 3.0)
        let radii = weights.map { min(innerRadius * 0.42, max(0.04, $0 * scale)) }

        let seeds = clusters.seedPositions(radii: radii, innerRadius: innerRadius)
        var locals = seeds.locals
        relaxInsideSphere(
            locals: &locals,
            radii: radii,
            containerRadius: innerRadius,
            iterations: 26,
            anchors: clusters.count > 1 ? seeds.anchors : nil
        )

        var result: [String: OrganismNodePlacement] = [:]
        result.reserveCapacity(count)
        for i in 0..<count {
            result[clusters.functions[i].id] = OrganismNodePlacement(
                position: filePlacement.position + locals[i],
                radius: radii[i]
            )
        }
        return result
    }

    /// Functions grouped by enclosing type, so methods of the same type cluster together.
    private struct TypeClusters {
        /// All functions, cluster by cluster.
        private(set) var functions: [OrganismFunction] = []
        private var clusterOfFunction: [Int] = []
        private var sizes: [Int] = []

        var count: Int { sizes.count }

        init(_ unordered: [OrganismFunction]) {
            var groups: [String: [OrganismFunction]] = [:]
            for fn in unordered {
                groups[fn.enclosingType ?? "", default: []].append(fn)
            }
            for (index, group) in groups.sorted(by: { $0.key < $1.key }).enumerated() {
                let members = group.value.sorted { $0.id < $1.id }
                functions += members
                clusterOfFunction += Array(repeating: index, count: members.count)
                sizes.append(members.count)
            }
        }

        /// A deterministic anchor for each cluster.
        private func anchors(innerRadius: Double) -> [OrganismVec3] {
            if count == 1 { return [.zero] }
            let anchorDist = innerRadius * 0.48
            return (0..<count).map { spherePoint(radius: anchorDist, index: $0, count: count) }
        }

        /// Where each function starts and the anchor it is pulled to.
        func seedPositions(radii: [Double], innerRadius: Double) -> (locals: [OrganismVec3], anchors: [OrganismVec3]) {
            let clusterAnchors = anchors(innerRadius: innerRadius)
            var locals: [OrganismVec3] = []
            var functionAnchors: [OrganismVec3] = []
            locals.reserveCapacity(functions.count)
            functionAnchors.reserveCapacity(functions.count)
            var seen = Array(repeating: 0, count: count)

            for i in functions.indices {
                let cluster = clusterOfFunction[i]
                let memberIdx = seen[cluster]
                seen[cluster] += 1
                let size = max(1, sizes[cluster])
                let anchor = clusterAnchors[cluster]
                functionAnchors.append(anchor)

                let spread = count == 1 ? max(0.0, innerRadius - radii[i]) * 0.85 : innerRadius * 0.28
                let u = (Double(memberIdx) + 0.5) / Double(size)
                let radial = size == 1 ? 0.0 : spread * pow(u, 1.0 / 3.0)
                let offset = spherePoint(radius: radial, index: memberIdx, count: size, phase: Double(cluster) * 0.7)
                locals.append(clampInsideSphere(anchor + offset, maxDistance: max(0.0, innerRadius - radii[i])))
            }
            return (locals, functionAnchors)
        }
    }

    private static func relaxInsideSphere(
        locals: inout [OrganismVec3],
        radii: [Double],
        containerRadius: Double,
        iterations: Int,
        anchors: [OrganismVec3]?
    ) {
        let n = locals.count
        guard n > 1 else { return }
        for _ in 0..<iterations {
            pushApart(&locals, radii: radii)
            if let anchors {
                for i in 0..<n {
                    let toAnchor = anchors[i] - locals[i]
                    locals[i] = locals[i] + toAnchor * 0.14
                }
            }
            for i in 0..<n {
                let maxDist = max(0.0, containerRadius - radii[i])
                locals[i] = clampInsideSphere(locals[i], maxDistance: maxDist)
            }
        }
    }

    private static func pushApart(_ locals: inout [OrganismVec3], radii: [Double]) {
        for i in locals.indices {
            for j in (i + 1)..<locals.count {
                let delta = locals[j] - locals[i]
                let dist = delta.length
                let minDist = radii[i] + radii[j] + min(radii[i], radii[j]) * 0.12
                if dist < minDist {
                    let dir = dist > 1e-6 ? delta * (1.0 / dist) : deterministicDirection(seed: "pack-\(i)-\(j)")
                    let push = dir * ((minDist - dist) * 0.50)
                    locals[i] = locals[i] - push
                    locals[j] = locals[j] + push
                }
            }
        }
    }
}
