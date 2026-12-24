import XCTest
@testable import MarkViewCore

extension PRWorkflowDirectAnalyzerTests {
    // MARK: - 12. Deduplication, Edge Citations, Renames, Added Files & Missing Hashes

    func testDeduplicationPrefersOriginalOverTranslationAndLatestCreatedAt() {
        let path = "Sources/Service.swift"
        let baseLines = makeLines(10, prefix: "svc")
        var headLines = baseLines
        headLines[2] = "svc_3_new()"
        let baseContent = makeContent(path: path, lines: baseLines)
        let headContent = makeContent(path: path, lines: headLines)
        let diff = PRDiffFixtures.deduplicationPrefersOriginalOverTranslationAndLatestCreatedAt

        let olderOriginal = makeScenario(
            Flow(
                id: "wf-1",
                title: "Service Flow",
                createdAt: Date(timeIntervalSince1970: 1_000),
                stepID: "step-old",
                stepTitle: "Old Step"),
            sources: [.init(path: path, line: 2, endLine: 4)],
            sourceHashes: [path: baseContent.sha256]
        )
        let newerOriginal = makeScenario(
            Flow(
                id: "wf-1",
                title: "Service Flow",
                createdAt: Date(timeIntervalSince1970: 2_000),
                stepID: "step-new",
                stepTitle: "New Step"),
            sources: [.init(path: path, line: 2, endLine: 4)],
            sourceHashes: [path: baseContent.sha256]
        )
        let translatedLater = makeScenario(
            Flow(
                id: "wf-1-ru",
                originalID: "wf-1",
                title: "Сервисный поток",
                createdAt: Date(timeIntervalSince1970: 3_000),
                stepID: "step-ru",
                stepTitle: "Шаг"),
            sources: [.init(path: path, line: 2, endLine: 4)],
            sourceHashes: [path: baseContent.sha256]
        )

        let output = analyze(diff, [translatedLater, olderOriginal, newerOriginal], PRRevisionFiles(base: [path: baseContent], head: [path: headContent]))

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

        let diff = PRDiffFixtures.edgeCitationsProduceDirectHitsAndCoverageGapsAndDeduplicateWithNodes

        let graph = PRGraphFixtures.edgeCitationsProduceDirectHitsAndCoverageGapsAndDeduplicateWithNodes(nodePath: nodePath, edgePath: edgePath, missingHashPath: missingHashPath)
        let scenario = ProcessScenario(
            id: "wf-handoff",
            graph: graph,
            signatures: [:],
            sourceHashes: [
                nodePath: nodeContent.sha256,
                edgePath: edgeBase.sha256,
            ]
        )

        let output = analyze(diff, [scenario], PRRevisionFiles(
                    base: [nodePath: nodeContent, edgePath: edgeBase],
                    head: [nodePath: nodeContent, edgePath: edgeHead]
                ))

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

        let diff = PRDiffFixtures.renamedAndAddedFilesProduceAccurateDirectHits

        let renamedScenario = makeScenario(
            Flow(
                id: "wf-renamed",
                title: "Worker Flow",
                stepID: "step-worker",
                stepTitle: "Run Worker"),
            sources: [.init(path: oldPath, line: 5, endLine: 8)],
            sourceHashes: [oldPath: workerBase.sha256]
        )
        let addedScenario = makeScenario(
            Flow(
                id: "wf-added",
                title: "New Feature Flow",
                stepID: "step-new",
                stepTitle: "New Step"),
            sources: [.init(path: addedPath, line: 2, endLine: 5)],
            sourceHashes: [addedPath: addedHead.sha256]
        )

        let output = analyze(diff, [renamedScenario, addedScenario], PRRevisionFiles(base: [oldPath: workerBase], head: [newPath: workerHead, addedPath: addedHead]))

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
        let diff = PRDiffFixtures.unchangedContextBetweenTwoChangeBlocksInSameHunkDoesNotHit

        let scenario = makeScenario(
            Flow(
                id: "wf-middle-context",
                title: "Middle Context",
                stepID: "step-middle",
                stepTitle: "Middle Step"),
            sources: [.init(path: path, line: 7, endLine: 9)],
            sourceHashes: [path: baseContent.sha256]
        )

        let output = analyze(diff, [scenario], PRRevisionFiles(base: [path: baseContent], head: [path: headContent]))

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
        let diff = PRDiffFixtures.mappedHeadOnAddedFileAndNonGitMultiFileDiff

        let scenario = makeScenario(
            Flow(
                id: "wf-added-stale",
                title: "Added Stale Flow",
                stepID: "step-feat",
                stepTitle: "Run Feature"),
            sources: [.init(path: addedPath, line: 3, endLine: 6)],
            sourceHashes: [addedPath: originContent.sha256]
        )

        let output = analyze(diff, [scenario], PRRevisionFiles(
                    head: [addedPath: headContent],
                    originByPathAndHash: [addedPath: [originContent.sha256: originContent]]
                ))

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

        let diff = PRDiffFixtures.missingSourceHashOmitsOverlapAndRecordsCoverageGap

        let scenario = makeScenario(
            Flow(
                id: "wf-no-hash",
                title: "No Hash Flow",
                stepID: "step-nh",
                stepTitle: "No Hash Step"),
            sources: [.init(path: path, line: 2, endLine: 4)],
            sourceHashes: [:]
        )

        let output = analyze(diff, [scenario], PRRevisionFiles(base: [path: baseContent], head: [path: headContent]))

        XCTAssertTrue(output.directHits.isEmpty)
        XCTAssertTrue(output.verifiedStepRanges.isEmpty)
        XCTAssertEqual(output.incompleteWorkflows.count, 1)
        XCTAssertNil(makeReport(from: output).emptyStateMessage)
    }
}
