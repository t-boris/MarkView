import XCTest
@testable import MarkViewCore

/// Regrouping, the security layer and the scenario walk of the Living map.
final class LivingToolsTests: XCTestCase {
    private let source = """
    final class Orders {
        func receive(_ text: String) {
            if text.isEmpty {
                reject()
            }
            store(text)
        }

        func reject() {
        }

        func store(_ text: String) {
            let clean = DOMPurify(text)
            write(clean)
        }

        func write(_ text: String) {
        }
    }
    """

    private func makeMap() -> LivingMap {
        let index = SourceCodeIndex.analyze(texts: ["Orders.swift": source])
        return LivingMap.make(index) { _ in true }
    }

    private func lines(_: String) -> [String] { source.components(separatedBy: "\n") }

    private func brick(_ name: String, in map: LivingMap) throws -> Int {
        try XCTUnwrap(map.bricks.firstIndex { $0.name == name })
    }

    func testTheScenarioFollowsCallsInTheOrderTheyAreWrittenWithTheirConditions() throws {
        let map = makeMap()
        let path = try XCTUnwrap(LivingScenario.walk(map, from: try brick("receive", in: map), lines: lines))
        XCTAssertEqual(path.steps.map { map.bricks[$0.to].name }, ["reject", "store", "write"])
        XCTAssertEqual(path.steps.map(\.depth), [1, 1, 2])
        XCTAssertEqual(path.steps.first?.condition, "if text.isEmpty {")
        XCTAssertNil(path.steps[1].condition)
    }

    func testAGuardIsFoundInTheBlockThatHoldsIt() throws {
        let map = makeMap()
        let security = LivingSecurity.analyze(map, lines: lines)
        XCTAssertEqual(security.controls.map(\.title), ["HTML & Content Sanitization"])
        XCTAssertEqual(security.controls.first?.bricks, [try brick("store", in: map)])
    }

    func testARouteFileHandlerIsAnEntranceAndItsOwnCheckGuardsIt() throws {
        let route = """
        export async function GET(request: Request) {
            await authorize(request)
            return Response.json({})
        }

        export async function POST(request: Request) {
            return Response.json({})
        }
        """
        let path = "src/app/api/items/route.ts"
        let map = LivingMap.make(SourceCodeIndex.analyze(texts: [path: route])) { _ in true }
        let security = LivingSecurity.analyze(map) { _ in route.components(separatedBy: "\n") }
        let entrances = Dictionary(uniqueKeysWithValues: security.boundaries.map { ($0.takes, $0.status) })
        XCTAssertEqual(entrances["receives HTTP GET /api/items"], .guarded)
        XCTAssertEqual(entrances["receives HTTP POST /api/items"], .exposed)
    }

    func testMovesAndRenamesAreAppliedInOrderAndAGoneClassIsCountedAsStale() throws {
        var map = makeMap()
        let system = map.systems[map.units[0].system].name
        LivingGroups(rules: [
            .init(kind: .move, file: "Orders.swift", unit: "Orders", system: "Trading", module: "Intake"),
            .init(kind: .renameSystem, system: "Trading", name: "Sales"),
            .init(kind: .renameModule, system: "Sales", module: "Intake", name: "Doors"),
            .init(kind: .move, file: "Gone.swift", unit: "Gone", system: system, module: "x"),
        ]).apply(to: &map)
        let unit = map.units[0]
        XCTAssertEqual(map.systems[unit.system].name, "Sales")
        XCTAssertEqual(map.systems[unit.system].modules[unit.module], "Doors")
        XCTAssertEqual(map.staleRules, 1)
    }
}
