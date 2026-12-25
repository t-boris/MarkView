import Foundation

/// Systems proposed from the resolved links between files. Folders, name prefixes and manifests give no signal.
enum SourceIndexGroups {
    private struct Candidate: Hashable {
        let id: String
        let name: String
    }

    /// A file used by at least this many others serves the whole program, so it cannot decide where its users belong.
    private static func hubLimit(_ files: Int) -> Int { max(8, files / 70) }

    static func make(
        files: [String: IndexedSourceFile], links: SourceLinks, relations: [IndexedSourceRelation]
    ) -> [IndexedSourceGroup] {
        let paths = files.keys.sorted()
        let index = Dictionary(uniqueKeysWithValues: paths.enumerated().map { ($1, $0) })
        var weights: [Int: [Int: Double]] = [:]
        var users: [Int: Set<Int>] = [:]
        for relation in relations {
            guard let from = index[relation.source.filePath], let to = index[relation.targetPath], from != to else { continue }
            let (low, high) = (min(from, to), max(from, to))
            weights[low, default: [:]][high] = min(25, (weights[low]?[high] ?? 0) + (relation.kind == .calls ? 3 : 1))
            users[to, default: []].insert(from)
        }
        let limit = hubLimit(paths.count)
        let hubs = Set(users.filter { $0.value.count >= limit }.keys)
        let edges = weights.keys.sorted().flatMap { low in
            (weights[low] ?? [:]).sorted { $0.key < $1.key }.map { (low, $0.key, $0.value) }
        }
        let community = SourceCommunities.detect(
            count: paths.count, edges: edges.filter { !hubs.contains($0.0) && !hubs.contains($0.1) })

        let sizes = Dictionary(community.map { ($0, 1) }, uniquingKeysWith: +)
        var owner: [Int: Int] = [:]
        for node in paths.indices {
            let entry = files[paths[node]].map(hasProgramEntry) == true
            if sizes[community[node], default: 0] > 1 || entry { owner[node] = community[node] }
        }
        adopt(hubs.sorted(), edges: edges, owner: &owner, spare: paths.count)

        var members: [Int: [String]] = [:]
        for (node, group) in owner { members[group, default: []].append(paths[node]) }
        var proposed: [Candidate: [String]] = [:]
        var sites: [Candidate: Set<OrganismSourceLocation>] = [:]
        let linked = Dictionary(grouping: relations) { index[$0.source.filePath].flatMap { owner[$0] } ?? -1 }
        for (group, unsorted) in members {
            let member = Set(unsorted)
            let anchor = unsorted.max { left, right in
                let a = users[index[left] ?? -1]?.count ?? 0, b = users[index[right] ?? -1]?.count ?? 0
                return (a, right) < (b, left)
            } ?? ""
            let candidate = Candidate(id: "system:" + anchor, name: title(anchor, file: files[anchor]))
            proposed[candidate] = unsorted
            let inside = (linked[group] ?? []).filter { $0.source.filePath != $0.targetPath && member.contains($0.targetPath) }
            let ordered = inside.map(\.source).sorted { ($0.filePath, $0.line) < ($1.filePath, $1.line) }
            var found = Set(ordered.prefix(6))
            if found.isEmpty, let entry = files[anchor]?.symbols.first {
                found = [.init(filePath: anchor, line: entry.startLine)]
            }
            sites[candidate] = found
        }
        return classifiedGroups(members: proposed, sites: sites, files: files, links: links, relations: relations)
    }

    /// A shared file joins the system it exchanges the most with. Shared files that only use each other stay together.
    private static func adopt(_ hubs: [Int], edges: [(Int, Int, Double)], owner: inout [Int: Int], spare: Int) {
        var waiting = hubs
        while !waiting.isEmpty {
            var found: [Int: Int] = [:]
            for hub in waiting {
                var pull: [Int: Double] = [:]
                for (low, high, weight) in edges where low == hub || high == hub {
                    if let group = owner[low == hub ? high : low] { pull[group, default: 0] += weight }
                }
                found[hub] = pull.max { ($0.value, $1.key) < ($1.value, $0.key) }?.key
            }
            if found.isEmpty {
                for hub in waiting { owner[hub] = spare }
                return
            }
            owner.merge(found) { _, new in new }
            waiting.removeAll { found[$0] != nil }
        }
    }

    private static func hasProgramEntry(_ file: IndexedSourceFile) -> Bool {
        file.symbols.contains { $0.kind == .function && $0.container == nil && $0.name == "main" }
    }

    /// The first type the most used file declares, else that file's own name.
    private static func title(_ path: String, file: IndexedSourceFile?) -> String {
        file?.symbols.first { $0.kind == .type }?.name
            ?? ((path as NSString).lastPathComponent as NSString).deletingPathExtension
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
            let evidence = (sites[group] ?? []).sorted { ($0.filePath, $0.line) < ($1.filePath, $1.line) }
            let sources = paths.sorted()
            let role = SourceIndexLayers.classify(sources, files: files, imports: links.imports)
                ?? SourceIndexLayers.shared(consumers[group, default: [:]].values, paths: sources, files: files)
            return IndexedSourceGroup(id: group.id, name: group.name, paths: sources, evidence: evidence,
                                      layer: role?.name, layerEvidence: role?.sites)
        }.sorted { ($0.name, $0.id) < ($1.name, $1.id) }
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
