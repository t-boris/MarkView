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

    /// The parts of a program. Code is common to it only by what the code and the build declare, never by how often it
    /// is used: a library that two or more other packages depend on, or a file that two different parts use while it
    /// depends on neither.
    static func make(
        files: [String: IndexedSourceFile], links: SourceLinks, relations: [IndexedSourceRelation],
        configurations: [String: String]
    ) -> [IndexedSourceGroup] {
        let paths = files.keys.filter { !SourceSQL.isSQL($0) }.sorted()
        let index = Dictionary(uniqueKeysWithValues: paths.enumerated().map { ($1, $0) })
        var weights: [Int: [Int: Double]] = [:]
        var users: [Int: Set<Int>] = [:]
        var needs: [Int: Set<Int>] = [:]
        for relation in relations {
            guard let from = index[relation.source.filePath], let to = index[relation.targetPath], from != to else { continue }
            let (low, high) = (min(from, to), max(from, to))
            weights[low, default: [:]][high] = min(25, (weights[low]?[high] ?? 0) + (relation.kind == .calls ? 3 : 1))
            users[to, default: []].insert(from)
            needs[from, default: []].insert(to)
        }
        // The path is one more hint, never a link of its own: what the code already ties is tied more firmly
        // when the files also lie together.
        for (low, linked) in weights {
            for (high, weight) in linked { weights[low]?[high] = weight * closeness(paths[low], paths[high]) }
        }
        let edges = weights.keys.sorted().flatMap { low in
            (weights[low] ?? [:]).sorted { $0.key < $1.key }.map { (low, $0.key, $0.value) }
        }

        let libraries = sharedLibraries(configurations)
        var library: [Int: String] = [:]
        for (node, path) in paths.enumerated() {
            if let home = libraries.first(where: { path.hasPrefix($0.folder + "/") }) { library[node] = home.name }
        }
        let programs = manifests(configurations)
        func program(_ node: Int) -> String {
            programs.first { !$0.folder.isEmpty && paths[node].hasPrefix($0.folder + "/") }?.name ?? ""
        }
        func isTest(_ node: Int) -> Bool { files[paths[node]]?.isTest == true }
        func isEntry(_ node: Int) -> Bool { files[paths[node]].map(hasProgramEntry) == true }

        var common = commonFiles(users: users, needs: needs, skipped: Set(library.keys),
                                 isTest: isTest, declares: { files[paths[$0]]?.symbols.isEmpty == false })
        // With that code set aside the parts stand out. What two of them use, and what rests on no part itself, is common
        // as well; setting it aside may show more parts, so look again until nothing new turns up.
        // The tables each file queries: a file with no other link is a part together with those on the same table.
        var tables: [Int: String] = [:]
        for relation in relations where SourceSQL.isSQL(relation.targetPath) {
            if let node = index[relation.source.filePath] { tables[node] = min(tables[node] ?? relation.name, relation.name) }
        }
        var members: [String: [Int]] = [:]
        while true {
            let community = SourceCommunities.detect(count: paths.count, edges: edges.filter {
                library[$0.0] == nil && library[$0.1] == nil && !common.contains($0.0) && !common.contains($0.1)
                    && !isTest($0.0) && !isTest($0.1)
            })
            let sizes = Dictionary(community.map { ($0, 1) }, uniquingKeysWith: +)
            var part: [Int: Int] = [:]
            for node in paths.indices where library[node] == nil && !common.contains(node) && !isTest(node) {
                if sizes[community[node], default: 0] > 1 || isEntry(node) { part[node] = community[node] }
            }
            members = membership(paths, part: part, library: library, common: common,
                                 users: users, needs: needs, tables: tables, isTest: isTest, program: program)
            var home: [Int: String] = [:]
            for (name, found) in members where name.hasPrefix("part:") { for node in found { home[node] = name } }
            var found: Set<Int> = []
            for node in home.keys {
                let consumers = (users[node] ?? []).filter { !isTest($0) }
                guard consumers.count > 1 else { continue }
                let beneath = everythingUsed(by: node, needs: needs)
                if Set(consumers.filter { !beneath.contains($0) }.compactMap { home[$0] }).count > 1 {
                    found.insert(node)
                }
            }
            guard !found.isEmpty else { break }
            common.formUnion(found)
        }

        var proposed: [Candidate: [String]] = [:]
        var sites: [Candidate: Set<OrganismSourceLocation>] = [:]
        var fixed: [Candidate: String] = [:]
        let owner = Dictionary(uniqueKeysWithValues: members.flatMap { key, nodes in nodes.map { ($0, key) } })
        let linked = Dictionary(grouping: relations) { index[$0.source.filePath].flatMap { owner[$0] } ?? "" }
        for (key, nodes) in members {
            let sorted = nodes.map { paths[$0] }.sorted()
            let inside = Set(sorted)
            let anchor = sorted.max { left, right in
                let a = users[index[left] ?? -1]?.count ?? 0, b = users[index[right] ?? -1]?.count ?? 0
                return (a, right) < (b, left)
            } ?? ""
            let candidate = Candidate(id: "system:" + anchor, name: title(anchor, file: files[anchor]))
            proposed[candidate] = sorted
            if key.hasPrefix("library:") {
                fixed[candidate] = String(key.dropFirst("library:".count))
            } else if key.hasPrefix("common:") {
                let name = String(key.dropFirst("common:".count))
                fixed[candidate] = name.isEmpty ? "Shared code" : "Shared code of " + name
            } else if key == "onCommon" {
                fixed[candidate] = "Built only on shared code"
            }
            let ordered = (linked[key] ?? []).filter { $0.source.filePath != $0.targetPath && inside.contains($0.targetPath) }
                .map(\.source).sorted { ($0.filePath, $0.line) < ($1.filePath, $1.line) }
            var found = Set(ordered.prefix(6))
            if found.isEmpty, let entry = files[anchor]?.symbols.first { found = [.init(filePath: anchor, line: entry.startLine)] }
            sites[candidate] = found
        }
        addSchemas(files: files, relations: relations, proposed: &proposed, sites: &sites, fixed: &fixed)
        let named = renamed(proposed, fixed: fixed, files: files)
        return classifiedGroups(members: named.members, sites: Dictionary(uniqueKeysWithValues: sites.map { (named.of[$0.key] ?? $0.key, $0.value) }),
                                fixed: Set(fixed.keys.compactMap { named.of[$0] }),
                                files: files, links: links, relations: relations)
    }

    /// A file and all it uses, directly or through others. A user among them is tied to it both ways.
    private static func everythingUsed(by node: Int, needs: [Int: Set<Int>]) -> Set<Int> {
        var seen: Set<Int> = [node]
        var waiting = [node]
        while let next = waiting.popLast() {
            for other in needs[next] ?? [] where seen.insert(other).inserted { waiting.append(other) }
        }
        return seen
    }

    /// Which files stand together: the parts, the libraries, the common code of each program and what is left.
    private static func membership(
        _ paths: [String], part: [Int: Int], library: [Int: String], common: Set<Int>,
        users: [Int: Set<Int>], needs: [Int: Set<Int>], tables: [Int: String], isTest: (Int) -> Bool,
        program: (Int) -> String
    ) -> [String: [Int]] {
        var key = part.mapValues { "part:\($0)" }
        for node in common { key[node] = "common:" + program(node) }
        let lone = paths.indices.filter {
            key[$0] == nil && library[$0] == nil && !isTest($0) && (needs[$0] != nil || users[$0] != nil)
        }
        // A file with no part of its own goes where the same common code is worked with: a rarely used piece of it says
        // more than one everything uses. Lying close to a part only weighs what the code already shows.
        var working: [Int: Set<String>] = [:]
        for (node, own) in key where own.hasPrefix("part:") {
            for used in needs[node] ?? [] where common.contains(used) { working[used, default: []].insert(own) }
        }
        let folders = Dictionary(grouping: key.filter { $0.value.hasPrefix("part:") }.keys,
                                 by: { (paths[$0] as NSString).deletingLastPathComponent })
            .mapValues { Set($0.compactMap { key[$0] }) }
        var alone: [Int] = []
        for node in lone {
            var pull: [String: Double] = [:]
            for used in needs[node] ?? [] {
                if let own = key[used], own.hasPrefix("part:") { pull[own, default: 0] += 1 }
                let parts = working[used] ?? []
                for own in parts { pull[own, default: 0] += 1 / Double(parts.count * max(1, users[used]?.count ?? 1)) }
            }
            for own in folders[(paths[node] as NSString).deletingLastPathComponent] ?? [] where pull[own] != nil { pull[own]? *= 2 }
            if let best = pull.max(by: { ($0.value, $1.key) < ($1.value, $0.key) })?.key { key[node] = best } else { alone.append(node) }
        }
        // Those that no part explains stand together where they work with the same common code.
        var shared: [Int: [Int]] = [:]
        for node in alone { for used in needs[node] ?? [] where common.contains(used) { shared[used, default: []].append(node) } }
        let edges = shared.keys.sorted().flatMap { used -> [(Int, Int, Double)] in
            let found = shared[used] ?? []
            let weight = 1 / Double(max(1, users[used]?.count ?? 1))
            return zip(found, found.dropFirst()).map { ($0, $1, weight) }
        }
        let together = SourceCommunities.detect(count: paths.count, edges: edges)
        let crowd = Dictionary(alone.map { (together[$0], 1) }, uniquingKeysWith: +)
        for node in alone where crowd[together[node], default: 0] > 1 { key[node] = "part:alone\(together[node])" }
        for (node, table) in tables where key[node] == nil && library[node] == nil && needs[node] == nil && users[node] == nil {
            key[node] = "part:table:" + table
        }
        // What one part alone turns out to use is not common to anything: it goes home.
        while true {
            let moved = common.sorted().compactMap { node -> (Int, String)? in
                guard let own = key[node], own.hasPrefix("common:") else { return nil }
                let using = (users[node] ?? []).filter { !isTest($0) }
                let homes = Set(using.map { key[$0] ?? library[$0].map { "library:" + $0 } ?? "" })
                guard homes.count == 1, let home = homes.first, home.hasPrefix("part:") else { return nil }
                return (node, home)
            }
            guard !moved.isEmpty else { break }
            for (node, value) in moved { key[node] = value }
        }
        joinIslands(&key, users: users, needs: needs, program: program)
        // A test belongs with what it tests: of the code it uses, what the program itself works with before what only
        // tests use, and of that what the fewest others use.
        for node in paths.indices where isTest(node) && library[node] == nil && !common.contains(node) {
            let tested = (needs[node] ?? []).filter { !isTest($0) && (key[$0] != nil || library[$0] != nil) }
            func rank(_ used: Int) -> (Int, Int, Int) {
                let worksWith = needs[used] != nil || (users[used] ?? []).contains { !isTest($0) }
                return (worksWith ? 0 : 1, users[used]?.count ?? 0, used)
            }
            guard let subject = tested.min(by: { rank($0) < rank($1) }) else { continue }
            key[node] = key[subject] ?? library[subject].map { "library:" + $0 }
        }
        var members: [String: [Int]] = [:]
        for node in paths.indices {
            if let name = library[node] { members["library:" + name, default: []].append(node) }
            else if let value = key[node] { members[value, default: []].append(node) }
            else if needs[node] != nil || users[node] != nil { members["onCommon", default: []].append(node) }
        }
        return members
    }

    /// A part with no link to any other part stands alone only when nothing ties it: it joins the part of the same
    /// program that works with the same common code, the less widely used that code the more it says. Code that every
    /// part of the program works with tells none of them apart and ties nothing.
    private static func joinIslands(
        _ key: inout [Int: String], users: [Int: Set<Int>], needs: [Int: Set<Int>], program: (Int) -> String
    ) {
        var linked: Set<String> = []
        var working: [Int: Set<String>] = [:]
        var home: [String: String] = [:]
        for (node, own) in key.sorted(by: { $0.key < $1.key }) where own.hasPrefix("part:") {
            home[own] = home[own] ?? program(node)
            for used in needs[node] ?? [] {
                guard let other = key[used] else { continue }
                if other.hasPrefix("common:") { working[used, default: []].insert(own) }
                if other.hasPrefix("part:"), other != own { linked.formUnion([own, other]) }
            }
        }
        var pull: [String: [String: Double]] = [:]
        let everyPart = Dictionary(grouping: home.keys, by: { home[$0] ?? "" }).mapValues(Set.init)
        for (used, parts) in working {
            guard !parts.contains(where: { everyPart[home[$0] ?? ""]?.isSubset(of: parts) == true }) else { continue }
            let weight = 1 / Double(max(1, users[used]?.count ?? 1))
            for own in parts where !linked.contains(own) {
                for other in parts where other != own && home[other] == home[own] { pull[own, default: [:]][other, default: 0] += weight }
            }
        }
        var into: [String: String] = [:]
        func root(_ value: String) -> String {
            var value = value
            while let next = into[value] { value = next }
            return value
        }
        for own in pull.keys.sorted() {
            guard let best = pull[own]?.max(by: { ($0.value, $1.key) < ($1.value, $0.key) })?.key else { continue }
            let (from, to) = (root(own), root(best))
            if from != to { into[from] = to }
        }
        for (node, own) in key where into[own] != nil { key[node] = root(own) }
    }

    /// A file is common when it is used from places that have nothing to do with each other, and uses none of them.
    /// Two users belong together when one uses the other, or a file that is itself used by others uses both (a program's
    /// root composes everything, so it ties nothing together; a file that declares nothing only passes names on).
    private static func commonFiles(
        users: [Int: Set<Int>], needs: [Int: Set<Int>], skipped: Set<Int>,
        isTest: (Int) -> Bool, declares: (Int) -> Bool
    ) -> Set<Int> {
        var common: Set<Int> = []
        for (node, all) in users where !skipped.contains(node) {
            let using = all.filter { !isTest($0) }.sorted()
            guard using.count > 1, (needs[node] ?? []).isDisjoint(with: using) else { continue }
            var group = Dictionary(uniqueKeysWithValues: using.map { ($0, $0) })
            func find(_ value: Int) -> Int {
                var value = value
                while let next = group[value], next != value { value = next }
                return value
            }
            var composed: [Int: Int] = [:]
            for user in using {
                for other in needs[user] ?? [] where group[other] != nil { group[find(user)] = find(other) }
                for composer in users[user] ?? [] where composer != node && users[composer] != nil && !isTest(composer) && declares(composer) {
                    if let first = composed[composer] { group[find(user)] = find(first) } else { composed[composer] = user }
                }
            }
            if Set(using.map(find)).count > 1 { common.insert(node) }
        }
        return common
    }

    /// The packages the project declares, the innermost folder first.
    private static func manifests(_ configurations: [String: String]) -> [(folder: String, name: String, needs: Set<String>)] {
        configurations.filter { ($0.key as NSString).lastPathComponent == "package.json" }
            .compactMap { path, text -> (folder: String, name: String, needs: Set<String>)? in
                guard let value = (try? JSONSerialization.jsonObject(with: Data(text.utf8))) as? [String: Any],
                      let name = value["name"] as? String else { return nil }
                let needs = ["dependencies", "devDependencies", "peerDependencies"]
                    .flatMap { (value[$0] as? [String: Any])?.keys.map { $0 } ?? [] }
                return ((path as NSString).deletingLastPathComponent, name, Set(needs))
            }
            .sorted { ($1.folder.count, $0.folder) < ($0.folder.count, $1.folder) }
    }

    /// The packages of the project that two or more of its other packages declare as a dependency.
    private static func sharedLibraries(_ configurations: [String: String]) -> [(folder: String, name: String)] {
        let found = manifests(configurations)
        return found.filter { library in
            !library.folder.isEmpty && found.filter { $0.folder != library.folder && $0.needs.contains(library.name) }.count >= 2
        }.map { (folder: $0.folder, name: $0.name) }
    }

    /// A schema file belongs to the one part that works with its tables; with several it is common to them, and with
    /// none it stays outside every part.
    private static func addSchemas(
        files: [String: IndexedSourceFile], relations: [IndexedSourceRelation], proposed: inout [Candidate: [String]],
        sites: inout [Candidate: Set<OrganismSourceLocation>], fixed: inout [Candidate: String]
    ) {
        let owner = Dictionary(uniqueKeysWithValues: proposed.flatMap { group, paths in paths.map { ($0, group) } })
        var workers: [String: [Candidate: OrganismSourceLocation]] = [:]
        for relation in relations where SourceSQL.isSQL(relation.targetPath) && !SourceSQL.isSQL(relation.source.filePath) {
            guard files[relation.source.filePath]?.isTest != true, let group = owner[relation.source.filePath] else { continue }
            workers[relation.name, default: [:]][group] = relation.source
        }
        var common: [String] = []
        var commonSites: Set<OrganismSourceLocation> = []
        for path in files.keys.sorted() where SourceSQL.isSQL(path) {
            guard let file = files[path] else { continue }
            var found: [Candidate: OrganismSourceLocation] = [:]
            for table in Set(file.symbols.map(\.name) + file.tables.map(\.table)) { found.merge(workers[table] ?? [:]) { first, _ in first } }
            if found.count == 1, let (group, site) = found.first {
                proposed[group, default: []].append(path)
                sites[group, default: []].insert(site)
            } else if found.count > 1 {
                common.append(path)
                commonSites.formUnion(found.values)
            }
        }
        guard let first = common.first else { return }
        let group = Candidate(id: "system:" + first, name: "Shared data schema")
        proposed[group] = common
        sites[group] = Set(commonSites.sorted { ($0.filePath, $0.line) < ($1.filePath, $1.line) }.prefix(6))
        fixed[group] = group.name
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

    /// A part takes the opening word or words of its types only when most of its files that declare a type carry them:
    /// a few types say nothing about the whole. Otherwise it is told by its most used type until the assistant names it.
    private static func renamed(
        _ proposed: [Candidate: [String]], fixed: [Candidate: String], files: [String: IndexedSourceFile]
    ) -> (members: [Candidate: [String]], of: [Candidate: Candidate]) {
        var members: [Candidate: [String]] = [:]
        var of: [Candidate: Candidate] = [:]
        var taken: Set<String> = []
        for group in proposed.keys.sorted(by: { (proposed[$1]?.count ?? 0, $0.id) < (proposed[$0]?.count ?? 0, $1.id) }) {
            var carriers: [String: Int] = [:]
            var typed = 0
            for path in proposed[group] ?? [] {
                var prefixes: Set<String> = []
                let types = files[path]?.symbols.filter { $0.kind == .type } ?? []
                if !types.isEmpty { typed += 1 }
                for symbol in types {
                    let parts = words(symbol.name)
                    if let first = parts.first, first.count > 1, !plain.contains(first) { prefixes.insert(first) }
                    if parts.count > 1, !plain.contains(parts[1]), !plain.contains(parts[0]) { prefixes.insert(parts[0] + " " + parts[1]) }
                }
                for word in prefixes { carriers[word, default: 0] += 1 }
            }
            let best = carriers.filter { $0.value >= 2 && $0.value * 2 > typed }
                .max { ($0.value, $0.key.count, $1.key) < ($1.value, $1.key.count, $0.key) }?.key
            var name = fixed[group] ?? best ?? ((proposed[group]?.count ?? 0) > 1 ? "Around " + group.name : group.name)
            var number = 2
            let base = name
            while taken.contains(name) {
                name = number == 2 ? base + " · " + group.name : "\(base) · \(group.name) \(number)"
                number += 1
            }
            taken.insert(name)
            let value = Candidate(id: group.id, name: name)
            members[value] = proposed[group]
            of[group] = value
        }
        return (members, of)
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
        members: [Candidate: [String]], sites: [Candidate: Set<OrganismSourceLocation>], fixed: Set<Candidate>,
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
                                      layer: role?.name, layerEvidence: role?.sites, isFixed: fixed.contains(group))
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
