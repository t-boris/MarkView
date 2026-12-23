import Foundation

// End-to-End QA (feature end-to-end-qa, DEC-008, DEC-012, REQ-003): the text the assistant is shown for one look at a native application,
// with a reference for everything it can operate. A secure field's value is never part of the text. Foundation only; checked by
// tools/tests/qa-native-tests.sh.

// MARK: - What the assistant is shown

/// How much of the application one look covers.
struct QANativeCoverage: Equatable {
    /// Elements the reader itself could not read.
    var omitted = 0
    /// The look is at one region the assistant chose to inspect, not at the whole window.
    var scoped = false
}

struct QANativeSnapshot: Equatable {
    /// What a reference stands for.
    struct Target: Equatable {
        /// The `QANativeElement.id` or `QANativeMenuEntry.id` it was made from.
        var id: Int
        /// `button "Sign in"`: how the result of an action names the element.
        var summary: String
        var kind: String
        var secure: Bool
        var isMenuEntry: Bool
    }

    var text: String
    /// `e12` → what it stands for. Assigned afresh by every `render`.
    var refs: [String: Target]

    static let maxElements = 400
    static let maxDepth = 14
    static let maxMenuEntries = 120
    static let maxName = 80
    static let maxText = 160
    static let maxValue = 200

    /// The text of one look at the application: a few header lines, the window as an indented tree, the menu bar. Every control (and every
    /// menu entry) has a reference `[e12]`; static text is shown with its text and none. The order is the order of the application's own
    /// tree, so one look at the same window gives the same text. Past the limits, controls come before long text, and the end says how
    /// much was left out.
    static func render(app: String, windowTitle: String, elements: [QANativeElement], menus: [QANativeMenuEntry],
                       coverage: QANativeCoverage = QANativeCoverage()) -> QANativeSnapshot {
        let title = QANativeTree.clean(windowTitle)
        var writer = QANativeSnapshotWriter()
        writer.writeHeader(app: app, title: title, scoped: coverage.scoped)
        let (nodes, tooDeep) = QANativeTree.flatten(elements, includeHitTargets: coverage.scoped)
        let selection = QANativeSelection(nodes: nodes, windowTitle: title, scoped: coverage.scoped)
        writer.writeInspectionRegions(nodes, selection)
        // A prompt can end before the later panels even when their inspection routes fit.
        // Keep current controls and compact row state together; repetitive grid bodies remain inspectable.
        if !coverage.scoped, selection.hasDenseTable { writer.writeOverview(nodes, selection) }
        writer.writeTree(nodes, selection, leftOut: selection.leftOut + tooDeep + coverage.omitted)
        writer.writeMenus(menus)
        return QANativeSnapshot(text: writer.lines.joined(separator: "\n"), refs: writer.refs)
    }
}
