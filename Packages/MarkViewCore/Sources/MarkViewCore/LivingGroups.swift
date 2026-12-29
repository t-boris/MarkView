/// The person's own grouping on top of the inferred one: classes moved between systems and modules, and new names.
/// The rules are applied in the order they were made, each to the map as the rules before it left it.
public struct LivingGroups: Codable, Equatable, Sendable {
    public struct Rule: Codable, Equatable, Sendable {
        public enum Kind: String, Codable, Sendable { case move, renameSystem, renameModule }
        public let kind: Kind
        /// For a move: the class (or the free functions) by its file and name.
        public var file = ""
        public var unit = ""
        /// The destination of a move, or the group being renamed.
        public var system = ""
        public var module = ""
        /// The new name of a renamed group.
        public var name = ""

        public init(kind: Kind, file: String = "", unit: String = "", system: String = "", module: String = "", name: String = "") {
            self.kind = kind
            self.file = file
            self.unit = unit
            self.system = system
            self.module = module
            self.name = name
        }

        /// A rule that says everything its kind needs.
        public var isComplete: Bool {
            switch kind {
            case .move: return !file.isEmpty && !unit.isEmpty && !system.isEmpty && !module.isEmpty
            case .renameSystem: return !system.isEmpty && !name.isEmpty
            case .renameModule: return !system.isEmpty && !module.isEmpty && !name.isEmpty
            }
        }
    }

    public var rules: [Rule] = []

    public init(rules: [Rule] = []) { self.rules = rules }

    /// Applies the rules; a group that does not exist is made by a move into it. A rule whose class or group is gone
    /// changes nothing and is counted in `map.staleRules`.
    public func apply(to map: inout LivingMap) {
        for rule in rules where !Self.apply(rule, to: &map) { map.staleRules += 1 }
        // A class that was moved is in another module now: the groups inside the modules are found again.
        if rules.contains(where: { $0.kind == .move }) { map.divideLargeLevels() }
    }

    private static func apply(_ rule: Rule, to map: inout LivingMap) -> Bool {
        let system = map.systems.firstIndex { $0.name == rule.system }
        switch rule.kind {
        case .move:
            guard let number = map.units.firstIndex(where: { $0.name == rule.unit && map.files[$0.file] == rule.file }) else {
                return false
            }
            let target = system ?? map.systems.count
            if system == nil { map.systems.append(.init(name: rule.system, modules: [])) }
            let module = map.systems[target].modules.firstIndex(of: rule.module) ?? map.systems[target].modules.count
            if module == map.systems[target].modules.count { map.systems[target].modules.append(rule.module) }
            map.units[number].system = target
            map.units[number].module = module
        case .renameSystem:
            guard let system else { return false }
            map.systems[system].name = rule.name
        case .renameModule:
            guard let system, let module = map.systems[system].modules.firstIndex(of: rule.module) else { return false }
            map.systems[system].modules[module] = rule.name
        }
        return true
    }
}
