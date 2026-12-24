import Foundation

/// Packs file cells inside module organs and function organelles inside file cells.
enum OrganismCellPacking {
    /// Cells are packed with this much room around them (1 = touching).
    private static let cellGap = 1.45

    /// Cells being relaxed inside one spherical container, in coordinates local to its center.
    private struct Cells {
        var radii: [Double]
        var containerRadius: Double
        /// Where each cell is drawn back to; absent when cells have no home.
        var anchors: [OrganismVec3]?
    }

    /// The sizes a single new cell may take, and the key that makes its place deterministic.
    struct SlotRequest {
        var preferredRadius: Double
        var minRadius: Double
        var seed: String
    }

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
        // Cells fill a small part of the organ, so there is room to see between them.
        let scale = pow((0.13 * pow(innerRadius, 3)) / max(cubeSum, 1e-6), 1.0 / 3.0)
        let radii = weights.map { min(innerRadius * 0.40, max(0.18, $0 * scale)) }

        var locals: [OrganismVec3] = []
        locals.reserveCapacity(count)
        for i in 0..<count {
            let u = (Double(i) + 0.5) / Double(count)
            let maxOffset = max(0.0, innerRadius - radii[i])
            let radial = maxOffset * pow(u, 1.0 / 3.0) * 0.90
            let angle = Double(i) * OrganismGeometry.goldenAngle
            locals.append(OrganismGeometry.spherePoint(radius: radial, height: 1.0 - 2.0 * u, angle: angle))
        }

        relax(&locals, cells: Cells(radii: radii, containerRadius: innerRadius, anchors: nil), iterations: 30)

        return placements(ids: files.map(\.id), locals: locals, radii: radii, around: modulePlacement.position)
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

        // Group functions by enclosingType so methods of the same type cluster together.
        let groups = Dictionary(grouping: functions, by: { $0.enclosingType ?? "" })
        let sortedGroupKeys = groups.keys.sorted()

        var ordered: [OrganismFunction] = []
        var groupIndexForFn: [Int] = []
        for (gIdx, key) in sortedGroupKeys.enumerated() {
            for fn in (groups[key] ?? []).sorted(by: { $0.id < $1.id }) {
                ordered.append(fn)
                groupIndexForFn.append(gIdx)
            }
        }

        let weights = ordered.map { 0.60 + 0.40 * log2(1.0 + Double(max($0.loc, 1)) / 10.0) }
        let cubeSum = weights.reduce(0.0) { $0 + $1 * $1 * $1 }
        let scale = pow((0.14 * pow(innerRadius, 3)) / max(cubeSum, 1e-6), 1.0 / 3.0)
        let radii = weights.map { min(innerRadius * 0.42, max(0.04, $0 * scale)) }

        let groupAnchors = typeAnchors(count: sortedGroupKeys.count, innerRadius: innerRadius)
        let anchors = groupIndexForFn.map { groupAnchors[$0] }
        var locals = startingLocals(groupIndices: groupIndexForFn, anchors: groupAnchors, radii: radii, innerRadius: innerRadius)

        relax(&locals, cells: Cells(radii: radii, containerRadius: innerRadius, anchors: anchors), iterations: 26)

        return placements(ids: ordered.map(\.id), locals: locals, radii: radii, around: filePlacement.position)
    }

    /// The home of each type's methods: the middle for one type, spread around it for several.
    private static func typeAnchors(count: Int, innerRadius: Double) -> [OrganismVec3] {
        guard count != 1 else { return [.zero] }
        let dist = innerRadius * 0.46
        return (0..<count).map { g in
            let u = (Double(g) + 0.5) / Double(count)
            let angle = Double(g) * OrganismGeometry.goldenAngle
            return OrganismGeometry.spherePoint(radius: dist, height: 1.0 - 2.0 * u, angle: angle)
        }
    }

    /// The first places of the functions: a spiral around the anchor of each function's type.
    private static func startingLocals(
        groupIndices: [Int],
        anchors: [OrganismVec3],
        radii: [Double],
        innerRadius: Double
    ) -> [OrganismVec3] {
        var seenInGroup = Array(repeating: 0, count: anchors.count)
        var sizeOfGroup = Array(repeating: 0, count: anchors.count)
        for gIdx in groupIndices { sizeOfGroup[gIdx] += 1 }

        return groupIndices.enumerated().map { i, gIdx in
            let mIdx = seenInGroup[gIdx]
            seenInGroup[gIdx] += 1
            let u = (Double(mIdx) + 0.5) / Double(max(1, sizeOfGroup[gIdx]))
            let spread = innerRadius * 0.28 * pow(u, 1.0 / 3.0)
            let angle = Double(mIdx) * OrganismGeometry.goldenAngle
            let raw = anchors[gIdx] + OrganismGeometry.spherePoint(radius: spread, height: 1.0 - 2.0 * u, angle: angle)
            return OrganismGeometry.clampInsideSphere(raw, maxDistance: max(0.0, innerRadius - radii[i]))
        }
    }

    private static func placements(
        ids: [String],
        locals: [OrganismVec3],
        radii: [Double],
        around center: OrganismVec3
    ) -> [String: OrganismNodePlacement] {
        var result: [String: OrganismNodePlacement] = [:]
        result.reserveCapacity(ids.count)
        for i in 0..<ids.count {
            result[ids[i]] = OrganismNodePlacement(position: center + locals[i], radius: radii[i])
        }
        return result
    }

    private static func relax(_ locals: inout [OrganismVec3], cells: Cells, iterations: Int) {
        let n = locals.count
        guard n > 1 else { return }
        for _ in 0..<iterations {
            pushApart(&locals, radii: cells.radii)
            for i in 0..<n {
                if let anchors = cells.anchors {
                    locals[i] = locals[i] + (anchors[i] - locals[i]) * 0.08
                }
                let maxOff = max(0.0, cells.containerRadius - cells.radii[i])
                locals[i] = OrganismGeometry.clampInsideSphere(locals[i], maxDistance: maxOff)
            }
        }
    }

    private static func pushApart(_ locals: inout [OrganismVec3], radii: [Double]) {
        OrganismGeometry.forEachPair(locals.count) { i, j in
            let delta = locals[j] - locals[i]
            let dist = delta.length
            let minDist = (radii[i] + radii[j]) * cellGap
            guard dist < minDist else { return }
            let dir = OrganismGeometry.direction(of: delta, length: dist, seed: "pack-\(i)-\(j)")
            let push = dir * ((minDist - dist) * 0.50)
            locals[i] = locals[i] - push
            locals[j] = locals[j] + push
        }
    }

    /// A place for one more cell inside `container` that moves none of the `occupied` ones: the preferred size
    /// first, then smaller ones, and the middle of the container when nothing is free.
    static func freeSlot(
        inside container: OrganismNodePlacement,
        request: SlotRequest,
        occupied: [OrganismNodePlacement]
    ) -> OrganismNodePlacement {
        let clampedPref = min(container.radius * 0.44, max(request.minRadius, request.preferredRadius))
        let candidates = [clampedPref, max(request.minRadius, clampedPref * 0.65), request.minRadius]
        let seedPhase = OrganismGeometry.deterministicUnitFloat(for: request.seed) * 2.0 * .pi

        for radius in candidates {
            let maxOffset = max(0.0, container.radius - radius)
            func isFree(_ pos: OrganismVec3) -> Bool {
                guard pos.distance(to: container.position) <= maxOffset + 1e-9 else { return false }
                return occupied.allSatisfy { pos.distance(to: $0.position) >= radius + $0.radius }
            }
            let found = isFree(container.position)
                ? container.position
                : firstFree(inside: container, step: max(radius * 0.5, container.radius * 0.10), phase: seedPhase, where: isFree)
            if let found { return OrganismNodePlacement(position: found, radius: radius) }
        }
        return OrganismNodePlacement(position: container.position, radius: request.minRadius)
    }

    /// The first free point on shells growing from the middle of `container`.
    private static func firstFree(
        inside container: OrganismNodePlacement,
        step: Double,
        phase: Double,
        where isFree: (OrganismVec3) -> Bool
    ) -> OrganismVec3? {
        var shell = step
        while shell <= container.radius * 2.0 {
            if let found = OrganismGeometry.firstOnShell(around: container.position, radius: shell, count: 24, phase: phase, where: isFree) {
                return found
            }
            shell += step
        }
        return nil
    }
}
