import Foundation
import MarkViewCore
import XCTest
@testable import MarkView

extension EditorHostTests {
    func testQAReviewAndPageEvidence() {
        let checks = QAReviewChecks()
        checks.checkSchema()
        checks.checkSystemPrompt()
        checks.checkPrompts()
        checks.checkParsing()
        // MARK: - What a branch cost
        checks.checkBranchSummary()
        checks.checkPageEvidence()
    }
}

/// One finding as an assistant's answer spells it; the values are untyped so that a test can give a wrong type.
struct ReplyItem {
    var title = "Table text is small"
    var kind: Any = "typography"
    var severity: Any = "medium"
    var detail: Any = "The table body is 10 px."
    var proposal: Any = "Increase the font to 14 px."
    var isDefect: Any = false

    var json: [String: Any] {
        ["kind": kind, "severity": severity, "title": title, "detail": detail, "proposal": proposal, "isDefect": isDefect]
    }
}

// Checks for QAReview and QAPageEvidence (feature end-to-end-qa, REQ-008).
// The script that measures the page is run in WebKit by tools/tests/qa-evidence-web-tests.sh; here only what needs no browser.
final class QAReviewChecks {
    let userApp = QAApp(id: "shop", name: "Shop", profile: .userFacing)
    let adminApp = QAApp(id: "admin", name: "Back office", profile: .administration, requirements: "Every list can be exported to CSV.")
    let customApp = QAApp(id: "tool", name: "Tool", profile: .custom)
    let stepEffort = QAEffort(clicks: 3, fills: 2, scrolls: 1, loads: 4, keys: 1, screens: 2, milliseconds: 4200)
    let branchEffort = QAEffort(clicks: 7, fills: 3, scrolls: 3, loads: 6, keys: 2, screens: 5, milliseconds: 38000)

    func check(_ message: String, _ condition: Bool, line: UInt = #line) {
        XCTAssertTrue(condition, message, line: line)
    }

    func input(_ app: QAApp, node: QANode? = QANode(id: "n2", kind: .action, title: "Approve the request", detail: "Open the request and press Approve", actor: "clerk", changesData: .yes), snapshot: String = "Requests\nApprove", evidence: QAPageEvidence? = nil) -> QAReviewInput {
        QAReviewInput(app: app, node: node, actorName: "Clerk", screenAddress: "https://admin.example.com/requests/42", screenTitle: "Request 42",
                      snapshot: snapshot, effort: stepEffort, branchEffort: branchEffort, evidence: evidence)
    }

    func answer(_ items: [[String: Any]]) -> [String: Any] { ["findings": items] }
}
