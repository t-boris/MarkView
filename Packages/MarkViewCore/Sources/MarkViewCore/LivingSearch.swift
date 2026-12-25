import Foundation

/// What in a program is connected with a word: the functions that mention it, and those that reach them or are reached by them.
public struct LivingSearch: Codable, Equatable, Sendable {
    public struct Hit: Codable, Equatable, Sendable {
        public let brick: Int
        /// 0 mentions the word itself; 1...3 calls away from a function that does.
        public let hop: Int
        /// For a mention, what mentions it; for a connected function, "calls it" or "called by it".
        public let why: String
    }

    public var terms: [String] = []
    public var hits: [Hit] = []
    /// Calls between the hits: the flows through them.
    public var flows: [LivingMap.Link] = []

    static let depth = 3
    /// A function with more neighbours than this is a shared utility: it is shown, and the search does not pass through it.
    static let crowd = 20
    static let flowLimit = 2000

    public static func terms(_ query: String) -> [String] {
        var seen = Set<String>()
        return query.lowercased().split { $0.isWhitespace || ",;+".contains($0) }.map(String.init)
            .filter { $0.count > 1 && seen.insert($0).inserted }
    }

    /// `lines` gives the source lines of a file of the map.
    public static func find(_ terms: [String], in map: LivingMap, lines: (String) -> [String]) -> LivingSearch {
        var result = LivingSearch(terms: terms)
        guard !terms.isEmpty else { return result }
        func mentions(_ text: String) -> Bool { terms.contains { text.contains($0) } }
        var found: [Int: Hit] = [:]
        var texts: [Int: [String]] = [:]
        for (number, brick) in map.bricks.enumerated() {
            let why: String?
            if mentions(brick.name.lowercased()) {
                why = "its name"
            } else if mentions(map.units[brick.unit].name.lowercased()) {
                why = "class " + map.units[brick.unit].name
            } else if mentions(map.files[brick.file].lowercased()) {
                why = "its file"
            } else {
                let source = texts[brick.file] ?? lines(map.files[brick.file])
                texts[brick.file] = source
                let first = max(1, brick.line), last = min(source.count, brick.end)
                why = first > last ? nil : source[(first - 1)..<last].first { mentions($0.lowercased()) }
                    .map { String($0.trimmingCharacters(in: .whitespaces).prefix(90)) }
            }
            if let why { found[number] = Hit(brick: number, hop: 0, why: why) }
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
                        if found[other].map({ $0.hop > hop }) ?? true { found[other] = Hit(brick: other, hop: hop, why: why) }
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
}
