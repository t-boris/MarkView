import Foundation
import os
import XCTest
@testable import MarkView

extension QAScenarioHostTests {
    func checkApplications() {
        let scenario = platform()
        checkMultipleApps(scenario: scenario)
        checkAppProblems(scenario: scenario)
        checkNativeApps(scenario: scenario)
        checkReviewProfiles(scenario: scenario)
    }

    func checkMultipleApps(scenario: QAScenario) {
        check("apps: three applications and five players make a scenario with no problems", scenario.problems().isEmpty && scenario.apps.count == 3 && scenario.actors.count == 5)
        check("apps: a step happens in its actor's application", scenario.appID(of: scenario.node("n1")!) == "shop" && scenario.appID(of: scenario.node("n4")!) == "backoffice")
        check("apps: a step may name another application than its actor's", scenario.appID(of: scenario.node("n5")!) == "shop")
        check("apps: the applications of a branch, in order of first appearance", scenario.apps(in: QABranch(nodes: ["n1", "n2", "n3", "n4", "n5"])) == ["shop", "backoffice"] && scenario.apps(in: QABranch(nodes: ["n1", "a1", "c1"])) == ["shop"])
        check("apps: with one application no step needs to name it", shop().nodes.allSatisfy { shop().appID(of: $0) == "shop" })
        check("apps: a step added after a seller's step is the seller's, in the seller's application",
              { var copy = scenario; let id = copy.addNode(.action, title: "Ship", after: "n4")!; return copy.appID(of: copy.node(id)!) == "backoffice" }())
        check("apps: the round trip keeps them", (try? QAStore.decoder.decode(QAScenario.self, from: QAStore.encoder.encode(scenario))) == scenario)
    }

    func checkAppProblems(scenario: QAScenario) {
        check("apps: a player who does not say which application they use is a problem when there are several", kinds(changed(scenario) { $0.actors[0].app = nil }) == [.ambiguousApp])
        check("apps: ... named once, for the player, not for each step", changed(scenario) { $0.actors[0].app = nil }.problems().count == 1)
        check("apps: ... but not for a player with no step of their own", kinds(changed(scenario) { $0.actors[0].app = nil; $0.nodes.removeAll { $0.actor == "buyer" }; $0.edges = []; $0.start = "n4" }).contains(.ambiguousApp) == false)
        check("apps: a player of an unknown application", kinds(changed(scenario) { $0.actors[1].app = "ghost" }) == [.unknownApp])
        check("apps: a step in an unknown application", kinds(changed(scenario) { $0.nodes[4].app = "ghost" }) == [.unknownApp])
        check("apps: two applications with one id", kinds(changed(scenario) { $0.apps.append($0.apps[0]) }) == [.duplicateApp])
        check("apps: an application id that is not plain", kinds(changed(scenario) { $0.apps[2].id = "partner portal"; $0.actors[3].app = "partner portal"; $0.targets[0].locations["partner portal"] = $0.targets[0].locations["partner"] }) == [.badID])
        check("apps: no application at all", kinds(changed(shop()) { $0.apps = [] }).contains(.noApp))
        check("apps: an environment that does not say where an application runs", kinds(changed(scenario) { $0.targets[0].locations["partner"] = nil }) == [.incompleteTarget])
        check("apps: ... and which application it is", changed(scenario) { $0.targets[0].locations["partner"] = nil }.problems().first?.message.contains("Partner portal") == true)
        check("apps: an address of the wrong kind in one of them", kinds(changed(scenario) { $0.targets[0].locations["backoffice"]?.url = "ftp://admin.example.com" }) == [.incompleteTarget])
        check("apps: a place for an application that is not listed is ignored", changed(scenario) { $0.targets[0].locations["old"] = QALocation(url: "http://old") }.problems().isEmpty)
    }

    func checkNativeApps(scenario: QAScenario) {
        let nativeSet = changed(scenario) {
            $0.appKind = .nativeMacOS
            $0.targets = [QATarget(id: "mac", kind: .local, name: "Mac", locations: ["shop": QALocation(application: QAApplication(bundleIdentifier: "com.example.Shop", name: "Shop")),
                                                                                  "backoffice": QALocation(application: QAApplication(bundleIdentifier: "com.example.Admin", name: "Admin")),
                                                                                  "partner": QALocation(application: QAApplication(bundleIdentifier: "com.example.Partner", name: "Partner"))])]
        }
        check("apps: native applications are located by installed application, one per application", nativeSet.problems().isEmpty && kinds(changed(nativeSet) { $0.targets[0].locations["partner"]?.application = nil }) == [.incompleteTarget])
    }

    func checkReviewProfiles(scenario: QAScenario) {
        check("profiles: a user-facing application is reviewed for looks, readiness and attention",
              QAReviewProfile.userFacing.presetRequirements.contains("Attractive") && QAReviewProfile.userFacing.presetRequirements.contains("Production-ready") && QAReviewProfile.userFacing.presetRequirements.contains("Holds attention"))
        check("profiles: an administration application is reviewed for speed, economy and automation",
              QAReviewProfile.administration.presetRequirements.contains("Fast") && QAReviewProfile.administration.presetRequirements.contains("Optimal") && QAReviewProfile.administration.presetRequirements.contains("Ready for automation"))
        check("profiles: the presets differ and a custom application starts empty", QAReviewProfile.userFacing.presetRequirements != QAReviewProfile.administration.presetRequirements && QAReviewProfile.custom.presetRequirements.isEmpty)
        check("profiles: an application with no text of its own is reviewed against its profile", scenario.app("shop")?.effectiveRequirements == QAReviewProfile.userFacing.presetRequirements && scenario.app("backoffice")?.effectiveRequirements == QAReviewProfile.administration.presetRequirements)
        check("profiles: the person's text replaces the preset", scenario.app("partner")?.effectiveRequirements == "Partners see only their own orders." && QAApp(id: "x", name: "X", profile: .administration, requirements: "  Mine  ").effectiveRequirements == "Mine")
        check("profiles: speed is measured and automation readiness collected for an administration application only",
              QAReviewProfile.allCases.filter(\.measuresSpeed) == [.administration] && QAReviewProfile.allCases.filter(\.assessesAutomation) == [.administration])
    }

    func checkApplicationGeneration() {
        let apps = platform().apps
        let request = QAGenerationRequest(goal: "An order travels from the shop to the partner", appKind: .web, apps: apps, targets: platform().targets, now: now)
        checkPromptListsApps(request: request)
        checkGenerationKeepsApps(request: request, apps: apps)
        checkGenerationAppSchema(request: request)
    }

    func checkPromptListsApps(request: QAGenerationRequest) {
        let prompt = QAGeneration.prompt(request)
        check("generation: the prompt lists each application with what it is judged as", prompt.contains("shop: Shop [user-facing]") && prompt.contains("backoffice: Back office [administration]") && prompt.contains("partner: Partner portal [custom]"))
        check("generation: ... and where each runs in each environment", prompt.contains("shop at http://localhost:3000; backoffice at http://localhost:3001; partner at http://localhost:3002"))
        check("generation: the system prompt tells the AI to bind players to applications", QAGeneration.systemPrompt(.web).contains("`app`"))
    }

    func checkGenerationKeepsApps(request: QAGenerationRequest, apps: [QAApp]) {
        let result = QAGeneration.parse(multi(), request: request)
        check("generation: players and steps keep the applications the AI gave them", result.isClean && result.scenario.actors.map(\.app) == ["shop", "backoffice", "partner"] && result.scenario.node("n4")?.app == "shop")
        check("generation: the applications are the person's, not the AI's", result.scenario.apps == apps)
        check("generation: with none named there is one application", QAGeneration.parse(multi(), request: QAGenerationRequest(goal: "g", appKind: .web, now: now)).scenario.apps == [QAApp(id: "app", name: "Application")])
        let wrong = QAGeneration.parse(multi(actors: [["id": "buyer", "name": "Buyer", "app": "kiosk", "createTestAccount": false]], nodes: [node("n1", "action", "buyer")]), request: request)
        check("generation: an application the AI invented is a problem to give back", wrong.problems.contains { $0.kind == .unknownApp } && wrong.messages.contains { $0.contains("kiosk") })
        let silent = QAGeneration.parse(multi(actors: [["id": "buyer", "name": "Buyer", "app": "", "createTestAccount": false]], nodes: [node("n1", "action", "buyer")]), request: request)
        check("generation: a player with no application among several is a problem to give back", silent.problems.contains { $0.kind == .ambiguousApp })
    }

    func checkGenerationAppSchema(request: QAGenerationRequest) {
        let schemaProps = QAGeneration.schema["properties"] as? [String: Any] ?? [:]
        let actorProps = ((schemaProps["actors"] as? [String: Any])?["items"] as? [String: Any])?["properties"] as? [String: Any] ?? [:]
        let nodeProps = ((schemaProps["nodes"] as? [String: Any])?["items"] as? [String: Any])?["properties"] as? [String: Any] ?? [:]
        check("generation: the schema has an application for a player and for a step", actorProps["app"] != nil && nodeProps["app"] != nil)
        let eleven = (0..<(QAGeneration.maxActors + 1)).map { ["id": "p\($0)", "name": "P", "app": "shop", "createTestAccount": false] as [String: Any] }
        check("generation: more players than allowed are cut and reported", QAGeneration.parse(multi(actors: eleven, nodes: [node("n1", "action", "p0")]), request: request).parseProblems.contains { $0.contains("at most") })
    }

    func platform() -> QAScenario {
        var scenario = shop()
        scenario.id = "platform"
        scenario.apps = [
            QAApp(id: "shop", name: "Shop", profile: .userFacing),
            QAApp(id: "backoffice", name: "Back office", profile: .administration),
            QAApp(id: "partner", name: "Partner portal", profile: .custom, requirements: "Partners see only their own orders."),
        ]
        scenario.actors = [
            QAActor(id: "buyer", name: "Buyer", app: "shop"),
            QAActor(id: "seller", name: "Seller", app: "backoffice"),
            QAActor(id: "admin", name: "Admin", app: "backoffice"),
            QAActor(id: "courier", name: "Courier", app: "partner"),
            QAActor(id: "support", name: "Support", app: "backoffice"),
        ]
        scenario.targets = [QATarget(id: "local", kind: .local, name: "Local", locations: [
            "shop": QALocation(url: "http://localhost:3000"), "backoffice": QALocation(url: "http://localhost:3001"), "partner": QALocation(url: "http://localhost:3002"),
        ])]
        scenario.nodes[4].app = "shop"   // n5: the seller checks the order in the shop, not in their own application
        return scenario
    }

    func node(_ id: String, _ kind: String, _ actor: String, app: String = "", detail: String = "d") -> [String: Any] {
        ["id": id, "kind": kind, "title": id, "detail": detail, "actor": actor, "app": app, "changesData": "no", "conditionKind": "", "conditionEstablish": "", "conditionVerify": "",
         "faultUrlPattern": "", "faultMode": "", "faultStatus": 0, "faultMilliseconds": 0]
    }

    func multi(actors: [[String: Any]]? = nil, nodes: [[String: Any]]? = nil) -> [String: Any] {
        ["title": "Order travels", "start": "n1",
         "actors": actors ?? [["id": "buyer", "name": "Buyer", "app": "shop", "createTestAccount": false], ["id": "seller", "name": "Seller", "app": "backoffice", "createTestAccount": false],
                              ["id": "courier", "name": "Courier", "app": "partner", "createTestAccount": false]],
         "nodes": nodes ?? [node("n1", "action", "buyer"), node("n2", "action", "seller"), node("n3", "check", "courier"), node("n4", "check", "seller", app: "shop")],
         "edges": [["from": "n1", "to": "n2", "label": ""], ["from": "n2", "to": "n3", "label": ""], ["from": "n3", "to": "n4", "label": ""]]]
    }
}
