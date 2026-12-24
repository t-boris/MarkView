import CoreGraphics
import Foundation

// End-to-End QA (feature end-to-end-qa, DEC-008, DEC-012, DEC-023, REQ-003, REQ-008): the native player's view of an application as plain
// values: the elements read through Accessibility, flattened into named nodes. `QANativeSnapshot` is the text the assistant is shown for
// them, `QANativeKeys` the keys it may press and `QANativeEvidence` the measurements for the review. Foundation only; checked by
// tools/tests/qa-native-tests.sh.

/// One element of an application's window, as read through Accessibility.
struct QANativeElement: Equatable {
    /// Names the live element inside one reading; the reading layer maps it back to the application's own element.
    var id = 0
    /// The Accessibility role (`AXButton`) and subrole (`AXSecureTextField`).
    var role = ""
    var subrole = ""
    var title = ""
    var description = ""
    /// Text for fields, labels and pop-ups; `checked`, `unchecked` or `mixed` for a checkbox; `expanded` or `collapsed` for a disclosure
    /// triangle. Never read for a secure field.
    var value = ""
    var placeholder = ""
    var enabled = true
    var focused = false
    var selected = false
    /// In screen points, origin at the top left of the main display (as Accessibility reports it).
    var frame: CGRect? = nil
    var identifier = ""
    /// The element offers the press action (read only for roles where that makes the element something to click).
    var hasPress = false
    /// A name the application itself links to the element (its title element, or the text inside a control that has no title).
    var labelText = ""
    var children: [QANativeElement] = []
    var childCount: Int = 0
    var omittedChildren: Int = 0
}

/// One entry of the application's menu bar: a menu item that can be pressed.
struct QANativeMenuEntry: Equatable {
    var id = 0
    /// The menu titles from the menu bar down to the item: `["File", "Reset"]`.
    var path: [String]
    var enabled = true
}

// MARK: - The tree, flattened and named

/// One element of the tree with what the assistant needs to know about it.
struct QANativeNode {
    /// The element without its children.
    var element: QANativeElement
    var kind: String
    /// 1 for an element directly in the window.
    var depth: Int
    var parent: Int?
    var children: [Int] = []
    var interactive = false
    /// Static text: shown with its text and no reference.
    var textual = false
    var secure = false
    /// What the element is called: its title, else description, else placeholder, else a label next to it, else the text inside it.
    var name = ""
    var text = ""
    /// Text that already names a row or a cell is not shown a second time.
    var hidden = false
    var insideScrollArea = false
}

enum QANativeTree {
    /// The elements in reading order (a parent before its children), named. Elements deeper than `maxDepth` are not part of it and are
    /// counted in `tooDeep` when they would have been something to show.
    static func flatten(_ roots: [QANativeElement], maxDepth: Int = QANativeSnapshot.maxDepth, includeHitTargets: Bool = false) -> (nodes: [QANativeNode], tooDeep: Int) {
        var flattening = Flattening(maxDepth: maxDepth, includeHitTargets: includeHitTargets)
        for root in roots { flattening.visit(root, at: Place()) }
        var nodes = flattening.nodes
        name(&nodes)
        return (nodes, flattening.tooDeep)
    }

    /// Where an element stands in the tree being flattened.
    private struct Place {
        var depth = 1
        var parent: Int?
        var parentRole = ""
        var inScroll = false
    }

    private struct Flattening {
        let maxDepth: Int
        let includeHitTargets: Bool
        var nodes: [QANativeNode] = []
        var tooDeep = 0

        mutating func visit(_ element: QANativeElement, at place: Place) {
            if place.depth > maxDepth { tooDeep += Self.shownContent(element); return }
            let index = nodes.count
            nodes.append(node(for: element, at: place))
            if let parent = place.parent { nodes[parent].children.append(index) }
            var below = Place(depth: place.depth, parent: index, parentRole: element.role, inScroll: place.inScroll || element.role == "AXScrollArea")
            if Self.isMeaningful(element) { below.depth += 1 }
            for child in element.children { visit(child, at: below) }
        }

        private func node(for element: QANativeElement, at place: Place) -> QANativeNode {
            let facts = classify(element, inTabGroup: place.parentRole == "AXTabGroup")
            var stripped = element
            stripped.children = []
            var node = QANativeNode(element: stripped, kind: facts.kind, depth: place.depth, parent: place.parent)
            let hitTarget = isHitTarget(element)
            node.interactive = facts.interactive || hitTarget
            node.textual = facts.textual && !hitTarget
            node.secure = element.role == "AXTextField" && element.subrole == "AXSecureTextField"
            node.insideScrollArea = place.inScroll
            if facts.textual { node.text = [element.value, element.title, element.description].first { !clean($0).isEmpty }.map(clean) ?? "" }
            return node
        }

        /// A text or cell with a place on the screen can be clicked in an inspected region.
        private func isHitTarget(_ element: QANativeElement) -> Bool {
            guard includeHitTargets, ["AXCell", "AXStaticText"].contains(element.role), let frame = element.frame else { return false }
            return frame.width > 0 && frame.height > 0
        }

        /// Unnamed layout wrappers are not semantic nesting. Electron commonly has many before a real panel.
        private static func isMeaningful(_ element: QANativeElement) -> Bool {
            let facts = classify(element, inTabGroup: false)
            return facts.interactive || facts.textual || !element.title.isEmpty || !element.description.isEmpty
                || QANativeRoles.alwaysShown.contains(element.role)
        }

        private static func shownContent(_ element: QANativeElement) -> Int {
            let facts = classify(element, inTabGroup: false)
            return (facts.interactive || facts.textual ? 1 : 0) + element.children.reduce(0) { $0 + shownContent($1) }
        }
    }

    static func classify(_ element: QANativeElement, inTabGroup: Bool) -> (kind: String, interactive: Bool, textual: Bool) {
        let interactive = QANativeRoles.controls.contains(element.role) || element.role == "AXRow"
            || (element.hasPress && !QANativeRoles.neverPress.contains(element.role))
        let textual = !interactive && (element.role == "AXStaticText" || element.role == "AXHeading")
        return (QANativeRoles.kind(role: element.role, subrole: element.subrole, inTabGroup: inTabGroup), interactive, textual)
    }

    /// One line of plain text: runs of white space become one space, quotes become apostrophes (the name is shown inside quotes).
    static func clean(_ text: String) -> String {
        text.replacingOccurrences(of: "\"", with: "'").split(whereSeparator: { $0.isWhitespace }).joined(separator: " ")
    }

    static func clip(_ text: String, _ limit: Int) -> String {
        text.count > limit ? String(text.prefix(limit - 1)) + "…" : text
    }

    // MARK: Names

    private static func name(_ nodes: inout [QANativeNode]) {
        // Pass 1: what the element says about itself.
        for index in nodes.indices where !nodes[index].textual {
            nodes[index].name = ownName(of: nodes[index].element)
        }
        // A layout region can be inspected by the visible caption immediately inside it.
        for index in nodes.indices where nodes[index].element.role == "AXGroup" && nodes[index].name.isEmpty {
            nodes[index].name = captionName(of: index, in: nodes)
        }
        // Pass 2: a label next to a field, and the text inside a row or a cell.
        for index in nodes.indices where nodes[index].interactive && nodes[index].name.isEmpty {
            nameFromSurroundings(index, in: &nodes)
        }
    }

    private static func ownName(of element: QANativeElement) -> String {
        var candidates = [element.title, element.description, element.placeholder]
        // A pop-up is titled with the choice it shows: that is its value, not its name.
        if element.role == "AXPopUpButton" || element.role == "AXComboBox", clean(element.title) == clean(element.value) { candidates[0] = "" }
        candidates.append(element.labelText)
        if element.role == "AXStaticText" { candidates.append(element.value) }
        return candidates.map(clean).first { !$0.isEmpty } ?? QANativeRoles.windowControls[element.subrole] ?? ""
    }

    private static func captionName(of index: Int, in nodes: [QANativeNode]) -> String {
        let captions = nodes[index].children.compactMap { child -> String? in
            let node = nodes[child]
            guard node.element.role == "AXStaticText", node.text.rangeOfCharacter(from: .letters) != nil else { return nil }
            return node.text
        }.prefix(3)
        return clip(captions.joined(separator: " | "), QANativeSnapshot.maxName)
    }

    private static func nameFromSurroundings(_ index: Int, in nodes: inout [QANativeNode]) {
        let role = nodes[index].element.role
        if QANativeRoles.namedByNeighbour.contains(role), let label = neighbourLabel(of: index, in: nodes) {
            nodes[index].name = label
            return
        }
        // The text view inside a scroll area that the application names is that area's text.
        if role == "AXTextArea", let parent = nodes[index].parent, nodes[parent].element.role == "AXScrollArea", !nodes[parent].name.isEmpty {
            nodes[index].name = nodes[parent].name
            return
        }
        let inside = innerText(of: index, in: nodes)
        guard !inside.isEmpty else { return }
        nodes[index].name = inside
        for child in descendants(of: index, in: nodes) where nodes[child].textual || (role == "AXCell" && nodes[child].element.role == "AXStaticText") { nodes[child].hidden = true }
    }

    private static func descendants(of index: Int, in nodes: [QANativeNode]) -> [Int] {
        var found: [Int] = []
        func walk(_ i: Int) { for child in nodes[i].children { found.append(child); walk(child) } }
        walk(index)
        return found
    }

    private static func innerText(of index: Int, in nodes: [QANativeNode]) -> String {
        let pieces = descendants(of: index, in: nodes).compactMap { (nodes[$0].textual || nodes[$0].element.role == "AXStaticText") && !nodes[$0].text.isEmpty ? nodes[$0].text : nil }.prefix(4)
        return clip(pieces.joined(separator: " | "), QANativeSnapshot.maxName)
    }

    /// The static text next to a field that most likely labels it: to its left on the same row, or just above it. Without frames, the text
    /// that comes right before it.
    private static func neighbourLabel(of index: Int, in nodes: [QANativeNode]) -> String? {
        let siblings = nodes[index].parent.map { nodes[$0].children } ?? nodes.indices.filter { nodes[$0].parent == nil }
        guard let position = siblings.firstIndex(of: index) else { return nil }
        let field = nodes[index].element.frame
        if let field, let closest = closestLabel(to: field, among: siblings.filter { $0 != index }.map { nodes[$0] }) { return closest }
        // Where a frame is missing there is no geometry to go by: the text right before the field.
        for other in siblings[..<position].reversed() where isLabel(nodes[other]) {
            return field == nil || nodes[other].element.frame == nil ? labelText(nodes[other]) : nil
        }
        return nil
    }

    private static func closestLabel(to field: CGRect, among candidates: [QANativeNode]) -> String? {
        let placed = candidates.compactMap { candidate -> (distance: CGFloat, text: String)? in
            guard isLabel(candidate), let frame = candidate.element.frame, let distance = labelDistance(from: frame, to: field) else { return nil }
            return (distance, labelText(candidate))
        }
        return placed.min { $0.distance < $1.distance }?.text
    }

    /// How far a text is from the field it may label; nil when it is neither left of it on the same row nor just above it.
    private static func labelDistance(from frame: CGRect, to field: CGRect) -> CGFloat? {
        let sameRow = min(frame.maxY, field.maxY) - max(frame.minY, field.minY) > 0
        if frame.maxX <= field.minX + 4 && sameRow { return field.minX - frame.maxX }
        let above = frame.maxY <= field.minY + 4 && field.minY - frame.maxY < 32 && min(frame.maxX, field.maxX) - max(frame.minX, field.minX) > 0
        return above ? field.minY - frame.maxY : nil
    }

    private static func isLabel(_ node: QANativeNode) -> Bool {
        node.textual && !node.hidden && !labelText(node).isEmpty
    }

    private static func labelText(_ node: QANativeNode) -> String {
        var text = node.text
        while text.hasSuffix(":") || text.hasSuffix(" ") { text.removeLast() }
        return clip(text, QANativeSnapshot.maxName)
    }
}
