import CoreGraphics
import Foundation
import MarkViewCore
import XCTest
@testable import MarkView

/// The names on the arrows, and the height a diagram takes for them (BUG-116).
struct WorkflowDiagramNameChecks {
    private func check(_ condition: Bool, _ message: String, _ detail: String = "", file: StaticString = #filePath, line: UInt = #line) {
        XCTAssertTrue(condition, message + " " + detail, file: file, line: line)
    }

    func arrowNames() {
        var lifecycles: [(String, IssueLifecycleDefinition)] = [("standard feature", ProjectWorkflow.standard.feature), ("standard bug", ProjectWorkflow.standard.bug)]
        for flow in WorkflowFlow.catalogue where flow.id != "markview" {
            lifecycles.append((flow.title + " features", flow.feature))
            if flow.bugsDiffer { lifecycles.append((flow.title + " bugs", flow.bug)) }
        }
        for (name, definition) in lifecycles {
            for width in [368, 640, 920] as [CGFloat] { checkNames(name, definition, width: width) }
        }
    }

    private func checkNames(_ name: String, _ definition: IssueLifecycleDefinition, width: CGFloat) {
        let drawn = WorkflowDiagram(statuses: definition.statuses, rules: definition.rules, width: width)
        let bounds = CGRect(origin: .zero, size: drawn.size)
        let branches = drawn.arrows.flatMap(\.branches).filter { !$0.isEntry }.count
        var faults = NameFaults()
        for (i, label) in drawn.labels.enumerated() { faults.tally(label, at: i, in: drawn, bounds: bounds) }
        check(drawn.labels.count == branches, "\(name) @ \(Int(width)): every branch of every arrow has its name", "\(drawn.labels.count) of \(branches)")
        check(faults.onNode == 0, "\(name) @ \(Int(width)): no name lies on a state", "\(faults.onNode)")
        check(faults.together == 0, "\(name) @ \(Int(width)): no two names lie on or touch one another", "\(faults.together)")
        check(faults.outside == 0, "\(name) @ \(Int(width)): every name is inside the drawing", "\(faults.outside)")
        check(faults.offLine == 0, "\(name) @ \(Int(width)): every name is centred on its own arrow", "\(faults.offLine)")
        check(faults.onHead == 0, "\(name) @ \(Int(width)): no name covers an arrowhead", "\(faults.onHead)")
    }

    func diagramHeights() {
        let sparse = WorkflowDiagram(statuses: ProjectWorkflow.standard.bug.statuses, rules: [], width: 920)
        let busy = WorkflowFlow.kanban.feature
        let kanbanDiagram = WorkflowDiagram(statuses: busy.statuses, rules: busy.rules, width: 920)
        let noRules = WorkflowDiagram(statuses: busy.statuses, rules: [], width: 920)
        check(kanbanDiagram.size.height > noRules.size.height + 60, "the same states are drawn taller when ten transitions run between them",
              "\(Int(noRules.size.height)) → \(Int(kanbanDiagram.size.height))")
        check(sparse.labels.isEmpty, "a diagram without transitions has no names")
        check(kanbanDiagram.size.height >= 280, "Kanban gives its ten transitions room (\(Int(kanbanDiagram.size.height)) pt)")
        check(kanbanDiagram.size.height < 420, "…but not absurdly tall (Kanban, \(Int(kanbanDiagram.size.height)) pt)")
    }
}

/// How many names of one drawing break each placement rule.
private struct NameFaults {
    var onNode = 0, together = 0, outside = 0, offLine = 0, onHead = 0

    mutating func tally(_ label: WorkflowDiagram.Label, at i: Int, in drawn: WorkflowDiagram, bounds: CGRect) {
        if drawn.nodes.contains(where: { $0.frame.intersects(label.frame) }) { onNode += 1 }
        if !bounds.contains(label.frame) { outside += 1 }
        for other in drawn.labels[(i + 1)...] where other.frame.insetBy(dx: -3, dy: -3).intersects(label.frame) { together += 1 }
        if drawn.arrows.contains(where: { $0.branches.contains { abs($0.tip.x - label.anchor.x) < 8 && abs($0.tip.y - label.anchor.y) < 8 } }) { onHead += 1 }
        let line = drawn.arrows.first { $0.rule == label.rule }?.branches.flatMap { $0.tails + [$0.stub] }
        // The anchor is a point of its own arrow: a point of a curve, or of a straight piece between two of its points.
        let near = line?.contains { piece in
            piece.indices.contains { j in
                j > 0 ? WorkflowDiagram.distance(from: label.anchor, toPolyline: [piece[j - 1], piece[j]]) < 0.5 : false
            }
        } ?? false
        if !near { offLine += 1 }
    }
}
