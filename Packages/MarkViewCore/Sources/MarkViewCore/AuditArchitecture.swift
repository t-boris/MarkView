
/// What the Architecture screen draws (REQ-013): the project's components in their layers and what depends on what.
/// A component whose files lie in two layers (the model and the views of one feature) is one node in each.
public struct AuditArchitecture: Codable, Equatable, Sendable {
    /// One component's production code in one layer.
    public struct Node: Codable, Equatable, Hashable, Sendable, Identifiable {
        public let component: String
        public let name: String
        /// The layer's name, or nil while the project declares no layers or the files match none.
        public let layer: String?
        /// Lines of production code.
        public let lines: Int
        public var paths: [String]? = nil
        public var id: String { "\(component)|\(layer ?? "")" }
    }

    /// What one node uses of another, with the number of places that break the layer rule.
    public struct Edge: Codable, Equatable, Hashable, Sendable, Identifiable {
        public let from: String
        public let to: String
        /// Places where a file of `from` uses a file of `to`.
        public let count: Int
        /// How many of them go from an inner layer to an outer one.
        public let forbidden: Int
        public var id: String { "\(from)>\(to)" }
    }

    /// The layers' names, inner first; empty while none are declared.
    public var layers: [String]
    public var nodes: [Node]
    public var edges: [Edge]
    public var isDraft: Bool? = nil

    /// Places where one node uses another.
    public var dependencies: Int { edges.reduce(0) { $0 + $1.count } }
    public var forbidden: Int { edges.reduce(0) { $0 + $1.forbidden } }
    /// The share of dependencies that follow the rule, in percent, or nil while there is nothing to judge.
    public var conformance: Int? {
        guard isDraft != true, !layers.isEmpty, dependencies > 0 else { return nil }
        let share = Double(dependencies - forbidden) / Double(dependencies) * 100
        // 100 is only said when nothing breaks the rule.
        return forbidden > 0 ? min(99, Int(share.rounded(.down))) : 100
    }

    /// The edge of the diagram each dependency against the rule belongs to, so that a line of the picture can be
    /// answered with its places. The key is the place as its problem names it: `path|From → To|what`.
    public static func edges(of check: AuditLayerCheck, components: AuditComponents.Index) -> [String: String] {
        var result: [String: String] = [:]
        for violation in check.violations where violation.rule == .outward {
            guard let target = violation.target, let to = violation.to,
                  let from = components.component(of: violation.path), let used = components.component(of: target) else { continue }
            result["\(violation.path)|\(violation.layers)|\(violation.what)"] = "\(from)|\(violation.from)>\(used)|\(to)"
        }
        return result
    }

    /// Builds the graph from the measured production files; uses inside one node and uses of test files are left out.
    public static func make(files: [AuditFile], dependencies: AuditDependencies, rules: AuditRules?, components: AuditComponents.Index,
                            draft: AuditRules? = nil) -> AuditArchitecture {
        let preview = rules == nil && draft != nil
        let rules = rules ?? draft
        let matcher = rules.map(AuditLayerMatcher.init)
        let names = rules?.layers.map(\.name) ?? []
        var nodeOf: [String: String] = [:]
        var layerOf: [String: Int] = [:]
        var lines: [String: Int] = [:]
        var paths: [String: [String]] = [:]
        var described: [String: Node] = [:]
        for file in files where !file.isTest {
            guard let component = components.component(of: file.path) else { continue }
            let layer = matcher?.layer(of: file.path)
            let node = Node(component: component, name: components.name(of: component), layer: layer.map { names[$0] }, lines: 0)
            nodeOf[file.path] = node.id
            paths[node.id, default: []].append(file.path)
            if let layer { layerOf[file.path] = layer }
            lines[node.id, default: 0] += file.lines
            described[node.id] = node
        }
        var counts: [[String]: (count: Int, forbidden: Int)] = [:]
        for use in dependencies.uses {
            guard let from = nodeOf[use.path], let to = nodeOf[use.target], from != to else { continue }
            var entry = counts[[from, to]] ?? (0, 0)
            entry.count += 1
            if !preview, let inner = layerOf[use.path], let outer = layerOf[use.target], inner < outer { entry.forbidden += 1 }
            counts[[from, to]] = entry
        }
        let nodes = described.values.map { Node(component: $0.component, name: $0.name, layer: $0.layer, lines: lines[$0.id] ?? 0, paths: paths[$0.id]?.sorted()) }
            .sorted { ($1.lines, $0.id) < ($0.lines, $1.id) }
        let edges = counts.map { Edge(from: $0.key[0], to: $0.key[1], count: $0.value.count, forbidden: $0.value.forbidden) }
            .sorted { ($1.forbidden, $1.count, $0.id) < ($0.forbidden, $0.count, $1.id) }
        return AuditArchitecture(layers: names, nodes: nodes, edges: edges, isDraft: preview ? true : nil)
    }
}
