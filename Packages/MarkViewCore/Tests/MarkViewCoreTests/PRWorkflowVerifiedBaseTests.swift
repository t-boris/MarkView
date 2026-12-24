import XCTest
@testable import MarkViewCore

extension PRWorkflowDirectAnalyzerTests {
    // MARK: - 2. Base-Verified Direct Hits

    func testBaseVerifiedDirectHitOnEditedDeletedAndPurelyInsertedLines() {
        let path = "Sources/OrderService.swift"
        let baseLines = makeLines(30, prefix: "order")
        var headLines = baseLines
        // 1) Replace line 6 (inside step1: 5...8)
        headLines[5] = "order_6_modified()"
        // 2) Delete line 14 (inside step2: 12...16)
        // 3) Pure insertion between base lines 22 and 23 (inside step3: 20...25)
        let baseContent = makeContent(path: path, lines: baseLines)
        var headAfterAll = Array(headLines[0..<13]) + Array(headLines[14..<22])
        headAfterAll.append("inserted_inside_step3()")
        headAfterAll.append(contentsOf: headLines[22..<30])
        let headContent = makeContent(path: path, lines: headAfterAll)

        let diff = PRDiffFixtures.baseVerifiedDirectHitOnEditedDeletedAndPurelyInsertedLines

        let graph = PRGraphFixtures.baseVerifiedDirectHitOnEditedDeletedAndPurelyInsertedLines(path: path)
        let scenario = ProcessScenario(
            id: "wf-order",
            graph: graph,
            signatures: [:],
            sourceHashes: [path: baseContent.sha256]
        )

        let output = analyze(diff, [scenario], PRRevisionFiles(base: [path: baseContent], head: [path: headContent]))

        XCTAssertTrue(output.incompleteWorkflows.isEmpty)
        XCTAssertEqual(output.directHits.count, 3)

        let hitsByStep = Dictionary(uniqueKeysWithValues: output.directHits.map { ($0.stepID, $0) })

        // Edited line hit
        let editHit = hitsByStep["step-edit"]
        XCTAssertEqual(editHit?.verification, .verifiedBase)
        XCTAssertEqual(editHit?.isStale, true)
        XCTAssertEqual(editHit?.diff.line, 6)
        XCTAssertEqual(editHit?.diff.endLine, 6)
        XCTAssertEqual(editHit?.diff.baseLine, 6)
        XCTAssertEqual(editHit?.diff.baseEndLine, 6)
        XCTAssertEqual(editHit?.diff.deleted, false)

        // Deleted line hit
        let deleteHit = hitsByStep["step-delete"]
        XCTAssertEqual(deleteHit?.verification, .verifiedBase)
        XCTAssertEqual(deleteHit?.diff.line, 13)
        XCTAssertEqual(deleteHit?.diff.endLine, 13)
        XCTAssertEqual(deleteHit?.diff.baseLine, 14)
        XCTAssertEqual(deleteHit?.diff.baseEndLine, 14)

        // Pure insertion strictly inside step-insert (20...25)
        let insertHit = hitsByStep["step-insert"]
        XCTAssertEqual(insertHit?.verification, .verifiedBase)
        XCTAssertEqual(insertHit?.diff.line, 22)
        XCTAssertEqual(insertHit?.diff.endLine, 22)
        XCTAssertNil(insertHit?.diff.baseLine)
        XCTAssertNil(insertHit?.diff.baseEndLine)

        // Base-verified citations whose file changed in PR head also surface in staleEvidence
        XCTAssertEqual(output.staleEvidence.count, 3)
        XCTAssertTrue(output.staleEvidence.allSatisfy { $0.verification == .verifiedBase })
    }

    // MARK: - 3. Unrelated Edits in Same File Produce NO Direct Hit (Criteria 23 & 24)

    func testUnrelatedEditsInSameFileAboveBelowAndOtherFunctionProduceNoDirectHit() {
        let path = "Sources/Billing.swift"
        let baseLines = makeLines(40, prefix: "billing")
        // Workflow cites ONLY lines 15...20 (middle function).
        // PR makes:
        // 1) Pure insertion BEFORE line 15 (between line 14 and line 15, shifting lines down!)
        // 2) Pure insertion AFTER line 20 (between line 20 and line 21)
        // 3) Edit in another function at lines 30...31
        // 4) Pure insertion at EOF after line 40
        var headLines: [String] = []
        headLines.append(contentsOf: baseLines[0..<14])
        headLines.append("added_before_step_1()")
        headLines.append("added_before_step_2()")
        headLines.append(contentsOf: baseLines[14..<20])
        headLines.append("added_after_step_1()")
        headLines.append(contentsOf: baseLines[20..<29])
        headLines.append("other_function_modified()")
        headLines.append(contentsOf: baseLines[30..<40])
        headLines.append("added_at_eof()")

        let baseContent = makeContent(path: path, lines: baseLines)
        let headContent = makeContent(path: path, lines: headLines)

        let diff = PRDiffFixtures.unrelatedEditsInSameFileAboveBelowAndOtherFunctionProduceNoDirectHit

        let scenario = makeScenario(
            Flow(
                id: "wf-billing",
                title: "Billing",
                stepID: "step-invoice",
                stepTitle: "Generate Invoice"),
            sources: [.init(path: path, line: 15, endLine: 20)],
            sourceHashes: [path: baseContent.sha256]
        )

        let output = analyze(diff, [scenario], PRRevisionFiles(base: [path: baseContent], head: [path: headContent]))

        XCTAssertEqual(output.evaluatedWorkflowCount, 1)
        XCTAssertTrue(output.incompleteWorkflows.isEmpty)
        XCTAssertTrue(output.directHits.isEmpty, "Unrelated edits in the same file must never produce a direct hit")

        // Also confirm the verified step range mapped cleanly to shifted head range 17...22
        let verified = output.verifiedStepRanges.first { $0.stepID == "step-invoice" }
        XCTAssertEqual(verified?.baseRange, 15...20)
        XCTAssertEqual(verified?.headRange, 17...22)

        let report = makeReport(from: output)
        XCTAssertEqual(report.emptyStateMessage, PRWorkflowImpactReport.noAffectedWorkflowsMessage)
    }

    // MARK: - 4. Deleted File Produces Confirmed Direct Hit

    func testDeletedFileCitedByWorkflowStepProducesConfirmedDirectHit() {
        let path = "Sources/LegacyAuth.swift"
        let baseLines = makeLines(10, prefix: "legacy")
        let baseContent = makeContent(path: path, lines: baseLines)

        let diff = PRDiffFixtures.deletedFileCitedByWorkflowStepProducesConfirmedDirectHit

        let scenario = makeScenario(
            Flow(
                id: "wf-auth",
                title: "Legacy Login",
                stepID: "step-login",
                stepTitle: "Verify Credentials"),
            sources: [.init(path: path, line: 4, endLine: 7)],
            sourceHashes: [path: baseContent.sha256]
        )

        let output = analyze(diff, [scenario], PRRevisionFiles(base: [path: baseContent]))

        XCTAssertTrue(output.incompleteWorkflows.isEmpty)
        let hit = output.directHits.first { $0.stepID == "step-login" }
        XCTAssertNotNil(hit)
        XCTAssertEqual(hit?.kind, .direct)
        XCTAssertEqual(hit?.verification, .verifiedBase)
        XCTAssertEqual(hit?.diff.path, path)
        XCTAssertEqual(hit?.diff.deleted, true)
        XCTAssertEqual(hit?.diff.line, 4)
        XCTAssertEqual(hit?.diff.endLine, 7)
        XCTAssertEqual(hit?.diff.baseLine, 4)
        XCTAssertEqual(hit?.diff.baseEndLine, 7)
        XCTAssertEqual(hit?.diff.hunkHeader, "@@ -1,10 +0,0 @@")
    }
}
