import Foundation
import os
import XCTest
@testable import MarkView

extension QAScenarioHostTests {
    func checkBranches() {
        let scenario = shop()
        checkBranchEnumeration(scenario: scenario)
        checkBranchNaming(scenario: scenario)
    }

    func checkBranchEnumeration(scenario: QAScenario) {
        check("scenario: the fixture has no problems", scenario.problems().isEmpty)
        let branches = scenario.enumerateBranches()
        check("branches: every line from the start to a last step, in the order the edges are written", branches.branches.map(\.id) == [main, slow, declined])
        check("branches: nothing was cut", !branches.truncated)
        let titles = Array(scenario.displayLabels(for: branches.branches).values)
        check("branches: display names distinguish choices at each fork", Set(titles).count == titles.count && titles.contains(where: { $0.contains("declined") }) && titles.contains(where: { $0.contains("slow") }))
        let shared = changed(scenario) { s in
            s.nodes += [QANode(id: "shared", kind: .action, title: "Shared")]
            s.edges += [QAEdge(from: "shared", to: "n1", label: "Common setup"), QAEdge(from: "shared", to: "n5", label: "Other")]
            s.start = "shared"
        }
        let paths = shared.enumerateBranches().branches.filter { $0.nodes.contains("n1") }
        let names = shared.displayLabels(for: paths)
        check("branches: shared choices are omitted while distinct choices stay visible", names.count == paths.count && names.values.allSatisfy { !$0.contains("Common setup") } && Set(names.values).count == paths.count)
        let oldPath = QABranch(nodes: ["missing", "step"])
        check("branches: archived paths missing from the current scenario keep their original ID", scenario.displayLabels(for: [oldPath])[oldPath.id] == oldPath.id)
    }

    func checkBranchNaming(scenario: QAScenario) {
        check("branches: a branch is named by the alternatives and failures it takes",
              scenario.label(of: QABranch(nodes: ["n1", "n2", "f1", "c2"])) == "Payment is slow" && scenario.label(of: QABranch(nodes: ["n1", "a1", "c1"])) == "Card is declined")
        check("branches: the main line has no alternative", scenario.label(of: QABranch(nodes: ["n1", "n2", "n3", "n4", "n5"])) == "Main line")
        check("branches: the conditions along a branch, in order",
              scenario.conditions(of: QABranch(nodes: ["n1", "n2", "f1", "c2"])).map(\.node) == ["f1"] && scenario.conditions(of: QABranch(nodes: ["n1", "n2", "n3", "n4", "n5"])).isEmpty)
        check("branches: the actors of a branch, in order of first appearance",
              scenario.actors(in: QABranch(nodes: ["n1", "n2", "n3", "n4", "n5"])) == ["buyer", "seller"] && scenario.actors(in: QABranch(nodes: ["n1", "a1", "c1"])) == ["buyer"])
        check("condition: a fault in the actor's page changes nothing in the target, any other condition may",
              scenario.node("f1")?.condition?.changesData == QADataChange.no && scenario.node("a1")?.condition?.changesData == QADataChange.unknown)

        let doubled = changed(scenario) { $0.edges.append(QAEdge(from: "n1", to: "n2")) }
        check("branches: a connection written twice makes one branch", doubled.enumerateBranches().branches.map(\.id) == [main, slow, declined])

        let cut = ladder.enumerateBranches(limit: 500)
        check("branches: a scenario with thousands of lines is cut at the limit and says so", cut.branches.count == 500 && cut.truncated)
        check("branches: a limit that is not reached cuts nothing", shop().enumerateBranches(limit: 3).truncated == false && shop().enumerateBranches(limit: 2).truncated)
    }

    func checkSelection() {
        checkSelectedBranches()
    }

    func checkSelectedBranches() {
        let scenario = changed(shop()) { $0.selected = [declined, slow] }
        let picked = scenario.selectedBranches()
        check("selection: the selected branches that exist, in the order selected", picked.found.map(\.id) == [declined, slow] && picked.gone.isEmpty)
        let edited = changed(scenario) { $0.edges.removeAll { $0.from == "a1" } ; $0.nodes.removeAll { $0.id == "c1" } }
        check("selection: a branch an edit removed is reported as gone", edited.selectedBranches().found.map(\.id) == [slow] && edited.selectedBranches().gone == [declined])
        check("selection: ... and the scenario cannot run until it is dealt with", kinds(edited) == [.selectionGone])
        let gone = changed(shop()) { $0.selected = ["n1>zz"] }
        check("selection: a selected branch that does not exist is a problem", kinds(gone) == [.selectionGone])
    }

    func checkRunnability() {
        checkScenarioProblems()
    }

    func checkScenarioProblems() {
        check("problems: a duplicate step id", kinds(changed(shop()) { $0.nodes.append($0.nodes[0]) }).contains(.duplicateNode))
        check("problems: an id that is not a plain id", kinds(changed(shop()) { $0.nodes[0].id = "n 1" }).contains(.badID))
        check("problems: an id with the branch separator", !QAScenario.isValidID("a>b") && QAScenario.isValidID("step_1-a"))
        check("problems: no start", kinds(changed(shop()) { $0.start = nil }) == [.missingStart])
        check("problems: a start that is not a step", kinds(changed(shop()) { $0.start = "zz" }).contains(.missingStart))
        check("problems: a connection to an unknown step", kinds(changed(shop()) { $0.edges.append(QAEdge(from: "n5", to: "zz")) }) == [.unknownNode])
        check("problems: a step nothing leads to", kinds(changed(shop()) { $0.nodes.append(QANode(id: "lonely", kind: .action, title: "Lonely", actor: "buyer")) }) == [.unreachableNode])
        check("problems: a step with no title", kinds(changed(shop()) { $0.nodes[0].title = "  " }) == [.emptyTitle])
        check("problems: a check that does not say what must hold", kinds(changed(shop()) { $0.nodes[2].detail = "" }) == [.missingExpectation])
        check("problems: a step of an unknown actor", kinds(changed(shop()) { $0.nodes[0].actor = "ghost" }) == [.unknownActor])
        check("problems: a step with no actor when there are two", kinds(changed(shop()) { $0.nodes[0].actor = nil }) == [.ambiguousActor])
        check("problems: with one actor a step needs no name",
              kinds(changed(shop()) { $0.actors = [QAActor(id: "buyer", name: "Buyer")]; for i in $0.nodes.indices { $0.nodes[i].actor = nil } }).isEmpty)
        check("problems: no actor at all", kinds(changed(shop()) { $0.actors = []; for i in $0.nodes.indices { $0.nodes[i].actor = nil } }) == [.noActor])
        check("problems: two actors with one id", kinds(changed(shop()) { $0.actors.append($0.actors[0]) }).contains(.duplicateActor))
        check("problems: a condition that does not say how to establish it", kinds(changed(shop()) { $0.nodes[5].condition?.establish = "" }) == [.incompleteCondition])
        check("problems: a condition that does not say how to verify it", kinds(changed(shop()) { $0.nodes[5].condition?.verify = " " }) == [.incompleteCondition])
        check("problems: a network condition with no fault", kinds(changed(shop()) { $0.nodes[7].condition?.fault = nil }) == [.incompleteCondition])
        check("problems: a delay with no time", kinds(changed(shop()) { $0.nodes[7].condition?.fault?.milliseconds = 0 }) == [.incompleteCondition])
        check("problems: a status answer needs a real status", kinds(changed(shop()) { $0.nodes[7].condition?.fault = QAFault(urlPattern: "/api", mode: .status, status: 42) }) == [.incompleteCondition])
        check("problems: a network fault rejects an unknown HTTP method", kinds(changed(shop()) { $0.nodes[7].condition?.fault?.method = "SEND" }) == [.incompleteCondition])
        check("problems: a POST-only network fault is valid", kinds(changed(shop()) { $0.nodes[7].condition?.fault?.method = "POST" }).isEmpty)
        check("problems: no target", kinds(changed(shop()) { $0.targets = [] }) == [.noTarget])
        check("problems: a web target needs an http address", kinds(changed(shop()) { $0.targets[0].locations["shop"]?.url = "localhost:3000" }) == [.incompleteTarget] && kinds(changed(shop()) { $0.targets[0].locations["shop"]?.url = nil }) == [.incompleteTarget])
        check("problems: a web target may not be a file address", kinds(changed(shop()) { $0.targets[0].locations["shop"]?.url = "file:///etc/passwd" }) == [.incompleteTarget])
        check("problems: a web target may not use another protocol", kinds(changed(shop()) { $0.targets[0].locations["shop"]?.url = "ftp://shop.example.com" }) == [.incompleteTarget])
        let native = changed(shop()) { $0.appKind = .nativeMacOS; $0.targets = [QATarget(id: "app", kind: .local, name: "Notes", locations: ["shop": QALocation(application: QAApplication(bundleIdentifier: "com.example.Notes", name: "Notes"))])] }
        check("problems: a native scenario with an installed application has none", native.problems().isEmpty)
        check("problems: a native target needs an application", kinds(changed(native) { $0.targets[0].locations["shop"]?.application = nil }) == [.incompleteTarget])
        check("problems: a native target needs a bundle identifier", kinds(changed(native) { $0.targets[0].locations["shop"]?.application?.bundleIdentifier = "" }) == [.incompleteTarget])

        let loop = changed(shop()) { $0.edges.append(QAEdge(from: "n3", to: "n1")) }
        check("problems: a branch that loops back is reported", kinds(loop) == [.cycle])
        check("problems: ... and listing the branches of it still ends", loop.enumerateBranches().branches.map(\.id).contains(main))
        check("problems: the fixture reports each problem once per cause", changed(shop()) { $0.nodes[2].detail = "" }.problems().count == 1)
    }

    func checkScenarioFile() {
        checkScenarioFileHoldsNoSecret()
    }

    func checkScenarioFileHoldsNoSecret() {
        let json = String(data: (try? QAStore.encoder.encode(shop())) ?? Data(), encoding: .utf8) ?? ""
        check("scenario file: a login is a host and a user name, never a password", !json.lowercased().contains("password") && json.contains("buyer@example.com"))
        let back = try? QAStore.decoder.decode(QAScenario.self, from: Data(json.utf8))
        check("scenario file: JSON round trip keeps the scenario", back == shop())
        let legacyFault = try? QAStore.decoder.decode(QAFault.self, from: Data(#"{"urlPattern":"/messages","mode":"status","status":503}"#.utf8))
        check("scenario file: old network faults still affect every HTTP method", legacyFault?.method == nil && legacyFault?.status == 503)
        let postOnly = QAFault(urlPattern: "/messages", mode: .status, status: 503, method: "POST")
        let encodedFault = (try? QAStore.encoder.encode(postOnly)) ?? Data()
        check("scenario file: a method-specific fault survives saving and loading", (try? QAStore.decoder.decode(QAFault.self, from: encodedFault)) == postOnly)
    }
}
