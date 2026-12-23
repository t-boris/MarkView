import XCTest
@testable import MarkViewCore

/// Which declaration a name or a receiver resolves to, per language.
final class StaticDependencyTracerResolutionTests: StaticDependencyTracerTestCase {

    // MARK: - Additional Precision Checks (Local/Property Types, Bare References)

    func testLocalAndPropertyTypeBindingsDisambiguateMethods() {
        let hits = trace(
            TypeBindingSwiftFixture.sources,
            diff: [makeModifiedDiffFile(path: "Sources/TaxHelper.swift", line: 3)],
            from: makeVerifiedRange(stepSymbol: "CheckoutController.run", path: "Sources/CheckoutController.swift", range: 4...7)
        )

        XCTAssertEqual(hits.count, 1)
        XCTAssertEqual(hits[0].chain.count, 1)
        XCTAssertEqual(hits[0].chain[0].toSymbol, "TaxHelper.compute")
        XCTAssertEqual(hits[0].chain[0].expression, "helper.compute()")
    }

    func testBareFunctionReferenceAndShadowedParameterExclusion() {
        // Both `defaultRate` (line 1) and `computeFee` (line 4) change.
        // Because `defaultRate` is shadowed by the parameter name, ONLY `computeFee` should produce a hit!
        let hits = trace(
            ShadowedParameterFixture.sources,
            diff: [makeModifiedDiffFile(path: "Sources/Fees.swift", changedLines: [1, 4], fileLineCount: 5)],
            from: makeVerifiedRange(stepSymbol: "Processor.run", path: "Sources/Processor.swift", range: 2...5)
        )

        XCTAssertEqual(hits.count, 1)
        XCTAssertEqual(hits[0].chain.count, 1)
        XCTAssertEqual(hits[0].chain[0].toSymbol, "computeFee")
        XCTAssertEqual(hits[0].chain[0].kind, .reference)
        XCTAssertEqual(hits[0].diff.line, 4)
    }

    func testMultiLineSignaturesAndCrossFileSwiftExtension() {
        let hits = trace(
            SwiftExtensionFixture.sources,
            diff: [makeModifiedDiffFile(path: "Sources/CheckoutFlow+Extra.swift", line: 3)],
            from: makeVerifiedRange(path: "Sources/CheckoutFlow.swift", range: 2...7)
        )

        XCTAssertEqual(hits.count, 1)
        XCTAssertEqual(hits[0].chain.count, 1)
        XCTAssertEqual(hits[0].chain[0].fromSymbol, "CheckoutFlow.submit")
        XCTAssertEqual(hits[0].chain[0].toSymbol, "CheckoutFlow.applyExtra")
        XCTAssertEqual(hits[0].chain[0].toPath, "Sources/CheckoutFlow+Extra.swift")
    }

    func testTypeScriptMultiLineClassMethod() {
        let hits = trace(
            TypeScriptClassMethodFixture.sources,
            diff: [makeModifiedDiffFile(path: "web/tax.ts", line: 3)],
            from: makeVerifiedRange(stepSymbol: "CheckoutController.submit", path: "web/controller.ts", range: 4...9)
        )

        XCTAssertEqual(hits.count, 1)
        XCTAssertEqual(hits[0].chain.count, 1)
        XCTAssertEqual(hits[0].chain[0].fromSymbol, "CheckoutController.submit")
        XCTAssertEqual(hits[0].chain[0].toSymbol, "TaxService.computeRegionalTax")
    }

    func testCommonJSRequireWithAlias() {
        let hits = trace(
            CommonJSRequireFixture.sources,
            diff: [makeModifiedDiffFile(path: "cjs/helper.js", line: 2)],
            from: makeVerifiedRange(stepSymbol: "runOrder", path: "cjs/order.js", range: 3...5)
        )

        XCTAssertEqual(hits.count, 1)
        XCTAssertEqual(hits[0].chain.count, 1)
        XCTAssertEqual(hits[0].chain[0].fromSymbol, "runOrder")
        XCTAssertEqual(hits[0].chain[0].toSymbol, "computeFee")
        XCTAssertEqual(hits[0].chain[0].toPath, "cjs/helper.js")
    }

    func testGoTraceableChain() {
        let hits = trace(
            GoMethodFixture.sources,
            diff: [makeModifiedDiffFile(path: "pkg/tax.go", line: 6)],
            from: makeVerifiedRange(stepSymbol: "Submit", path: "pkg/checkout.go", range: 3...5)
        )

        XCTAssertEqual(hits.count, 1)
        XCTAssertEqual(hits[0].chain[0].toSymbol, "TaxCalc.ComputeTax")
    }

    func testRustTraceableChain() {
        let hits = trace(
            RustAssociatedFunctionFixture.sources,
            diff: [makeModifiedDiffFile(path: "src/tax.rs", line: 5)],
            from: makeVerifiedRange(stepSymbol: "submit", path: "src/checkout.rs", range: 1...3)
        )

        XCTAssertEqual(hits.count, 1)
        XCTAssertEqual(hits[0].chain[0].toSymbol, "TaxCalc.compute_tax")
    }

    func testTier3AmbiguousUnknownReceiverMethodProducesNoHitWhileUniqueResolves() {
        let hits = trace(
            AmbiguousReceiverFixture.sources,
            diff: [makeModifiedDiffFile(path: "Sources/Targets.swift", changedLines: [3, 6], fileLineCount: 13)],
            from: makeVerifiedRange(stepSymbol: "Flow.run", path: "Sources/Flow.swift", range: 2...6)
        )

        XCTAssertEqual(hits.count, 1)
        XCTAssertEqual(hits[0].chain[0].toSymbol, "Alpha.uniqueRegionalCalc")
    }
}
