import Foundation
import MarkViewCore
import XCTest
@testable import MarkView

extension CockpitUnattendedReliabilityHostTests {
    func testInterruptedRunPreservesRealReasonPassedStepsAndIgnoresQASummaryDrift() throws {
        let step1 = CockpitStep(title: "Inventory issues", agent: "Claude Code", assignment: "Inventory", completionCondition: "Done")
        let step2 = CockpitStep(title: "Run dev scenario", agent: "Claude Code", assignment: "Run QA", completionCondition: "Done")
        let step3 = CockpitStep(title: "Fix issues", agent: "Claude Code", assignment: "Fix", completionCondition: "Done")
        let plan = CockpitPlan(
            goal: "Resolve issues on dev",
            controls: CockpitControls(),
            scenarios: [],
            steps: [step1, step2, step3],
            successCriteria: ["Done"],
            unavailableOutcomes: [],
            alternatives: []
        )
        let approval = try XCTUnwrap(CockpitApproval(plan: plan, productionConfirmed: false))
        var run = CockpitRun(plan: plan)
        XCTAssertTrue(run.start(approval: approval, at: 0))
        XCTAssertTrue(run.complete(stepID: step1.id, .init(passed: true, detail: "Inventory complete", build: "")))

        let actualCause = "The approved QA plan changed; review and approve the new plan."
        run.prepareAfterRestart(reason: actualCause, appClosed: false)

        XCTAssertEqual(run.waitingReason, actualCause)
        XCTAssertEqual(run.steps[1].status, .interrupted)
        XCTAssertEqual(run.steps[1].detail, actualCause)
        let handoff = run.effectivePauseHandoff
        XCTAssertEqual(handoff.causeSummary, actualCause)
        XCTAssertTrue(handoff.recommendedActions.contains(.retryStep))
        XCTAssertTrue(handoff.recommendedActions.contains(.openPlanForReview))
        XCTAssertTrue(handoff.recommendedActions.contains(.endRun))

        // Continuing from step 2 (retry) or step 3 (skip) keeps previously passed step 1 as passed.
        var retried = run
        XCTAssertTrue(retried.continueAfterInterruption(plan: plan, approval: approval, at: 1))
        XCTAssertEqual(retried.steps[0].status, .passed)
        XCTAssertEqual(retried.steps[1].status, .running)

        var skipped = run
        XCTAssertTrue(skipped.continueAfterInterruption(plan: plan, approval: approval, at: 2))
        XCTAssertEqual(skipped.steps[0].status, .passed)
        XCTAssertEqual(skipped.steps[1].status, .skipped)
        XCTAssertEqual(skipped.steps[2].status, .running)

        checkQAPlanMatchIgnoresSummaryDrift()
    }

    private func checkQAPlanMatchIgnoresSummaryDrift() {
        // QA executable plan match ignores non-executable summary/timestamp drift in exactPlan.
        let approvedReview = CockpitQAReview(
            scenarioID: "scenario", targetID: "development", fingerprint: "abc123",
            production: false, exactPlan: "{\"updated\":1}", dataChangingActions: [], productionConfirmationRequired: false
        )
        let refreshedSummaryReview = CockpitQAReview(
            scenarioID: "scenario", targetID: "development", fingerprint: "abc123",
            production: false, exactPlan: "{\"updated\":2,\"summary\":\"new\"}", dataChangingActions: [], productionConfirmationRequired: false
        )
        let changedFingerprintReview = CockpitQAReview(
            scenarioID: "scenario", targetID: "development", fingerprint: "def456",
            production: false, exactPlan: "{\"updated\":2}", dataChangingActions: [], productionConfirmationRequired: false
        )
        XCTAssertTrue(approvedReview.matchesApprovedExecutablePlan(refreshedSummaryReview))
        XCTAssertFalse(approvedReview.matchesApprovedExecutablePlan(changedFingerprintReview))
    }

    func testCockpitMarkdownParserHandlesHeadingsListsTablesCodeBlocksAndEscapedPipes() {
        let report = """
        STEP RESULT: PASSED. Read-only inventory.

        ## ACCESS CHECKS
        - `gh auth status`: YES
        - Working tree: clean

        ## A. OPEN MARKVIEW BUGS (2)
        | ID | Title | Classification |
        |---|---|---|
        | BUG-741 | Test packages (`a | b`) | needs data change |
        | BUG-750 | Category \\| locale | wont-fix |

        1. First action
        2. Second action

        > Supervisor note

        ```bash
        git status --short
        ```
        """

        let blocks = CockpitMarkdownBlock.parse(report)
        XCTAssertEqual(blocks.count, 8)
        XCTAssertEqual(blocks[0], .paragraph("STEP RESULT: PASSED. Read-only inventory."))
        XCTAssertEqual(blocks[1], .heading(level: 2, text: "ACCESS CHECKS"))
        XCTAssertEqual(blocks[2], .bulletList(["`gh auth status`: YES", "Working tree: clean"]))
        XCTAssertEqual(blocks[3], .heading(level: 2, text: "A. OPEN MARKVIEW BUGS (2)"))
        XCTAssertEqual(blocks[4], .table(
            headers: ["ID", "Title", "Classification"],
            rows: [
                ["BUG-741", "Test packages (`a | b`)", "needs data change"],
                ["BUG-750", "Category | locale", "wont-fix"],
            ]
        ))
        XCTAssertEqual(blocks[5], .orderedList([
            .init(number: "1", text: "First action"),
            .init(number: "2", text: "Second action"),
        ]))
        XCTAssertEqual(blocks[6], .blockquote("Supervisor note"))
        XCTAssertEqual(blocks[7], .codeBlock(language: "bash", code: "git status --short"))
    }

    @MainActor func testHumanReadableTemporalReasonRunContextNoteAndQAPreflight() async throws {
        let raw = "activity error (type: cockpit.run-step, scheduledEventID: 15, startedEventID: 16, identity: 17627@Boris-Studio.local@): host: The approved QA plan changed; review and approve the new plan."
        XCTAssertEqual(
            CockpitExecution.humanReadableReason(raw),
            "The approved QA plan changed; review and approve the new plan."
        )
        XCTAssertEqual(CockpitExecution.humanReadableReason("Simple reason"), "Simple reason")

        let startedAt = Date(timeIntervalSince1970: 1_796_279_056) // 2026-12-03T06:24:16Z
        let contextNote = CockpitAgentAttempt.runContextNote(
            startedAt: startedAt,
            skippedSteps: ["Step 2: Run package scenario on dev as baseline"],
            isFinalStep: true
        )
        XCTAssertTrue(contextNote.contains("Run started at (UTC): 2026-12-03T06:24:16Z"))
        XCTAssertTrue(contextNote.contains("Steps explicitly skipped by the owner: Step 2: Run package scenario on dev as baseline"))
        XCTAssertTrue(contextNote.contains("already fixed on the default branch"))

        // QA preflight check catches stale scenario.json on disk before running the step agent.
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("cockpit-preflight-" + UUID().uuidString)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }

        let node = QANode(id: "check", kind: .check, title: "Check", detail: "Check", changesData: .no, api: QAAPIRequest(path: "/health"))
        var scenario = QAScenario(
            id: "dev-smoke", title: "Dev Smoke", goal: "Check dev", appKind: .api,
            apps: [QAApp(id: "app", name: "App")],
            targets: [QATarget(id: "dev", kind: .development, name: "Dev", locations: ["app": QALocation(url: "https://dev.example.com")])],
            actors: [QAActor(id: "client", name: "Client", app: "app", createTestAccount: false)],
            nodes: [node], start: node.id,
            created: startedAt, updated: startedAt
        )
        scenario.selected = scenario.enumerateBranches().branches.map(\.id)
        try QAStore.saveScenario(scenario, root: root)

        let review = try CockpitQAReviewBuilder.make(scenario: scenario, targetID: "dev", savedLogins: [])
        let qaStep = CockpitStep(title: "Run QA", agent: "Claude Code", assignment: "Run QA", completionCondition: "Done", qaScenarioID: scenario.id)
        let verifyStep = CockpitStep(title: "Verify", agent: "Claude Code", assignment: "Verify", completionCondition: "Done")
        var plan = CockpitPlan(
            goal: "Test", controls: CockpitControls(), scenarios: [scenario.id], steps: [qaStep, verifyStep],
            successCriteria: ["Done"], unavailableOutcomes: [], alternatives: []
        )
        plan.qaReviews = [review]

        let cleanResult = await CockpitQAAttempt.preflightCheck(root: root, plan: plan, scenarioID: scenario.id, productionConfirmed: false, savedLogins: [])
        XCTAssertNil(cleanResult)

        // Mutate executable node on disk and confirm preflight catches it immediately.
        scenario.nodes[0].detail = "Updated health check assertion"
        try QAStore.saveScenario(scenario, root: root)
        let staleResult = await CockpitQAAttempt.preflightCheck(root: root, plan: plan, scenarioID: scenario.id, productionConfirmed: false, savedLogins: [])
        XCTAssertNotNil(staleResult)
        XCTAssertTrue(staleResult?.contains("changed on disk") == true, staleResult ?? "")

        // Planner system prompt keeps plans proportional and QA opt-in without self-contradictory QA assignments.
        XCTAssertTrue(CockpitPlanning.systemPrompt.contains("Keep the plan minimal and proportional"))
        XCTAssertTrue(CockpitPlanning.systemPrompt.contains("never attach a QA scenario merely because one exists"))
        XCTAssertTrue(CockpitPlanning.systemPrompt.contains("do not instruct the agent to manually run the scenario steps"))
    }
}
