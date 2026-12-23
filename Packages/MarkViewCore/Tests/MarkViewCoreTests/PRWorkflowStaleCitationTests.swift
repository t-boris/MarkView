import XCTest
@testable import MarkViewCore

extension PRWorkflowDirectAnalyzerTests {
    // MARK: - 5. Head-Verified Citations

    func testHeadVerifiedCitationsHitAdditionsAndInteriorDeletionsOnly() {
        let path = "Sources/SyncEngine.swift"
        // Base has 25 lines.
        // PR makes:
        // 1) Pure deletion of base lines 2...4 (outside all head steps, shifts lines up by 3!)
        // 2) Addition of head lines 7...8 (inside step-added: head 6...10)
        // 3) Pure deletion of base lines 16...17 (strictly between head lines 14 and 15, inside step-interior-del: head 12...17)
        // 4) Step-untouched cites head 19...21 (shifted from base 21...23, untouched!)
        let baseLines = makeLines(25, prefix: "sync")
        var headLines: [String] = []
        headLines.append(baseLines[0]) // head 1 = base 1
        // base 2..4 deleted
        headLines.append(contentsOf: baseLines[4..<9]) // head 2..6 = base 5..9
        headLines.append("sync_new_a()") // head 7
        headLines.append("sync_new_b()") // head 8
        headLines.append(contentsOf: baseLines[9..<15]) // head 9..14 = base 10..15
        // base 16..17 deleted (between head 14 and head 15)
        headLines.append(contentsOf: baseLines[17..<25]) // head 15..22 = base 18..25

        let baseContent = makeContent(path: path, lines: baseLines)
        let headContent = makeContent(path: path, lines: headLines)

        let diff = PRDiffFixtures.headVerifiedCitationsHitAdditionsAndInteriorDeletionsOnly

        let graph = PRGraphFixtures.headVerifiedCitationsHitAdditionsAndInteriorDeletionsOnly(path: path)
        let scenario = ProcessScenario(
            id: "wf-sync",
            graph: graph,
            signatures: [:],
            sourceHashes: [path: headContent.sha256]
        )

        let output = analyze(diff, [scenario], PRRevisionFiles(base: [path: baseContent], head: [path: headContent]))

        XCTAssertTrue(output.incompleteWorkflows.isEmpty)
        XCTAssertEqual(Set(output.directHits.map(\.stepID)), ["step-added", "step-interior-del"])

        let hitsByStep = Dictionary(uniqueKeysWithValues: output.directHits.map { ($0.stepID, $0) })

        let addHit = hitsByStep["step-added"]
        XCTAssertEqual(addHit?.verification, .verifiedHead)
        XCTAssertEqual(addHit?.isStale, false)
        XCTAssertEqual(addHit?.diff.line, 7)
        XCTAssertEqual(addHit?.diff.endLine, 8)

        let delHit = hitsByStep["step-interior-del"]
        XCTAssertEqual(delHit?.verification, .verifiedHead)
        XCTAssertEqual(delHit?.isStale, false)
        XCTAssertEqual(delHit?.diff.line, 14)
        XCTAssertEqual(delHit?.diff.endLine, 14)
        XCTAssertEqual(delHit?.diff.baseLine, 16)
        XCTAssertEqual(delHit?.diff.baseEndLine, 17)

        XCTAssertNil(hitsByStep["step-untouched"])
    }

    // MARK: - 6. Reliably Mapped Stale Citation Across +15 Line Shift

    func testReliablyMappedStaleCitationHitsShiftedRangeAndIgnoresUnshiftedLineNumbers() {
        let path = "Sources/Payments.swift"
        // Origin: 25 lines; workflow cites lines 5...9 (origin).
        let originLines = makeLines(25, prefix: "pay")
        // PR base: 15 unrelated lines were prepended before this PR, so origin 5...9 moved to base 20...24!
        let prepended = makeLines(15, prefix: "prepended_helper")
        let baseLines = prepended + originLines

        let originContent = makeContent(path: path, lines: originLines)
        let baseContent = makeContent(path: path, lines: baseLines)

        let scenario = makeScenario(
            Flow(
                id: "wf-payments",
                title: "Payment Capture",
                stepID: "step-capture",
                stepTitle: "Capture Funds"),
            sources: [.init(path: path, line: 5, endLine: 9)],
            sourceHashes: [path: originContent.sha256]
        )

        // Case A: PR edits the SHIFTED base line 22 (origin line 7) -> MUST HIT as .mappedBase + isStale == true!
        var headShiftedEdit = baseLines
        headShiftedEdit[21] = "pay_7_updated_in_pr()"
        let headShiftedContent = makeContent(path: path, lines: headShiftedEdit)
        let shiftedDiff = PRDiffFixtures.reliablyMappedStaleCitationHitsShiftedRangeAndIgnoresUnshiftedLineNumbersShiftedEdit

        let hitOutput = analyze(shiftedDiff, [scenario], PRRevisionFiles(
                    base: [path: baseContent],
                    head: [path: headShiftedContent],
                    originByPathAndHash: [path: [originContent.sha256: originContent]]
                ))

        XCTAssertTrue(hitOutput.incompleteWorkflows.isEmpty)
        let hit = hitOutput.directHits.first { $0.stepID == "step-capture" }
        XCTAssertNotNil(hit)
        XCTAssertEqual(hit?.verification, .mappedBase)
        XCTAssertEqual(hit?.isStale, true)
        XCTAssertEqual(hit?.citedLine, 5)
        XCTAssertEqual(hit?.citedEndLine, 9)
        XCTAssertEqual(hit?.diff.line, 22)
        XCTAssertEqual(hit?.diff.endLine, 22)
        XCTAssertFalse(hitOutput.staleEvidence.isEmpty)
        XCTAssertTrue(hitOutput.staleEvidence.contains { $0.verification == .mappedBase })

        // Case B: PR edits the ORIGINAL unshifted line 7 (which is now prepended_helper_7!) -> MUST NOT HIT!
        var headUnshiftedEdit = baseLines
        headUnshiftedEdit[6] = "prepended_helper_7_modified()"
        let headUnshiftedContent = makeContent(path: path, lines: headUnshiftedEdit)
        let unshiftedDiff = PRDiffFixtures.reliablyMappedStaleCitationHitsShiftedRangeAndIgnoresUnshiftedLineNumbersUnshiftedEdit

        let noHitOutput = analyze(unshiftedDiff, [scenario], PRRevisionFiles(
                    base: [path: baseContent],
                    head: [path: headUnshiftedContent],
                    originByPathAndHash: [path: [originContent.sha256: originContent]]
                ))

        XCTAssertTrue(noHitOutput.incompleteWorkflows.isEmpty)
        XCTAssertTrue(noHitOutput.directHits.isEmpty, "Editing original unshifted line numbers must NOT produce a false direct hit")
        XCTAssertEqual(noHitOutput.verifiedStepRanges.first?.baseRange, 20...24)
    }

    // MARK: - 7. Unverified Stale Citation Omits Raw Overlap & Blocks False Empty State

    func testUnverifiedStaleCitationWithoutOriginOmitsRawLineOverlap() {
        let path = "Sources/Shipping.swift"
        let originContent = makeContent(path: path, lines: makeLines(20, prefix: "old_ship"))
        let baseLines = makeLines(20, prefix: "rewritten_ship")
        var headLines = baseLines
        headLines[5] = "rewritten_ship_6_edited()"
        let baseContent = makeContent(path: path, lines: baseLines)
        let headContent = makeContent(path: path, lines: headLines)

        // Diff touches exact saved line 6 (inside saved citation 5...8)
        let diff = PRDiffFixtures.unverifiedStaleCitationWithoutOriginOmitsRawLineOverlap

        let scenario = makeScenario(
            Flow(
                id: "wf-shipping",
                title: "Shipping Quote",
                stepID: "step-quote",
                stepTitle: "Quote Rate"),
            sources: [.init(path: path, line: 5, endLine: 8)],
            sourceHashes: [path: originContent.sha256]
        )

        // Case A: Origin revision unavailable
        let noOriginOutput = analyze(diff, [scenario], PRRevisionFiles(base: [path: baseContent], head: [path: headContent]))

        XCTAssertTrue(noOriginOutput.directHits.isEmpty, "Unverified stale citation must omit raw line-number overlap")
        XCTAssertEqual(noOriginOutput.incompleteWorkflows.count, 1)
        XCTAssertEqual(noOriginOutput.incompleteWorkflows[0].workflowID, "wf-shipping")
        XCTAssertFalse(noOriginOutput.staleEvidence.isEmpty)
        let noOriginReport = makeReport(from: noOriginOutput)
        XCTAssertFalse(noOriginReport.coverageComplete)
        XCTAssertNil(noOriginReport.emptyStateMessage)

        // Case B: Origin IS available, but body was heavily rewritten so LineRangeMapper rejects it
        let rewrittenOutput = analyze(diff, [scenario], PRRevisionFiles(
                    base: [path: baseContent],
                    head: [path: headContent],
                    originByPathAndHash: [path: [originContent.sha256: originContent]]
                ))

        XCTAssertTrue(rewrittenOutput.directHits.isEmpty, "Heavily rewritten unmappable body must omit raw line-number overlap")
        XCTAssertEqual(rewrittenOutput.incompleteWorkflows.count, 1)
        XCTAssertTrue(rewrittenOutput.verifiedStepRanges.isEmpty)
        let rewrittenReport = makeReport(from: rewrittenOutput)
        XCTAssertFalse(rewrittenReport.coverageComplete)
        XCTAssertNil(rewrittenReport.emptyStateMessage)
    }
}
