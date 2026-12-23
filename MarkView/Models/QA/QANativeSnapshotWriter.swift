import Foundation

// End-to-End QA (feature end-to-end-qa, DEC-012, REQ-003): the lines of one look (`QANativeSnapshot.render`) and the references they carry,
// numbered in the order they are written. Foundation only.

struct QANativeSnapshotWriter {
    private(set) var lines: [String] = []
    private(set) var refs: [String: QANativeSnapshot.Target] = [:]
    private var counter = 0
    private var assigned: [String: String] = [:]

    private mutating func reference(_ target: QANativeSnapshot.Target) -> String {
        let key = "\(target.isMenuEntry):\(target.id)"
        if let existing = assigned[key] { return existing }
        counter += 1
        let ref = "e\(counter)"
        refs[ref] = target
        assigned[key] = ref
        return ref
    }

    /// `[e3] button "Sign in"`.
    private mutating func referenced(_ node: QANativeNode) -> String {
        let name = QANativeTree.clip(node.name, QANativeSnapshot.maxName)
        let summary = name.isEmpty ? node.kind : "\(node.kind) \"\(name)\""
        let ref = reference(QANativeSnapshot.Target(id: node.element.id, summary: summary, kind: node.kind, secure: node.secure, isMenuEntry: false))
        return "[\(ref)] \(summary)"
    }

    mutating func writeHeader(app: String, title: String, scoped: Bool) {
        lines.append("Application: \(QANativeTree.clip(QANativeTree.clean(app), 120))")
        lines.append(title.isEmpty ? "Window: (untitled)" : "Window: \"\(QANativeTree.clip(title, 120))\"")
        lines.append("A native macOS application. Every [eN] reference is valid for this look only. click presses a control or chooses a menu entry, fill types into a field, select chooses an item of a pop-up, key sends a key such as cmd+shift+n.")
        lines.append("inspect (ref) reads a container without changing the app; empty ref returns to the whole window. amount skips that many direct children for continuation. Incomplete observations do not prove controls are absent.")
        lines.append("Window content:")
        if scoped { lines.append("Text and cells with real Accessibility frames also have pointer refs. Click only the target called for by the task; a text ref does not prove the app assigns it an action. inspect with empty ref returns to the whole window.") }
    }

    /// Keeps a compact route to later panels before the long table body. The assistant's prompt may truncate that body.
    mutating func writeInspectionRegions(_ nodes: [QANativeNode], _ selection: QANativeSelection) {
        let regions = selection.inspectable.sorted().filter { index in
            selection.kept.contains(index) && (["AXWebArea", "AXTable", "AXOutline", "AXList"].contains(nodes[index].element.role)
                || nodes[index].children.contains { ["AXGroup", "AXTable", "AXOutline", "AXList", "AXScrollArea"].contains(nodes[$0].element.role) })
        }
        guard !regions.isEmpty else { return }
        lines.append("Inspection regions (read-only routes, valid for this look):")
        for index in regions {
            let element = nodes[index].element
            let region = referenced(nodes[index])
            lines.append("\(region); \(element.childCount) direct children, \(element.omittedChildren) unread")
        }
    }

    /// What is outside the long tables, within a budget of characters.
    mutating func writeOverview(_ nodes: [QANativeNode], _ selection: QANativeSelection) {
        var overview: [String] = []
        var remaining = 3600
        var omitted = 0
        for index in overviewItems(nodes, selection) {
            let line = overviewLine(nodes[index], inspectable: selection.inspectable.contains(index))
            if line.count + 1 <= remaining {
                overview.append(line)
                remaining -= line.count + 1
            } else { omitted += 1 }
        }
        guard !overview.isEmpty else { return }
        lines.append("Current window overview (dense table details are below or available with inspect):")
        lines.append(contentsOf: overview)
        if omitted > 0 { lines.append("[… \(omitted) overview items omitted; inspect their current region]") }
    }

    private func overviewItems(_ nodes: [QANativeNode], _ selection: QANativeSelection) -> [Int] {
        let kept = selection.kept
        let current = nodes.indices.filter { kept.contains($0) && !selection.inDenseTable[$0] && !nodes[$0].hidden }
        let controls = current.filter { nodes[$0].interactive && !["AXRow", "AXCell", "AXStaticText"].contains(nodes[$0].element.role) }
        let labels = selection.texts.filter { kept.contains($0) && !selection.inTable[$0] && !nodes[$0].hidden }
        let rows = current.filter { nodes[$0].element.role == "AXRow" }
        let captions = selection.inspectable.filter { kept.contains($0) && !selection.inDenseTable[$0] && nodes[$0].element.role == "AXGroup" }
        return Set(controls + labels + rows + captions).sorted { (nodes[$0].depth, $0) < (nodes[$1].depth, $1) }
    }

    private mutating func overviewLine(_ node: QANativeNode, inspectable: Bool) -> String {
        guard node.interactive || inspectable else { return "\(node.kind) \"\(QANativeTree.clip(node.text, QANativeSnapshot.maxName))\"" }
        return referenced(node) + Self.valueSuffix(node) + Self.stateSuffix(node)
    }

    /// The window as an indented tree. A container is shown when something inside it is.
    mutating func writeTree(_ nodes: [QANativeNode], _ selection: QANativeSelection, leftOut: Int) {
        let containers = Self.containers(of: selection.kept, in: nodes)
        var level = [Int](repeating: 0, count: nodes.count)
        var printedAny = false
        for index in nodes.indices {
            if let parent = nodes[index].parent { level[index] = level[parent] + (selection.kept.contains(parent) || containers.contains(parent) ? 1 : 0) }
            guard selection.kept.contains(index) || containers.contains(index) else { continue }
            let line = treeLine(nodes[index], inspectable: selection.inspectable.contains(index))
            lines.append(String(repeating: "  ", count: level[index]) + line)
            printedAny = true
        }
        if !printedAny { lines.append("(the window shows no readable elements)") }
        if leftOut > 0 { lines.append("[… \(leftOut) more elements]") }
    }

    private static func containers(of kept: Set<Int>, in nodes: [QANativeNode]) -> Set<Int> {
        var shown = Set<Int>()
        for index in kept {
            var up = nodes[index].parent
            while let parent = up {
                if !nodes[parent].interactive, isShownContainer(nodes[parent]) { shown.insert(parent) }
                up = nodes[parent].parent
            }
        }
        return shown
    }

    private static func isShownContainer(_ node: QANativeNode) -> Bool {
        if node.textual || QANativeRoles.silent.contains(node.element.role) || node.element.role == "AXWindow" { return false }
        return !node.name.isEmpty || QANativeRoles.alwaysShown.contains(node.element.role)
    }

    private mutating func treeLine(_ node: QANativeNode, inspectable: Bool) -> String {
        var line = node.kind
        if node.interactive || inspectable {
            line = referenced(node) + Self.valueSuffix(node)
            if inspectable {
                line += " (inspectable, direct children: \(node.element.childCount), unread children: \(node.element.omittedChildren))"
            }
        } else if node.textual {
            line += " \"\(QANativeTree.clip(node.text, QANativeSnapshot.maxText))\""
        } else if !node.name.isEmpty {
            line += " \"\(QANativeTree.clip(node.name, QANativeSnapshot.maxName))\""
        }
        return line + Self.stateSuffix(node)
    }

    mutating func writeMenus(_ menus: [QANativeMenuEntry]) {
        guard !menus.isEmpty else { return }
        lines.append("Menu bar:")
        for entry in menus.prefix(QANativeSnapshot.maxMenuEntries) {
            let path = entry.path.map { QANativeTree.clip(QANativeTree.clean($0), QANativeSnapshot.maxName) }.joined(separator: " > ")
            let ref = reference(QANativeSnapshot.Target(id: entry.id, summary: "menu item \"\(path)\"", kind: "menu item", secure: false, isMenuEntry: true))
            lines.append("[\(ref)] \(path)" + (entry.enabled ? "" : " (disabled)"))
        }
        let beyond = menus.count - QANativeSnapshot.maxMenuEntries
        if beyond > 0 { lines.append("[… \(beyond) more menu entries]") }
    }

    /// The value of a control, for the line of its reference. A secure field's value is never shown, whatever the element carries.
    private static func valueSuffix(_ node: QANativeNode) -> String {
        if node.secure { return " (secure field, value hidden)" }
        let value = QANativeTree.clip(QANativeTree.clean(node.element.value), QANativeSnapshot.maxValue)
        guard !value.isEmpty else { return "" }
        switch node.element.role {
        case "AXCheckBox", "AXDisclosureTriangle": return " (\(value))"
        default: return " = \"\(value)\""
        }
    }

    private static func stateSuffix(_ node: QANativeNode) -> String {
        var states: [String] = []
        if node.interactive, !node.element.enabled { states.append("disabled") }
        if node.element.focused { states.append("focused") }
        if node.element.selected { states.append("selected") }
        return states.isEmpty ? "" : " (" + states.joined(separator: ", ") + ")"
    }
}
