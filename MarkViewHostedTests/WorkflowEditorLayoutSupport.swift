import AppKit
import MarkViewCore
import SwiftUI
import XCTest
@testable import MarkView

extension WorkflowEditorLayoutHostTests {
    @MainActor func descendants(_ view: NSView) -> [NSView] {
        var result: [NSView] = []
        var stack: [NSView] = [view]
        while let current = stack.popLast() {
            result.append(current)
            for subview in current.subviews.reversed() { stack.append(subview) }
        }
        return result
    }

    @MainActor func settle(_ hosting: NSView) {
        var previous: [CGRect] = []
        var stable = 0
        for _ in 0..<18 {
            hosting.layoutSubtreeIfNeeded()
            RunLoop.main.run(until: Date().addingTimeInterval(0.025))
            let frames = descendants(hosting).map { $0.convert($0.bounds, to: hosting) }
            if !frames.isEmpty && frames == previous {
                stable += 1
                if stable >= 2 { return }
            } else {
                stable = 0
                previous = frames
            }
        }
    }

    /// Everything a person could see cut off: controls outside the sheet, or a scroll area whose content is wider than the area.
    struct Extent { let sheet: CGFloat; let scroll: ClosedRange<CGFloat>?; let document: CGFloat?; let clip: CGFloat?; let controls: ClosedRange<CGFloat>? }

    @MainActor func extent(of hosting: NSView) -> Extent {
        let views = descendants(hosting)
        func frame(_ view: NSView) -> CGRect { view.convert(view.bounds, to: hosting) }
        let area = views.compactMap { $0 as? NSScrollView }.first
        let scroll = area.map(frame)
        let document = area?.documentView.map { frame($0).width }
        let clip = area.map { frame($0.contentView).width }
        let fields = views.filter { $0 is NSTextField || $0 is NSSegmentedControl }.map(frame).filter { $0.width > 0 }
        return Extent(sheet: hosting.bounds.width,
                      scroll: scroll.map { $0.minX...$0.maxX },
                      document: document, clip: clip,
                      controls: fields.isEmpty ? nil : (fields.map(\.minX).min()!)...(fields.map(\.maxX).max()!))
    }
    /// A workflow at its widest: every transition starts from every status, every actor needs every condition, ids are long, and the
    /// project has the processes with transitions of their own.
    @MainActor func widest() -> ProjectWorkflow {
        var workflow = ProjectWorkflow.standard
        for kind in [IssueKind.feature, .bug] {
            var definition = workflow.lifecycle(kind)
            definition.statuses = definition.statuses.map { WorkflowStatus(id: $0.id + "-with-a-very-long-status-identifier", role: $0.role) }
            let ids = Set(definition.statuses.map(\.id))
            definition.rules = definition.rules.map { rule in
                var rule = rule
                rule.from = ids
                rule.to = definition.statuses.last?.id ?? rule.to
                for actor in [LifecycleActorKind.human, .ai, .system] { rule.needs[actor] = LifecycleCondition.allCases }
                return rule
            }
            workflow.setLifecycle(kind, definition)
        }
        return withProcesses(workflow, widen: true)
    }

    /// The processes with transitions of their own: Quick feature, and a bug process from the copy template.
    @MainActor func withProcesses(_ base: ProjectWorkflow, widen: Bool = false) -> ProjectWorkflow {
        var workflow = base
        var quick = ProcessTemplate.quickFeature.variant(kind: .feature, id: ProcessTemplate.quickFeatureID, in: workflow)
        var copy = ProcessTemplate.standardTransitions.variant(kind: .bug, id: "bug-copy", in: workflow)
        if widen {
            for index in (quick.rules ?? []).indices {
                quick.rules![index].from = Set(workflow.feature.statusIDs)
                for actor in [LifecycleActorKind.human, .ai, .system] { quick.rules![index].needs[actor] = LifecycleCondition.allCases }
            }
            quick.name = "A quick feature process with a name that goes on and on and on"
            copy.name = "Copy of the standard bug process with another very long name"
        }
        workflow.variants += [quick, copy]
        return workflow
    }

    /// Saves the hosted view as `<name>.png` when SNAPSHOT_DIR is set, to be looked at.
    @MainActor func saveSnapshot(of hosting: NSView, named name: String) {
        guard let dir = ProcessInfo.processInfo.environment["SNAPSHOT_DIR"], let rep = hosting.bitmapImageRepForCachingDisplay(in: hosting.bounds) else { return }
        hosting.cacheDisplay(in: hosting.bounds, to: rep)
        try? rep.representation(using: .png, properties: [:])?.write(to: URL(fileURLWithPath: dir).appendingPathComponent("\(name).png"))
    }

    @MainActor func offScreenWindow(_ hosting: NSView, size: NSSize) -> NSWindow {
        let window = NSWindow(contentRect: NSRect(origin: NSPoint(x: -20000, y: -20000), size: size), styleMask: [.borderless], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.contentView = hosting
        hosting.frame = NSRect(origin: .zero, size: size)
        return window
    }

    @MainActor func quickSettle(_ hosting: NSView) {
        for _ in 0..<2 { hosting.layoutSubtreeIfNeeded(); RunLoop.main.run(until: Date().addingTimeInterval(0.025)) }
    }
}
