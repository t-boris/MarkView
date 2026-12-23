import CryptoKit
import Foundation
import XCTest
import MarkViewCore
@testable import MarkView

@MainActor extension PrototypeFilesHostTests {
    func checkCodeModePlans() throws {
        checkPlanSchema()
        let answer: [String: Any] = ["title": "Shop", "summary": "s", "assumptions": [], "gaps": ["Checkout posts to /api/orders (src/checkout.js).", "  "],
            "screens": [["id": "cart", "name": "Cart", "route": "/cart", "purpose": "p", "evidence": ["src/Cart.vue", " src/cart.css ", ""]],
                        ["id": "home", "name": "Home", "route": "/", "purpose": "p"]]]
        try checkCodePlanGaps(answer: answer)
        try checkRequirementsPlanGaps(answer: answer)
        checkCodePlanPrompt()
        checkCodeScreenPrompts()
        checkCodeReviseSpecAndReadme()
        checkCodeModeProgress()
    }

    func checkPlanSchema() {
        let props = PrototypeSchemas.planSchema["properties"] as? [String: Any] ?? [:]
        let screenItem = (props["screens"] as? [String: Any])?["items"] as? [String: Any] ?? [:]
        let screenProps = screenItem["properties"] as? [String: Any] ?? [:]
        check(props["gaps"] != nil && (PrototypeSchemas.planSchema["required"] as? [String] ?? []).contains("gaps"), "plan schema has gaps")
        check(screenProps["evidence"] != nil && (screenItem["required"] as? [String] ?? []).contains("evidence"), "plan schema has evidence per screen")
        check(props["assumptions"] != nil && screenProps["requirements"] != nil, "plan schema keeps the old keys")
        // The code-mode fields tell the planner of requirements mode to leave them empty.
        for (name, field) in [("gaps", props["gaps"]), ("evidence", screenProps["evidence"]), ("components", screenProps["components"])] {
            let description = (field as? [String: Any])?["description"] as? String ?? ""
            check(description.contains("empty unless reconstructing existing code"), "plan schema describes \(name) as empty outside code mode: \(description)")
        }
        check(((props["assumptions"] as? [String: Any])?["description"]) == nil, "the other list fields carry no description")

        // The plan carries gaps and evidence in code mode; a plan cut at the cap records the dropped screens as a gap in any mode.
    }

    func checkCodePlanGaps(answer: [String: Any]) throws {
        let plan = try PrototypePlan(structured: answer, mode: .code)
        check(plan.gaps == ["Checkout posts to /api/orders (src/checkout.js)."], "plan keeps the non-empty gaps")
        check(plan.screens[0].evidence == ["src/Cart.vue", "src/cart.css"] && plan.screens[1].evidence.isEmpty, "plan keeps trimmed evidence per screen")
        // JSONSerialization writes "/" as "\/", so look for the words.
        check(plan.json.contains("Cart.vue") && plan.json.contains("\"evidence\"") && plan.json.contains("\"gaps\"") && plan.json.contains("orders"),
              "plan json carries evidence and gaps for the later runs")
        let old = try PrototypePlan(structured: ["screens": [["id": "a", "name": "A"]]], mode: .code)
        check(old.gaps.isEmpty, "a plan without gaps has none")
    }

    func checkRequirementsPlanGaps(answer: [String: Any]) throws {
        // Requirements mode: the schema makes the planner fill `gaps` anyway; nothing of it may surface as a known gap.
        let designed = try PrototypePlan(structured: answer)
        check(designed.gaps.isEmpty && designed.screens.count == 2, "requirements mode drops the planner's gaps")
        check(!designed.json.contains("orders") && designed.json.contains("\"gaps\""), "the requirements-mode plan json keeps the key for the writers, without the text")
        var tooMany = answer
        tooMany["screens"] = (1...11).map { ["id": "s\($0)", "name": "Screen \($0)"] as [String: Any] }
        let cutDesigned = try PrototypePlan(structured: tooMany)
        check(cutDesigned.gaps.count == 1 && cutDesigned.gaps[0].contains("11 screens"), "requirements mode keeps the screen-cap gap only: \(cutDesigned.gaps)")
        let many: [String: Any] = ["screens": (1...12).map { ["id": "s\($0)", "name": "Screen \($0)"] as [String: Any] }]
        let cut = try PrototypePlan(structured: many)
        check(cut.screens.count == 10 && cut.gaps.count == 1 && cut.gaps[0].contains("12 screens") && cut.gaps[0].contains("Screen 11, Screen 12"),
              "a plan past the cap records the dropped screens as a gap")

        // Code mode: the planner is told that the code is the reference and what it must return.
    }

    func checkCodePlanPrompt() {
        let system = PrototypePrompts.codePlanSystem(language: " Answer in German.")
        for phrase in ["reconstructs an EXISTING web interface", "`evidence`", "`gaps`", "`ipcRenderer`", "at most 40",
                       "Every screen maps to a real route", "do not add screens, controls or features the code does not have", "Answer in German."] {
            check(system.contains(phrase), "code plan system says: \(phrase)")
        }
        let inventory = PrototypeFiles.Inventory(entries: [.init(path: "web/src/App.tsx", bytes: 1200), .init(path: "web/src/app.css", bytes: 300)], omitted: 7)
        let scope = PrototypeAI.CodeScope(apps: [.init(path: "web", label: "web", isElectron: false),
                                                 .init(path: "apps/desktop", label: "desktop", isElectron: true)])
        let prompt = PrototypePrompts.codePlanPrompt(brief: "", sources: ["web/src", "web/index.html"], scope: scope, inventory: inventory)
        for phrase in ["Reconstruct the existing web interface", "- web/src\n", "- web/index.html\n", "read them with your tools",
                       "Web applications detected", "- web (web) — web application",
                       "- apps/desktop (desktop) — Electron renderer: only the browser part is in scope; `window.electron`/`ipcRenderer` calls must be simulated and listed as gaps",
                       "Web-interface files in the scope (2 listed", "web/src/ (2 files, 1 KB)", "- App.tsx (1200 bytes)", "+7 more files not listed",
                       "A faithful reconstruction of everything the sources implement."] {
            check(prompt.contains(phrase), "code plan prompt says: \(phrase)")
        }
        check(!prompt.contains("requirement"), "code plan prompt never calls the sources requirements")
        let whole = PrototypePrompts.codePlanPrompt(brief: "Only the cart", sources: [], scope: PrototypeAI.CodeScope(), inventory: PrototypeFiles.Inventory())
        check(whole.contains("the whole project folder: find the web interface in it yourself") && !whole.contains("Web applications detected")
              && whole.contains("No web-interface files") && whole.hasSuffix("Only the cart"), "code plan prompt: whole project, no hints, empty inventory, brief")
    }

    func checkCodeScreenPrompts() {
        // The foundation and each screen are pointed at the original sources.
        let foundation = PrototypePrompts.foundationPrompt(plan: "{plan}", failure: nil, mode: .code)
        check(foundation.hasPrefix("The plan of the prototype:\n{plan}") && foundation.contains("reproduce the original design tokens"),
              "code-mode foundation prompt keeps the plan and asks for the original tokens")
        let screen = PrototypeAI.PlannedScreen(id: "cart", name: "Cart", route: "/cart", purpose: "p", evidence: ["web/src/Cart.vue", "web/src/cart.css"])
        let screenPrompt = PrototypePrompts.screenPrompt(plan: "{plan}", screen: screen, foundation: [], failure: "bad", options: .init(mode: .code))
        check(screenPrompt.contains("- web/src/Cart.vue\n- web/src/cart.css\n") && screenPrompt.contains("CSS tokens")
              && screenPrompt.contains("no network request") && screenPrompt.hasSuffix("Your previous answer was not usable:\nbad"),
              "code-mode screen prompt lists the evidence and keeps the standalone rule and the failure")
        let noEvidence = PrototypePrompts.screenPrompt(plan: "{plan}", screen: PrototypeAI.PlannedScreen(id: "a", name: "A", route: "/a", purpose: ""),
                                                  foundation: [], failure: nil, options: .init(mode: .code))
        check(noEvidence.contains("find its source files with your tools"), "code-mode screen prompt without evidence asks the writer to find the sources")
    }

    func checkCodeReviseSpecAndReadme() {
        // Revisions name the sources instead of the project's documents.
        let revise = PrototypePrompts.revisePrompt(.init(instruction: "Bigger button"), of: .init(siteRelative: "site", mode: .code, sources: ["web/src"]))
        check(revise.contains("reconstruction of the existing interface implemented in the project's source code in `web/src`")
              && !revise.contains("requirements come from the project's documents") && revise.hasSuffix("Reviewer's request:\nBigger button"),
              "code-mode revise prompt names the sources")
        check(PrototypePrompts.revisePrompt(.init(instruction: "x"), of: .init(siteRelative: "site", mode: .code))
                .contains("implemented in the project's own source code;"), "code-mode revise prompt without sources names the project")

        // The specification and the README disclose the reconstruction and its gaps.
        var m = PrototypeFiles.Manifest(title: "Shop", slug: "shop", brief: "", sources: ["web/src"], mode: .code,
                                        gaps: ["Checkout posts to /api/orders; the prototype confirms locally."])
        m.version = 1
        let spec = PrototypePrompts.specPrompt(manifest: m, siteRelative: "site", language: "")
        for phrase in ["reconstruction of the existing interface implemented in these sources", "- web/src", "Source traceability",
                       "Reconstruction: sources, evidence, known gaps", "do not present it as verified reproduction",
                       "Known gaps recorded at the first build:\n- Checkout posts to /api/orders; the prototype confirms locally."] {
            check(spec.contains(phrase), "code-mode spec prompt says: \(phrase)")
        }
        check(!spec.contains("Requirements traceability"), "code-mode spec prompt traces to sources, not requirements")
        check(PrototypePrompts.codeSpecSystem.contains("never present simulated behaviour as a verified reproduction"), "code-mode spec system forbids fake verification")
        let readme = PrototypeExport.readme(manifest: m)
        check(readme.contains("reconstruction of the project's existing web interface in `web/src`") && readme.contains("Known reconstruction gaps")
              && readme.contains("- Checkout posts to /api/orders; the prototype confirms locally.\n"), "code-mode README discloses the reconstruction and its gaps")
        m.gaps = []
        check(PrototypeExport.readme(manifest: m).contains("No reconstruction gaps were recorded"), "code-mode README says when no gaps were recorded")

        // Code mode progress lines read the code, not the requirements.
    }

    func checkCodeModeProgress() {
        let lines = Lines()
        let tracker = PrototypeProgressTracker(root: URL(fileURLWithPath: "/proj"), reading: "the code", emit: { event in
            if case .status(let t) = event { lines.statuses.append(t) }
        })
        tracker.handle(.read("/proj/web/src/App.tsx"))
        check(lines.statuses == ["Reading the code (1 file so far)"], "progress: code-mode read counter")

        // Legacy prototypes move from .dde/prototypes to docs/prototypes once; a conflict stays; nothing is deleted (DEC-006).
    }
}
