import Foundation
import XCTest
@testable import MarkView

extension PrototypeDeadlineChecks {
    /// The reconstructed prototype the code-mode assertions read.
    private struct Reconstruction {
        let root: URL
        let folder: URL
        let built: PrototypeAI.Built
        var site: URL { PrototypeFiles.site(of: folder) }
    }

    private static func writeElectronFixture(in root: URL) throws {
        func put(_ path: String, _ content: String) throws { try self.put(path, content, in: root) }
        try put("package.json", "{\"name\":\"fixture\",\"main\":\"main.js\",\"devDependencies\":{\"electron\":\"30.0.0\"}}")
        try put("main.js", "const { app } = require('electron'); app.whenReady();")
        try put("src/index.html", "<html><body><h1>Orders</h1><table id=\"orders\"></table><button id=\"export\">Export</button></body></html>")
        try put("src/app.js", "fetch('/api/orders'); document.getElementById('export').onclick = () => window.electron.saveFile();\n"
                 + String(repeating: "// filler line keeps this file above the 2 KB coverage threshold\n", count: 40))
        try put("src/styles.css", ":root { --accent: #0a84ff; } h1 { color: var(--accent); }")
        try put("src/toolbar.html", "<nav><button>Export</button></nav>")
        try put("README.md", "# Fixture\n")
        try put("node_modules/left-pad/index.js", "module.exports = s => s;")
    }

    /// Code mode (Previews from Existing Code): the build reads a fixture web app, carries its gaps and evidence
    /// through the prompts and the result, and leaves every file outside `docs/prototypes/` untouched (REQ-001).
    static func codeMode() async throws {
        await PrototypeAssistantFixture.audit.reset()
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("mv-prototype-code-" + UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        try writeElectronFixture(in: root)

        let before = try checksums(root: root)
        XCTAssertTrue(before.count == 8, "the fixture tree has eight files, found \(before.count)")

        let folder = PrototypeFiles.folder(root: root, slug: "orders")
        try FileManager.default.createDirectory(at: PrototypeFiles.site(of: folder), withIntermediateDirectories: true)
        let scope = PrototypeAI.CodeScope(apps: [.init(path: "", label: "fixture", isElectron: true)])
        let reconstruction = try await buildFromCode(root: root, folder: folder, scope: scope)
        XCTAssertTrue(FileManager.default.fileExists(atPath: reconstruction.site.appendingPathComponent("screens/orders.js").path))
        try await assertComponents(reconstruction)
        await assertCodePrompts()
        try await assertCopiedStylesheet(reconstruction.site)
        try await assertCodeRevisionAndSpecification(reconstruction)

        // Nothing outside docs/prototypes/ changed, and the prototype landed inside it.
        let after = try checksums(root: root)
        XCTAssertTrue(after == before, "source files changed: \(after.filter { before[$0.key] != $0.value }.keys.sorted())")
        XCTAssertTrue(PrototypeFiles.read(site: PrototypeFiles.site(of: folder)).map(\.path).contains("screens/orders.js"))
        print("Prototype code mode: the fixture app is reconstructed with its gaps, evidence and components; every file outside docs/prototypes/ is unchanged.")

        try await syncFromCode(root: root, folder: folder, scope: scope, before: before)
        try await syncChangedUnits(root: root, scope: scope, before: before)
    }

    private static func buildFromCode(root: URL, folder: URL, scope: PrototypeAI.CodeScope) async throws -> Reconstruction {
        let phases = Phases()
        let order = PrototypeAI.BuildOrder(folder: folder, brief: "", sources: ["src"], mode: .code, codeScope: scope)
        let built = try await PrototypeAI.build(order, in: prototypeRunContext(root, stage: { event in
            if case .phase(let text) = event { phases.add(text) }
        }))
        try assertBuildResult(built)
        try assertBaselineInput(built)
        XCTAssertTrue(phases.first == "Step 1 of 4 · Reading the code and planning the screens", "\(phases.first ?? "")")
        XCTAssertTrue(phases.last == "Step 4 of 4 · Isolating the source components", "\(phases.last ?? "")")
        return Reconstruction(root: root, folder: folder, built: built)
    }

    private static func assertBuildResult(_ built: PrototypeAI.Built) throws {
        XCTAssertTrue(built.title == "Fixture Orders" && built.screens == ["Orders"] && built.failed.isEmpty)
        XCTAssertTrue(built.gaps == PrototypeAssistantFixture.codeGaps + [
            "Component src/ghost.vue named by the plan was not found in the sources",
            "Component src/phantom.html marked in the files was not found in the sources",
            "Could not isolate component src/toolbar.html: " + (try PrototypeAssistantFixture.failure("the toolbar has no source file to read")).localizedDescription,
            "Coverage: the build named or read 1 of 1 UI source files of 2 KB or more (100%, 2 KB of 2 KB).",
        ], "the build carries the plan's gaps, the components without a source file and the one it could not isolate: \(built.gaps)")
        XCTAssertTrue(built.assumptions == ["Prices are in EUR"])
    }

    // What the sync baseline is made from (REQ-009): the stored plan, the written screens with the files they were built from, the scope.
    private static func assertBaselineInput(_ built: PrototypeAI.Built) throws {
        let input = try { () throws -> PrototypeAI.Built.BaselineInput in
            guard let input = built.baseline else { throw PrototypeFiles.Failure.edits(["no baseline input"]) }
            return input
        }()
        XCTAssertTrue(input.plan.contains("\"screens\"") && input.screens.map(\.id) == ["orders"], "the baseline input holds the plan and the written screens: \(input.screens.map(\.id))")
        XCTAssertTrue(input.screens[0].sources.contains("src/index.html"), "a screen's sources are its evidence and components: \(input.screens[0].sources)")
        XCTAssertTrue(input.scope.contains("src/index.html") && input.scope.contains("src/app.js"), "the scope is the inventory: \(input.scope)")
    }

    // Components (REQ-007): the planned template and the toolbar found by its marker; the isolated page of the
    // first exists and is linked, the second has none and is a gap. The ghost the plan named and the phantom
    // the markup named have no source file: neither is linked.
    private static func assertComponents(_ reconstruction: Reconstruction) async throws {
        let (built, site, fm) = (reconstruction.built, reconstruction.site, FileManager.default)
        XCTAssertTrue(built.components == [
            PrototypeFiles.Component(path: "src/index.html", label: "index", screens: ["Orders"], page: "components/src-index-html.html"),
            PrototypeFiles.Component(path: "src/toolbar.html", label: "toolbar", screens: ["Orders"], page: nil),
        ], "components from the plan and the markup, with the isolated page: \(built.components)")
        let isolated = try String(contentsOf: site.appendingPathComponent("components/src-index-html.html"), encoding: .utf8)
        XCTAssertTrue(isolated.contains("Orders alone") && isolated.contains("data-mv-component=\"src/index.html\""))
        XCTAssertTrue(!fm.fileExists(atPath: site.appendingPathComponent("components/src-toolbar-html.html").path))
        let componentPrompt = await PrototypeAssistantFixture.audit.prompts["prototype:component:src-index-html"] ?? ""
        XCTAssertTrue(componentPrompt.contains("component `src/index.html` as `components/src-index-html.html`")
                     && componentPrompt.contains("- Orders: screens/orders.js\n"), "the component writer gets the page, the screens and the source")
        let componentSystem = await PrototypeAssistantFixture.audit.systems["prototype:component:src-index-html"] ?? ""
        XCTAssertTrue(componentSystem.contains("isolated view of a source component"))
    }

    // The prompts: the code is the reference, the inventory lists the scope only, the Electron hint is there,
    // the screen writer gets its evidence, and the foundation is asked for the original tokens.
    private static func assertCodePrompts() async {
        let prompts = await PrototypeAssistantFixture.audit.prompts
        let systems = await PrototypeAssistantFixture.audit.systems
        assertPlanPrompt(prompts, systems)
        assertScreenAndFoundationPrompts(prompts, systems)
    }

    private static func assertPlanPrompt(_ prompts: [String: String], _ systems: [String: String]) {
        let plan = prompts["prototype:plan"] ?? ""
        XCTAssertTrue(systems["prototype:plan"]?.contains("`evidence`") == true && systems["prototype:plan"]?.contains("`gaps`") == true)
        XCTAssertTrue(plan.contains("- src\n") && plan.contains("src/ (4 files,") && plan.contains("- app.js (") && plan.contains("- styles.css (")
                     && plan.contains("- index.html ("), "the inventory lists the scope's folder with its files")
        XCTAssertTrue(!plan.contains("package.json") && !plan.contains("node_modules") && !plan.contains("main.js"), "inventory is limited to the selected scope")
        XCTAssertTrue(plan.contains("Electron renderer: only the browser part is in scope"))
        XCTAssertTrue(!plan.contains("fetch('/api/orders')"), "the inventory never inlines file content")
    }

    private static func assertScreenAndFoundationPrompts(_ prompts: [String: String], _ systems: [String: String]) {
        let screen = prompts["prototype:screen:orders"] ?? ""
        XCTAssertTrue(screen.contains("- src/index.html\n- src/app.js\n- src/styles.css\n") && screen.contains("no network request"))
        XCTAssertTrue(screen.contains(PrototypePrompts.componentRule) && screen.contains("as the plan names them:\n- src/index.html\n")
                     && !screen.contains("ghost"), "the screen writer is told to mark the components that exist, not the ghost")
        XCTAssertTrue(systems["prototype:plan"]?.contains("`components`") == true, "the planner is asked for the components")
        XCTAssertTrue(prompts["prototype:foundation:shell"]?.contains("reproduce the original design tokens") == true)
        XCTAssertTrue(prompts["prototype:foundation:styles"]?.contains("reproduce the original design tokens") == true)
        XCTAssertTrue(prompts["prototype:foundation:data"]?.contains("reproduce the original design tokens") == true)
    }

    // The app's own stylesheet is copied unchanged, linked before the prototype's styles.css, kept out of what the
    // assistant reads, and the writers are told it is there (BUG-050).
    private static func assertCopiedStylesheet(_ site: URL) async throws {
        let prompts = await PrototypeAssistantFixture.audit.prompts
        let copiedStyles = site.appendingPathComponent("original/src/styles.css")
        XCTAssertTrue((try? String(contentsOf: copiedStyles, encoding: .utf8)) == ":root { --accent: #0a84ff; } h1 { color: var(--accent); }",
                     "the original stylesheet is copied unchanged")
        let indexHTML = try String(contentsOf: site.appendingPathComponent("index.html"), encoding: .utf8)
        let originalLink = indexHTML.range(of: "<link rel=\"stylesheet\" href=\"original/src/styles.css\">")
        let ownLink = indexHTML.range(of: "href=\"styles.css\"")
        XCTAssertTrue(originalLink != nil && ownLink != nil && originalLink!.lowerBound < ownLink!.lowerBound,
                     "index.html links the original stylesheet before styles.css: \(indexHTML)")
        XCTAssertTrue(!PrototypeFiles.read(site: site).contains { $0.path.hasPrefix("original/") }, "the assistant is not shown the copied originals")
        for label in ["prototype:foundation:shell", "prototype:foundation:data", "prototype:screen:orders"] {
            XCTAssertTrue(prompts[label]?.contains("already copied into the prototype unchanged") == true && prompts[label]?.contains("src/styles.css") == true,
                         "\(label) is told about the copied stylesheet")
        }
    }

    // Revision and specification in code mode name the sources and the gaps.
    private static func assertCodeRevisionAndSpecification(_ reconstruction: Reconstruction) async throws {
        let (root, folder, built) = (reconstruction.root, reconstruction.folder, reconstruction.built)
        _ = try await PrototypeAI.revise(.init(folder: folder, instruction: "Revise title", mode: .code, sources: ["src"]),
                                         in: prototypeRunContext(root))
        let revise = await PrototypeAssistantFixture.audit.prompts["prototype:revise"] ?? ""
        XCTAssertTrue(revise.contains("reconstruction of the existing interface implemented in the project's source code in `src`"))
        XCTAssertTrue(!revise.contains("requirements come from the project's documents"))
        var manifest = PrototypeFiles.Manifest(title: built.title, slug: "orders", brief: "", sources: ["src"], mode: .code, gaps: built.gaps)
        manifest.version = 1
        _ = try await PrototypeAI.specification(folder: folder, manifest: manifest, in: prototypeRunContext(root))
        let spec = await PrototypeAssistantFixture.audit.prompts["prototype:spec"] ?? ""
        XCTAssertTrue(spec.contains("Reconstruction: sources, evidence, known gaps") && spec.contains(PrototypeAssistantFixture.codeGaps[1]))
        let specSystem = await PrototypeAssistantFixture.audit.systems["prototype:spec"] ?? ""
        XCTAssertTrue(specSystem.contains("never present simulated behaviour"))
    }
}
