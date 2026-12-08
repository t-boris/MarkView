import XCTest
@testable import MarkViewCore

final class PRWorkflowDirectAnalyzerTests: XCTestCase {
    // MARK: - Helpers

    private func makeLines(_ count: Int, prefix: String = "line") -> [String] {
        (1...count).map { "\(prefix)_\($0)()" }
    }

    private func makeContent(path: String, lines: [String]) -> RevisionFileContent {
        RevisionFileContent(path: path, text: lines.joined(separator: "\n") + "\n")
    }

    private func makeScenario(
        id: String = "wf-checkout",
        originalID: String? = nil,
        title: String = "Checkout Flow",
        createdAt: Date = Date(timeIntervalSince1970: 1_700_000_000),
        stepID: String = "step-price",
        stepTitle: String = "Calculate Price",
        stepSymbol: String = "calculatePrice",
        sources: [ProcessGraph.Source],
        edgeSources: [ProcessGraph.Source]? = nil,
        sourceHashes: [String: String]
    ) -> ProcessScenario {
        let entryNode = ProcessGraph.Node(
            id: stepID,
            kind: .entry,
            title: stepTitle,
            symbol: stepSymbol,
            explanation: "Runs \(stepTitle)",
            input: "Cart",
            output: "Total",
            sources: sources
        )
        let exitNode = ProcessGraph.Node(
            id: "\(stepID)-done",
            kind: .exit,
            title: "Finish",
            symbol: "finish",
            explanation: "Completes workflow",
            input: "Total",
            output: "Receipt",
            sources: sources
        )
        let edge = ProcessGraph.Edge(
            id: "\(stepID)_to_done",
            from: stepID,
            to: "\(stepID)-done",
            kind: .next,
            label: "Continue",
            sources: edgeSources ?? sources
        )
        let graph = ProcessGraph(
            title: title,
            question: "How does \(title) work?",
            takeaway: "Calculates total and finishes.",
            nodes: [entryNode, exitNode],
            edges: [edge]
        )
        var scenario = ProcessScenario(
            id: id,
            graph: graph,
            createdAt: createdAt,
            signatures: [:],
            sourceHashes: sourceHashes
        )
        scenario.originalID = originalID
        return scenario
    }

    private func makeReport(
        from output: PRWorkflowDirectAnalyzer.Output,
        revisionsAvailable: Bool = true
    ) -> PRWorkflowImpactReport {
        PRWorkflowImpactReport(
            coverageComplete: revisionsAvailable && output.incompleteWorkflows.isEmpty,
            evaluatedWorkflowCount: output.evaluatedWorkflowCount,
            directHits: output.directHits,
            indirectHits: [],
            incompleteWorkflows: output.incompleteWorkflows,
            staleEvidence: output.staleEvidence
        )
    }

    // MARK: - 1. UnifiedDiffParser Tests

    func testUnifiedDiffParserHandlesReplacementsInsertionsDeletionsAndMultipleHunks() {
        let diff = """
        diff --git a/Sources/Pricing.swift b/Sources/Pricing.swift
        index 1111111..2222222 100644
        --- a/Sources/Pricing.swift
        +++ b/Sources/Pricing.swift
        @@ -2,5 +2,6 @@ func header() {
         line_2
        -line_3_old
        +line_3_new
        +line_3_extra
         line_4
         line_5
        @@ -12,6 +13,8 @@ func middle() {
         line_12
         line_13
         line_14
        +inserted_1
        +inserted_2
         line_15
         line_16
         line_17
        @@ -25,5 +28,3 @@ func tail() {
         line_25
        -deleted_26
        -deleted_27
         line_28
         line_29
        """

        let files = UnifiedDiffParser.parse(diff)
        XCTAssertEqual(files.count, 1)
        let file = files[0]
        XCTAssertEqual(file.oldPath, "Sources/Pricing.swift")
        XCTAssertEqual(file.newPath, "Sources/Pricing.swift")
        XCTAssertEqual(file.path, "Sources/Pricing.swift")
        XCTAssertFalse(file.isAdded)
        XCTAssertFalse(file.isDeleted)
        XCTAssertFalse(file.isRenamed)
        XCTAssertEqual(file.hunks.count, 3)

        // Hunk 1: replacement of base line 3 with head lines 3...4
        let hunk1 = file.hunks[0]
        XCTAssertEqual(hunk1.oldStart, 2)
        XCTAssertEqual(hunk1.oldCount, 5)
        XCTAssertEqual(hunk1.newStart, 2)
        XCTAssertEqual(hunk1.newCount, 6)
        XCTAssertEqual(hunk1.changeBlocks.count, 1)
        let repBlock = hunk1.changeBlocks[0]
        XCTAssertEqual(repBlock.deletedBaseLines, 3...3)
        XCTAssertEqual(repBlock.addedHeadLines, 3...4)
        XCTAssertEqual(repBlock.prevOldLine, 2)
        XCTAssertEqual(repBlock.nextOldLine, 4)
        XCTAssertEqual(repBlock.prevNewLine, 2)
        XCTAssertEqual(repBlock.nextNewLine, 5)

        // Hunk 2: pure insertion between base line 14 and base line 15
        let hunk2 = file.hunks[1]
        XCTAssertEqual(hunk2.changeBlocks.count, 1)
        let insBlock = hunk2.changeBlocks[0]
        XCTAssertNil(insBlock.deletedBaseLines)
        XCTAssertEqual(insBlock.addedHeadLines, 16...17)
        XCTAssertEqual(insBlock.prevOldLine, 14)
        XCTAssertEqual(insBlock.nextOldLine, 15)
        XCTAssertTrue(insBlock.overlapsBaseRange(10...20))
        XCTAssertFalse(insBlock.overlapsBaseRange(10...14))
        XCTAssertFalse(insBlock.overlapsBaseRange(15...20))

        // Hunk 3: pure deletion of base lines 26...27 leaving head 28 followed by head 29
        let hunk3 = file.hunks[2]
        XCTAssertEqual(hunk3.changeBlocks.count, 1)
        let delBlock = hunk3.changeBlocks[0]
        XCTAssertEqual(delBlock.deletedBaseLines, 26...27)
        XCTAssertNil(delBlock.addedHeadLines)
        XCTAssertEqual(delBlock.prevOldLine, 25)
        XCTAssertEqual(delBlock.nextOldLine, 28)
        XCTAssertEqual(delBlock.prevNewLine, 28)
        XCTAssertEqual(delBlock.nextNewLine, 29)
        XCTAssertTrue(delBlock.overlapsHeadRange(25...32))
        XCTAssertFalse(delBlock.overlapsHeadRange(29...35))
        XCTAssertFalse(delBlock.overlapsHeadRange(20...28))
    }

    func testUnifiedDiffParserHandlesAddedDeletedRenamedQuotedAndNoNewlineFiles() {
        let diff = """
        diff --git a/Sources/Added.swift b/Sources/Added.swift
        new file mode 100644
        index 0000000..1234567
        --- /dev/null
        +++ b/Sources/Added.swift
        @@ -0,0 +1,3 @@
        +line_1
        +line_2
        +line_3
        diff --git a/Sources/Deleted.swift b/Sources/Deleted.swift
        deleted file mode 100644
        index 1234567..0000000
        --- a/Sources/Deleted.swift
        +++ /dev/null
        @@ -1,2 +0,0 @@
        -old_1
        -old_2
        diff --git a/Sources/OldName.swift b/Sources/NewName.swift
        similarity index 90%
        rename from Sources/OldName.swift
        rename to Sources/NewName.swift
        --- a/Sources/OldName.swift
        +++ b/Sources/NewName.swift
        @@ -1,2 +1,2 @@
         keep
        -old_end
        \\ No newline at end of file
        +new_end
        \\ No newline at end of file
        diff --git "a/Sources/caf\\303\\251 file.swift" "b/Sources/caf\\303\\251 file.swift"
        --- "a/Sources/caf\\303\\251 file.swift"
        +++ "b/Sources/caf\\303\\251 file.swift"
        @@ -1 +1 @@
        -a
        +b
        """

        let files = UnifiedDiffParser.parse(diff)
        XCTAssertEqual(files.count, 4)

        // Added file
        XCTAssertTrue(files[0].isAdded)
        XCTAssertFalse(files[0].isDeleted)
        XCTAssertNil(files[0].oldPath)
        XCTAssertEqual(files[0].newPath, "Sources/Added.swift")
        XCTAssertEqual(files[0].hunks[0].changeBlocks.count, 1)
        let addedBlock = files[0].hunks[0].changeBlocks[0]
        XCTAssertNil(addedBlock.deletedBaseLines)
        XCTAssertEqual(addedBlock.addedHeadLines, 1...3)
        XCTAssertEqual(addedBlock.prevOldLine, 0)
        XCTAssertEqual(addedBlock.nextOldLine, 1)

        // Deleted file
        XCTAssertTrue(files[1].isDeleted)
        XCTAssertFalse(files[1].isAdded)
        XCTAssertEqual(files[1].oldPath, "Sources/Deleted.swift")
        XCTAssertNil(files[1].newPath)
        XCTAssertEqual(files[1].path, "Sources/Deleted.swift")
        let deletedBlock = files[1].hunks[0].changeBlocks[0]
        XCTAssertEqual(deletedBlock.deletedBaseLines, 1...2)
        XCTAssertNil(deletedBlock.addedHeadLines)
        XCTAssertEqual(deletedBlock.prevNewLine, 0)
        XCTAssertEqual(deletedBlock.nextNewLine, 1)

        // Renamed file with "\ No newline at end of file" keeping replacement as one block
        XCTAssertTrue(files[2].isRenamed)
        XCTAssertEqual(files[2].oldPath, "Sources/OldName.swift")
        XCTAssertEqual(files[2].newPath, "Sources/NewName.swift")
        XCTAssertEqual(files[2].hunks[0].changeBlocks.count, 1)
        let renameBlock = files[2].hunks[0].changeBlocks[0]
        XCTAssertEqual(renameBlock.deletedBaseLines, 2...2)
        XCTAssertEqual(renameBlock.addedHeadLines, 2...2)

        // Quoted UTF-8 path and omitted counts (@@ -1 +1 @@)
        XCTAssertEqual(files[3].oldPath, "Sources/café file.swift")
        XCTAssertEqual(files[3].newPath, "Sources/café file.swift")
        XCTAssertEqual(files[3].hunks[0].oldCount, 1)
        XCTAssertEqual(files[3].hunks[0].newCount, 1)
    }

    func testUnifiedDiffParserHandlesZeroContextHunksAndDashPrefixLines() {
        let diff = """
        diff --git a/README.md b/README.md
        --- a/README.md
        +++ b/README.md
        @@ -14,0 +15,2 @@
        +inserted_a
        +inserted_b
        @@ -20,2 +22,0 @@
        --- removed_header_like
        -removed_second
        """

        let files = UnifiedDiffParser.parse(diff)
        XCTAssertEqual(files.count, 1)
        XCTAssertEqual(files[0].hunks.count, 2)

        let zeroOldBlock = files[0].hunks[0].changeBlocks[0]
        XCTAssertEqual(zeroOldBlock.prevOldLine, 14)
        XCTAssertEqual(zeroOldBlock.nextOldLine, 15)
        XCTAssertEqual(zeroOldBlock.addedHeadLines, 15...16)
        XCTAssertTrue(zeroOldBlock.overlapsBaseRange(10...20))
        XCTAssertFalse(zeroOldBlock.overlapsBaseRange(10...14))
        XCTAssertFalse(zeroOldBlock.overlapsBaseRange(15...20))

        let zeroNewBlock = files[0].hunks[1].changeBlocks[0]
        XCTAssertEqual(zeroNewBlock.deletedBaseLines, 20...21)
        XCTAssertEqual(zeroNewBlock.prevNewLine, 22)
        XCTAssertEqual(zeroNewBlock.nextNewLine, 23)
        XCTAssertTrue(zeroNewBlock.overlapsHeadRange(18...25))
        XCTAssertFalse(zeroNewBlock.overlapsHeadRange(18...22))
    }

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

        let diff = """
        diff --git a/\(path) b/\(path)
        --- a/\(path)
        +++ b/\(path)
        @@ -5,3 +5,3 @@
         order_5()
        -order_6()
        +order_6_modified()
         order_7()
        @@ -13,3 +13,2 @@
         order_13()
        -order_14()
         order_15()
        @@ -21,4 +20,5 @@
         order_21()
         order_22()
        +inserted_inside_step3()
         order_23()
         order_24()
        """

        let graph = ProcessGraph(
            title: "Order Pipeline",
            question: "How are orders processed?",
            takeaway: "Three sequential stages.",
            nodes: [
                ProcessGraph.Node(
                    id: "step-edit", kind: .entry, title: "Validate", symbol: "validate",
                    explanation: "Validates order", input: "Order", output: "ValidOrder",
                    sources: [.init(path: path, line: 5, endLine: 8)]
                ),
                ProcessGraph.Node(
                    id: "step-delete", kind: .action, title: "Reserve", symbol: "reserve",
                    explanation: "Reserves stock", input: "ValidOrder", output: "Reserved",
                    sources: [.init(path: path, line: 12, endLine: 16)]
                ),
                ProcessGraph.Node(
                    id: "step-insert", kind: .exit, title: "Charge", symbol: "charge",
                    explanation: "Charges card", input: "Reserved", output: "Receipt",
                    sources: [.init(path: path, line: 20, endLine: 25)]
                ),
            ],
            edges: [
                ProcessGraph.Edge(
                    id: "e1", from: "step-edit", to: "step-delete", label: "Next",
                    sources: [.init(path: path, line: 5, endLine: 8)]
                ),
                ProcessGraph.Edge(
                    id: "e2", from: "step-delete", to: "step-insert", label: "Next",
                    sources: [.init(path: path, line: 12, endLine: 16)]
                ),
            ]
        )
        let scenario = ProcessScenario(
            id: "wf-order",
            graph: graph,
            signatures: [:],
            sourceHashes: [path: baseContent.sha256]
        )

        let output = PRWorkflowDirectAnalyzer.analyze(
            PRWorkflowDirectAnalyzer.Input(
                diffText: diff,
                scenarios: [scenario],
                baseFiles: [path: baseContent],
                headFiles: [path: headContent]
            )
        )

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

        let diff = """
        diff --git a/\(path) b/\(path)
        --- a/\(path)
        +++ b/\(path)
        @@ -13,4 +13,6 @@ func helperBefore() {
         billing_13()
         billing_14()
        +added_before_step_1()
        +added_before_step_2()
         billing_15()
         billing_16()
        @@ -19,4 +21,5 @@ func targetStep() {
         billing_19()
         billing_20()
        +added_after_step_1()
         billing_21()
         billing_22()
        @@ -29,3 +32,3 @@ func unrelatedFunction() {
         billing_29()
        -billing_30()
        +other_function_modified()
         billing_31()
        @@ -39,2 +42,3 @@ func endOfFile() {
         billing_39()
         billing_40()
        +added_at_eof()
        """

        let scenario = makeScenario(
            id: "wf-billing",
            title: "Billing",
            stepID: "step-invoice",
            stepTitle: "Generate Invoice",
            sources: [.init(path: path, line: 15, endLine: 20)],
            sourceHashes: [path: baseContent.sha256]
        )

        let output = PRWorkflowDirectAnalyzer.analyze(
            PRWorkflowDirectAnalyzer.Input(
                diffText: diff,
                scenarios: [scenario],
                baseFiles: [path: baseContent],
                headFiles: [path: headContent]
            )
        )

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

        let diff = """
        diff --git a/\(path) b/\(path)
        deleted file mode 100644
        index abcdef1..0000000
        --- a/\(path)
        +++ /dev/null
        @@ -1,10 +0,0 @@
        -legacy_1()
        -legacy_2()
        -legacy_3()
        -legacy_4()
        -legacy_5()
        -legacy_6()
        -legacy_7()
        -legacy_8()
        -legacy_9()
        -legacy_10()
        """

        let scenario = makeScenario(
            id: "wf-auth",
            title: "Legacy Login",
            stepID: "step-login",
            stepTitle: "Verify Credentials",
            sources: [.init(path: path, line: 4, endLine: 7)],
            sourceHashes: [path: baseContent.sha256]
        )

        let output = PRWorkflowDirectAnalyzer.analyze(
            PRWorkflowDirectAnalyzer.Input(
                diffText: diff,
                scenarios: [scenario],
                baseFiles: [path: baseContent],
                headFiles: [:]
            )
        )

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

        let diff = """
        diff --git a/\(path) b/\(path)
        --- a/\(path)
        +++ b/\(path)
        @@ -1,5 +1,2 @@
         sync_1()
        -sync_2()
        -sync_3()
        -sync_4()
         sync_5()
        @@ -8,4 +5,6 @@
         sync_8()
         sync_9()
        +sync_new_a()
        +sync_new_b()
         sync_10()
         sync_11()
        @@ -14,6 +13,4 @@
         sync_14()
         sync_15()
        -sync_16()
        -sync_17()
         sync_18()
         sync_19()
        """

        let graph = ProcessGraph(
            title: "Sync Workflow",
            question: "How does sync run?",
            takeaway: "Three stages traced on PR head.",
            nodes: [
                ProcessGraph.Node(
                    id: "step-added", kind: .entry, title: "Upload", symbol: "upload",
                    explanation: "Uploads delta", input: "Delta", output: "Ack",
                    sources: [.init(path: path, line: 6, endLine: 10)]
                ),
                ProcessGraph.Node(
                    id: "step-interior-del", kind: .action, title: "Compact", symbol: "compact",
                    explanation: "Compacts log", input: "Ack", output: "Compacted",
                    sources: [.init(path: path, line: 12, endLine: 17)]
                ),
                ProcessGraph.Node(
                    id: "step-untouched", kind: .exit, title: "Finalize", symbol: "finalize",
                    explanation: "Finalizes sync", input: "Compacted", output: "Done",
                    sources: [.init(path: path, line: 19, endLine: 21)]
                ),
            ],
            edges: [
                ProcessGraph.Edge(
                    id: "e1", from: "step-added", to: "step-interior-del", label: "Next",
                    sources: [.init(path: path, line: 6, endLine: 10)]
                ),
                ProcessGraph.Edge(
                    id: "e2", from: "step-interior-del", to: "step-untouched", label: "Next",
                    sources: [.init(path: path, line: 12, endLine: 17)]
                ),
            ]
        )
        let scenario = ProcessScenario(
            id: "wf-sync",
            graph: graph,
            signatures: [:],
            sourceHashes: [path: headContent.sha256]
        )

        let output = PRWorkflowDirectAnalyzer.analyze(
            PRWorkflowDirectAnalyzer.Input(
                diffText: diff,
                scenarios: [scenario],
                baseFiles: [path: baseContent],
                headFiles: [path: headContent]
            )
        )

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
            id: "wf-payments",
            title: "Payment Capture",
            stepID: "step-capture",
            stepTitle: "Capture Funds",
            sources: [.init(path: path, line: 5, endLine: 9)],
            sourceHashes: [path: originContent.sha256]
        )

        // Case A: PR edits the SHIFTED base line 22 (origin line 7) -> MUST HIT as .mappedBase + isStale == true!
        var headShiftedEdit = baseLines
        headShiftedEdit[21] = "pay_7_updated_in_pr()"
        let headShiftedContent = makeContent(path: path, lines: headShiftedEdit)
        let shiftedDiff = """
        diff --git a/\(path) b/\(path)
        --- a/\(path)
        +++ b/\(path)
        @@ -21,3 +21,3 @@
         pay_6()
        -pay_7()
        +pay_7_updated_in_pr()
         pay_8()
        """

        let hitOutput = PRWorkflowDirectAnalyzer.analyze(
            PRWorkflowDirectAnalyzer.Input(
                diffText: shiftedDiff,
                scenarios: [scenario],
                baseFiles: [path: baseContent],
                headFiles: [path: headShiftedContent],
                originFilesByPathAndHash: [path: [originContent.sha256: originContent]]
            )
        )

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
        let unshiftedDiff = """
        diff --git a/\(path) b/\(path)
        --- a/\(path)
        +++ b/\(path)
        @@ -6,3 +6,3 @@
         prepended_helper_6()
        -prepended_helper_7()
        +prepended_helper_7_modified()
         prepended_helper_8()
        """

        let noHitOutput = PRWorkflowDirectAnalyzer.analyze(
            PRWorkflowDirectAnalyzer.Input(
                diffText: unshiftedDiff,
                scenarios: [scenario],
                baseFiles: [path: baseContent],
                headFiles: [path: headUnshiftedContent],
                originFilesByPathAndHash: [path: [originContent.sha256: originContent]]
            )
        )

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
        let diff = """
        diff --git a/\(path) b/\(path)
        --- a/\(path)
        +++ b/\(path)
        @@ -5,3 +5,3 @@
         rewritten_ship_5()
        -rewritten_ship_6()
        +rewritten_ship_6_edited()
         rewritten_ship_7()
        """

        let scenario = makeScenario(
            id: "wf-shipping",
            title: "Shipping Quote",
            stepID: "step-quote",
            stepTitle: "Quote Rate",
            sources: [.init(path: path, line: 5, endLine: 8)],
            sourceHashes: [path: originContent.sha256]
        )

        // Case A: Origin revision unavailable
        let noOriginOutput = PRWorkflowDirectAnalyzer.analyze(
            PRWorkflowDirectAnalyzer.Input(
                diffText: diff,
                scenarios: [scenario],
                baseFiles: [path: baseContent],
                headFiles: [path: headContent],
                originFilesByPathAndHash: [:]
            )
        )

        XCTAssertTrue(noOriginOutput.directHits.isEmpty, "Unverified stale citation must omit raw line-number overlap")
        XCTAssertEqual(noOriginOutput.incompleteWorkflows.count, 1)
        XCTAssertEqual(noOriginOutput.incompleteWorkflows[0].workflowID, "wf-shipping")
        XCTAssertFalse(noOriginOutput.staleEvidence.isEmpty)
        let noOriginReport = makeReport(from: noOriginOutput)
        XCTAssertFalse(noOriginReport.coverageComplete)
        XCTAssertNil(noOriginReport.emptyStateMessage)

        // Case B: Origin IS available, but body was heavily rewritten so LineRangeMapper rejects it
        let rewrittenOutput = PRWorkflowDirectAnalyzer.analyze(
            PRWorkflowDirectAnalyzer.Input(
                diffText: diff,
                scenarios: [scenario],
                baseFiles: [path: baseContent],
                headFiles: [path: headContent],
                originFilesByPathAndHash: [path: [originContent.sha256: originContent]]
            )
        )

        XCTAssertTrue(rewrittenOutput.directHits.isEmpty, "Heavily rewritten unmappable body must omit raw line-number overlap")
        XCTAssertEqual(rewrittenOutput.incompleteWorkflows.count, 1)
        XCTAssertTrue(rewrittenOutput.verifiedStepRanges.isEmpty)
        let rewrittenReport = makeReport(from: rewrittenOutput)
        XCTAssertFalse(rewrittenReport.coverageComplete)
        XCTAssertNil(rewrittenReport.emptyStateMessage)
    }

    // MARK: - 8. Partial Coverage Still Shows Confirmed Direct Hits

    func testPartialCoverageShowsConfirmedHitsAlongsideIncompleteWorkflows() {
        let pathA = "Sources/WorkflowA.swift"
        let pathB = "Sources/WorkflowB.swift"

        let baseLinesA = makeLines(12, prefix: "alpha")
        var headLinesA = baseLinesA
        headLinesA[4] = "alpha_5_changed()"
        let baseA = makeContent(path: pathA, lines: baseLinesA)
        let headA = makeContent(path: pathA, lines: headLinesA)

        let baseB = makeContent(path: pathB, lines: makeLines(12, prefix: "beta_current"))
        let staleHashB = makeContent(path: pathB, lines: makeLines(12, prefix: "beta_ancient")).sha256

        let diff = """
        diff --git a/\(pathA) b/\(pathA)
        --- a/\(pathA)
        +++ b/\(pathA)
        @@ -4,3 +4,3 @@
         alpha_4()
        -alpha_5()
        +alpha_5_changed()
         alpha_6()
        """

        let workflowA = makeScenario(
            id: "wf-a",
            title: "Alpha Flow",
            stepID: "step-a",
            stepTitle: "Run Alpha",
            sources: [.init(path: pathA, line: 4, endLine: 6)],
            sourceHashes: [pathA: baseA.sha256]
        )
        let workflowB = makeScenario(
            id: "wf-b",
            title: "Beta Flow",
            stepID: "step-b",
            stepTitle: "Run Beta",
            sources: [.init(path: pathB, line: 3, endLine: 5)],
            sourceHashes: [pathB: staleHashB]
        )

        let output = PRWorkflowDirectAnalyzer.analyze(
            PRWorkflowDirectAnalyzer.Input(
                diffText: diff,
                scenarios: [workflowA, workflowB],
                baseFiles: [pathA: baseA, pathB: baseB],
                headFiles: [pathA: headA, pathB: baseB]
            )
        )

        XCTAssertEqual(output.evaluatedWorkflowCount, 2)
        XCTAssertTrue(output.directHits.contains { $0.workflowID == "wf-a" && $0.stepID == "step-a" })
        XCTAssertFalse(output.directHits.contains { $0.workflowID == "wf-b" })
        XCTAssertEqual(output.incompleteWorkflows.map(\.workflowID), ["wf-b"])

        let report = makeReport(from: output)
        XCTAssertFalse(report.coverageComplete)
        XCTAssertFalse(report.directHits.isEmpty)
        XCTAssertNil(report.emptyStateMessage)
    }

    // MARK: - 9. Complete Coverage With No Hits Produces Exact Empty-State Message

    func testCompleteCoverageWithNoHitsSetsNoAffectedWorkflowsMessage() {
        let citedPath = "Sources/Cited.swift"
        let otherPath = "Sources/Other.swift"

        let citedContent = makeContent(path: citedPath, lines: makeLines(15, prefix: "cited"))
        let scenario = makeScenario(
            id: "wf-clean",
            title: "Clean Workflow",
            stepID: "step-clean",
            stepTitle: "Clean Step",
            sources: [.init(path: citedPath, line: 2, endLine: 6)],
            sourceHashes: [citedPath: citedContent.sha256]
        )

        let diff = """
        diff --git a/\(otherPath) b/\(otherPath)
        --- a/\(otherPath)
        +++ b/\(otherPath)
        @@ -1,3 +1,3 @@
         other_1()
        -other_2()
        +other_2_updated()
         other_3()
        """

        let output = PRWorkflowDirectAnalyzer.analyze(
            PRWorkflowDirectAnalyzer.Input(
                diffText: diff,
                scenarios: [scenario],
                baseFiles: [citedPath: citedContent],
                headFiles: [citedPath: citedContent]
            )
        )

        XCTAssertEqual(output.evaluatedWorkflowCount, 1)
        XCTAssertTrue(output.directHits.isEmpty)
        XCTAssertTrue(output.incompleteWorkflows.isEmpty)
        XCTAssertTrue(output.staleEvidence.isEmpty)
        XCTAssertEqual(output.verifiedStepRanges.first?.verification, .verifiedBoth)
        XCTAssertEqual(output.verifiedStepRanges.first?.isStale, false)

        let report = makeReport(from: output)
        XCTAssertTrue(report.coverageComplete)
        XCTAssertEqual(report.emptyStateMessage, "No affected workflows found")
    }

    // MARK: - 10. Patch-Only Fallback (revisionsAvailable: false)

    func testPatchOnlyFallbackMarksIncompleteOmitsOverlapAndSuppressesEmptyState() {
        let path = "Sources/Router.swift"
        let content = makeContent(path: path, lines: makeLines(15, prefix: "route"))
        let diff = """
        diff --git a/\(path) b/\(path)
        --- a/\(path)
        +++ b/\(path)
        @@ -4,3 +4,3 @@
         route_4()
        -route_5()
        +route_5_changed()
         route_6()
        """

        let scenario = makeScenario(
            id: "wf-router",
            title: "Request Routing",
            stepID: "step-route",
            stepTitle: "Dispatch Route",
            sources: [.init(path: path, line: 4, endLine: 6)],
            sourceHashes: [path: content.sha256]
        )

        let output = PRWorkflowDirectAnalyzer.analyze(
            PRWorkflowDirectAnalyzer.Input(
                diffText: diff,
                scenarios: [scenario],
                baseFiles: [:],
                headFiles: [:],
                revisionsAvailable: false
            )
        )

        XCTAssertEqual(output.evaluatedWorkflowCount, 1)
        XCTAssertTrue(output.directHits.isEmpty)
        XCTAssertTrue(output.verifiedStepRanges.isEmpty)
        XCTAssertEqual(output.incompleteWorkflows.count, 1)
        XCTAssertTrue(output.incompleteWorkflows[0].gaps.allSatisfy { $0.reason.contains("patch-only") })
        XCTAssertFalse(output.staleEvidence.isEmpty)

        let report = makeReport(from: output, revisionsAvailable: false)
        XCTAssertFalse(report.coverageComplete)
        XCTAssertNil(report.emptyStateMessage)
    }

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

    // MARK: - 12. Deduplication, Edge Citations, Renames, Added Files & Missing Hashes

    func testDeduplicationPrefersOriginalOverTranslationAndLatestCreatedAt() {
        let path = "Sources/Service.swift"
        let baseLines = makeLines(10, prefix: "svc")
        var headLines = baseLines
        headLines[2] = "svc_3_new()"
        let baseContent = makeContent(path: path, lines: baseLines)
        let headContent = makeContent(path: path, lines: headLines)
        let diff = """
        diff --git a/\(path) b/\(path)
        --- a/\(path)
        +++ b/\(path)
        @@ -2,3 +2,3 @@
         svc_2()
        -svc_3()
        +svc_3_new()
         svc_4()
        """

        let olderOriginal = makeScenario(
            id: "wf-1",
            originalID: nil,
            title: "Service Flow",
            createdAt: Date(timeIntervalSince1970: 1_000),
            stepID: "step-old",
            stepTitle: "Old Step",
            sources: [.init(path: path, line: 2, endLine: 4)],
            sourceHashes: [path: baseContent.sha256]
        )
        let newerOriginal = makeScenario(
            id: "wf-1",
            originalID: nil,
            title: "Service Flow",
            createdAt: Date(timeIntervalSince1970: 2_000),
            stepID: "step-new",
            stepTitle: "New Step",
            sources: [.init(path: path, line: 2, endLine: 4)],
            sourceHashes: [path: baseContent.sha256]
        )
        let translatedLater = makeScenario(
            id: "wf-1-ru",
            originalID: "wf-1",
            title: "Сервисный поток",
            createdAt: Date(timeIntervalSince1970: 3_000),
            stepID: "step-ru",
            stepTitle: "Шаг",
            sources: [.init(path: path, line: 2, endLine: 4)],
            sourceHashes: [path: baseContent.sha256]
        )

        let output = PRWorkflowDirectAnalyzer.analyze(
            PRWorkflowDirectAnalyzer.Input(
                diffText: diff,
                scenarios: [translatedLater, olderOriginal, newerOriginal],
                baseFiles: [path: baseContent],
                headFiles: [path: headContent]
            )
        )

        XCTAssertEqual(output.evaluatedWorkflowCount, 1)
        XCTAssertTrue(output.directHits.allSatisfy { $0.workflowID == "wf-1" && $0.workflowTitle == "Service Flow" })
        XCTAssertTrue(output.directHits.contains { $0.stepID == "step-new" })
        XCTAssertFalse(output.directHits.contains { $0.stepID == "step-ru" || $0.stepID == "step-old" })
    }

    func testEdgeCitationsProduceDirectHitsAndCoverageGapsAndDeduplicateWithNodes() {
        let nodePath = "Sources/Node.swift"
        let edgePath = "Sources/Handoff.swift"
        let missingHashPath = "Sources/NoHash.swift"

        let nodeContent = makeContent(path: nodePath, lines: makeLines(10, prefix: "node"))
        let edgeBaseLines = makeLines(10, prefix: "handoff")
        var edgeHeadLines = edgeBaseLines
        edgeHeadLines[4] = "handoff_5_changed()"
        let edgeBase = makeContent(path: edgePath, lines: edgeBaseLines)
        let edgeHead = makeContent(path: edgePath, lines: edgeHeadLines)

        let diff = """
        diff --git a/\(edgePath) b/\(edgePath)
        --- a/\(edgePath)
        +++ b/\(edgePath)
        @@ -4,3 +4,3 @@
         handoff_4()
        -handoff_5()
        +handoff_5_changed()
         handoff_6()
        """

        let graph = ProcessGraph(
            title: "Handoff Flow",
            question: "How does handoff work?",
            takeaway: "External calls internal.",
            nodes: [
                ProcessGraph.Node(
                    id: "ext", kind: .external, title: "Webhook", symbol: "",
                    explanation: "External caller", input: "HTTP", output: "Event",
                    sources: []
                ),
                ProcessGraph.Node(
                    id: "handler", kind: .action, title: "Handle Event", symbol: "handleEvent",
                    explanation: "Handles event", input: "Event", output: "Result",
                    sources: [.init(path: nodePath, line: 1, endLine: 3)]
                ),
            ],
            edges: [
                // External -> handler: attributed to edge.to ("handler")
                ProcessGraph.Edge(
                    id: "e-ext", from: "ext", to: "handler", label: "Invoke",
                    sources: [.init(path: edgePath, line: 4, endLine: 6)]
                ),
                // Missing hash on edge source -> creates coverage gap
                ProcessGraph.Edge(
                    id: "e-gap", from: "handler", to: "ext", kind: .return, label: "Respond",
                    sources: [.init(path: missingHashPath, line: 2, endLine: 3)]
                ),
            ]
        )
        let scenario = ProcessScenario(
            id: "wf-handoff",
            graph: graph,
            signatures: [:],
            sourceHashes: [
                nodePath: nodeContent.sha256,
                edgePath: edgeBase.sha256,
            ]
        )

        let output = PRWorkflowDirectAnalyzer.analyze(
            PRWorkflowDirectAnalyzer.Input(
                diffText: diff,
                scenarios: [scenario],
                baseFiles: [nodePath: nodeContent, edgePath: edgeBase],
                headFiles: [nodePath: nodeContent, edgePath: edgeHead]
            )
        )

        XCTAssertEqual(output.directHits.count, 1)
        XCTAssertEqual(output.directHits[0].stepID, "handler")
        XCTAssertEqual(output.directHits[0].citedPath, edgePath)
        XCTAssertEqual(output.incompleteWorkflows.count, 1)
        XCTAssertEqual(output.incompleteWorkflows[0].gaps.first?.path, missingHashPath)
    }

    func testRenamedAndAddedFilesProduceAccurateDirectHits() {
        let oldPath = "Sources/OldWorker.swift"
        let newPath = "Sources/NewWorker.swift"
        let addedPath = "Sources/NewStep.swift"

        let workerBaseLines = makeLines(15, prefix: "worker")
        var workerHeadLines = workerBaseLines
        workerHeadLines[5] = "worker_6_renamed_and_edited()"
        let workerBase = makeContent(path: oldPath, lines: workerBaseLines)
        let workerHead = makeContent(path: newPath, lines: workerHeadLines)

        let addedHead = makeContent(path: addedPath, lines: makeLines(8, prefix: "added"))

        let diff = """
        diff --git a/\(oldPath) b/\(newPath)
        similarity index 92%
        rename from \(oldPath)
        rename to \(newPath)
        --- a/\(oldPath)
        +++ b/\(newPath)
        @@ -5,3 +5,3 @@
         worker_5()
        -worker_6()
        +worker_6_renamed_and_edited()
         worker_7()
        diff --git a/\(addedPath) b/\(addedPath)
        new file mode 100644
        index 0000000..1111111
        --- /dev/null
        +++ b/\(addedPath)
        @@ -0,0 +1,8 @@
        +added_1()
        +added_2()
        +added_3()
        +added_4()
        +added_5()
        +added_6()
        +added_7()
        +added_8()
        """

        let renamedScenario = makeScenario(
            id: "wf-renamed",
            title: "Worker Flow",
            stepID: "step-worker",
            stepTitle: "Run Worker",
            sources: [.init(path: oldPath, line: 5, endLine: 8)],
            sourceHashes: [oldPath: workerBase.sha256]
        )
        let addedScenario = makeScenario(
            id: "wf-added",
            title: "New Feature Flow",
            stepID: "step-new",
            stepTitle: "New Step",
            sources: [.init(path: addedPath, line: 2, endLine: 5)],
            sourceHashes: [addedPath: addedHead.sha256]
        )

        let output = PRWorkflowDirectAnalyzer.analyze(
            PRWorkflowDirectAnalyzer.Input(
                diffText: diff,
                scenarios: [renamedScenario, addedScenario],
                baseFiles: [oldPath: workerBase],
                headFiles: [newPath: workerHead, addedPath: addedHead]
            )
        )

        XCTAssertTrue(output.incompleteWorkflows.isEmpty)

        let renamedHit = output.directHits.first { $0.workflowID == "wf-renamed" && $0.stepID == "step-worker" }
        XCTAssertEqual(renamedHit?.diff.path, newPath)
        XCTAssertEqual(renamedHit?.diff.line, 6)
        XCTAssertEqual(renamedHit?.diff.endLine, 6)
        XCTAssertEqual(renamedHit?.diff.deleted, false)

        let addedHit = output.directHits.first { $0.workflowID == "wf-added" && $0.stepID == "step-new" }
        XCTAssertEqual(addedHit?.verification, .verifiedHead)
        XCTAssertEqual(addedHit?.diff.path, addedPath)
        XCTAssertEqual(addedHit?.diff.line, 2)
        XCTAssertEqual(addedHit?.diff.endLine, 5)
        XCTAssertEqual(addedHit?.diff.deleted, false)
    }

    func testUnchangedContextBetweenTwoChangeBlocksInSameHunkDoesNotHit() {
        let path = "Sources/Pipeline.swift"
        let baseLines = makeLines(20, prefix: "pipe")
        var headLines = baseLines
        headLines[4] = "pipe_5_modified()"
        headLines[10] = "pipe_11_modified()"
        let baseContent = makeContent(path: path, lines: baseLines)
        let headContent = makeContent(path: path, lines: headLines)

        // Both edits live inside one single hunk, separated by unchanged context lines 6...10.
        let diff = """
        diff --git a/\(path) b/\(path)
        --- a/\(path)
        +++ b/\(path)
        @@ -4,9 +4,9 @@
         pipe_4()
        -pipe_5()
        +pipe_5_modified()
         pipe_6()
         pipe_7()
         pipe_8()
         pipe_9()
         pipe_10()
        -pipe_11()
        +pipe_11_modified()
         pipe_12()
        """

        let scenario = makeScenario(
            id: "wf-middle-context",
            title: "Middle Context",
            stepID: "step-middle",
            stepTitle: "Middle Step",
            sources: [.init(path: path, line: 7, endLine: 9)],
            sourceHashes: [path: baseContent.sha256]
        )

        let output = PRWorkflowDirectAnalyzer.analyze(
            PRWorkflowDirectAnalyzer.Input(
                diffText: diff,
                scenarios: [scenario],
                baseFiles: [path: baseContent],
                headFiles: [path: headContent]
            )
        )

        XCTAssertEqual(output.parsedDiff.first?.hunks.count, 1)
        XCTAssertEqual(output.parsedDiff.first?.hunks.first?.changeBlocks.count, 2)
        XCTAssertTrue(output.incompleteWorkflows.isEmpty)
        XCTAssertTrue(output.directHits.isEmpty, "Unchanged lines between two change blocks in the same hunk must not hit")
    }

    func testMappedHeadOnAddedFileAndNonGitMultiFileDiff() {
        let addedPath = "Sources/NewFeature.swift"
        let originLines = makeLines(10, prefix: "feat")
        let headLines = makeLines(5, prefix: "imports") + originLines
        let originContent = makeContent(path: addedPath, lines: originLines)
        let headContent = makeContent(path: addedPath, lines: headLines)

        // Non-git unified diff (no `diff --git` header) with two files back to back
        let diff = """
        --- /dev/null
        +++ b/\(addedPath)
        @@ -0,0 +1,15 @@
        +imports_1()
        +imports_2()
        +imports_3()
        +imports_4()
        +imports_5()
        +feat_1()
        +feat_2()
        +feat_3()
        +feat_4()
        +feat_5()
        +feat_6()
        +feat_7()
        +feat_8()
        +feat_9()
        +feat_10()
        --- a/Sources/Other.swift
        +++ b/Sources/Other.swift
        @@ -1,2 +1,2 @@
         keep
        -old
        +new
        """

        let scenario = makeScenario(
            id: "wf-added-stale",
            title: "Added Stale Flow",
            stepID: "step-feat",
            stepTitle: "Run Feature",
            sources: [.init(path: addedPath, line: 3, endLine: 6)],
            sourceHashes: [addedPath: originContent.sha256]
        )

        let output = PRWorkflowDirectAnalyzer.analyze(
            PRWorkflowDirectAnalyzer.Input(
                diffText: diff,
                scenarios: [scenario],
                baseFiles: [:],
                headFiles: [addedPath: headContent],
                originFilesByPathAndHash: [addedPath: [originContent.sha256: originContent]]
            )
        )

        XCTAssertEqual(output.parsedDiff.count, 2)
        XCTAssertTrue(output.incompleteWorkflows.isEmpty)
        let hit = output.directHits.first { $0.stepID == "step-feat" }
        XCTAssertEqual(hit?.verification, .mappedHead)
        XCTAssertEqual(hit?.isStale, true)
        XCTAssertEqual(hit?.diff.path, addedPath)
        XCTAssertEqual(hit?.diff.line, 8)
        XCTAssertEqual(hit?.diff.endLine, 11)
    }

    func testMissingSourceHashOmitsOverlapAndRecordsCoverageGap() {
        let path = "Sources/NoHashNode.swift"
        let baseLines = makeLines(10, prefix: "nh")
        var headLines = baseLines
        headLines[2] = "nh_3_edited()"
        let baseContent = makeContent(path: path, lines: baseLines)
        let headContent = makeContent(path: path, lines: headLines)

        let diff = """
        diff --git a/\(path) b/\(path)
        --- a/\(path)
        +++ b/\(path)
        @@ -2,3 +2,3 @@
         nh_2()
        -nh_3()
        +nh_3_edited()
         nh_4()
        """

        let scenario = makeScenario(
            id: "wf-no-hash",
            title: "No Hash Flow",
            stepID: "step-nh",
            stepTitle: "No Hash Step",
            sources: [.init(path: path, line: 2, endLine: 4)],
            sourceHashes: [:]
        )

        let output = PRWorkflowDirectAnalyzer.analyze(
            PRWorkflowDirectAnalyzer.Input(
                diffText: diff,
                scenarios: [scenario],
                baseFiles: [path: baseContent],
                headFiles: [path: headContent]
            )
        )

        XCTAssertTrue(output.directHits.isEmpty)
        XCTAssertTrue(output.verifiedStepRanges.isEmpty)
        XCTAssertEqual(output.incompleteWorkflows.count, 1)
        XCTAssertNil(makeReport(from: output).emptyStateMessage)
    }
}
