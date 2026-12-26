import Foundation

/// The names of the parts a program falls into. The code only shows which pieces belong together; the file the rest of a
/// part uses most says nothing about what the part is for, so the assistant names each part from everything in it.
public struct LivingPartNames: Codable, Equatable, Sendable {
    /// What the assistant reads about one part: the name the code gave it, its classes and files with their paths,
    /// its functions.
    public struct Part: Equatable, Sendable {
        public let current: String
        public let units: [String]
        public let functions: [String]
    }

    /// The question the names answer, so an unchanged program is not asked again.
    public var key: String
    /// The name the code gave a part → the name to show.
    public var names: [String: String]

    public init(key: String, names: [String: String]) {
        self.key = key
        self.names = names
    }

    /// What each part is called before naming; the second part of one name is told apart by a number.
    private static func keys(_ map: LivingMap) -> [String] {
        var seen: [String: Int] = [:]
        return map.systems.map { system in
            seen[system.name, default: 0] += 1
            let count = seen[system.name] ?? 1
            return count == 1 ? system.name : "\(system.name) \(count)"
        }
    }

    /// The largest parts, each with what is used most in it.
    public static func parts(of map: LivingMap, limit: Int = 24) -> [Part] {
        let keys = keys(map)
        var members: [Int: [Int]] = [:]
        for (number, brick) in map.bricks.enumerated() { members[map.units[brick.unit].system, default: []].append(number) }
        var users = Array(repeating: 0, count: map.units.count)
        for link in map.links { users[link.to] += link.count }
        return members.keys
            .filter { map.systems[$0].name != LivingMap.unlinkedName }
            .sorted { (members[$1]?.count ?? 0, $0) < (members[$0]?.count ?? 0, $1) }
            .prefix(limit)
            .map { system in
                let bricks = members[system] ?? []
                let units = Set(bricks.map { map.bricks[$0].unit }).sorted { (users[$1], $0) < (users[$0], $1) }
                let ranked = bricks.sorted { (users[map.bricks[$1].unit], $0) < (users[map.bricks[$0].unit], $1) }
                var seen = Set<String>()
                let functions = ranked.map { map.bricks[$0].name }.filter { seen.insert($0).inserted }
                return Part(current: keys[system],
                            units: units.prefix(20).map { "\(map.units[$0].name) (\(map.files[map.units[$0].file]))" }, functions: Array(functions.prefix(40)))
            }
    }

    /// Renames the parts it knows. A name already taken keeps the code's own name beside it.
    public func apply(to map: inout LivingMap) {
        let keys = Self.keys(map)
        var taken = Set(map.systems.indices.filter { names[keys[$0]] == nil }.map { map.systems[$0].name })
        for index in map.systems.indices {
            guard let name = names[keys[index]], !name.isEmpty else { continue }
            let unique = taken.contains(name) ? name + " · " + map.systems[index].name : name
            taken.insert(unique)
            map.systems[index].name = unique
        }
    }
}
