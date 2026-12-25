import XCTest
@testable import MarkViewCore

final class LivingMapTests: XCTestCase {
    func testBricksBelongToClassesModulesSystemsAndPrograms() throws {
        let index = SourceCodeIndex.analyze(texts: [
            "x/App.swift": "@main\nstruct Desk {\n    let store: Store\n    var body: some View {\n        draw()\n    }\n    func draw() {}\n}",
            "y/Store.swift": "final class Store {\n    var path = \"\"\n    func save() {\n        AtomicFile.write()\n    }\n}",
            "z/tool.py": "def helper():\n    pass",
            "t/StoreTests.swift": "func testIt() {}",
        ])
        let map = LivingMap.make(index) { !$0.hasPrefix("t/") }
        XCTAssertEqual(map.files, ["x/App.swift", "y/Store.swift", "z/tool.py"])
        XCTAssertEqual(map.systems.map(\.name), ["Store", "No links found"])
        let desk = try XCTUnwrap(map.units.first { $0.name == "Desk" })
        XCTAssertTrue(desk.isClass)
        XCTAssertEqual(desk.holds.map { map.units[$0].name }, ["Store"])
        XCTAssertEqual(map.bricks.map { $0.name + ":\($0.kind)" }.sorted(), ["body:0", "draw:2", "helper:6", "save:3"])
        XCTAssertEqual(map.units.first { $0.name == "tool" }?.isClass, false)
        XCTAssertEqual(map.programs, ["x/App.swift", "Shared by several programs", "No entry point leads here"])
        XCTAssertEqual(map.runs, [0, 0, 2])
    }
}
