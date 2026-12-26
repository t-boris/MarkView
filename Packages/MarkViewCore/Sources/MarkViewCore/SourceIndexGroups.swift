import Foundation

/// Systems proposed from the resolved links between files. Folders, name prefixes and manifests give no signal.
enum SourceIndexGroups {
    private struct Candidate: Hashable {
        let id: String
        let name: String
    }

    /// 2 for files of one folder, 1.4 for folders side by side, 1 otherwise (and at the project root).
    private static func closeness(_ a: String, _ b: String) -> Double {
        let left = (a as NSString).deletingLastPathComponent, right = (b as NSString).deletingLastPathComponent
        guard !left.isEmpty, !right.isEmpty else { return 1 }
        if left == right { return 2 }
        let above = (left as NSString).deletingLastPathComponent
        return above.contains("/") && above == (right as NSString).deletingLastPathComponent ? 1.4 : 1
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
        // The path is one more hint, never a link of its own: what the code already ties is tied more firmly
        // when the files also lie together.
        for (low, linked) in weights {
            for (high, weight) in linked { weights[low]?[high] = weight * closeness(paths[low], paths[high]) }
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
        // A file that only uses shared files has no neighbour of its own to cluster with: it joins what it uses,
        // preferring what is not shared by everything.
        let orphans = paths.indices.filter { owner[$0] == nil }
        adopt(orphans, edges: edges.filter { !hubs.contains($0.0) && !hubs.contains($0.1) }, owner: &owner, spare: nil)
        adopt(orphans.filter { owner[$0] == nil }, edges: edges, owner: &owner, spare: nil)

        var members: [Int: [String]] = [:]
        for (node, group) in owner { members[group, default: []].append(paths[node]) }
        var proposed: [Candidate: [String]] = [:]
        var sites: [Candidate: Set<OrganismSourceLocation>] = [:]
        let linked = Dictionary(grouping: relations) { index[$0.source.filePath].flatMap { owner[$0] } ?? -1 }
        for (group, unsorted) in members {
            let member = Set(unsorted)
            // A file everything uses says nothing about what this group is for, so it does not name it.
            let specific = unsorted.filter { !hubs.contains(index[$0] ?? -1) }
            let anchor = (specific.isEmpty ? unsorted : specific).max { left, right in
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
        let named = renamed(proposed, files: files)
        return classifiedGroups(members: named.members, sites: Dictionary(uniqueKeysWithValues: sites.map { (named.of[$0.key] ?? $0.key, $0.value) }),
                                files: files, links: links, relations: relations)
    }

    /// Words that name what a type is in the code, not what it is about.
    private static let plain: Set<String> = ["Store", "View", "Model", "Manager", "Host", "Page", "File", "Files", "Source",
        "State", "Kind", "Type", "Value", "Item", "Data", "Info", "Error", "Result", "Request", "Response", "Context",
        "Service", "Handler", "Controller", "Coordinator", "Provider", "Factory", "Delegate", "Test", "Tests", "Mock",
        "Probe", "Window", "Main", "App", "Base", "Default", "New", "My", "The", "Web", "Id", "Url", "List", "Row", "Set"]

    /// `UIStudioMapPlanner` -> `UI`, `Studio`, `Map`, `Planner`.
    private static func words(_ name: String) -> [String] {
        var words: [String] = []
        var current = ""
        let letters = Array(name)
        for (index, letter) in letters.enumerated() {
            let boundary = letter == "_" || letter == "-"
                || (letter.isUppercase && !current.isEmpty && (current.last?.isUppercase == false
                    || (index + 1 < letters.count && letters[index + 1].isLowercase)))
            if boundary, !current.isEmpty { words.append(current); current = "" }
            if letter != "_" && letter != "-" { current.append(letter) }
        }
        if !current.isEmpty { words.append(current) }
        return words
    }

    /// A group takes the opening word or words its types share most, among those the other groups hardly use. With
    /// fewer than three types that agree it keeps the name of its most used type.
    private static func renamed(
        _ proposed: [Candidate: [String]], files: [String: IndexedSourceFile]
    ) -> (members: [Candidate: [String]], of: [Candidate: Candidate]) {
        var own: [Candidate: [String: Int]] = [:]
        var total: [String: Int] = [:]
        for (group, paths) in proposed {
            for path in paths {
                for symbol in files[path]?.symbols ?? [] where symbol.kind == .type {
                    let parts = words(symbol.name)
                    var prefixes: Set<String> = []
                    if let first = parts.first, first.count > 1, !plain.contains(first) { prefixes.insert(first) }
                    if parts.count > 1, !plain.contains(parts[1]), !plain.contains(parts[0]) { prefixes.insert(parts[0] + " " + parts[1]) }
                    for word in prefixes { own[group, default: [:]][word, default: 0] += 1; total[word, default: 0] += 1 }
                }
            }
        }
        var members: [Candidate: [String]] = [:]
        var of: [Candidate: Candidate] = [:]
        var taken: Set<String> = []
        for group in proposed.keys.sorted(by: { (proposed[$1]?.count ?? 0, $0.id) < (proposed[$0]?.count ?? 0, $1.id) }) {
            let ranked = (own[group] ?? [:]).filter { $0.value >= 3 }.map { word, count in
                (word: word, score: Double(count * count) / Double(total[word] ?? count) * (word.contains(" ") ? 1.1 : 1))
            }.sorted { ($1.score, $0.word) < ($0.score, $1.word) }
            var name = group.name
            if let best = ranked.first {
                name = best.word
                let parts = Set(best.word.split(separator: " "))
                if let next = ranked.dropFirst().first(where: { $0.score > best.score * 0.45 && parts.isDisjoint(with: $0.word.split(separator: " ")) }) {
                    name += " · " + next.word
                }
                if taken.contains(name) { name += " · " + group.name }
            }
            taken.insert(name)
            let value = Candidate(id: group.id, name: name)
            members[value] = proposed[group]
            of[group] = value
        }
        return (members, of)
    }

    /// A shared file joins the system it exchanges the most with. Shared files that only use each other stay together.
    private static func adopt(_ hubs: [Int], edges: [(Int, Int, Double)], owner: inout [Int: Int], spare: Int?) {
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
                if let spare { for hub in waiting { owner[hub] = spare } }
                return
            }
            owner.merge(found) { _, new in new }
            waiting.removeAll { found[$0] != nil }
        }
    }

    private static func hasProgramEntry(_ file: IndexedSourceFile) -> Bool {
        file.symbols.contains { $0.kind == .function && $0.container == nil && $0.name == "main" }
    }

    /// The first type the file declares that is not an error it throws, else that file's own name.
    private static func title(_ path: String, file: IndexedSourceFile?) -> String {
        file?.symbols.first { $0.kind == .type && !$0.name.hasSuffix("Error") && !$0.name.hasSuffix("Exception") }?.name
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
