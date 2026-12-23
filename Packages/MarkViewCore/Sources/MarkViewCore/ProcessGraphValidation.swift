import Foundation

extension ProcessGraph {
    /// Throws a `ValidationError` naming every broken rule. `lineCounts` holds the length of each readable source file.
    /// A graph whose header or size is wrong is rejected before its blocks are looked at.
    public func validate(lineCounts: [String: Int]) throws {
        let header = headerProblems() + sizeProblems()
        guard header.isEmpty else { throw ValidationError(problems: header) }

        // With duplicate ids the later block wins; the duplicate itself is reported.
        let byID = Dictionary(nodes.map { ($0.id, $0) }, uniquingKeysWith: { _, last in last })
        var problems = nodeProblems()
        problems += hierarchyProblems(byID)
        problems += edgeProblems(byID)
        problems += sources.flatMap { Self.problems(of: $0, lineCounts: lineCounts) }
        if problems.isEmpty && hasUnmarkedCycle() { problems.append("A cycle needs an explicit return transition") }
        if !problems.isEmpty { throw ValidationError(problems: problems) }
    }

    private func headerProblems() -> [String] {
        var problems: [String] = []
        if version != 1 { problems.append("Unsupported process graph version") }
        if Self.isBlankOrLonger(title, than: 200) { problems.append("The process needs a title of at most 200 characters") }
        if Self.isBlankOrLonger(question, than: 4000) {
            problems.append("The process needs a question of at most 4000 characters")
        }
        if takeaway.isEmpty || takeaway.count > 4000 || omitted.count > 4000 { problems.append("Invalid process description") }
        return problems
    }

    private func sizeProblems() -> [String] {
        var problems: [String] = []
        if nodes.count < 2 || nodes.count > Self.maxNodes { problems.append("Invalid process node count") }
        if edges.isEmpty || edges.count > Self.maxEdges { problems.append("Invalid process edge count") }
        return problems
    }

    private func nodeProblems() -> [String] {
        var seen = Set<String>()
        return nodes.flatMap { node -> [String] in
            var problems: [String] = []
            if !Self.validID(node.id) || !seen.insert(node.id).inserted {
                problems.append("Invalid or duplicate node id: \(node.id.prefix(96))")
            }
            return problems + Self.contentProblems(of: node)
        }
    }

    private static func contentProblems(of node: Node) -> [String] {
        var problems: [String] = []
        if node.title.isEmpty || node.title.count > 120 { problems.append("Invalid title for \(node.id)") }
        if node.explanation.isEmpty || node.explanation.count > 4000 || hasOversizedField(node) {
            problems.append("Invalid explanation for \(node.id)")
        }
        if node.sources.count > 8 || (node.kind != .external && node.sources.isEmpty) {
            problems.append("Node \(node.id) needs 1-8 source ranges")
        }
        return problems
    }

    private static func hasOversizedField(_ node: Node) -> Bool {
        node.input.count > 2000 || node.output.count > 2000 || node.symbol.count > 200
    }

    private func hierarchyProblems(_ byID: [String: Node]) -> [String] {
        var problems = nodes.compactMap { Self.parentChainProblem(of: $0, byID: byID) }
        if Dictionary(grouping: nodes, by: { $0.parent ?? "<root>" }).values.contains(where: { $0.count > Self.maxSiblings }) {
            problems.append("A level has more than \(Self.maxSiblings) blocks; introduce source-grounded groups")
        }
        return problems
    }

    private static func parentChainProblem(of node: Node, byID: [String: Node]) -> String? {
        var cursor = node.parent
        var seen: Set<String> = [node.id]
        while let parent = cursor {
            guard seen.insert(parent).inserted else { return "Parent cycle at \(node.id)" }
            guard let ancestor = byID[parent] else { return "Missing parent of \(node.id)" }
            if seen.count > maxDepth { return "Hierarchy is too deep at \(node.id)" }
            cursor = ancestor.parent
        }
        return nil
    }

    private func edgeProblems(_ byID: [String: Node]) -> [String] {
        var edgeIDs = Set<String>()
        return edges.flatMap { edge -> [String] in
            var problems: [String] = []
            if !Self.validID(edge.id) || !edgeIDs.insert(edge.id).inserted { problems.append("Invalid or duplicate edge id") }
            return problems + Self.transitionProblems(of: edge, byID: byID)
        }
    }

    private static func transitionProblems(of edge: Edge, byID: [String: Node]) -> [String] {
        var problems: [String] = []
        if byID[edge.from] == nil || byID[edge.to] == nil { problems.append("Edge \(edge.id) has an unknown endpoint") }
        if edge.from == edge.to && edge.kind != .return { problems.append("Self-transition \(edge.id) must be a return") }
        if isBlankOrLonger(edge.label, than: 160) {
            problems.append("Edge \(edge.id) needs a short condition or handoff label")
        }
        if edge.sources.count > 8 || (edge.sources.isEmpty && byID[edge.from]?.kind != .external) {
            problems.append("Edge \(edge.id) needs source evidence")
        }
        return problems
    }

    private static func problems(of source: Source, lineCounts: [String: Int]) -> [String] {
        var problems: [String] = []
        if (source.note?.count ?? 0) > 2000 { problems.append("A source explanation is too long") }
        if !source.isProjectRelative {
            problems.append("Invalid project-relative source path")
        } else if !isInside(source, lineCounts: lineCounts) {
            problems.append("Missing source or invalid line range: \(source.path.prefix(200)):\(source.line)-\(source.endLine)")
        }
        return problems
    }

    private static func isInside(_ source: Source, lineCounts: [String: Int]) -> Bool {
        guard let count = lineCounts[source.path] else { return false }
        return source.line > 0 && source.endLine >= source.line && source.endLine <= count
    }

    private static func isBlankOrLonger(_ text: String, than limit: Int) -> Bool {
        text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || text.count > limit
    }

    private static func validID(_ value: String) -> Bool {
        !value.isEmpty && value.utf8.count <= 96 && value.utf8.allSatisfy {
            (48...57).contains($0) || (65...90).contains($0) || (97...122).contains($0) || [45, 46, 95].contains($0)
        }
    }

    private func hasUnmarkedCycle() -> Bool {
        var indegree = Dictionary(nodes.map { ($0.id, 0) }, uniquingKeysWith: { first, _ in first })
        var outgoing: [String: [String]] = [:]
        for edge in edges where edge.kind != .return {
            indegree[edge.to, default: 0] += 1
            outgoing[edge.from, default: []].append(edge.to)
        }
        var ready = indegree.filter { $0.value == 0 }.map(\.key)
        var visited = 0
        while let id = ready.popLast() {
            visited += 1
            for target in outgoing[id] ?? [] {
                indegree[target, default: 0] -= 1
                if indegree[target] == 0 { ready.append(target) }
            }
        }
        return visited != nodes.count
    }
}
