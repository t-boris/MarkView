import Foundation

/// Anatomical Body Plan 3D layout engine, external-exchange boundary placement,
/// live carry-forward layout, and anatomy-preserving folder scope filtering (DEC-013, DEC-014).
public enum OrganismAnatomyLayout {
    /// Free space no two modules ever lose, whatever organ they belong to.
    private static let hardClearance = 3.0

    // MARK: - Anatomical Body Layout

    /// Computes a deterministic, collision-free 3D anatomical body-plan layout for `model` and `anatomy`,
    /// returning the spatial layout snapshot, dorsal `spineAxis` spline, and translucent `bodyBounds` envelope.
    public static func computeLayout(
        model: OrganismProgramModel,
        anatomy: OrganismAnatomy
    ) -> (layout: OrganismLayoutSnapshot, spineAxis: [OrganismVec3], bodyBounds: OrganismBodyEnvelope) {
        let placed = OrganismOrganPlacement.placementsWithFiles(
            modules: model.modules.sorted { $0.id < $1.id },
            files: model.files.sorted { $0.id < $1.id },
            organs: anatomy.organs,
            vessels: model.moduleVessels,
            groups: anatomy.organGroups ?? [],
            buses: anatomy.messageBuses ?? []
        )
        let modulePositions = placed.modulePositions
        let filePositions = packedFiles(of: model, inside: modulePositions, splitFilePositions: placed.splitFilePositions)
        let functionPositions = packedFunctions(of: model, inside: filePositions)

        let spineAxis = OrganismBodyShape.spineAxis(modulePositions: modulePositions, organs: anatomy.organs)
        let bodyBounds = OrganismBodyShape.bounds(
            modulePositions: modulePositions,
            spineAxis: spineAxis,
            extraPlacements: placed.extraPlacements
        )

        let layout = snapshot(
            of: model,
            placements: .init(modules: modulePositions, files: filePositions, functions: functionPositions),
            camera: OrganismBodyShape.camera(framing: bodyBounds)
        )
        return (layout: layout, spineAxis: spineAxis, bodyBounds: bodyBounds)
    }

    private static func packedFiles(
        of model: OrganismProgramModel,
        inside modulePositions: [String: OrganismNodePlacement],
        splitFilePositions: [String: OrganismNodePlacement]
    ) -> [String: OrganismNodePlacement] {
        let filesByModule = Dictionary(grouping: model.files, by: \.moduleId)
        var positions = splitFilePositions
        for mod in model.modules.sorted(by: { $0.id < $1.id }) {
            guard let modPlacement = modulePositions[mod.id] else { continue }
            let files = (filesByModule[mod.id] ?? [])
                .filter { positions[$0.id] == nil }
                .sorted { $0.id < $1.id }
            guard !files.isEmpty else { continue }
            positions.merge(OrganismCellPacking.packFiles(files, inside: modPlacement)) { _, packed in packed }
        }
        return positions
    }

    private static func packedFunctions(
        of model: OrganismProgramModel,
        inside filePositions: [String: OrganismNodePlacement]
    ) -> [String: OrganismNodePlacement] {
        let functionsByFile = Dictionary(grouping: model.functions, by: \.fileId)
        var positions: [String: OrganismNodePlacement] = [:]
        for file in model.files.sorted(by: { $0.id < $1.id }) {
            guard let filePlacement = filePositions[file.id] else { continue }
            let functions = (functionsByFile[file.id] ?? []).sorted { $0.id < $1.id }
            positions.merge(OrganismCellPacking.packFunctions(functions, inside: filePlacement)) { _, packed in packed }
        }
        return positions
    }

    /// The layout snapshot of `model` with these coordinates, stamped now.
    static func snapshot(
        of model: OrganismProgramModel,
        placements: OrganismLayoutSnapshot.Placements,
        camera: OrganismCameraState
    ) -> OrganismLayoutSnapshot {
        OrganismLayoutSnapshot(
            origin: OrganismSnapshotOrigin(
                snapshotId: model.snapshotId,
                sourceKind: model.sourceKind,
                gitRevision: model.gitRevision,
                analyzerVersion: model.analyzerVersion
            ),
            placements: placements,
            camera: camera
        )
    }

    /// Computes the anatomical 3D layout AND returns an updated `OrganismAnatomy` with finalized
    /// `spineAxis`, `bodyBounds`, and externally placed `externalExchanges`.
    public static func layoutAnatomy(
        model: OrganismProgramModel,
        anatomy: OrganismAnatomy
    ) -> (anatomy: OrganismAnatomy, layout: OrganismLayoutSnapshot) {
        let computed = computeLayout(model: model, anatomy: anatomy)
        var updated = anatomy
        settle(
            &updated,
            layout: computed.layout,
            spineAxis: computed.spineAxis,
            bodyBounds: computed.bodyBounds,
            files: model.files
        )
        return (anatomy: updated, layout: computed.layout)
    }

    /// Writes into `anatomy` everything that follows from module positions: the spine, the body envelope, the places
    /// of external exchanges, the measured organs and the places of message buses.
    public static func settle(
        _ anatomy: inout OrganismAnatomy,
        layout: OrganismLayoutSnapshot,
        spineAxis: [OrganismVec3],
        bodyBounds: OrganismBodyEnvelope,
        files: [OrganismFile] = []
    ) {
        anatomy.spineAxis = spineAxis
        anatomy.bodyBounds = bodyBounds
        anatomy.externalExchanges = placeExternalExchanges(
            anatomy.externalExchanges,
            modulePositions: layout.modulePositions,
            bodyBounds: bodyBounds
        )
        if let groups = anatomy.organGroups {
            anatomy.organGroups = OrganismOrganGrouping.measure(
                groups,
                modulePositions: layout.modulePositions,
                filePositions: layout.filePositions,
                files: files
            )
        }
        if let buses = anatomy.messageBuses {
            anatomy.messageBuses = placeMessageBuses(buses, modulePositions: layout.modulePositions)
        }
    }

    // MARK: - Message Buses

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
            let anchor = OrganismGeometry.centroid(of: (members.isEmpty ? occupied : members).map(\.position))
            let radius = busRadius(subjectCount: bus.subjects.count)
            let position = OrganismGeometry.nearestFreePoint(
                to: anchor, radius: radius, occupied: occupied, clearance: hardClearance, seed: bus.id
            )
            placed.position = position
            occupied.append(OrganismNodePlacement(position: position, radius: radius))
            return placed
        }
    }
}
