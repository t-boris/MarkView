
/// Narrows the anatomy to a folder while the surviving parts keep their identity.
extension OrganismAnatomyLayout {
    /// What is left of the model inside the folder.
    private struct Scope {
        var moduleIds: Set<String>
        var filePaths: Set<String>
        var exchangeIds: Set<String> = []
    }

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
        scoped.model.anatomy = narrowed(anatomy, to: scoped)
        return scoped
    }

    private static func narrowed(_ anatomy: OrganismAnatomy, to scoped: OrganismScopedView) -> OrganismAnatomy {
        var scope = Scope(
            moduleIds: Set(scoped.model.modules.map(\.id)),
            filePaths: Set(scoped.model.files.map(\.filePath))
        )
        let organs = anatomy.organs.filter { scope.moduleIds.contains($0.key) }
        let channels = anatomy.channels.filter {
            scope.moduleIds.contains($0.sourceModuleId) && scope.moduleIds.contains($0.targetModuleId)
        }
        let exchanges = anatomy.externalExchanges.compactMap { narrowed($0, to: scope) }
        scope.exchangeIds = Set(exchanges.map(\.id))

        // Recompute system & protocol breakdowns for the scoped subset.
        var profile = anatomy.profile
        profile.systemBreakdown = systemBreakdown(modules: scoped.model.modules, organs: organs)
        profile.protocolBreakdown = protocolBreakdown(channels: channels)

        let positions = scoped.layout.modulePositions
        let spine = positions.isEmpty
            ? anatomy.spineAxis
            : OrganismBodyShape.spineAxis(modulePositions: positions, organs: organs)
        let bounds = positions.isEmpty
            ? anatomy.bodyBounds
            : OrganismBodyShape.bounds(modulePositions: positions, spineAxis: spine)

        let groups = narrowedGroups(anatomy.organGroups ?? [], model: scoped.model)
        return OrganismAnatomy(
            profile: profile,
            organs: organs,
            channels: channels,
            vitalFlows: anatomy.vitalFlows.compactMap { narrowed($0, to: scope) },
            spineAxis: spine,
            bodyBounds: bounds,
            externalExchanges: exchanges,
            security: anatomy.security.map { narrowed($0, to: scope) },
            organGroups: OrganismOrganGrouping.measure(
                groups,
                modulePositions: positions,
                filePositions: scoped.layout.filePositions,
                files: scoped.model.files
            )
        )
    }

    private static func narrowed(_ exchange: OrganismExternalExchange, to scope: Scope) -> OrganismExternalExchange? {
        let inScopeMods = exchange.connectedModuleIds.filter { scope.moduleIds.contains($0) }
        guard !inScopeMods.isEmpty else { return nil }
        let inScopeEv = exchange.evidence.filter { scope.filePaths.contains($0.filePath) }
        var copy = exchange
        copy.connectedModuleIds = inScopeMods
        if !inScopeEv.isEmpty { copy.evidence = inScopeEv }
        return copy
    }

    private static func narrowed(_ flow: OrganismVitalFlow, to scope: Scope) -> OrganismVitalFlow? {
        let keptSteps = flow.steps.filter {
            scope.moduleIds.contains($0.fromModuleId) && scope.moduleIds.contains($0.toModuleId)
        }
        guard !keptSteps.isEmpty else { return nil }
        let steps = reindexed(keptSteps)
        var involved: [String] = []
        var protos: [OrganismTransportProtocol] = []
        for step in steps {
            if !involved.contains(step.fromModuleId) { involved.append(step.fromModuleId) }
            if !involved.contains(step.toModuleId) { involved.append(step.toModuleId) }
            if !protos.contains(step.transport) { protos.append(step.transport) }
        }
        var copy = flow
        copy.steps = steps
        copy.involvedModuleIds = involved
        copy.protocols = protos
        if let first = steps.first {
            copy.entryModuleId = first.fromModuleId
            copy.entryFilePath = first.sourcePath
            copy.entryLine = first.line
        }
        if let inId = copy.inboundExchangeId, !scope.exchangeIds.contains(inId) {
            copy.inboundExchangeId = nil
        }
        copy.outboundExchangeIds = copy.outboundExchangeIds.filter { scope.exchangeIds.contains($0) }
        return copy
    }

    /// Numbers the surviving steps again and spreads their phases over the whole cycle.
    private static func reindexed(_ steps: [OrganismVitalFlowStep]) -> [OrganismVitalFlowStep] {
        let stepCount = steps.count
        return steps.enumerated().map { idx, step in
            var copy = step
            copy.index = idx
            copy.startPhase = ((Double(idx) / Double(stepCount)) * 1000.0).rounded() / 1000.0
            copy.endPhase = ((Double(idx + 1) / Double(stepCount)) * 1000.0).rounded() / 1000.0
            return copy
        }
    }

    private static func systemBreakdown(
        modules: [OrganismModule],
        organs: [String: OrganismOrganAnatomy]
    ) -> [OrganismSystemShare] {
        var organCounts: [OrganismPhysiologicalSystem: Int] = [:]
        var fileCounts: [OrganismPhysiologicalSystem: Int] = [:]
        var locCounts: [OrganismPhysiologicalSystem: Int] = [:]
        let totalLoc = max(1, modules.reduce(0) { $0 + $1.loc })
        for mod in modules {
            let sys = organs[mod.id]?.system ?? .nervous
            organCounts[sys, default: 0] += 1
            fileCounts[sys, default: 0] += mod.fileCount
            locCounts[sys, default: 0] += mod.loc
        }
        return OrganismPhysiologicalSystem.allCases.compactMap { sys -> OrganismSystemShare? in
            let count = organCounts[sys] ?? 0
            guard count > 0 else { return nil }
            let loc = locCounts[sys] ?? 0
            return OrganismSystemShare(
                system: sys, organCount: count, fileCount: fileCounts[sys] ?? 0,
                loc: loc, percent: Int(((Double(loc) / Double(totalLoc)) * 100.0).rounded())
            )
        }.sorted { $0.loc != $1.loc ? $0.loc > $1.loc : $0.system.rawValue < $1.system.rawValue }
    }

    private static func protocolBreakdown(channels: [OrganismProtocolChannel]) -> [OrganismProtocolShare] {
        var vesselsByProto: [OrganismTransportProtocol: Int] = [:]
        var signalsByProto: [OrganismTransportProtocol: Int] = [:]
        for ch in channels {
            vesselsByProto[ch.primaryProtocol, default: 0] += 1
            signalsByProto[ch.primaryProtocol, default: 0] += ch.signalCount
        }
        return OrganismTransportProtocol.allCases.compactMap { proto -> OrganismProtocolShare? in
            let count = vesselsByProto[proto] ?? 0
            guard count > 0 else { return nil }
            return OrganismProtocolShare(transport: proto, vesselCount: count, signalCount: signalsByProto[proto] ?? 0)
        }.sorted { lhs, rhs in
            lhs.vesselCount != rhs.vesselCount ? lhs.vesselCount > rhs.vesselCount : lhs.transport.rawValue < rhs.transport.rawValue
        }
    }

    private static func narrowed(_ security: OrganismSecurityPosture, to scope: Scope) -> OrganismSecurityPosture {
        let controls: [OrganismSecurityControl] = security.controls.compactMap { control in
            let keptMods = control.moduleIds.filter { scope.moduleIds.contains($0) }
            guard !keptMods.isEmpty else { return nil }
            var copy = control
            copy.moduleIds = keptMods
            copy.protectedExchangeIds = control.protectedExchangeIds.filter { scope.exchangeIds.contains($0) }
            return copy
        }
        let assessments: [OrganismBoundarySecurityAssessment] = security.boundaryAssessments.compactMap { assessment in
            guard scope.exchangeIds.contains(assessment.exchangeId) else { return nil }
            var copy = assessment
            copy.connectedModuleIds = assessment.connectedModuleIds.filter { scope.moduleIds.contains($0) }
            return copy
        }
        let protectedCount = assessments.filter { $0.status == .protected }.count
        return OrganismSecurityPosture(
            controls: controls,
            boundaryAssessments: assessments,
            protectedBoundaryCount: protectedCount,
            partialBoundaryCount: assessments.filter { $0.status == .partial }.count,
            exposedBoundaryCount: assessments.filter { $0.status == .exposed }.count,
            guardedModuleIds: security.guardedModuleIds.filter { scope.moduleIds.contains($0) },
            exposedModuleIds: security.exposedModuleIds.filter { scope.moduleIds.contains($0) },
            summary: "\(controls.count) security controls · \(protectedCount)/\(assessments.count) boundaries protected"
        )
    }

    /// The organs that still have a member, with their size and evidence taken from what is left.
    private static func narrowedGroups(
        _ groups: [OrganismOrganGroup],
        model: OrganismProgramModel
    ) -> [OrganismOrganGroup] {
        // A filter narrows membership without inventing a new identity for the surviving boundary.
        let modules = Dictionary(uniqueKeysWithValues: model.modules.map { ($0.id, $0) })
        let filesById = Dictionary(uniqueKeysWithValues: model.files.map { ($0.id, $0) })
        let filesByModule = Dictionary(grouping: model.files, by: \.moduleId)
        var narrowed = groups.compactMap { group -> OrganismOrganGroup? in
            var copy = group
            let keptModules = group.moduleIds.compactMap { modules[$0] }
            let keptFiles: [OrganismFile]
            if let fids = group.fileIds {
                keptFiles = fids.compactMap { filesById[$0] }
            } else {
                keptFiles = keptModules.flatMap { filesByModule[$0.id] ?? [] }
            }
            guard !keptModules.isEmpty || !keptFiles.isEmpty else { return nil }
            copy.moduleIds = keptModules.map(\.id)
            if group.fileIds != nil {
                copy.fileIds = keptFiles.map(\.id)
                copy.paths = keptFiles.map(\.filePath).sorted()
                copy.loc = keptFiles.isEmpty
                    ? keptModules.reduce(0) { $0 + $1.loc }
                    : keptFiles.reduce(0) { $0 + $1.loc }
            } else {
                copy.loc = keptModules.reduce(0) { $0 + $1.loc }
            }
            return copy
        }
        let entries = OrganismOrganGrouping.entryPoints(of: narrowed, modules: model.modules, files: model.files)
        for index in narrowed.indices {
            let groupFiles: [OrganismFile]
            if let fids = narrowed[index].fileIds {
                groupFiles = fids.compactMap { filesById[$0] }
            } else {
                groupFiles = narrowed[index].moduleIds.flatMap { filesByModule[$0] ?? [] }
            }
            narrowed[index].evidence = OrganismOrganGrouping.evidence(
                entryPoints: entries[narrowed[index].id] ?? [],
                files: groupFiles
            )
        }
        return narrowed
    }
}
