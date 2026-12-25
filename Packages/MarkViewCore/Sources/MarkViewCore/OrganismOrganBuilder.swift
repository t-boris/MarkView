import Foundation

/// Gives every module its organ: system, role, zone, protocols and the weight that sizes it.
struct OrganismOrganBuilder {
    let index: OrganismModuleIndex
    let signals: OrganismModuleSignals
    let busSubjectModuleIds: Set<String>

    /// How many vessels enter and leave each module.
    private struct Degrees {
        var incoming: [String: Int] = [:]
        var outgoing: [String: Int] = [:]

        init(vessels: [OrganismModuleVessel]) {
            for vessel in vessels where vessel.sourceModuleId != vessel.targetModuleId {
                outgoing[vessel.sourceModuleId, default: 0] += 1
                incoming[vessel.targetModuleId, default: 0] += 1
            }
        }

        func total(_ moduleId: String) -> Int { (incoming[moduleId] ?? 0) + (outgoing[moduleId] ?? 0) }
    }

    func organs(vessels: [OrganismModuleVessel]) -> [String: OrganismOrganAnatomy] {
        let degrees = Degrees(vessels: vessels)
        let largest = OrganismModuleMeasure(
            loc: max(1, index.modules.map(\.loc).max() ?? 1),
            functionCount: max(1, index.modules.map { functionCount($0.id) }.max() ?? 1),
            degree: max(1, index.modules.map { degrees.total($0.id) }.max() ?? 1)
        )
        var organs: [String: OrganismOrganAnatomy] = [:]
        organs.reserveCapacity(index.modules.count)
        for module in index.modules.sorted(by: { $0.id < $1.id }) {
            let measure = OrganismModuleMeasure(
                loc: module.loc, functionCount: functionCount(module.id), degree: degrees.total(module.id)
            )
            organs[module.id] = organ(for: module, degrees: degrees, weight: measure.weight(relativeTo: largest))
        }
        return organs
    }

    private func functionCount(_ moduleId: String) -> Int {
        index.functionsByModule[moduleId]?.count ?? 0
    }

    private func organ(for module: OrganismModule, degrees: Degrees, weight: Double) -> OrganismOrganAnatomy {
        let hints = signals.codeHints[module.id] ?? OrganismCodeHints()
        let files = index.filesByModule[module.id] ?? []
        let protocols = signals.moduleProtocols[module.id] ?? [:]
        let packages = index.packagesByModule[module.id] ?? []
        let functions = index.functionsByModule[module.id] ?? []
        let declarations = functions.map(\.name)
        let types = Set(functions.compactMap(\.enclosingType))
        let system = OrganismSystemClassifier.system(for: OrganismModuleEvidence(
            module: module, files: files, hints: hints, protocols: protocols, packages: packages,
            declarations: declarations, declaredTypes: types,
            inDegree: degrees.incoming[module.id] ?? 0, outDegree: degrees.outgoing[module.id] ?? 0,
            definesBusSubjects: busSubjectModuleIds.contains(module.id)
        ))
        return OrganismOrganAnatomy(
            moduleId: module.id, system: system,
            organRole: OrganismOrganRoles.role(system: system, hints: hints, files: files, names: packages + declarations + types.sorted()),
            anatomicalZone: OrganismOrganTraits.anatomicalZone(system: system, files: files),
            dominantProtocols: OrganismOrganTraits.rankDominantProtocols(from: protocols, system: system),
            cellMembraneStyle: system.defaultMembraneStyle,
            complexityWeight: weight,
            pulseRateHz: OrganismOrganTraits.restingPulseRateHz(system: system, weight: weight)
        )
    }
}

/// The size of a module, or of the largest module it is compared with.
struct OrganismModuleMeasure {
    let loc: Int
    let functionCount: Int
    let degree: Int

    func weight(relativeTo largest: OrganismModuleMeasure) -> Double {
        let locNorm = log2(1.0 + Double(max(1, loc))) / log2(1.0 + Double(max(1, largest.loc)))
        let fnNorm = log2(1.0 + Double(max(0, functionCount))) / log2(1.0 + Double(max(1, largest.functionCount)))
        let degNorm = Double(degree) / Double(max(1, largest.degree))
        return min(1.0, max(0.10, ((0.45 * locNorm + 0.30 * fnNorm + 0.25 * degNorm) * 100.0).rounded() / 100.0))
    }
}
