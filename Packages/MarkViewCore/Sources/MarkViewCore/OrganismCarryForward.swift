
/// Keeps a saved layout in place while the model changes.
extension OrganismAnatomyLayout {
    /// How new children of one kind (files in modules, functions in files) join parents that keep their places.
    private struct ChildKind<Child> {
        var id: KeyPath<Child, String>
        var parentId: KeyPath<Child, String>
        /// Whether a parent that holds no placed child may be packed afresh.
        var mayPack: (_ parentId: String) -> Bool
        var pack: ([Child], _ parent: OrganismNodePlacement) -> [String: OrganismNodePlacement]
        /// The place of one more child beside those already there.
        var slot: (_ childId: String, _ parent: OrganismNodePlacement, _ occupied: [OrganismNodePlacement]) -> OrganismNodePlacement
    }

    /// Carries forward saved camera and coordinates from `previousLayout` onto `newModel`,
    /// placing any newly added organ into its anatomical zone without moving existing organs.
    public static func carryForwardAnatomicalLayout(
        newModel: OrganismProgramModel,
        newAnatomy: OrganismAnatomy,
        previousLayout: OrganismLayoutSnapshot,
        previousModel: OrganismProgramModel
    ) -> (layout: OrganismLayoutSnapshot, spineAxis: [OrganismVec3], bodyBounds: OrganismBodyEnvelope) {
        let modulePositions = carriedModulePositions(model: newModel, anatomy: newAnatomy, saved: previousLayout.modulePositions)
        let existingModuleIds = Set(newModel.modules.map(\.id).filter { previousLayout.modulePositions[$0] != nil })

        // Preserve existing file positions and pack/slot new files inside their organs.
        let filePositions = carriedChildren(
            newModel.files.sorted { $0.id < $1.id },
            saved: previousLayout.filePositions,
            parents: modulePositions,
            kind: fileKind(existingModuleIds: existingModuleIds)
        )
        // Preserve existing function positions and pack/slot new functions inside their files.
        let functionPositions = carriedChildren(
            newModel.functions.sorted { $0.id < $1.id },
            saved: previousLayout.functionPositions,
            parents: filePositions,
            kind: functionKind
        )

        let spineAxis = OrganismBodyShape.spineAxis(modulePositions: modulePositions, organs: newAnatomy.organs)
        let bodyBounds = OrganismBodyShape.bounds(modulePositions: modulePositions, spineAxis: spineAxis)
        let camera = previousModel.modules.isEmpty
            ? OrganismBodyShape.camera(framing: bodyBounds)
            : previousLayout.camera

        let layout = snapshot(
            of: newModel,
            placements: .init(modules: modulePositions, files: filePositions, functions: functionPositions),
            camera: camera
        )
        return (layout: layout, spineAxis: spineAxis, bodyBounds: bodyBounds)
    }

    private static func carriedModulePositions(
        model: OrganismProgramModel,
        anatomy: OrganismAnatomy,
        saved: [String: OrganismNodePlacement]
    ) -> [String: OrganismNodePlacement] {
        var positions: [String: OrganismNodePlacement] = [:]
        var newModules: [OrganismModule] = []
        for mod in model.modules.sorted(by: { $0.id < $1.id }) {
            if let kept = saved[mod.id] {
                positions[mod.id] = kept
            } else {
                newModules.append(mod)
            }
        }

        guard !newModules.isEmpty else { return positions }
        guard !positions.isEmpty else {
            return OrganismOrganPlacement.placements(
                modules: model.modules.sorted { $0.id < $1.id },
                organs: anatomy.organs,
                vessels: model.moduleVessels,
                groups: anatomy.organGroups ?? [],
                buses: anatomy.messageBuses ?? []
            )
        }
        addModules(newModules, to: &positions, anatomy: anatomy)
        return positions
    }

    /// Places each new module beside the placed modules of its organ, or outside the body when it starts a new organ.
    private static func addModules(
        _ newModules: [OrganismModule],
        to positions: inout [String: OrganismNodePlacement],
        anatomy: OrganismAnatomy
    ) {
        let referenceBounds = OrganismBodyShape.bounds(
            modulePositions: positions,
            spineAxis: OrganismBodyShape.spineAxis(modulePositions: positions, organs: anatomy.organs)
        )
        var membersByGroup: [String: [String]] = [:]
        for group in anatomy.organGroups ?? [] where group.id != OrganismOrganGrouping.unassignedID {
            membersByGroup[group.id] = group.moduleIds
        }
        for mod in newModules {
            // A new module joins its organ: next to the organ's modules that are already placed.
            let siblings = (anatomy.organs[mod.id]?.groupId).flatMap { membersByGroup[$0] } ?? []
            let placedSiblings = siblings.compactMap { positions[$0] }
            let radius = OrganismLayoutEngine.moduleRadius(loc: mod.loc)
            let anchor: OrganismVec3
            let clearance: Double
            if placedSiblings.isEmpty {
                // A new organ starts outside the body, where there is room for it to grow.
                anchor = pointOutside(referenceBounds, towards: mod.id, radius: radius)
                clearance = OrganismOrganPlacement.organClearance
            } else {
                anchor = OrganismGeometry.centroid(of: placedSiblings.map(\.position))
                clearance = OrganismOrganPlacement.moduleClearance
            }
            let occupied = positions.keys.sorted().compactMap { positions[$0] }
            let position = OrganismGeometry.nearestFreePoint(
                to: anchor, radius: radius, occupied: occupied, clearance: clearance, seed: mod.id
            )
            positions[mod.id] = OrganismNodePlacement(position: position, radius: radius)
        }
    }

    private static func pointOutside(_ bounds: OrganismBodyEnvelope, towards seed: String, radius: Double) -> OrganismVec3 {
        let direction = OrganismGeometry.deterministicDirection(seed: seed)
        let clearance = OrganismOrganPlacement.organClearance
        return bounds.center + OrganismVec3(
            x: direction.x * (bounds.radii.x + radius + clearance),
            y: direction.y * (bounds.radii.y + radius + clearance),
            z: direction.z * (bounds.radii.z + radius + clearance)
        )
    }

    private static func fileKind(existingModuleIds: Set<String>) -> ChildKind<OrganismFile> {
        ChildKind(
            id: \.id,
            parentId: \.moduleId,
            mayPack: { !existingModuleIds.contains($0) },
            pack: { OrganismCellPacking.packFiles($0, inside: $1) },
            slot: { fileId, module, occupied in
                OrganismCellPacking.freeSlot(
                    inside: OrganismNodePlacement(position: module.position, radius: module.radius * 0.88),
                    request: .init(
                        preferredRadius: min(module.radius * 0.34, max(0.20, module.radius * 0.25)),
                        minRadius: 0.14,
                        seed: fileId
                    ),
                    occupied: occupied
                )
            }
        )
    }

    private static var functionKind: ChildKind<OrganismFunction> {
        ChildKind(
            id: \.id,
            parentId: \.fileId,
            mayPack: { _ in true },
            pack: { OrganismCellPacking.packFunctions($0, inside: $1) },
            slot: { functionId, file, occupied in
                OrganismCellPacking.freeSlot(
                    inside: OrganismNodePlacement(position: file.position, radius: file.radius * 0.90),
                    request: .init(
                        preferredRadius: max(0.05, file.radius * 0.22),
                        minRadius: max(0.03, file.radius * 0.08),
                        seed: functionId
                    ),
                    occupied: occupied
                )
            }
        )
    }

    /// Saved places for the children that had one; the others are packed or slotted into their parent.
    /// `children` come sorted by id.
    private static func carriedChildren<Child>(
        _ children: [Child],
        saved: [String: OrganismNodePlacement],
        parents: [String: OrganismNodePlacement],
        kind: ChildKind<Child>
    ) -> [String: OrganismNodePlacement] {
        var positions: [String: OrganismNodePlacement] = [:]
        var newByParent: [String: [Child]] = [:]
        var existingByParent: [String: [OrganismNodePlacement]] = [:]

        for child in children {
            let id = child[keyPath: kind.id]
            if let kept = saved[id] {
                positions[id] = kept
                existingByParent[child[keyPath: kind.parentId], default: []].append(kept)
            } else {
                newByParent[child[keyPath: kind.parentId], default: []].append(child)
            }
        }

        for parentId in newByParent.keys.sorted() {
            guard let parent = parents[parentId], let pending = newByParent[parentId] else { continue }
            var occupied = existingByParent[parentId] ?? []
            if occupied.isEmpty && kind.mayPack(parentId) {
                positions.merge(kind.pack(pending, parent)) { _, packed in packed }
                continue
            }
            for child in pending {
                let id = child[keyPath: kind.id]
                let placed = kind.slot(id, parent, occupied)
                positions[id] = placed
                occupied.append(placed)
            }
        }
        return positions
    }
}
