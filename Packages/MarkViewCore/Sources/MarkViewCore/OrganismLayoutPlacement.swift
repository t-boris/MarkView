import Foundation

/// Collision-free slots for elements added beside ones whose positions must not move.
extension OrganismLayoutEngine {

    // MARK: - New Modules

    static func placeNewModule(
        _ module: OrganismModule,
        vessels: [OrganismModuleVessel],
        allNewModules: [OrganismModule],
        placedModules: [String: OrganismNodePlacement]
    ) -> OrganismNodePlacement {
        let newRadius = moduleRadius(loc: module.loc)
        let anchor = anchorForNewModule(module, vessels: vessels, allNewModules: allNewModules, placedModules: placedModules)

        let existingList = placedModules.keys.sorted().compactMap { placedModules[$0] }
        func isCollisionFree(_ candidate: OrganismVec3) -> Bool {
            !existingList.contains { existing in
                candidate.distance(to: existing.position) < newRadius + existing.radius + carryForwardModuleClearance
            }
        }

        if isCollisionFree(anchor) {
            return OrganismNodePlacement(position: anchor, radius: newRadius)
        }

        // Search expanding Fibonacci spherical shells around `anchor` to pick the nearest collision-free spot.
        let step = max(1.0, newRadius * 0.45)
        let seedPhase = deterministicUnitFloat(for: module.id) * 2.0 * .pi
        var shellRadius = step
        for _ in 0..<80 {
            let shell = Shell(center: anchor, radius: shellRadius, directions: 36, phase: seedPhase)
            if let hit = nearestFreePoint(on: shell, to: anchor, where: isCollisionFree) {
                return OrganismNodePlacement(position: hit, radius: newRadius)
            }
            shellRadius += step
        }

        // Fallback far outside bounding sphere.
        let dir = deterministicDirection(seed: module.id)
        return OrganismNodePlacement(position: anchor + dir * shellRadius, radius: newRadius)
    }

    /// Where a new module would ideally sit: among what it depends on, else among what depends on it, else
    /// among its parent and siblings, else in the middle of everything.
    private static func anchorForNewModule(
        _ module: OrganismModule,
        vessels: [OrganismModuleVessel],
        allNewModules: [OrganismModule],
        placedModules: [String: OrganismNodePlacement]
    ) -> OrganismVec3 {
        let outgoingTargets = vessels
            .filter { $0.sourceModuleId == module.id }
            .compactMap { placedModules[$0.targetModuleId]?.position }
        if !outgoingTargets.isEmpty { return centroid(of: outgoingTargets) }

        let incomingSources = vessels
            .filter { $0.targetModuleId == module.id }
            .compactMap { placedModules[$0.sourceModuleId]?.position }
        if !incomingSources.isEmpty { return centroid(of: incomingSources) }

        let family = familyPositions(of: module, allNewModules: allNewModules, placedModules: placedModules)
        if !family.isEmpty { return centroid(of: family) }

        return centroid(of: placedModules.keys.sorted().compactMap { placedModules[$0]?.position })
    }

    private static func familyPositions(
        of module: OrganismModule,
        allNewModules: [OrganismModule],
        placedModules: [String: OrganismNodePlacement]
    ) -> [OrganismVec3] {
        guard let parentId = module.parentId else { return [] }
        let siblingIds = allNewModules.filter { $0.id != module.id && $0.parentId == parentId }.map(\.id)
        return ([parentId] + siblingIds).compactMap { placedModules[$0]?.position }
    }

    // MARK: - New Files and Functions

    static func preferredNewChildRadius(
        containerRadius: Double,
        existingChildren: [OrganismNodePlacement],
        defaultFraction: Double,
        minRadius: Double
    ) -> Double {
        if existingChildren.isEmpty {
            return max(minRadius, containerRadius * defaultFraction)
        }
        let sortedRadii = existingChildren.map(\.radius).sorted()
        let median = sortedRadii[sortedRadii.count / 2]
        return min(containerRadius * 0.36, max(minRadius, median * 0.90))
    }

    /// The radius a new child would like and the smallest it may be given.
    struct SlotSize {
        let preferred: Double
        let minimum: Double
    }

    static func findFreeSlot(
        in container: OrganismNodePlacement,
        near anchor: OrganismVec3,
        size: SlotSize,
        avoiding occupied: [OrganismNodePlacement],
        seedKey: String
    ) -> OrganismNodePlacement {
        let clampedPreferred = min(container.radius * 0.44, max(size.minimum, size.preferred))
        let candidateRadii = [
            clampedPreferred,
            max(size.minimum, clampedPreferred * 0.72),
            max(size.minimum, clampedPreferred * 0.50),
            size.minimum,
        ]
        let seedPhase = deterministicUnitFloat(for: seedKey) * 2.0 * .pi

        for radius in candidateRadii {
            if let slot = freeSlot(radius: radius, in: container, near: anchor, avoiding: occupied, seedPhase: seedPhase) {
                return slot
            }
        }
        return roomiestSlot(radius: size.minimum, in: container, avoiding: occupied, seedPhase: seedPhase)
    }

    /// The free position of `radius` inside `container` nearest to `anchor`, searched shell by shell.
    private static func freeSlot(
        radius: Double,
        in container: OrganismNodePlacement,
        near anchor: OrganismVec3,
        avoiding occupied: [OrganismNodePlacement],
        seedPhase: Double
    ) -> OrganismNodePlacement? {
        let center = container.position
        let maxOffsetFromCenter = max(0.0, container.radius - radius)
        let clampedAnchor = center + clampInsideSphere(anchor - center, maxDistance: maxOffsetFromCenter)

        func isFree(_ pos: OrganismVec3) -> Bool {
            guard pos.distance(to: center) <= maxOffsetFromCenter + 1e-9 else { return false }
            return !occupied.contains { pos.distance(to: $0.position) < radius + $0.radius }
        }

        if isFree(clampedAnchor) {
            return OrganismNodePlacement(position: clampedAnchor, radius: radius)
        }

        let step = max(radius * 0.45, container.radius * 0.08)
        var shellDist = step
        let maxSearchDist = container.radius * 2.0
        while shellDist <= maxSearchDist {
            let shell = Shell(center: clampedAnchor, radius: shellDist, directions: 28, phase: seedPhase)
            if let hit = nearestFreePoint(on: shell, to: anchor, where: isFree) {
                return OrganismNodePlacement(position: hit, radius: radius)
            }
            shellDist += step
        }
        return nil
    }

    /// Saturated container fallback: maximize clearance strictly inside the container sphere.
    private static func roomiestSlot(
        radius: Double,
        in container: OrganismNodePlacement,
        avoiding occupied: [OrganismNodePlacement],
        seedPhase: Double
    ) -> OrganismNodePlacement {
        let maxOffset = max(0.0, container.radius - radius)
        var bestPos = container.position
        var bestClearance = -Double.infinity
        for k in 0..<64 {
            let u = (Double(k) + 0.5) / 64.0
            let radial = maxOffset * pow(u, 1.0 / 3.0)
            let candidate = container.position + spherePoint(radius: radial, index: k, count: 64, phase: seedPhase)
            let minGap = occupied.map { candidate.distance(to: $0.position) - $0.radius - radius }.min() ?? maxOffset
            if minGap > bestClearance {
                bestClearance = minGap
                bestPos = candidate
            }
        }
        return OrganismNodePlacement(position: bestPos, radius: radius)
    }

    // MARK: - Shell Search

    private struct Shell {
        let center: OrganismVec3
        let radius: Double
        let directions: Int
        let phase: Double
    }

    /// The accepted point of `shell` nearest to `reference`; the first of equally near ones.
    private static func nearestFreePoint(on shell: Shell, to reference: OrganismVec3,
                                         where isFree: (OrganismVec3) -> Bool) -> OrganismVec3? {
        var best: (pos: OrganismVec3, dist: Double)?
        for k in 0..<shell.directions {
            let candidate = shell.center + spherePoint(radius: shell.radius, index: k, count: shell.directions, phase: shell.phase)
            guard isFree(candidate) else { continue }
            let distance = candidate.distance(to: reference)
            if let current = best, distance >= current.dist { continue }
            best = (candidate, distance)
        }
        return best?.pos
    }
}
