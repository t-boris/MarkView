import Foundation

// MARK: - Operations (DEC-009)
extension ResearchMap {
    /// Adds a child as the last child of `parent`; returns its id.
    @discardableResult
    mutating func addNode(parent: String, draft: Draft) throws -> String {
        guard let parentIndex = index(of: parent) else { throw Rejection(message: "The parent node no longer exists.") }
        let title = Self.clean(title: draft.title)
        guard !title.isEmpty else { throw Rejection(message: "Give the node a name.") }
        var node = Node(id: nextID(), parent: parent, title: title)
        node.tags = Self.clean(tags: draft.tags)
        node.description = Self.clean(description: draft.description)
        node.evidence = draft.evidence
        if let number = draft.number, Self.isNumber(number) { node.number = number }
        let insertAt = parentIndex + 1 + descendants(of: parent).count
        nodes.insert(node, at: insertAt)
        return node.id
    }

    @discardableResult
    mutating func addChild(parent: String, title: String) throws -> String {
        try addNode(parent: parent, draft: Draft(title: title))
    }

    /// Changes the given properties of a node. Renaming the root renames the map. A refused value stops the change; the
    /// picture address is checked first, so a refused address changes nothing at all.
    mutating func update(id: String, _ change: NodeChange) throws {
        guard let i = index(of: id) else { throw Rejection(message: "That node no longer exists.") }
        let picture = change.image?.trimmingCharacters(in: .whitespacesAndNewlines)
        if let picture, !picture.isEmpty, !Self.isImageAddress(picture) {
            throw Rejection(message: "A picture is a file inside the project or an https address.")
        }
        try applyText(change, at: i)
        try applyIcon(change, at: i)
        if let picture { nodes[i].image = picture }
        try applyNumber(change.number, at: i)
        try applyLook(change, at: i)
    }

    /// Name, tags, colour and description.
    private mutating func applyText(_ change: NodeChange, at i: Int) throws {
        if let title = change.title {
            let cleaned = Self.clean(title: title)
            guard !cleaned.isEmpty else { throw Rejection(message: "The name cannot be empty.") }
            nodes[i].title = cleaned
        }
        if let tags = change.tags { nodes[i].tags = Self.clean(tags: tags) }
        if let color = change.color {
            guard color.isEmpty || Self.isColor(color) else { throw Rejection(message: "Colours are written #rrggbb.") }
            nodes[i].color = color.lowercased()
        }
        if let description = change.description {
            guard description.count <= Self.descriptionLimit else { throw Rejection(message: "The description is too long.") }
            nodes[i].description = Self.clean(description: description)
        }
    }

    private mutating func applyIcon(_ change: NodeChange, at i: Int) throws {
        guard let icon = change.icon else { return }
        let text = icon.trimmingCharacters(in: .whitespacesAndNewlines)
        guard text.isEmpty || Self.isIcon(text) else { throw Rejection(message: "Choose an icon from the list, or paste one emoji.") }
        nodes[i].icon = text
    }

    private mutating func applyNumber(_ number: Int??, at i: Int) throws {
        guard let number else { return }
        if let value = number, !Self.isNumber(value) { throw Rejection(message: "A number is between 1 and \(Self.numberLimit).") }
        nodes[i].number = number
    }

    /// Shape, size and visual kind are validated before any of them is applied, so a refused value changes none of them.
    private mutating func applyLook(_ change: NodeChange, at i: Int) throws {
        let shape = change.shape?.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        if let shape, !shape.isEmpty, !Self.isShape(shape) { throw Rejection(message: "Choose one of the shapes in the list.") }
        try Self.checkSize(change.width, within: Self.widthRange, name: "width")
        try Self.checkSize(change.height, within: Self.heightRange, name: "height")
        let visual = change.visual?.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        if let visual, !visual.isEmpty, !Self.isVisual(visual) { throw Rejection(message: "Choose Text, Diagram or Image.") }
        if let shape { nodes[i].shape = Self.clean(shape: shape) }
        if let width = change.width { nodes[i].width = width }
        if let height = change.height { nodes[i].height = height }
        if let visual { nodes[i].visual = Self.clean(visual: visual) }
    }

    private static func checkSize(_ size: Int??, within range: ClosedRange<Int>, name: String) throws {
        guard let size, let value = size, !range.contains(value) else { return }
        throw Rejection(message: "A \(name) is between \(range.lowerBound) and \(range.upperBound).")
    }

    /// Numbers the children of a node 1, 2, 3 … in map order (REQ-008), or removes their numbers when `clear` is set.
    /// Returns how many children changed.
    @discardableResult
    mutating func numberChildren(of id: String, clear: Bool = false) throws -> Int {
        guard index(of: id) != nil else { throw Rejection(message: "That node no longer exists.") }
        var changed = 0
        var next = 1
        for i in nodes.indices where nodes[i].parent == id {
            let wanted: Int? = clear ? nil : next
            if next > Self.numberLimit && !clear { throw Rejection(message: "There are too many children to number.") }
            if nodes[i].number != wanted { nodes[i].number = wanted; changed += 1 }
            next += 1
        }
        return changed
    }

    /// Deletes a node with all its descendants and every connection that touches one of them.
    /// Returns the number of nodes removed. The root cannot be deleted.
    @discardableResult
    mutating func delete(id: String) throws -> Int {
        guard let i = index(of: id) else { throw Rejection(message: "That node no longer exists.") }
        guard !nodes[i].parent.isEmpty else { throw Rejection(message: "The root node cannot be deleted.") }
        let removed = Set([id] + descendants(of: id))
        nodes.removeAll { removed.contains($0.id) }
        links.removeAll { removed.contains($0.from) || removed.contains($0.to) }
        return removed.count
    }

    /// Moves a node with its whole subtree under another node, as that node's last child (REQ-015, DEC-016). The root, a move under
    /// the node itself or one of its descendants (a cycle) and a move under the node that is already the parent are refused. The
    /// hand-placed positions of the moved nodes are dropped, so that the layout of the new branch places them; every other property
    /// and every logical connection stays.
    mutating func move(id: String, to newParent: String) throws {
        guard let i = index(of: id) else { throw Rejection(message: "That node no longer exists.") }
        guard let target = index(of: newParent) else { throw Rejection(message: "The new parent no longer exists.") }
        guard !nodes[i].parent.isEmpty else { throw Rejection(message: "The root node cannot be moved.") }
        guard id != newParent else { throw Rejection(message: "A node cannot become its own child.") }
        let below = descendants(of: id)
        guard !below.contains(newParent) else { throw Rejection(message: "A node cannot be moved under one of its own descendants.") }
        guard nodes[i].parent != newParent else { throw Rejection(message: "“\(nodes[target].title)” is already the parent of this node.") }
        let moved = Set([id] + below)
        var block = nodes.filter { moved.contains($0.id) }
        nodes.removeAll { moved.contains($0.id) }
        for j in block.indices {
            block[j].x = nil
            block[j].y = nil
            if block[j].id == id { block[j].parent = newParent }
        }
        guard let parentIndex = index(of: newParent) else { throw Rejection(message: "The new parent no longer exists.") }
        nodes.insert(contentsOf: block, at: parentIndex + 1 + descendants(of: newParent).count)
        normaliseOrder()
    }

    /// Moves a node to a position on the canvas without changing its parent.
    mutating func moveVisual(id: String, x: Int, y: Int) throws {
        guard let i = index(of: id) else { throw Rejection(message: "That node no longer exists.") }
        guard abs(x) <= Self.coordinateLimit, abs(y) <= Self.coordinateLimit else { throw Rejection(message: "That position is outside the map.") }
        nodes[i].x = x
        nodes[i].y = y
    }

    mutating func link(_ from: String, _ to: String) throws {
        guard from != to else { throw Rejection(message: "Choose two different nodes.") }
        guard node(from) != nil, node(to) != nil else { throw Rejection(message: "One of the nodes no longer exists.") }
        guard !hasLink(from, to) else { throw Rejection(message: "This connection already exists.") }
        links.append(Link(from: from, to: to))
    }

    mutating func unlink(_ from: String, _ to: String) {
        links.removeAll { ($0.from == from && $0.to == to) || ($0.from == to && $0.to == from) }
    }

    /// Applies a layout to a branch and, recursively, to its whole subtree: the nested layouts and
    /// manual positions of every descendant are removed (DEC-005, DEC-007). An empty id clears the
    /// branch's own layout.
    mutating func applyLayout(id: String, layout: String) throws {
        guard let i = index(of: id) else { throw Rejection(message: "That node no longer exists.") }
        guard layout.isEmpty || Self.isLayout(layout) else { throw Rejection(message: "Unknown layout.") }
        nodes[i].layout = layout
        let below = Set(descendants(of: id))
        for j in nodes.indices where below.contains(nodes[j].id) {
            nodes[j].layout = ""
            nodes[j].x = nil
            nodes[j].y = nil
        }
    }

    mutating func addWebQueries(_ queries: [String]) {
        for query in queries {
            let cleaned = query.replacingOccurrences(of: "\n", with: " ").trimmingCharacters(in: .whitespaces)
            if !cleaned.isEmpty, !webQueries.contains(cleaned) { webQueries.append(cleaned) }
        }
    }

    mutating func markResearching() {
        status = .researching
        incompleteReason = ""
    }

    mutating func markComplete() {
        status = .complete
        incompleteReason = ""
    }

    mutating func markIncomplete(_ reason: String) {
        status = .incomplete
        incompleteReason = reason.replacingOccurrences(of: "\n", with: " ").trimmingCharacters(in: .whitespaces)
    }
}

extension ResearchMap {
    /// The properties one `ResearchMap.update` changes; a property left nil stays as it is.
    struct NodeChange {
        var title: String?
        var tags: [String]?
        var color: String?
        var description: String?
        /// "" clears it.
        var icon: String?
        /// "" clears the picture, else a project path or an https address (REQ-017).
        var image: String?
        /// `.some(nil)` clears it, `.some(n)` sets it (1 to `numberLimit`).
        var number: Int??
        /// "" or the default shape's id restores the default look.
        var shape: String?
        /// `.some(nil)` makes it automatic, `.some(n)` sets the minimum (`widthRange`).
        var width: Int??
        /// `.some(nil)` makes it automatic, `.some(n)` sets the minimum (`heightRange`).
        var height: Int??
        /// "" makes the node a text node; "diagram" or "image" makes the card show its Mermaid block or picture (REQ-012).
        var visual: String?
    }
}
