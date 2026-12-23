import Foundation
import os
import XCTest
@testable import MarkView

extension QAScenarioHostTests {
    func checkLayout() {
        let layout = QAGraphLayout.make(shop())
        func column(_ id: String) -> Int? { layout.node(id)?.column }
        func row(_ id: String) -> Int? { layout.node(id)?.row }
        checkLayoutPlacement(layout: layout, column: column, row: row)
        checkLayoutConnections(layout: layout)
        checkLayoutLooseAndLoops(column: column)
        checkLayoutOfLargeAndEmptyGraphs()
    }

    func checkLayoutPlacement(layout: QAGraphLayout, column: (String) -> Int?, row: (String) -> Int?) {
        check("layout: each step is in the column of the longest line to it", ["n1", "n2", "n3", "n4", "n5"].map(column) == [0, 1, 2, 3, 4] && column("a1") == 1 && column("c1") == 2 && column("f1") == 2 && column("c2") == 3)
        check("layout: the main line is the top row", ["n1", "n2", "n3", "n4", "n5"].allSatisfy { row($0) == 0 })
        check("layout: a fork continues on a row of its own", row("f1") == 1 && row("c2") == 1 && row("a1") == 2 && row("c1") == 2)
        let frames = layout.nodes.map(\.frame)
        check("layout: no two steps overlap", frames.indices.allSatisfy { i in frames.indices.allSatisfy { j in i == j || !frames[i].intersects(frames[j]) } })
        check("layout: every step is inside the drawing", frames.allSatisfy { CGRect(origin: .zero, size: layout.size).contains($0) })
    }

    func checkLayoutConnections(layout: QAGraphLayout) {
        check("layout: every connection is drawn once", layout.edges.count == 8 && Set(layout.edges.map(\.id)).count == 8)
        check("layout: a connection leaves the right side of a step and enters the left side of the next",
              layout.edges.allSatisfy { edge in
                  guard let from = layout.node(edge.from), let to = layout.node(edge.to) else { return false }
                  return edge.curve.first == CGPoint(x: from.frame.maxX, y: from.frame.midY) && edge.curve.last == CGPoint(x: to.frame.minX, y: to.frame.midY)
              })
        check("layout: a click finds the step under it", layout.node(at: CGPoint(x: layout.node("n2")!.frame.midX, y: layout.node("n2")!.frame.midY))?.id == "n2" && layout.node(at: .zero) == nil)
        let wire = layout.edges.first { $0.id == "n1>a1" }!
        check("layout: a click finds the connection near it", layout.edge(near: wire.labelPoint)?.id == "n1>a1" && layout.edge(near: CGPoint(x: -500, y: -500)) == nil)
        check("layout: it is the same every time", QAGraphLayout.make(shop()).nodes == layout.nodes && QAGraphLayout.make(shop()).edges == layout.edges)
    }

    func checkLayoutLooseAndLoops(column: (String) -> Int?) {
        let withLoose = QAGraphLayout.make(changed(shop()) { $0.nodes.append(QANode(id: "lonely", kind: .action, title: "Lonely", actor: "buyer")) })
        let reachedBottom = withLoose.nodes.filter { !$0.loose }.map(\.frame.maxY).max() ?? 0
        check("layout: a step nothing leads to is kept below the graph", withLoose.node("lonely")?.loose == true && (withLoose.node("lonely")?.frame.minY ?? 0) > reachedBottom && withLoose.nodes.count == 10)

        let loop = QAGraphLayout.make(changed(shop()) { $0.edges.append(QAEdge(from: "n3", to: "n1")) })
        check("layout: a loop does not stop the layout and its step is still placed", loop.nodes.count == 9 && column("n3") == 2 && loop.edges.count == 9)
        let back = loop.edges.first { $0.id == "n3>n1" }!
        check("layout: a connection back is drawn under the steps, from the bottom of one to the bottom of the other",
              back.curve.first?.y == loop.node("n3")!.frame.maxY && back.curve.last?.y == loop.node("n1")!.frame.maxY)

        let joined = QAGraphLayout.make(changed(shop()) { $0.connect("c2", "n4") })
        check("layout: a step reached by two lines is in the column of the longer one", joined.node("n4")?.column == 4 && joined.node("n5")?.column == 5)
    }

    func checkLayoutOfLargeAndEmptyGraphs() {
        let ladderLayout = QAGraphLayout.make(ladder)
        let ladderFrames = ladderLayout.nodes.map(\.frame)
        check("layout: a scenario of dozens of steps is laid out without overlaps", ladderLayout.nodes.count == 37 && ladderFrames.indices.allSatisfy { i in ladderFrames.indices.allSatisfy { j in i == j || !ladderFrames[i].intersects(ladderFrames[j]) } })
        let none = QAGraphLayout.make(QAScenario(id: "e", title: "E", goal: "g", appKind: .web, created: now, updated: now))
        check("layout: an empty scenario has nothing to draw", none.nodes.isEmpty && none.edges.isEmpty && none.size.width > 0)

        // MARK: - Several applications and players (DEC-018, DEC-019)

        /// Three web applications and five players: a shop for customers, a back office for staff and a partner portal.
    }

    func checkRandomLayouts() {
        checkLayoutOfRandomGraphs()
    }

    func checkLayoutOfRandomGraphs() {
        var random = SeededRandom(seed: 20_261_109)

        var failuresFound = 0, graphs = 0
        for _ in 0..<400 {
            let count = 6 + random.next(25)
            let layout = QAGraphLayout.make(randomScenario(steps: count, random: &random))








            let frames = layout.nodes.map(\.frame)
            let overlap = frames.indices.contains { i in frames.indices.contains { j in i != j && frames[i].intersects(frames[j]) } }
            if overlap || layout.nodes.count != count { failuresFound += 1 }
            graphs += 1
        }
        check("layout: 400 random graphs with merges, long jumps and loops are laid out whole and without overlaps", failuresFound == 0 && graphs == 400)
    }
}
