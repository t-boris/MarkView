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
            title: title,
            question: "How does \(title) work?",
            takeaway: title,
            omitted: "",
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
        path: String,
        line: Int,
        endLine: Int
    ) -> ProcessGraph.Node {
        ProcessGraph.Node(
            id: id,
            parent: nil,
            kind: .action,
            title: title,
            symbol: symbol,
            explanation: title,
            input: "",
            output: "",
            sources: [ProcessGraph.Source(path: path, line: line, endLine: endLine, note: nil)]
        )
    }

    /// Criteria 23, 24, 25, 26, 4, 5, 6, 19, 21, 22:
    /// Combined regression fixture testing direct hit, unrelated same-file edit (no hit),
    /// indirect hit through a shared helper chain, file-level-only dependency (no indirect hit),
    /// and distinct QA scenario states (linked, noLink, deleted) across both direct and indirect hits.
    func testUnifiedRegressionFixtureDirectIndirectUnrelatedFileDepAndQAStates() {
        let baseCheckout = RevisionFileContent(
            path: "Sources/CheckoutController.swift",
            text: """
            import Foundation

            enum CheckoutController {
                static func submitOrder(total: Int) -> Int {
                    let verified = validateAmount(total)
                    return PricingEngine.computeFinalTotal(verified)
                }

                static func validateAmount(_ total: Int) -> Int {
                    return max(0, total)
                }

                static func formatReceiptBanner(title: String) -> String {
                    let label = ReceiptFormatter.header(title)
                    return label
                }

                static func debugSummary() -> String {
                    return "ok"
                }
            }
            """
        )

        let headCheckout = RevisionFileContent(
            path: "Sources/CheckoutController.swift",
            text: """
            import Foundation

            enum CheckoutController {
                static func submitOrder(total: Int) -> Int {
                    let verified = validateAmount(total)
                    return PricingEngine.computeFinalTotal(verified)
                }

                static func validateAmount(_ total: Int) -> Int {
                    return max(1, total)
                }

                static func formatReceiptBanner(title: String) -> String {
                    let label = ReceiptFormatter.header(title)
                    return label
                }

                static func debugSummary() -> String {
                    return "updated-debug-only"
                }
            }
            """
        )

        let basePricing = RevisionFileContent(
            path: "Sources/PricingEngine.swift",
            text: """
            import Foundation

            enum PricingEngine {
                static func computeFinalTotal(_ amount: Int) -> Int {
                    return amount + TaxCalculator.computeTax(amount)
                }
            }
            """
        )

        let baseTax = RevisionFileContent(
            path: "Sources/TaxCalculator.swift",
            text: """
            import Foundation

            enum TaxCalculator {
                static func computeTax(_ amount: Int) -> Int {
                    return amount / 10
                }
            }
            """
        )

        let headTax = RevisionFileContent(
            path: "Sources/TaxCalculator.swift",
            text: """
            import Foundation

            enum TaxCalculator {
                static func computeTax(_ amount: Int) -> Int {
                    return amount / 8
                }
            }
            """
        )

        // ReceiptFormatter lives in the same file as an unrelated changed helper;
        // formatReceiptBanner calls ReceiptFormatter.header (unchanged), NOT ReceiptFormatter.footer (changed).
        let baseReceipt = RevisionFileContent(
            path: "Sources/ReceiptFormatter.swift",
            text: """
            import Foundation

            enum ReceiptFormatter {
                static func header(_ title: String) -> String {
                    return "=== " + title + " ==="
                }

                static func footer(_ note: String) -> String {
                    return "--- " + note
                }
            }
            """
        )

        let headReceipt = RevisionFileContent(
            path: "Sources/ReceiptFormatter.swift",
            text: """
            import Foundation

            enum ReceiptFormatter {
                static func header(_ title: String) -> String {
                    return "=== " + title + " ==="
                }

                static func footer(_ note: String) -> String {
                    return "*** " + note
                }
            }
            """
        )

        let diff = """
        diff --git a/Sources/CheckoutController.swift b/Sources/CheckoutController.swift
        --- a/Sources/CheckoutController.swift
        +++ b/Sources/CheckoutController.swift
        @@ -8,7 +8,7 @@
         
             static func validateAmount(_ total: Int) -> Int {
        -        return max(0, total)
        +        return max(1, total)
             }
         
             static func formatReceiptBanner(title: String) -> String {
        @@ -16,6 +16,6 @@
             }
         
             static func debugSummary() -> String {
        -        return "ok"
        +        return "updated-debug-only"
             }
         }
        diff --git a/Sources/TaxCalculator.swift b/Sources/TaxCalculator.swift
        --- a/Sources/TaxCalculator.swift
        +++ b/Sources/TaxCalculator.swift
        @@ -2,6 +2,6 @@
         
         enum TaxCalculator {
             static func computeTax(_ amount: Int) -> Int {
        -        return amount / 10
        +        return amount / 8
             }
         }
        diff --git a/Sources/ReceiptFormatter.swift b/Sources/ReceiptFormatter.swift
        --- a/Sources/ReceiptFormatter.swift
        +++ b/Sources/ReceiptFormatter.swift
        @@ -6,6 +6,6 @@
             }
         
             static func footer(_ note: String) -> String {
        -        return "--- " + note
        +        return "*** " + note
             }
         }
        """

        let workflow = makeScenario(
            id: "wf-checkout",
            title: "User Checkout",
            nodes: [
                makeNode(id: "step-submit", title: "Submit order", symbol: "CheckoutController.submitOrder",
                         path: "Sources/CheckoutController.swift", line: 4, endLine: 7),
                makeNode(id: "step-validate", title: "Validate amount", symbol: "CheckoutController.validateAmount",
                         path: "Sources/CheckoutController.swift", line: 9, endLine: 11),
                makeNode(id: "step-receipt", title: "Render receipt banner", symbol: "CheckoutController.formatReceiptBanner",
                         path: "Sources/CheckoutController.swift", line: 13, endLine: 16),
            ],
            files: [baseCheckout, basePricing, baseTax, baseReceipt]
        )

        let qaLinks = [
            WorkflowQALink(workflowID: "wf-checkout", stepID: "step-validate", scenarioID: "qa-checkout-happy", scenarioTitle: "Checkout happy path"),
            WorkflowQALink(workflowID: "wf-checkout", stepID: "step-submit", scenarioID: "qa-deleted-tax", scenarioTitle: "Old tax scenario"),
        ]
        let qaScenarios = [
            QAScenarioSummary(id: "qa-checkout-happy", title: "Checkout happy path"),
        ]

        let report = PRWorkflowImpactAnalyzer.analyze(PRWorkflowImpactAnalyzer.Input(
            diffText: diff,
            scenarios: [workflow],
            baseFiles: [
                baseCheckout.path: baseCheckout,
                basePricing.path: basePricing,
                baseTax.path: baseTax,
                baseReceipt.path: baseReceipt,
            ],
            headFiles: [
                headCheckout.path: headCheckout,
                basePricing.path: basePricing,
                headTax.path: headTax,
                headReceipt.path: headReceipt,
            ],
            revisionsAvailable: true,
            qaLinks: qaLinks,
            qaScenarios: qaScenarios
        ))

        XCTAssertTrue(report.coverageComplete)
        XCTAssertEqual(report.evaluatedWorkflowCount, 1)
        XCTAssertNil(report.emptyStateMessage)

        // Direct hit: ONLY step-validate (NOT step-submit, NOT step-receipt, NOT debugSummary)
        XCTAssertEqual(report.directHits.count, 1)
        let direct = try! XCTUnwrap(report.directHits.first)
        XCTAssertEqual(direct.kind, .direct)
        XCTAssertEqual(direct.stepID, "step-validate")
        XCTAssertEqual(direct.diff.path, "Sources/CheckoutController.swift")
        XCTAssertEqual(direct.diff.line, 10)
        XCTAssertEqual(direct.qaScenario.state, .linked)
        XCTAssertEqual(direct.qaScenario.scenarioID, "qa-checkout-happy")
        XCTAssertEqual(direct.qaScenario.scenarioTitle, "Checkout happy path")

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
        let baseFile = RevisionFileContent(
            path: "Sources/Auth.swift",
            text: """
            enum Auth {
                static func signIn() -> Bool {
                    return true
                }
            }
            """
        )
        let headFile = RevisionFileContent(
            path: "Sources/Auth.swift",
            text: """
            enum Auth {
                static func signIn() -> Bool {
                    return false
                }
            }
            """
        )
        let diff = """
        diff --git a/Sources/Auth.swift b/Sources/Auth.swift
        --- a/Sources/Auth.swift
        +++ b/Sources/Auth.swift
        @@ -1,5 +1,5 @@
         enum Auth {
             static func signIn() -> Bool {
        -        return true
        +        return false
             }
         }
        """

        let validWorkflow = makeScenario(
            id: "wf-auth",
            title: "Sign In",
            nodes: [makeNode(id: "n1", title: "Authenticate", symbol: "Auth.signIn", path: "Sources/Auth.swift", line: 2, endLine: 4)],
            files: [baseFile]
        )
        // Stale unverified workflow citing same lines with mismatched hash and no origin
        var unverifiedWorkflow = ProcessScenario(
            id: "wf-stale",
            graph: ProcessGraph(
                title: "Stale Billing",
                question: "Billing?",
                takeaway: "Billing",
                omitted: "",
                nodes: [makeNode(id: "s1", title: "Legacy check", symbol: "Auth.signIn", path: "Sources/Auth.swift", line: 2, endLine: 4)],
                edges: [],
                version: 1
            ),
            createdAt: Date(timeIntervalSince1970: 1_700_000_000),
            signatures: [:],
            sourceHashes: ["Sources/Auth.swift": "0000000000000000000000000000000000000000000000000000000000000000"]
        )
        unverifiedWorkflow.originalID = "wf-stale"

        let report = PRWorkflowImpactAnalyzer.analyze(PRWorkflowImpactAnalyzer.Input(
            diffText: diff,
            scenarios: [validWorkflow, unverifiedWorkflow],
            baseFiles: [baseFile.path: baseFile],
            headFiles: [headFile.path: headFile],
            revisionsAvailable: true
        ))

        XCTAssertFalse(report.coverageComplete)
        XCTAssertNil(report.emptyStateMessage)
        XCTAssertEqual(report.directHits.count, 1)
        XCTAssertEqual(report.directHits.first?.workflowID, "wf-auth")
        XCTAssertEqual(report.incompleteWorkflows.map(\.workflowID), ["wf-stale"])

        // When only the unverified workflow exists and has no confirmed hits, emptyStateMessage MUST stay nil!
        let onlyUnverified = PRWorkflowImpactAnalyzer.analyze(PRWorkflowImpactAnalyzer.Input(
            diffText: diff,
            scenarios: [unverifiedWorkflow],
            baseFiles: [baseFile.path: baseFile],
            headFiles: [headFile.path: headFile],
            revisionsAvailable: true
        ))
        XCTAssertFalse(onlyUnverified.coverageComplete)
        XCTAssertTrue(onlyUnverified.directHits.isEmpty)
        XCTAssertTrue(onlyUnverified.indirectHits.isEmpty)
        XCTAssertNil(onlyUnverified.emptyStateMessage)
    }
}
