import XCTest
@testable import MarkViewCore

/// Dependencies and text that must not become an indirect hit.
final class StaticDependencyTracerExclusionTests: StaticDependencyTracerTestCase {

    // MARK: - 3. File-level Dependency ONLY Produces NO Indirect Hit (Criterion 26)

    func testFileLevelDependencyOnlyProducesNoIndirectHitSwift() {
        // Step strictly cites `stepFunc` (lines 2..9); `otherFunc` (lines 14..23) is NOT cited.
        let hits = trace(
            SiblingFunctionSwiftFixture.sources,
            diff: [makeModifiedDiffFile(path: "Sources/Shared.swift", line: 6, hunkHeader: "@@ -4,5 +4,5 @@")],
            from: makeVerifiedRange(stepSymbol: "Service.stepFunc", path: "Sources/Service.swift", range: 2...9)
        )

        XCTAssertTrue(hits.isEmpty, "File-level dependency via sibling function must produce ZERO indirect hits")
    }

    func testFileLevelDependencyOnlyProducesNoIndirectHitJSNamedImportUnusedByStep() {
        // Step cites `renderTotal` (even if import line 1 were included, unused import must not emit a hit).
        let hits = trace(
            UnusedNamedImportFixture.sources,
            diff: [makeModifiedDiffFile(path: "web/billing.js", line: 6)],
            from: makeVerifiedRange(stepSymbol: "renderTotal", path: "web/checkout.js", range: 1...5)
        )

        XCTAssertTrue(hits.isEmpty, "Importing applyTax without calling it in the cited step must produce ZERO hits")
    }

    func testFileLevelSideEffectImportProducesNoIndirectHitJS() {
        let hits = trace(
            SideEffectImportFixture.sources,
            diff: [makeModifiedDiffFile(path: "web/b.js", line: 2)],
            from: makeVerifiedRange(stepSymbol: "startApp", path: "web/a.js", range: 1...5)
        )

        XCTAssertTrue(hits.isEmpty, "Side-effect import `import './b.js'` must produce ZERO indirect hits")
    }

    func testJSUnimportedCrossFileCallProducesNoHit() {
        let hits = trace(
            UnimportedCallFixture.sources,
            diff: [makeModifiedDiffFile(path: "src/other.js", line: 2)],
            from: makeVerifiedRange(stepSymbol: "runStep", path: "src/caller.js", range: 1...3)
        )

        XCTAssertTrue(hits.isEmpty, "JS/TS must NOT resolve unqualified cross-file calls without an explicit import")
    }

    // MARK: - 6. Comments and String Literals Produce ZERO Indirect Hits

    func testCommentsAndStringLiteralsProduceZeroIndirectHits() {
        let hits = trace(
            CommentedCallFixture.sources,
            diff: [makeModifiedDiffFile(path: "Sources/TaxCalculator.swift", line: 3)],
            from: makeVerifiedRange(path: "Sources/CheckoutFlow.swift", range: 2...10)
        )

        XCTAssertTrue(hits.isEmpty, "Comments and string literals must NEVER produce indirect hits")
    }

    func testStripCommentsAndStringsPreservesLineAlignmentAndEscapes() {
        let swiftSample = CommentStrippingFixture.swiftSample
        let stripped = StaticDependencyTracer.stripCommentsAndStrings(swiftSample, language: .swift)
        XCTAssertEqual(stripped.count, RevisionFileContent.normalizedLines(swiftSample).count)
        XCTAssertTrue(stripped[0].trimmingCharacters(in: .whitespaces).isEmpty)
        XCTAssertFalse(stripped[1].contains("escaped"))
        XCTAssertTrue(stripped[1].contains("let a ="))
        XCTAssertFalse(stripped[1].contains("not a comment"))
        XCTAssertTrue(stripped[4].contains("let real = `default`()"))
        XCTAssertFalse(stripped[6].contains("insideString"))
    }

    // MARK: - 9. Direct Hit Deduplication

    func testDirectHitDeduplicationPreventsDuplicateIndirectHit() {
        let hits = trace(
            DirectHitFixture.sources,
            diff: [makeModifiedDiffFile(path: "Sources/TaxCalculator.swift", line: 3, hunkHeader: "@@ -1,5 +1,5 @@")],
            from: makeVerifiedRange(path: "Sources/CheckoutFlow.swift", range: 2...4),
            directHits: [existingDirectTaxHit()]
        )

        XCTAssertTrue(hits.isEmpty, "Indirect hit matching an existing direct hit at the same diff location must be deduplicated")
    }

    // MARK: - 10. Container vs Member

    func testContainerNotMarkedChangedWhenOnlyUnrelatedSiblingMethodChanges() {
        let hits = trace(
            UnrelatedSiblingMethodFixture.sources,
            diff: [makeModifiedDiffFile(path: "Sources/AccountService.swift", line: 6)],
            from: makeVerifiedRange(stepSymbol: "Workflow.step", path: "Sources/Workflow.swift", range: 2...5)
        )

        XCTAssertTrue(hits.isEmpty, "Constructing AccountService and calling unchangedAction() must NOT hit when only unrelatedMutatingAction() changed")
    }

    /// The direct hit that already covers the changed line of the tax calculator.
    private func existingDirectTaxHit() -> WorkflowImpactHit {
        WorkflowImpactHit(
            id: "direct|wf-checkout|step-submit|Sources/TaxCalculator.swift|3|3",
            kind: .direct,
            citation: WorkflowCitation(
                step: WorkflowStepRef(
                    workflow: WorkflowRef(id: "wf-checkout", title: "Checkout Flow"),
                    id: "step-submit", title: "Submit Order", symbol: "CheckoutFlow.submit"
                ),
                source: ProcessGraph.Source(path: "Sources/TaxCalculator.swift", line: 2, endLine: 4),
                assessment: CitationAssessment(verification: .verifiedBoth, isStale: false)
            ),
            diff: WorkflowImpactHit.DiffLocation(
                path: "Sources/TaxCalculator.swift",
                lines: 3...3,
                baseLines: 3...3,
                hunkHeader: "@@ -1,5 +1,5 @@",
                deleted: false
            )
        )
    }
}
