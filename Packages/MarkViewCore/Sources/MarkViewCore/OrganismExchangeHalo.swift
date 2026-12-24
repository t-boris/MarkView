import Foundation

/// Places external boundary exchanges in the halo around the body.
extension OrganismAnatomyLayout {
    /// Side of the body an exchange is shown on.
    private enum Halo: CaseIterable {
        /// Inbound stimuli, above and slightly forward of the sensory crown.
        case cranial
        /// Outbound emissions, outside the bilateral flanks.
        case right, left
        /// Persistence, below the visceral abdomen.
        case visceral

        /// The place at `spread` (-1...1) along this halo of a body centered at `c` with radii `r`.
        func point(spread: Double, center c: OrganismVec3, radii r: OrganismVec3) -> OrganismVec3 {
            switch self {
            case .cranial:
                let archDrop = abs(spread) * r.y * 0.16
                return OrganismVec3(x: c.x + spread * r.x * 0.92, y: c.y + r.y * 1.38 - archDrop, z: c.z + r.z * 0.85)
            case .right:
                return OrganismVec3(x: c.x + r.x * 1.48 + abs(spread) * 1.4, y: c.y + spread * r.y * 0.62, z: c.z + r.z * 0.30)
            case .left:
                return OrganismVec3(x: c.x - r.x * 1.48 - abs(spread) * 1.4, y: c.y + spread * r.y * 0.62, z: c.z + r.z * 0.30)
            case .visceral:
                return OrganismVec3(x: c.x + spread * r.x * 0.82, y: c.y - r.y * 1.40 - abs(spread) * 0.6, z: c.z + r.z * 0.55)
            }
        }
    }

    /// Places each external boundary exchange strictly outside `bodyBounds` in its natural
    /// anatomical halo: inbound stimuli above/in front of the cranial sensory crown, outbound
    /// APIs/subprocesses/queues outside the bilateral muscular flanks, and databases/filesystems
    /// outside the lower visceral abdomen.
    public static func placeExternalExchanges(
        _ exchanges: [OrganismExternalExchange],
        modulePositions: [String: OrganismNodePlacement],
        bodyBounds: OrganismBodyEnvelope
    ) -> [OrganismExternalExchange] {
        guard !exchanges.isEmpty else { return [] }

        let radii = OrganismVec3(
            x: max(6.0, bodyBounds.radii.x),
            y: max(8.0, bodyBounds.radii.y),
            z: max(5.0, bodyBounds.radii.z)
        )
        let members = halos(of: exchanges, modulePositions: modulePositions)

        var positions = Array(repeating: OrganismVec3.zero, count: exchanges.count)
        for halo in Halo.allCases {
            let indices = members[halo] ?? []
            for (k, idx) in indices.enumerated() {
                let spread = indices.count == 1 ? 0.0 : (Double(k) / Double(indices.count - 1) - 0.5) * 2.0
                positions[idx] = halo.point(spread: spread, center: bodyBounds.center, radii: radii)
            }
        }

        keepClear(&positions, of: bodyBounds)

        return exchanges.enumerated().map { idx, ex in
            var copy = ex
            copy.position = positions[idx]
            return copy
        }
    }

    /// The halo an exchange belongs to by its peer and direction; absent for the ones that go to a flank.
    private static func fixedHalo(for exchange: OrganismExternalExchange) -> Halo? {
        switch exchange.peerKind {
        case .user, .networkClient, .mcp, .browser: return .cranial
        case .database, .filesystem: return .visceral
        case .externalApi, .subprocess, .queue: return exchange.direction == .inbound ? .cranial : nil
        }
    }

    /// The exchange indices of each halo; the lateral ones are split between the flanks by the side their modules are on.
    private static func halos(
        of exchanges: [OrganismExternalExchange],
        modulePositions: [String: OrganismNodePlacement]
    ) -> [Halo: [Int]] {
        var members: [Halo: [Int]] = [:]
        var lateralIndices: [Int] = []
        for (idx, ex) in exchanges.enumerated() {
            if let halo = fixedHalo(for: ex) {
                members[halo, default: []].append(idx)
            } else {
                lateralIndices.append(idx)
            }
        }

        // Split lateral exchanges across left/right flanks balanced by connected module X.
        for (order, idx) in lateralIndices.enumerated() {
            let connectedPos = exchanges[idx].connectedModuleIds.compactMap { modulePositions[$0]?.position }
            let avgX = connectedPos.isEmpty ? 0.0 : OrganismGeometry.centroid(of: connectedPos).x
            let isRight = avgX > 0.5 || (abs(avgX) <= 0.5 && order % 2 == 0)
            members[isRight ? .right : .left, default: []].append(idx)
        }
        return members
    }

    /// Enforces strict clearance outside the body ellipsoid and separation between peers.
    private static func keepClear(_ positions: inout [OrganismVec3], of bodyBounds: OrganismBodyEnvelope) {
        let minPeerDistance = 5.5
        let minEllipsoidNorm = 1.30
        func outside(_ point: OrganismVec3) -> OrganismVec3 {
            pushOutsideEnvelope(point, envelope: bodyBounds, minNorm: minEllipsoidNorm)
        }
        for _ in 0..<24 {
            for i in 0..<positions.count {
                positions[i] = outside(positions[i])
            }
            var moved = false
            OrganismGeometry.forEachPair(positions.count) { i, j in
                let delta = positions[j] - positions[i]
                let dist = delta.length
                guard dist < minPeerDistance else { return }
                let dir = OrganismGeometry.direction(of: delta, length: dist, seed: "ext-\(i)-\(j)")
                let push = dir * ((minPeerDistance - dist) * 0.52)
                positions[i] = outside(positions[i] - push)
                positions[j] = outside(positions[j] + push)
                moved = true
            }
            if !moved { break }
        }
    }

    private static func pushOutsideEnvelope(
        _ point: OrganismVec3,
        envelope: OrganismBodyEnvelope,
        minNorm: Double
    ) -> OrganismVec3 {
        let rx = max(1.0, envelope.radii.x)
        let ry = max(1.0, envelope.radii.y)
        let rz = max(1.0, envelope.radii.z)
        let dx = (point.x - envelope.center.x) / rx
        let dy = (point.y - envelope.center.y) / ry
        let dz = (point.z - envelope.center.z) / rz
        let norm = sqrt(dx * dx + dy * dy + dz * dz)
        if norm >= minNorm { return point }
        if norm < 1e-6 {
            return OrganismVec3(
                x: envelope.center.x,
                y: envelope.center.y + ry * minNorm,
                z: envelope.center.z + rz * 0.4
            )
        }
        let scale = minNorm / norm
        return OrganismVec3(
            x: envelope.center.x + (point.x - envelope.center.x) * scale,
            y: envelope.center.y + (point.y - envelope.center.y) * scale,
            z: envelope.center.z + (point.z - envelope.center.z) * scale
        )
    }
}
