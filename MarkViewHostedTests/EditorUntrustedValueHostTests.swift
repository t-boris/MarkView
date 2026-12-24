import AppKit
import WebKit
import XCTest
@testable import MarkView

extension EditorHostTests {
    @MainActor func testUntrustedEditorValuesAndStyles() throws {
        let bundled = try XCTUnwrap(Bundle.main.url(forResource: "index", withExtension: "html", subdirectory: "Editor"))
            .deletingLastPathComponent().path
        let editor = ProcessInfo.processInfo.environment["MARKVIEW_WEB_SINKS_EDITOR"] ?? bundled
        let testDeadline = Date().addingTimeInterval(240)
        let page = try HostedEditorPage(editor: editor, bridge: SilentScriptHandler(), options: HostedEditorPage.Options(
            size: NSSize(width: 1100, height: 760), keepsWebsiteData: false, runLoopStep: 0.02, deadline: testDeadline, scriptTimeout: 120))
        defer { page.close() }
        let checks = PageScriptChecks(page: page)
        checks.waitForEditor()

        // 1. The style filter on every profile.
        checks.runChecks("style attributes", UntrustedValuePageScripts.styleAttributes)
        // 2. A colour in a .canvas file.
        checks.runChecks("canvas colour", UntrustedValuePageScripts.canvasColour)
        // 3. A result kind in the list of definitions.
        checks.runChecks("code peek", UntrustedValuePageScripts.codePeek)
        // 4. Text and attribute escaping (AR-29): every page script escapes through mvKit.escapeHtml / escapeAttr. Hostile text and quote
        //    characters are shown as text, add no element, and come back unchanged through an attribute.
        checks.runChecks("escaping", UntrustedValuePageScripts.escaping)
    }
}
