import XCTest
@testable import MarkViewCore

final class ZZProbeTests: XCTestCase {
    func testGroups() throws {
        let repo = URL(fileURLWithPath: "/Users/boris/github.com/MarkView/Tests/Fixtures/OrganismOrders")
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("zz-" + UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        var texts: [String: String] = [:]
        for case let name as String in FileManager.default.enumerator(atPath: repo.path)! where name.hasSuffix(".go") {
            texts[name] = try String(contentsOf: repo.appendingPathComponent(name), encoding: .utf8)
        }
        let index = try SourceCodeIndex.snapshot(root: root, texts: texts, scope: "xray")
        for group in index.groups { print("ZZG", group.id, group.paths) }
        for r in index.relations where r.source.filePath.contains("orders") { print("ZZR", r.kind, r.name, r.targetPath) }
    }
}
