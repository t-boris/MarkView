import XCTest
@testable import MarkViewCore

extension PRWorkflowDirectAnalyzerTests {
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

        let diff = PRDiffFixtures.partialCoverageShowsConfirmedHitsAlongsideIncompleteWorkflows

        let workflowA = makeScenario(
            Flow(
                id: "wf-a",
                title: "Alpha Flow",
                stepID: "step-a",
                stepTitle: "Run Alpha"),
            sources: [.init(path: pathA, line: 4, endLine: 6)],
            sourceHashes: [pathA: baseA.sha256]
        )
        let workflowB = makeScenario(
            Flow(
                id: "wf-b",
                title: "Beta Flow",
                stepID: "step-b",
                stepTitle: "Run Beta"),
            sources: [.init(path: pathB, line: 3, endLine: 5)],
            sourceHashes: [pathB: staleHashB]
        )

        let output = analyze(diff, [workflowA, workflowB], PRRevisionFiles(base: [pathA: baseA, pathB: baseB], head: [pathA: headA, pathB: baseB]))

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

        let citedContent = makeContent(path: citedPath, lines: makeLines(15, prefix: "cited"))
        let scenario = makeScenario(
            Flow(
                id: "wf-clean",
                title: "Clean Workflow",
                stepID: "step-clean",
                stepTitle: "Clean Step"),
            sources: [.init(path: citedPath, line: 2, endLine: 6)],
            sourceHashes: [citedPath: citedContent.sha256]
        )

        let diff = PRDiffFixtures.completeCoverageWithNoHitsSetsNoAffectedWorkflowsMessage

        let output = analyze(diff, [scenario], PRRevisionFiles(base: [citedPath: citedContent], head: [citedPath: citedContent]))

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
        let diff = PRDiffFixtures.patchOnlyFallbackMarksIncompleteOmitsOverlapAndSuppressesEmptyState

        let scenario = makeScenario(
            Flow(
                id: "wf-router",
                title: "Request Routing",
                stepID: "step-route",
                stepTitle: "Dispatch Route"),
            sources: [.init(path: path, line: 4, endLine: 6)],
            sourceHashes: [path: content.sha256]
        )

        let output = analyze(diff, [scenario], PRRevisionFiles(available: false))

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
}
