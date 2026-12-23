import WebKit
import XCTest
@testable import MarkView

final class JSCallHostTests: XCTestCase {
    @MainActor func testEditorHostileValues() throws {
        let editor = try XCTUnwrap(Bundle.main.url(forResource: "index", withExtension: "html", subdirectory: "Editor")).deletingLastPathComponent().path
        let oldContract = BridgeContract.bundledURL
        defer { BridgeContract.bundledURL = oldContract }
        BridgeContract.bundledURL = URL(fileURLWithPath: editor + "/js/bridge-contract.json")
        let contract = try! BridgeContract(contentsOf: BridgeContract.bundledURL!)

        let page = EditorHostileValuesPage(editor: editor, contract: contract)
        defer { page.close() }
        page.load()

        let hostile: [(name: String, value: String)] = [
            ("an apostrophe", "it's an o'brien folder"),
            ("double quotes", "say \"hi\" and \"\""),
            ("backslashes", "back\\slash and \\' and \\\" and trailing \\"),
            ("U+2028 and U+2029", "separators \u{2028} and \u{2029} inside"),
            ("a closing script tag", "</script><script>window.__evil++</script>"),
            ("code in a quote", "'); window.__evil++; ('"),
            ("code in a double quote", "\"); window.__evil++; (\""),
            ("a template literal", "`${window.__evil++}`"),
            ("control characters", "tab\there\u{1}\u{1F}\u{7F}"),
            ("emoji and a joiner", "emoji \u{1F600} and \u{1F468}\u{200D}\u{1F469}"),
            ("comment markers", "// comment /* block */ <!-- html comment -->"),
            ("a very long string", String(repeating: "ab'\"\\\u{2028}</script>", count: 70_000)),
            ("an empty string", ""),
        ]

        // MARK: - A document loaded the way the app loads it
        page.documentsRoundTripThroughThePage(hostile)
        // MARK: - Every other command, against recorders
        page.everyCommandPassesValuesUnchanged(hostile)
        // Commands that take no value still reach the page.
        page.commandsWithoutAValueStillReachThePage()

        print("Editor hostile-value hosted checks: \(page.checks)")
        XCTAssertEqual(page.failures, 0)
    }
    @MainActor func testTerminalHostileValues() async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("markview-js-terminal-" + UUID().uuidString)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let oldPage = TerminalSession.pageURL, oldContract = BridgeContract.bundledURL
        defer { TerminalSession.pageURL = oldPage; BridgeContract.bundledURL = oldContract }
        let entry = try XCTUnwrap(Bundle.main.url(forResource: "terminal", withExtension: "html", subdirectory: "Editor"))
        let checks = JSCallTerminalChecks(root: root)
        defer { checks.stop() }
        let done = expectation(description: "terminal hostile-value checks completed")
        checks.finish = { done.fulfill() }
        checks.start(entry: entry)
        await fulfillment(of: [done], timeout: 150)
        print("Terminal hostile-value hosted checks: \(checks.checks)")
        XCTAssertEqual(checks.failures, 0)
        XCTAssertGreaterThan(checks.checks, 0)
    }
}
