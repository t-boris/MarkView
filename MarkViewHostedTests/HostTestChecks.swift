import XCTest

/// `check(condition, message)` for behaviour checks that are split into named steps.
protocol ConditionFirstChecks {}

extension ConditionFirstChecks {
    func check(_ condition: Bool, _ message: String, _ detail: String = "", file: StaticString = #filePath, line: UInt = #line) {
        XCTAssertTrue(condition, message + (detail.isEmpty ? "" : " — " + detail), file: file, line: line)
    }
}
