import Foundation

/// A responsibility proposed for a set of explicitly evidenced components.
public struct OrganismProposal: Codable, Equatable, Sendable {
    public let id: String
    public let name: String
    public let purpose: String
    public let paths: [String]
    public let system: String?
    public let role: OrganismPhysiologicalSystem?

    public init(id: String, name: String, purpose: String, paths: [String], system: String? = nil,
                role: OrganismPhysiologicalSystem? = nil) {
        self.id = id
        self.name = name
        self.purpose = purpose
        self.paths = paths
        self.system = system
        self.role = role
    }

    /// Match the same production scope as the anatomy. A missing or edited source
    /// invalidates the whole proposal, unless deliberately filtered out.
    func validated(from source: SourceIndexSnapshot, against live: SourceIndexSnapshot, productionOnly: Bool) -> Self? {
        let included = productionOnly ? paths.filter { !OrganismAnatomyAnalyzer.isNoisePath($0) } : paths
        guard !included.isEmpty, included.allSatisfy({ source.matches($0, in: live) }) else { return nil }
        return Self(id: id, name: name, purpose: purpose, paths: included, system: system, role: role)
    }
}

/// Projects source-index component proposals onto the Organism layout.
public enum OrganismOrganGrouping {
    static let unassignedID = "organ:unassigned"

    /// Uses the indexed proposals while retaining the fine-grained IDs used by layouts and recordings.
    static func group(model: OrganismProgramModel) -> [OrganismOrganGroup] {
        if model.sourceGroups == nil, let recorded = model.anatomy?.organGroups { return recorded }
        let logical = model.sourceGroups ?? []
        let byPath = Dictionary(uniqueKeysWithValues: logical.flatMap { group in group.paths.map { ($0, group.id) } })
        let byID = Dictionary(uniqueKeysWithValues: logical.map { ($0.id, $0) })
        let byModule = Dictionary(grouping: model.files, by: \.moduleId)

        // 1. Per-file semantic ownership from sourceGroups (never discarded when a directory mixes responsibilities).
        var fileOwner: [String: String] = [:]
        for file in model.files where !SourceImportIndex.isConfiguration(file.filePath) {
            if let id = byPath[file.filePath], !id.isEmpty { fileOwner[file.id] = id }
        }
        assignConfigurationFiles(in: model.modules, byModule: byModule, fileOwner: &fileOwner)

        // 2. Single-importing-executable helper rule (preserved for unanimous modules).
        var moduleOwner = unanimousModuleOwners(modules: model.modules, byModule: byModule, fileOwner: fileOwner)
        let primary = Dictionary(grouping: model.modules.filter { module in
            module.entryPoints.contains { $0.kind == "programEntry" }
        }, by: { moduleOwner[$0.id] ?? "" })
        let consumers = Dictionary(grouping: model.moduleVessels.filter { $0.confidence == .confirmed }, by: \.targetModuleId)
        let callable = Set(model.functions.map(\.moduleId))
        // A helper with one importing executable can appear in that executable's organ. Shared or independent code keeps its boundary.
        for (target, links) in consumers {
            let sources = Set(links.map(\.sourceModuleId))
            guard callable.contains(target), sources.count == 1, let source = sources.first,
                  let component = moduleOwner[source], primary[component]?.contains(where: { $0.id == source }) == true,
                  let old = moduleOwner[target], primary[old] == nil else { continue }
            moduleOwner[target] = component
            for file in byModule[target] ?? [] { fileOwner[file.id] = component }
        }

        // 3. Apply AI proposals per-file before manual boundary rules; unrelated files in a mixed directory keep their own boundary.
        let proposals = model.organProposals ?? []
        if !proposals.isEmpty {
            let claims = Dictionary(grouping: proposals.flatMap { proposal in
                proposal.paths.map { ($0, "purpose:" + proposal.id) }
            }, by: { $0.0 })
            for file in model.files where !SourceImportIndex.isConfiguration(file.filePath) {
                let proposed = Set(claims[file.filePath]?.map(\.1) ?? [])
                if proposed.count == 1, let id = proposed.first, !id.isEmpty {
                    fileOwner[file.id] = id
                }
            }
            assignConfigurationFiles(in: model.modules, byModule: byModule, fileOwner: &fileOwner)
            moduleOwner = unanimousModuleOwners(modules: model.modules, byModule: byModule, fileOwner: fileOwner)
        }

        // 4. Partition modules (unanimous only) and files across organs.
        let filesByGroup = Dictionary(grouping: model.files) { fileOwner[$0.id] ?? "" }
        var modulesByGroup: [String: [OrganismModule]] = [:]
        for module in model.modules {
            let modFiles = byModule[module.id] ?? []
            if modFiles.isEmpty {
                modulesByGroup["", default: []].append(module)
                continue
            }
            let owners = Set(modFiles.map { fileOwner[$0.id] ?? "" })
            if owners.count == 1, let id = owners.first {
                modulesByGroup[id, default: []].append(module)
            }
        }
        let allGroupKeys = Set(filesByGroup.keys).union(modulesByGroup.keys).sorted()
        let entryPointsByFile = Dictionary(grouping: model.modules.flatMap(\.entryPoints), by: \.filePath)
        let hasSplitModules = model.modules.count != modulesByGroup.values.reduce(0) { $0 + $1.count }

        return allGroupKeys.compactMap { id -> OrganismOrganGroup? in
            let modules = (modulesByGroup[id] ?? []).sorted { $0.id < $1.id }
            let files = (filesByGroup[id] ?? []).sorted { $0.id < $1.id }
            guard !modules.isEmpty || !files.isEmpty else { return nil }
            let proposal = byID[id]
            let groupID: String
            if id.isEmpty {
                groupID = unassignedID
            } else if let organ = proposals.first(where: { "purpose:" + $0.id == id }) {
                groupID = "organ:purpose:" + organ.id
            } else if let anchor = (primary[id]?.first ?? modules.first)?.modulePath {
                groupID = "organ:" + anchor
            } else {
                groupID = "organ:" + id
            }
            let filePaths = Set(files.map(\.filePath))
            let entries = modules.flatMap(\.entryPoints) + files.filter { !Set(modules.map(\.id)).contains($0.moduleId) }
                .flatMap { entryPointsByFile[$0.filePath] ?? [] }
            let uniqueEntries = Dictionary(entries.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first }).values
                .sorted { $0.id < $1.id }
            let loc = hasSplitModules
                ? (files.isEmpty ? modules.reduce(0) { $0 + $1.loc } : files.reduce(0) { $0 + $1.loc })
                : modules.reduce(0) { $0 + $1.loc }
            var group = OrganismOrganGroup(
                id: groupID,
                name: proposal?.name ?? "Unassigned code",
                paths: filePaths.sorted(),
                moduleIds: modules.map(\.id).sorted(),
                fileIds: hasSplitModules ? files.map(\.id).sorted() : nil,
                loc: loc
            )
            group.evidence = evidence(entryPoints: uniqueEntries, files: files)
            if let proposal {
                let declarations = proposal.evidence.prefix(4).map { "\($0.filePath):\($0.line)" }
                let evidenceText = "Source evidence " + declarations.joined(separator: ", ")
                if !uniqueEntries.isEmpty {
                    group.evidence?.responsibility += " " + evidenceText
                } else {
                    group.evidence?.responsibility = evidenceText
                }
            }
            if let organ = proposals.first(where: { "purpose:" + $0.id == id }) {
                group.name = organ.name
                group.runtimeSystem = organ.system
                group.runtimeRole = organ.role
                group.evidence?.responsibility = organ.purpose
            }
            return group
        }
    }

    /// Configuration files in a directory inherit the owner only when all non-config files in that module agree.
    private static func assignConfigurationFiles(
        in modules: [OrganismModule],
        byModule: [String: [OrganismFile]],
        fileOwner: inout [String: String]
    ) {
        for module in modules {
            let files = byModule[module.id] ?? []
            let nonConfig = files.filter { !SourceImportIndex.isConfiguration($0.filePath) }
            let claims = Set(nonConfig.map { fileOwner[$0.id] ?? "" })
            let owner = (claims.count == 1 ? claims.first : nil) ?? ""
            for file in files where SourceImportIndex.isConfiguration(file.filePath) {
                if owner.isEmpty {
                    fileOwner.removeValue(forKey: file.id)
                } else {
                    fileOwner[file.id] = owner
                }
            }
        }
    }

    private static func unanimousModuleOwners(
        modules: [OrganismModule],
        byModule: [String: [OrganismFile]],
        fileOwner: [String: String]
    ) -> [String: String] {
        modules.reduce(into: [String: String]()) { result, module in
            let members = (byModule[module.id] ?? []).filter { !SourceImportIndex.isConfiguration($0.filePath) }
            let claims = Set(members.map { fileOwner[$0.id] ?? "" })
            if claims.count == 1, let id = claims.first, !id.isEmpty { result[module.id] = id }
        }
    }

    static let manifestNames: Set<String> = [
        "go.mod", "Package.swift", "Cargo.toml", "package.json", "pyproject.toml", "pom.xml", "build.gradle",
    ]

    private static func isManifest(_ file: OrganismFile) -> Bool {
        manifestNames.contains(file.name)
    }

    /// The entry points each organ owns, by organ id. An entry point follows its function when that function is
    /// pinned to an organ, else its file when a directory was split, else its module.
    static func entryPoints(
        of groups: [OrganismOrganGroup],
        modules: [OrganismModule],
        files: [OrganismFile] = []
    ) -> [String: [OrganismEntryPoint]] {
        var owner: [String: String] = [:]
        var fileOwnerByPath: [String: String] = [:]
        let filesById = Dictionary(uniqueKeysWithValues: files.map { ($0.id, $0) })
        for group in groups {
            for id in group.moduleIds + (group.functionIds ?? []) { owner[id] = group.id }
            for fileId in group.fileIds ?? [] {
                if let path = filesById[fileId]?.filePath { fileOwnerByPath[path] = group.id }
            }
        }
        var owned: [String: [OrganismEntryPoint]] = [:]
        for module in modules {
            for entry in module.entryPoints {
                guard let key = entry.functionId.flatMap({ owner[$0] })
                    ?? fileOwnerByPath[entry.filePath]
                    ?? owner[module.id] else { continue }
                owned[key, default: []].append(entry)
            }
        }
        return owned
    }

    static func evidence(entryPoints: [OrganismEntryPoint], files: [OrganismFile]) -> OrganismBoundaryEvidence {
        let entries = entryPoints.sorted { $0.id < $1.id }
        let names = Set(entries.map(\.name)).sorted()
        let manifests = files.filter(isManifest).map(\.filePath).sorted()
        let responsibility: String
        if !names.isEmpty {
            responsibility = "Provides entry points " + names.prefix(4).joined(separator: ", ")
                + (names.count > 4 ? " and \(names.count - 4) more." : ".")
        } else {
            responsibility = "Responsibility unresolved. No entry point identified."
        }
        return OrganismBoundaryEvidence(
            fileIds: files.map(\.id).sorted(), manifestPaths: manifests,
            entryPointIds: entries.map(\.id), responsibility: responsibility
        )
    }

    /// Sets each organ's `center` and `radius` to the sphere that holds its modules (and split files) at their positions.
    public static func measure(
        _ groups: [OrganismOrganGroup],
        modulePositions: [String: OrganismNodePlacement],
        filePositions: [String: OrganismNodePlacement] = [:],
        files: [OrganismFile] = []
    ) -> [OrganismOrganGroup] {
        let filesById = Dictionary(uniqueKeysWithValues: files.map { ($0.id, $0) })
        return groups.map { group in
            var measured = group
            let modSet = Set(group.moduleIds)
            var placements = group.moduleIds.compactMap { modulePositions[$0] }
            if let fids = group.fileIds {
                let splitPlacements = fids.compactMap { fid -> OrganismNodePlacement? in
                    if !modSet.isEmpty, let file = filesById[fid], modSet.contains(file.moduleId) {
                        return nil
                    }
                    return filePositions[fid]
                }
                placements.append(contentsOf: splitPlacements)
            }
            guard !placements.isEmpty else { return measured }
            var sum = OrganismVec3.zero
            var weight = 0.0
            for placement in placements {
                let w = max(0.1, placement.radius * placement.radius * placement.radius)
                sum = sum + placement.position * w
                weight += w
            }
            let center = sum * (1.0 / weight)
            measured.center = center
            let rawRadius = placements.map { $0.position.distance(to: center) + $0.radius }.max() ?? 0
            measured.radius = group.moduleIds.isEmpty ? max(rawRadius, 1.8) : rawRadius
            return measured
        }
    }
}
