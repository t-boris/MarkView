import XCTest
@testable import MarkViewCore

final class AuditExplainedCatchTests: XCTestCase {
    func testAHandlerThatSaysWhyIsNotASwallowedError() {
        let cases: [(StaticCodeLanguage, String, Bool)] = [
            (.typescript, "try { a() } catch {\n  // Storage may be unavailable.\n}", true),
            (.typescript, "try { a() } catch { /* ignored: optional */ }", true),
            (.typescript, "await a().catch(() => {}); // best effort", true),
            (.typescript, "try { a() } catch {\n}", false),
            (.typescript, "await a().catch(() => {});\n// the next step", false),
        ]
        for (language, text, explained) in cases {
            let raw = text.components(separatedBy: "\n")
            XCTAssertEqual(AuditScan.isExplained(1, raw: raw, language: language), explained, text)
        }
    }
}
