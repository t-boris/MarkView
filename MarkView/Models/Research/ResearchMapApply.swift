import Foundation

/// Which nodes and changes of a run enter the map: the guards, and the verification of what is written.
extension ResearchMapRun {
    private typealias Verify = ([Evidence]) -> [ResearchMap.Evidence]

    /// Applies events to the map; returns the ids of the nodes created. `pathExists` verifies the
    /// repository files the agent cited; when `root` is provided, also checks cited line ranges,
    /// cited symbols in file content, and web availability (REQ-008).
    mutating func apply(_ events: [Event], to map: inout ResearchMap, pathExists: (String) -> Bool,
                        root: URL? = nil, webAllowed: Bool = true) -> [String] {
        func verify(_ evidence: [Evidence]) -> [ResearchMap.Evidence] {
            evidence.map {
                ResearchMap.verifiedContent(ResearchMap.Evidence(label: $0.label, text: $0.text, source: $0.source),
                                            root: root, pathExists: pathExists, webAllowed: webAllowed)
            }
        }
        var created: [String] = []
        let rootID = map.root?.id ?? "n1"
        for event in events {
            switch event {
            case .root(let draft):
                applyRoot(draft, to: &map, verify: verify)
            case .update(let patch):
                applyUpdate(patch, to: &map, verify: verify)
            case .node(let ref, let parent, let draft):
                guard let parentID = admittedParent(parent, in: map, rootID: rootID),
                      let id = addNode(draft, under: parentID, to: &map, verify: verify) else { refused += 1; continue }
                created.append(id)
                if !ref.isEmpty { refs[ref] = id }
            }
        }
        return created
    }

    private mutating func applyRoot(_ draft: Draft, to map: inout ResearchMap, verify: Verify) {
        guard mode == .research, let rootNode = map.root else { return }
        var edit = rootNode
        edit.title = ResearchMap.clean(title: draft.title)
        edit.description = ResearchMap.clean(description: draft.description)
        edit.tags = ResearchMap.clean(tags: draft.tags)
        edit.evidence = verify(draft.evidence)
        if let i = map.index(of: rootNode.id) { map.nodes[i] = edit }
        refs["root"] = rootNode.id
    }

    /// The one change of a single-node run.
    private mutating func applyUpdate(_ patch: Patch, to map: inout ResearchMap, verify: Verify) {
        guard let target = mode.singleNode, updated == 0, let i = map.index(of: target),
              let node = patched(map.nodes[i], with: patch, verify: verify), node != map.nodes[i] else { refused += 1; return }
        map.nodes[i] = node
        updated += 1
    }

    /// `node` with what this run's action takes from the patch; nil when the patch lacks what the action needs.
    private func patched(_ node: ResearchMap.Node, with patch: Patch, verify: Verify) -> ResearchMap.Node? {
        var node = node
        switch mode {
        case .describe:
            guard let text = patch.description.map({ ResearchMap.clean(description: $0) }), !text.isEmpty else { return nil }
            node.description = text
            node.evidence = Self.merged(node.evidence, verify(patch.evidence ?? []))
        case .correct:
            if let title = patch.title.map({ ResearchMap.clean(title: $0) }), !title.isEmpty { node.title = title }
            if let text = patch.description.map({ ResearchMap.clean(description: $0) }), !text.isEmpty { node.description = text }
            // An empty list is not a replacement: the findings are never wiped by an answer that forgot them.
            if let evidence = patch.evidence, !evidence.isEmpty { node.evidence = verify(evidence) }
        case .investigate:
            node.evidence = Self.merged(node.evidence, verify(patch.evidence ?? []))
        case .research, .develop, .continuation:
            return nil
        }
        return node
    }

    /// The node a new one may be added under: the reference resolves and the limits of the run leave room.
    private func admittedParent(_ parent: String, in map: ResearchMap, rootID: String) -> String? {
        guard let parentID = resolve(parent, in: map, rootID: rootID),
              added < limits.nodes, map.children(of: parentID).count < limits.children,
              depthBelowBase(of: parentID, in: map) + 1 <= limits.depth else { return nil }
        return parentID
    }

    /// Adds the drafted node unless its parent already has that topic; returns its id.
    private mutating func addNode(_ draft: Draft, under parentID: String, to map: inout ResearchMap, verify: Verify) -> String? {
        let title = ResearchMap.clean(title: draft.title)
        if map.children(of: parentID).contains(where: { $0.title.caseInsensitiveCompare(title) == .orderedSame }) { return nil }
        var node = ResearchMap.Draft(title: title, description: draft.description, tags: draft.tags)
        node.evidence = verify(draft.evidence)
        node.number = draft.number
        guard let id = try? map.addNode(parent: parentID, draft: node) else { return nil }
        added += 1
        return id
    }

    /// The old findings followed by the new ones that say something the old ones do not.
    private static func merged(_ old: [ResearchMap.Evidence], _ new: [ResearchMap.Evidence]) -> [ResearchMap.Evidence] {
        var result = old
        for item in new where !result.contains(where: { $0.text.caseInsensitiveCompare(item.text) == .orderedSame && $0.source == item.source }) {
            result.append(item)
        }
        return result
    }

    /// The node id a parent reference names, if the run may add under it.
    private func resolve(_ parent: String, in map: ResearchMap, rootID: String) -> String? {
        switch mode {
        case .develop(let node):
            let id = named(parent, baseNames: ["", "root", "node", "selected"], base: node)
            return map.node(id) != nil && map.isInSubtree(id, of: node) ? id : nil
        case .research, .continuation:
            let id = named(parent, baseNames: ["", "root"], base: refs["root"] ?? rootID)
            return map.node(id) != nil ? id : nil
        case .describe, .correct, .investigate:
            return nil   // these runs add no nodes
        }
    }

    /// `base` for one of the words that mean it, else the node of an earlier ref, else the reference as an id.
    private func named(_ reference: String, baseNames: [String], base: String) -> String {
        baseNames.contains(reference.lowercased()) ? base : refs[reference] ?? reference
    }

    private func depthBelowBase(of id: String, in map: ResearchMap) -> Int {
        switch mode {
        case .develop(let node): return map.depth(of: id) - map.depth(of: node)
        case .research, .continuation, .describe, .correct, .investigate: return map.depth(of: id)
        }
    }
}
