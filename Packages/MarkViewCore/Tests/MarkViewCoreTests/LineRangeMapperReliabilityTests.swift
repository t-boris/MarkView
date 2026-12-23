import XCTest
@testable import MarkViewCore

extension PRWorkflowDirectAnalyzerTests {
    // MARK: - 11. LineRangeMapper Detailed Reliability Rules

    func testLineRangeMapperCaseAExactBlockMoveAndInsertionInsideBlock() {
        let origin = makeLines(12, prefix: "stmt")

        // Shifted cleanly by +15
        let shifted = makeLines(15, prefix: "header") + origin
        let exact = LineRangeMapper.mapRange(4...8, from: origin, to: shifted)
        XCTAssertEqual(exact, LineRangeMapper.MappedRange(range: 19...23, exactBlockMove: true, matchedFraction: 1.0))

        // Shifted + 2 lines inserted strictly inside block
        var withInsert = makeLines(10, prefix: "header") + Array(origin[0..<5])
        withInsert.append("new_inner_1()")
        withInsert.append("new_inner_2()")
        withInsert.append(contentsOf: origin[5..<12])
        let nonContiguous = LineRangeMapper.mapRange(4...8, from: origin, to: withInsert)
        XCTAssertEqual(nonContiguous?.range, 14...20)
        XCTAssertEqual(nonContiguous?.exactBlockMove, false)
        XCTAssertEqual(nonContiguous?.matchedFraction, 1.0)
    }

    func testLineRangeMapperCaseBPartialMatchWithConservativeBoundaryExpansion() {
        let origin = makeLines(15, prefix: "calc")
        var target = makeLines(10, prefix: "prefix") + origin
        // Modify first line of cited range 5...9 (origin line 5 -> target index 14)
        // and middle line 7 (origin line 7 -> target index 16); lines 6, 8, 9 stay intact (3/5 = 60% >= 50%).
        target[14] = "calc_5_rewritten()"
        target[16] = "calc_7_rewritten()"

        let mapped = LineRangeMapper.mapRange(5...9, from: origin, to: target)
        XCTAssertNotNil(mapped)
        // Leading anchor origin line 4 maps to target line 14, so conservative expansion includes target line 15!
        XCTAssertEqual(mapped?.range, 15...19)
        XCTAssertEqual(mapped?.exactBlockMove, false)
        XCTAssertEqual(mapped?.matchedFraction ?? 0, 0.6, accuracy: 0.001)
    }

    func testLineRangeMapperCaseCSingleLineModifiedBetweenIntactContext() {
        let origin = makeLines(15, prefix: "cfg")
        var target = makeLines(12, prefix: "top") + origin
        // Single-line citation at origin line 8 replaced in place by 2 lines at target 20...21
        target.replaceSubrange(19...19, with: ["cfg_8_a()", "cfg_8_b()"])

        let mapped = LineRangeMapper.mapRange(8...8, from: origin, to: target)
        XCTAssertEqual(mapped, LineRangeMapper.MappedRange(range: 20...21, exactBlockMove: false, matchedFraction: 0.0))

        // If gap exceeds 8 lines between bracketing anchors, reject as unreliable
        var hugeGap = makeLines(12, prefix: "top") + origin
        hugeGap.replaceSubrange(19...19, with: makeLines(10, prefix: "huge_replacement"))
        XCTAssertNil(LineRangeMapper.mapRange(8...8, from: origin, to: hugeGap))

        // If surrounding context is also rewritten, reject as unreliable
        let rewritten = makeLines(20, prefix: "completely_different")
        XCTAssertNil(LineRangeMapper.mapRange(8...8, from: origin, to: rewritten))
    }

    func testLineRangeMapperRejectsInvalidBoundsAndHeavilyRewrittenBlocks() {
        let origin = makeLines(10, prefix: "orig")
        let target = makeLines(10, prefix: "other")

        XCTAssertNil(LineRangeMapper.mapRange(0...3, from: origin, to: target))
        XCTAssertNil(LineRangeMapper.mapRange(8...12, from: origin, to: target))
        XCTAssertNil(LineRangeMapper.mapRange(1...2, from: origin, to: []))
        XCTAssertNil(LineRangeMapper.mapRange(3...7, from: origin, to: target))

        // Indentation-only move of a multi-line block maps reliably via trimmed fallback
        let indentedTarget = makeLines(5, prefix: "pad") + origin.map { "    \($0)" }
        let indentedMapped = LineRangeMapper.mapRange(3...6, from: origin, to: indentedTarget)
        XCTAssertEqual(indentedMapped?.range, 8...11)
        XCTAssertEqual(indentedMapped?.exactBlockMove, false)
    }
}
