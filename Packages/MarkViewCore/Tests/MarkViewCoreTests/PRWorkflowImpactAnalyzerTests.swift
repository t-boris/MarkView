import Foundation
import XCTest
@testable import MarkViewCore

final class PRWorkflowImpactAnalyzerTests: XCTestCase {
    private func makeScenario(
        id: String,
        title: String,
        nodes: [ProcessGraph.Node],
        edges: [ProcessGraph.Edge] = [],
        files: [RevisionFileContent]
    ) -> ProcessScenario {
        let graph = ProcessGraph(
            summary: .init(title: title,
                question: "How does \(title) work?",
                takeaway: title,
                omitted: ""),
            nodes: nodes,
            edges: edges,
            version: 1
        )
        let hashes = Dictionary(uniqueKeysWithValues: files.map { ($0.path, $0.sha256) })
        var scenario = ProcessScenario(
            id: id,
            graph: graph,
            createdAt: Date(timeIntervalSince1970: 1_700_000_000),
            signatures: [:],
            sourceHashes: hashes
        )
        scenario.originalID = id
        return scenario
    }

    private func makeNode(
        id: String,
        title: String,
        symbol: String,
        source: ProcessGraph.Source
    ) -> ProcessGraph.Node {
        ProcessGraph.Node(
            id: id,
            parent: nil,
            kind: .action,
            details: .init(title: title,
                symbol: symbol,
                explanation: title,
                input: "",
                output: ""),
            sources: [source]
        )
    }

    /// Criteria 23, 24, 25, 26, 4, 5, 6, 19, 21, 22:
    /// Combined regression fixture testing direct hit, unrelated same-file edit (no hit),
    /// indirect hit through a shared helper chain, file-level-only dependency (no indirect hit),
    /// and distinct QA scenario states (linked, noLink, deleted) across both direct and indirect hits.
    func testUnifiedRegressionFixtureDirectIndirectUnrelatedFileDepAndQAStates() {
        let qaScenarios = [
            QAScenarioSummary(id: "qa-checkout-happy", title: "Checkout happy path"),
        ]
        let report = analyzeCheckoutRegression(qaScenarios: qaScenarios)

        XCTAssertTrue(report.coverageComplete)
        XCTAssertEqual(report.evaluatedWorkflowCount, 1)
        XCTAssertNil(report.emptyStateMessage)

        assertOnlyValidationIsHitDirectly(report)
        assertSubmitIsHitThroughItsHelpers(report)
        assertRemovedLinkReadsAsNoLink(report, qaScenarios: qaScenarios)
    }

    private func checkoutWorkflow() -> ProcessScenario {
        return makeScenario(
            id: "wf-checkout",
            title: "User Checkout",
            nodes: [
                makeNode(id: "step-submit", title: "Submit order", symbol: "CheckoutController.submitOrder",
                         source: .init(path: "Sources/CheckoutController.swift", line: 4, endLine: 7, note: nil)),
                makeNode(id: "step-validate", title: "Validate amount", symbol: "CheckoutController.validateAmount",
                         source: .init(path: "Sources/CheckoutController.swift", line: 9, endLine: 11, note: nil)),
                makeNode(id: "step-receipt", title: "Render receipt banner", symbol: "CheckoutController.formatReceiptBanner",
                         source: .init(path: "Sources/CheckoutController.swift", line: 13, endLine: 16, note: nil)),
            ],
            files: [PRImpactFixtures.baseCheckout, PRImpactFixtures.basePricing, PRImpactFixtures.baseTax, PRImpactFixtures.baseReceipt]
        )
    }

    private func analyzeCheckoutRegression(qaScenarios: [QAScenarioSummary]) -> PRWorkflowImpactReport {
        typealias fixtures = PRImpactFixtures
        let workflow = checkoutWorkflow()
        let qaLinks = [
            WorkflowQALink(workflowID: "wf-checkout", stepID: "step-validate", scenarioID: "qa-checkout-happy", scenarioTitle: "Checkout happy path"),
            WorkflowQALink(workflowID: "wf-checkout", stepID: "step-submit", scenarioID: "qa-deleted-tax", scenarioTitle: "Old tax scenario"),
        ]

        return PRWorkflowImpactAnalyzer.analyze(PRWorkflowImpactAnalyzer.Input(
            diffText: fixtures.regressionDiff,
            scenarios: [workflow],
            revisions: PRRevisionFiles(
                base: [
                    fixtures.baseCheckout.path: fixtures.baseCheckout,
                    fixtures.basePricing.path: fixtures.basePricing,
                    fixtures.baseTax.path: fixtures.baseTax,
                    fixtures.baseReceipt.path: fixtures.baseReceipt,
                ],
                head: [
                    fixtures.headCheckout.path: fixtures.headCheckout,
                    fixtures.basePricing.path: fixtures.basePricing,
                    fixtures.headTax.path: fixtures.headTax,
                    fixtures.headReceipt.path: fixtures.headReceipt,
                ]
            ),
            qa: WorkflowQAContext(links: qaLinks, scenarios: qaScenarios)
        ))
    }

    private func assertOnlyValidationIsHitDirectly(_ report: PRWorkflowImpactReport) {
        // Direct hit: ONLY step-validate (NOT step-submit, NOT step-receipt, NOT debugSummary)
        XCTAssertEqual(report.directHits.count, 1)
        guard let direct = report.directHits.first else {
            return XCTFail("Expected a direct hit")
        }
        XCTAssertEqual(direct.kind, .direct)
        XCTAssertEqual(direct.stepID, "step-validate")
        XCTAssertEqual(direct.diff.path, "Sources/CheckoutController.swift")
        XCTAssertEqual(direct.diff.line, 10)
        XCTAssertEqual(direct.qaScenario.state, .linked)
        XCTAssertEqual(direct.qaScenario.scenarioID, "qa-checkout-happy")
        XCTAssertEqual(direct.qaScenario.scenarioTitle, "Checkout happy path")
    }

    private func assertSubmitIsHitThroughItsHelpers(_ report: PRWorkflowImpactReport) {
        // Indirect hits:
        // 1. step-submit -> validateAmount (1 hop, CheckoutController.swift:10)
        // 2. step-submit -> PricingEngine.computeFinalTotal -> TaxCalculator.computeTax (2 hops, TaxCalculator.swift:5)
        // step-receipt MUST NOT receive an indirect hit even though ReceiptFormatter.swift has a changed function!
        XCTAssertFalse(report.indirectHits.contains(where: { $0.stepID == "step-receipt" }))
        let taxHit = report.indirectHits.first { $0.stepID == "step-submit" && $0.diff.path == "Sources/TaxCalculator.swift" }
        XCTAssertNotNil(taxHit)
        XCTAssertEqual(taxHit?.kind, .indirect)
        XCTAssertEqual(taxHit?.chain.count, 2)
        XCTAssertEqual(taxHit?.chain.map(\.toSymbol), ["PricingEngine.computeFinalTotal", "TaxCalculator.computeTax"])
        XCTAssertEqual(taxHit?.qaScenario.state, .deleted)
        XCTAssertEqual(taxHit?.qaScenario.scenarioID, "qa-deleted-tax")
        XCTAssertEqual(taxHit?.qaScenario.scenarioTitle, "Old tax scenario")
    }

    private func assertRemovedLinkReadsAsNoLink(_ report: PRWorkflowImpactReport, qaScenarios: [QAScenarioSummary]) {
        // Distinct QA states: applying links with step-validate removed produces .noLink (distinct from .deleted)
        let afterRemoval = report.applyingQALinks(
            [WorkflowQALink(workflowID: "wf-checkout", stepID: "step-submit", scenarioID: "qa-deleted-tax", scenarioTitle: "Old tax scenario")],
            scenarios: qaScenarios
        )
        XCTAssertEqual(afterRemoval.directHits.first?.qaScenario.state, .noLink)
        XCTAssertNil(afterRemoval.directHits.first?.qaScenario.scenarioID)
        XCTAssertEqual(afterRemoval.indirectHits.first?.qaScenario.state, .deleted)
        XCTAssertNotEqual(afterRemoval.directHits.first?.qaScenario.state, afterRemoval.indirectHits.first?.qaScenario.state)
    }

    /// Criteria 9, 10, 11: Incomplete coverage suppresses "No affected workflows found"
    /// while preserving confirmed direct hits on other workflows.
    func testIncompleteCoverageKeepsConfirmedHitsAndSuppressesEmptyStateMessage() {
        let baseFile = PRImpactFixtures.baseAuth
        let headFile = PRImpactFixtures.headAuth
        let diff = PRImpactFixtures.authDiff

        let validWorkflow = makeScenario(
            id: "wf-auth",
            title: "Sign In",
            nodes: [makeNode(id: "n1", title: "Authenticate", symbol: "Auth.signIn", source: .init(path: "Sources/Auth.swift", line: 2, endLine: 4, note: nil))],
            files: [baseFile]
        )
        let unverifiedWorkflow = staleWorkflow()

        let report = PRWorkflowImpactAnalyzer.analyze(PRWorkflowImpactAnalyzer.Input(
            diffText: diff,
            scenarios: [validWorkflow, unverifiedWorkflow],
            revisions: PRRevisionFiles(base: [baseFile.path: baseFile], head: [headFile.path: headFile])
        ))

        XCTAssertFalse(report.coverageComplete)
        XCTAssertNil(report.emptyStateMessage)
        XCTAssertEqual(report.directHits.count, 1)
        XCTAssertEqual(report.directHits.first?.workflowID, "wf-auth")
        XCTAssertEqual(report.incompleteWorkflows.map(\.workflowID), ["wf-stale"])

        assertUnverifiedAloneKeepsNoEmptyState(unverifiedWorkflow)
    }

    /// A workflow citing the same lines with a hash that matches nothing and no origin.
    private func staleWorkflow() -> ProcessScenario {
        // Stale unverified workflow citing same lines with mismatched hash and no origin
        var unverifiedWorkflow = ProcessScenario(
            id: "wf-stale",
            graph: ProcessGraph(
                summary: .init(title: "Stale Billing",
                    question: "Billing?",
                    takeaway: "Billing",
                    omitted: ""),
                nodes: [makeNode(id: "s1", title: "Legacy check", symbol: "Auth.signIn", source: .init(path: "Sources/Auth.swift", line: 2, endLine: 4, note: nil))],
                edges: [],
                version: 1
            ),
            createdAt: Date(timeIntervalSince1970: 1_700_000_000),
            signatures: [:],
            sourceHashes: ["Sources/Auth.swift": "0000000000000000000000000000000000000000000000000000000000000000"]
        )
        unverifiedWorkflow.originalID = "wf-stale"
        return unverifiedWorkflow
    }

    private func assertUnverifiedAloneKeepsNoEmptyState(_ unverifiedWorkflow: ProcessScenario) {
        let baseFile = PRImpactFixtures.baseAuth
        let headFile = PRImpactFixtures.headAuth
        let diff = PRImpactFixtures.authDiff
        // When only the unverified workflow exists and has no confirmed hits, emptyStateMessage MUST stay nil!
        let onlyUnverified = PRWorkflowImpactAnalyzer.analyze(PRWorkflowImpactAnalyzer.Input(
            diffText: diff,
            scenarios: [unverifiedWorkflow],
            revisions: PRRevisionFiles(base: [baseFile.path: baseFile], head: [headFile.path: headFile])
        ))
        XCTAssertFalse(onlyUnverified.coverageComplete)
        XCTAssertTrue(onlyUnverified.directHits.isEmpty)
        XCTAssertTrue(onlyUnverified.indirectHits.isEmpty)
        XCTAssertNil(onlyUnverified.emptyStateMessage)
    }
}
