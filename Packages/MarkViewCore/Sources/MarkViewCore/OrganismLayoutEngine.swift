import Foundation

/// Deterministic 3D spatial layout engine, cross-revision carry-forward, and folder-scope filter
/// for Code Organism (REQ-002, REQ-003, DEC-011).
public enum OrganismLayoutEngine {
    static let moduleClearance = 3.2
    static let carryForwardModuleClearance = 2.0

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
            origin: OrganismSnapshotOrigin(
                snapshotId: model.snapshotId, sourceKind: model.sourceKind,
                gitRevision: model.gitRevision, analyzerVersion: model.analyzerVersion
            ),
            placements: .init(modules: modulePositions, files: filePositions, functions: functionPositions),
            camera: camera
        )
    }

    // MARK: - Camera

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
}
