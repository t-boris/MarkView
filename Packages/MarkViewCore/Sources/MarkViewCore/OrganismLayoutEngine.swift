import Foundation

/// Deterministic 3D spatial layout engine, cross-revision carry-forward, and folder-scope filter
/// for Code Organism (REQ-002, REQ-003, DEC-011).
public enum OrganismLayoutEngine {
    private static let goldenAngle = 2.39996322972865332 // 2 * pi * (1 - 1 / phi)
    private static let moduleClearance = 3.2
    private static let carryForwardModuleClearance = 2.0

    // MARK: - Sizing

    /// Compressed logarithmic radius scale for a module organ based on its LOC.
    public static func moduleRadius(loc: Int) -> Double {
        2.4 + 1.35 * log2(1.0 + Double(max(loc, 1)) / 30.0)
    }

    // MARK: - Initial Deterministic Layout

    /// Computes a deterministic, collision-free 3D layout and default overview camera for `model`.
    public static func computeInitialLayout(model: OrganismProgramModel) -> OrganismLayoutSnapshot {
        let sortedModules = model.modules.sorted { $0.id < $1.id }
        let modulePositions = layoutModules(modules: sortedModules, vessels: model.moduleVessels)

        var filesByModule: [String: [OrganismFile]] = [:]
        for file in model.files {
            filesByModule[file.moduleId, default: []].append(file)
        }

        var filePositions: [String: OrganismNodePlacement] = [:]
        for module in sortedModules {
            guard let modPlacement = modulePositions[module.id] else { continue }
            let modFiles = (filesByModule[module.id] ?? []).sorted { $0.id < $1.id }
            let packed = packFiles(modFiles, inside: modPlacement)
            for (id, placement) in packed {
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
            let packed = packFunctions(fns, inside: filePlacement)
            for (id, placement) in packed {
                functionPositions[id] = placement
            }
        }

        let camera = computeOverviewCamera(modulePositions: modulePositions)

        return OrganismLayoutSnapshot(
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
    }

    // MARK: - Cross-Revision Carry-Forward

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
        let unambiguousNewToOldPath = sanitizeRenames(
            gitRenames: gitRenames,
            previousModel: previousModel,
            newModel: newModel
        )

        // 1. Resolve module positions.
        var modulePositions: [String: OrganismNodePlacement] = [:]
        let newModuleIds = Set(newModel.modules.map(\.id))
        let vanishedModuleIds = Set(previousModel.modules.map(\.id)).subtracting(newModuleIds)

        // Identify unambiguous 1-to-1 module folder moves via renamed files.
        let unambiguousModuleMoves = detectUnambiguousModuleMoves(
            newModel: newModel,
            vanishedModuleIds: vanishedModuleIds,
            newToOldFilePath: unambiguousNewToOldPath
        )

        var newModulesToPlace: [OrganismModule] = []
        var existingModuleIds = Set<String>()
        for module in newModel.modules.sorted(by: { $0.id < $1.id }) {
            if let saved = previousLayout.modulePositions[module.id] {
                modulePositions[module.id] = saved
                existingModuleIds.insert(module.id)
            } else if let oldModId = unambiguousModuleMoves[module.id],
                      let saved = previousLayout.modulePositions[oldModId] {
                modulePositions[module.id] = saved
                existingModuleIds.insert(module.id)
            } else {
                newModulesToPlace.append(module)
            }
        }

        // Place truly new modules near the modules they depend on without moving existing modules.
        if !newModulesToPlace.isEmpty {
            if modulePositions.isEmpty {
                let fresh = layoutModules(modules: newModulesToPlace, vessels: newModel.moduleVessels)
                for (id, placement) in fresh { modulePositions[id] = placement }
            } else {
                for module in newModulesToPlace {
                    let placement = placeNewModule(
                        module,
                        vessels: newModel.moduleVessels,
                        allNewModules: newModel.modules,
                        placedModules: modulePositions
                    )
                    modulePositions[module.id] = placement
                }
            }
        }

        // 2. Resolve file positions.
        var filePositions: [String: OrganismNodePlacement] = [:]
        var newFilesByModule: [String: [OrganismFile]] = [:]
        var existingFilesByModule: [String: [OrganismNodePlacement]] = [:]

        for file in newModel.files.sorted(by: { $0.id < $1.id }) {
            if let saved = previousLayout.filePositions[file.id] {
                filePositions[file.id] = saved
                existingFilesByModule[file.moduleId, default: []].append(saved)
            } else if let oldPath = unambiguousNewToOldPath[file.filePath],
                      let saved = previousLayout.filePositions["file:\(oldPath)"] {
                filePositions[file.id] = saved
                existingFilesByModule[file.moduleId, default: []].append(saved)
            } else {
                newFilesByModule[file.moduleId, default: []].append(file)
            }
        }

        for modId in newFilesByModule.keys.sorted() {
            guard let modPlacement = modulePositions[modId],
                  let pendingFiles = newFilesByModule[modId], !pendingFiles.isEmpty else { continue }
            var occupied = existingFilesByModule[modId] ?? []
            if occupied.isEmpty && !existingModuleIds.contains(modId) {
                let packed = packFiles(pendingFiles.sorted { $0.id < $1.id }, inside: modPlacement)
                for (id, placement) in packed {
                    filePositions[id] = placement
                }
            } else {
                let preferredRadius = preferredNewChildRadius(
                    containerRadius: modPlacement.radius,
                    existingChildren: occupied,
                    defaultFraction: 0.30,
                    minRadius: 0.22
                )
                for file in pendingFiles.sorted(by: { $0.id < $1.id }) {
                    let weight = 0.75 + 0.25 * min(1.8, log2(1.0 + Double(max(file.loc, 1)) / 20.0) / 3.0)
                    let targetRadius = min(modPlacement.radius * 0.42, max(0.22, preferredRadius * weight))
                    let placed = findFreeSlotInsideSphere(
                        anchor: modPlacement.position,
                        containerCenter: modPlacement.position,
                        containerRadius: modPlacement.radius * 0.90,
                        preferredRadius: targetRadius,
                        minRadius: 0.16,
                        occupied: occupied,
                        seedKey: file.id
                    )
                    filePositions[file.id] = placed
                    occupied.append(placed)
                }
            }
        }

        // 3. Resolve function positions.
        var functionPositions: [String: OrganismNodePlacement] = [:]
        var newFunctionsByFile: [String: [OrganismFunction]] = [:]
        var existingFunctionsByFile: [String: [(enclosingType: String?, placement: OrganismNodePlacement)]] = [:]
        var claimedOldFunctionIds = Set<String>()

        for fn in newModel.functions.sorted(by: { $0.id < $1.id }) {
            if let saved = previousLayout.functionPositions[fn.id] {
                functionPositions[fn.id] = saved
                existingFunctionsByFile[fn.fileId, default: []].append((fn.enclosingType, saved))
                claimedOldFunctionIds.insert(fn.id)
            } else if let oldPath = unambiguousNewToOldPath[fn.filePath],
                      let remappedOldId = remappedFunctionId(newFn: fn, oldFilePath: oldPath),
                      !claimedOldFunctionIds.contains(remappedOldId),
                      let saved = previousLayout.functionPositions[remappedOldId] {
                functionPositions[fn.id] = saved
                existingFunctionsByFile[fn.fileId, default: []].append((fn.enclosingType, saved))
                claimedOldFunctionIds.insert(remappedOldId)
            } else {
                newFunctionsByFile[fn.fileId, default: []].append(fn)
            }
        }

        for fId in newFunctionsByFile.keys.sorted() {
            guard let filePlacement = filePositions[fId],
                  let pendingFns = newFunctionsByFile[fId], !pendingFns.isEmpty else { continue }
            var existingEntries = existingFunctionsByFile[fId] ?? []
            if existingEntries.isEmpty {
                let packed = packFunctions(pendingFns.sorted { $0.id < $1.id }, inside: filePlacement)
                for (id, placement) in packed {
                    functionPositions[id] = placement
                }
            } else {
                for fn in pendingFns.sorted(by: { $0.id < $1.id }) {
                    let occupied = existingEntries.map(\.placement)
                    let preferredRadius = preferredNewChildRadius(
                        containerRadius: filePlacement.radius,
                        existingChildren: occupied,
                        defaultFraction: 0.28,
                        minRadius: 0.06
                    )
                    let anchor: OrganismVec3
                    if let enclosingType = fn.enclosingType {
                        let siblings = existingEntries
                            .filter { $0.enclosingType == enclosingType }
                            .map(\.placement.position)
                        anchor = siblings.isEmpty ? filePlacement.position : centroid(of: siblings)
                    } else {
                        anchor = filePlacement.position
                    }
                    let placed = findFreeSlotInsideSphere(
                        anchor: anchor,
                        containerCenter: filePlacement.position,
                        containerRadius: filePlacement.radius * 0.92,
                        preferredRadius: preferredRadius,
                        minRadius: max(0.03, filePlacement.radius * 0.08),
                        occupied: occupied,
                        seedKey: fn.id
                    )
                    functionPositions[fn.id] = placed
                    existingEntries.append((fn.enclosingType, placed))
                }
            }
        }

        return OrganismLayoutSnapshot(
            snapshotId: newModel.snapshotId,
            sourceKind: newModel.sourceKind,
            gitRevision: newModel.gitRevision,
            analyzerVersion: newModel.analyzerVersion,
            visualRulesVersion: OrganismConstants.visualRulesVersion,
            updatedAt: Date(),
            modulePositions: modulePositions,
            filePositions: filePositions,
            functionPositions: functionPositions,
            camera: previousLayout.camera
        )
    }

    // MARK: - Folder Scope Filtering (DEC-011)

    /// Filters `model` and `layout` to elements within `folderPath` or its descendants, and to
    /// dependencies whose endpoints are both within that scope, preserving exact saved coordinates.
    public static func applyFolderScope(
        model: OrganismProgramModel,
        layout: OrganismLayoutSnapshot,
        folderPath: String?
    ) -> OrganismScopedView {
        guard let rawScope = folderPath?.trimmingCharacters(in: .whitespacesAndNewlines), !rawScope.isEmpty else {
            return OrganismScopedView(folderPath: nil, model: model, layout: layout)
        }
        let normalizedScope = OrganismModelBuilder.normalizeRelativePath(rawScope)
        guard !normalizedScope.isEmpty, normalizedScope != "." else {
            return OrganismScopedView(folderPath: nil, model: model, layout: layout)
        }

        func isInScope(_ path: String) -> Bool {
            path == normalizedScope || path.hasPrefix(normalizedScope + "/")
        }

        let scopedFiles = model.files.filter { isInScope($0.filePath) }
        let scopedFileIds = Set(scopedFiles.map(\.id))
        let scopedFilePaths = Set(scopedFiles.map(\.filePath))

        let scopedModuleIds = Set(model.modules.filter { isInScope($0.modulePath) }.map(\.id))
        let scopedModules = model.modules
            .filter { scopedModuleIds.contains($0.id) }
            .map { mod -> OrganismModule in
                var copy = mod
                if let parentId = copy.parentId, !scopedModuleIds.contains(parentId) {
                    copy.parentId = nil
                }
                copy.entryPoints = copy.entryPoints.filter { scopedFilePaths.contains($0.filePath) }
                return copy
            }

        let scopedFunctions = model.functions.filter { scopedFileIds.contains($0.fileId) }
        let scopedFunctionIds = Set(scopedFunctions.map(\.id))

        let scopedFileDeps = model.fileDependencies.filter {
            scopedFileIds.contains($0.sourceFileId) && scopedFileIds.contains($0.targetFileId)
        }

        let scopedVessels = model.moduleVessels.compactMap { vessel -> OrganismModuleVessel? in
            guard scopedModuleIds.contains(vessel.sourceModuleId),
                  scopedModuleIds.contains(vessel.targetModuleId) else { return nil }
            let ev = vessel.evidence.filter {
                scopedFilePaths.contains($0.sourceFilePath) && scopedFilePaths.contains($0.targetFilePath)
            }
            let distinct = Set(ev.map { "\($0.sourceFilePath):\($0.line)" }).count
            return OrganismModuleVessel(
                id: vessel.id,
                sourceModuleId: vessel.sourceModuleId,
                targetModuleId: vessel.targetModuleId,
                confidence: vessel.confidence,
                distinctLineCount: distinct,
                evidence: ev
            )
        }

        // Recompute language reports for the scoped view.
        var fileCounts: [String: Int] = [:]
        var parsedCounts: [String: Int] = [:]
        var fnCounts: [String: Int] = [:]
        for file in scopedFiles {
            fileCounts[file.language, default: 0] += 1
            if file.isParsed { parsedCounts[file.language, default: 0] += 1 }
        }
        for fn in scopedFunctions {
            fnCounts[fn.language, default: 0] += 1
        }
        let scopedReports = fileCounts.keys.sorted().map { lang in
            OrganismLanguageReport(
                language: lang,
                precision: OrganismModelBuilder.precision(for: lang),
                fileCount: fileCounts[lang] ?? 0,
                functionCount: fnCounts[lang] ?? 0,
                parsedFileCount: parsedCounts[lang] ?? 0
            )
        }

        let scopedModel = OrganismProgramModel(
            snapshotId: model.snapshotId,
            sourceKind: model.sourceKind,
            gitRevision: model.gitRevision,
            analyzerVersion: model.analyzerVersion,
            createdAt: model.createdAt,
            modules: scopedModules,
            files: scopedFiles,
            functions: scopedFunctions,
            fileDependencies: scopedFileDeps,
            moduleVessels: scopedVessels,
            languageReports: scopedReports
        )

        let scopedLayout = OrganismLayoutSnapshot(
            snapshotId: layout.snapshotId,
            sourceKind: layout.sourceKind,
            gitRevision: layout.gitRevision,
            analyzerVersion: layout.analyzerVersion,
            visualRulesVersion: layout.visualRulesVersion,
            updatedAt: layout.updatedAt,
            modulePositions: layout.modulePositions.filter { scopedModuleIds.contains($0.key) },
            filePositions: layout.filePositions.filter { scopedFileIds.contains($0.key) },
            functionPositions: layout.functionPositions.filter { scopedFunctionIds.contains($0.key) },
            camera: layout.camera
        )

        return OrganismScopedView(folderPath: normalizedScope, model: scopedModel, layout: scopedLayout)
    }

    // MARK: - Module 3D Force-Directed Placement

    private static func layoutModules(
        modules: [OrganismModule],
        vessels: [OrganismModuleVessel]
    ) -> [String: OrganismNodePlacement] {
        let count = modules.count
        guard count > 0 else { return [:] }
        if count == 1 {
            let m = modules[0]
            return [m.id: OrganismNodePlacement(position: .zero, radius: moduleRadius(loc: m.loc))]
        }

        let radii = modules.map { moduleRadius(loc: $0.loc) }
        let avgRadius = radii.reduce(0, +) / Double(count)
        let seedRadius = max(12.0, avgRadius * pow(Double(count), 1.0 / 3.0) * 2.7)

        var indexById: [String: Int] = [:]
        for (idx, mod) in modules.enumerated() {
            indexById[mod.id] = idx
        }

        // Deterministic initial Fibonacci sphere positions with deterministic radial jitter.
        var positions: [OrganismVec3] = []
        positions.reserveCapacity(count)
        for i in 0..<count {
            let u = (Double(i) + 0.5) / Double(count)
            let y = 1.0 - 2.0 * u
            let rXY = sqrt(max(0.0, 1.0 - y * y))
            let theta = Double(i) * goldenAngle
            let jitter = 0.88 + 0.24 * deterministicUnitFloat(for: modules[i].id)
            let r = seedRadius * jitter
            positions.append(OrganismVec3(x: r * rXY * cos(theta), y: r * y, z: r * rXY * sin(theta)))
        }

        // Build deterministic weighted spring edges (vessels + sibling/parent cohesion).
        struct Spring {
            let a: Int
            let b: Int
            let strength: Double
            let idealDistance: Double
        }
        var springs: [Spring] = []
        var pairWeights: [String: (a: Int, b: Int, weight: Double)] = [:]

        for vessel in vessels {
            guard let i = indexById[vessel.sourceModuleId],
                  let j = indexById[vessel.targetModuleId],
                  i != j else { continue }
            let lo = min(i, j)
            let hi = max(i, j)
            let key = "\(lo):\(hi)"
            let base = (vessel.confidence == .confirmed ? 1.0 : 0.65) * (1.0 + log2(1.0 + Double(max(1, vessel.distinctLineCount))))
            if var existing = pairWeights[key] {
                existing.weight += base
                pairWeights[key] = existing
            } else {
                pairWeights[key] = (lo, hi, base)
            }
        }
        for key in pairWeights.keys.sorted() {
            guard let item = pairWeights[key] else { continue }
            let ideal = radii[item.a] + radii[item.b] + moduleClearance * 1.45
            springs.append(Spring(a: item.a, b: item.b, strength: min(3.5, 0.45 * item.weight), idealDistance: ideal))
        }

        // Sibling & parent folder cohesion.
        for i in 0..<count {
            if let parentId = modules[i].parentId, let pIdx = indexById[parentId], pIdx != i {
                let ideal = radii[i] + radii[pIdx] + moduleClearance * 1.8
                springs.append(Spring(a: i, b: pIdx, strength: 0.28, idealDistance: ideal))
            }
            for j in (i + 1)..<count {
                if let p1 = modules[i].parentId, p1 == modules[j].parentId {
                    let ideal = radii[i] + radii[j] + moduleClearance * 2.0
                    springs.append(Spring(a: i, b: j, strength: 0.16, idealDistance: ideal))
                }
            }
        }

        // 3D Force-directed iterations with deterministic cooling.
        let iterations = 120
        for iter in 0..<iterations {
            let cooling = 1.0 - (Double(iter) / Double(iterations)) * 0.82
            let stepLimit = (avgRadius * 1.4) * cooling
            var forces = Array(repeating: OrganismVec3.zero, count: count)

            // Pairwise repulsion and overlap push.
            for i in 0..<count {
                for j in (i + 1)..<count {
                    let delta = positions[j] - positions[i]
                    let distSq = delta.lengthSquared
                    let dist = sqrt(max(distSq, 1e-12))
                    let dir = dist > 1e-6 ? delta * (1.0 / dist) : deterministicDirection(seed: "\(i)-\(j)")
                    let minDist = radii[i] + radii[j] + moduleClearance

                    var repel = (minDist * minDist) / max(distSq, 1.0) * 0.42
                    if dist < minDist {
                        repel += (minDist - dist) * 1.85
                    }
                    let f = dir * repel
                    forces[i] = forces[i] - f
                    forces[j] = forces[j] + f
                }
            }

            // Spring attraction along vessels and folder hierarchy.
            for spring in springs {
                let delta = positions[spring.b] - positions[spring.a]
                let dist = delta.length
                guard dist > 1e-6 else { continue }
                let dir = delta * (1.0 / dist)
                let stretch = dist - spring.idealDistance
                if stretch > 0 {
                    let pull = dir * (stretch * 0.12 * spring.strength)
                    forces[spring.a] = forces[spring.a] + pull
                    forces[spring.b] = forces[spring.b] - pull
                }
            }

            // Gentle spherical centering gravity.
            for i in 0..<count {
                forces[i] = forces[i] - positions[i] * 0.045
            }

            for i in 0..<count {
                let len = forces[i].length
                if len > stepLimit {
                    positions[i] = positions[i] + forces[i] * (stepLimit / len)
                } else {
                    positions[i] = positions[i] + forces[i]
                }
            }
        }

        // Hard non-overlap guarantee pass.
        for _ in 0..<24 {
            var moved = false
            for i in 0..<count {
                for j in (i + 1)..<count {
                    let delta = positions[j] - positions[i]
                    let dist = delta.length
                    let minDist = radii[i] + radii[j] + moduleClearance * 0.75
                    if dist < minDist {
                        let dir = dist > 1e-6 ? delta * (1.0 / dist) : deterministicDirection(seed: "sep-\(i)-\(j)")
                        let push = dir * ((minDist - dist) * 0.52)
                        positions[i] = positions[i] - push
                        positions[j] = positions[j] + push
                        moved = true
                    }
                }
            }
            if !moved { break }
        }

        // Recenter organism centroid at the world origin.
        let center = centroid(of: positions)
        var result: [String: OrganismNodePlacement] = [:]
        result.reserveCapacity(count)
        for i in 0..<count {
            result[modules[i].id] = OrganismNodePlacement(position: positions[i] - center, radius: radii[i])
        }
        return result
    }

    // MARK: - File & Function Spherical Packing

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
        let scale = pow((0.30 * pow(innerRadius, 3)) / max(cubeSum, 1e-6), 1.0 / 3.0)
        let radii = weights.map { min(innerRadius * 0.46, max(0.18, $0 * scale)) }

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
        var groups: [String: [OrganismFunction]] = [:]
        for fn in functions {
            groups[fn.enclosingType ?? "", default: []].append(fn)
        }
        let sortedGroupKeys = groups.keys.sorted()

        var orderedFunctions: [OrganismFunction] = []
        var groupIndexForFn: [Int] = []
        for (gIdx, key) in sortedGroupKeys.enumerated() {
            let members = (groups[key] ?? []).sorted { $0.id < $1.id }
            for fn in members {
                orderedFunctions.append(fn)
                groupIndexForFn.append(gIdx)
            }
        }

        let weights = orderedFunctions.map { 0.60 + 0.40 * log2(1.0 + Double(max($0.loc, 1)) / 10.0) }
        let cubeSum = weights.reduce(0.0) { $0 + $1 * $1 * $1 }
        let scale = pow((0.28 * pow(innerRadius, 3)) / max(cubeSum, 1e-6), 1.0 / 3.0)
        let radii = weights.map { min(innerRadius * 0.42, max(0.04, $0 * scale)) }

        // Assign deterministic cluster anchor for each enclosingType group.
        let groupCount = sortedGroupKeys.count
        var groupAnchors: [OrganismVec3] = []
        groupAnchors.reserveCapacity(groupCount)
        if groupCount == 1 {
            groupAnchors.append(.zero)
        } else {
            let anchorDist = innerRadius * 0.48
            for g in 0..<groupCount {
                let u = (Double(g) + 0.5) / Double(groupCount)
                let y = 1.0 - 2.0 * u
                let rXY = sqrt(max(0.0, 1.0 - y * y))
                let theta = Double(g) * goldenAngle
                groupAnchors.append(OrganismVec3(x: anchorDist * rXY * cos(theta), y: anchorDist * y, z: anchorDist * rXY * sin(theta)))
            }
        }

        var locals: [OrganismVec3] = []
        var anchors: [OrganismVec3] = []
        locals.reserveCapacity(count)
        anchors.reserveCapacity(count)

        var seenInGroup = Array(repeating: 0, count: groupCount)
        var sizeOfGroup = Array(repeating: 0, count: groupCount)
        for gIdx in groupIndexForFn { sizeOfGroup[gIdx] += 1 }

        for i in 0..<count {
            let gIdx = groupIndexForFn[i]
            let memberIdx = seenInGroup[gIdx]
            seenInGroup[gIdx] += 1
            let gSize = max(1, sizeOfGroup[gIdx])
            let anchor = groupAnchors[gIdx]
            anchors.append(anchor)

            let clusterSpread = groupCount == 1 ? max(0.0, innerRadius - radii[i]) * 0.85 : innerRadius * 0.28
            let u = (Double(memberIdx) + 0.5) / Double(gSize)
            let radial = gSize == 1 ? 0.0 : clusterSpread * pow(u, 1.0 / 3.0)
            let y = 1.0 - 2.0 * u
            let rXY = sqrt(max(0.0, 1.0 - y * y))
            let theta = Double(memberIdx) * goldenAngle + Double(gIdx) * 0.7
            let offset = OrganismVec3(x: radial * rXY * cos(theta), y: radial * y, z: radial * rXY * sin(theta))
            locals.append(clampInsideSphere(anchor + offset, maxDistance: max(0.0, innerRadius - radii[i])))
        }

        relaxInsideSphere(
            locals: &locals,
            radii: radii,
            containerRadius: innerRadius,
            iterations: 26,
            anchors: groupCount > 1 ? anchors : nil
        )

        var result: [String: OrganismNodePlacement] = [:]
        result.reserveCapacity(count)
        for i in 0..<count {
            result[orderedFunctions[i].id] = OrganismNodePlacement(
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
        anchors: [OrganismVec3]?
    ) {
        let n = locals.count
        guard n > 1 else { return }
        for _ in 0..<iterations {
            for i in 0..<n {
                for j in (i + 1)..<n {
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

    // MARK: - Carry-Forward Placement Helpers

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

    private static func placeNewModule(
        _ module: OrganismModule,
        vessels: [OrganismModuleVessel],
        allNewModules: [OrganismModule],
        placedModules: [String: OrganismNodePlacement]
    ) -> OrganismNodePlacement {
        let newRadius = moduleRadius(loc: module.loc)

        // Priority 1: modules this module depends on (outgoing vessels).
        let outgoingTargets = vessels
            .filter { $0.sourceModuleId == module.id }
            .compactMap { placedModules[$0.targetModuleId]?.position }
        // Priority 2: modules depending on this module (incoming vessels).
        let incomingSources = vessels
            .filter { $0.targetModuleId == module.id }
            .compactMap { placedModules[$0.sourceModuleId]?.position }
        // Priority 3: parent or sibling modules.
        var familyPositions: [OrganismVec3] = []
        if let parentId = module.parentId, let p = placedModules[parentId]?.position {
            familyPositions.append(p)
        }
        if let parentId = module.parentId {
            for other in allNewModules where other.id != module.id && other.parentId == parentId {
                if let p = placedModules[other.id]?.position { familyPositions.append(p) }
            }
        }

        let anchor: OrganismVec3
        if !outgoingTargets.isEmpty {
            anchor = centroid(of: outgoingTargets)
        } else if !incomingSources.isEmpty {
            anchor = centroid(of: incomingSources)
        } else if !familyPositions.isEmpty {
            anchor = centroid(of: familyPositions)
        } else {
            let allPos = placedModules.keys.sorted().compactMap { placedModules[$0]?.position }
            anchor = allPos.isEmpty ? .zero : centroid(of: allPos)
        }

        let existingList = placedModules.keys.sorted().compactMap { placedModules[$0] }
        func isCollisionFree(_ candidate: OrganismVec3) -> Bool {
            for existing in existingList {
                let minDist = newRadius + existing.radius + carryForwardModuleClearance
                if candidate.distance(to: existing.position) < minDist {
                    return false
                }
            }
            return true
        }

        if isCollisionFree(anchor) {
            return OrganismNodePlacement(position: anchor, radius: newRadius)
        }

        // Search expanding Fibonacci spherical shells around `anchor` to pick the nearest collision-free spot.
        let step = max(1.0, newRadius * 0.45)
        let directionsPerShell = 36
        let seedPhase = deterministicUnitFloat(for: module.id) * 2.0 * .pi
        var shellRadius = step
        for _ in 0..<80 {
            var bestInShell: (pos: OrganismVec3, dist: Double)?
            for k in 0..<directionsPerShell {
                let u = (Double(k) + 0.5) / Double(directionsPerShell)
                let y = 1.0 - 2.0 * u
                let rXY = sqrt(max(0.0, 1.0 - y * y))
                let theta = Double(k) * goldenAngle + seedPhase
                let offset = OrganismVec3(
                    x: shellRadius * rXY * cos(theta),
                    y: shellRadius * y,
                    z: shellRadius * rXY * sin(theta)
                )
                let candidate = anchor + offset
                if isCollisionFree(candidate) {
                    let d = candidate.distance(to: anchor)
                    if bestInShell == nil || d < bestInShell!.dist {
                        bestInShell = (candidate, d)
                    }
                }
            }
            if let hit = bestInShell {
                return OrganismNodePlacement(position: hit.pos, radius: newRadius)
            }
            shellRadius += step
        }

        // Fallback far outside bounding sphere.
        let dir = deterministicDirection(seed: module.id)
        return OrganismNodePlacement(position: anchor + dir * shellRadius, radius: newRadius)
    }

    private static func preferredNewChildRadius(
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

    private static func findFreeSlotInsideSphere(
        anchor: OrganismVec3,
        containerCenter: OrganismVec3,
        containerRadius: Double,
        preferredRadius: Double,
        minRadius: Double,
        occupied: [OrganismNodePlacement],
        seedKey: String
    ) -> OrganismNodePlacement {
        let clampedPreferred = min(containerRadius * 0.44, max(minRadius, preferredRadius))
        let candidateRadii = [
            clampedPreferred,
            max(minRadius, clampedPreferred * 0.72),
            max(minRadius, clampedPreferred * 0.50),
            minRadius,
        ]
        let seedPhase = deterministicUnitFloat(for: seedKey) * 2.0 * .pi
        let directionsPerShell = 28

        for radius in candidateRadii {
            let maxOffsetFromCenter = max(0.0, containerRadius - radius)
            let clampedAnchor = containerCenter + clampInsideSphere(anchor - containerCenter, maxDistance: maxOffsetFromCenter)

            func isFree(_ pos: OrganismVec3) -> Bool {
                guard pos.distance(to: containerCenter) <= maxOffsetFromCenter + 1e-9 else { return false }
                for other in occupied {
                    if pos.distance(to: other.position) < radius + other.radius {
                        return false
                    }
                }
                return true
            }

            if isFree(clampedAnchor) {
                return OrganismNodePlacement(position: clampedAnchor, radius: radius)
            }

            let step = max(radius * 0.45, containerRadius * 0.08)
            var shellDist = step
            let maxSearchDist = containerRadius * 2.0
            while shellDist <= maxSearchDist {
                var best: (pos: OrganismVec3, dist: Double)?
                for k in 0..<directionsPerShell {
                    let u = (Double(k) + 0.5) / Double(directionsPerShell)
                    let y = 1.0 - 2.0 * u
                    let rXY = sqrt(max(0.0, 1.0 - y * y))
                    let theta = Double(k) * goldenAngle + seedPhase
                    let candidate = clampedAnchor + OrganismVec3(
                        x: shellDist * rXY * cos(theta),
                        y: shellDist * y,
                        z: shellDist * rXY * sin(theta)
                    )
                    if isFree(candidate) {
                        let d = candidate.distance(to: anchor)
                        if best == nil || d < best!.dist {
                            best = (candidate, d)
                        }
                    }
                }
                if let hit = best {
                    return OrganismNodePlacement(position: hit.pos, radius: radius)
                }
                shellDist += step
            }
        }

        // Saturated container fallback: maximize clearance strictly inside the container sphere.
        let fallbackRadius = minRadius
        let maxOffset = max(0.0, containerRadius - fallbackRadius)
        var bestPos = containerCenter
        var bestClearance = -Double.infinity
        for k in 0..<64 {
            let u = (Double(k) + 0.5) / 64.0
            let radial = maxOffset * pow(u, 1.0 / 3.0)
            let y = 1.0 - 2.0 * u
            let rXY = sqrt(max(0.0, 1.0 - y * y))
            let theta = Double(k) * goldenAngle + seedPhase
            let candidate = containerCenter + OrganismVec3(
                x: radial * rXY * cos(theta),
                y: radial * y,
                z: radial * rXY * sin(theta)
            )
            let minGap = occupied.map { candidate.distance(to: $0.position) - $0.radius - fallbackRadius }.min() ?? maxOffset
            if minGap > bestClearance {
                bestClearance = minGap
                bestPos = candidate
            }
        }
        return OrganismNodePlacement(position: bestPos, radius: fallbackRadius)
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

    // MARK: - Camera & Math Helpers

    private static func computeOverviewCamera(modulePositions: [String: OrganismNodePlacement]) -> OrganismCameraState {
        guard !modulePositions.isEmpty else {
            return OrganismCameraState(
                position: OrganismVec3(x: 0, y: 12, z: 28),
                target: .zero,
                fov: 45.0
            )
        }
        let placements = modulePositions.keys.sorted().compactMap { modulePositions[$0] }
        let center = centroid(of: placements.map(\.position))
        var maxExtent = 4.0
        for p in placements {
            let extent = p.position.distance(to: center) + p.radius
            if extent > maxExtent { maxExtent = extent }
        }
        let fov = 45.0
        let halfFovRad = (fov * 0.5) * .pi / 180.0
        let distance = max(18.0, (maxExtent / sin(halfFovRad)) * 1.18)
        let viewDir = OrganismVec3(x: 0.28, y: 0.36, z: 0.89).normalized
        return OrganismCameraState(
            position: center + viewDir * distance,
            target: center,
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

    /// Deterministic FNV-1a 64-bit hash mapped uniformly to `[0, 1)`.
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
