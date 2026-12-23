import Foundation
import os
import XCTest
@testable import MarkView

extension QAScenarioHostTests {
    func checkGeneration() {
        let request = QAGenerationRequest(goal: "A buyer pays an order", appKind: .web,
                                          targets: [QATarget(id: "local", kind: .local, name: "Local", locations: ["app": QALocation(url: "http://localhost:8765")])], now: now)
        let result = QAGeneration.parse(answer(), request: request)
        checkGenerationReadsAnswer(request: request, result: result)
        checkGenerationMethodsAndIdentifiers(request: request, result: result)
        checkGenerationUnknownValues(request: request)
        checkGenerationMalformedAnswers(request: request)
        let duplicated = QAGeneration.parse(answer(edges: [["from": "n1", "to": "zz", "label": ""]]), request: request)
        checkGenerationUnrunnableAndTooLarge(duplicated: duplicated, request: request)
        checkGenerationPrompts(request: request, duplicated: duplicated)
        checkGenerationSchema()
    }

    func checkGenerationReadsAnswer(request: QAGenerationRequest, result: QAGenerationResult) {
        check("generation: a well-formed answer is a clean scenario", result.isClean && result.scenario.problems().isEmpty)
        check("generation: the title, steps, connections and actors are read",
              result.scenario.title == "Pay an order" && result.scenario.nodes.map(\.id) == ["n1", "n2", "f1", "c1"] && result.scenario.edges.count == 3 && result.scenario.actors.map(\.id) == ["buyer", "seller"])
        check("generation: the goal and the targets are the person's, not the AI's", result.scenario.goal == "A buyer pays an order" && result.scenario.targets == request.targets)
        check("generation: an empty label is no label, a label is kept", result.scenario.edges[0].label == nil && result.scenario.edges[1].label == "slow")
        check("generation: an empty actor means no actor and a data change is read", result.scenario.node("n1")?.changesData == QADataChange.yes && result.scenario.node("n1")?.actor == "buyer")
        check("generation: a network condition is read with its fault",
              result.scenario.node("f1")?.condition == QACondition(kind: .delay, establish: "Delay /api/pay", verify: "The delayed request was seen", fault: QAFault(urlPattern: "/api/pay", mode: .delay, status: nil, milliseconds: 5000)))
        check("generation: no condition kind means no condition", result.scenario.node("n1")?.condition == nil)
    }

    func checkGenerationMethodsAndIdentifiers(request: QAGenerationRequest, result: QAGenerationResult) {
        var methodAnswer = answer()
        var methodNodes = methodAnswer["nodes"] as! [[String: Any]]
        methodNodes[2]["faultMethod"] = "post"
        methodAnswer["nodes"] = methodNodes
        check("generation: a fault method is normalized and kept", QAGeneration.parse(methodAnswer, request: request).scenario.node("f1")?.condition?.fault?.method == "POST")
        check("generation: the scenario id comes from the title and is not one in use", result.scenario.id == "pay-an-order")
        check("generation: ... or is made unique", QAGeneration.parse(answer(), request: QAGenerationRequest(goal: "g", appKind: .web, existingIDs: ["pay-an-order"], now: now)).scenario.id == "pay-an-order-2")
        check("generation: a missing target is not the AI's to fix", QAGeneration.parse(answer(), request: QAGenerationRequest(goal: "g", appKind: .web, now: now)).isClean)
    }

    func checkGenerationUnknownValues(request: QAGenerationRequest) {
        let strange = QAGeneration.parse(answer(nodes: [["id": "n1", "kind": "teleport", "title": "x", "detail": "", "actor": "", "changesData": "no", "conditionKind": "", "conditionEstablish": "", "conditionVerify": "", "faultUrlPattern": "", "faultMode": "", "faultStatus": 0, "faultMilliseconds": 0]], edges: []), request: request)
        check("generation: a step of an unknown kind is reported and left out", strange.parseProblems.contains { $0.contains("teleport") } && strange.scenario.nodes.isEmpty)
        check("generation: ... and the scenario without it cannot run", !strange.isClean && strange.problems.contains { $0.kind == .missingStart })

        var badData = answer()
        var nodes = badData["nodes"] as! [[String: Any]]
        nodes[0]["changesData"] = "maybe"
        nodes[2]["faultMode"] = "explode"
        nodes[3]["conditionKind"] = "weather"
        badData["nodes"] = nodes
        let bad = QAGeneration.parse(badData, request: request)
        check("generation: a data change, a fault mode and a condition kind that are not known are each reported",
              bad.parseProblems.count == 3 && bad.parseProblems.contains { $0.contains("changesData") } && bad.parseProblems.contains { $0.contains("faultMode") } && bad.parseProblems.contains { $0.contains("weather") })
    }

    func checkGenerationMalformedAnswers(request: QAGenerationRequest) {
        check("generation: an answer that is not an object is reported", QAGeneration.parse("nonsense", request: request).parseProblems == ["The answer is not a scenario object.", "The scenario has no title."])
        check("generation: nothing at all is reported too", !QAGeneration.parse(nil, request: request).isClean)
        check("generation: a missing title falls back to the goal", QAGeneration.parse(answer(title: ""), request: request).scenario.title == "A buyer pays an order" && !QAGeneration.parse(answer(title: ""), request: request).isClean)
        check("generation: an actor id that is not plain is reported", QAGeneration.parse(answer(actors: [["id": "the buyer", "name": "B", "createTestAccount": false]]), request: request).parseProblems.contains { $0.contains("the buyer") })
    }

    func checkGenerationUnrunnableAndTooLarge(duplicated: QAGenerationResult, request: QAGenerationRequest) {
        check("generation: what makes the scenario unrunnable is listed with the reason", duplicated.problems.contains { $0.kind == .unknownNode } && duplicated.messages.contains { $0.contains("zz") })

        var many = (0..<(QAGeneration.maxNodes + 1)).map { i -> [String: Any] in
            ["id": "s\(i)", "kind": "action", "title": "t", "detail": "", "actor": "buyer", "changesData": "no", "conditionKind": "", "conditionEstablish": "", "conditionVerify": "",
             "faultUrlPattern": "", "faultMode": "", "faultStatus": 0, "faultMilliseconds": 0]
        }
        let big = QAGeneration.parse(answer(nodes: many, edges: []), request: request)
        check("generation: more steps than allowed are cut and reported", big.scenario.nodes.count == QAGeneration.maxNodes && big.parseProblems.contains { $0.contains("at most") })
        many.removeAll()
    }

    func checkGenerationPrompts(request: QAGenerationRequest, duplicated: QAGenerationResult) {
        let retry = QAGeneration.retryPrompt(base: "BASE", previous: "{\"title\":\"x\"}", result: duplicated)
        check("generation: a second try carries the request, the earlier answer and each problem", retry.hasPrefix("BASE") && retry.contains("{\"title\":\"x\"}") && retry.contains("- ") && retry.contains("zz"))
        check("generation: the prompt carries the goal and the targets", QAGeneration.prompt(request).contains("A buyer pays an order") && QAGeneration.prompt(request).contains("http://localhost:8765"))
        check("generation: the prompt names the users the person gave",
              QAGeneration.prompt(QAGenerationRequest(goal: "g", appKind: .web, actorNames: ["buyer", "seller"], now: now)).contains("buyer, seller"))
        check("generation: a web prompt allows network faults, a native one does not",
              QAGeneration.systemPrompt(.web).contains("networkFault") && !QAGeneration.systemPrompt(.nativeMacOS).contains("networkFault") && QAGeneration.systemPrompt(.nativeMacOS).contains("native macOS"))
    }

    func checkGenerationSchema() {
        let schema = QAGeneration.schema
        let props = schema["properties"] as? [String: Any] ?? [:]
        let nodeProps = ((props["nodes"] as? [String: Any])?["items"] as? [String: Any])?["properties"] as? [String: Any] ?? [:]
        check("generation: the schema is valid JSON with its parts", JSONSerialization.isValidJSONObject(schema) && Set(props.keys) == ["title", "summary", "baselineEstablish", "baselineVerify", "baselineManual", "actors", "start", "nodes", "edges"])
        check("generation: the schema offers the node kinds the model knows", ((nodeProps["kind"] as? [String: Any])?["enum"] as? [String]) == QANodeKind.allCases.map(\.rawValue))
        check("generation: ... and the condition kinds, or none", ((nodeProps["conditionKind"] as? [String: Any])?["enum"] as? [String]) == [""] + QAConditionKind.allCases.map(\.rawValue))
        check("generation: the schema has a property for each field the reader uses", Set(nodeProps.keys).isSuperset(of: ["id", "kind", "title", "detail", "actor", "changesData", "conditionKind", "conditionEstablish", "conditionVerify", "faultUrlPattern", "faultMode", "faultStatus", "faultMilliseconds"]))
    }

    func checkBaselineGeneration() {
        checkGeneratedBaseline()
    }

    func checkGeneratedBaseline() {
        let request = QAGenerationRequest(goal: "g", appKind: .web, apps: [QAApp(id: "app", name: "App")], now: now)
        var withBaseline = answer(title: "T")
        withBaseline["baselineEstablish"] = "POST /api/reset"
        withBaseline["baselineVerify"] = "GET /api/requests is empty"
        let parsed = QAGeneration.parse(withBaseline, request: request)
        check("generation: the baseline the AI wrote is kept", parsed.scenario.baseline == QACondition(kind: .state, establish: "POST /api/reset", verify: "GET /api/requests is empty"))
        check("generation: no baseline when it wrote none", QAGeneration.parse(answer(title: "T"), request: request).scenario.baseline == nil)
        var half = answer(title: "T")
        half["baselineEstablish"] = "POST /api/reset"
        check("generation: a baseline with no way to verify it is a problem to give back", QAGeneration.parse(half, request: request).problems.contains { $0.kind == .incompleteCondition && $0.subject == "baseline" })
        check("generation: the AI is told about the baseline", QAGeneration.systemPrompt(.web).contains("baselineEstablish"))
        var manualAnswer = answer(title: "T"); manualAnswer["baselineEstablish"] = "Restore the snapshot"; manualAnswer["baselineManual"] = true
        let manualParsed = QAGeneration.parse(manualAnswer, request: request)
        check("manual: the generator may say a baseline is the person's own, and then needs no way to verify it", manualParsed.scenario.baseline?.manual == true && manualParsed.problems.allSatisfy { $0.kind != .incompleteCondition })
        check("manual: and the generator is told what the pages can and cannot do", QAGeneration.systemPrompt(.web).contains("cannot restore a snapshot") && QAGeneration.systemPrompt(.web).contains("createTestAccount true starts with no account"))
    }

    func answer(nodes: [[String: Any]]? = nil, edges: [[String: Any]]? = nil, actors: [[String: Any]]? = nil, title: String = "Pay an order") -> [String: Any] {
        func node(_ id: String, _ kind: String, _ title: String, detail: String = "", actor: String = "buyer", changes: String = "no", condition: [String: Any] = [:]) -> [String: Any] {
            var item: [String: Any] = ["id": id, "kind": kind, "title": title, "detail": detail, "actor": actor, "changesData": changes, "conditionKind": "",
                                       "conditionEstablish": "", "conditionVerify": "", "faultUrlPattern": "", "faultMode": "", "faultStatus": 0, "faultMilliseconds": 0]
            for (key, value) in condition { item[key] = value }
            return item
        }
        return [
            "title": title, "start": "n1",
            "actors": actors ?? [["id": "buyer", "name": "Buyer", "createTestAccount": false], ["id": "seller", "name": "Seller", "createTestAccount": true]],
            "nodes": nodes ?? [
                node("n1", "action", "Pay", detail: "Pay the order", changes: "yes"),
                node("n2", "check", "Paid", detail: "The order shows as paid"),
                node("f1", "failure", "Slow payment", detail: "Payment is slow", condition: ["conditionKind": "delay", "conditionEstablish": "Delay /api/pay", "conditionVerify": "The delayed request was seen",
                                                                                       "faultUrlPattern": "/api/pay", "faultMode": "delay", "faultMilliseconds": 5000]),
                node("c1", "check", "Waiting shown", detail: "A waiting indicator is shown"),
            ],
            "edges": edges ?? [["from": "n1", "to": "n2", "label": ""], ["from": "n1", "to": "f1", "label": "slow"], ["from": "f1", "to": "c1", "label": ""]],
        ]
    }
}
