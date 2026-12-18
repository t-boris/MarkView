import Foundation

/// Anatomical Body Plan 3D layout engine, external-exchange boundary placement,
/// live carry-forward layout, and anatomy-preserving folder scope filtering (DEC-013, DEC-014).
public enum OrganismAnatomyLayout {
    private static let goldenAngle = 2.39996322972865332 // 2 * pi * (1 - 1 / phi)
    /// Free space between two modules of one organ.
    private static let moduleClearance = 4.4
    /// Free space between two organs: wide enough to read each organ as one body.
    private static let organClearance = 12.0
    /// Free space no two modules ever lose, whatever organ they belong to.
    private static let hardClearance = 3.0
    /// Cells are packed with this much room around them (1 = touching).
    private static let cellGap = 1.45

    // MARK: - Anatomical Body Layout

    /// Computes a deterministic, collision-free 3D anatomical body-plan layout for `model` and `anatomy`,
    /// returning the spatial layout snapshot, dorsal `spineAxis` spline, and translucent `bodyBounds` envelope.
    public static func computeLayout(
        model: OrganismProgramModel,
        anatomy: OrganismAnatomy
    ) -> (layout: OrganismLayoutSnapshot, spineAxis: [OrganismVec3], bodyBounds: OrganismBodyEnvelope) {
        let sortedModules = model.modules.sorted { $0.id < $1.id }
        let modulePositions = placeAnatomicalOrgans(
            modules: sortedModules,
            organs: anatomy.organs,
            vessels: model.moduleVessels,
            groups: anatomy.organGroups ?? [],
            buses: anatomy.messageBuses ?? []
        )

        var filesByModule: [String: [OrganismFile]] = [:]
        for file in model.files {
            filesByModule[file.moduleId, default: []].append(file)
        }

        var filePositions: [String: OrganismNodePlacement] = [:]
        for mod in sortedModules {
            guard let modPlacement = modulePositions[mod.id] else { continue }
            let modFiles = (filesByModule[mod.id] ?? []).sorted { $0.id < $1.id }
            for (id, placement) in packFiles(modFiles, inside: modPlacement) {
                filePositions[id] = placement
            }
        }

        var functionsByFile: [String: [OrganismFunction]] = [:]
        for fn in model.functions {
            functionsByFile[fn.fileId, default: []].append(fn)
        }

        var functionPositions: [String: OrganismNodePlacement] = [:]
        for file in model.files.sorted(by: { $0.id < $1.id }) {
            guard let filePlacement = filePositions[file.id] else { continue }
            let fns = (functionsByFile[file.id] ?? []).sorted { $0.id < $1.id }
            for (id, placement) in packFunctions(fns, inside: filePlacement) {
                functionPositions[id] = placement
            }
        }

        let spineAxis = computeSpineAxis(modulePositions: modulePositions, organs: anatomy.organs)
        let bodyBounds = computeBodyBounds(modulePositions: modulePositions, spineAxis: spineAxis)
        let camera = computeAnatomicalCamera(bodyBounds: bodyBounds)

        let layout = OrganismLayoutSnapshot(
            snapshotId: model.snapshotId,
            sourceKind: model.sourceKind,
            gitRevision: model.gitRevision,
            analyzerVersion: model.analyzerVersion,
            visualRulesVersion: OrganismConstants.visualRulesVersion,
            updatedAt: Date(),
            modulePositions: modulePositions,
            filePositions: filePositions,
            functionPositions: functionPositions,
            camera: camera
        )
        return (layout: layout, spineAxis: spineAxis, bodyBounds: bodyBounds)
    }

    /// Computes the anatomical 3D layout AND returns an updated `OrganismAnatomy` with finalized
    /// `spineAxis`, `bodyBounds`, and externally placed `externalExchanges`.
    public static func layoutAnatomy(
        model: OrganismProgramModel,
        anatomy: OrganismAnatomy
    ) -> (anatomy: OrganismAnatomy, layout: OrganismLayoutSnapshot) {
        let computed = computeLayout(model: model, anatomy: anatomy)
        var updated = anatomy
        settle(&updated, layout: computed.layout, spineAxis: computed.spineAxis, bodyBounds: computed.bodyBounds)
        return (anatomy: updated, layout: computed.layout)
    }

    /// Writes into `anatomy` everything that follows from module positions: the spine, the body envelope, the places
    /// of external exchanges, the measured organs and the places of message buses.
    public static func settle(
        _ anatomy: inout OrganismAnatomy,
        layout: OrganismLayoutSnapshot,
        spineAxis: [OrganismVec3],
        bodyBounds: OrganismBodyEnvelope
    ) {
        anatomy.spineAxis = spineAxis
        anatomy.bodyBounds = bodyBounds
        anatomy.externalExchanges = placeExternalExchanges(
            anatomy.externalExchanges,
            modulePositions: layout.modulePositions,
            bodyBounds: bodyBounds
        )
        if let groups = anatomy.organGroups {
            anatomy.organGroups = OrganismOrganGrouping.measure(groups, modulePositions: layout.modulePositions)
        }
        if let buses = anatomy.messageBuses {
            anatomy.messageBuses = placeMessageBuses(buses, modulePositions: layout.modulePositions)
        }
    }

    /// Radius of the hub drawn for a message bus.
    public static func busRadius(subjectCount: Int) -> Double {
        min(7.5, 3.2 + log2(1.0 + Double(subjectCount)) * 0.55)
    }

    /// Places each bus in the free space nearest to the middle of the modules that talk through it.
    static func placeMessageBuses(
        _ buses: [OrganismMessageBus],
        modulePositions: [String: OrganismNodePlacement]
    ) -> [OrganismMessageBus] {
        var occupied = modulePositions.keys.sorted().compactMap { modulePositions[$0] }
        return buses.map { bus in
            var placed = bus
            let members = bus.moduleIds.compactMap { modulePositions[$0] }
            let anchor = members.isEmpty ? centroid(of: occupied.map(\.position)) : centroid(of: members.map(\.position))
            let radius = busRadius(subjectCount: bus.subjects.count)
            let position = nearestFreePoint(to: anchor, radius: radius, occupied: occupied, clearance: hardClearance, seed: bus.id)
            placed.position = position
            occupied.append(OrganismNodePlacement(position: position, radius: radius))
            return placed
        }
    }

    private static func nearestFreePoint(
        to anchor: OrganismVec3,
        radius: Double,
        occupied: [OrganismNodePlacement],
        clearance: Double,
        seed: String
    ) -> OrganismVec3 {
        func isFree(_ pos: OrganismVec3) -> Bool {
            for other in occupied where pos.distance(to: other.position) < radius + other.radius + clearance { return false }
            return true
        }
        if isFree(anchor) { return anchor }
        let step = max(1.2, radius * 0.45)
        let seedPhase = deterministicUnitFloat(for: seed) * 2.0 * .pi
        var shell = step
        for _ in 0..<120 {
            for k in 0..<32 {
                let u = (Double(k) + 0.5) / 32.0
                let y = 1.0 - 2.0 * u
                let rXY = sqrt(max(0.0, 1.0 - y * y))
                let theta = Double(k) * goldenAngle + seedPhase
                let cand = anchor + OrganismVec3(x: shell * rXY * cos(theta), y: shell * y, z: shell * rXY * sin(theta))
                if isFree(cand) { return cand }
            }
            shell += step
        }
        return anchor + deterministicDirection(seed: seed) * shell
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

        let c = bodyBounds.center
        let rx = max(6.0, bodyBounds.radii.x)
        let ry = max(8.0, bodyBounds.radii.y)
        let rz = max(5.0, bodyBounds.radii.z)

        // Partition exchanges into natural boundary halos.
        var lateralIndices: [Int] = []
        var cranialIndices: [Int] = []
        var visceralIndices: [Int] = []

        for (idx, ex) in exchanges.enumerated() {
            switch ex.peerKind {
            case .user, .networkClient, .mcp, .browser:
                cranialIndices.append(idx)
            case .database, .filesystem:
                visceralIndices.append(idx)
            case .externalApi, .subprocess, .queue:
                if ex.direction == .inbound {
                    cranialIndices.append(idx)
                } else {
                    lateralIndices.append(idx)
                }
            }
        }

        // Split lateral exchanges across left/right flanks balanced by connected module X.
        var rightIndices: [Int] = []
        var leftIndices: [Int] = []
        for (order, idx) in lateralIndices.enumerated() {
            let ex = exchanges[idx]
            let connectedPos = ex.connectedModuleIds.compactMap { modulePositions[$0]?.position }
            let avgX = connectedPos.isEmpty ? 0.0 : centroid(of: connectedPos).x
            if avgX > 0.5 || (abs(avgX) <= 0.5 && order % 2 == 0) {
                rightIndices.append(idx)
            } else {
                leftIndices.append(idx)
            }
        }

        var positions = Array(repeating: OrganismVec3.zero, count: exchanges.count)

        // 1. Cranial / anterior inbound stimuli halo (above & slightly forward of sensory crown).
        for (k, idx) in cranialIndices.enumerated() {
            let count = cranialIndices.count
            let spread = count == 1 ? 0.0 : (Double(k) / Double(count - 1) - 0.5) * 2.0
            let archDrop = abs(spread) * ry * 0.16
            positions[idx] = OrganismVec3(
                x: c.x + spread * rx * 0.92,
                y: c.y + ry * 1.38 - archDrop,
                z: c.z + rz * 0.85
            )
        }

        // 2. Right bilateral effector emissions halo.
        for (k, idx) in rightIndices.enumerated() {
            let count = rightIndices.count
            let spread = count == 1 ? 0.0 : (Double(k) / Double(count - 1) - 0.5) * 2.0
            positions[idx] = OrganismVec3(
                x: c.x + rx * 1.48 + abs(spread) * 1.4,
                y: c.y + spread * ry * 0.62,
                z: c.z + rz * 0.30
            )
        }

        // 3. Left bilateral effector emissions halo.
        for (k, idx) in leftIndices.enumerated() {
            let count = leftIndices.count
            let spread = count == 1 ? 0.0 : (Double(k) / Double(count - 1) - 0.5) * 2.0
            positions[idx] = OrganismVec3(
                x: c.x - rx * 1.48 - abs(spread) * 1.4,
                y: c.y + spread * ry * 0.62,
                z: c.z + rz * 0.30
            )
        }

        // 4. Lower visceral persistence halo (below visceral abdomen).
        for (k, idx) in visceralIndices.enumerated() {
            let count = visceralIndices.count
            let spread = count == 1 ? 0.0 : (Double(k) / Double(count - 1) - 0.5) * 2.0
            positions[idx] = OrganismVec3(
                x: c.x + spread * rx * 0.82,
                y: c.y - ry * 1.40 - abs(spread) * 0.6,
                z: c.z + rz * 0.55
            )
        }

        // Enforce strict clearance outside bodyBounds ellipsoid & pairwise peer separation.
        let minPeerDistance = 5.5
        let minEllipsoidNorm = 1.30
        for _ in 0..<24 {
            for i in 0..<positions.count {
                positions[i] = pushOutsideEnvelope(positions[i], envelope: bodyBounds, minNorm: minEllipsoidNorm)
            }
            var moved = false
            for i in 0..<positions.count {
                for j in (i + 1)..<positions.count {
                    let delta = positions[j] - positions[i]
                    let dist = delta.length
                    if dist < minPeerDistance {
                        let dir = dist > 1e-6 ? delta * (1.0 / dist) : deterministicDirection(seed: "ext-\(i)-\(j)")
                        let push = dir * ((minPeerDistance - dist) * 0.52)
                        positions[i] = pushOutsideEnvelope(positions[i] - push, envelope: bodyBounds, minNorm: minEllipsoidNorm)
                        positions[j] = pushOutsideEnvelope(positions[j] + push, envelope: bodyBounds, minNorm: minEllipsoidNorm)
                        moved = true
                    }
                }
            }
            if !moved { break }
        }

        return exchanges.enumerated().map { idx, ex in
            var copy = ex
            copy.position = positions[idx]
            return copy
        }
    }

    // MARK: - Carry-Forward Anatomical Layout

    /// Carries forward saved camera and coordinates from `previousLayout` onto `newModel`,
    /// placing any newly added organ into its anatomical zone without moving existing organs.
    public static func carryForwardAnatomicalLayout(
        newModel: OrganismProgramModel,
        newAnatomy: OrganismAnatomy,
        previousLayout: OrganismLayoutSnapshot,
        previousModel: OrganismProgramModel
    ) -> (layout: OrganismLayoutSnapshot, spineAxis: [OrganismVec3], bodyBounds: OrganismBodyEnvelope) {
        var modulePositions: [String: OrganismNodePlacement] = [:]
        var existingModuleIds = Set<String>()
        var newModules: [OrganismModule] = []

        for mod in newModel.modules.sorted(by: { $0.id < $1.id }) {
            if let saved = previousLayout.modulePositions[mod.id] {
                modulePositions[mod.id] = saved
                existingModuleIds.insert(mod.id)
            } else {
                newModules.append(mod)
            }
        }

        if !newModules.isEmpty {
            if modulePositions.isEmpty {
                let fresh = placeAnatomicalOrgans(
                    modules: newModel.modules.sorted { $0.id < $1.id },
                    organs: newAnatomy.organs,
                    vessels: newModel.moduleVessels,
                    groups: newAnatomy.organGroups ?? [],
                    buses: newAnatomy.messageBuses ?? []
                )
                for (id, placement) in fresh { modulePositions[id] = placement }
            } else {
                let referenceBounds = computeBodyBounds(
                    modulePositions: modulePositions,
                    spineAxis: computeSpineAxis(modulePositions: modulePositions, organs: newAnatomy.organs)
                )
                var membersByGroup: [String: [String]] = [:]
                for group in newAnatomy.organGroups ?? [] { membersByGroup[group.id] = group.moduleIds }
                for mod in newModules {
                    // A new module joins its organ: next to the organ's modules that are already placed.
                    let siblings = (newAnatomy.organs[mod.id]?.groupId).flatMap { membersByGroup[$0] } ?? []
                    let placedSiblings = siblings.compactMap { modulePositions[$0] }
                    let radius = OrganismLayoutEngine.moduleRadius(loc: mod.loc)
                    let anchor: OrganismVec3
                    let clearance: Double
                    if placedSiblings.isEmpty {
                        // A new organ starts outside the body, where there is room for it to grow.
                        let direction = deterministicDirection(seed: mod.id)
                        anchor = referenceBounds.center + OrganismVec3(
                            x: direction.x * (referenceBounds.radii.x + radius + organClearance),
                            y: direction.y * (referenceBounds.radii.y + radius + organClearance),
                            z: direction.z * (referenceBounds.radii.z + radius + organClearance)
                        )
                        clearance = organClearance
                    } else {
                        anchor = centroid(of: placedSiblings.map(\.position))
                        clearance = moduleClearance
                    }
                    let occupied = modulePositions.keys.sorted().compactMap { modulePositions[$0] }
                    let position = nearestFreePoint(to: anchor, radius: radius, occupied: occupied, clearance: clearance, seed: mod.id)
                    modulePositions[mod.id] = OrganismNodePlacement(position: position, radius: radius)
                }
            }
        }

        // Preserve existing file positions and pack/slot new files inside their organs.
        var filePositions: [String: OrganismNodePlacement] = [:]
        var newFilesByModule: [String: [OrganismFile]] = [:]
        var existingFilesByModule: [String: [OrganismNodePlacement]] = [:]

        for file in newModel.files.sorted(by: { $0.id < $1.id }) {
            if let saved = previousLayout.filePositions[file.id] {
                filePositions[file.id] = saved
                existingFilesByModule[file.moduleId, default: []].append(saved)
            } else {
                newFilesByModule[file.moduleId, default: []].append(file)
            }
        }

        for modId in newFilesByModule.keys.sorted() {
            guard let modPlacement = modulePositions[modId],
                  let pending = newFilesByModule[modId], !pending.isEmpty else { continue }
            var occupied = existingFilesByModule[modId] ?? []
            if occupied.isEmpty && !existingModuleIds.contains(modId) {
                for (id, placement) in packFiles(pending.sorted { $0.id < $1.id }, inside: modPlacement) {
                    filePositions[id] = placement
                }
            } else {
                let defaultR = min(modPlacement.radius * 0.34, max(0.20, modPlacement.radius * 0.25))
                for file in pending.sorted(by: { $0.id < $1.id }) {
                    let placed = findFreeSlotInsideSphere(
                        anchor: modPlacement.position,
                        containerCenter: modPlacement.position,
                        containerRadius: modPlacement.radius * 0.88,
                        preferredRadius: defaultR,
                        minRadius: 0.14,
                        occupied: occupied,
                        seedKey: file.id
                    )
                    filePositions[file.id] = placed
                    occupied.append(placed)
                }
            }
        }

        // Preserve existing function positions and pack/slot new functions inside their files.
        var functionPositions: [String: OrganismNodePlacement] = [:]
        var newFnsByFile: [String: [OrganismFunction]] = [:]
        var existingFnsByFile: [String: [OrganismNodePlacement]] = [:]

        for fn in newModel.functions.sorted(by: { $0.id < $1.id }) {
            if let saved = previousLayout.functionPositions[fn.id] {
                functionPositions[fn.id] = saved
                existingFnsByFile[fn.fileId, default: []].append(saved)
            } else {
                newFnsByFile[fn.fileId, default: []].append(fn)
            }
        }

        for fId in newFnsByFile.keys.sorted() {
            guard let filePlacement = filePositions[fId],
                  let pending = newFnsByFile[fId], !pending.isEmpty else { continue }
            var occupied = existingFnsByFile[fId] ?? []
            if occupied.isEmpty {
                for (id, placement) in packFunctions(pending.sorted { $0.id < $1.id }, inside: filePlacement) {
                    functionPositions[id] = placement
                }
            } else {
                let defaultR = max(0.05, filePlacement.radius * 0.22)
                for fn in pending.sorted(by: { $0.id < $1.id }) {
                    let placed = findFreeSlotInsideSphere(
                        anchor: filePlacement.position,
                        containerCenter: filePlacement.position,
                        containerRadius: filePlacement.radius * 0.90,
                        preferredRadius: defaultR,
                        minRadius: max(0.03, filePlacement.radius * 0.08),
                        occupied: occupied,
                        seedKey: fn.id
                    )
                    functionPositions[fn.id] = placed
                    occupied.append(placed)
                }
            }
        }

        let spineAxis = computeSpineAxis(modulePositions: modulePositions, organs: newAnatomy.organs)
        let bodyBounds = computeBodyBounds(modulePositions: modulePositions, spineAxis: spineAxis)
        let camera = previousModel.modules.isEmpty
            ? computeAnatomicalCamera(bodyBounds: bodyBounds)
            : previousLayout.camera

        let layout = OrganismLayoutSnapshot(
            snapshotId: newModel.snapshotId,
            sourceKind: newModel.sourceKind,
            gitRevision: newModel.gitRevision,
            analyzerVersion: newModel.analyzerVersion,
            visualRulesVersion: OrganismConstants.visualRulesVersion,
            updatedAt: Date(),
            modulePositions: modulePositions,
            filePositions: filePositions,
            functionPositions: functionPositions,
            camera: camera
        )
        return (layout: layout, spineAxis: spineAxis, bodyBounds: bodyBounds)
    }

    // MARK: - Anatomy-Aware Folder Scope Filtering

    /// Filters `model` and `layout` to `folderPath` while preserving exact saved coordinates AND
    /// filtering `anatomy` (in-scope organs, both-endpoints-in-scope channels, vital flows with
    /// at least one in-scope step, and external exchanges connected to in-scope organs).
    public static func applyFolderScope(
        model: OrganismProgramModel,
        layout: OrganismLayoutSnapshot,
        folderPath: String?
    ) -> OrganismScopedView {
        var scoped = OrganismLayoutEngine.applyFolderScope(model: model, layout: layout, folderPath: folderPath)
        guard let anatomy = model.anatomy else { return scoped }

        // Unscoped pass-through: keep full anatomy untouched.
        if scoped.folderPath == nil {
            scoped.model.anatomy = anatomy
            return scoped
        }

        let scopedModuleIds = Set(scoped.model.modules.map(\.id))
        let scopedFilePaths = Set(scoped.model.files.map(\.filePath))

        let scopedOrgans = anatomy.organs.filter { scopedModuleIds.contains($0.key) }
        let scopedChannels = anatomy.channels.filter {
            scopedModuleIds.contains($0.sourceModuleId) && scopedModuleIds.contains($0.targetModuleId)
        }

        let scopedExchanges: [OrganismExternalExchange] = anatomy.externalExchanges.compactMap { ex in
            let inScopeMods = ex.connectedModuleIds.filter { scopedModuleIds.contains($0) }
            guard !inScopeMods.isEmpty else { return nil }
            let inScopeEv = ex.evidence.filter { scopedFilePaths.contains($0.filePath) }
            var copy = ex
            copy.connectedModuleIds = inScopeMods
            if !inScopeEv.isEmpty { copy.evidence = inScopeEv }
            return copy
        }
        let scopedExchangeIds = Set(scopedExchanges.map(\.id))

        let scopedFlows: [OrganismVitalFlow] = anatomy.vitalFlows.compactMap { flow in
            let keptSteps = flow.steps.filter {
                scopedModuleIds.contains($0.fromModuleId) && scopedModuleIds.contains($0.toModuleId)
            }
            guard !keptSteps.isEmpty else { return nil }
            let stepCount = keptSteps.count
            let reindexedSteps = keptSteps.enumerated().map { idx, step -> OrganismVitalFlowStep in
                var copy = step
                copy.index = idx
                copy.startPhase = ((Double(idx) / Double(stepCount)) * 1000.0).rounded() / 1000.0
                copy.endPhase = ((Double(idx + 1) / Double(stepCount)) * 1000.0).rounded() / 1000.0
                return copy
            }
            var involved: [String] = []
            var protos: [OrganismTransportProtocol] = []
            for step in reindexedSteps {
                if !involved.contains(step.fromModuleId) { involved.append(step.fromModuleId) }
                if !involved.contains(step.toModuleId) { involved.append(step.toModuleId) }
                if !protos.contains(step.transport) { protos.append(step.transport) }
            }
            var copy = flow
            copy.steps = reindexedSteps
            copy.involvedModuleIds = involved
            copy.protocols = protos
            if let first = reindexedSteps.first {
                copy.entryModuleId = first.fromModuleId
                copy.entryFilePath = first.sourcePath
                copy.entryLine = first.line
            }
            if let inId = copy.inboundExchangeId, !scopedExchangeIds.contains(inId) {
                copy.inboundExchangeId = nil
            }
            copy.outboundExchangeIds = copy.outboundExchangeIds.filter { scopedExchangeIds.contains($0) }
            return copy
        }

        // Recompute system & protocol breakdowns for the scoped subset.
        var organCounts: [OrganismPhysiologicalSystem: Int] = [:]
        var fileCounts: [OrganismPhysiologicalSystem: Int] = [:]
        var locCounts: [OrganismPhysiologicalSystem: Int] = [:]
        let totalLoc = max(1, scoped.model.modules.reduce(0) { $0 + $1.loc })
        for mod in scoped.model.modules {
            let sys = scopedOrgans[mod.id]?.system ?? .nervous
            organCounts[sys, default: 0] += 1
            fileCounts[sys, default: 0] += mod.fileCount
            locCounts[sys, default: 0] += mod.loc
        }
        let sysBreakdown = OrganismPhysiologicalSystem.allCases.compactMap { sys -> OrganismSystemShare? in
            let count = organCounts[sys] ?? 0
            guard count > 0 else { return nil }
            let loc = locCounts[sys] ?? 0
            return OrganismSystemShare(
                system: sys, organCount: count, fileCount: fileCounts[sys] ?? 0,
                loc: loc, percent: Int(((Double(loc) / Double(totalLoc)) * 100.0).rounded())
            )
        }.sorted { $0.loc != $1.loc ? $0.loc > $1.loc : $0.system.rawValue < $1.system.rawValue }

        var vesselsByProto: [OrganismTransportProtocol: Int] = [:]
        var signalsByProto: [OrganismTransportProtocol: Int] = [:]
        for ch in scopedChannels {
            vesselsByProto[ch.primaryProtocol, default: 0] += 1
            signalsByProto[ch.primaryProtocol, default: 0] += ch.signalCount
        }
        let protoBreakdown = OrganismTransportProtocol.allCases.compactMap { proto -> OrganismProtocolShare? in
            let count = vesselsByProto[proto] ?? 0
            guard count > 0 else { return nil }
            return OrganismProtocolShare(transport: proto, vesselCount: count, signalCount: signalsByProto[proto] ?? 0)
        }.sorted { lhs, rhs in
            lhs.vesselCount != rhs.vesselCount ? lhs.vesselCount > rhs.vesselCount : lhs.transport.rawValue < rhs.transport.rawValue
        }

        var scopedProfile = anatomy.profile
        scopedProfile.systemBreakdown = sysBreakdown
        scopedProfile.protocolBreakdown = protoBreakdown

        let scopedSpine = scoped.layout.modulePositions.isEmpty
            ? anatomy.spineAxis
            : computeSpineAxis(modulePositions: scoped.layout.modulePositions, organs: scopedOrgans)
        let scopedBounds = scoped.layout.modulePositions.isEmpty
            ? anatomy.bodyBounds
            : computeBodyBounds(modulePositions: scoped.layout.modulePositions, spineAxis: scopedSpine)

        let scopedSecurity: OrganismSecurityPosture? = anatomy.security.map { sec in
            let keptModuleIds = Set(scoped.model.modules.map(\.id))
            let scopedExchangeIds = Set(scopedExchanges.map(\.id))
            let keptControls: [OrganismSecurityControl] = sec.controls.compactMap { ctrl in
                let keptMods = ctrl.moduleIds.filter { keptModuleIds.contains($0) }
                guard !keptMods.isEmpty else { return nil }
                var copy = ctrl
                copy.moduleIds = keptMods
                copy.protectedExchangeIds = ctrl.protectedExchangeIds.filter { scopedExchangeIds.contains($0) }
                return copy
            }
            let keptAssessments: [OrganismBoundarySecurityAssessment] = sec.boundaryAssessments.compactMap { a in
                guard scopedExchangeIds.contains(a.exchangeId) else { return nil }
                var copy = a
                copy.connectedModuleIds = a.connectedModuleIds.filter { keptModuleIds.contains($0) }
                return copy
            }
            let protCount = keptAssessments.filter { $0.status == .protected }.count
            let partCount = keptAssessments.filter { $0.status == .partial }.count
            let expCount = keptAssessments.filter { $0.status == .exposed }.count
            return OrganismSecurityPosture(
                controls: keptControls,
                boundaryAssessments: keptAssessments,
                protectedBoundaryCount: protCount,
                partialBoundaryCount: partCount,
                exposedBoundaryCount: expCount,
                guardedModuleIds: sec.guardedModuleIds.filter { keptModuleIds.contains($0) },
                exposedModuleIds: sec.exposedModuleIds.filter { keptModuleIds.contains($0) },
                summary: "\(keptControls.count) security controls · \(protCount)/\(keptAssessments.count) boundaries protected"
            )
        }

        // A filter narrows membership without inventing a new identity for the surviving boundary.
        let modules = Dictionary(uniqueKeysWithValues: scoped.model.modules.map { ($0.id, $0) })
        let files = Dictionary(grouping: scoped.model.files, by: \.moduleId)
        var scopedGroups = (anatomy.organGroups ?? []).compactMap { group -> OrganismOrganGroup? in
            var copy = group
            let members = group.moduleIds.compactMap { modules[$0] }
            guard !members.isEmpty else { return nil }
            copy.moduleIds = members.map(\.id)
            copy.loc = members.reduce(0) { $0 + $1.loc }
            return copy
        }
        let entries = OrganismOrganGrouping.entryPoints(of: scopedGroups, modules: scoped.model.modules)
        for index in scopedGroups.indices {
            scopedGroups[index].evidence = OrganismOrganGrouping.evidence(
                entryPoints: entries[scopedGroups[index].id] ?? [],
                files: scopedGroups[index].moduleIds.flatMap { files[$0] ?? [] }
            )
        }
        scoped.model.anatomy = OrganismAnatomy(
            profile: scopedProfile,
            organs: scopedOrgans,
            channels: scopedChannels,
            vitalFlows: scopedFlows,
            spineAxis: scopedSpine,
            bodyBounds: scopedBounds,
            externalExchanges: scopedExchanges,
            security: scopedSecurity,
            organGroups: OrganismOrganGrouping.measure(scopedGroups, modulePositions: scoped.layout.modulePositions)
        )
        return scoped
    }

    // MARK: - Organ Placement

    /// Where a module of `system` sits inside its organ, as a direction from the organ's middle: interface on top,
    /// data below, shared ground behind, transport in front, runtime and adapters on the flanks. Every organ
    /// repeats this plan, so a system is found in the same place of each organ.
    static func systemDirection(_ system: OrganismPhysiologicalSystem) -> OrganismVec3 {
        switch system {
        case .sensory: return OrganismVec3(x: 0, y: 1, z: 0.35)
        case .nervous: return .zero
        case .circulatory: return OrganismVec3(x: 0, y: 0.15, z: 1)
        case .digestive: return OrganismVec3(x: 0, y: -1, z: 0.2)
        case .skeletal: return OrganismVec3(x: 0, y: -0.25, z: -1)
        case .connective: return OrganismVec3(x: 0, y: 0.35, z: -1)
        case .muscular: return OrganismVec3(x: 1, y: -0.2, z: 0)
        case .respiratory: return OrganismVec3(x: -1, y: -0.2, z: 0)
        case .immune: return OrganismVec3(x: 0, y: 0.7, z: 0.8)
        }
    }

    /// Places modules organ by organ: the modules of an organ form one cluster with room between them, and the
    /// organs are spread apart, pulled together only by the links between them.
    private static func placeAnatomicalOrgans(
        modules: [OrganismModule],
        organs: [String: OrganismOrganAnatomy],
        vessels: [OrganismModuleVessel],
        groups: [OrganismOrganGroup],
        buses: [OrganismMessageBus]
    ) -> [String: OrganismNodePlacement] {
        guard !modules.isEmpty else { return [:] }
        let moduleById = Dictionary(uniqueKeysWithValues: modules.map { ($0.id, $0) })

        // Every module in exactly one cluster; modules without an organ are clusters of their own.
        var clusters: [(id: String, moduleIds: [String])] = []
        var clustered = Set<String>()
        for group in groups.sorted(by: { $0.id < $1.id }) {
            let ids = group.moduleIds.filter { moduleById[$0] != nil && !clustered.contains($0) }.sorted()
            guard !ids.isEmpty else { continue }
            ids.forEach { clustered.insert($0) }
            clusters.append((group.id, ids))
        }
        for mod in modules where !clustered.contains(mod.id) { clusters.append(("organ:\(mod.id)", [mod.id])) }

        var clusterOfModule: [String: Int] = [:]
        for (idx, cluster) in clusters.enumerated() {
            for id in cluster.moduleIds { clusterOfModule[id] = idx }
        }

        // Link weights: imports and calls between modules, plus deliveries over a bus.
        var linkWeight: [String: Double] = [:]
        func addLink(_ a: String, _ b: String, _ weight: Double) {
            guard a != b else { return }
            let key = a < b ? "\(a)|\(b)" : "\(b)|\(a)"
            linkWeight[key, default: 0] += weight
        }
        for vessel in vessels { addLink(vessel.sourceModuleId, vessel.targetModuleId, 1.0) }
        for bus in buses {
            for delivery in bus.deliveries { addLink(delivery.sourceModuleId, delivery.targetModuleId, 0.5) }
        }

        // 1. Inside each organ.
        var locals: [[OrganismVec3]] = []
        var clusterRadii: [Double] = []
        for cluster in clusters {
            let radii = cluster.moduleIds.map { OrganismLayoutEngine.moduleRadius(loc: moduleById[$0]?.loc ?? 1) }
            let systems = cluster.moduleIds.map { organs[$0]?.system ?? .nervous }
            let placed = placeModulesInsideOrgan(ids: cluster.moduleIds, radii: radii, systems: systems, linkWeight: linkWeight)
            locals.append(placed)
            var reach = 0.0
            for (i, local) in placed.enumerated() { reach = max(reach, local.length + radii[i]) }
            clusterRadii.append(reach)
        }

        // 2. The organs among themselves.
        let centers = placeOrganCenters(
            clusters: clusters, clusterRadii: clusterRadii, clusterOfModule: clusterOfModule, linkWeight: linkWeight
        )

        var result: [String: OrganismNodePlacement] = [:]
        result.reserveCapacity(modules.count)
        for (c, cluster) in clusters.enumerated() {
            for (i, id) in cluster.moduleIds.enumerated() {
                result[id] = OrganismNodePlacement(
                    position: centers[c] + locals[c][i],
                    radius: OrganismLayoutEngine.moduleRadius(loc: moduleById[id]?.loc ?? 1)
                )
            }
        }
        return result
    }

    private static func placeModulesInsideOrgan(
        ids: [String],
        radii: [Double],
        systems: [OrganismPhysiologicalSystem],
        linkWeight: [String: Double]
    ) -> [OrganismVec3] {
        let n = ids.count
        if n == 1 { return [.zero] }

        // The cluster is as wide as its modules need with their clearance.
        var volume = 0.0
        for r in radii { volume += pow(r + moduleClearance * 0.5, 3) }
        let spread = pow(volume, 1.0 / 3.0) * 1.15

        var targets: [OrganismVec3] = []
        var positions: [OrganismVec3] = []
        for i in 0..<n {
            let direction = systemDirection(systems[i])
            let target = direction.lengthSquared > 1e-9 ? direction.normalized * (spread * 0.62) : .zero
            targets.append(target)
            // Start near the target, on a deterministic spiral so equal targets do not coincide.
            let u = (Double(i) + 0.5) / Double(n)
            let y = 1.0 - 2.0 * u
            let rXY = sqrt(max(0.0, 1.0 - y * y))
            let theta = Double(i) * goldenAngle
            let jitter = OrganismVec3(x: rXY * cos(theta), y: y, z: rXY * sin(theta)) * (spread * 0.45)
            positions.append(target + jitter)
        }

        var springs: [(a: Int, b: Int, strength: Double)] = []
        for i in 0..<n {
            for j in (i + 1)..<n {
                let key = ids[i] < ids[j] ? "\(ids[i])|\(ids[j])" : "\(ids[j])|\(ids[i])"
                if let weight = linkWeight[key] { springs.append((i, j, min(1.0, 0.35 + log2(1.0 + weight) * 0.2))) }
            }
        }

        let iterations = 70
        for iter in 0..<iterations {
            let cooling = 1.0 - Double(iter) / Double(iterations) * 0.8
            var forces = Array(repeating: OrganismVec3.zero, count: n)
            for i in 0..<n {
                for j in (i + 1)..<n {
                    let delta = positions[j] - positions[i]
                    let dist = delta.length
                    let minDist = radii[i] + radii[j] + moduleClearance
                    guard dist < minDist * 1.25 else { continue }
                    let dir = dist > 1e-6 ? delta * (1.0 / dist) : deterministicDirection(seed: "in-\(ids[i])-\(ids[j])")
                    let push = dir * ((minDist * 1.25 - dist) * (dist < minDist ? 0.9 : 0.25))
                    forces[i] = forces[i] - push
                    forces[j] = forces[j] + push
                }
            }
            for spring in springs {
                let delta = positions[spring.b] - positions[spring.a]
                let dist = delta.length
                let ideal = radii[spring.a] + radii[spring.b] + moduleClearance * 1.3
                guard dist > ideal, dist > 1e-6 else { continue }
                let pull = delta * (((dist - ideal) / dist) * 0.08 * spring.strength)
                forces[spring.a] = forces[spring.a] + pull
                forces[spring.b] = forces[spring.b] - pull
            }
            for i in 0..<n { forces[i] = forces[i] + (targets[i] - positions[i]) * 0.10 }
            let stepLimit = max(1.0, spread * 0.22) * cooling
            for i in 0..<n {
                let len = forces[i].length
                positions[i] = positions[i] + (len > stepLimit ? forces[i] * (stepLimit / len) : forces[i])
            }
        }
        separate(&positions, radii: radii, clearance: moduleClearance, seed: "organ")

        let middle = centroid(of: positions)
        return positions.map { $0 - middle }
    }

    private static func placeOrganCenters(
        clusters: [(id: String, moduleIds: [String])],
        clusterRadii: [Double],
        clusterOfModule: [String: Int],
        linkWeight: [String: Double]
    ) -> [OrganismVec3] {
        let n = clusters.count
        if n == 1 { return [.zero] }

        var clusterLinks: [String: Double] = [:]
        var degree = Array(repeating: 0.0, count: n)
        for (key, weight) in linkWeight {
            let parts = key.split(separator: "|", maxSplits: 1).map(String.init)
            guard parts.count == 2, let a = clusterOfModule[parts[0]], let b = clusterOfModule[parts[1]], a != b else { continue }
            clusterLinks[a < b ? "\(a)|\(b)" : "\(b)|\(a)", default: 0] += weight
            degree[a] += weight
            degree[b] += weight
        }

        var volume = 0.0
        for r in clusterRadii { volume += pow(r + organClearance * 0.5, 3) }
        let bodyRadius = pow(volume, 1.0 / 3.0) * 1.2

        // The most connected organs start in the middle, the loosely connected ones on the outside.
        let order = (0..<n).sorted { lhs, rhs in
            degree[lhs] != degree[rhs] ? degree[lhs] > degree[rhs] : clusters[lhs].id < clusters[rhs].id
        }
        var positions = Array(repeating: OrganismVec3.zero, count: n)
        for (rank, idx) in order.enumerated() {
            let u = (Double(rank) + 0.5) / Double(n)
            let radial = bodyRadius * pow(u, 1.0 / 3.0)
            let y = 1.0 - 2.0 * ((Double(rank) * 0.618033988749895).truncatingRemainder(dividingBy: 1.0))
            let rXY = sqrt(max(0.0, 1.0 - y * y))
            let theta = Double(rank) * goldenAngle
            positions[idx] = OrganismVec3(x: radial * rXY * cos(theta), y: radial * y * 1.1, z: radial * rXY * sin(theta) * 0.7)
        }

        let springs: [(a: Int, b: Int, strength: Double)] = clusterLinks.keys.sorted().compactMap { key in
            let parts = key.split(separator: "|").compactMap { Int($0) }
            guard parts.count == 2, let weight = clusterLinks[key] else { return nil }
            return (parts[0], parts[1], min(1.0, 0.25 + log2(1.0 + weight) * 0.15))
        }

        let iterations = 110
        for iter in 0..<iterations {
            let cooling = 1.0 - Double(iter) / Double(iterations) * 0.85
            var forces = Array(repeating: OrganismVec3.zero, count: n)
            for i in 0..<n {
                for j in (i + 1)..<n {
                    let delta = positions[j] - positions[i]
                    let dist = delta.length
                    let minDist = clusterRadii[i] + clusterRadii[j] + organClearance
                    guard dist < minDist * 1.3 else { continue }
                    let dir = dist > 1e-6 ? delta * (1.0 / dist) : deterministicDirection(seed: "org-\(clusters[i].id)-\(clusters[j].id)")
                    let push = dir * ((minDist * 1.3 - dist) * (dist < minDist ? 0.8 : 0.2))
                    forces[i] = forces[i] - push
                    forces[j] = forces[j] + push
                }
            }
            for spring in springs {
                let delta = positions[spring.b] - positions[spring.a]
                let dist = delta.length
                let ideal = clusterRadii[spring.a] + clusterRadii[spring.b] + organClearance * 1.4
                guard dist > ideal, dist > 1e-6 else { continue }
                let pull = delta * (((dist - ideal) / dist) * 0.05 * spring.strength)
                forces[spring.a] = forces[spring.a] + pull
                forces[spring.b] = forces[spring.b] - pull
            }
            // A gentle pull to the middle keeps the body compact; depth is pulled harder, so the body reads from the front.
            for i in 0..<n {
                forces[i] = forces[i] - OrganismVec3(x: positions[i].x * 0.012, y: positions[i].y * 0.010, z: positions[i].z * 0.030)
            }
            let stepLimit = max(2.0, bodyRadius * 0.12) * cooling
            for i in 0..<n {
                let len = forces[i].length
                positions[i] = positions[i] + (len > stepLimit ? forces[i] * (stepLimit / len) : forces[i])
            }
        }
        separate(&positions, radii: clusterRadii, clearance: organClearance, seed: "body")

        let middle = centroid(of: positions)
        return positions.map { $0 - middle }
    }

    /// Pushes spheres apart until no two are closer than their radii plus `clearance`.
    private static func separate(_ positions: inout [OrganismVec3], radii: [Double], clearance: Double, seed: String) {
        let n = positions.count
        for _ in 0..<80 {
            var moved = false
            for i in 0..<n {
                for j in (i + 1)..<n {
                    let delta = positions[j] - positions[i]
                    let dist = delta.length
                    let minDist = radii[i] + radii[j] + clearance
                    if dist < minDist - 1e-6 {
                        let dir = dist > 1e-6 ? delta * (1.0 / dist) : deterministicDirection(seed: "\(seed)-\(i)-\(j)")
                        let push = dir * ((minDist - dist) * 0.52)
                        positions[i] = positions[i] - push
                        positions[j] = positions[j] + push
                        moved = true
                    }
                }
            }
            if !moved { break }
        }
    }

    // MARK: - Spine Axis & Body Envelope Computation

    private static func computeSpineAxis(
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
        let minZ = placements.map { $0.position.z }.min() ?? -4.0

        let skeletalPlacements = modulePositions.keys.sorted().compactMap { id -> OrganismNodePlacement? in
            guard organs[id]?.system == .skeletal else { return nil }
            return modulePositions[id]
        }

        let dorsalZ: Double
        let spineX: Double
        if !skeletalPlacements.isEmpty {
            let avgSkelZ = skeletalPlacements.map(\.position.z).reduce(0.0, +) / Double(skeletalPlacements.count)
            dorsalZ = min(-2.5, avgSkelZ)
            spineX = skeletalPlacements.map(\.position.x).reduce(0.0, +) / Double(skeletalPlacements.count)
        } else {
            dorsalZ = min(-3.5, minZ - 3.0)
            spineX = centroid(of: placements.map(\.position)).x
        }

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
            axis.append(OrganismVec3(x: spineX, y: y, z: dorsalZ - abs(sin(t * .pi)) * 1.1 + curve * 0.35))
        }
        return axis
    }

    private static func computeBodyBounds(
        modulePositions: [String: OrganismNodePlacement],
        spineAxis: [OrganismVec3]
    ) -> OrganismBodyEnvelope {
        guard !modulePositions.isEmpty else {
            return OrganismBodyEnvelope(center: .zero, radii: OrganismVec3(x: 8, y: 12, z: 6))
        }

        var minX = Double.infinity
        var maxX = -Double.infinity
        var minY = Double.infinity
        var maxY = -Double.infinity
        var minZ = Double.infinity
        var maxZ = -Double.infinity
        var radiusSum = 0.0

        for placement in modulePositions.values {
            let p = placement.position
            let r = placement.radius
            radiusSum += r
            minX = min(minX, p.x - r)
            maxX = max(maxX, p.x + r)
            minY = min(minY, p.y - r)
            maxY = max(maxY, p.y + r)
            minZ = min(minZ, p.z - r)
            maxZ = max(maxZ, p.z + r)
        }
        for sp in spineAxis {
            minX = min(minX, sp.x - 1.2)
            maxX = max(maxX, sp.x + 1.2)
            minY = min(minY, sp.y - 1.2)
            maxY = max(maxY, sp.y + 1.2)
            minZ = min(minZ, sp.z - 1.2)
            maxZ = max(maxZ, sp.z + 1.2)
        }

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

    // MARK: - File Cell & Function Organelle Packing

    private static func packFiles(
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
            let y = 1.0 - 2.0 * u
            let rXY = sqrt(max(0.0, 1.0 - y * y))
            let theta = Double(i) * goldenAngle
            locals.append(OrganismVec3(x: radial * rXY * cos(theta), y: radial * y, z: radial * rXY * sin(theta)))
        }

        relaxInsideSphere(locals: &locals, radii: radii, containerRadius: innerRadius, iterations: 30, anchors: nil, gap: cellGap)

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

    private static func packFunctions(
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

        let groupCount = sortedGroupKeys.count
        var groupAnchors: [OrganismVec3] = []
        if groupCount == 1 {
            groupAnchors.append(.zero)
        } else {
            let dist = innerRadius * 0.46
            for g in 0..<groupCount {
                let u = (Double(g) + 0.5) / Double(groupCount)
                let y = 1.0 - 2.0 * u
                let rXY = sqrt(max(0.0, 1.0 - y * y))
                let theta = Double(g) * goldenAngle
                groupAnchors.append(OrganismVec3(x: dist * rXY * cos(theta), y: dist * y, z: dist * rXY * sin(theta)))
            }
        }

        var locals: [OrganismVec3] = []
        var anchors: [OrganismVec3] = []
        var seenInGroup = Array(repeating: 0, count: groupCount)
        var sizeOfGroup = Array(repeating: 0, count: groupCount)
        for gIdx in groupIndexForFn { sizeOfGroup[gIdx] += 1 }

        for i in 0..<count {
            let gIdx = groupIndexForFn[i]
            let mIdx = seenInGroup[gIdx]
            seenInGroup[gIdx] += 1
            let gSize = max(1, sizeOfGroup[gIdx])
            let anchor = groupAnchors[gIdx]
            anchors.append(anchor)

            let u = (Double(mIdx) + 0.5) / Double(gSize)
            let spread = innerRadius * 0.28 * pow(u, 1.0 / 3.0)
            let y = 1.0 - 2.0 * u
            let rXY = sqrt(max(0.0, 1.0 - y * y))
            let theta = Double(mIdx) * goldenAngle
            let raw = anchor + OrganismVec3(x: spread * rXY * cos(theta), y: spread * y, z: spread * rXY * sin(theta))
            locals.append(clampInsideSphere(raw, maxDistance: max(0.0, innerRadius - radii[i])))
        }

        relaxInsideSphere(locals: &locals, radii: radii, containerRadius: innerRadius, iterations: 26, anchors: anchors, gap: cellGap)

        var result: [String: OrganismNodePlacement] = [:]
        result.reserveCapacity(count)
        for i in 0..<count {
            result[ordered[i].id] = OrganismNodePlacement(
                position: filePlacement.position + locals[i],
                radius: radii[i]
            )
        }
        return result
    }

    private static func relaxInsideSphere(
        locals: inout [OrganismVec3],
        radii: [Double],
        containerRadius: Double,
        iterations: Int,
        anchors: [OrganismVec3]?,
        gap: Double
    ) {
        let n = locals.count
        guard n > 1 else { return }
        for _ in 0..<iterations {
            for i in 0..<n {
                for j in (i + 1)..<n {
                    let delta = locals[j] - locals[i]
                    let dist = delta.length
                    let minDist = (radii[i] + radii[j]) * gap
                    if dist < minDist {
                        let dir = dist > 1e-6 ? delta * (1.0 / dist) : deterministicDirection(seed: "pack-\(i)-\(j)")
                        let push = dir * ((minDist - dist) * 0.50)
                        locals[i] = locals[i] - push
                        locals[j] = locals[j] + push
                    }
                }
            }
            for i in 0..<n {
                if let anchors {
                    locals[i] = locals[i] + (anchors[i] - locals[i]) * 0.08
                }
                let maxOff = max(0.0, containerRadius - radii[i])
                locals[i] = clampInsideSphere(locals[i], maxDistance: maxOff)
            }
        }
    }

    private static func findFreeSlotInsideSphere(
        anchor: OrganismVec3,
        containerCenter: OrganismVec3,
        containerRadius: Double,
        preferredRadius: Double,
        minRadius: Double,
        occupied: [OrganismNodePlacement],
        seedKey: String
    ) -> OrganismNodePlacement {
        let clampedPref = min(containerRadius * 0.44, max(minRadius, preferredRadius))
        let candidates = [clampedPref, max(minRadius, clampedPref * 0.65), minRadius]
        let seedPhase = deterministicUnitFloat(for: seedKey) * 2.0 * .pi

        for radius in candidates {
            let maxOffset = max(0.0, containerRadius - radius)
            let clampedAnchor = containerCenter + clampInsideSphere(anchor - containerCenter, maxDistance: maxOffset)
            func isFree(_ pos: OrganismVec3) -> Bool {
                guard pos.distance(to: containerCenter) <= maxOffset + 1e-9 else { return false }
                return occupied.allSatisfy { pos.distance(to: $0.position) >= radius + $0.radius }
            }
            if isFree(clampedAnchor) {
                return OrganismNodePlacement(position: clampedAnchor, radius: radius)
            }
            let step = max(radius * 0.5, containerRadius * 0.10)
            var shell = step
            while shell <= containerRadius * 2.0 {
                for k in 0..<24 {
                    let u = (Double(k) + 0.5) / 24.0
                    let y = 1.0 - 2.0 * u
                    let rXY = sqrt(max(0.0, 1.0 - y * y))
                    let theta = Double(k) * goldenAngle + seedPhase
                    let pos = clampedAnchor + OrganismVec3(x: shell * rXY * cos(theta), y: shell * y, z: shell * rXY * sin(theta))
                    if isFree(pos) {
                        return OrganismNodePlacement(position: pos, radius: radius)
                    }
                }
                shell += step
            }
        }
        return OrganismNodePlacement(position: containerCenter, radius: minRadius)
    }

    // MARK: - Camera & Math Helpers

    private static func computeAnatomicalCamera(bodyBounds: OrganismBodyEnvelope) -> OrganismCameraState {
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

    private static func centroid(of points: [OrganismVec3]) -> OrganismVec3 {
        guard !points.isEmpty else { return .zero }
        var sum = OrganismVec3.zero
        for p in points { sum = sum + p }
        return sum * (1.0 / Double(points.count))
    }

    private static func clampInsideSphere(_ vec: OrganismVec3, maxDistance: Double) -> OrganismVec3 {
        let len = vec.length
        guard len > maxDistance, len > 1e-12 else { return vec }
        return vec * (maxDistance / len)
    }

    private static func deterministicUnitFloat(for key: String) -> Double {
        var hash: UInt64 = 14_695_981_039_346_656_037
        for byte in key.utf8 {
            hash ^= UInt64(byte)
            hash &*= 1_099_511_628_211
        }
        return Double(hash % 1_000_000) / 1_000_000.0
    }

    private static func deterministicDirection(seed: String) -> OrganismVec3 {
        let u = deterministicUnitFloat(for: seed + ":u")
        let v = deterministicUnitFloat(for: seed + ":v")
        let y = 1.0 - 2.0 * u
        let rXY = sqrt(max(0.0, 1.0 - y * y))
        let theta = v * 2.0 * .pi
        return OrganismVec3(x: rXY * cos(theta), y: y, z: rXY * sin(theta)).normalized
    }
}
