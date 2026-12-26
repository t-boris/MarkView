import AppKit
import MarkViewCore
import SwiftUI
import XCTest
@testable import MarkView

extension WorkflowEditorLayoutHostTests {
    @MainActor func measureTab(_ label: String, workflow: ProjectWorkflow, width: CGFloat, proposal: WorkflowProposal? = nil) {
        let store = makeStore()
        store.lifecycle.workflowProposal = proposal
        let editor = WorkflowEditorModel()
        editor.attach(to: store)
        editor.draft = workflow
        editor.expanded = [ProcessTemplate.quickFeatureID, "bug-copy"]
        let hosting = NSHostingView(rootView: WorkflowTabView(store: store, editor: editor))
        let size = NSSize(width: width, height: 720)
        let window = offScreenWindow(hosting, size: size)
        defer {
            window.contentView = nil
            window.close()
            store.reset()
        }

        // The narrowest the tab can be: ask for far less and see what it settles at. The window's centre column is at least 400 pt wide.
        if width == 400 {
            window.setContentSize(NSSize(width: 100, height: 720))
            settle(hosting)
            check(hosting.bounds.width <= 400, "\(label): the tab shrinks to the narrowest centre column of the window, 400 pt (\(Int(hosting.bounds.width)) pt)")
            window.setContentSize(size)
            hosting.frame = NSRect(origin: .zero, size: size)
        }

        let views: [(String, () -> Void)] = [
            ("Features", { editor.page = .features }),
            ("Bugs", { editor.page = .bugs }),
            ("Processes", { editor.page = .processes }),
            ("Source", { editor.switchMode(.source, store: store) }),
        ]
        for (index, (name, show)) in views.enumerated() {
            show()
            settle(hosting)
            let name = "\(label) @ \(Int(width)) pt / \(name)"
            checkTabPage(hosting, editor: editor, name: name)
            saveSnapshot(of: hosting, named: "\(label)-\(Int(width))-\(index)")
            if editor.mode == .source { editor.switchMode(.visual, store: store) }
        }
    }

    /// Nothing of the page on screen is cut off by the tab.
    @MainActor private func checkTabPage(_ hosting: NSView, editor: WorkflowEditorModel, name: String) {
        let all = descendants(hosting)
        func frame(_ view: NSView) -> CGRect { view.convert(view.bounds, to: hosting) }
        let w = hosting.bounds.width
        // The controls of the header (tab picker, view picker, name field) and every text field of the page.
        let controls = all.filter { $0 is NSTextField || $0 is NSSegmentedControl }.map(frame).filter { $0.width > 0 }
        if let low = controls.map(\.minX).min(), let high = controls.map(\.maxX).max() {
            check(low >= 0 && high <= w, "\(name): every text field and picker lie inside the tab (\(Int(low))…\(Int(high)) of \(Int(w)))")
        } else {
            check(false, "\(name): there are controls on screen")
        }
        if editor.mode == .source {
            let text = all.first { $0 is NSTextView }.map(frame)
            check(text != nil && text!.minX >= 0 && text!.maxX <= w, "\(name): the source text lies inside the tab",
                  text.map { "\(Int($0.minX))…\(Int($0.maxX))" } ?? "no text view")
        } else {
            checkTabList(all, in: hosting, name: name)
        }
    }

    @MainActor private func checkTabList(_ all: [NSView], in hosting: NSView, name: String) {
        func frame(_ view: NSView) -> CGRect { view.convert(view.bounds, to: hosting) }
        let w = hosting.bounds.width
        let area = all.compactMap { $0 as? NSScrollView }.first
        let scroll = area.map(frame)
        let document = area?.documentView.map { frame($0).width }
        let clip = area.map { frame($0.contentView).width }
        print("info  \(name): scroll \(scroll.map { "\(Int($0.minX))…\(Int($0.maxX))" } ?? "-"), document \(document.map { Int($0) } ?? -1), clip \(clip.map { Int($0) } ?? -1)")
        if let scroll, let document, let clip {
            check(scroll.minX >= 0 && scroll.maxX <= w, "\(name): the list lies inside the tab (\(Int(scroll.minX))…\(Int(scroll.maxX)) of \(Int(w)))")
            check(document <= clip + 0.5, "\(name): the list's content is no wider than the list (\(Int(document)) of \(Int(clip)))")
        } else {
            check(false, "\(name): the list is on screen")
        }
    }
}
