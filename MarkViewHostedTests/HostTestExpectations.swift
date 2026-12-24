import Foundation
import XCTest


/// Assertions shared by the hosted checks: a failure is reported at the line of the calling check.
func expectTrue(_ condition: Bool, _ message: String, file: StaticString = #filePath, line: UInt = #line) {
    XCTAssertTrue(condition, message, file: file, line: line)
}

func expectTrue(_ name: String, _ condition: Bool, file: StaticString = #filePath, line: UInt = #line) {
    XCTAssertTrue(condition, name, file: file, line: line)
}

func expectTrue(_ condition: Bool, _ name: String, _ detail: @autoclosure () -> String, file: StaticString = #filePath, line: UInt = #line) {
    XCTAssertTrue(condition, "\(name): \(detail())", file: file, line: line)
}

func expectEqual<T: Equatable>(_ name: String, _ got: T, _ want: T, file: StaticString = #filePath, line: UInt = #line) {
    XCTAssertEqual(got, want, name, file: file, line: line)
}

/// A folder of files made by one check; the check that makes it also removes it.
struct ScratchFolder {
    let root: URL

    func file(_ path: String) -> URL { root.appendingPathComponent(path) }

    func write(_ path: String, _ text: String) throws {
        let url = file(path)
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try text.write(to: url, atomically: true, encoding: .utf8)
    }
}
