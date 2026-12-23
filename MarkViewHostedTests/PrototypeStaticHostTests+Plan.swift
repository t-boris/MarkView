import Foundation
import JavaScriptCore
import XCTest
import MarkViewCore
@testable import MarkView

@MainActor extension PrototypeStaticHostTests {
    func checkPlanAndPrompts() throws {
        let object = planObject([planScreen("workspace", hosts: ["option-desk", "ghost", "workspace", "option-desk", "Order Book"]),
                                 planScreen("option-desk", embedded: true), planScreen("order-book", embedded: true)],
                                styles: ["src/theme/variables.css", " ", "src/theme/variables.css", "  src/topbar.css  "])
        let plan = try codePlan(object)
        checkPlanStylesAndHosts(plan: plan)
        try checkPlanThemes(object: object, plan: plan)
        try checkPlanModesAndLimits(object: object)
        checkSchemaAndPrompts()
        print("PrototypeStylesTests hosted checks: \(checks)")
        XCTAssertEqual(failures, 0)
    }

    func checkPlanStylesAndHosts(plan: PrototypePlan) {
        check(plan.styles == ["src/theme/variables.css", "src/topbar.css"], "styles are trimmed, de-duplicated and kept in order: \(plan.styles)")
        check(plan.screens.map(\.embedded) == [false, true, true], "embedded flags are kept in code mode")
        check(plan.screens[0].hosts == ["option-desk", "order-book"], "a host keeps real widget ids only, once, never itself: \(plan.screens[0].hosts)")
        check(plan.json.contains("\"styles\"") && plan.json.contains("\"embedded\" : true") && plan.json.contains("\"hosts\""), "the writers see styles, embedded and hosts in the plan")
    }

    func checkPlanThemes(object: [String: Any], plan: PrototypePlan) throws {
        // The themes the planner read from the original (themes feature, REQ-001).
        var themed = object
        themed["themes"] = ["dark", " midnight ", "dark", "", "tastytrade"]
        themed["defaultTheme"] = "  tastytrade "
        let themedPlan = try codePlan(themed)
        check(themedPlan.themes == ["dark", "midnight", "tastytrade"] && themedPlan.defaultTheme == "tastytrade",
              "theme ids are trimmed and de-duplicated, the default is trimmed: \(themedPlan.themes) \(themedPlan.defaultTheme)")
        check(themedPlan.json.contains("\"defaultTheme\" : \"tastytrade\""), "the writers see the themes in the plan")
        let themedRequirements = try PrototypePlan(structured: themed, mode: .requirements)
        check(themedRequirements.themes.isEmpty && themedRequirements.defaultTheme.isEmpty, "requirements mode ignores themes")
        check(plan.themes.isEmpty && plan.defaultTheme.isEmpty, "a plan without the fields has no themes")
        let props = PrototypeSchemas.planSchema["properties"] as? [String: Any] ?? [:]
        check(props["themes"] != nil && props["defaultTheme"] != nil, "the plan schema has themes and defaultTheme (required: the strict schema test above)")
    }

    func checkPlanModesAndLimits(object: [String: Any]) throws {
        let requirements = try PrototypePlan(structured: object, mode: .requirements)
        check(requirements.styles.isEmpty && requirements.screens.allSatisfy { !$0.embedded && $0.hosts.isEmpty }, "requirements mode ignores styles, widgets and hosts")

        let many = planObject((0..<45).map { planScreen("s\($0)") }, styles: [])
        let code = try PrototypePlan(structured: many, mode: .code)
        check(code.screens.count == 40 && code.gaps.contains { $0.contains("only the first 40 are built") }, "code mode allows 40 screens and says what was cut")
        let req = try PrototypePlan(structured: many, mode: .requirements)
        check(req.screens.count == 10 && req.gaps.contains { $0.contains("only the first 10 are built") }, "requirements mode still stops at 10")
    }

    func checkSchemaAndPrompts() {
        // MARK: - Schema and prompts

        let schema = PrototypeSchemas.planSchema
        let top = schema["properties"] as? [String: Any] ?? [:]
        let required = Set(schema["required"] as? [String] ?? [])
        check(Set(top.keys) == required && required.contains("styles"), "every top-level property is required (strict schema), including styles")
        let items = ((top["screens"] as? [String: Any])?["items"] as? [String: Any]) ?? [:]
        let itemProperties = items["properties"] as? [String: Any] ?? [:]
        check(Set(itemProperties.keys) == Set(items["required"] as? [String] ?? []) && itemProperties["embedded"] != nil && itemProperties["hosts"] != nil,
              "every screen property is required, including embedded and hosts")

        check(PrototypePrompts.originalStylesNote([]) == "", "no copied styles, no note")
        let note = PrototypePrompts.originalStylesNote(["src/theme/variables.css", "src/topbar.css"])
        check(note.contains("already copied into the prototype unchanged") && note.contains("src/theme/variables.css, src/topbar.css")
              && note.contains("class names"), "the note names the copied files and asks for the original class names")
        let foundation = PrototypePrompts.foundationPrompt(plan: "{}", failure: nil, mode: .code, originalStyles: ["a.css"])
        check(foundation.contains("already copied into the prototype unchanged"), "the code foundation prompt carries the note")
        check(!PrototypePrompts.foundationPrompt(plan: "{}", failure: nil, mode: .requirements, originalStyles: ["a.css"]).contains("already copied"),
              "requirements mode never does")
        let widget = PrototypeAI.PlannedScreen(id: "w", name: "W", route: "/widgets/w", purpose: "", evidence: ["src/w.tsx"], components: [], embedded: true)
        let screenPrompt = PrototypePrompts.screenPrompt(plan: "{}", screen: widget, foundation: [], failure: nil,
                                                         options: .init(mode: .code, originalStyles: ["a.css"]))
        check(screenPrompt.contains("already copied into the prototype unchanged") && screenPrompt.contains("- src/w.tsx"), "the code screen prompt carries the note and the evidence")
        let system = PrototypePrompts.codePlanSystem(language: "")
        for phrase in ["`styles`", "`themes`", "`defaultTheme`", "at most 40", "`embedded` true", "`hosts` lists", "Never merge several widgets or modals into one entry",
                       "never plan one you have not read", "more than one front end", "name the other front end in `gaps`", "the route `/modals/<id>`",
                       "Put small confirmation and alert dialogs inside the screen"] {
            check(system.contains(phrase), "code plan system says: \(phrase)")
        }
    }

    func planScreen(_ id: String, embedded: Bool = false, hosts: [String] = [], components: [String] = []) -> [String: Any] {
        ["id": id, "name": id.capitalized, "route": "/" + id, "purpose": "p", "data": [], "actions": [], "states": [], "rules": [],
         "requirements": [], "evidence": ["src/\(id).tsx"], "components": components, "embedded": embedded, "hosts": hosts]
    }
    func planObject(_ screens: [[String: Any]], styles: [String]) -> [String: Any] {
        ["title": "T", "summary": "s", "assumptions": [], "gaps": ["g"], "roles": [], "entities": [], "screens": screens, "styles": styles]
    }

    func codePlan(_ object: [String: Any]) throws -> PrototypePlan { try PrototypePlan(structured: object, mode: .code) }
}
