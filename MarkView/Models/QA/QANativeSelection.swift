import Foundation

// End-to-End QA (feature end-to-end-qa, DEC-012, REQ-003): which nodes of a native window fit into one look (`QANativeSnapshot.render`).
// Foundation only.

struct QANativeSelection {
    let interactive: [Int]
    /// Static texts and named images.
    let texts: [Int]
    /// Containers the assistant can read further with inspect.
    let inspectable: Set<Int>
    /// Whether a node is, or is inside, a table, outline or list.
    let inTable: [Bool]
    /// Whether a node is, or is inside, one too long to be read whole.
    let inDenseTable: [Bool]
    let hasDenseTable: Bool
    /// The nodes that are shown.
    let kept: Set<Int>

    /// How many controls and texts did not fit.
    var leftOut: Int { Set(interactive + texts).subtracting(kept).count }

    private static let tableRoles: Set<String> = ["AXTable", "AXOutline", "AXList"]

    init(nodes: [QANativeNode], windowTitle: String, scoped: Bool) {
        let interactive = nodes.indices.filter { nodes[$0].interactive && !nodes[$0].hidden }
        // The window's own title is shown by the header, not once more as text.
        let texts = nodes.indices.filter { Self.isShownText(nodes[$0], windowTitle: windowTitle) || Self.isNamedImage(nodes[$0]) }
        var inspectable = Set(nodes.indices.filter { Self.isInspectable(nodes[$0]) })
        if interactive.count + texts.count > QANativeSnapshot.maxElements {
            inspectable.formUnion(nodes.indices.filter { ["AXTable", "AXOutline", "AXWebArea"].contains(nodes[$0].element.role) })
        }
        let tables = Self.tableMembership(of: nodes)

        // In order of priority: what is outside long tables first, then every control, then the texts, short ones first.
        var candidates: [Int] = []
        if !scoped, tables.hasDense {
            candidates += interactive.filter { !tables.inDense[$0] }
            candidates += texts.filter { !tables.inDense[$0] }
        }
        candidates += interactive
        candidates += texts.sorted { (nodes[$0].text.count, $0) < (nodes[$1].text.count, $1) }
        var kept = Set(inspectable.sorted().prefix(QANativeSnapshot.maxElements))
        for index in candidates where kept.count < QANativeSnapshot.maxElements { kept.insert(index) }

        self.interactive = interactive
        self.texts = texts
        self.inspectable = inspectable
        self.inTable = tables.inside
        self.inDenseTable = tables.inDense
        self.hasDenseTable = tables.hasDense
        self.kept = kept
    }

    /// Which nodes are, or are inside, a table; a parent comes before its children, so it is judged first.
    private static func tableMembership(of nodes: [QANativeNode]) -> (inside: [Bool], inDense: [Bool], hasDense: Bool) {
        var inside = [Bool](repeating: false, count: nodes.count)
        var inDense = [Bool](repeating: false, count: nodes.count)
        var hasDense = false
        for index in nodes.indices {
            let element = nodes[index].element
            let table = tableRoles.contains(element.role)
            let dense = table && (element.childCount > 24 || element.omittedChildren > 0)
            hasDense = hasDense || dense
            inDense[index] = dense || (nodes[index].parent.map { inDense[$0] } ?? false)
            inside[index] = table || (nodes[index].parent.map { inside[$0] } ?? false)
        }
        return (inside, inDense, hasDense)
    }

    private static func isShownText(_ node: QANativeNode, windowTitle: String) -> Bool {
        node.textual && !node.hidden && !node.text.isEmpty && !(node.depth == 1 && node.text == windowTitle)
    }

    private static func isNamedImage(_ node: QANativeNode) -> Bool {
        node.element.role == "AXImage" && !node.interactive && !node.name.isEmpty
    }

    private static func isInspectable(_ node: QANativeNode) -> Bool {
        if node.secure { return false }
        if node.element.omittedChildren > 0 || ["AXWebArea", "AXTable", "AXOutline", "AXList"].contains(node.element.role) { return true }
        return node.element.role == "AXGroup" && !node.name.isEmpty && node.name.lowercased() != "n/a" && !node.children.isEmpty
    }
}
