import XCTest
@testable import MarkViewCore

/// Chains the tracer follows from a cited step to a changed line.
final class StaticDependencyTracerChainTests: StaticDependencyTracerTestCase {

    // MARK: - 1. Single-hop Indirect Hit (Swift)

    func testSingleHopIndirectHitSwift() {
        let hits = trace(
            SingleHopSwiftFixture.sources,
            diff: [makeModifiedDiffFile(path: "Sources/TaxCalculator.swift", line: 3, hunkHeader: "@@ -1,5 +1,5 @@")],
            from: makeVerifiedRange(path: "Sources/CheckoutFlow.swift", range: 2...5)
        )

        XCTAssertEqual(hits.count, 1)
        let hit = hits[0]
        XCTAssertEqual(hit.kind, .indirect)
        XCTAssertEqual(hit.workflowID, "wf-checkout")
        XCTAssertEqual(hit.stepID, "step-submit")
        XCTAssertEqual(hit.diff.path, "Sources/TaxCalculator.swift")
        XCTAssertEqual(hit.diff.line, 3)
        XCTAssertEqual(hit.diff.endLine, 3)
        XCTAssertEqual(hit.diff.baseLine, 3)
        XCTAssertEqual(hit.diff.baseEndLine, 3)
        XCTAssertEqual(hit.diff.hunkHeader, "@@ -1,5 +1,5 @@")
        XCTAssertFalse(hit.diff.deleted)

        XCTAssertEqual(hit.chain.count, 1)
        let link = hit.chain[0]
        XCTAssertEqual(link.fromSymbol, "CheckoutFlow.submit")
        XCTAssertEqual(link.fromPath, "Sources/CheckoutFlow.swift")
        XCTAssertEqual(link.fromLine, 3)
        XCTAssertEqual(link.toSymbol, "TaxCalculator.computeTax")
        XCTAssertEqual(link.toPath, "Sources/TaxCalculator.swift")
        XCTAssertEqual(link.toLine, 2)
        XCTAssertEqual(link.kind, .call)
        XCTAssertEqual(link.expression, "TaxCalculator.computeTax()")
    }

    // MARK: - 2. Multi-hop Indirect Hit (Swift, 3 Hops)

    func testMultiHopIndirectHitSwiftThreeHops() {
        let hits = trace(
            ThreeHopSwiftFixture.sources,
            diff: [makeModifiedDiffFile(path: "Sources/DiscountTable.swift", line: 2, hunkHeader: "@@ -1,3 +1,3 @@")],
            from: makeVerifiedRange(path: "Sources/CheckoutFlow.swift", range: 2...4)
        )

        XCTAssertEqual(hits.count, 1)
        let hit = hits[0]
        XCTAssertEqual(hit.diff.path, "Sources/DiscountTable.swift")
        XCTAssertEqual(hit.diff.line, 2)
        XCTAssertEqual(hit.chain.count, 3)

        XCTAssertEqual(hit.chain[0].fromSymbol, "CheckoutFlow.submit")
        XCTAssertEqual(hit.chain[0].toSymbol, "OrderValidator.validate")
        XCTAssertEqual(hit.chain[0].kind, .call)
        XCTAssertEqual(hit.chain[0].fromLine, 3)
        XCTAssertEqual(hit.chain[0].toLine, 2)

        XCTAssertEqual(hit.chain[1].fromSymbol, "OrderValidator.validate")
        XCTAssertEqual(hit.chain[1].toSymbol, "RuleEngine.apply")
        XCTAssertEqual(hit.chain[1].kind, .call)
        XCTAssertEqual(hit.chain[1].fromLine, 3)
        XCTAssertEqual(hit.chain[1].toLine, 2)

        XCTAssertEqual(hit.chain[2].fromSymbol, "RuleEngine.apply")
        XCTAssertEqual(hit.chain[2].toSymbol, "DiscountTable.rate")
        XCTAssertEqual(hit.chain[2].kind, .reference)
        XCTAssertEqual(hit.chain[2].fromLine, 3)
        XCTAssertEqual(hit.chain[2].toLine, 2)
        XCTAssertEqual(hit.chain[2].expression, "DiscountTable.rate")
    }

    // MARK: - 4. JavaScript / TypeScript Traceable Chain (Including `as` Alias)

    func testJavaScriptAndTypeScriptTraceableChainWithAlias() {
        let hits = trace(
            TypeScriptAliasFixture.sources,
            diff: [makeModifiedDiffFile(path: "src/rates.ts", line: 1, nextLine: Int.max, hunkHeader: "@@ -1 +1 @@")],
            from: makeVerifiedRange(stepSymbol: "renderCheckout", path: "src/checkout.ts", range: 3...5)
        )

        XCTAssertEqual(hits.count, 1)
        let hit = hits[0]
        XCTAssertEqual(hit.diff.path, "src/rates.ts")
        XCTAssertEqual(hit.diff.line, 1)
        XCTAssertEqual(hit.chain.count, 2)

        XCTAssertEqual(hit.chain[0].fromSymbol, "renderCheckout")
        XCTAssertEqual(hit.chain[0].fromPath, "src/checkout.ts")
        XCTAssertEqual(hit.chain[0].fromLine, 4)
        XCTAssertEqual(hit.chain[0].toSymbol, "computeFee")
        XCTAssertEqual(hit.chain[0].toPath, "src/helper.ts")
        XCTAssertEqual(hit.chain[0].toLine, 3)
        XCTAssertEqual(hit.chain[0].kind, .call)

        XCTAssertEqual(hit.chain[1].fromSymbol, "computeFee")
        XCTAssertEqual(hit.chain[1].fromPath, "src/helper.ts")
        XCTAssertEqual(hit.chain[1].fromLine, 4)
        XCTAssertEqual(hit.chain[1].toSymbol, "SERVICE_FEE")
        XCTAssertEqual(hit.chain[1].toPath, "src/rates.ts")
        XCTAssertEqual(hit.chain[1].toLine, 1)
        XCTAssertEqual(hit.chain[1].kind, .reference)
    }

    // MARK: - 5. Python Traceable Chain

    func testPythonTraceableChainAcrossFromImport() {
        let hits = trace(
            PythonFromImportFixture.sources,
            diff: [makeModifiedDiffFile(path: "app/utils.py", line: 2, hunkHeader: "@@ -1,3 +1,3 @@")],
            from: makeVerifiedRange(stepSymbol: "process_order", path: "app/checkout.py", range: 3...5)
        )

        XCTAssertEqual(hits.count, 1)
        let hit = hits[0]
        XCTAssertEqual(hit.diff.path, "app/utils.py")
        XCTAssertEqual(hit.diff.line, 2)
        XCTAssertEqual(hit.chain.count, 1)
        XCTAssertEqual(hit.chain[0].fromSymbol, "process_order")
        XCTAssertEqual(hit.chain[0].fromPath, "app/checkout.py")
        XCTAssertEqual(hit.chain[0].fromLine, 4)
        XCTAssertEqual(hit.chain[0].toSymbol, "compute_fee")
        XCTAssertEqual(hit.chain[0].toPath, "app/utils.py")
        XCTAssertEqual(hit.chain[0].toLine, 1)
        XCTAssertEqual(hit.chain[0].kind, .call)
    }

    // MARK: - 7. Cyclic Calls Terminate Cleanly

    func testCyclicCallsTerminateCleanly() {
        let hits = trace(
            CyclicSwiftFixture.sources,
            diff: [makeModifiedDiffFile(path: "Sources/Cycle.swift", line: 12)],
            from: makeVerifiedRange(stepSymbol: "Cycle.entry", path: "Sources/Cycle.swift", range: 2...4)
        )

        XCTAssertEqual(hits.count, 1)
        XCTAssertEqual(hits[0].chain.map(\.toSymbol), ["Cycle.a", "Cycle.b", "Cycle.leaf"])
    }

    // MARK: - 8. Deletions on Base Revision

    func testDeletionOnBaseRevisionFindsIndirectHit() {
        let hits = trace(
            DeletedHelperFixture.sources,
            diff: [makeDeletedDiffFile(path: "Sources/LegacyHelper.swift", lineCount: 5)],
            from: makeVerifiedRange(path: "Sources/CheckoutFlow.swift", range: 2...4, verification: .verifiedBase)
        )

        XCTAssertEqual(hits.count, 1)
        let hit = hits[0]
        XCTAssertEqual(hit.diff.path, "Sources/LegacyHelper.swift")
        XCTAssertEqual(hit.diff.line, 2)
        XCTAssertEqual(hit.diff.endLine, 4)
        XCTAssertEqual(hit.diff.baseLine, 2)
        XCTAssertEqual(hit.diff.baseEndLine, 4)
        XCTAssertTrue(hit.diff.deleted)
        XCTAssertEqual(hit.chain.count, 1)
        XCTAssertEqual(hit.chain[0].fromSymbol, "CheckoutFlow.submit")
        XCTAssertEqual(hit.chain[0].toSymbol, "LegacyHelper.run")
        XCTAssertEqual(hit.chain[0].toPath, "Sources/LegacyHelper.swift")
        XCTAssertEqual(hit.chain[0].toLine, 2)
    }
}
