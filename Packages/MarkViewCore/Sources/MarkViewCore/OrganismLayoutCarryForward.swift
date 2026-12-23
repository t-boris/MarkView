import Foundation

/// Cross-revision carry-forward of saved positions.
extension OrganismLayoutEngine {

    /// Carries forward saved 3D coordinates and camera from `previousLayout` onto `newModel` (REQ-003).
    /// - Existing matched modules, files, and functions retain their exact saved coordinates.
    /// - Unambiguous 1-to-1 Git renames/moves preserve positions; ambiguous matches appear as removal + addition.
    /// - New elements are placed in collision-free slots without moving any existing element.
    public static func carryForwardLayout(
        newModel: OrganismProgramModel,
        previousLayout: OrganismLayoutSnapshot,
        previousModel: OrganismProgramModel,
        gitRenames: [String: String] = [:]
    ) -> OrganismLayoutSnapshot {
        let carry = CarryForward(
            newModel: newModel,
            previousLayout: previousLayout,
            newToOldPath: sanitizeRenames(gitRenames: gitRenames, previousModel: previousModel, newModel: newModel)
        )
        let modules = carry.modulePositions(previousModel: previousModel)
        let filePositions = carry.filePositions(in: modules.positions, carriedModuleIds: modules.carriedIds)
        let functionPositions = carry.functionPositions(in: filePositions)

        return OrganismLayoutSnapshot(
            origin: OrganismSnapshotOrigin(
                snapshotId: newModel.snapshotId, sourceKind: newModel.sourceKind,
                gitRevision: newModel.gitRevision, analyzerVersion: newModel.analyzerVersion
            ),
            placements: .init(modules: modules.positions, files: filePositions, functions: functionPositions),
            camera: previousLayout.camera
        )
    }

    private struct CarryForward {
        let newModel: OrganismProgramModel
        let previousLayout: OrganismLayoutSnapshot
        let newToOldPath: [String: String]

        // MARK: Modules

        /// Positions of all new modules, and which of them kept a saved one.
        func modulePositions(previousModel: OrganismProgramModel)
            -> (positions: [String: OrganismNodePlacement], carriedIds: Set<String>) {
            let newModuleIds = Set(newModel.modules.map(\.id))
            let vanishedModuleIds = Set(previousModel.modules.map(\.id)).subtracting(newModuleIds)
            // Identify unambiguous 1-to-1 module folder moves via renamed files.
            let moves = detectUnambiguousModuleMoves(
                newModel: newModel,
                vanishedModuleIds: vanishedModuleIds,
                newToOldFilePath: newToOldPath
            )

            var positions: [String: OrganismNodePlacement] = [:]
            var added: [OrganismModule] = []
            for module in newModel.modules.sorted(by: { $0.id < $1.id }) {
                if let saved = previousLayout.modulePositions[module.id]
                    ?? moves[module.id].flatMap({ previousLayout.modulePositions[$0] }) {
                    positions[module.id] = saved
                } else {
                    added.append(module)
                }
            }
            let carriedIds = Set(positions.keys)
            place(added, into: &positions)
            return (positions, carriedIds)
        }

        /// Places truly new modules near the modules they depend on without moving existing modules.
        private func place(_ added: [OrganismModule], into positions: inout [String: OrganismNodePlacement]) {
            guard !added.isEmpty else { return }
            if positions.isEmpty {
                positions = layoutModules(modules: added, vessels: newModel.moduleVessels)
                return
            }
            for module in added {
                positions[module.id] = placeNewModule(
                    module,
                    vessels: newModel.moduleVessels,
                    allNewModules: newModel.modules,
                    placedModules: positions
                )
            }
        }

        // MARK: Files

        func filePositions(in modulePositions: [String: OrganismNodePlacement],
                           carriedModuleIds: Set<String>) -> [String: OrganismNodePlacement] {
            var positions: [String: OrganismNodePlacement] = [:]
            var addedByModule: [String: [OrganismFile]] = [:]
            var carriedByModule: [String: [OrganismNodePlacement]] = [:]

            for file in newModel.files.sorted(by: { $0.id < $1.id }) {
                if let saved = previousLayout.filePositions[file.id]
                    ?? newToOldPath[file.filePath].flatMap({ previousLayout.filePositions["file:\($0)"] }) {
                    positions[file.id] = saved
                    carriedByModule[file.moduleId, default: []].append(saved)
                } else {
                    addedByModule[file.moduleId, default: []].append(file)
                }
            }

            for modId in addedByModule.keys.sorted() {
                guard let modPlacement = modulePositions[modId],
                      let pending = addedByModule[modId], !pending.isEmpty else { continue }
                let occupied = carriedByModule[modId] ?? []
                if occupied.isEmpty && !carriedModuleIds.contains(modId) {
                    let packed = packFiles(pending.sorted { $0.id < $1.id }, inside: modPlacement)
                    positions.merge(packed) { _, new in new }
                } else {
                    place(pending, in: modPlacement, beside: occupied, into: &positions)
                }
            }
            return positions
        }

        private func place(_ files: [OrganismFile], in module: OrganismNodePlacement,
                           beside carried: [OrganismNodePlacement], into positions: inout [String: OrganismNodePlacement]) {
            var occupied = carried
            let preferredRadius = preferredNewChildRadius(
                containerRadius: module.radius,
                existingChildren: occupied,
                defaultFraction: 0.30,
                minRadius: 0.22
            )
            let container = OrganismNodePlacement(position: module.position, radius: module.radius * 0.90)
            for file in files.sorted(by: { $0.id < $1.id }) {
                let weight = 0.75 + 0.25 * min(1.8, log2(1.0 + Double(max(file.loc, 1)) / 20.0) / 3.0)
                let targetRadius = min(module.radius * 0.42, max(0.22, preferredRadius * weight))
                let placed = findFreeSlot(
                    in: container,
                    near: module.position,
                    size: SlotSize(preferred: targetRadius, minimum: 0.16),
                    avoiding: occupied,
                    seedKey: file.id
                )
                positions[file.id] = placed
                occupied.append(placed)
            }
        }

        // MARK: Functions

        /// A function already in its file, with the type whose new methods should gather around it.
        private struct PlacedFunction {
            let enclosingType: String?
            let placement: OrganismNodePlacement
        }

        func functionPositions(in filePositions: [String: OrganismNodePlacement]) -> [String: OrganismNodePlacement] {
            var positions: [String: OrganismNodePlacement] = [:]
            var addedByFile: [String: [OrganismFunction]] = [:]
            var carriedByFile: [String: [PlacedFunction]] = [:]
            var claimedOldIds = Set<String>()

            for fn in newModel.functions.sorted(by: { $0.id < $1.id }) {
                guard let match = savedFunction(for: fn, claimed: claimedOldIds) else {
                    addedByFile[fn.fileId, default: []].append(fn)
                    continue
                }
                positions[fn.id] = match.placement
                carriedByFile[fn.fileId, default: []].append(PlacedFunction(enclosingType: fn.enclosingType, placement: match.placement))
                claimedOldIds.insert(match.oldId)
            }

            for fileId in addedByFile.keys.sorted() {
                guard let filePlacement = filePositions[fileId],
                      let pending = addedByFile[fileId], !pending.isEmpty else { continue }
                let carried = carriedByFile[fileId] ?? []
                if carried.isEmpty {
                    let packed = packFunctions(pending.sorted { $0.id < $1.id }, inside: filePlacement)
                    positions.merge(packed) { _, new in new }
                } else {
                    place(pending, in: filePlacement, beside: carried, into: &positions)
                }
            }
            return positions
        }

        private func savedFunction(for fn: OrganismFunction, claimed: Set<String>)
            -> (oldId: String, placement: OrganismNodePlacement)? {
            if let saved = previousLayout.functionPositions[fn.id] { return (fn.id, saved) }
            guard let oldPath = newToOldPath[fn.filePath],
                  let oldId = remappedFunctionId(newFn: fn, oldFilePath: oldPath),
                  !claimed.contains(oldId),
                  let saved = previousLayout.functionPositions[oldId] else { return nil }
            return (oldId, saved)
        }

        private func place(_ functions: [OrganismFunction], in file: OrganismNodePlacement,
                           beside carried: [PlacedFunction], into positions: inout [String: OrganismNodePlacement]) {
            var entries = carried
            let container = OrganismNodePlacement(position: file.position, radius: file.radius * 0.92)
            for fn in functions.sorted(by: { $0.id < $1.id }) {
                let occupied = entries.map(\.placement)
                let preferredRadius = preferredNewChildRadius(
                    containerRadius: file.radius,
                    existingChildren: occupied,
                    defaultFraction: 0.28,
                    minRadius: 0.06
                )
                let placed = findFreeSlot(
                    in: container,
                    near: anchor(for: fn, among: entries, in: file),
                    size: SlotSize(preferred: preferredRadius, minimum: max(0.03, file.radius * 0.08)),
                    avoiding: occupied,
                    seedKey: fn.id
                )
                positions[fn.id] = placed
                entries.append(PlacedFunction(enclosingType: fn.enclosingType, placement: placed))
            }
        }

        /// A new method starts among the placed methods of its type, anything else at the middle of the file.
        private func anchor(for fn: OrganismFunction, among entries: [PlacedFunction],
                            in file: OrganismNodePlacement) -> OrganismVec3 {
            guard let enclosingType = fn.enclosingType else { return file.position }
            let siblings = entries
                .filter { $0.enclosingType == enclosingType }
                .map(\.placement.position)
            return siblings.isEmpty ? file.position : centroid(of: siblings)
        }
    }

    // MARK: - Matching Old and New

    private static func sanitizeRenames(
        gitRenames: [String: String],
        previousModel: OrganismProgramModel,
        newModel: OrganismProgramModel
    ) -> [String: String] {
        let prevPaths = Set(previousModel.files.map(\.filePath))
        let newPaths = Set(newModel.files.map(\.filePath))

        var candidates: [(old: String, new: String)] = []
        for (rawOld, rawNew) in gitRenames {
            let oldPath = OrganismModelBuilder.normalizeRelativePath(rawOld)
            let newPath = OrganismModelBuilder.normalizeRelativePath(rawNew)
            guard oldPath != newPath,
                  prevPaths.contains(oldPath),
                  !newPaths.contains(oldPath),
                  newPaths.contains(newPath),
                  !prevPaths.contains(newPath) else { continue }
            candidates.append((oldPath, newPath))
        }

        var oldCounts: [String: Int] = [:]
        var newCounts: [String: Int] = [:]
        for pair in candidates {
            oldCounts[pair.old, default: 0] += 1
            newCounts[pair.new, default: 0] += 1
        }

        var newToOld: [String: String] = [:]
        for pair in candidates where oldCounts[pair.old] == 1 && newCounts[pair.new] == 1 {
            newToOld[pair.new] = pair.old
        }
        return newToOld
    }

    private static func detectUnambiguousModuleMoves(
        newModel: OrganismProgramModel,
        vanishedModuleIds: Set<String>,
        newToOldFilePath: [String: String]
    ) -> [String: String] {
        // Map each new module to the set of vanished previous modules its renamed files originated from.
        var sourcesByNewModule: [String: Set<String>] = [:]
        var targetsByOldModule: [String: Set<String>] = [:]

        for file in newModel.files {
            guard let oldPath = newToOldFilePath[file.filePath] else { continue }
            let oldModId = OrganismModelBuilder.moduleId(for: OrganismModelBuilder.modulePath(for: oldPath))
            guard vanishedModuleIds.contains(oldModId) else { continue }
            sourcesByNewModule[file.moduleId, default: []].insert(oldModId)
            targetsByOldModule[oldModId, default: []].insert(file.moduleId)
        }

        var result: [String: String] = [:]
        for (newModId, oldSources) in sourcesByNewModule {
            guard oldSources.count == 1, let onlyOld = oldSources.first else { continue }
            // Ensure the old module wasn't split into multiple new modules.
            guard targetsByOldModule[onlyOld] == [newModId] else { continue }
            result[newModId] = onlyOld
        }
        return result
    }

    private static func remappedFunctionId(newFn: OrganismFunction, oldFilePath: String) -> String? {
        guard newFn.id.hasPrefix("fn:") else { return nil }
        let suffix: String
        let baseNew = "fn:\(newFn.modulePath)|\(newFn.filePath)|\(newFn.enclosingType ?? "")|\(newFn.name)"
        if newFn.id == baseNew {
            suffix = ""
        } else if newFn.id.hasPrefix(baseNew + "#") {
            suffix = String(newFn.id.dropFirst(baseNew.count))
        } else {
            return nil
        }
        let oldModPath = OrganismModelBuilder.modulePath(for: oldFilePath)
        return "fn:\(oldModPath)|\(oldFilePath)|\(newFn.enclosingType ?? "")|\(newFn.name)\(suffix)"
    }
}
