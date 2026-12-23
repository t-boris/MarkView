import Foundation
import Network
import WebKit
import XCTest
@testable import MarkView

// MARK: - 5. Per-run production approval enforcement for setup and browser writes

extension QARegressionExportHostTests {
    private typealias BlockedCase = (label: String, options: QARegressionReplayOptions)

    /// One production draft with the spies that show what a replay of it ran.
    private struct ProductionRig {
        let projectRoot: URL
        let targetURL: String
        let draft: QARegressionDraft
        let runner: SpyCommandRunner
        let factory: SpyBrowserDriverFactory
        let engine: QARegressionReplayEngine
        let runID: String
    }

    func testProductionApprovalBlocksMissingAndMismatchedForSetupAndBrowserWrites() async throws {
        let projectRoot = try temporaryProjectRoot("markview-qa-prod-approval")
        defer { try? FileManager.default.removeItem(at: projectRoot) }
        let targetURL = "https://prod.example.com/checkout"

        // MARK: Case A — Setup command changes production data
        let rigA = productionRig(projectRoot: projectRoot, targetURL: targetURL, draft: setupWritingDraft(targetURL: targetURL), runID: "prod-run-a-100")
        XCTAssertTrue(rigA.draft.requiresProductionApproval)
        XCTAssertEqual(rigA.draft.canonicalProductionChanges.count, 2)
        await checkSetupWaitsForApproval(rigA)
        await checkMatchingApprovalRunsSetupAndSteps(rigA)

        // MARK: Case B — Setup does not change production data; browser step 2 changes production data
        let rigB = productionRig(projectRoot: projectRoot, targetURL: targetURL, draft: browserWritingDraft(targetURL: targetURL), runID: "prod-run-b-200")
        XCTAssertTrue(rigB.draft.setup.required)
        XCTAssertFalse(rigB.draft.setup.changesProductionData)
        XCTAssertTrue(rigB.draft.requiresProductionApproval)
        XCTAssertEqual(rigB.draft.canonicalProductionChanges.count, 1)
        try await checkWritesWaitForApproval(rigB)
        await checkLocalApprovalAllowsWrite(rigB)
        await checkAuthorizedCIApprovalAllowsWrite(rigB)
    }

    private func productionRig(projectRoot: URL, targetURL: String, draft: QARegressionDraft, runID: String) -> ProductionRig {
        let runner = SpyCommandRunner()
        let factory = SpyBrowserDriverFactory(checkResult: .failed("Status was Pending instead of Confirmed"))
        let engine = QARegressionReplayEngine(commandRunner: runner, driverFactory: factory)
        return ProductionRig(projectRoot: projectRoot, targetURL: targetURL, draft: draft, runner: runner, factory: factory, engine: engine, runID: runID)
    }

    private func openCheckoutStep(_ targetURL: String) -> QARecordedStep {
        QARecordedStep(
            id: "step-1-open",
            time: 0.5,
            branch: "n1>n2",
            node: "n1",
            actor: "user",
            app: "web",
            kind: .navigate,
            description: "Open checkout",
            pageURL: targetURL,
            value: targetURL,
            changesData: .no,
            source: .recorded
        )
    }

    private func submitOrderStep(_ targetURL: String) -> QARecordedStep {
        QARecordedStep(
            id: "step-2-submit",
            time: 1.5,
            branch: "n1>n2",
            node: "n1",
            actor: "user",
            app: "web",
            kind: .click,
            description: "Submit order",
            pageURL: targetURL,
            locator: uniqueTestId("submit-order"),
            changesData: .yes,
            source: .recorded
        )
    }

    private var confirmedStatus: QABehavioralAssertion {
        QABehavioralAssertion(
            kind: .hasText,
            locator: uniqueTestId("order-status"),
            expectedValue: "Confirmed"
        )
    }

    private func setupWritingDraft(targetURL: String) -> QARegressionDraft {
        var draftA = makeReadyDraft(
            targetURL: targetURL,
            targetKind: .production,
            steps: [openCheckoutStep(targetURL), submitOrderStep(targetURL)],
            expectation: .behavioral(confirmedStatus)
        )
        draftA.setup = QAExternalSetup(
            required: true,
            reason: "Reset production canary record",
            command: "./scripts/seed-canary.sh",
            workingDirectory: ".",
            changesProductionData: true,
            productionChangeSummary: "Reset canary order in production",
            maintainer: QAExternalSetup.defaultMaintainer
        )
        return draftA
    }

    private func browserWritingDraft(targetURL: String) -> QARegressionDraft {
        let readOnlySetup = QAExternalSetup(
            required: true,
            reason: "Verify production health endpoint (read-only)",
            command: "./scripts/preflight-readonly.sh",
            workingDirectory: ".",
            changesProductionData: false,
            productionChangeSummary: "",
            maintainer: QAExternalSetup.defaultMaintainer
        )
        return makeReadyDraft(
            targetURL: targetURL,
            targetKind: .production,
            steps: [openCheckoutStep(targetURL), submitOrderStep(targetURL)],
            expectation: .behavioral(confirmedStatus),
            extras: DraftExtras(setup: readOnlySetup)
        )
    }

    private func checkSetupWaitsForApproval(_ rig: ProductionRig) async {
        let blockedCasesA = missingSetupApproval(rig) + mismatchedSetupApprovals(rig) + unauthorizedSetupApproval(rig)

        for testCase in blockedCasesA {
            rig.runner.reset()
            rig.factory.reset()
            let verification = await rig.engine.verify(rig.draft, options: testCase.options)
            guard case .approvalBlocked = verification.outcome else {
                XCTFail("Case A (\(testCase.label)): expected .approvalBlocked, got \(verification.outcome)")
                continue
            }
            XCTAssertEqual(rig.runner.commands.count, 0, "Case A (\(testCase.label)): 0 setup commands may run")
            XCTAssertEqual(rig.factory.makeDriverCount, 0, "Case A (\(testCase.label)): 0 browser drivers may start")
        }
    }

    private func mismatchedSetupApprovals(_ rig: ProductionRig) -> [BlockedCase] {
        let (projectRoot, targetURL, draftA) = (rig.projectRoot, rig.targetURL, rig.draft)
        let runIDA = rig.runID
        return [
            (
                "wrong runID",
                QARegressionReplayOptions(
                    projectRoot: projectRoot,
                    runID: runIDA,
                    approvalMode: .local,
                    approval: QARegressionApproval.make(
                        for: QARegressionApprovalScope(mode: .local, runID: "other-run-id", target: targetURL,
                                                           intendedChanges: draftA.canonicalProductionChanges)
                    )
                )
            ),
            (
                "wrong target",
                QARegressionReplayOptions(
                    projectRoot: projectRoot,
                    runID: runIDA,
                    approvalMode: .local,
                    approval: QARegressionApproval.make(
                        for: QARegressionApprovalScope(mode: .local, runID: runIDA, target: "https://other-prod.example.com/checkout",
                                                           intendedChanges: draftA.canonicalProductionChanges)
                    )
                )
            ),
            (
                "wrong intended changes",
                QARegressionReplayOptions(
                    projectRoot: projectRoot,
                    runID: runIDA,
                    approvalMode: .local,
                    approval: QARegressionApproval.make(
                        for: QARegressionApprovalScope(mode: .local, runID: runIDA, target: targetURL,
                                                           intendedChanges: ["setup:Different change"])
                    )
                )
            )
        ]
    }

    private func missingSetupApproval(_ rig: ProductionRig) -> [BlockedCase] {
        let (projectRoot, targetURL, draftA) = (rig.projectRoot, rig.targetURL, rig.draft)
        let runIDA = rig.runID
        return [
            (
                "missing approval",
                QARegressionReplayOptions(projectRoot: projectRoot, runID: runIDA, approvalMode: .local, approval: nil)
            )
        ]
    }

    private func unauthorizedSetupApproval(_ rig: ProductionRig) -> [BlockedCase] {
        let (projectRoot, targetURL, draftA) = (rig.projectRoot, rig.targetURL, rig.draft)
        let runIDA = rig.runID
        return [
            (
                "unauthorized CI approver",
                QARegressionReplayOptions(
                    projectRoot: projectRoot,
                    runID: runIDA,
                    approvalMode: .ci,
                    approval: QARegressionApproval.make(
                        for: QARegressionApprovalScope(mode: .ci, runID: runIDA, target: targetURL,
                                                           intendedChanges: draftA.canonicalProductionChanges),
                        approver: "mallory@example.com"
                    ),
                    authorizedCIApprovers: ["alice@example.com"]
                )
            )
        ]
    }

    // Case A matching local approval executes setup and browser steps.
    private func checkMatchingApprovalRunsSetupAndSteps(_ rig: ProductionRig) async {
        let (projectRoot, targetURL, draftA) = (rig.projectRoot, rig.targetURL, rig.draft)
        let (runnerA, factoryA, engineA, runIDA) = (rig.runner, rig.factory, rig.engine, rig.runID)
        runnerA.reset()
        factoryA.reset()
        let matchingLocalA = QARegressionApproval.make(
            for: QARegressionApprovalScope(mode: .local, runID: runIDA, target: targetURL,
                                               intendedChanges: draftA.canonicalProductionChanges)
        )
        let allowedLocalA = await engineA.verify(
            draftA,
            options: QARegressionReplayOptions(
                projectRoot: projectRoot,
                runID: runIDA,
                approvalMode: .local,
                approval: matchingLocalA
            )
        )
        XCTAssertTrue(allowedLocalA.outcome.reproducesExpectedFailure, "Expected matching local approval to execute and reproduce failure")
        XCTAssertEqual(runnerA.commands, ["./scripts/seed-canary.sh"])
        XCTAssertEqual(factoryA.makeDriverCount, 1)
        XCTAssertEqual(factoryA.createdDrivers.first?.performedSteps.map(\.id), ["step-1-open", "step-2-submit"])
    }

    private func checkWritesWaitForApproval(_ rig: ProductionRig) async throws {
        let blockedCasesB = mismatchedWriteApprovals(rig) + unauthorizedWriteApproval(rig)

        for testCase in blockedCasesB {
            rig.runner.reset()
            rig.factory.reset()
            let verification = await rig.engine.verify(rig.draft, options: testCase.options)
            guard case .approvalBlocked = verification.outcome else {
                XCTFail("Case B (\(testCase.label)): expected .approvalBlocked, got \(verification.outcome)")
                continue
            }
            XCTAssertEqual(rig.runner.commands, ["./scripts/preflight-readonly.sh"])
            let driver = try XCTUnwrap(rig.factory.createdDrivers.first)
            let prodWrites = driver.performedSteps.filter { $0.changesData != .no }
            XCTAssertTrue(prodWrites.isEmpty, "Case B (\(testCase.label)): 0 production browser writes may execute")
            XCTAssertEqual(driver.performedSteps.map(\.id), ["step-1-open"])
            XCTAssertTrue(driver.isClosed)
        }
    }

    private func mismatchedWriteApprovals(_ rig: ProductionRig) -> [BlockedCase] {
        let (projectRoot, targetURL, draftB) = (rig.projectRoot, rig.targetURL, rig.draft)
        let runIDB = rig.runID
        return [
            (
                "missing approval",
                QARegressionReplayOptions(projectRoot: projectRoot, runID: runIDB, approvalMode: .local, approval: nil)
            ),
            (
                "wrong runID",
                QARegressionReplayOptions(
                    projectRoot: projectRoot,
                    runID: runIDB,
                    approvalMode: .local,
                    approval: QARegressionApproval.make(
                        for: QARegressionApprovalScope(mode: .local, runID: "stale-run", target: targetURL,
                                                           intendedChanges: draftB.canonicalProductionChanges)
                    )
                )
            ),
            (
                "mismatched intended changes",
                QARegressionReplayOptions(
                    projectRoot: projectRoot,
                    runID: runIDB,
                    approvalMode: .local,
                    approval: QARegressionApproval.make(
                        for: QARegressionApprovalScope(mode: .local, runID: runIDB, target: targetURL,
                                                           intendedChanges: ["browserStep:Different write"])
                    )
                )
            )
        ]
    }

    private func unauthorizedWriteApproval(_ rig: ProductionRig) -> [BlockedCase] {
        let (projectRoot, targetURL, draftB) = (rig.projectRoot, rig.targetURL, rig.draft)
        let runIDB = rig.runID
        return [
            (
                "unauthorized CI approver",
                QARegressionReplayOptions(
                    projectRoot: projectRoot,
                    runID: runIDB,
                    approvalMode: .ci,
                    approval: QARegressionApproval.make(
                        for: QARegressionApprovalScope(mode: .ci, runID: runIDB, target: targetURL,
                                                           intendedChanges: draftB.canonicalProductionChanges),
                        approver: "untrusted@example.com"
                    ),
                    authorizedCIApprovers: ["release-owner@example.com"]
                )
            )
        ]
    }

    // Case B matching local approval allows step 2.
    private func checkLocalApprovalAllowsWrite(_ rig: ProductionRig) async {
        let (projectRoot, targetURL, draftB) = (rig.projectRoot, rig.targetURL, rig.draft)
        let (runnerB, factoryB, engineB, runIDB) = (rig.runner, rig.factory, rig.engine, rig.runID)
        runnerB.reset()
        factoryB.reset()
        let localApprovalB = QARegressionApproval.make(
            for: QARegressionApprovalScope(mode: .local, runID: runIDB, target: targetURL,
                                               intendedChanges: draftB.canonicalProductionChanges)
        )
        let allowedLocalB = await engineB.verify(
            draftB,
            options: QARegressionReplayOptions(
                projectRoot: projectRoot,
                runID: runIDB,
                approvalMode: .local,
                approval: localApprovalB
            )
        )
        XCTAssertTrue(allowedLocalB.outcome.reproducesExpectedFailure)
        XCTAssertEqual(runnerB.commands, ["./scripts/preflight-readonly.sh"])
        XCTAssertEqual(factoryB.createdDrivers.first?.performedSteps.map(\.id), ["step-1-open", "step-2-submit"])
    }

    // Case B matching CI approval with authorized approver allows step 2.
    private func checkAuthorizedCIApprovalAllowsWrite(_ rig: ProductionRig) async {
        let (projectRoot, targetURL, draftB) = (rig.projectRoot, rig.targetURL, rig.draft)
        let (runnerB, factoryB, engineB) = (rig.runner, rig.factory, rig.engine)
        runnerB.reset()
        factoryB.reset()
        let ciRunID = "ci-prod-run-300"
        let ciApprovalB = QARegressionApproval.make(
            for: QARegressionApprovalScope(mode: .ci, runID: ciRunID, target: targetURL,
                                               intendedChanges: draftB.canonicalProductionChanges),
            approver: "release-owner@example.com"
        )
        let allowedCIB = await engineB.verify(
            draftB,
            options: QARegressionReplayOptions(
                projectRoot: projectRoot,
                runID: ciRunID,
                approvalMode: .ci,
                approval: ciApprovalB,
                authorizedCIApprovers: ["release-owner@example.com"]
            )
        )
        XCTAssertTrue(allowedCIB.outcome.reproducesExpectedFailure)
        XCTAssertEqual(factoryB.createdDrivers.first?.performedSteps.map(\.id), ["step-1-open", "step-2-submit"])
    }
}
