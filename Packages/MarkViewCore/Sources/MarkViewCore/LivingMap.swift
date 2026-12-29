import Foundation

/// The bricks of a program and the ways to put them together: systems, modules, classes, and where they run.
public struct LivingMap: Codable, Equatable, Sendable {
    public struct System: Codable, Equatable, Sendable {
        public var name: String
        /// Module names; a unit points into this list.
        public var modules: [String]
        /// The kind of the application this system is, `library`, or nil for a system that only the code shows.
        public var kind: String? = nil
    }

    /// A class, or the free functions of one file.
    public struct Unit: Codable, Equatable, Sendable {
        public let name: String
        public var system: Int
        public var module: Int
        public let isClass: Bool
        public let file: Int
        public let state: [String]
        public let bases: [String]
        public var inherits: [Int] = []
        public var holds: [Int] = []
        /// The comment above the declaration.
        public var doc = ""
        /// The innermost group it stands in, in a module that holds more classes than one picture shows.
        public var section: Int? = nil
    }

    /// A group of the classes of one module: those that call each other. A module is divided into groups, and a
    /// group again, while it holds more classes than one picture shows (`levelCapacity`).
    public struct Section: Codable, Equatable, Sendable {
        public var name: String
        public let system: Int
        public let module: Int
        /// The group this one stands in; nil for a group that stands in the module itself.
        public var parent: Int? = nil
    }

    /// One function or computed property. `kind` is `SourceEffects.Kind`, or 6 when nothing connects it to the rest.
    public struct Brick: Codable, Equatable, Sendable {
        public let unit: Int
        public let name: String
        public let file: Int
        public let line: Int
        public let end: Int
        public let kind: Int
        /// The systems of the program it serves (bit n is system n), and for each the word of the code that says so.
        public let systems: Int
        public let signs: [String]
        /// The carriers its code speaks, as bits in the order of `LivingMap.carriers`.
        public var channels = 0
        /// The declaration line, the comment above it, and how many decisions its body takes.
        public var signature = ""
        public var doc = ""
        public var branches = 0
        /// The events, hooks and routes its lines send or wait for.
        public var signals: [Sent] = []
        /// Databases (bit 0), caches (bit 1), security (bit 2) and AI (bit 3) its lines touch, and for each the word that says so.
        public var touches = 0
        public var touchSigns: [String] = []
        /// For a block that talks to a model: the settings it passes and the prompts it sends.
        public var aiSettings: [String] = []
        public var prompts: [LivingAI.Prompt] = []

        func with(kind: Int? = nil, systems: Int? = nil, signs: [String]? = nil) -> Brick {
            .init(unit: unit, name: name, file: file, line: line, end: end, kind: kind ?? self.kind,
                  systems: systems ?? self.systems, signs: signs ?? self.signs, channels: channels,
                  signature: signature, doc: doc, branches: branches, signals: signals,
                  touches: touches, touchSigns: touchSigns,
                  aiSettings: aiSettings, prompts: prompts)
        }
    }

    public struct Sent: Codable, Equatable, Sendable {
        public let channel: Int
        public let name: String
        public let sends: Bool
    }

    /// One block reaching another, and what carries it. `name` is the shared route, topic or table.
    public struct Wire: Codable, Equatable, Sendable {
        public let from: Int
        public let to: Int
        public let channel: Int
        public var name: String?
    }

    public struct Link: Codable, Equatable, Sendable {
        public let from: Int
        public let to: Int
        public let count: Int
    }

    public var files: [String] = []
    public var systems: [System] = []
    public var units: [Unit] = []
    public var sections: [Section] = []
    public var bricks: [Brick] = []
    /// Calls and references between units.
    public var links: [Link] = []
    /// Calls between bricks of one unit, shown once that unit is opened.
    public var calls: [Link] = []
    /// Where code runs: one name per program entry point the links lead from, plus shared and unreached code.
    public var programs: [String] = []
    /// For every file, its index in `programs`.
    public var runs: [Int] = []
    /// Every call and callback between two bricks. Search walks it; the page is sent only what it draws.
    public var reach: [Link] = []
    public var wires: [Wire] = []
    /// The files that are started by hand or by the build: a script, a program's entry, a command a manifest names.
    public var commands: [Int] = []
    /// What guards the program and which of its blocks take input from outside.
    public var security: LivingSecurity?
    /// The person's saved regrouping rules that no longer match the code.
    public var staleRules = 0
    /// The project's own ways to a model, a database or a cache, each with the declaration it names and the blocks it marks.
    public var contactPoints: [ContactPoints.Reading] = []
    /// Why the project's file of declarations was not read; the map is then drawn without them.
    public var contactProblem = ""
    /// The declaration behind every block.
    var symbolIDs: [String] = []

    private enum CodingKeys: String, CodingKey { case files, systems, units, sections, bricks, links, calls, programs, runs, wires, commands, security, staleRules, contactPoints, contactProblem }

    public static let unlinkedKind = 6
    static let unlinkedName = "Unresolved"
    static let looseName = "Not linked inside this part"

    static let outsideName = "Outside the applications"

    /// `include` chooses the files that are part of the program (tests and documents stay out). With a system map the
    /// bodies are its applications and libraries, and the parts found in the code are what stands inside each.
    public static func make(_ index: SourceIndexSnapshot, system: SystemMap? = nil, include: (String) -> Bool) -> LivingMap {
        var map = LivingMap()
        map.files = index.files.keys.filter { include($0) && index.files[$0]?.symbols.isEmpty == false }.sorted()
        let file = Dictionary(uniqueKeysWithValues: map.files.enumerated().map { ($1, $0) })

        var systemOf: [String: Int] = [:]
        // With a system map, the part of the code each file belongs to inside its application.
        var partOf: [String: String] = [:]
        if let system, !system.applications.isEmpty {
            let holders = system.applications.map { ($0.name, $0.kind) } + system.libraries.map { ($0.name, "library") }
            let owners = Dictionary(uniqueKeysWithValues: map.files.map { ($0, system.owner(of: $0)) })
            for (name, kind) in holders {
                let members = map.files.filter { owners[$0] == .some(name) }
                guard !members.isEmpty else { continue }
                for path in members { systemOf[path] = map.systems.count }
                map.systems.append(.init(name: kind == "library" ? name + " · library" : name, modules: [], kind: kind))
            }
            for group in index.groups { for path in group.paths { partOf[path] = group.name } }
        } else {
            for group in index.groups.sorted(by: { ($1.paths.count, $0.id) < ($0.paths.count, $1.id) }) {
                let members = group.paths.filter { file[$0] != nil }
                guard !members.isEmpty else { continue }
                for path in members { systemOf[path] = map.systems.count }
                map.systems.append(.init(name: group.name, modules: []))
            }
        }
        let applied = system?.applications.isEmpty == false
        if map.files.contains(where: { systemOf[$0] == nil }) {
            for path in map.files where systemOf[path] == nil { systemOf[path] = map.systems.count }
            map.systems.append(.init(name: applied ? outsideName : unlinkedName, modules: []))
        }

        // Units: classes first, then the free functions of each file.
        struct Draft { let name: String; let path: String; let value: SourceClass?; let callables: [StaticSymbol] }
        var drafts: [Draft] = []
        var taken = Set<String>()
        for value in index.classes() {
            guard let home = value.paths.first(where: { file[$0] != nil }) else { continue }
            let callables = (value.methods + value.state.filter { $0.endLine > $0.signatureEndLine })
                .filter { file[$0.path] != nil }
            taken.formUnion(callables.map(\.id))
            drafts.append(.init(name: value.name, path: home, value: value, callables: callables))
        }
        for path in map.files {
            let free = (index.files[path]?.symbols ?? []).filter {
                !taken.contains($0.id) && ($0.kind == .function || $0.kind == .method
                    || ($0.kind == .property && $0.endLine > $0.signatureEndLine))
            }
            guard !free.isEmpty else { continue }
            let name = ((path as NSString).lastPathComponent as NSString).deletingPathExtension
            drafts.append(.init(name: name, path: path, value: nil, callables: free))
        }

        var unitOfSymbol: [String: Int] = [:]
        var unitOfType: [String: Int] = [:]
        var unitOfFile: [String: Int] = [:]
        for (number, draft) in drafts.enumerated() {
            for symbol in draft.callables { unitOfSymbol[symbol.id] = number }
            if let value = draft.value {
                unitOfType[value.id] = number
                // What names a class or what it keeps leads to that class, as what it does: without this a reference
                // to the second type of a file was counted as a link to the first.
                for symbol in value.state { unitOfSymbol[symbol.id] = number }
                for path in value.paths {
                    for symbol in index.files[path]?.symbols ?? [] where symbol.kind == .type && symbol.qualifiedName == value.name {
                        unitOfSymbol[symbol.id] = number
                    }
                }
            }
            if unitOfFile[draft.path] == nil { unitOfFile[draft.path] = number }
        }
        var weights: [Int: [Int: Int]] = [:]
        var linked = Set<String>()
        for relation in index.relations where relation.kind != .imports {
            let from = relation.sourceDeclaration.flatMap { unitOfSymbol[$0] } ?? unitOfFile[relation.source.filePath]
            let to = relation.targetDeclaration.flatMap { unitOfSymbol[$0] } ?? unitOfFile[relation.targetPath]
            if relation.kind == .calls || SourceSQL.isSQL(relation.targetPath) {
                if let id = relation.sourceDeclaration { linked.insert(id) }
                if let id = relation.targetDeclaration { linked.insert(id) }
            }
            if let from, let to, from != to { weights[from, default: [:]][to, default: 0] += 1 }
        }
        map.links = weights.keys.sorted().flatMap { from in
            (weights[from] ?? [:]).sorted { $0.key < $1.key }.map { Link(from: from, to: $0.key, count: $0.value) }
        }

        let parts: (of: [Int], names: [[String]])
        if applied {
            parts = named(drafts.map { (system: systemOf[$0.path] ?? 0, part: partOf[$0.path]) }, systems: map.systems.count)
        } else {
            let unresolved = map.systems.firstIndex { $0.name == unlinkedName }
            var modules = modules(drafts.map { systemOf[$0.path] ?? 0 }, links: map.links)
            // What no link places is not a part: it is listed by what kind of file it is.
            var kinds: [String] = []
            if let unresolved {
                for (number, draft) in drafts.enumerated() where systemOf[draft.path] == unresolved {
                    let kind = unresolvedKind(draft.path)
                    if !kinds.contains(kind) { kinds.append(kind) }
                    modules.of[number] = kinds.firstIndex(of: kind) ?? 0
                }
                modules.count[unresolved] = kinds.count
            }
            var users = Array(repeating: 0, count: drafts.count)
            for link in map.links { users[link.to] += 1 }
            var names = Array(repeating: [String](), count: map.systems.count)
            for (system, count) in map.systems.indices.map({ ($0, modules.count[$0] ?? 0) }) {
                for module in 0..<count {
                    let members = drafts.indices.filter { systemOf[drafts[$0].path] == system && modules.of[$0] == module }
                    if system == unresolved { names[system].append(kinds[module]); continue }
                    if modules.alone[system] == module { names[system].append(looseName); continue }
                    let named = members.max { (users[$0], drafts[$0].value == nil ? 0 : 1, $1) < (users[$1], drafts[$1].value == nil ? 0 : 1, $0) }
                    names[system].append(named.map { drafts[$0].name } ?? "")
                }
            }
            parts = (modules.of, names)
        }
        for system in map.systems.indices { map.systems[system].modules = parts.names[system] }
        for (number, draft) in drafts.enumerated() {
            var unit = Unit(name: draft.name, system: systemOf[draft.path] ?? 0, module: parts.of[number],
                            isClass: draft.value != nil, file: file[draft.path] ?? 0,
                            state: draft.value?.state.filter { $0.endLine <= $0.signatureEndLine }.map(\.name) ?? [],
                            bases: draft.value?.external ?? [])
            unit.inherits = draft.value?.inherits.compactMap { unitOfType[$0] } ?? []
            unit.holds = draft.value?.holds.compactMap { unitOfType[$0] } ?? []
            map.units.append(unit)
            for symbol in draft.callables {
                let alone = !linked.contains(symbol.id)
                map.symbolIDs.append(symbol.id)
                map.bricks.append(.init(unit: number, name: symbol.name, file: file[symbol.path] ?? 0, line: symbol.startLine,
                                        end: symbol.endLine,
                                        kind: alone ? unlinkedKind : (SourceSQL.isSQL(symbol.path) ? SourceEffects.Kind.data : .logic).rawValue,
                                        systems: 0, signs: []))
            }
        }
        var brickOf: [String: Int] = [:]
        var position = 0
        for draft in drafts {
            for symbol in draft.callables { brickOf[symbol.id] = position; position += 1 }
        }
        map.markTested(index, brickOf: brickOf)
        map.connect(index, brickOf: brickOf)
        map.place(index, file: file)
        map.divideLargeLevels()
        return map
    }

    private mutating func connect(_ index: SourceIndexSnapshot, brickOf: [String: Int]) {
        var seen = Set<[Int]>()
        for relation in index.relations where relation.kind != .imports {
            guard let from = relation.sourceDeclaration.flatMap({ brickOf[$0] }),
                  let to = relation.targetDeclaration.flatMap({ brickOf[$0] }), from != to,
                  seen.insert([from, to]).inserted else { continue }
            reach.append(.init(from: from, to: to, count: 1))
            wires.append(.init(from: from, to: to,
                               channel: SourceSQL.isSQL(relation.targetPath) ? Self.storageChannel : Self.callChannel))
        }
        for path in files {
            for (source, targets) in (index.files[path]?.callbacks ?? [:]).sorted(by: { $0.key < $1.key }) {
                for target in targets {
                    guard let from = brickOf[source], let to = brickOf[target], seen.insert([from, to]).inserted else { continue }
                    reach.append(.init(from: from, to: to, count: 1))
                    wires.append(.init(from: from, to: to, channel: Self.callbackChannel))
                    for number in [from, to] where bricks[number].kind == Self.unlinkedKind {
                        bricks[number] = bricks[number].with(kind: SourceEffects.Kind.logic.rawValue)
                    }
                    let a = bricks[from].unit, b = bricks[to].unit
                    if a != b, !links.contains(where: { $0.from == a && $0.to == b }) { links.append(.init(from: a, to: b, count: 1)) }
                }
            }
        }
        calls = reach.filter { bricks[$0.from].unit == bricks[$0.to].unit }
    }

    /// A block a test calls directly serves the tested system; the sign is the file of the test.
    private mutating func markTested(_ index: SourceIndexSnapshot, brickOf: [String: Int]) {
        for relation in index.relations where relation.kind == .calls && index.files[relation.source.filePath]?.isTest == true {
            guard let number = relation.targetDeclaration.flatMap({ brickOf[$0] }),
                  bricks[number].systems & 1 << SourceEffects.testedSystem == 0 else { continue }
            let brick = bricks[number]
            bricks[number] = brick.with(systems: brick.systems | 1 << SourceEffects.testedSystem,
                                        signs: brick.signs + [(relation.source.filePath as NSString).lastPathComponent])
        }
    }

    /// The parts inside each application, under the names the code index gave them.
    private static func named(_ drafts: [(system: Int, part: String?)], systems: Int) -> (of: [Int], names: [[String]]) {
        var names = Array(repeating: [String](), count: systems)
        let of = drafts.map { draft -> Int in
            let name = draft.part ?? looseName
            if let known = names[draft.system].firstIndex(of: name) { return known }
            names[draft.system].append(name)
            return names[draft.system].count - 1
        }
        return (of, names)
    }

    private static func unresolvedKind(_ path: String) -> String {
        switch (path as NSString).pathExtension.lowercased() {
        case "sql": return "Database schema no code uses"
        case "sh", "bash", "zsh", "ps1": return "Scripts"
        default: return "Files nothing refers to"
        }
    }

    /// Parts inside each system: the communities of its own links.
    private static func modules(_ system: [Int], links: [Link]) -> (of: [Int], count: [Int: Int], alone: [Int: Int]) {
        var loose: [Int: Int] = [:]
        var result = Array(repeating: 0, count: system.count)
        var count: [Int: Int] = [:]
        for (number, members) in Dictionary(grouping: system.indices, by: { system[$0] }) {
            let local = Dictionary(uniqueKeysWithValues: members.sorted().enumerated().map { ($1, $0) })
            let edges = links.compactMap { link -> (Int, Int, Double)? in
                guard let from = local[link.from], let to = local[link.to] else { return nil }
                return (from, to, Double(min(link.count, 25)))
            }
            let community = SourceCommunities.detect(count: members.count, edges: edges)
            let sizes = Dictionary(community.map { ($0, 1) }, uniquingKeysWith: +)
            // Units that link to nothing inside the system share one last module.
            var order: [Int: Int] = [:]
            for value in community where sizes[value, default: 0] > 1 && order[value] == nil { order[value] = order.count }
            var alone = false
            for (unit, position) in local {
                if let module = order[community[position]] { result[unit] = module } else { result[unit] = order.count; alone = true }
            }
            count[number] = order.count + (alone ? 1 : 0)
            if alone { loose[number] = order.count }
        }
        return (result, count, loose)
    }

    private mutating func place(_ index: SourceIndexSnapshot, file: [String: Int]) {
        var next: [String: Set<String>] = [:]
        for relation in index.relations { next[relation.source.filePath, default: []].insert(relation.targetPath) }
        let entries = files.filter { index.files[$0]?.isProgramEntry == true }
        var reached = Array(repeating: [Int](), count: files.count)
        for (number, entry) in entries.enumerated() {
            var queue = [entry]
            var seen: Set<String> = [entry]
            while let path = queue.popLast() {
                if let position = file[path] { reached[position].append(number) }
                for target in next[path] ?? [] where seen.insert(target).inserted { queue.append(target) }
            }
        }
        // An entry is named by the path of its file: several programs may each have a `main`.
        programs = entries
        programs += ["Shared by several programs", "No entry point leads here"]
        runs = reached.map { $0.count == 1 ? $0[0] : $0.isEmpty ? entries.count + 1 : entries.count }
    }
}
