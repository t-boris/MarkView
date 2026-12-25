import Foundation

/// Component proposals based on explicit package declarations and corroborated symbol families.
enum SourceIndexGroups {
    private struct Candidate: Hashable {
        let id: String
        let name: String
    }

    private static let firstWord = OrganismRegex.compile(#"^([A-Z][a-z0-9]+|[A-Z]{2,}(?=[A-Z][a-z]|$))"#)
    private static let generic: Set<String> = ["App", "Default", "Main", "Shared", "Base", "Core", "Common", "Mock", "Test"]

    static func make(
        files: [String: IndexedSourceFile], relations: [IndexedSourceRelation], configurations: [String: String]
    ) -> [IndexedSourceGroup] {
        let declared = SourceImportIndex(files: files.keys, configurations: configurations)
        var members: [Candidate: [String]] = [:]
        var sites: [Candidate: Set<OrganismSourceLocation>] = [:]
        let packages = packageMembership(files: files, modules: declared.goModules)
        let script = scriptMembership(declared.packages, files: Set(files.keys), relations: relations)
        for (path, owner) in packages where script[path]?.explicit != true {
            members[owner, default: []].append(path)
            if let declaration = files[path]?.package {
                sites[owner, default: []].insert(declaration.site)
                if let line = declaration.commandLine {
                    sites[owner, default: []].insert(.init(filePath: path, line: line))
                }
            }
        }

        for (path, membership) in script where membership.explicit || packages[path] == nil {
            members[membership.owner, default: []].append(path)
            sites[membership.owner, default: []].insert(.init(filePath: membership.manifest, line: 1))
        }
        let unresolved = files.filter { packages[$0.key] == nil && script[$0.key] == nil }
        let words = unresolved.mapValues(families)
        var proposals: [String: [String: Set<OrganismSourceLocation>]] = [:]
        for link in relations where link.source.filePath != link.targetPath {
            let path = link.source.filePath
            guard let left = words[path], let right = words[link.targetPath] else { continue }
            for name in Set(left.keys).intersection(right.keys) {
                guard let a = left[name], let b = right[name] else { continue }
                proposals[path, default: [:]][name, default: []].formUnion([a, b, link.source])
                proposals[link.targetPath, default: [:]][name, default: []].formUnion([a, b, link.source])
            }
        }
        for (path, choices) in proposals {
            let ranked = choices.sorted { ($1.value.count, $0.key) < ($0.value.count, $1.key) }
            guard let best = ranked.first, ranked.dropFirst().first?.value.count != best.value.count else { continue }
            let group = Candidate(id: "family:\(best.key)", name: best.key)
            members[group, default: []].append(path)
            sites[group, default: []].formUnion(best.value)
        }
        return members.map { group, paths in
            IndexedSourceGroup(id: group.id, name: group.name, paths: paths.sorted(),
                               evidence: (sites[group] ?? []).sorted { ($0.filePath, $0.line) < ($1.filePath, $1.line) })
        }.sorted { ($0.name, $0.id) < ($1.name, $1.id) }
    }

    private static func scriptMembership(
        _ packages: ScriptPackages, files: Set<String>, relations: [IndexedSourceRelation]
    ) -> [String: (owner: Candidate, manifest: String, explicit: Bool)] {
        let entries = packages.entryPoints(in: files)
        guard !entries.isEmpty else { return [:] }
        let scriptFiles = files.filter { ["javascript", "typescript", "html", "css"].contains(OrganismModelBuilder.detectLanguage(for: $0)) }
        let imports = Dictionary(grouping: relations.filter { $0.kind == .imports && scriptFiles.contains($0.targetPath) },
                                 by: { $0.source.filePath })
        let anchors = Set(entries.flatMap(\.entries))
        var claims: [String: [Candidate]] = [:]
        var manifests: [Candidate: String] = [:]
        for (name, manifest, roots) in entries {
            let owner = Candidate(id: "package:" + manifest + ":" + name, name: name)
            manifests[owner] = manifest
            var seen = Set<String>()
            var queue = roots.sorted()
            while let path = queue.popLast() {
                guard seen.insert(path).inserted else { continue }
                claims[path, default: []].append(owner)
                for link in imports[path] ?? [] where !anchors.contains(link.targetPath) { queue.append(link.targetPath) }
            }
        }
        var result: [String: (owner: Candidate, manifest: String, explicit: Bool)] = [:]
        for (path, owners) in claims {
            guard owners.count == 1, let owner = owners.first, let manifest = manifests[owner] else { continue }
            result[path] = (owner, manifest, anchors.contains(path))
        }
        return result
    }

    private static func families(_ file: IndexedSourceFile) -> [String: OrganismSourceLocation] {
        guard let firstWord else { return [:] }
        var found: [String: OrganismSourceLocation] = [:]
        for symbol in file.symbols where symbol.kind == .type || symbol.kind == .method {
            let container = symbol.container?.split(separator: ".").first.map(String.init) ?? symbol.name
            guard let word = OrganismRegex.firstGroup(firstWord, in: container),
                  word.count >= 2, !generic.contains(word) else { continue }
            found[word] = .init(filePath: symbol.path, line: symbol.startLine)
        }
        return found
    }

    private static func packageMembership(
        files: [String: IndexedSourceFile], modules: [SourceImportIndex.Home]
    ) -> [String: Candidate] {
        var pathsByPackage: [String: [String]] = [:]
        for (path, file) in files {
            guard let package = file.package else { continue }
            // Go's declared packages are scoped by the toolchain's package import path.
            let location = (path as NSString).deletingLastPathComponent
            let module = modules.filter {
                $0.folder.isEmpty || $0.folder == location || location.hasPrefix($0.folder + "/")
            }.max { $0.folder.count < $1.folder.count }
            let suffix = module.map { String(location.dropFirst($0.folder.count)).trimmingCharacters(in: CharacterSet(charactersIn: "/")) }
            let importName = [module?.name ?? "", suffix ?? ""].filter { !$0.isEmpty }.joined(separator: "/")
            guard !importName.isEmpty else { continue }
            pathsByPackage["go:\(importName):\(package.name)", default: []].append(path)
        }
        var result: [String: Candidate] = [:]
        for (id, paths) in pathsByPackage {
            let declarations = paths.compactMap { files[$0]?.package }
            guard let package = declarations.first else { continue }
            let documented = Set(declarations.compactMap(\.command))
            let name = package.name == "main"
                ? (documented.count == 1 ? documented.first ?? "Go executable" : "Go executable")
                : package.name
            for path in paths { result[path] = Candidate(id: id, name: name) }
        }
        return result
    }
}
