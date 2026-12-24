import ApplicationServices
import CoreGraphics
import Foundation

// End-to-End QA (feature end-to-end-qa, DEC-008, DEC-012, DEC-023): one look at the application, the window breadth-first and then the menu bar.

extension QANativeAccessibility {
    /// The state of one look: what was read, what was not, and the elements still waiting to be read.
    final class Reader {
        let deadline: Date
        var count = 0
        var omitted = 0
        var failures = 0
        var diagnostics = Diagnostics()
        var nextID = 1
        var handles: [Int: AXUIElement] = [:]
        /// Elements found and not yet read, in the order they are read; read ones stay, so the count bounds the whole walk.
        fileprivate var pending: [PendingElement] = []
        init(deadline: Date) { self.deadline = deadline }
        var exhausted: Bool { count >= QANativeAccessibility.maxElementsRead || Date() >= deadline || failures >= 3 }
        func take(_ element: AXUIElement) -> Int {
            let id = nextID
            nextID += 1
            handles[id] = element
            return id
        }
        func omit(_ count: Int, depth: Bool = false) {
            omitted += count
            if depth { diagnostics.byDepth += count }
            else if self.count >= QANativeAccessibility.maxElementsRead { diagnostics.byCount += count }
            else if Date() >= deadline { diagnostics.byTime += count }
            else { diagnostics.byFailure += count }
        }
    }

    private static let elementAttributes = [
        "AXRole", "AXSubrole", "AXTitle", "AXDescription", "AXPlaceholderValue", "AXEnabled", "AXFocused", "AXSelected", "AXPosition", "AXSize",
        "AXIdentifier", "AXChildren",
    ]

    fileprivate struct PendingElement {
        var element: AXUIElement
        var parent: ReadNode?
        var depth: Int
    }

    fileprivate final class ReadNode {
        var value: QANativeElement
        var children: [ReadNode] = []
        init(_ value: QANativeElement) { self.value = value }
        func freeze() -> QANativeElement {
            var result = value
            result.children = children.map { $0.freeze() }
            return result
        }
    }

    /// Breadth-first reads preserve later panels before spending the budget on a dense table's descendants.
    func readForest(_ root: AXUIElement, offset: Int, _ reader: Reader) -> [QANativeElement] {
        var roots: [ReadNode] = []
        reader.pending = [PendingElement(element: root, parent: nil, depth: 1)]
        var cursor = 0
        while cursor < reader.pending.count {
            let next = reader.pending[cursor]
            cursor += 1
            if reader.exhausted {
                next.parent?.value.omittedChildren += 1
                reader.omit(1)
                continue
            }
            guard let (result, children) = readNode(next.element, depth: next.depth, reader) else {
                next.parent?.value.omittedChildren += 1
                continue
            }
            if let parent = next.parent { parent.children.append(result) } else { roots.append(result) }
            if QANativeRoles.leaves.contains(result.value.role) { continue }
            let start = next.parent == nil ? offset : 0
            schedule(children, of: result, at: next.depth, from: start, reader)
        }
        return roots.map { $0.freeze() }
    }

    /// One element with its attributes, and the live elements of its children; nil when the application did not answer.
    private func readNode(_ element: AXUIElement, depth: Int, _ reader: Reader) -> (ReadNode, [AXUIElement])? {
        guard let values = self.values(element, Self.elementAttributes) else {
            reader.failures += 1
            reader.diagnostics.failedReads += 1
            reader.omitted += 1
            reader.diagnostics.byFailure += 1
            return nil
        }
        reader.failures = 0
        reader.count += 1
        reader.diagnostics.maxDepth = max(reader.diagnostics.maxDepth, depth)
        var node = QANativeElement()
        node.id = reader.take(element)
        node.role = string(values[0]); node.subrole = string(values[1])
        node.title = string(values[2]); node.description = string(values[3]); node.placeholder = string(values[4])
        node.enabled = bool(values[5]) ?? true; node.focused = bool(values[6]) ?? false; node.selected = bool(values[7]) ?? false
        node.frame = frame(position: values[8], size: values[9]); node.identifier = string(values[10])
        let children = (values[11] as? [AXUIElement]) ?? []
        node.childCount = children.count
        readDetails(of: element, into: &node, children: children)
        return (ReadNode(node), children)
    }

    /// What takes calls of its own: the value, the press action and a name from elsewhere. A secure field's value is never read.
    private func readDetails(of element: AXUIElement, into node: inout QANativeElement, children: [AXUIElement]) {
        let secure = node.role == "AXTextField" && node.subrole == "AXSecureTextField"
        if QANativeRoles.valued.contains(node.role), !secure { readValue(of: element, into: &node) }
        if QANativeRoles.pressProbed.contains(node.role) { node.hasPress = actionNames(of: element).contains("AXPress") }
        if node.title.isEmpty, node.description.isEmpty, node.placeholder.isEmpty {
            node.labelText = label(of: element, role: node.role, children: children)
        }
    }

    /// Queues the children from `start` on, within the limits, and counts the ones left out.
    private func schedule(_ children: [AXUIElement], of node: ReadNode, at depth: Int, from start: Int, _ reader: Reader) {
        let remaining = max(0, children.count - start)
        if depth >= Self.maxPhysicalDepth {
            node.value.omittedChildren = remaining
            reader.omit(remaining, depth: true)
            return
        }
        // The pending queue is bounded too, even if an application returns a very wide AXChildren array.
        let room = max(0, Self.maxElementsRead * 4 - reader.pending.count)
        let pageSize = ["AXTable", "AXOutline", "AXList"].contains(node.value.role) ? 24 : remaining
        let scheduled = min(remaining, room, pageSize)
        for child in children.dropFirst(start).prefix(scheduled) { reader.pending.append(PendingElement(element: child, parent: node, depth: depth + 1)) }
        let deferred = remaining - scheduled
        node.value.omittedChildren += deferred
        reader.omitted += deferred
        let paged = max(0, remaining - pageSize)
        reader.diagnostics.byPage += paged
        reader.diagnostics.byCount += deferred - paged
    }

    private func readValue(of element: AXUIElement, into node: inout QANativeElement) {
        if node.role == "AXTextArea", let length = number(copy(element, "AXNumberOfCharacters")), length > Double(Self.longestValueRead) {
            node.value = "(\(Int(length)) characters)"
            return
        }
        let raw = copy(element, "AXValue")
        if let text = raw as? String { node.value = text; return }
        guard let value = number(raw) else { return }
        apply(value, to: &node)
    }

    /// A numeric value in the words of its role.
    private func apply(_ value: Double, to node: inout QANativeElement) {
        switch node.role {
        case "AXCheckBox": node.value = value == 0 ? "unchecked" : value == 2 ? "mixed" : "checked"
        case "AXRadioButton": node.selected = node.selected || value == 1
        case "AXDisclosureTriangle": node.value = value == 0 ? "collapsed" : "expanded"
        default: node.value = value == value.rounded() ? String(Int(value)) : String(format: "%g", value)
        }
    }

    /// A name for a control that has none of its own: the element the application links as its title, or the text inside it.
    private func label(of element: AXUIElement, role: String, children: [AXUIElement]) -> String {
        if QANativeRoles.namedByNeighbour.contains(role), let linked = copy(element, "AXTitleUIElement"), CFGetTypeID(linked) == AXUIElementGetTypeID() {
            let label = unsafeBitCast(linked, to: AXUIElement.self)
            let text = string(copy(label, "AXValue"))
            return text.isEmpty ? string(copy(label, "AXTitle")) : text
        }
        guard QANativeRoles.namedByContent.contains(role) else { return "" }
        return firstText(in: children, depth: 0)
    }

    /// The first static text among the elements, looking into groups two levels deep.
    private func firstText(in elements: [AXUIElement], depth: Int) -> String {
        for child in elements.prefix(8) {
            let text = text(inside: child, depth: depth)
            if !text.isEmpty { return text }
        }
        return ""
    }

    private func text(inside element: AXUIElement, depth: Int) -> String {
        switch string(copy(element, "AXRole")) {
        case "AXStaticText": return string(copy(element, "AXValue"))
        case "AXGroup" where depth < 2: return firstText(in: children(of: element), depth: depth + 1)
        default: return ""
        }
    }

    // MARK: The menu bar

    /// Every leaf item of the menus, in order, with its path. The Apple menu is left out: it is the system's, and lists the person's recent files.
    func readMenus(_ reader: Reader) -> [QANativeMenuEntry] {
        guard let bar = copy(application, "AXMenuBar") else { return [] }
        var entries: [QANativeMenuEntry] = []
        let items = children(of: unsafeBitCast(bar, to: AXUIElement.self))
        for (index, item) in items.enumerated() {
            let title = string(copy(item, "AXTitle"))
            if title.isEmpty || (index == 0 && title == "Apple") { continue }
            readMenu(of: item, path: [title], depth: 1, into: &entries, reader)
        }
        return entries
    }

    private func readMenu(of owner: AXUIElement, path: [String], depth: Int, into entries: inout [QANativeMenuEntry], _ reader: Reader) {
        for menu in children(of: owner) where string(copy(menu, "AXRole")) == "AXMenu" {
            for item in children(of: menu) {
                if reader.exhausted || entries.count >= Self.maxMenuEntriesRead { reader.omitted += 1; continue }
                readMenuItem(item, path: path, depth: depth, into: &entries, reader)
            }
        }
    }

    private func readMenuItem(_ item: AXUIElement, path: [String], depth: Int, into entries: inout [QANativeMenuEntry], _ reader: Reader) {
        guard let values = self.values(item, ["AXTitle", "AXEnabled", "AXChildren"]) else { reader.failures += 1; return }
        let title = string(values[0])
        if title.isEmpty { return }   // a separator
        if ((values[2] as? [AXUIElement]) ?? []).isEmpty {
            entries.append(QANativeMenuEntry(id: reader.take(item), path: path + [title], enabled: bool(values[1]) ?? true))
        } else if depth < Self.maxMenuDepth, title != "Services" {
            readMenu(of: item, path: path + [title], depth: depth + 1, into: &entries, reader)
        }
    }
}
