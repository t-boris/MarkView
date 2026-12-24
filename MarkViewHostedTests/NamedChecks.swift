import XCTest

/// The scenarios of one behaviour, split by topic into methods, that name each expectation they make.
protocol NamedChecks {}

extension NamedChecks {
    func check(_ message: String, _ condition: Bool, file: StaticString = #filePath, line: UInt = #line) {
        XCTAssertTrue(condition, message, file: file, line: line)
    }
}
