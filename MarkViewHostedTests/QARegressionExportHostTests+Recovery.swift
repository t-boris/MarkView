import Foundation
import Network
import WebKit
import XCTest
@testable import MarkView

extension QARegressionExportHostTests {
    // MARK: - 2. Recovery of incomplete steps from older text-only runs and repair

    func testDraftRecoversIncompleteStepsFromOlderTextOnlyRunAndSupportsRepair() {
        let now = Date(timeIntervalSince1970: 1_790_000_000)
        let scenario = makeWebScenario(targetURL: "http://127.0.0.1:4123/orders", now: now)
        let finding = makeFinding(id: "f-legacy", title: "Save button shows wrong label", time: 5.0)
        let legacyRun = textOnlyRun(scenario: scenario, finding: finding, now: now)

        var draft = QARegressionDraft.make(finding: finding, run: legacyRun, scenario: scenario)

        // Preserves step order (initial open + 3 timeline actions up to finding.time).
        XCTAssertEqual(draft.steps.count, 4)
        XCTAssertEqual(draft.steps.map(\.kind), [.navigate, .click, .fill, .click])
        XCTAssertEqual(draft.steps[1].description, "Click Edit order")
        XCTAssertEqual(draft.steps[2].description, "Fill the order note field")
        XCTAssertEqual(draft.steps[3].description, "Click Save changes")
        XCTAssertTrue(draft.steps.allSatisfy { $0.source == .recoveredFromTimeline })

        // Reports exact missingFields: .locator for clicks, .locator AND .value for fill.
        XCTAssertEqual(draft.steps[0].missingFields, [])
        XCTAssertEqual(draft.steps[1].missingFields, [.locator])
        XCTAssertEqual(draft.steps[2].missingFields, [.locator, .value])
        XCTAssertEqual(draft.steps[3].missingFields, [.locator])
        XCTAssertEqual(draft.incompleteSteps.map(\.index), [1, 2, 3])

        // Even with a measurable expectation, incomplete recovered steps block replay and export.
        draft.expectation = .behavioral(QABehavioralAssertion(
            kind: .hasText,
            locator: uniqueTestId("status-label"),
            expectedValue: "Save draft"
        ))
        XCTAssertFalse(draft.canReplay)
        XCTAssertFalse(draft.canExport)
        XCTAssertTrue(draft.replayBlockingReasons.contains { $0.contains("Missing target locator") })
        XCTAssertTrue(draft.replayBlockingReasons.contains { $0.contains("Missing test value") })

        // Developer repairs steps with stable locators and test value.
        draft.steps[1].locator = QALocatorSpec(strategy: .role, value: "Edit order", role: "button", matchCount: 1, ambiguityResolved: true)
        draft.steps[2].locator = QALocatorSpec(strategy: .label, value: "Order note", matchCount: 1, ambiguityResolved: true)
        draft.steps[2].value = "Deliver after 5pm"
        draft.steps[3].locator = uniqueTestId("save-changes")

        XCTAssertTrue(draft.incompleteSteps.isEmpty)
        XCTAssertTrue(draft.steps.allSatisfy(\.isReplayable))
        XCTAssertTrue(draft.canReplay)
        XCTAssertFalse(draft.canExport, "Export remains blocked until pre-export replay reproduces the failure")
    }

    private func textOnlyRun(scenario: QAScenario, finding: QAFinding, now: Date) -> QARunRecord {
        QARunRecord(
            id: "run-legacy-01",
            scenarioID: scenario.id,
            targetID: "target",
            targetKind: .local,
            selected: ["n1>n2"],
            startedAt: now,
            finishedAt: now,
            timeline: [
                QATimelineEntry(id: 1, time: 0.5, branch: "n1>n2", node: "n1", actor: "user", kind: .preparation, text: "Prepared session"),
                QATimelineEntry(id: 2, time: 1.5, branch: "n1>n2", node: "n1", actor: "user", kind: .action, text: "Click Edit order"),
                QATimelineEntry(id: 3, time: 2.5, branch: "n1>n2", node: "n1", actor: "user", kind: .action, text: "Fill the order note field"),
                QATimelineEntry(id: 4, time: 3.5, branch: "n1>n2", node: "n1", actor: "user", kind: .action, text: "Click Save changes"),
                QATimelineEntry(id: 5, time: 9.0, branch: "n1>n2", node: "n2", actor: "user", kind: .action, text: "Click after finding time")
            ],
            findings: [finding],
            recordedSteps: nil
        )
    }

    // MARK: - 3. Unmeasurable findings stay blocked until assertion or approved visual reference

    func testUnmeasurableFindingStaysBlockedUntilAssertionOrApprovedReference() throws {
        var draft = makeReadyDraft(targetURL: "http://127.0.0.1:4123/buggy", expectation: .none)

        // Default `.none` expectation stays in the QA feed and blocks replay & export.
        XCTAssertEqual(draft.expectation, .none)
        XCTAssertFalse(draft.expectation.isMeasurable)
        XCTAssertFalse(draft.canReplay)
        XCTAssertFalse(draft.canExport)
        XCTAssertTrue(
            draft.replayBlockingReasons.contains { $0.localizedCaseInsensitiveContains("QA feed") },
            "Expected blocking reason to explain finding stays in the QA feed: \(draft.replayBlockingReasons)"
        )
        XCTAssertTrue(
            draft.exportBlockingReasons.contains { $0.localizedCaseInsensitiveContains("QA feed") }
        )
        XCTAssertThrowsError(try QARegressionExporter.generate(from: draft, requireVerified: true)) { error in
            guard case QARegressionExportError.blocked = error else {
                XCTFail("Expected QARegressionExportError.blocked, got \(error)")
                return
            }
        }

        try checkVisualExpectationNeedsApproval(&draft)

        // Specifying a valid behavioral assertion also unlocks replay while keeping export gated on replay.
        draft.expectation = .behavioral(QABehavioralAssertion(
            kind: .hasText,
            locator: uniqueTestId("status-label"),
            expectedValue: "Save draft"
        ))
        XCTAssertTrue(draft.expectation.isMeasurable)
        XCTAssertTrue(draft.canReplay)
        XCTAssertFalse(draft.canExport)
        XCTAssertTrue(
            draft.exportBlockingReasons.contains { $0.localizedCaseInsensitiveContains("replay") }
        )
    }

    /// A reference image unlocks replay only after a person approves it.
    private func checkVisualExpectationNeedsApproval(_ draft: inout QARegressionDraft) throws {
        // Visual expectation with a reference PNG but approved == false stays blocked.
        let samplePNG = try XCTUnwrap(QATestImage.pngData())
        var visual = QAVisualExpectation(
            referenceFileName: "reference.png",
            referenceImagePNG: samplePNG,
            approved: false,
            region: .clip(x: 0, y: 0, width: 120, height: 60),
            rendering: QARenderingSettings(),
            tolerance: QAVisualTolerance()
        )
        draft.expectation = .visual(visual)
        XCTAssertFalse(draft.expectation.isMeasurable)
        XCTAssertFalse(draft.canReplay)
        XCTAssertFalse(draft.canExport)
        XCTAssertTrue(
            draft.replayBlockingReasons.contains { $0.localizedCaseInsensitiveContains("approve") }
        )

        // Approving the visual reference unlocks replay, while export stays blocked until pre-export replay fails.
        visual.approved = true
        visual.approvedAt = Date()
        draft.expectation = .visual(visual)
        XCTAssertTrue(draft.expectation.isMeasurable)
        XCTAssertTrue(draft.canReplay)
        XCTAssertFalse(draft.canExport)
    }

    // MARK: - 4. External setup requirement, project-team maintainer, and fail-fast before browser actions

    func testExternalSetupRequirementMaintainerAndFailFastBeforeBrowserActions() async throws {
        var draft = try externalStateDraft()
        checkExternalStateBlocksReplay(draft)

        // Supply a failing setup command (exit 7) and verify fail-fast before creating any browser driver.
        let projectRoot = try temporaryProjectRoot("markview-qa-setup-fail")
        defer { try? FileManager.default.removeItem(at: projectRoot) }

        draft.setup.command = "echo 'database snapshot missing' >&2; exit 7"
        XCTAssertTrue(draft.canReplay)

        let spyFactory = SpyBrowserDriverFactory()
        let engine = QARegressionReplayEngine(
            commandRunner: QASubprocessCommandRunner(),
            driverFactory: spyFactory
        )
        let verification = await engine.verify(draft, options: QARegressionReplayOptions(projectRoot: projectRoot))

        switch verification.outcome {
        case .setupFailed(let exitCode, let output):
            XCTAssertEqual(exitCode, 7)
            XCTAssertTrue(output.contains("database snapshot missing"), "Unexpected setup output: \(output)")
        default:
            XCTFail("Expected .setupFailed(exitCode: 7, ...), got \(verification.outcome)")
        }

        XCTAssertEqual(spyFactory.makeDriverCount, 0, "Browser driver must not be created when external setup fails")
        draft.verification = verification
        XCTAssertFalse(draft.isVerifiedForCurrentDraft)
        XCTAssertFalse(draft.canExport)
    }

    private func externalStateDraft() throws -> QARegressionDraft {
        let now = Date(timeIntervalSince1970: 1_790_000_000)
        let baseline = QACondition(
            kind: .state,
            establish: "Restore seeded orders database snapshot",
            verify: "Orders table contains initial fixture",
            manual: true
        )
        let scenario = makeWebScenario(
            targetURL: "http://127.0.0.1:4123/orders",
            baseline: baseline,
            now: now
        )
        let finding = makeFinding(id: "f-setup", title: "Order total resets on reload", time: 4.0)
        let recorded = [
            QARecordedStep(
                id: "step-open",
                time: 0.5,
                branch: "n1>n2",
                node: "n1",
                actor: "user",
                app: "web",
                kind: .navigate,
                description: "Open orders page",
                pageURL: "http://127.0.0.1:4123/orders",
                value: "http://127.0.0.1:4123/orders",
                changesData: .no,
                source: .recorded
            )
        ]
        let run = QARunRecord(
            id: "run-setup-01",
            scenarioID: scenario.id,
            targetID: "target",
            targetKind: .local,
            selected: ["n1>n2"],
            startedAt: now,
            finishedAt: now,
            findings: [finding],
            recordedSteps: recorded
        )

        var draft = QARegressionDraft.make(finding: finding, run: run, scenario: scenario)
        draft.expectation = .behavioral(QABehavioralAssertion(
            kind: .hasText,
            locator: uniqueTestId("order-total"),
            expectedValue: "$42.00"
        ))
        return draft
    }

    private func checkExternalStateBlocksReplay(_ draft: QARegressionDraft) {
        XCTAssertTrue(draft.setup.required)
        XCTAssertEqual(draft.setup.maintainer, "Project team")
        XCTAssertTrue(draft.setup.command.isEmpty)
        XCTAssertFalse(draft.canReplay)
        XCTAssertFalse(draft.canExport)
        XCTAssertTrue(
            draft.replayBlockingReasons.contains {
                $0.localizedCaseInsensitiveContains("external state")
                    && $0.localizedCaseInsensitiveContains("project team")
            },
            "Expected external state setup reason: \(draft.replayBlockingReasons)"
        )
    }
}
