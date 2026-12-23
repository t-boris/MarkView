import AppKit
import WebKit
import XCTest
@testable import MarkView

extension EditorHostTests {
    @MainActor func testMermaidSVGRenderingAndSanitization() throws {
        let bundled = try XCTUnwrap(Bundle.main.url(forResource: "index", withExtension: "html", subdirectory: "Editor"))
            .deletingLastPathComponent().path
        let editor = ProcessInfo.processInfo.environment["MARKVIEW_MERMAID_EDITOR"] ?? bundled
        let testDeadline = Date().addingTimeInterval(240)
        let page = try HostedEditorPage(editor: editor, bridge: SilentScriptHandler(), options: HostedEditorPage.Options(
            size: NSSize(width: 1100, height: 760), keepsWebsiteData: false, runLoopStep: 0.02, deadline: testDeadline, scriptTimeout: 120))
        defer { page.close() }
        let checks = PageScriptChecks(page: page)
        checks.waitForEditor()

        // 1. A real diagram, drawn and inserted by the page itself.
        checks.runChecks("the real diagram", MermaidPageScripts.realDiagram)
        // 2. Sixteen kinds of diagram: nothing Mermaid draws is lost.
        checks.runChecks("diagram kinds", MermaidPageScripts.diagramKinds)
        // 3. Hostile SVG.
        checks.runChecks("hostile SVG", MermaidPageScripts.hostileSVG)
        // 4. <style> stays forbidden everywhere else.
        checks.runChecks("other profiles", MermaidPageScripts.otherProfiles)
    }
}
