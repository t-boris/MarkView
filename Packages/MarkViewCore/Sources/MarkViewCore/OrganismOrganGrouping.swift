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
        var owner = model.modules.reduce(into: [String: String]()) { result, module in
            let members = (byModule[module.id] ?? []).filter { member in
                !SourceImportIndex.isConfiguration(member.filePath)
            }
            let claims = Set(members.map { byPath[$0.filePath] ?? "" })
            if claims.count == 1, let id = claims.first, !id.isEmpty { result[module.id] = id }
        }
        let primary = Dictionary(grouping: model.modules.filter { module in
            module.entryPoints.contains { $0.kind == "programEntry" }
        }, by: { owner[$0.id] ?? "" })
        let consumers = Dictionary(grouping: model.moduleVessels.filter { $0.confidence == .confirmed }, by: \.targetModuleId)
        let callable = Set(model.functions.map(\.moduleId))
        // A helper with one importing executable can appear in that executable's organ. Shared or independent code keeps its boundary.
        for (target, links) in consumers {
            let sources = Set(links.map(\.sourceModuleId))
            guard callable.contains(target), sources.count == 1, let source = sources.first,
                  let component = owner[source], primary[component]?.contains(where: { $0.id == source }) == true,
                  let old = owner[target], primary[old] == nil else { continue }
            owner[target] = component
        }
        // Apply the AI proposal before manual boundary rules. Every contributing
        // source file must agree. Never move unrelated cells in a mixed module.
        let proposals = model.organProposals ?? []
        let claims = Dictionary(grouping: proposals.flatMap { proposal in
            proposal.paths.map { ($0, "purpose:" + proposal.id) }
        }, by: { $0.0 })
        for module in model.modules where !claims.isEmpty {
            let paths = (byModule[module.id] ?? []).map(\.filePath).filter { !SourceImportIndex.isConfiguration($0) }
            let proposed = Set(paths.flatMap { claims[$0]?.map { $0.1 } ?? [""] })
            if proposed.count == 1, let id = proposed.first, !id.isEmpty { owner[module.id] = id }
        }
        let grouped = Dictionary(grouping: model.modules) { owner[$0.id] ?? "" }
        return grouped.keys.sorted().compactMap { id in
            guard let modules = grouped[id] else { return nil }
            let files = modules.flatMap { byModule[$0.id] ?? [] }
            let proposal = byID[id]
            let anchor = (primary[id]?.first ?? modules.first)?.modulePath ?? "."
            var group = OrganismOrganGroup(id: id.isEmpty ? unassignedID : "organ:" + anchor,
                                           name: proposal?.name ?? "Unassigned code", paths: files.map(\.filePath).sorted(),
                                           moduleIds: modules.map(\.id).sorted(), loc: modules.reduce(0) { $0 + $1.loc })
            group.evidence = evidence(entryPoints: modules.flatMap(\.entryPoints), files: files)
            if let proposal {
                let declarations = proposal.evidence.prefix(4).map { "\($0.filePath):\($0.line)" }
                let evidence = "Source evidence " + declarations.joined(separator: ", ")
                if modules.contains(where: { !$0.entryPoints.isEmpty }) {
                    group.evidence?.responsibility += " " + evidence
                } else {
                    group.evidence?.responsibility = evidence
                }
            }
            if let organ = proposals.first(where: { "purpose:" + $0.id == id }) {
                group.id = "organ:purpose:" + organ.id
                group.name = organ.name
                group.runtimeSystem = organ.system
                group.runtimeRole = organ.role
                group.evidence?.responsibility = organ.purpose
            }
            return group
        }
    }

    static let manifestNames: Set<String> = [
        "go.mod", "Package.swift", "Cargo.toml", "package.json", "pyproject.toml", "pom.xml", "build.gradle",
    ]

    private static func isManifest(_ file: OrganismFile) -> Bool {
        manifestNames.contains(file.name)
    }

    /// The entry points each organ owns, by organ id. An entry point follows its function when that function is
    /// pinned to an organ. One without a function identity is known at module precision and stays with its module.
    static func entryPoints(of groups: [OrganismOrganGroup], modules: [OrganismModule]) -> [String: [OrganismEntryPoint]] {
        var owner: [String: String] = [:]
        for group in groups {
            for id in group.moduleIds + (group.functionIds ?? []) { owner[id] = group.id }
        }
        var owned: [String: [OrganismEntryPoint]] = [:]
        for module in modules {
            for entry in module.entryPoints {
                guard let key = entry.functionId.flatMap({ owner[$0] }) ?? owner[module.id] else { continue }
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

    /// Sets each organ's `center` and `radius` to the sphere that holds its modules at `modulePositions`.
    public static func measure(
        _ groups: [OrganismOrganGroup],
        modulePositions: [String: OrganismNodePlacement]
    ) -> [OrganismOrganGroup] {
        groups.map { group in
            var measured = group
            let placements = group.moduleIds.compactMap { modulePositions[$0] }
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
            measured.radius = placements.map { $0.position.distance(to: center) + $0.radius }.max() ?? 0
            return measured
        }
    }
}
