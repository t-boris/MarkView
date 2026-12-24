import Foundation

/// An outline as boxes of the diagram.
extension XRayContent {
    // MARK: - Diagram nodes

    /// Nodes below the file box `fileId`. Sparse parts and type groups are skipped in
    /// the diagram, including for cached outlines, while every item keeps its stable ID.
    /// `idBase` prefixes the ids (the Logical view's `l:e:<path>#` unless given, e.g. a Book
    /// section's own id for the items under it).
    static func nodes(for outline: Outline, path: String, fileId: String, idBase: String? = nil) -> [ArchNode] {
        var result: [ArchNode] = []
        let base = idBase ?? ("l:e:" + path + "#")
        for (ci, collection) in outline.collections.enumerated() {
            let collectionId = base + "\(ci)"
            let itemCount = collection.groups.reduce(0) { $0 + $1.items.count }
            var parent = fileId
            if outline.collections.count > 1 && itemCount >= 4 {
                result.append(ArchNode(id: collectionId, parent: fileId, kind: "collection", name: collection.name,
                                      path: path, files: itemCount, summary: collection.summary))
                parent = collectionId
            }
            for (gi, group) in collection.groups.enumerated() {
                let boxed = collection.groups.count > 1 && !group.name.isEmpty && group.items.count >= 4
                result.append(contentsOf: groupNodes(group, id: collectionId + ".\(gi)", parent: parent, path: path, boxed: boxed))
            }
        }
        return result
    }

    /// The items of one type group, under a box of their own when `boxed`.
    private static func groupNodes(_ group: Group, id: String, parent: String, path: String, boxed: Bool) -> [ArchNode] {
        var nodes: [ArchNode] = []
        if boxed {
            nodes.append(ArchNode(id: id, parent: parent, kind: "group", name: group.name.isEmpty ? "Other" : group.name,
                                  path: path, files: group.items.count))
        }
        let itemParent = boxed ? id : parent
        for (ii, item) in group.items.enumerated() {
            var node = ArchNode(id: id + ".\(ii)", parent: itemParent, kind: "entity", name: item.name,
                                path: path, summary: item.summary)
            node.line = item.line
            node.anchor = item.anchor
            nodes.append(node)
        }
        return nodes
    }

    static func addingOutlines(to snapshot: ArchitectureSnapshot, outlines: [String: Outline]) -> ArchitectureSnapshot {
        guard !outlines.isEmpty, let index = snapshot.views.firstIndex(where: { $0.id == "logical" })
            ?? snapshot.views.firstIndex(where: { $0.id == "modules" }) else { return snapshot }
        var next = snapshot
        var added: [ArchNode] = []
        // What the assistant read first, then declarations; within a budget so a large
        // project stays quick to draw.
        let files = snapshot.views[index].nodes.compactMap { node -> (id: String, path: String, outline: Outline)? in
            guard node.kind == "file", let path = node.path, let outline = outlines[path] else { return nil }
            return (node.id, path, outline)
        }
        .sorted { a, b in
            let aiA = a.outline.source == "ai", aiB = b.outline.source == "ai"
            return aiA != aiB ? aiA : a.path < b.path
        }
        for file in files {
            let nodes = XRayContent.nodes(for: file.outline, path: file.path, fileId: file.id)
            guard added.count + nodes.count <= XRayContent.maxDrawnNodes else { break }
            added += nodes
        }
        next.views[index].nodes += added
        return next
    }
}
