import Foundation

/// What in a program is connected with a word: the functions that mention it, and those that reach them or are reached by them.
public struct LivingSearch: Codable, Equatable, Sendable {
    public struct Hit: Codable, Equatable, Sendable {
        public let brick: Int
        /// 0 mentions the word itself; 1...3 calls away from a function that does.
        public let hop: Int
        /// For a mention, what mentions it; for a connected function, "calls it" or "called by it".
        public let why: String
        /// How much the function itself is about the words: its name or class 1, its file 0.6, a line of its code 0.4,
        /// and 0 when only calls connect it with such a function.
        public let weight: Double
    }

    /// An application or one of its parts, with what in it mentions the words.
    public struct Part: Equatable, Sendable {
        /// The way the page names it: `s2` an application, `s2m5` a part of it.
        public let key: String
        public let name: String
        public let functions: Int
        public let matched: Int
        /// The weights of its matched functions.
        public let mass: Double
        /// The strongest of them, as `Unit.function`.
        public let examples: [String]
    }

    public var terms: [String] = []
    public var hits: [Hit] = []
    /// Calls between the hits: the flows through them.
    public var flows: [LivingMap.Link] = []

    static let depth = 3
    /// A function with more neighbours than this is a shared utility: it is shown, and the search does not pass through it.
    static let crowd = 20
    static let flowLimit = 2000
    static let nameWeight = 1.0, fileWeight = 0.6, lineWeight = 0.4
    /// Parts of applications offered for rating: by how much they hold about the words, and by how large a share of them it is.
    static let partsByMass = 30, partsByShare = 20

    public static func terms(_ query: String) -> [String] {
        var seen = Set<String>()
        return query.lowercased().split { $0.isWhitespace || ",;+".contains($0) }.map(String.init)
            .filter { $0.count > 1 && seen.insert($0).inserted }
    }

    /// Whether `term` stands in `text` where a word of it begins.
    static func mentions(_ term: String, in text: String) -> Bool { Words(text).contains([Words(term).letters]) }

    /// `lines` gives the source lines of a file of the map.
    public static func find(_ terms: [String], in map: LivingMap, lines: (String) -> [String]) -> LivingSearch {
        var result = LivingSearch(terms: terms)
        let sought = terms.map { Words($0).letters }.filter { $0.count > 1 }
        guard !sought.isEmpty else { return result }
        func mentions(_ text: String) -> Bool { Words(text).contains(sought) }
        var found: [Int: Hit] = [:]
        // What each file holds is read once: most files mention nothing, and their lines are not looked at one by one.
        var texts: [Int: [String]] = [:]
        var paths: [Int: Bool] = [:], units: [Int: Bool] = [:]
        for (number, brick) in map.bricks.enumerated() {
            let unit = map.units[brick.unit]
            let why: String?, weight: Double
            let classMentions = unit.isClass && (units[brick.unit] ?? mentions(unit.name))
            units[brick.unit] = classMentions
            let pathMentions = paths[brick.file] ?? mentions(map.files[brick.file])
            paths[brick.file] = pathMentions
            if mentions(brick.name) {
                (why, weight) = ("its name", nameWeight)
            } else if classMentions {
                (why, weight) = ("class " + unit.name, nameWeight)
            } else if pathMentions {
                (why, weight) = ("its file", fileWeight)
            } else {
                let source: [String]
                if let known = texts[brick.file] {
                    source = known
                } else {
                    let read = lines(map.files[brick.file])
                    source = mentions(read.joined(separator: "\n")) ? read : []
                    texts[brick.file] = source
                }
                let first = max(1, brick.line), last = min(source.count, brick.end)
                why = first > last ? nil : source[(first - 1)..<last].first(where: mentions)
                    .map { String($0.trimmingCharacters(in: .whitespaces).prefix(90)) }
                weight = lineWeight
            }
            if let why { found[number] = Hit(brick: number, hop: 0, why: why, weight: weight) }
        }

        var callers: [Int: [Int]] = [:], callees: [Int: [Int]] = [:]
        for link in map.reach {
            callers[link.to, default: []].append(link.from)
            callees[link.from, default: []].append(link.to)
        }
        // Up and down are walked apart: going up and then down again would reach most of the program.
        let mentioned = found.keys.sorted()
        for (next, why) in [(callers, "calls it"), (callees, "called by it")] {
            var frontier = mentioned
            var seen = Set(mentioned)
            for hop in 1...depth {
                var reached: [Int] = []
                for number in frontier {
                    let neighbours = next[number] ?? []
                    if hop > 1 && neighbours.count > crowd { continue }
                    for other in neighbours where seen.insert(other).inserted {
                        reached.append(other)
                        if found[other].map({ $0.hop > hop }) ?? true { found[other] = Hit(brick: other, hop: hop, why: why, weight: 0) }
                    }
                }
                frontier = reached
            }
        }
        result.hits = found.values.sorted { ($0.hop, $0.brick) < ($1.hop, $1.brick) }
        result.flows = Array(map.reach.filter { found[$0.from] != nil && found[$0.to] != nil }
            .sorted { (found[$0.from]?.hop ?? 0) + (found[$0.to]?.hop ?? 0) < (found[$1.from]?.hop ?? 0) + (found[$1.to]?.hop ?? 0) }
            .prefix(flowLimit))
        return result
    }

    /// The applications and their parts that mention the words, the ones that hold most about them first.
    public func parts(of map: LivingMap) -> [Part] {
        struct Held { var functions = 0, matched: [Hit] = [] }
        var systems: [Int: Held] = [:], modules: [Int: [Int: Held]] = [:]
        let weights = Dictionary(uniqueKeysWithValues: hits.filter { $0.weight > 0 }.map { ($0.brick, $0) })
        for (number, brick) in map.bricks.enumerated() {
            let unit = map.units[brick.unit]
            systems[unit.system, default: Held()].functions += 1
            modules[unit.system, default: [:]][unit.module, default: Held()].functions += 1
            guard let hit = weights[number] else { continue }
            systems[unit.system]?.matched.append(hit)
            modules[unit.system]?[unit.module]?.matched.append(hit)
        }
        func part(_ key: String, _ name: String, _ held: Held) -> Part {
            let strongest = held.matched.sorted {
                ($0.weight, map.bricks[$0.brick].branches, $1.brick) > ($1.weight, map.bricks[$1.brick].branches, $0.brick)
            }.prefix(10)
            return Part(key: key, name: name, functions: held.functions, matched: held.matched.count,
                        mass: held.matched.reduce(0) { $0 + $1.weight },
                        examples: strongest.map { map.units[map.bricks[$0.brick].unit].name + "." + map.bricks[$0.brick].name })
        }
        func heavier(_ a: Part, _ b: Part) -> Bool { (a.mass, b.key) > (b.mass, a.key) }
        let applications = systems.filter { !$0.value.matched.isEmpty }.map { part("s\($0.key)", map.systems[$0.key].name, $0.value) }
        let inside = modules.flatMap { system, held -> [Part] in
            // An application of one part says nothing more about its part.
            guard map.systems[system].modules.count > 1 else { return [] }
            return held.filter { !$0.value.matched.isEmpty }.map {
                part("s\(system)m\($0.key)", map.systems[system].name + " / " + map.systems[system].modules[$0.key], $0.value)
            }
        }
        let massive = inside.sorted(by: heavier).prefix(Self.partsByMass)
        let dense = inside.filter { $0.matched > 1 }.sorted {
            ($0.mass / Double($0.functions), $1.key) > ($1.mass / Double($1.functions), $0.key)
        }.prefix(Self.partsByShare)
        var chosen: [String: Part] = [:]
        for item in Array(massive) + Array(dense) { chosen[item.key] = item }
        return applications.sorted(by: heavier) + chosen.values.sorted(by: heavier)
    }
}

/// A text as identifiers are read: its letters and digits in lower case, and where each word of it begins, so that
/// `risk` is found in `checkRisk` and `RISK_LIMIT` and not in `asterisk`, and `killswitch` in `kill_switch`.
struct Words {
    private(set) var letters: [UInt32] = []
    private var starts: [Int] = []

    init(_ text: String) {
        enum Kind { case separator, small, capital, digit }
        func kind(_ scalar: Unicode.Scalar) -> Kind {
            switch scalar.value {
            case 97...122: return .small
            case 65...90: return .capital
            case 48...57: return .digit
            case 0..<128: return .separator
            default:
                if scalar.properties.isUppercase { return .capital }
                if scalar.properties.isAlphabetic { return .small }
                return .separator
            }
        }
        let scalars = text.unicodeScalars
        var previous = Kind.separator
        var index = scalars.startIndex
        while index != scalars.endIndex {
            let scalar = scalars[index]
            let current = kind(scalar)
            scalars.formIndex(after: &index)
            defer { previous = current }
            guard current != .separator else { continue }
            // A word begins after a separator, at a capital after a small letter, at the capital that starts a word
            // after capitals (the S of `HTTPServer`), and where letters and digits meet.
            if previous == .separator || (current == .capital && previous == .small)
                || (current == .digit) != (previous == .digit)
                || (current == .capital && previous == .capital && index != scalars.endIndex && kind(scalars[index]) == .small) {
                starts.append(letters.count)
            }
            if current != .capital {
                letters.append(scalar.value)
            } else if scalar.value < 128 {
                letters.append(scalar.value + 32)
            } else {
                letters.append(contentsOf: scalar.properties.lowercaseMapping.unicodeScalars.map(\.value))
            }
        }
    }

    /// Whether one of `terms` (as `letters` of their own) stands where a word of this text begins.
    func contains(_ terms: [[UInt32]]) -> Bool {
        starts.contains { start in
            terms.contains { term in
                start + term.count <= letters.count && letters[start..<(start + term.count)].elementsEqual(term)
            }
        }
    }
}
