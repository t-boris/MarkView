import Foundation

/// The check of a diagram against the project: what is repaired here and what the agent has to fix.
extension DiagramAI {
    /// Cleans trivial slips (stray quotes, empty strings, unknown kinds) and lists the problems that
    /// only the agent can fix. The list is empty when the diagram is usable.
    static func validate(_ input: DiagramSpec, root: URL) -> (DiagramSpec, [String]) {
        var spec = input
        var problems: [String] = []
        cleanHeader(&spec)
        if spec.question.isEmpty { problems.append("`question` is empty: state the one question the diagram answers") }
        spec.nodes = usableNodes(spec.nodes, root: root, problems: &problems)
        spec.edges = usableEdges(spec.edges, ids: Set(spec.nodes.map(\.id)), problems: &problems)
        problems += shapeProblems(spec)
        return (spec, problems)
    }

    /// A regular expression written into the app; it cannot fail for a user's input.
    static func constantRegex(_ pattern: String) -> NSRegularExpression {
        do {
            return try NSRegularExpression(pattern: pattern)
        } catch {
            preconditionFailure("The built-in pattern \(pattern) is not a valid regular expression")
        }
    }

    private static func clean(_ text: String) -> String {
        text.replacingOccurrences(of: "\"", with: "'").replacingOccurrences(of: "\n", with: " ")
            .replacingOccurrences(of: "|", with: "/")
            .trimmingCharacters(in: .whitespacesAndNewlines)
    }

    /// The cleaned text, nil when nothing is left of it.
    private static func cleanOptional(_ text: String?) -> String? {
        text.map(clean).flatMap { $0.isEmpty ? nil : $0 }
    }

    private static func cleanHeader(_ spec: inout DiagramSpec) {
        spec.title = clean(spec.title)
        spec.question = clean(spec.question)
        spec.takeaway = clean(spec.takeaway)
        spec.direction = spec.direction == "TB" ? "TB" : "LR"
        spec.omitted = cleanOptional(spec.omitted)
    }

    // MARK: Nodes

    private static func usableNodes(_ nodes: [DiagramSpec.Node], root: URL, problems: inout [String]) -> [DiagramSpec.Node] {
        let idPattern = constantRegex("^[A-Za-z][A-Za-z0-9_]*$")
        var seen = Set<String>()
        var kept: [DiagramSpec.Node] = []
        for var node in nodes {
            node.label = clean(node.label)
            node.note = cleanOptional(node.note)
            node.group = cleanOptional(node.group)
            if !DiagramSpec.nodeKinds.contains(node.kind) { node.kind = "process" }
            if idPattern.firstMatch(in: node.id, range: NSRange(node.id.startIndex..., in: node.id)) == nil {
                problems.append("node id '\(node.id)' must be letters, digits and underscore, starting with a letter")
                continue
            }
            if !seen.insert(node.id).inserted { problems.append("node id '\(node.id)' is used twice"); continue }
            if node.label.isEmpty { problems.append("node '\(node.id)' has no label"); continue }
            checkSource(of: &node, root: root, problems: &problems)
            kept.append(node)
        }
        return kept
    }

    /// Keeps `source` only when the file it names exists in the project.
    private static func checkSource(of node: inout DiagramSpec.Node, root: URL, problems: inout [String]) {
        guard let source = node.source.map(clean), !source.isEmpty else {
            node.source = nil
            return
        }
        let path = source.split(separator: ":").first.map(String.init) ?? source
        if FileManager.default.fileExists(atPath: root.appendingPathComponent(path).path) {
            node.source = source
        } else {
            problems.append("node '\(node.id)': source '\(path)' does not exist in the project; give the real path or leave `source` empty for an external system")
            node.source = nil
        }
    }

    // MARK: Edges and shape

    private static func usableEdges(_ edges: [DiagramSpec.Edge], ids: Set<String>, problems: inout [String]) -> [DiagramSpec.Edge] {
        var kept: [DiagramSpec.Edge] = []
        var seen = Set<String>()
        for var edge in edges {
            edge.label = clean(edge.label)
            edge.evidence = cleanOptional(edge.evidence)
            if !ids.contains(edge.from) || !ids.contains(edge.to) {
                problems.append("edge \(edge.from) -> \(edge.to) uses an id that is not a node")
                continue
            }
            if edge.from == edge.to { continue }
            if edge.label.isEmpty { problems.append("edge \(edge.from) -> \(edge.to) has no label: say what happens on it"); continue }
            if seen.insert("\(edge.from)>\(edge.to)>\(edge.label)").inserted { kept.append(edge) }
        }
        return kept
    }

    /// What is wrong with the diagram as a whole: its size, its groups and how its parts are connected.
    private static func shapeProblems(_ spec: DiagramSpec) -> [String] {
        var problems: [String] = []
        if spec.nodes.count < 2 { problems.append("fewer than 2 usable nodes") }
        if spec.nodes.count > DiagramSpec.maxNodes {
            problems.append("\(spec.nodes.count) nodes: at most \(DiagramSpec.maxNodes). Merge details into representative nodes and note what was left out in `omitted`")
        }
        let groups = Set(spec.nodes.compactMap(\.group))
        if groups.count > DiagramSpec.maxGroups {
            problems.append("\(groups.count) groups: at most \(DiagramSpec.maxGroups)")
        }
        let connected = Set(spec.edges.flatMap { [$0.from, $0.to] })
        let loose = spec.nodes.filter { !connected.contains($0.id) }.map(\.id)
        if !loose.isEmpty { problems.append("nodes without any edge: \(loose.joined(separator: ", ")); connect them or remove them") }
        if !spec.nodes.isEmpty, spec.edges.count < spec.nodes.count - 1 {
            problems.append("only \(spec.edges.count) edges for \(spec.nodes.count) nodes: the diagram does not show how the parts relate")
        }
        return problems
    }
}
