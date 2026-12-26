import CryptoKit
import Foundation

/// The assistant's names for the parts of a program. The code shows which pieces belong together; what a part is for
/// the assistant reads from everything in it. Every view reads the parts through here, so each has one name everywhere.
public struct LivingPartNames: Codable, Equatable, Sendable {
    /// What the assistant reads about one part: its classes and files with their paths, and its functions.
    public struct Part: Equatable, Sendable {
        public let id: String
        public let units: [String]
        public let functions: [String]

        /// Changes when what was read about the part changes: only then is it asked again.
        public var key: String {
            let text = (units + functions).joined(separator: "\n")
            return SHA256.hash(data: Data(text.utf8)).prefix(12).map { String(format: "%02x", $0) }.joined()
        }
    }

    /// Part id → the name to show.
    public var names: [String: String]
    /// Part id → the key the name answers.
    public var asked: [String: String]

    public init(names: [String: String] = [:], asked: [String: String] = [:]) {
        self.names = names
        self.asked = asked
    }

    public static func file(_ root: URL) -> URL {
        ProjectPaths.xrayCacheFolder(root).appendingPathComponent("part-names.json")
    }

    public static func load(_ root: URL) -> LivingPartNames {
        guard let data = try? Data(contentsOf: file(root)) else { return .init() }
        return StoredJSON.decode(LivingPartNames.self, from: data, owner: "part name cache") ?? .init()
    }

    /// Every part whose name the code does not settle, the largest first, each with what is used most in it.
    public static func parts(of index: SourceIndexSnapshot) -> [Part] {
        var users: [String: Set<String>] = [:]
        for relation in index.relations where relation.source.filePath != relation.targetPath {
            users[relation.targetPath, default: []].insert(relation.source.filePath)
        }
        return index.groups.filter { $0.isFixed != true && $0.paths.count > 1 }
            .sorted { ($1.paths.count, $0.id) < ($0.paths.count, $1.id) }
            .map { group in
                let ranked = group.paths.sorted { (users[$1]?.count ?? 0, $0) < (users[$0]?.count ?? 0, $1) }
                let units = ranked.prefix(20).map { path in
                    let type = index.declarations(in: path).first { $0.kind == .type }?.name
                    return "\(type ?? (path as NSString).lastPathComponent) (\(path))"
                }
                var seen = Set<String>()
                let functions = ranked.flatMap { index.declarations(in: $0).filter { $0.kind != .type }.map(\.name) }
                    .filter { seen.insert($0).inserted }
                return Part(id: group.id, units: units, functions: Array(functions.prefix(40)))
            }
    }

    /// The parts that have no name for what they hold now.
    public func missing(_ parts: [Part]) -> [Part] { parts.filter { asked[$0.id] != $0.key } }

    public mutating func record(_ answered: [String: String], for parts: [Part]) {
        for part in parts {
            guard let name = answered[part.id], !name.isEmpty else { continue }
            names[part.id] = name
            asked[part.id] = part.key
        }
    }

    /// The parts under the names known for them. A name already taken keeps the code's own name beside it.
    public func apply(to groups: [IndexedSourceGroup]) -> [IndexedSourceGroup] {
        var taken = Set(groups.filter { $0.isFixed == true || names[$0.id] == nil }.map(\.name))
        return groups.map { group in
            guard group.isFixed != true, let name = names[group.id] else { return group }
            let unique = taken.contains(name) ? name + " · " + group.name : name
            taken.insert(unique)
            var value = group
            value.name = unique
            return value
        }
    }
}
