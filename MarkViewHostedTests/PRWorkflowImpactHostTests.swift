import Foundation
import MarkViewCore
import XCTest
@testable import MarkView

/// End-to-end hosted tests for `pr-x-ray-show-which-user-workflows-a` (`REQ-001`, `DEC-001`, `DEC-002`, `DEC-003`):
/// - Real temporary git repository regression fixture with line shifting, deletions, direct hit, unrelated same-file change,
///   traceable static chain indirect hit, file-level-only rejection, stale/incomplete coverage, and patch-only fallback.
/// - Persistent workflow-step-to-QA-scenario links across simulated app restarts (create, replace, delete target, remove).
/// - Opening linked QA scenarios via `ToolTabsRouter.openQAScenario`.
/// - Real shipping `WKWebView` verification of Process Explorer QA linking UI and PR X-Ray workflow impact UI.
final class PRWorkflowImpactHostTests: XCTestCase {
    // MARK: - 1. Real Git Repo End-to-End Regression Fixture (I-1, I-2)

    func testRealGitRepoRegressionFixtureMappedShiftDirectIndirectFileDepDeletedAndPatchOnly() throws {
        let root = try PRImpactRepoFixture.makeGitRepo()
        defer { try? FileManager.default.removeItem(at: root) }

        // Commit 1 (origin): where Process Explorer originally traced the workflow.
        try PRImpactRepoFixture.commitOrigin(in: root)
        // Record real Process Explorer traces using ProcessGraphSource.inspect at Commit 1.
        let checkoutScenario = try PRImpactScenarioFixtures.checkout(root: root)
        let legacyScenario = try PRImpactScenarioFixtures.legacy(root: root)
        try saveScenarioLinks(root: root)
        let baseCommit = try PRImpactRepoFixture.commitShiftedBase(in: root)
        let head = try PRImpactRepoFixture.commitHead(in: root, baseCommit: baseCommit)

        let report = impactReport(diffText: head.diffText, commits: (baseCommit, head.commit),
                                  scenarios: [checkoutScenario, legacyScenario, PRImpactScenarioFixtures.unverified()], root: root)

        assertIncompleteCoverage(report)
        try assertDirectHits(report)
        try assertIndirectHits(report)
        assertPatchOnlyFallback(diffText: head.diffText, scenario: checkoutScenario, root: root)
        try assertUnrelatedChangeIsClean(after: head.commit, scenario: checkoutScenario, root: root)
    }

    /// Save QA scenarios & links:
    /// - validate -> linked existing scenario ("checkout-happy")
    /// - submit -> link to a scenario that will be deleted ("deleted-tax-check")
    /// - receipt / promo-entry -> no link
    private func saveScenarioLinks(root: URL) throws {
        try QAStore.saveScenario(makeQAScenario(id: "checkout-happy", title: "Checkout happy path"), root: root)
        try QAStore.saveScenario(makeQAScenario(id: "deleted-tax-check", title: "Deleted tax check"), root: root)
        try WorkflowQALinkStore.setLink(workflowID: "wf-checkout", stepID: "validate", scenarioID: "checkout-happy", root: root)
        try WorkflowQALinkStore.setLink(workflowID: "wf-checkout", stepID: "submit", scenarioID: "deleted-tax-check", root: root)
        QAStore.deleteScenario("deleted-tax-check", root: root)
    }

    private func impactReport(diffText: String, commits: (base: String?, head: String?), scenarios: [ProcessScenario],
                              root: URL, extraFiles: [String] = []) -> PRWorkflowImpactReport {
        PRWorkflowImpactRunner.run(PRWorkflowImpactRunner.Request(
            diffText: diffText,
            scenarios: scenarios,
            baseCommit: commits.base,
            headCommit: commits.head,
            modulesFiles: Array(PRImpactRepoFixture.allowedPaths) + extraFiles,
            currentSignatures: [:],
            root: root,
            projectRoot: root
        ))
    }

    /// Coverage incomplete because of wf-unverified, yet confirmed direct & indirect hits MUST still be shown!
    private func assertIncompleteCoverage(_ report: PRWorkflowImpactReport) {
        XCTAssertFalse(report.coverageComplete)
        XCTAssertNil(report.emptyStateMessage)
        XCTAssertEqual(report.incompleteWorkflows.map(\.workflowID), ["wf-unverified"])
        XCTAssertFalse(report.directHits.contains(where: { $0.workflowID == "wf-unverified" }), "Unverified line-number overlap must be omitted")
    }

    private func assertDirectHits(_ report: PRWorkflowImpactReport) throws {
        // Confirmed direct hit on CheckoutFlow.validateOrder (reliably mapped from Commit 1 across +10 line shift -> stale!)
        let validateDirect = try XCTUnwrap(report.directHits.first(where: { $0.workflowID == "wf-checkout" && $0.stepID == "validate" }))
        XCTAssertEqual(validateDirect.verification, .mappedBase)
        XCTAssertTrue(validateDirect.isStale)
        XCTAssertEqual(validateDirect.diff.path, "Sources/CheckoutFlow.swift")
        XCTAssertEqual(validateDirect.diff.line, 20)
        XCTAssertEqual(validateDirect.qaScenario.state, .linked)
        XCTAssertEqual(validateDirect.qaScenario.scenarioID, "checkout-happy")
        XCTAssertEqual(validateDirect.qaScenario.scenarioTitle, "Checkout happy path")

        // Unrelated edit in the same file (debugNotice) and non-overlapping steps produce NO direct hit
        XCTAssertFalse(report.directHits.contains(where: { $0.workflowID == "wf-checkout" && $0.stepID == "receipt" }))
        XCTAssertFalse(report.directHits.contains(where: { $0.workflowID == "wf-checkout" && $0.stepID == "submit" }))

        // Deleted file produces confirmed direct hit with deleted == true and noLink QA state
        let legacyDirect = try XCTUnwrap(report.directHits.first(where: { $0.workflowID == "wf-legacy" && $0.stepID == "promo-entry" }))
        XCTAssertTrue(legacyDirect.diff.deleted)
        XCTAssertEqual(legacyDirect.diff.path, "Sources/LegacyPromo.swift")
        XCTAssertEqual(legacyDirect.diff.line, 4)
        XCTAssertEqual(legacyDirect.qaScenario.state, .noLink)
    }

    private func assertIndirectHits(_ report: PRWorkflowImpactReport) throws {
        // Indirect hit: submit -> PricingService.computeTotal -> TaxRules.calculateTax (2 hops, deleted QA scenario!)
        let taxIndirect = try XCTUnwrap(report.indirectHits.first(where: {
            $0.workflowID == "wf-checkout" && $0.stepID == "submit" && $0.diff.path == "Sources/TaxRules.swift"
        }))
        XCTAssertEqual(taxIndirect.kind, .indirect)
        XCTAssertEqual(taxIndirect.chain.count, 2)
        XCTAssertEqual(taxIndirect.chain.map(\.toSymbol), ["PricingService.computeTotal", "TaxRules.calculateTax"])
        XCTAssertEqual(taxIndirect.qaScenario.state, .deleted)
        XCTAssertEqual(taxIndirect.qaScenario.scenarioID, "deleted-tax-check")
        XCTAssertEqual(taxIndirect.qaScenario.scenarioTitle, "Deleted tax check")

        // File-level dependency only (renderReceipt -> ReceiptRenderer.header; ReceiptRenderer.footer changed) produces NO indirect hit!
        XCTAssertFalse(report.indirectHits.contains(where: { $0.workflowID == "wf-checkout" && $0.stepID == "receipt" }))
    }

    /// Patch-only fallback (baseCommit == nil): incomplete coverage, omits hits, no false "No affected workflows found"
    private func assertPatchOnlyFallback(diffText: String, scenario: ProcessScenario, root: URL) {
        let patchOnly = impactReport(diffText: diffText, commits: (nil, nil), scenarios: [scenario], root: root)
        XCTAssertFalse(patchOnly.coverageComplete)
        XCTAssertTrue(patchOnly.directHits.isEmpty)
        XCTAssertTrue(patchOnly.indirectHits.isEmpty)
        XCTAssertNil(patchOnly.emptyStateMessage)
    }

    /// Clean PR touching an unrelated file with complete coverage -> "No affected workflows found"
    private func assertUnrelatedChangeIsClean(after headCommit: String, scenario: ProcessScenario, root: URL) throws {
        try PRImpactRepoFixture.write("let unrelated = 1\n", to: root, path: "Sources/Unrelated.swift")
        _ = try PRImpactRepoFixture.runGit(["add", "Sources/Unrelated.swift"], in: root)
        _ = try PRImpactRepoFixture.runGit(["commit", "-m", "unrelated file only"], in: root)
        let cleanHead = try PRImpactRepoFixture.runGit(["rev-parse", "HEAD"], in: root)
        let cleanDiff = try PRImpactRepoFixture.runGit(["diff", headCommit, cleanHead, "--no-color", "-U3"], in: root)
        let cleanReport = impactReport(diffText: cleanDiff, commits: (headCommit, cleanHead), scenarios: [scenario], root: root,
                                       extraFiles: ["Sources/Unrelated.swift"])
        XCTAssertTrue(cleanReport.coverageComplete)
        XCTAssertTrue(cleanReport.directHits.isEmpty)
        XCTAssertTrue(cleanReport.indirectHits.isEmpty)
        XCTAssertEqual(cleanReport.emptyStateMessage, PRWorkflowImpactReport.noAffectedWorkflowsMessage)
    }

    // MARK: - 2. Persistent QA Links Across Restart, Commands & Opening QA Scenario (I-3, I-5)

    @MainActor
    func testQALinksPersistAcrossSimulatedRestartAndOpenScenarioInQATab() async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("mv-wf-links-" + UUID().uuidString)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }

        try QAStore.saveScenario(makeQAScenario(id: "checkout-happy", title: "Checkout Happy Path"), root: root)
        try QAStore.saveScenario(makeQAScenario(id: "checkout-retry", title: "Checkout Retry Recovery"), root: root)

        assertQALinkCommandParsing()
        try await assertLinksSurviveRestarts(root: root)
        try await assertQATabOpensScenario(root: root)
    }

    /// Command parsing validation
    private func assertQALinkCommandParsing() {
        XCTAssertEqual(
            XRayCommand.parse("setProcessStepQALink", payload: ["workflowID": "wf-1", "stepID": "step_1", "scenarioID": "checkout-happy"]),
            .setProcessStepQALink(workflowID: "wf-1", stepID: "step_1", scenarioID: "checkout-happy")
        )
        XCTAssertNil(XRayCommand.parse("setProcessStepQALink", payload: ["workflowID": "", "stepID": "step_1", "scenarioID": "checkout-happy"]))
        XCTAssertNil(XRayCommand.parse("setProcessStepQALink", payload: ["workflowID": "wf-1", "stepID": "../bad", "scenarioID": "checkout-happy"]))
        XCTAssertEqual(
            XRayCommand.parse("removeProcessStepQALink", payload: ["workflowID": "wf-1", "stepID": "step_1"]),
            .removeProcessStepQALink(workflowID: "wf-1", stepID: "step_1")
        )
        XCTAssertEqual(
            XRayCommand.parse("openQAScenario", payload: ["id": "checkout-happy"]),
            .openQAScenario(id: "checkout-happy")
        )
        XCTAssertNil(XRayCommand.parse("openQAScenario", payload: ["id": ""]))
    }

    @MainActor
    private func assertLinksSurviveRestarts(root: URL) async throws {
        // Create link via ProcessGraphStore
        let store1 = ArchitectureStore()
        await store1.processes.setStepQALink(workflowID: "wf-1", stepID: "step_1", scenarioID: "checkout-happy", root: root).value
        XCTAssertNil(store1.processes.state.qaLinkError)
        XCTAssertEqual(store1.processes.state.qaLinks?.count, 1)
        XCTAssertEqual(store1.processes.state.qaLinks?.first?.scenarioID, "checkout-happy")

        // Simulate app restart: fresh ArchitectureStore / ProcessGraphStore loads from .markview/qa/workflow-links.json
        let storeAfterCreate = ArchitectureStore()
        await storeAfterCreate.processes.refreshQALinks(root: root).value
        XCTAssertEqual(storeAfterCreate.processes.state.qaLinks?.first?.workflowID, "wf-1")
        XCTAssertEqual(storeAfterCreate.processes.state.qaLinks?.first?.stepID, "step_1")
        XCTAssertEqual(storeAfterCreate.processes.state.qaLinks?.first?.scenarioID, "checkout-happy")

        // Replace link with different existing scenario -> simulate restart
        await storeAfterCreate.processes.setStepQALink(workflowID: "wf-1", stepID: "step_1", scenarioID: "checkout-retry", root: root).value
        let storeAfterReplace = ArchitectureStore()
        await storeAfterReplace.processes.refreshQALinks(root: root).value
        XCTAssertEqual(storeAfterReplace.processes.state.qaLinks?.count, 1)
        XCTAssertEqual(storeAfterReplace.processes.state.qaLinks?.first?.scenarioID, "checkout-retry")

        // Attempting to link a non-existent scenario fails cleanly and leaves existing link intact
        await storeAfterReplace.processes.setStepQALink(workflowID: "wf-1", stepID: "step_1", scenarioID: "does-not-exist", root: root).value
        XCTAssertNotNil(storeAfterReplace.processes.state.qaLinkError)
        XCTAssertEqual(WorkflowQALinkStore.links(root: root).first?.scenarioID, "checkout-retry")

        // Remove link -> simulate restart -> remains absent
        await storeAfterReplace.processes.removeStepQALink(workflowID: "wf-1", stepID: "step_1", root: root).value
        let storeAfterRemove = ArchitectureStore()
        await storeAfterRemove.processes.refreshQALinks(root: root).value
        XCTAssertTrue(storeAfterRemove.processes.state.qaLinks?.isEmpty == true)
    }

    /// Verify ToolTabsRouter.openQAScenario opens the QA tab and selects the requested scenario
    @MainActor
    private func assertQATabOpensScenario(root: URL) async throws {
        let workspace = WorkspaceManager(prompts: QAPlayerPrompts(), recentFilesURL: root.appendingPathComponent("recent.json"))
        workspace.openFolder(root)
        defer { workspace.composition.close() }
        for _ in 0..<500 where workspace.project.root == nil {
            try await Task.sleep(nanoseconds: 10_000_000)
        }
        XCTAssertNotNil(workspace.project.root)
        workspace.openQAScenario("checkout-retry")
        let deadline = Date().addingTimeInterval(5)
        while workspace.toolTabs.qa.current?.id != "checkout-retry" && Date() < deadline {
            try await Task.sleep(nanoseconds: 30_000_000)
        }
        XCTAssertEqual(workspace.toolTabs.qa.current?.id, "checkout-retry")
        XCTAssertEqual(workspace.tabs.activeTab?.kind.toolID, .qa)
    }

    private func makeQAScenario(id: String, title: String) -> QAScenario {
        let now = Date(timeIntervalSince1970: 1_700_000_000)
        return QAScenario(
            schema: QAScenario.currentSchema,
            id: id,
            title: title,
            goal: "Verify \(title)",
            summary: nil,
            appKind: .web,
            apps: [],
            targets: [],
            actors: [],
            baseline: nil,
            nodes: [],
            edges: [],
            start: nil,
            selected: [],
            created: now,
            updated: now
        )
    }

    // MARK: - 3. Real Shipping WKWebView UI Verification (I-3, I-4, I-5)

    @MainActor
    func testShippingWebViewProcessQALinkingAndPRWorkflowImpactRendering() throws {
        let page = try PRImpactShippingPage()
        defer { page.close() }

        let loaded = page.load()
        XCTAssertTrue(loaded, "shipping editor loaded")
        guard loaded else { return }

        try assertProcessExplorerLinking(page)
        try assertPRImpactRendering(page)
    }

    /// A. Process Explorer QA scenario link creation, replacement, removal, open, and deleted state
    @MainActor
    private func assertProcessExplorerLinking(_ page: PRImpactShippingPage) throws {
        let processCheck = try page.evalJS(PRImpactPageScripts.processExplorerLinking)
        let parsedProcess = try XCTUnwrap(JSONSerialization.jsonObject(with: Data(processCheck.utf8)) as? [String: [String: Any]])
        XCTAssertEqual(parsedProcess["initial"]?["state"] as? String, "noLink")
        XCTAssertEqual(parsedProcess["initial"]?["removeHidden"] as? Bool, true)
        XCTAssertEqual(parsedProcess["afterLink"]?["state"] as? String, "linked")
        XCTAssertEqual(parsedProcess["afterLink"]?["removeHidden"] as? Bool, false)
        XCTAssertEqual(parsedProcess["afterLink"]?["openHidden"] as? Bool, false)
        XCTAssertEqual(parsedProcess["deletedState"]?["state"] as? String, "deleted")
        XCTAssertEqual(parsedProcess["deletedState"]?["removeHidden"] as? Bool, false)
        XCTAssertEqual(parsedProcess["deletedState"]?["openHidden"] as? Bool, true)

        let setLinks = page.bridge.sent("setProcessStepQALink")
        XCTAssertEqual(setLinks.count, 2)
        XCTAssertEqual(setLinks[0]["scenarioID"] as? String, "qa-happy")
        XCTAssertEqual(setLinks[1]["scenarioID"] as? String, "qa-retry")
        XCTAssertEqual(page.bridge.sent("removeProcessStepQALink").count, 1)
        XCTAssertEqual(page.bridge.sent("openQAScenario").first?["id"] as? String, "qa-happy")
    }

    /// B. PR X-Ray workflow impact rendering: direct vs indirect separation, chain links, stale evidence,
    ///    incomplete coverage alongside confirmed hits, empty-state gating, supporting diff link & QA open
    @MainActor
    private func assertPRImpactRendering(_ page: PRImpactShippingPage) throws {
        page.bridge.messages.removeAll()
        let prCheck = try page.evalJS(PRImpactPageScripts.prWorkflowImpact)
        let parsedPR = try XCTUnwrap(JSONSerialization.jsonObject(with: Data(prCheck.utf8)) as? [String: [String: Any]])
        XCTAssertEqual(parsedPR["mixed"]?["directCount"] as? Int, 2)
        XCTAssertEqual(parsedPR["mixed"]?["indirectCount"] as? Int, 1)
        XCTAssertEqual(parsedPR["mixed"]?["chainLinks"] as? Int, 2)
        XCTAssertEqual(parsedPR["mixed"]?["staleBadges"] as? Int, 1)
        XCTAssertEqual(parsedPR["mixed"]?["incompletePresent"] as? Bool, true)
        XCTAssertEqual(parsedPR["mixed"]?["qaStates"] as? [String], ["linked", "noLink", "deleted"])
        XCTAssertEqual(parsedPR["mixed"]?["hasEmptyText"] as? Bool, false)

        XCTAssertEqual(parsedPR["incompleteEmpty"]?["incompletePresent"] as? Bool, true)
        XCTAssertEqual(parsedPR["incompleteEmpty"]?["hasEmptyText"] as? Bool, false)

        XCTAssertEqual(parsedPR["completeEmpty"]?["hasEmptyEl"] as? Bool, true)
        XCTAssertEqual(parsedPR["completeEmpty"]?["emptyText"] as? String, "No affected workflows found")

        assertPRClickMessages(page.bridge)
    }

    /// Verify bridge messages from PR X-Ray clicks
    private func assertPRClickMessages(_ bridge: ComparisonBridgeRecorder) {
        let openFiles = bridge.sent("openFile")
        XCTAssertEqual(openFiles.first?["path"] as? String, "Sources/Checkout.swift")
        XCTAssertEqual(openFiles.first?["line"] as? Int, 12)
        XCTAssertEqual(openFiles.first?["fromPR"] as? Bool, true)
        let openQA = bridge.sent("openQAScenario")
        XCTAssertEqual(openQA.first?["id"] as? String, "qa-happy")
    }
}
