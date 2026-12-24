import Foundation
import os
import XCTest
@testable import MarkView

extension QAScenarioHostTests {
    func checkEditing() {
        let t1 = now.addingTimeInterval(60), t2 = now.addingTimeInterval(120)
        checkAddingSteps(t1: t1)
        checkInsertingSteps(t2: t2)
        checkRemovingSteps(t1: t1)
        checkChangingAndConnecting(t2: t2)
        checkDisconnecting(t1: t1)
        checkChoosingBranches(t1: t1)
    }

    func checkAddingSteps(t1: Date) {
        var scenario = shop()
        check("edit: a new step gets the next free id of its kind", scenario.freshNodeID(prefix: "n") == "n6" && scenario.freshNodeID(prefix: "a") == "a2" && scenario.freshNodeID(prefix: "x") == "x1")
        let added = scenario.addNode(.action, title: "Log out", after: "n5", at: t1)
        check("edit: a step is added after a step and connected from it", added == "n6" && scenario.edges.last == QAEdge(from: "n5", to: "n6") && scenario.node("n6")?.title == "Log out")
        check("edit: ... it belongs to the actor of the step before it", scenario.node("n6")?.actor == "seller")
        check("edit: ... and the change is stamped", scenario.updated == t1 && scenario.problems().isEmpty)
        check("edit: a step added after a step with lines out of it is a fork", changed(shop()) { $0.addNode(.alternative, title: "Empty cart", after: "n1", label: "empty") }.enumerateBranches().branches.count == 4)
        check("edit: an unknown parent adds nothing", changed(shop()) { _ = $0.addNode(.action, title: "x", after: "zz") } == shop())
        check("edit: a step with no parent is refused in a scenario that has steps", changed(shop()) { _ = $0.addNode(.action, title: "x", after: nil) } == shop())
        var empty = QAScenario(id: "e", title: "E", goal: "g", appKind: .web, actors: [QAActor(id: "a", name: "A")], created: now, updated: now)
        let first = empty.addNode(.action, title: "Open", after: nil)
        check("edit: the first step of an empty scenario is its start, for the only actor", first == "n1" && empty.start == "n1" && empty.node("n1")?.actor == "a")
    }

    func checkInsertingSteps(t2: Date) {
        var inserted = changed(shop()) { $0.selected = [main, declined] }
        let middle = inserted.insertNode(.check, title: "Cart shows one item", between: "n1", and: "n2", at: t2)
        check("edit: a step is put on a connection", middle == "c3" && inserted.edges.contains(QAEdge(from: "n1", to: "c3")) && inserted.edges.contains(QAEdge(from: "c3", to: "n2")) && !inserted.edges.contains(QAEdge(from: "n1", to: "n2")))
        check("edit: ... the selected branches over that connection run over the new step", inserted.selected == ["n1>c3>n2>n3>n4>n5", declined] && inserted.selectedBranches().gone.isEmpty)
        check("edit: ... the branches are still three, and the new check waits for its expectation", inserted.enumerateBranches().branches.count == 3 && kinds(inserted) == [.missingExpectation])
        check("edit: a connection that is not there takes no step", changed(shop()) { _ = $0.insertNode(.check, title: "x", between: "n1", and: "n5") } == shop())
    }

    func checkRemovingSteps(t1: Date) {
        var removed = changed(shop()) { $0.selected = [main] }
        removed.removeNode("n3", reconnect: true, at: t1)
        check("edit: taking a step out of a line joins the steps around it", removed.edges.contains(QAEdge(from: "n2", to: "n4")) && removed.node("n3") == nil && removed.problems().isEmpty)
        check("edit: ... and the selected branch stays selected without it", removed.selected == ["n1>n2>n4>n5"] && removed.selectedBranches().gone.isEmpty)
        var cut = changed(shop()) { $0.selected = [main] }
        cut.removeNode("n3", reconnect: false)
        check("edit: without joining, the steps after it are left unreachable", kinds(cut).contains(.unreachableNode) && cut.selected.isEmpty)
        var noStart = shop()
        noStart.removeNode("n1", reconnect: false)
        check("edit: removing the start moves it to the next step", noStart.start == "n2")
        var gone = changed(shop()) { $0.selected = [declined] }
        gone.removeNode("a1", reconnect: false)
        check("edit: removing the step of a selected branch drops that branch from the selection", gone.selected.isEmpty && !gone.problems().contains { $0.kind == .selectionGone })
        check("edit: a step that is not there changes nothing", changed(shop()) { $0.removeNode("zz", reconnect: true) } == shop())
    }

    func checkChangingAndConnecting(t2: Date) {
        var renamed = shop()
        renamed.update(node: "n1", at: t2) { $0.title = "Add two products"; $0.changesData = .yes }
        check("edit: a step is changed and the change is stamped", renamed.node("n1")?.title == "Add two products" && renamed.node("n1")?.changesData == QADataChange.yes && renamed.updated == t2)

        var joined = shop()
        check("connect: two steps are joined", joined.connect("c2", "n3", label: "recovers") && joined.edges.last == QAEdge(from: "c2", to: "n3", label: "recovers"))
        check("connect: ... two lines meeting make more branches, not a loop", joined.problems().isEmpty && joined.enumerateBranches().branches.count == 3)
        check("connect: not twice", !joined.connect("c2", "n3"))
        func connects(_ from: String, _ to: String) -> Bool { var copy = shop(); return copy.connect(from, to) }
        check("connect: not a step to itself", !connects("n1", "n1"))
        check("connect: not an unknown step", !connects("n1", "zz") && !connects("zz", "n1"))
        var looped = shop()
        check("connect: not a connection that leads a line back to itself", !looped.connect("n5", "n1") && looped == shop())
    }

    func checkDisconnecting(t1: Date) {
        var cutLine = changed(shop()) { $0.selected = [slow, main] }
        cutLine.disconnect("f1", "c2", at: t1)
        check("connect: a connection is removed and the branches that ran over it leave the selection", !cutLine.edges.contains(QAEdge(from: "f1", to: "c2")) && cutLine.selected == [main] && cutLine.updated == t1)
        check("connect: removing a connection that is not there changes nothing", changed(shop()) { $0.disconnect("n1", "n5") } == shop())
        var labelled = shop()
        labelled.setLabel("  pays  ", from: "n1", to: "n2")
        check("connect: a label is trimmed", labelled.edges.first { $0.from == "n1" && $0.to == "n2" }?.label == "pays")
        labelled.setLabel("  ", from: "n1", to: "n2")
        check("connect: an empty label is no label", labelled.edges.first { $0.from == "n1" && $0.to == "n2" }?.label == nil)
    }

    func checkChoosingBranches(t1: Date) {
        var chosen = shop()
        chosen.setSelected(slow, true, at: t1)
        chosen.setSelected(slow, true)
        chosen.setSelected("n1>zz", true)
        check("select: an existing branch is chosen once, one that does not exist is not", chosen.selected == [slow] && chosen.updated == t1)
        chosen.setSelected(slow, false)
        check("select: a branch is dropped", chosen.selected.isEmpty)
        chosen.selectAllBranches()
        check("select: all branches", chosen.selected == [main, slow, declined])
        chosen.clearSelection()
        check("select: none", chosen.selected.isEmpty)
        var repeated = changed(shop()) { $0.selected = [slow, slow, "n1>zz", main] }
        repeated.pruneSelection()
        check("select: pruning keeps the order and drops repeats and branches that are gone", repeated.selected == [slow, main])
    }
}
