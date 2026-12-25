import XCTest
@testable import MarkViewCore

/// Audit: the assistant defines the layers from the code (REQ-013, REQ-014, REQ-015): the form of an answer, how proposed
/// layers fit the project's files, how they differ from the saved ones, and the edits a person makes before saving.
final class AuditLayersProposalTests: XCTestCase {
    // MARK: The answer

    private func problem(_ json: String) -> String? {
        if case .failure(let problem) = AuditLayersAnswer.read(Data(json.utf8)) { return problem.message }
        return nil
    }

    func testAWellFormedAnswerIsReadInFullAndInItsOrder() throws {
        let json = #"""
            {"note": "x", "layers": [
              {"name": "Domain", "paths": ["Core/**", "Core/**", "Invented/**", ""], "pure": true, "reason": "Rules only."},
              {"name": " UI ", "paths": ["App"], "pure": false, "reason": " Views. "}
            ]}
            """#
        let answer = try AuditLayersAnswer.read(Data(json.utf8)).get()
        XCTAssertEqual(answer.layers, [
            .init(layer: AuditLayer(name: "Domain", paths: ["Core/**", "Core/**", "Invented/**", ""], pure: true), reason: "Rules only."),
            .init(layer: AuditLayer(name: " UI ", paths: ["App"]), reason: " Views. "),
        ], "nothing is dropped, merged or trimmed")
        XCTAssertTrue(answer.rules.text().contains("reason"), "the rules file keeps why")
        XCTAssertNil(problem(#"{"layers": [{"name": "All", "paths": ["**"], "pure": false, "reason": "One."}]}"#), "one layer for everything is an answer")
    }

    func testAnAnswerWithABrokenFormIsRefusedWithTheReason() {
        func layer(_ fields: String) -> String {
            #"{"layers": [{"name": "Domain", "paths": ["Core"], "pure": true, "reason": "Rules."}, {\#(fields)}]}"#
        }
        let parsed = "the answer could not be parsed.", empty = "the answer contains no layers."
        for json in ["", "no JSON", "[1]", "\"text\"", #"{"layers": [{"name": "A""#] { XCTAssertEqual(problem(json), parsed, json) }
        for json in ["{}", #"{"layers": []}"#, #"{"layers": null}"#, #"{"layers": "none"}"#] { XCTAssertEqual(problem(json), empty, json) }

        let name = "the answer is malformed — layer 2 has no name."
        XCTAssertEqual(problem(layer(#""paths": ["a"], "pure": true, "reason": "r""#)), name)
        XCTAssertEqual(problem(layer(#""name": "  ", "paths": ["a"], "pure": true, "reason": "r""#)), name)
        XCTAssertEqual(problem(#"{"layers": [{"name": "A", "paths": ["a"], "pure": true, "reason": "r"}, 7]}"#), name)
        let paths = "the answer is malformed — the layer “UI” has no folder pattern."
        for value in ["", #", "paths": []"#, #", "paths": ["", " "]"#, #", "paths": "App""#, #", "paths": [1]"#] {
            XCTAssertEqual(problem(layer(#""name": "UI", "pure": true, "reason": "r"\#(value)"#)), paths, value)
        }
        let pure = "the answer is malformed — the layer “UI” does not say whether it is pure."
        for value in ["", #", "pure": null"#, #", "pure": "yes""#, #", "pure": 1"#] {
            XCTAssertEqual(problem(layer(#""name": "UI", "paths": ["a"], "reason": "r"\#(value)"#)), pure, value)
        }
        let reason = "the answer is malformed — the layer “UI” has no reason."
        for value in ["", #", "reason": " ""#, #", "reason": null"#] {
            XCTAssertEqual(problem(layer(#""name": "UI", "paths": ["a"], "pure": false\#(value)"#)), reason, value)
        }
    }

    // MARK: The rules file

    func testAFileThatDeclaresNoLayersIsAProjectWithoutLayers() throws {
        XCTAssertEqual(AuditRules.declared(in: nil), .none)
        XCTAssertEqual(AuditRules.declared(in: Data(#"{"about": "x", "layers": []}"#.utf8)), .none)
        let rules = AuditRules(layers: [AuditLayer(name: "All", paths: ["**"])])
        XCTAssertEqual(AuditRules.declared(in: Data(rules.text().utf8)), .layers(rules))
        for broken in ["", "{ not json", "{}", #"{"layers": [{"name": "A", "paths": []}]}"#] {
            guard case .unusable = AuditRules.declared(in: Data(broken.utf8)) else { return XCTFail("\(broken) is the person's file, not a missing one") }
        }

        let measured = try XCTUnwrap(CodeAudit.measure(path: "App/UI/View.swift", text: "struct Shown {}\n"))
        var run = AuditRun(date: Date(), git: .init(history: .unavailable(.notARepository)),
                           contents: .init(files: [measured.file], functions: [], types: [], skipped: [:]))
        run.checkLayers(rulesFile: Data(#"{"layers": []}"#.utf8), dependencies: AuditDependencies())
        XCTAssertNotNil(run.proposal, "the draft is offered as for a project without the file")
        XCTAssertNil(run.rulesProblem)
        XCTAssertNil(run.layers, "and nothing is checked")
    }

    // MARK: The fit

    private func sources(_ paths: [String]) -> [AuditFile] {
        paths.compactMap { CodeAudit.measure(path: $0, text: "struct A {}\n")?.file }
    }

    func testWarningsNameWhatDoesNotFitAndFollowTheEdits() {
        let files = sources(["App/UI/View.swift", "App/UI/Row.swift", "App/Core/Rule.swift", "Tools/run.swift", "AppTests/RuleTests.swift"])
        var draft = AuditLayersDraft(AuditRules(layers: [
            AuditLayer(name: "Domain", paths: ["App/Core/**", "Shared/**", "AppTests/**"]),
            AuditLayer(name: "UI", paths: ["App/UI", "App/Core/", "Pictures/**", "App/**"]),
        ]))
        var fit = AuditLayersFit(sources: files, projectFiles: files.map(\.path) + ["Pictures/logo.png"])
        fit.update(draft.rules)
        XCTAssertEqual(fit.counts, [1, 2])
        XCTAssertEqual(fit.unassigned, ["Tools/run.swift"])
        XCTAssertEqual(fit.warnings(for: draft.rules), [
            .matchesNoFile(pattern: "Shared/**", layer: "Domain"),
            .inSeveralLayers(pattern: "App/Core/", layers: ["UI", "Domain"]),
            .filesInNoLayer(1),
        ], "a folder of pictures and one of tests exist; App/** around App/UI is how the format says 'the rest of App'")
        XCTAssertFalse(fit.isCoarse)
        XCTAssertNil(draft.rules.problem, "no warning makes the layers unsaveable")

        // Each edit takes its warning away, and a new wrong folder brings one.
        let domain = draft.layers[0], ui = draft.layers[1]
        draft.removeFolder(domain.folders[1].id)
        draft.removeFolder(ui.folders[1].id)
        draft.add("Tools/**", to: domain.id)
        fit.update(draft.rules)
        XCTAssertEqual(fit.warnings(for: draft.rules), [])
        draft.add("Nowhere", to: ui.id)
        fit.update(draft.rules)
        XCTAssertEqual(fit.warnings(for: draft.rules), [.matchesNoFile(pattern: "Nowhere", layer: "UI")])
    }

    func testWarningsAreWorded() {
        XCTAssertEqual(AuditLayersWarning.matchesNoFile(pattern: "a", layer: "UI").text, "(UI) matches no file in the project.")
        XCTAssertEqual(AuditLayersWarning.inSeveralLayers(pattern: "a", layers: ["UI", "Domain"]).text, "is claimed by two layers: UI and Domain.")
        XCTAssertEqual(AuditLayersWarning.inSeveralLayers(pattern: "a", layers: ["A", "", "C"]).text, "is claimed by 3 layers: A, Unnamed layer and C.")
        XCTAssertEqual(AuditLayersWarning.filesInNoLayer(1).text, "1 source file is assigned to no layer; it is listed at the bottom.")
        XCTAssertEqual(AuditLayersWarning.filesInNoLayer(37).text, "37 source files are assigned to no layer; they are listed at the bottom.")
    }

    func testAnAnswerThatFitsBadlyIsStillAnAnswer() {
        let files = sources(["App/View.swift", "Core/Rule.swift", "Core/Price.swift"])
        var fit = AuditLayersFit(sources: files, projectFiles: [])
        let rules = AuditRules(layers: [AuditLayer(name: "UI", paths: ["App/**"]), AuditLayer(name: "Gone", paths: ["Gone/**"])])
        fit.update(rules)
        XCTAssertTrue(fit.isCoarse, "most files are in no layer")
        XCTAssertEqual(fit.warnings(for: rules), [.matchesNoFile(pattern: "Gone/**", layer: "Gone"), .filesInNoLayer(2)])
        XCTAssertNil(rules.problem)
    }

    // MARK: The difference

    private let saved = AuditRules(layers: [
        AuditLayer(name: "Domain", paths: ["Core/**", "Shared/**"], pure: true),
        AuditLayer(name: "Application", paths: ["Cockpit/**", "QA/**"]),
        AuditLayer(name: "Infrastructure", paths: ["Bridge/**", "AI/**", "tools/ci/**"]),
        AuditLayer(name: "UI", paths: ["Views/**", "Terminal/**"]),
    ])

    private func texts(_ difference: AuditLayersDifference) -> [String] { difference.summary.map(\.text) }

    func testAFreshProposalIsComparedLayerByLayer() {
        let difference = AuditLayersDifference(proposed: AuditRules(layers: [
            AuditLayer(name: "Core", paths: ["Core", "Shared/", "Editor/**"], pure: true),
            AuditLayer(name: "Application", paths: ["Cockpit/**", "QA/**"]),
            AuditLayer(name: "Infrastructure", paths: ["Bridge/**", "AI/**", "Terminal/**"]),
            AuditLayer(name: "UI", paths: ["Views/**"]),
            AuditLayer(name: "Tooling", paths: ["tools/ci/**", "tools/science/**"]),
        ]), saved: saved)
        let layers = difference.layers
        XCTAssertEqual(layers.map(\.saved), [0, 1, 2, 3, nil])
        XCTAssertEqual(layers[0].renamedFrom, "Domain", "it keeps most of the folders under another name")
        XCTAssertEqual(layers[0].folders, [.same, .same, .added], "the same folder spelled another way is the same folder")
        XCTAssertTrue(layers[1].isSame)
        XCTAssertEqual(layers[2].folders, [.same, .same, .moved(from: "UI")])
        XCTAssertEqual(layers[2].gone, [.init(pattern: "tools/ci/**", movedTo: "Tooling")])
        XCTAssertEqual(layers[3].gone, [.init(pattern: "Terminal/**", movedTo: "Infrastructure")])
        XCTAssertTrue(layers[4].isNew)
        XCTAssertEqual(layers.map { $0.remarks.map(\.text) }, [["renamed from Domain", "folders changed"], ["same as saved"], ["folders changed"],
                                                               ["folders changed"], ["new layer"]])
        XCTAssertEqual(layers[4].folders, [.moved(from: "Infrastructure"), .added])
        XCTAssertEqual(difference.removed, [])
        XCTAssertEqual(texts(difference), ["1 new layer", "1 renamed", "2 folders added", "2 folders moved"])
    }

    func testOrderPureRemovedLayersAndNoDifference() {
        XCTAssertEqual(texts(AuditLayersDifference(proposed: saved, saved: saved)), ["no differences"])
        XCTAssertTrue(AuditLayersDifference(proposed: saved, saved: saved).layers.allSatisfy(\.isSame))

        // UI goes to the bottom, Domain is no longer pure, Application is gone and one of its folders with it.
        var proposed = saved
        proposed.layers[0].pure = nil
        proposed.layers.remove(at: 1)
        proposed.layers[1].paths.append("QA/**")
        proposed.layers.insert(proposed.layers.removeLast(), at: 0)
        let difference = AuditLayersDifference(proposed: proposed, saved: saved)
        XCTAssertEqual(difference.layers.map(\.orderChanged), [true, false, false], "one layer moved, the others kept their order")
        XCTAssertEqual(difference.layers.map(\.pureChanged), [false, true, false])
        XCTAssertEqual(difference.removed, [.init(id: 1, name: "Application", folders: [
            .init(pattern: "Cockpit/**", movedTo: nil), .init(pattern: "QA/**", movedTo: "Infrastructure"),
        ])])
        XCTAssertEqual(texts(difference), ["1 layer removed", "order changed", "1 pure flag changed", "1 folder moved"])
    }

    func testAFolderIsMovedOnlyWhenItsLayerGaveItUpAndARenameNeedsHalfTheFolders() {
        var proposed = saved
        proposed.layers[1].paths.append("Core/**")
        proposed.layers[3] = AuditLayer(name: "Screens", paths: ["Views/**", "Pages/**", "Menus/**"])
        let difference = AuditLayersDifference(proposed: proposed, saved: saved)
        XCTAssertEqual(difference.layers[1].folders.last, .added, "Domain still has it: it is claimed twice, not moved")
        XCTAssertTrue(difference.layers[3].isNew, "one shared folder of four does not make it the same layer")
        XCTAssertEqual(difference.removed.map(\.name), ["UI"])

        proposed.layers[3] = AuditLayer(name: "Screens", paths: ["Views/**"])
        XCTAssertEqual(AuditLayersDifference(proposed: proposed, saved: saved).layers[3].renamedFrom, "UI", "one of its two folders is half")
        proposed.layers[3].paths = []
        XCTAssertTrue(AuditLayersDifference(proposed: proposed, saved: saved).layers[3].isNew, "an empty layer stands for none")

        proposed = saved
        proposed.layers[2].paths = ["Bridge/**", "AI/**", "Audit/**"]
        XCTAssertEqual(texts(AuditLayersDifference(proposed: proposed, saved: saved)),
                       ["1 folder added", "1 folder left out", "names, order and pure flags unchanged"])
    }

    // MARK: The draft

    func testEditsChangeTheDraftAndSavingKeepsTheReasons() {
        var draft = AuditLayersDraft(AuditLayersAnswer(layers: [
            .init(layer: AuditLayer(name: "Domain", paths: ["Core/**", "Core/**"], pure: true), reason: "Rules only."),
            .init(layer: AuditLayer(name: "UI", paths: ["Views/**"]), reason: "Views."),
        ]))
        XCTAssertEqual(draft.layers.map(\.reason), ["Rules only.", "Views."])
        XCTAssertEqual(draft.layers[0].paths, ["Core/**", "Core/**"], "a folder named twice is shown twice")
        let domain = draft.layers[0].id, ui = draft.layers[1].id
        draft.removeFolder(draft.layers[0].folders[1].id)
        XCTAssertEqual(draft.layers[0].paths, ["Core/**"], "one of two equal rows is removed, not both")
        draft.layers[0].name = " Core "
        draft.layers[0].pure = false
        draft.moveLayer(domain, by: 1)
        draft.moveLayer(domain, by: 1)
        draft.add(" Tools/** ", to: ui)
        draft.add("Tools/**", to: ui)
        draft.add("  ", to: ui)
        draft.moveFolder(draft.layers[0].folders[0], to: domain)
        draft.addLayer()
        XCTAssertNil(draft.layers[2].reason)
        XCTAssertNotNil(draft.rules.problem, "a layer without a name is not saved")
        draft.removeLayer(draft.layers[2].id)
        XCTAssertEqual(draft.rules.layers, [AuditLayer(name: "UI", paths: ["Tools/**"], reason: "Views."),
                                            AuditLayer(name: "Core", paths: ["Core/**", "Views/**"], reason: "Rules only.")])
        XCTAssertTrue(draft.rules.text().contains("Rules only."))
    }

    func testWhatAProposalLeftOutCanBeKept() {
        // UI is gone, one of its folders went to Infrastructure.
        var proposed = saved
        proposed.layers.removeLast()
        proposed.layers[2].paths.append("Terminal/**")
        var draft = AuditLayersDraft(proposed)
        draft.keepLayer(3, of: saved)
        XCTAssertEqual(draft.rules, saved, "the layer is back in its place with the folders it had")

        proposed = saved
        proposed.layers.removeFirst()
        draft = AuditLayersDraft(proposed)
        draft.keepLayer(0, of: saved)
        XCTAssertEqual(draft.rules, saved, "the innermost layer comes back at the bottom")

        proposed = saved
        proposed.layers[0].paths.append("AI/**")
        proposed.layers[2].paths.remove(at: 1)
        draft = AuditLayersDraft(proposed)
        draft.keep("AI/**", in: draft.layers[2].id)
        XCTAssertEqual(Set(draft.rules.layers[2].paths), Set(saved.layers[2].paths))
        XCTAssertEqual(draft.rules.layers[0], saved.layers[0])
    }
}
