import Foundation
import XCTest
@testable import MarkView

extension PrototypeDeadlineChecks {
    private static func writeDeskFixture(in root: URL) throws {
        func put(_ path: String, _ content: String) throws { try self.put(path, content, in: root) }
        try put("src/index.html", "<html><body><table id=\"orders\"></table></body></html>")
        try put("src/toolbar.html", "<nav><button>Settings</button></nav>")
        try put("src/app.js", "render();\n" + String(repeating: "// filler line keeps this file above the 2 KB coverage threshold\n", count: 40))
        try put("src/styles.css", ":root { --accent: #0a84ff; }")
    }

    /// A window of docked widgets (BUG-050): the shell is told about widgets and modals, the host lists them, widgets
    /// and the host run at medium effort, a component that is a widget or modal screen gets its isolated page without
    /// the assistant, the original stylesheet is copied and the coverage is reported.
    static func widgetsMode() async throws {
        await PrototypeAssistantFixture.audit.reset()
        await PrototypeAssistantFixture.audit.set(variant: "widgets")
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("mv-prototype-widgets-" + UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let fm = FileManager.default
        try writeDeskFixture(in: root)
        let folder = PrototypeFiles.folder(root: root, slug: "desk")
        try fm.createDirectory(at: PrototypeFiles.site(of: folder), withIntermediateDirectories: true)
        let milestones = Phases()
        let order = PrototypeAI.BuildOrder(folder: folder, brief: "", sources: ["src"], mode: .code,
                                           codeScope: PrototypeAI.CodeScope(apps: [.init(path: "", label: "desk", isElectron: false)]))
        let built = try await PrototypeAI.build(order, in: prototypeRunContext(root, stage: { event in
            if case .milestone(let text) = event { milestones.add(text) }
        }))
        XCTAssertTrue(built.screens == ["Workspace", "Order list", "Settings"] && built.failed.isEmpty, "the host, the widget and the modal are built: \(built.screens)")
        let site = PrototypeFiles.site(of: folder)

        await assertWidgetFoundation()
        await assertWidgetScreenPrompts()
        try await assertIsolatedWidgetPages(built, site: site, milestones: milestones)
        print("Prototype widgets: the host, a widget and a modal are built at medium effort; their pages need no assistant; coverage is reported.")
    }

    // The shell and the styles part are told what the plan contains and that the original styles are loaded.
    private static func assertWidgetFoundation() async {
        let systems = await PrototypeAssistantFixture.audit.systems
        XCTAssertTrue(systems["prototype:foundation:shell"]?.contains("App.renderScreen(id, extra)") == true
                     && systems["prototype:foundation:shell"]?.contains("`embedded: true`") == true, "the shell is asked for the widget API")
        XCTAssertTrue(systems["prototype:foundation:styles"]?.contains("small bridge") == true
                     && systems["prototype:foundation:styles"]?.contains("design tokens as CSS variables") == false, "styles.css is a bridge, not a design system")
    }

    // The host lists its widgets (a name the plan does not know is dropped), the widgets know they are embedded.
    private static func assertWidgetScreenPrompts() async {
        let prompts = await PrototypeAssistantFixture.audit.prompts
        XCTAssertTrue(prompts["prototype:screen:workspace"]?.contains("HOST of the window") == true
                     && prompts["prototype:screen:workspace"]?.contains("- order-list — Order list (/widgets/order-list)") == true
                     && prompts["prototype:screen:workspace"]?.contains("- settings — Settings (/modals/settings)") == true
                     && prompts["prototype:screen:workspace"]?.contains("ghost") == false, "the host prompt lists the widgets and the modal")
        XCTAssertTrue(prompts["prototype:screen:order-list"]?.contains("rendered inside another screen") == true
                     && prompts["prototype:screen:order-list"]?.contains("HOST of the window") == false, "the widget prompt")
        XCTAssertTrue(prompts["prototype:screen:settings"]?.contains("in the host's dialog") == true, "the modal prompt")
        let efforts = await PrototypeAssistantFixture.audit.efforts
        XCTAssertTrue(efforts["prototype:screen:workspace"] == "medium" && efforts["prototype:screen:order-list"] == "medium"
                     && efforts["prototype:screen:settings"] == "medium", "hosts, widgets and modals run at medium effort: \(efforts)")
    }

    // The original stylesheet is copied and linked; both components are isolated without the assistant.
    private static func assertIsolatedWidgetPages(_ built: PrototypeAI.Built, site: URL, milestones: Phases) async throws {
        let index = try String(contentsOf: site.appendingPathComponent("index.html"), encoding: .utf8)
        XCTAssertTrue(index.contains("href=\"original/src/styles.css\""), "index.html links the original stylesheet")
        let labels = await PrototypeAssistantFixture.audit.labels
        XCTAssertTrue(!labels.contains { $0.hasPrefix("prototype:component:") }, "no assistant run isolates a widget or a modal: \(labels.sorted())")
        XCTAssertTrue(built.components.map(\.path) == ["src/index.html", "src/toolbar.html"]
                     && built.components.map(\.page) == ["components/src-index-html.html", "components/src-toolbar-html.html"],
                     "both components have an isolated page: \(built.components)")
        let page = try String(contentsOf: site.appendingPathComponent("components/src-index-html.html"), encoding: .utf8)
        XCTAssertTrue(page.contains("App.renderScreen(\"order-list\")") && page.contains("<script src=\"../screens/order-list.js\">")
                     && page.contains("href=\"../original/src/styles.css\"") && page.contains("data-mv-component=\"src/index.html\""),
                     "the isolated page mounts the widget alone: \(page)")

        // Coverage: src/app.js is named by the host, so the one UI source file of 2 KB or more is covered.
        XCTAssertTrue(built.coverage?.covered == 1 && built.coverage?.total == 1, "coverage: \(String(describing: built.coverage))")
        XCTAssertTrue(milestones.all.contains { $0.hasPrefix("Coverage: the build named or read 1 of 1") }, "the conversation gets the coverage figure")
    }
}
