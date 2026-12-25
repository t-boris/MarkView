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
        files: [String: IndexedSourceFile], links: SourceLinks, relations: [IndexedSourceRelation], configurations: [String: String]
    ) -> [IndexedSourceGroup] {
        let declared = SourceImportIndex(files: files.keys, configurations: configurations)
        var members: [Candidate: [String]] = [:]
        var sites: [Candidate: Set<OrganismSourceLocation>] = [:]
        let packages = packageMembership(files: files, modules: declared.goModules)
        let script = scriptMembership(declared.packages, files: Set(files.keys), relations: relations)
        for (path, membership) in packages where script[path]?.explicit != true {
            let (owner, moduleSite) = membership
            members[owner, default: []].append(path)
            if let moduleSite { sites[owner, default: []].insert(moduleSite) }
            if let declaration = files[path]?.package {
                sites[owner, default: []].insert(declaration.site)
                if let line = declaration.commandLine {
                    sites[owner, default: []].insert(.init(filePath: path, line: line))
                }
            }
        }

        for (path, membership) in script where membership.explicit || packages[path] == nil {
            members[membership.owner, default: []].append(path)
            sites[membership.owner, default: []].formUnion(membership.evidence)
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
        return classifiedGroups(members: members, sites: sites, files: files, links: links, relations: relations)
    }

    private static func classifiedGroups(
        members: [Candidate: [String]], sites: [Candidate: Set<OrganismSourceLocation>],
        files: [String: IndexedSourceFile], links: SourceLinks, relations: [IndexedSourceRelation]
    ) -> [IndexedSourceGroup] {
        let owner = Dictionary(uniqueKeysWithValues: members.flatMap { group, paths in paths.map { ($0, group) } })
        var consumers: [Candidate: [Candidate: OrganismSourceLocation]] = [:]
        for relation in relations where relation.kind != .calls {
            guard let from = owner[relation.source.filePath], let to = owner[relation.targetPath], from != to else { continue }
            if consumers[to]?[from] == nil { consumers[to, default: [:]][from] = relation.source }
        }
        return members.map { group, paths in
            let evidence = (sites[group] ?? []).sorted(by: evidenceOrder)
            let sources = paths.sorted()
            let role = SourceIndexLayers.classify(sources, files: files, imports: links.imports)
                ?? SourceIndexLayers.shared(consumers[group, default: [:]].values, paths: sources, files: files)
            return IndexedSourceGroup(id: group.id, name: group.name, paths: sources, evidence: evidence,
                                      layer: role?.name, layerEvidence: role?.sites)
        }.sorted { ($0.name, $0.id) < ($1.name, $1.id) }
    }

    private static func evidenceOrder(_ left: OrganismSourceLocation, _ right: OrganismSourceLocation) -> Bool {
        func rank(_ site: OrganismSourceLocation) -> Int {
            (site.filePath as NSString).lastPathComponent == "go.mod" ? 0 : 1
        }
        return (rank(left), left.filePath, left.line) < (rank(right), right.filePath, right.line)
    }

    private static func scriptMembership(
        _ packages: ScriptPackages, files: Set<String>, relations: [IndexedSourceRelation]
    ) -> [String: (owner: Candidate, evidence: Set<OrganismSourceLocation>, explicit: Bool)] {
        let entries = packages.entryPoints(in: files)
        guard !entries.isEmpty else { return [:] }
        let scriptFiles = files.filter { ["javascript", "typescript", "html", "css"].contains(OrganismModelBuilder.detectLanguage(for: $0)) }
        let imports = Dictionary(grouping: relations.filter { $0.kind == .imports && scriptFiles.contains($0.targetPath) },
                                 by: { $0.source.filePath })
        let anchors = Set(entries.flatMap(\.entries))
        var claims: [String: [Candidate]] = [:]
        var evidenceByOwner: [Candidate: Set<OrganismSourceLocation>] = [:]
        for (name, manifest, roots, evidence) in entries {
            let owner = Candidate(id: "package:" + manifest + ":" + name, name: name)
            evidenceByOwner[owner] = evidence
            var seen = Set<String>()
            var queue = roots.sorted()
            while let path = queue.popLast() {
                guard seen.insert(path).inserted else { continue }
                claims[path, default: []].append(owner)
                for link in imports[path] ?? [] where !anchors.contains(link.targetPath) { queue.append(link.targetPath) }
            }
        }
        var result: [String: (owner: Candidate, evidence: Set<OrganismSourceLocation>, explicit: Bool)] = [:]
        for (path, owners) in claims {
            guard owners.count == 1, let owner = owners.first, let evidence = evidenceByOwner[owner] else { continue }
            result[path] = (owner, evidence, anchors.contains(path))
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
    ) -> [String: (Candidate, OrganismSourceLocation?)] {
        var pathsByPackage: [String: [String]] = [:]
        var rootModules: [String: SourceImportIndex.Home] = [:]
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
            let id = "go:\(importName):\(package.name)"
            pathsByPackage[id, default: []].append(path)
            if let module, location == module.folder { rootModules[id] = module }
        }
        var result: [String: (Candidate, OrganismSourceLocation?)] = [:]
        for (id, paths) in pathsByPackage {
            let declarations = paths.compactMap { files[$0]?.package }
            guard let package = declarations.first else { continue }
            let documented = Set(declarations.compactMap(\.command))
            let module = rootModules[id]
            let name = package.name == "main" ? executableName(documented: documented, module: module) : package.name
            let site = module.map { mod in
                OrganismSourceLocation(filePath: mod.folder.isEmpty ? "go.mod" : mod.folder + "/go.mod", line: mod.line)
            }
            for path in paths { result[path] = (Candidate(id: id, name: name), site) }
        }
        return result
    }

    private static func executableName(documented: Set<String>, module: SourceImportIndex.Home?) -> String {
        if documented.count == 1, let name = documented.first { return name }
        // A root command has the identity explicitly declared in its go.mod.
        if documented.isEmpty, let name = module?.name.split(separator: "/").last { return String(name) }
        return "Go executable"
    }
}


/// Limited to source declarations and imported APIs. Each assignment retains the sites that support it.
enum SourceIndexLayers {
    struct Role {
        let name: String
        let sites: [OrganismSourceLocation]
    }

    private static let importRoles: [String: String] = [
        "SwiftUI": "presentation", "AppKit": "presentation", "UIKit": "presentation",
        "react-dom": "presentation", "react-dom/client": "presentation", "vue": "presentation", "svelte": "presentation",
        "github.com/spf13/cobra": "presentation", "github.com/urfave/cli/v2": "presentation",
        "database/sql": "data", "CoreData": "data", "SwiftData": "data", "SQLite3": "data", "GRDB": "data",
        "github.com/jackc/pgx/v5": "data", "github.com/jackc/pgx/v5/pgxpool": "data", "gorm.io/gorm": "data",
        "github.com/redis/go-redis/v9": "data", "better-sqlite3": "data", "pg": "data", "@prisma/client": "data",
        "sqlalchemy": "data", "sqlite3": "data",
        "github.com/nats-io/nats.go": "integration", "google.golang.org/grpc": "integration",
        "axios": "integration", "requests": "integration", "httpx": "integration",
        "node:child_process": "infrastructure", "child_process": "infrastructure", "os/exec": "infrastructure",
    ]
    private static let testModules: Set<String> = ["testing", "XCTest", "Testing", "vitest", "@jest/globals"]
    private static let computations: Set<String> = ["calculate", "compute", "evaluate", "simulate", "backtest", "replay"]

    static func classify(
        _ paths: [String], files: [String: IndexedSourceFile], imports: [String: [SourceImport]]
    ) -> Role? {
        var frameworkSites: [String: [String: OrganismSourceLocation]] = [:]
        var entryPoints: [OrganismSourceLocation] = []
        var calculations: [OrganismSourceLocation] = []
        for path in paths {
            let dependencies = imports[path] ?? []
            guard let file = files[path], !dependencies.contains(where: { testModules.contains($0.name) }) else { continue }
            for item in dependencies {
                guard case .package = item.target, let role = importRoles[item.name] else { continue }
                frameworkSites[role, default: [:]][path] = .init(filePath: path, line: item.line)
            }
            if file.package?.name == "main", let entry = file.symbols.first(where: {
                $0.kind == .function && $0.container == nil && $0.name == "main"
            }) {
                entryPoints.append(.init(filePath: path, line: entry.startLine))
            }
            if let symbol = file.symbols.first(where: isComputation) {
                calculations.append(.init(filePath: path, line: symbol.startLine))
            }
        }
        let ranked = frameworkSites.sorted { ($1.value.count, $0.key) < ($0.value.count, $1.key) }
        if let best = ranked.first, best.key == "presentation", best.value.count != ranked.dropFirst().first?.value.count {
            return role(best.key, sites: best.value.values)
        }
        // A command with a real program entry point coordinates its runtime even when it uses a bus or a database.
        if !entryPoints.isEmpty { return role("application", sites: entryPoints) }
        if let best = ranked.first, best.value.count != ranked.dropFirst().first?.value.count {
            return role(best.key, sites: best.value.values)
        }
        if ranked.isEmpty && calculations.count >= 2 { return role("domain", sites: calculations) }
        return nil
    }

    static func shared(
        _ consumers: some Collection<OrganismSourceLocation>, paths: [String], files: [String: IndexedSourceFile]
    ) -> Role? {
        guard consumers.count >= 2,
              let declaration = paths.lazy.compactMap({ files[$0]?.symbols.first { $0.kind == .type } }).first else { return nil }
        let used = role("platform", sites: consumers).sites
        return Role(name: "platform", sites: [.init(filePath: declaration.path, line: declaration.startLine)] + used)
    }

    private static func isComputation(_ symbol: StaticSymbol) -> Bool {
        guard symbol.kind == .function || symbol.kind == .method,
              let verb = OrganismTextScan.identifierTokens(symbol.name).first else { return false }
        return computations.contains(verb)
    }

    private static func role(_ name: String, sites: some Sequence<OrganismSourceLocation>) -> Role {
        let ordered = sites.sorted { ($0.filePath, $0.line) < ($1.filePath, $1.line) }
        return Role(name: name, sites: Array(ordered.prefix(4)))
    }
}
