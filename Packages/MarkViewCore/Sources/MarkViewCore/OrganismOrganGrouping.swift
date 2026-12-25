import Foundation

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
