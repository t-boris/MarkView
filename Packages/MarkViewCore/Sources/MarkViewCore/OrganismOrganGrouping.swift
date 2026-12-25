/// Groups modules into organs: the folders of one component (a service, an application, a package family).
/// An organ keeps its modules together in space whatever system each of them belongs to.
public enum OrganismOrganGrouping {

    /// Folders whose every sub-folder is a component of its own: one service, one application, one command.
    /// Folders that only hold the code of the folder above them and name nothing by themselves.
    private static let bareContainers: Set<String> = ["src", "lib", "source", "sources", "pkg", "internal"]

    private static let componentContainers: Set<String> = [
        "services", "service", "apps", "applications", "cmd", "plugins", "crates", "microservices", "lambdas",
        "functions", "projects",
    ]

    private struct Draft {
        var prefix: [String]
        var modules: [OrganismModule]
    }

    private struct Organ {
        /// The folders of the organ: one, or one per layer when a feature lives in several layer folders.
        var prefixes: [[String]]
        var modules: [OrganismModule]
    }

    /// One folder under division: the modules it holds itself, those in each sub-folder and what kind of folder it is.
    private struct Folder {
        let draft: Draft
        var direct: [OrganismModule] = []
        var children: [String: [OrganismModule]] = [:]
        /// The folder is one component of a folder of components.
        let isComponent: Bool
        /// Every sub-folder of this folder is a component.
        let holdsComponents: Bool
        /// The sub-folders that are layers repeating the same feature names.
        var layers: [String] = []

        var depth: Int { draft.prefix.count }

        init(_ draft: Draft) {
            self.draft = draft
            let depth = draft.prefix.count
            for module in draft.modules {
                let segs = OrganismOrganGrouping.segments(module)
                if segs.count > depth { children[segs[depth], default: []].append(module) } else { direct.append(module) }
            }
            isComponent = depth >= 2 && componentContainers.contains(draft.prefix[depth - 2].lowercased())
            holdsComponents = componentContainers.contains((draft.prefix.last ?? "").lowercased())
            if !holdsComponents { layers = OrganismOrganGrouping.mirroredLayers(children: children, depth: depth) }
        }
    }

    /// Divides the module tree into organs, folder by folder from the top.
    private struct Partition {
        let filesByModule: [String: [OrganismFile]]
        /// Modules with entry points or a manifest of their own.
        let independent: Set<String>
        /// The largest folder that stays one organ without another reason to divide it.
        let maxSize: Int
        private var organs: [Organ] = []
        private var pending: [Draft]

        init(modules: [OrganismModule], filesByModule: [String: [OrganismFile]]) {
            self.filesByModule = filesByModule
            independent = Set(modules.filter { module in
                !module.entryPoints.isEmpty || (filesByModule[module.id] ?? []).contains(where: isManifest)
            }.map(\.id))
            maxSize = max(6, Int((Double(modules.count) * 0.12).rounded(.up)))
            pending = [Draft(prefix: [], modules: modules)]
        }

        mutating func divided() -> [Organ] {
            while let draft = pending.popLast() { divide(Folder(draft)) }
            return organs
        }

        private mutating func divide(_ folder: Folder) {
            let prefix = folder.draft.prefix
            // A folder with a single sub-folder and nothing of its own is a path, not an organ: follow it.
            if !folder.isComponent, folder.direct.isEmpty, folder.children.count == 1,
               let only = folder.children.first, folder.depth < 12 {
                pending.append(Draft(prefix: prefix + [only.key], modules: only.value))
                return
            }
            guard mustDivide(folder) else {
                organs.append(Organ(prefixes: [prefix], modules: folder.draft.modules))
                return
            }

            var rest = folder.direct
            var remaining = folder.children
            // Layer folders that repeat each other's sub-folder names: one organ per repeated name.
            if folder.layers.count >= 2 {
                addFeatureOrgans(of: folder, remaining: &remaining, rest: &rest)
            }
            addSubfolders(remaining, of: folder, rest: &rest)
            if !rest.isEmpty { organs.append(Organ(prefixes: [prefix], modules: rest)) }
        }

        private func mustDivide(_ folder: Folder) -> Bool {
            guard !folder.children.isEmpty, folder.depth < 12 else { return false }
            return folder.draft.prefix.isEmpty || folder.holdsComponents || folder.layers.count >= 2
                || hasNestedBoundary(folder) || folder.draft.modules.count > maxSize
        }

        private func hasManifest(_ module: OrganismModule) -> Bool {
            (filesByModule[module.id] ?? []).contains(where: isManifest)
        }

        /// A nested manifest owns its subtree even in a small monorepo. Keep a service's
        /// non-deployable helper packages with it, including packages with public handlers.
        private func hasNestedBoundary(_ folder: Folder) -> Bool {
            let ownsManifest = folder.direct.contains(where: hasManifest)
            let handlersSeparate = !folder.isComponent && !ownsManifest
            return folder.children.values.joined().contains { module in
                (handlersSeparate && independent.contains(module.id)) || hasManifest(module)
            }
        }

        private mutating func addFeatureOrgans(
            of folder: Folder,
            remaining: inout [String: [OrganismModule]],
            rest: inout [OrganismModule]
        ) {
            var byFeature: [String: [(layer: String, module: OrganismModule)]] = [:]
            for layer in folder.layers {
                for module in folder.children[layer] ?? [] {
                    let segs = OrganismOrganGrouping.segments(module)
                    if segs.count > folder.depth + 1 {
                        byFeature[segs[folder.depth + 1], default: []].append((layer, module))
                    } else {
                        rest.append(module)
                    }
                }
                remaining[layer] = nil
            }
            for feature in byFeature.keys.sorted() {
                let members = byFeature[feature] ?? []
                guard members.count >= 2 else {
                    rest.append(contentsOf: members.map(\.module))
                    continue
                }
                let usedLayers = Set(members.map(\.layer)).sorted()
                organs.append(Organ(
                    prefixes: usedLayers.map { folder.draft.prefix + [$0, feature] },
                    modules: members.map(\.module)
                ))
            }
        }

        /// Queues the sub-folders that become organs of their own; the others stay with the folder.
        private mutating func addSubfolders(
            _ subfolders: [String: [OrganismModule]],
            of folder: Folder,
            rest: inout [OrganismModule]
        ) {
            for key in subfolders.keys.sorted() {
                let members = subfolders[key] ?? []
                if folder.holdsComponents || members.count >= 2 || members.contains(where: { independent.contains($0.id) }) {
                    pending.append(Draft(prefix: folder.draft.prefix + [key], modules: members))
                } else {
                    rest.append(contentsOf: members)
                }
            }
        }
    }

    /// Uses the indexed proposals while retaining the fine-grained IDs used by layouts and recordings.
    static func group(model: OrganismProgramModel) -> [OrganismOrganGroup] {
        guard let logical = model.sourceGroups else { return group(modules: model.modules, files: model.files) }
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
            var group = OrganismOrganGroup(id: id.isEmpty ? "organ:unassigned" : "organ:" + anchor,
                                           name: proposal?.name ?? "Unassigned code", paths: files.map(\.filePath).sorted(),
                                           moduleIds: modules.map(\.id).sorted(), loc: modules.reduce(0) { $0 + $1.loc })
            group.evidence = evidence(entryPoints: modules.flatMap(\.entryPoints), files: files)
            if let proposal {
                let declarations = proposal.evidence.prefix(4).map { "\($0.filePath):\($0.line)" }
                group.evidence?.responsibility = "Source evidence " + declarations.joined(separator: ", ")
            }
            return group
        }
    }

    /// Returns the organs of `modules`, ordered by id. Every module belongs to exactly one organ.
    ///
    /// A folder is one organ while it is small. A larger folder is divided along its sub-folders: a sub-folder with
    /// several modules becomes an organ (and is divided again when it is large), and the single modules left over
    /// stay together as the organ of the folder itself. Under a folder of components every sub-folder is an organ.
    /// When sub-folders are layers that repeat the same feature names (`Models/X` and `Views/X`), the feature is
    /// the organ.
    public static func group(
        modules: [OrganismModule],
        files: [OrganismFile] = []
    ) -> [OrganismOrganGroup] {
        guard !modules.isEmpty else { return [] }
        let filesByModule = Dictionary(grouping: files, by: \.moduleId)
        var partition = Partition(modules: modules, filesByModule: filesByModule)
        let organs = partition.divided()
        return zip(organs, displayNames(of: organs))
            .map { makeGroup($0, name: $1, filesByModule: filesByModule) }
            .sorted { $0.id < $1.id }
    }

    private static func segments(_ module: OrganismModule) -> [String] {
        module.modulePath == "." || module.modulePath.isEmpty
            ? []
            : module.modulePath.split(separator: "/").map(String.init)
    }

    /// Names each organ by its folder. A bare container folder ("renderer/src") says nothing, so the organ takes
    /// the folder above it ("renderer"); the organ of the top folder is the "app root". Organs that would share a
    /// name take one more folder of their path each, until the names differ or the paths end.
    private static func displayNames(of organs: [Organ]) -> [String] {
        var taken = organs.map(segmentCount)
        var names = organs.indices.map { displayName(organs[$0], taking: taken[$0]) }
        while true {
            var count: [String: Int] = [:]
            for name in names { count[name.lowercased(), default: 0] += 1 }
            var grew = false
            for index in organs.indices where (count[names[index].lowercased()] ?? 0) > 1 {
                guard taken[index] < (organs[index].prefixes.first ?? []).count else { continue }
                taken[index] += 1
                names[index] = displayName(organs[index], taking: taken[index])
                grew = true
            }
            if !grew { return names }
        }
    }

    private static func segmentCount(_ organ: Organ) -> Int {
        let prefix = organ.prefixes.first ?? []
        guard let leaf = prefix.last else { return 0 }
        return prefix.count >= 2 && bareContainers.contains(leaf.lowercased()) ? 2 : 1
    }

    private static func displayName(_ organ: Organ, taking count: Int) -> String {
        let prefix = organ.prefixes.first ?? []
        guard let leaf = prefix.last else { return "app root" }
        let bare = prefix.count >= 2 && bareContainers.contains(leaf.lowercased())
        let used = prefix.suffix(min(count, prefix.count)).dropLast(bare ? 1 : 0)
        return used.joined(separator: "/")
    }

    private static func makeGroup(
        _ organ: Organ,
        name: String,
        filesByModule: [String: [OrganismFile]]
    ) -> OrganismOrganGroup {
        let paths = organ.prefixes.map { $0.isEmpty ? "." : $0.joined(separator: "/") }
        // Escape the separator so a literal "+" in a folder cannot alias two joined layers.
        let key = paths.map { $0.replacingOccurrences(of: "%", with: "%25").replacingOccurrences(of: "+", with: "%2B") }
        var group = OrganismOrganGroup(
            id: "organ:\(key.joined(separator: "+"))",
            name: name,
            paths: paths,
            moduleIds: organ.modules.map(\.id).sorted(),
            loc: organ.modules.reduce(0) { $0 + $1.loc }
        )
        group.evidence = evidence(
            entryPoints: organ.modules.flatMap(\.entryPoints), files: organ.modules.flatMap { filesByModule[$0.id] ?? [] }
        )
        return group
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

    /// The sub-folders of one folder that are layers of the same features: each shares at least three sub-folder
    /// names and at least half of its own with another. Models and Views need just one match.
    private static func mirroredLayers(children: [String: [OrganismModule]], depth: Int) -> [String] {
        var names: [String: Set<String>] = [:]
        for (key, members) in children {
            let features = members.map(segments).filter { $0.count > depth + 1 }.map { $0[depth + 1] }
            if !features.isEmpty { names[key] = Set(features) }
        }
        let keys = names.keys.sorted()
        var layers = Set<String>()
        for (i, a) in keys.enumerated() {
            for b in keys[(i + 1)...] where areMirrored((a, names[a] ?? []), (b, names[b] ?? [])) {
                layers.insert(a)
                layers.insert(b)
            }
        }
        return layers.sorted()
    }

    private static func areMirrored(
        _ a: (folder: String, features: Set<String>),
        _ b: (folder: String, features: Set<String>)
    ) -> Bool {
        let common = a.features.intersection(b.features).count
        if common > 0, Set([a.folder.lowercased(), b.folder.lowercased()]) == ["models", "views"] { return true }
        return common >= 3 && Double(common) >= Double(min(a.features.count, b.features.count)) * 0.5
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
