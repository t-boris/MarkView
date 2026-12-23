import AppKit
import MarkViewCore
import SwiftUI
import XCTest
@testable import MarkView

/// The hosted tab the mouse events are sent to, and what can be read from it.
@MainActor private struct HostedWorkflowTab {
    let hosting: NSView
    let window: NSWindow
    let descendants: (NSView) -> [NSView]

    func quick() {
        for _ in 0..<2 { hosting.layoutSubtreeIfNeeded(); RunLoop.main.run(until: Date().addingTimeInterval(0.05)) }
    }
    func send(_ type: NSEvent.EventType, _ p: CGPoint) {
        let location = hosting.convert(NSPoint(x: p.x, y: p.y), to: nil)
        guard let event = NSEvent.mouseEvent(with: type, location: location, modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime,
                                             windowNumber: window.windowNumber, context: nil, eventNumber: 0, clickCount: 1,
                                             pressure: type == .leftMouseUp ? 0 : 1) else { return }
        window.sendEvent(event)
    }
    func click(_ p: CGPoint) { send(.leftMouseDown, p); send(.leftMouseUp, p); quick() }
    /// What the inspector below the diagram holds: a state's has a title field, a transition's has none but six menus and a button,
    /// which SwiftUI gives one focus ring each (the menus are no NSPopUpButton).
    func inspector() -> (fields: Int, controls: Int) {
        let views = descendants(hosting)
        return (views.filter { $0 is NSTextField }.count, views.filter { String(describing: type(of: $0)) == "_FocusRingView" }.count)
    }
    func accessibilityText(_ root: NSObject, depth: Int = 0) -> [String] {
        guard depth < 24 else { return [] }
        var values: [String] = []
        for selector in ["accessibilityLabel", "accessibilityTitle", "accessibilityValue"] {
            let method = NSSelectorFromString(selector)
            if root.responds(to: method), let text = root.perform(method)?.takeUnretainedValue() as? String { values.append(text) }
        }
        let children = NSSelectorFromString("accessibilityChildren")
        if root.responds(to: children), let found = root.perform(children)?.takeUnretainedValue() as? [NSObject] {
            for child in found { values += accessibilityText(child, depth: depth + 1) }
        }
        return values
    }
}

/// The diagram as laid out in the tab: converts its coordinates to those of the hosting view.
@MainActor private struct PlacedWorkflowDiagram {
    let tab: HostedWorkflowTab
    let diagram: WorkflowDiagram
    let feature: IssueLifecycleDefinition
    let left: CGFloat
    let origin: CGFloat

    func at(_ p: CGPoint) -> CGPoint { CGPoint(x: left + p.x, y: origin + p.y) }

    func stubPoint(_ kind: TransitionKind) -> CGPoint {
        let arrow = diagram.arrows.first { feature.rules[$0.rule].kind == kind }!
        let stub = arrow.branches[0].stub
        return at(CGPoint(x: (stub[0].x + stub[1].x) / 2, y: stub[0].y))
    }
}

extension WorkflowEditorLayoutHostTests {
    /// BUG-112: the diagram answers the mouse. Real mouse events go to the window hosted off screen: a click on a state opens the
    /// state's inspector, a click on an arrow opens the transition's, and a drag from one state to another draws an arrow.
    @MainActor func interaction() {
        NSApp.accessibilitySetValue(true, forAttribute: NSAccessibility.Attribute(rawValue: "AXEnhancedUserInterface"))
        let store = makeStore()
        let editor = WorkflowEditorModel()
        editor.attach(to: store)
        let hosting = NSHostingView(rootView: WorkflowTabView(store: store, editor: editor))
        let size = NSSize(width: 1100, height: 1500)
        let window = offScreenWindow(hosting, size: size)
        defer { window.close() }
        // SwiftUI takes gestures only in a window that is on screen; this one is 20000 pt away from every display.
        window.orderFrontRegardless()
        settle(hosting)
        let tab = HostedWorkflowTab(hosting: hosting, window: window, descendants: { self.descendants($0) })
        let feature = editor.draft.feature
        // The tab draws the diagram at the zoom that fits the 920 pt it is given.
        let zoom = WorkflowDiagram.zoom(statuses: feature.statuses, rules: feature.rules, available: 920)
        let diagram = WorkflowDiagram(statuses: feature.statuses, rules: feature.rules, width: 920, metrics: WorkflowDiagram.Metrics(zoom: zoom))
        let left: CGFloat = 16   // the tab's padding; the diagram is at its natural size in a 1100 pt tab
        guard let idea = diagram.nodes.first(where: { $0.id == "idea" })?.frame else {
            check(false, "diagram: the standard workflow has an idea state"); return
        }
        guard let field = descendants(hosting).compactMap({ $0 as? NSTextField }).first(where: { ($0.placeholderString ?? "") == "new-status-id" }) else {
            check(false, "diagram: the add-a-state field is on screen"); return
        }
        let base = tab.inspector()
        let top = field.convert(field.bounds, to: hosting).maxY

        guard let found = openFirstState(tab, x: left + idea.midX, from: top, base: base) else { check(false, "diagram: a click on a state opens its inspector"); return }
        check(tab.inspector().fields == base.fields + 1, "diagram: a click on a state opens its inspector (a title field)", "\(base) -> \(tab.inspector())")
        // The origin of the diagram: the first state's band starts within 4 pt above the first hit.
        let origin = found - idea.minY - 2
        let placed = PlacedWorkflowDiagram(tab: tab, diagram: diagram, feature: feature, left: left, origin: origin)
        checkArrowClicks(placed, editor: editor, base: base)
        checkDragToDraw(placed, idea: idea, editor: editor)
    }

    /// Finds the diagram by clicking down the middle of the first state until the state opens; returns the height that hit.
    @MainActor private func openFirstState(_ tab: HostedWorkflowTab, x: CGFloat, from top: CGFloat, base: (fields: Int, controls: Int)) -> CGFloat? {
        for y in stride(from: top, to: top + 300, by: 4) {
            tab.click(CGPoint(x: x, y: y))
            if tab.inspector().fields > base.fields { return y }
        }
        return nil
    }

    @MainActor private func checkArrowClicks(_ placed: PlacedWorkflowDiagram, editor: WorkflowEditorModel, base: (fields: Int, controls: Int)) {
        let tab = placed.tab, diagram = placed.diagram, feature = placed.feature
        tab.click(placed.at(CGPoint(x: diagram.lanes[1].frame.midX, y: 6)))
        check(tab.inspector().fields == base.fields && tab.inspector().controls == base.controls, "diagram: a click on the empty lane closes the inspector", "\(tab.inspector())")

        let start = diagram.arrows.first { feature.rules[$0.rule].kind == .start }!
        let stub = start.branches[0].stub
        tab.click(placed.at(CGPoint(x: (stub[0].x + stub[1].x) / 2, y: stub[0].y)))
        let startLabels = tab.accessibilityText(tab.hosting)
        check(["WHEN", "WHO", "EVIDENCE"].allSatisfy(startLabels.contains),
              "diagram: a click on an arrow opens its transition and actor evidence")
        saveSnapshot(of: tab.hosting, named: "arrow-start")
        checkArrowCards(placed, editor: editor)
    }

    /// BUG-115: the card of an arrow holds the settings of the processes that step reads, so a completion has more than a start.
    @MainActor private func checkArrowCards(_ placed: PlacedWorkflowDiagram, editor: WorkflowEditorModel) {
        let tab = placed.tab
        tab.click(placed.stubPoint(.completion))
        let completionLabels = tab.accessibilityText(tab.hosting)
        saveSnapshot(of: tab.hosting, named: "arrow-completion")
        check(!editor.draft.variants(for: .feature).isEmpty && ["Reaches the branch", "Checks must pass", "Delivery event"].allSatisfy(completionLabels.contains),
              "diagram: the card of a completion arrow holds the delivery settings of the processes (branch, checks, event)")
        tab.click(placed.stubPoint(.acceptance))
        let acceptanceLabels = tab.accessibilityText(tab.hosting)
        saveSnapshot(of: tab.hosting, named: "arrow-acceptance")
        check(acceptanceLabels.contains("Accepted by") && !acceptanceLabels.contains("Delivery event"),
              "diagram: …an acceptance arrow only who accepts")
    }

    @MainActor private func checkDragToDraw(_ placed: PlacedWorkflowDiagram, idea: CGRect, editor: WorkflowEditorModel) {
        let tab = placed.tab, diagram = placed.diagram
        // A drag from a state to another draws an arrow: idea has no way to start the work yet.
        tab.click(placed.at(CGPoint(x: diagram.lanes[1].frame.midX, y: 6)))
        let before = editor.draft.feature.rules
        let implementing = diagram.nodes.first { $0.id == "implementing" }!.frame
        let from = placed.at(CGPoint(x: idea.midX, y: idea.midY)), to = placed.at(CGPoint(x: implementing.midX, y: implementing.midY))
        tab.send(.leftMouseDown, from)
        for step in 1...8 {
            let t = CGFloat(step) / 8
            tab.send(.leftMouseDragged, CGPoint(x: from.x + (to.x - from.x) * t, y: from.y + (to.y - from.y) * t))
            tab.quick()
        }
        tab.send(.leftMouseUp, to)
        tab.quick()
        let after = editor.draft.feature.rules
        let startRule = after.first { $0.kind == .start && $0.to == "implementing" }
        check(after.count == before.count && startRule?.from.contains("idea") == true,
              "diagram: dragging from a state to another adds the arrow (idea now starts the work)", "\(startRule?.from.sorted() ?? [])")
        check(["WHEN", "WHO", "EVIDENCE"].allSatisfy(tab.accessibilityText(tab.hosting).contains), "diagram: …and opens the transition it made")
    }
}
