import Foundation

/// The shape of the whole body that follows from module positions: spine, envelope and the camera that frames it.
enum OrganismBodyShape {
    static func spineAxis(
        modulePositions: [String: OrganismNodePlacement],
        organs: [String: OrganismOrganAnatomy]
    ) -> [OrganismVec3] {
        guard !modulePositions.isEmpty else {
            return [
                OrganismVec3(x: 0, y: 10, z: -5),
                OrganismVec3(x: 0, y: 0, z: -6),
                OrganismVec3(x: 0, y: -10, z: -5),
            ]
        }

        let placements = modulePositions.keys.sorted().compactMap { modulePositions[$0] }
        let minY = placements.map { $0.position.y - $0.radius * 0.5 }.min() ?? -10.0
        let maxY = placements.map { $0.position.y + $0.radius * 0.5 }.max() ?? 10.0
        let back = spineBack(modulePositions: modulePositions, organs: organs, placements: placements)

        let topY = maxY * 0.86
        let botY = minY * 0.90
        let pointCount = 9
        var axis: [OrganismVec3] = []
        axis.reserveCapacity(pointCount)
        for i in 0..<pointCount {
            let t = Double(i) / Double(pointCount - 1)
            let y = topY + (botY - topY) * t
            // Gentle anatomical thoracic-lumbar S-curve along Z.
            let curve = sin(t * 2.0 * .pi) * 0.85
            axis.append(OrganismVec3(x: back.x, y: y, z: back.z - abs(sin(t * .pi)) * 1.1 + curve * 0.35))
        }
        return axis
    }

    /// Where the spine stands: through the skeletal organs, or behind the whole body when there are none.
    private static func spineBack(
        modulePositions: [String: OrganismNodePlacement],
        organs: [String: OrganismOrganAnatomy],
        placements: [OrganismNodePlacement]
    ) -> (x: Double, z: Double) {
        let skeletal = modulePositions.keys.sorted().compactMap { id -> OrganismNodePlacement? in
            guard organs[id]?.system == .skeletal else { return nil }
            return modulePositions[id]
        }
        guard !skeletal.isEmpty else {
            let minZ = placements.map { $0.position.z }.min() ?? -4.0
            return (x: OrganismGeometry.centroid(of: placements.map(\.position)).x, z: min(-3.5, minZ - 3.0))
        }
        let avgZ = skeletal.map(\.position.z).reduce(0.0, +) / Double(skeletal.count)
        let avgX = skeletal.map(\.position.x).reduce(0.0, +) / Double(skeletal.count)
        return (x: avgX, z: min(-2.5, avgZ))
    }

    static func bounds(
        modulePositions: [String: OrganismNodePlacement],
        spineAxis: [OrganismVec3],
        extraPlacements: [OrganismNodePlacement] = []
    ) -> OrganismBodyEnvelope {
        guard !modulePositions.isEmpty || !extraPlacements.isEmpty else {
            return OrganismBodyEnvelope(center: .zero, radii: OrganismVec3(x: 8, y: 12, z: 6))
        }

        var minX = Double.infinity
        var maxX = -Double.infinity
        var minY = Double.infinity
        var maxY = -Double.infinity
        var minZ = Double.infinity
        var maxZ = -Double.infinity
        func include(_ p: OrganismVec3, reach r: Double) {
            minX = min(minX, p.x - r)
            maxX = max(maxX, p.x + r)
            minY = min(minY, p.y - r)
            maxY = max(maxY, p.y + r)
            minZ = min(minZ, p.z - r)
            maxZ = max(maxZ, p.z + r)
        }

        var radiusSum = 0.0
        for placement in modulePositions.values {
            radiusSum += placement.radius
            include(placement.position, reach: placement.radius)
        }
        for placement in extraPlacements {
            include(placement.position, reach: placement.radius)
        }
        for point in spineAxis { include(point, reach: 1.2) }

        let avgR = radiusSum / Double(max(1, modulePositions.count))
        let pad = max(2.2, avgR * 0.48)
        let center = OrganismVec3(
            x: (minX + maxX) * 0.5,
            y: (minY + maxY) * 0.5,
            z: (minZ + maxZ) * 0.5
        )
        let radii = OrganismVec3(
            x: max(5.0, (maxX - minX) * 0.5 + pad),
            y: max(6.5, (maxY - minY) * 0.5 + pad),
            z: max(4.5, (maxZ - minZ) * 0.5 + pad)
        )
        return OrganismBodyEnvelope(center: center, radii: radii)
    }

    static func camera(framing bodyBounds: OrganismBodyEnvelope) -> OrganismCameraState {
        let extent = max(bodyBounds.radii.x, max(bodyBounds.radii.y, bodyBounds.radii.z)) * 1.28
        let fov = 45.0
        let halfFovRad = (fov * 0.5) * .pi / 180.0
        let distance = max(24.0, (extent / sin(halfFovRad)) * 1.15)
        let viewDir = OrganismVec3(x: 0.28, y: 0.22, z: 0.93).normalized
        return OrganismCameraState(
            position: bodyBounds.center + viewDir * distance,
            target: bodyBounds.center,
            fov: fov
        )
    }
}
