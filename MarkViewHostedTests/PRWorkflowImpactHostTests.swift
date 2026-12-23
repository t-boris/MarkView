import AppKit
import Foundation
import MarkViewCore
import WebKit
import XCTest
@testable import MarkView

/// End-to-end hosted tests for `pr-x-ray-show-which-user-workflows-a` (`REQ-001`, `DEC-001`, `DEC-002`, `DEC-003`):
/// - Real temporary git repository regression fixture with line shifting, deletions, direct hit, unrelated same-file change,
///   traceable static chain indirect hit, file-level-only rejection, stale/incomplete coverage, and patch-only fallback.
/// - Persistent workflow-step-to-QA-scenario links across simulated app restarts (create, replace, delete target, remove).
/// - Opening linked QA scenarios via `ToolTabsRouter.openQAScenario`.
/// - Real shipping `WKWebView` verification of Process Explorer QA linking UI and PR X-Ray workflow impact UI.
final class PRWorkflowImpactHostTests: XCTestCase {
    private func runGit(_ args: [String], in root: URL) throws -> String {
        let result = Subprocess.runBlocking(SubprocessSpec(
            executable: "/usr/bin/env",
            arguments: ["git", "-C", root.path] + args,
            timeout: 15,
            maxOutputBytes: SubprocessSpec.unboundedOutput
        ))
        XCTAssertTrue(result.succeeded, "git \(args.joined(separator: " ")) failed: \(result.stderr)")
        return result.stdout.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private func write(_ text: String, to root: URL, path: String) throws {
        let file = root.appendingPathComponent(path)
        try FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
        try AtomicFile.write(text, to: file)
    }

    private func makeGitRepo() throws -> URL {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("mv-wf-impact-" + UUID().uuidString)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        _ = try runGit(["init", "-b", "main"], in: root)
        _ = try runGit(["config", "user.email", "test@example.com"], in: root)
        _ = try runGit(["config", "user.name", "Test User"], in: root)
        return root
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

    // MARK: - 1. Real Git Repo End-to-End Regression Fixture (I-1, I-2)

    func testRealGitRepoRegressionFixtureMappedShiftDirectIndirectFileDepDeletedAndPatchOnly() throws {
        let root = try makeGitRepo()
        defer { try? FileManager.default.removeItem(at: root) }

        // Commit 1 (origin): where Process Explorer originally traced the workflow.
        let originCheckout = """
        import Foundation

        enum CheckoutFlow {
            static func submitOrder(amount: Int) -> Int {
                let checked = validateOrder(amount)
                return PricingService.computeTotal(checked)
            }

            static func validateOrder(_ amount: Int) -> Int {
                return max(0, amount)
            }

            static func renderReceipt(title: String) -> String {
                return ReceiptRenderer.header(title)
            }

            static func debugNotice() -> String {
                return "v1"
            }
        }
        """
        let originPricing = """
        import Foundation

        enum PricingService {
            static func computeTotal(_ amount: Int) -> Int {
                return amount + TaxRules.calculateTax(amount)
            }
        }
        """
        let originTax = """
        import Foundation

        enum TaxRules {
            static func calculateTax(_ amount: Int) -> Int {
                return amount / 10
            }
        }
        """
        let originReceipt = """
        import Foundation

        enum ReceiptRenderer {
            static func header(_ title: String) -> String {
                return "[ " + title + " ]"
            }

            static func footer(_ note: String) -> String {
                return "-- " + note
            }
        }
        """
        let originLegacy = """
        import Foundation

        enum LegacyPromo {
            static func applyLegacyCode() -> Int {
                return 5
            }
        }
        """

        try write(originCheckout, to: root, path: "Sources/CheckoutFlow.swift")
        try write(originPricing, to: root, path: "Sources/PricingService.swift")
        try write(originTax, to: root, path: "Sources/TaxRules.swift")
        try write(originReceipt, to: root, path: "Sources/ReceiptRenderer.swift")
        try write(originLegacy, to: root, path: "Sources/LegacyPromo.swift")
        _ = try runGit(["add", "."], in: root)
        _ = try runGit(["commit", "-m", "origin: initial checkout workflow"], in: root)

        let allowedPaths: Set<String> = [
            "Sources/CheckoutFlow.swift",
            "Sources/PricingService.swift",
            "Sources/TaxRules.swift",
            "Sources/ReceiptRenderer.swift",
            "Sources/LegacyPromo.swift",
        ]

        // Record real Process Explorer traces using ProcessGraphSource.inspect at Commit 1.
        let checkoutGraph = ProcessGraph(
            summary: .init(title: "Checkout Flow",
                question: "How does checkout submit an order?",
                takeaway: "Validates order, computes pricing and tax, renders receipt.",
                omitted: ""),
            nodes: [
                ProcessGraph.Node(id: "submit", kind: .entry, details: .init(title: "Submit order", symbol: "CheckoutFlow.submitOrder",
                                  explanation: "Starts checkout", input: "amount", output: "total"),
                                  sources: [.init(path: "Sources/CheckoutFlow.swift", line: 4, endLine: 7, note: "Entry")]),
                ProcessGraph.Node(id: "validate", kind: .action, details: .init(title: "Validate order", symbol: "CheckoutFlow.validateOrder",
                                  explanation: "Validates amount", input: "amount", output: "checked"),
                                  sources: [.init(path: "Sources/CheckoutFlow.swift", line: 9, endLine: 11, note: "Validation")]),
                ProcessGraph.Node(id: "receipt", kind: .exit, details: .init(title: "Render receipt", symbol: "CheckoutFlow.renderReceipt",
                                  explanation: "Formats receipt header", input: "title", output: "header"),
                                  sources: [.init(path: "Sources/CheckoutFlow.swift", line: 13, endLine: 15, note: "Receipt")]),
            ],
            edges: [
                .init(id: "e1", ends: .init(from: "submit", to: "validate"), label: "Validate",
                      sources: [.init(path: "Sources/CheckoutFlow.swift", line: 5, endLine: 5, note: "Call")]),
                .init(id: "e2", ends: .init(from: "validate", to: "receipt"), label: "Render",
                      sources: [.init(path: "Sources/CheckoutFlow.swift", line: 13, endLine: 13, note: "Receipt")]),
            ],
            version: 1
        )
        let checkoutInspect = try ProcessGraphSource.inspect(checkoutGraph, root: root, allowedPaths: allowedPaths)
        var checkoutScenario = ProcessScenario(
            id: "wf-checkout",
            graph: checkoutGraph,
            createdAt: Date(timeIntervalSince1970: 1_700_000_000),
            signatures: checkoutInspect.signatures,
            sourceHashes: checkoutInspect.hashes
        )
        checkoutScenario.originalID = "wf-checkout"

        let legacyGraph = ProcessGraph(
            summary: .init(title: "Legacy Promo",
                question: "How does legacy promo apply?",
                takeaway: "Applies fixed discount.",
                omitted: ""),
            nodes: [
                ProcessGraph.Node(id: "promo-entry", kind: .entry, details: .init(title: "Apply legacy promo", symbol: "LegacyPromo.applyLegacyCode",
                                  explanation: "Applies legacy code", input: "code", output: "discount"),
                                  sources: [.init(path: "Sources/LegacyPromo.swift", line: 4, endLine: 6, note: "Promo")]),
                ProcessGraph.Node(id: "promo-done", kind: .exit, details: .init(title: "Finish promo", symbol: "LegacyPromo.applyLegacyCode",
                                  explanation: "Returns discount", input: "discount", output: "int"),
                                  sources: [.init(path: "Sources/LegacyPromo.swift", line: 5, endLine: 5, note: "Return")]),
            ],
            edges: [
                .init(id: "pe1", ends: .init(from: "promo-entry", to: "promo-done"), label: "Return",
                      sources: [.init(path: "Sources/LegacyPromo.swift", line: 5, endLine: 5, note: "Return")]),
            ],
            version: 1
        )
        let legacyInspect = try ProcessGraphSource.inspect(legacyGraph, root: root, allowedPaths: allowedPaths)
        var legacyScenario = ProcessScenario(
            id: "wf-legacy",
            graph: legacyGraph,
            createdAt: Date(timeIntervalSince1970: 1_700_000_000),
            signatures: legacyInspect.signatures,
            sourceHashes: legacyInspect.hashes
        )
        legacyScenario.originalID = "wf-legacy"

        // Save QA scenarios & links:
        // - validate -> linked existing scenario ("checkout-happy")
        // - submit -> link to a scenario that will be deleted ("deleted-tax-check")
        // - receipt / promo-entry -> no link
        try QAStore.saveScenario(makeQAScenario(id: "checkout-happy", title: "Checkout happy path"), root: root)
        try QAStore.saveScenario(makeQAScenario(id: "deleted-tax-check", title: "Deleted tax check"), root: root)
        try WorkflowQALinkStore.setLink(workflowID: "wf-checkout", stepID: "validate", scenarioID: "checkout-happy", root: root)
        try WorkflowQALinkStore.setLink(workflowID: "wf-checkout", stepID: "submit", scenarioID: "deleted-tax-check", root: root)
        QAStore.deleteScenario("deleted-tax-check", root: root)

        // Commit 2 (PR base): prepend 10 lines to CheckoutFlow.swift so saved Commit 1 coordinates are shifted!
        let banner = (1...10).map { "// Header comment line \($0)" }.joined(separator: "\n") + "\n"
        try write(banner + originCheckout, to: root, path: "Sources/CheckoutFlow.swift")
        _ = try runGit(["add", "."], in: root)
        _ = try runGit(["commit", "-m", "base: prepend header comments shifting lines by +10"], in: root)
        let baseCommit = try runGit(["rev-parse", "HEAD"], in: root)

        // Commit 3 (PR head):
        // - Edits shifted validateOrder (direct hit on validate!)
        // - Edits debugNotice in the same file (unrelated change -> NO direct hit!)
        // - Edits TaxRules.calculateTax (shared helper outside saved range -> 2-hop indirect hit on submit!)
        // - Edits ReceiptRenderer.footer (file-level dep only for renderReceipt -> NO indirect hit on receipt!)
        // - Deletes LegacyPromo.swift (deleted file direct hit on promo-entry!)
        let headCheckout = (banner + originCheckout)
            .replacingOccurrences(of: "return max(0, amount)", with: "return max(1, amount)")
            .replacingOccurrences(of: "return \"v1\"", with: "return \"v2-debug\"")
        let headTax = originTax.replacingOccurrences(of: "return amount / 10", with: "return amount / 8")
        let headReceipt = originReceipt.replacingOccurrences(of: "return \"-- \" + note", with: "return \"** \" + note")
        try write(headCheckout, to: root, path: "Sources/CheckoutFlow.swift")
        try write(headTax, to: root, path: "Sources/TaxRules.swift")
        try write(headReceipt, to: root, path: "Sources/ReceiptRenderer.swift")
        try FileManager.default.removeItem(at: root.appendingPathComponent("Sources/LegacyPromo.swift"))
        _ = try runGit(["add", "-A"], in: root)
        _ = try runGit(["commit", "-m", "head: change validation, tax helper, receipt footer, debug notice, remove legacy promo"], in: root)
        let headCommit = try runGit(["rev-parse", "HEAD"], in: root)
        let diffText = try runGit(["diff", baseCommit, headCommit, "--no-color", "-U3"], in: root)

        // Add an unverified workflow whose hash matches nothing in git history (citing lines touched by diff!)
        var unverifiedScenario = ProcessScenario(
            id: "wf-unverified",
            graph: ProcessGraph(
                summary: .init(title: "Unverified Workflow",
                    question: "Unverified?",
                    takeaway: "Stale",
                    omitted: ""),
                nodes: [
                    ProcessGraph.Node(id: "u1", kind: .entry, details: .init(title: "Unverified step", symbol: "CheckoutFlow.validateOrder",
                                      explanation: "Stale", input: "", output: ""),
                                      sources: [.init(path: "Sources/CheckoutFlow.swift", line: 19, endLine: 21, note: "Stale")]),
                    ProcessGraph.Node(id: "u2", kind: .exit, details: .init(title: "Done", symbol: "CheckoutFlow.validateOrder",
                                      explanation: "Done", input: "", output: ""),
                                      sources: [.init(path: "Sources/CheckoutFlow.swift", line: 20, endLine: 20, note: "Done")]),
                ],
                edges: [.init(id: "ue1", ends: .init(from: "u1", to: "u2"), label: "Next",
                              sources: [.init(path: "Sources/CheckoutFlow.swift", line: 20, endLine: 20, note: "Next")])],
                version: 1
            ),
            createdAt: Date(timeIntervalSince1970: 1_700_000_000),
            signatures: [:],
            sourceHashes: ["Sources/CheckoutFlow.swift": String(repeating: "f", count: 64)]
        )
        unverifiedScenario.originalID = "wf-unverified"

        let report = PRWorkflowImpactRunner.run(
            diffText: diffText,
            scenarios: [checkoutScenario, legacyScenario, unverifiedScenario],
            baseCommit: baseCommit,
            headCommit: headCommit,
            modulesFiles: Array(allowedPaths),
            currentSignatures: [:],
            root: root,
            projectRoot: root
        )

        // Coverage incomplete because of wf-unverified, yet confirmed direct & indirect hits MUST still be shown!
        XCTAssertFalse(report.coverageComplete)
        XCTAssertNil(report.emptyStateMessage)
        XCTAssertEqual(report.incompleteWorkflows.map(\.workflowID), ["wf-unverified"])
        XCTAssertFalse(report.directHits.contains(where: { $0.workflowID == "wf-unverified" }), "Unverified line-number overlap must be omitted")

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

        // Patch-only fallback (baseCommit == nil): incomplete coverage, omits hits, no false "No affected workflows found"
        let patchOnly = PRWorkflowImpactRunner.run(
            diffText: diffText,
            scenarios: [checkoutScenario],
            baseCommit: nil,
            headCommit: nil,
            modulesFiles: Array(allowedPaths),
            currentSignatures: [:],
            root: root,
            projectRoot: root
        )
        XCTAssertFalse(patchOnly.coverageComplete)
        XCTAssertTrue(patchOnly.directHits.isEmpty)
        XCTAssertTrue(patchOnly.indirectHits.isEmpty)
        XCTAssertNil(patchOnly.emptyStateMessage)

        // Clean PR touching an unrelated file with complete coverage -> "No affected workflows found"
        try write("let unrelated = 1\n", to: root, path: "Sources/Unrelated.swift")
        _ = try runGit(["add", "Sources/Unrelated.swift"], in: root)
        _ = try runGit(["commit", "-m", "unrelated file only"], in: root)
        let cleanHead = try runGit(["rev-parse", "HEAD"], in: root)
        let cleanDiff = try runGit(["diff", headCommit, cleanHead, "--no-color", "-U3"], in: root)
        let cleanReport = PRWorkflowImpactRunner.run(
            diffText: cleanDiff,
            scenarios: [checkoutScenario],
            baseCommit: headCommit,
            headCommit: cleanHead,
            modulesFiles: Array(allowedPaths) + ["Sources/Unrelated.swift"],
            currentSignatures: [:],
            root: root,
            projectRoot: root
        )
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

        // Command parsing validation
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

        // Verify ToolTabsRouter.openQAScenario opens the QA tab and selects the requested scenario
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

    // MARK: - 3. Real Shipping WKWebView UI Verification (I-3, I-4, I-5)

    @MainActor
    func testShippingWebViewProcessQALinkingAndPRWorkflowImpactRendering() throws {
        let editor = try XCTUnwrap(Bundle.main.url(forResource: "index", withExtension: "html", subdirectory: "Editor"))
            .deletingLastPathComponent()
        _ = NSApplication.shared
        let config = WKWebViewConfiguration()
        config.websiteDataStore = .nonPersistent()
        let bridge = ComparisonBridgeRecorder()
        config.userContentController.add(bridge, name: "bridge")
        let contract = try BridgeContract(contentsOf: editor.appendingPathComponent("js/bridge-contract.json"))
        config.userContentController.addUserScript(contract.userScript)
        let web = WKWebView(frame: NSRect(x: 0, y: 0, width: 1400, height: 900), configuration: config)
        let window = NSWindow(contentRect: web.frame, styleMask: [.titled], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.contentView = web
        defer {
            web.stopLoading()
            web.navigationDelegate = nil
            config.userContentController.removeScriptMessageHandler(forName: "bridge")
            window.contentView = nil
            window.close()
        }

        func spin(_ seconds: TimeInterval, until done: () -> Bool) {
            let end = Date().addingTimeInterval(seconds)
            while !done() && Date() < end {
                RunLoop.main.run(mode: .default, before: Date().addingTimeInterval(0.05))
            }
        }

        func evalJS(_ body: String) throws -> String {
            var result: Result<Any, Error>?
            web.callAsyncJavaScript(body, arguments: [:], in: nil, in: .page) { result = $0 }
            spin(20) { result != nil }
            let value = try XCTUnwrap(result, "JS evaluation completed").get()
            return value as? String ?? String(describing: value)
        }

        let loaded = ComparisonPageLoad()
        web.navigationDelegate = loaded
        web.loadFileURL(editor.appendingPathComponent("index.html"), allowingReadAccessTo: editor)
        spin(20) { loaded.done }
        XCTAssertTrue(loaded.done, "shipping editor loaded")
        guard loaded.done else { return }

        // A. Process Explorer QA scenario link creation, replacement, removal, open, and deleted state
        let processCheck = try evalJS("""
            const scenario = {
                id: 'wf-checkout',
                originalID: 'wf-checkout',
                createdAt: '2026-12-07T00:00:00Z',
                signatures: {},
                sourceHashes: {},
                graph: {
                    version: 1,
                    title: 'User Checkout',
                    question: 'How does checkout work?',
                    takeaway: 'Checkout steps',
                    omitted: '',
                    nodes: [
                        { id: 'step-validate', parent: null, kind: 'entry', title: 'Validate order', symbol: 'Checkout.validate',
                          explanation: 'Validates amount', input: 'amount', output: 'ok',
                          sources: [{ path: 'Sources/Checkout.swift', line: 10, endLine: 15, note: 'Validation' }] },
                        { id: 'step-charge', parent: null, kind: 'exit', title: 'Charge card', symbol: 'Checkout.charge',
                          explanation: 'Charges card', input: 'ok', output: 'receipt',
                          sources: [{ path: 'Sources/Checkout.swift', line: 20, endLine: 25, note: 'Charge' }] }
                    ],
                    edges: [
                        { id: 'e1', from: 'step-validate', to: 'step-charge', kind: 'next', label: 'Proceed',
                          sources: [{ path: 'Sources/Checkout.swift', line: 15, endLine: 16, note: 'Next' }] }
                    ]
                }
            };
            const basePayload = {
                root: '/tmp/wf-web',
                busy: false,
                prSources: [],
                filters: [],
                describing: [],
                outlining: [],
                searchSummaries: {},
                searchAnswers: {},
                understandingAnswers: {},
                edgeNotes: {},
                codeSequenceDiagrams: [],
                codeSequenceInfo: [],
                automaticState: { state: 'idle', detail: '' },
                automaticAnalysis: false,
                processLanguages: { document: 'Source language' },
                qaScenarios: [
                    { id: 'qa-happy', title: 'Checkout Happy Path' },
                    { id: 'qa-retry', title: 'Checkout Retry Recovery' }
                ],
                qaLinks: [],
                snapshot: {
                    scannedAt: '2026-12-07T00:00:00Z',
                    views: [{ id: 'modules', nodes: [
                        { id: 'm:', kind: 'root', name: 'Repo' },
                        { id: 'm:Sources/Checkout.swift', parent: 'm:', kind: 'file', name: 'Checkout.swift', path: 'Sources/Checkout.swift', language: 'swift' }
                    ], edges: [] }],
                    coverage: {},
                    deploymentHints: [],
                    processGraphs: [scenario],
                    processCatalogs: []
                }
            };
            window.showArchitecture(basePayload);
            document.querySelector('[data-arch-view="process"]').click();
            window.setProcessState('/tmp/wf-web', {
                levels: { 'wf-checkout|': { nodes: scenario.graph.nodes, edges: scenario.graph.edges, boundary: [] } },
                snippets: {},
                errors: {}
            });
            const statusEl = document.querySelector('.process-qa-status');
            const selectEl = document.querySelector('.process-qa-select');
            const removeBtn = document.querySelector('.process-qa-remove');
            const openBtn = document.querySelector('.process-qa-open');
            const initial = { state: statusEl.dataset.qaState, text: statusEl.textContent, removeHidden: removeBtn.hidden, openHidden: openBtn.hidden };

            // Create link by selecting qa-happy
            selectEl.value = 'qa-happy';
            selectEl.dispatchEvent(new Event('change'));
            window.setProcessState('/tmp/wf-web', {
                levels: { 'wf-checkout|': { nodes: scenario.graph.nodes, edges: scenario.graph.edges, boundary: [] } },
                snippets: {},
                errors: {},
                qaScenarios: basePayload.qaScenarios,
                qaLinks: [{ workflowID: 'wf-checkout', stepID: 'step-validate', scenarioID: 'qa-happy', scenarioTitle: 'Checkout Happy Path' }]
            });
            const afterLink = { state: statusEl.dataset.qaState, text: statusEl.textContent, removeHidden: removeBtn.hidden, openHidden: openBtn.hidden };
            openBtn.click();

            // Replace link by selecting qa-retry
            selectEl.value = 'qa-retry';
            selectEl.dispatchEvent(new Event('change'));

            // Remove link by clicking Remove link
            removeBtn.click();

            // Deleted QA scenario state in Process Explorer
            window.setProcessState('/tmp/wf-web', {
                levels: { 'wf-checkout|': { nodes: scenario.graph.nodes, edges: scenario.graph.edges, boundary: [] } },
                snippets: {},
                errors: {},
                qaScenarios: [{ id: 'qa-happy', title: 'Checkout Happy Path' }],
                qaLinks: [{ workflowID: 'wf-checkout', stepID: 'step-validate', scenarioID: 'qa-gone', scenarioTitle: 'Removed Scenario' }]
            });
            const deletedState = { state: statusEl.dataset.qaState, text: statusEl.textContent, removeHidden: removeBtn.hidden, openHidden: openBtn.hidden };
            return JSON.stringify({ initial, afterLink, deletedState });
        """)
        let parsedProcess = try XCTUnwrap(JSONSerialization.jsonObject(with: Data(processCheck.utf8)) as? [String: [String: Any]])
        XCTAssertEqual(parsedProcess["initial"]?["state"] as? String, "noLink")
        XCTAssertEqual(parsedProcess["initial"]?["removeHidden"] as? Bool, true)
        XCTAssertEqual(parsedProcess["afterLink"]?["state"] as? String, "linked")
        XCTAssertEqual(parsedProcess["afterLink"]?["removeHidden"] as? Bool, false)
        XCTAssertEqual(parsedProcess["afterLink"]?["openHidden"] as? Bool, false)
        XCTAssertEqual(parsedProcess["deletedState"]?["state"] as? String, "deleted")
        XCTAssertEqual(parsedProcess["deletedState"]?["removeHidden"] as? Bool, false)
        XCTAssertEqual(parsedProcess["deletedState"]?["openHidden"] as? Bool, true)

        let setLinks = bridge.sent("setProcessStepQALink")
        XCTAssertEqual(setLinks.count, 2)
        XCTAssertEqual(setLinks[0]["scenarioID"] as? String, "qa-happy")
        XCTAssertEqual(setLinks[1]["scenarioID"] as? String, "qa-retry")
        XCTAssertEqual(bridge.sent("removeProcessStepQALink").count, 1)
        XCTAssertEqual(bridge.sent("openQAScenario").first?["id"] as? String, "qa-happy")

        // B. PR X-Ray workflow impact rendering: direct vs indirect separation, chain links, stale evidence,
        //    incomplete coverage alongside confirmed hits, empty-state gating, supporting diff link & QA open
        bridge.messages.removeAll()
        let prCheck = try evalJS("""
            const makePRPayload = function(workflowImpact) {
                return {
                    mode: 'pr',
                    root: '/tmp/wf-web',
                    busy: false,
                    prSources: [{ id: 'local', title: 'All local changes' }],
                    filters: [],
                    describing: [],
                    outlining: [],
                    searchSummaries: {},
                    searchAnswers: {},
                    understandingAnswers: {},
                    edgeNotes: {},
                    codeSequenceDiagrams: [],
                    codeSequenceInfo: [],
                    automaticState: { state: 'idle', detail: '' },
                    automaticAnalysis: false,
                    processLanguages: { document: 'Source language' },
                    qaScenarios: [{ id: 'qa-happy', title: 'Checkout Happy Path' }],
                    qaLinks: [],
                    pr: {
                        source: { id: 'local', title: 'All local changes' },
                        files: [
                            { path: 'Sources/Checkout.swift', additions: 1, deletions: 1, ranges: [[12, 12]] },
                            { path: 'Sources/Tax.swift', additions: 1, deletions: 1, ranges: [[5, 5]] }
                        ],
                        reviewed: false,
                        dependencies: [],
                        chat: [],
                        workflowImpact: workflowImpact
                    },
                    snapshot: {
                        scannedAt: '2026-12-07T00:00:00Z',
                        views: [{ id: 'modules', nodes: [
                            { id: 'm:', kind: 'root', name: 'Repo' },
                            { id: 'm:Sources/Checkout.swift', parent: 'm:', kind: 'file', name: 'Checkout.swift', path: 'Sources/Checkout.swift', language: 'swift' },
                            { id: 'm:Sources/Tax.swift', parent: 'm:', kind: 'file', name: 'Tax.swift', path: 'Sources/Tax.swift', language: 'swift' }
                        ], edges: [] }],
                        coverage: {},
                        deploymentHints: []
                    }
                };
            };

            // 1. Mixed hits + incomplete coverage + all 3 QA states
            window.showArchitecture(makePRPayload({
                coverageComplete: false,
                evaluatedWorkflowCount: 2,
                directHits: [
                    {
                        id: 'd1', kind: 'direct', workflowID: 'wf-checkout', workflowTitle: 'User Checkout',
                        stepID: 'step-validate', stepTitle: 'Validate order', stepSymbol: 'Checkout.validate',
                        citedPath: 'Sources/Checkout.swift', citedLine: 10, citedEndLine: 15,
                        verification: 'mappedBase', isStale: true,
                        evidenceNote: 'Stale source evidence: reliably mapped across line movement.',
                        diff: { path: 'Sources/Checkout.swift', line: 12, endLine: 12, baseLine: 12, baseEndLine: 12, hunkHeader: '@@ -10,5 +10,5 @@', deleted: false },
                        chain: [],
                        qaScenario: { state: 'linked', scenarioID: 'qa-happy', scenarioTitle: 'Checkout Happy Path' }
                    },
                    {
                        id: 'd2', kind: 'direct', workflowID: 'wf-checkout', workflowTitle: 'User Checkout',
                        stepID: 'step-charge', stepTitle: 'Charge card', stepSymbol: 'Checkout.charge',
                        citedPath: 'Sources/Checkout.swift', citedLine: 20, citedEndLine: 25,
                        verification: 'verifiedBase', isStale: false,
                        diff: { path: 'Sources/Checkout.swift', line: 22, endLine: 22, deleted: false },
                        chain: [],
                        qaScenario: { state: 'noLink' }
                    }
                ],
                indirectHits: [
                    {
                        id: 'i1', kind: 'indirect', workflowID: 'wf-checkout', workflowTitle: 'User Checkout',
                        stepID: 'step-submit', stepTitle: 'Submit order', stepSymbol: 'Checkout.submit',
                        citedPath: 'Sources/Checkout.swift', citedLine: 4, citedEndLine: 8,
                        verification: 'verifiedBoth', isStale: false,
                        diff: { path: 'Sources/Tax.swift', line: 5, endLine: 5, baseLine: 5, baseEndLine: 5, hunkHeader: '@@ -3,5 +3,5 @@', deleted: false },
                        chain: [
                            { fromSymbol: 'Checkout.submit', fromPath: 'Sources/Checkout.swift', fromLine: 6, toSymbol: 'Pricing.total', toPath: 'Sources/Pricing.swift', toLine: 10, kind: 'call', expression: 'Pricing.total(...)' },
                            { fromSymbol: 'Pricing.total', fromPath: 'Sources/Pricing.swift', fromLine: 12, toSymbol: 'Tax.compute', toPath: 'Sources/Tax.swift', toLine: 4, kind: 'call', expression: 'Tax.compute(...)' }
                        ],
                        qaScenario: { state: 'deleted', scenarioID: 'qa-old', scenarioTitle: 'Removed Tax QA' }
                    }
                ],
                incompleteWorkflows: [
                    {
                        workflowID: 'wf-stale', workflowTitle: 'Stale Billing',
                        gaps: [{ stepID: 's1', stepTitle: 'Bill', path: 'Sources/Billing.swift', line: 1, endLine: 10, reason: 'Unverified source hash.' }]
                    }
                ],
                staleEvidence: [
                    { workflowID: 'wf-checkout', workflowTitle: 'User Checkout', stepID: 'step-validate', stepTitle: 'Validate order',
                      path: 'Sources/Checkout.swift', line: 10, endLine: 15, verification: 'mappedBase', reason: 'Mapped across line movement.' }
                ],
                emptyStateMessage: null
            }));

            const section = document.querySelector('[data-wf-impact="true"]');
            const mixed = {
                directCount: section.querySelectorAll('[data-wf-group="direct"] [data-wf-hit-kind="direct"]').length,
                indirectCount: section.querySelectorAll('[data-wf-group="indirect"] [data-wf-hit-kind="indirect"]').length,
                chainLinks: section.querySelectorAll('[data-wf-chain-link="true"]').length,
                staleBadges: section.querySelectorAll('[data-wf-stale-hit="true"]').length,
                incompletePresent: !!section.querySelector('[data-wf-coverage="incomplete"]'),
                qaStates: Array.from(section.querySelectorAll('[data-qa-state]')).map(el => el.dataset.qaState),
                hasEmptyText: section.textContent.includes('No affected workflows found')
            };
            section.querySelector('[data-wf-group="direct"] [data-wf-action="open-diff"]').click();
            section.querySelector('[data-wf-group="direct"] [data-wf-action="open-qa"]').click();

            // 2. Incomplete coverage with zero hits MUST NOT show "No affected workflows found"
            window.showArchitecture(makePRPayload({
                coverageComplete: false,
                evaluatedWorkflowCount: 1,
                directHits: [],
                indirectHits: [],
                incompleteWorkflows: [
                    { workflowID: 'wf-stale', workflowTitle: 'Stale Billing',
                      gaps: [{ path: 'Sources/Billing.swift', line: 1, endLine: 10, reason: 'Unverified.' }] }
                ],
                staleEvidence: [],
                emptyStateMessage: null
            }));
            const incompleteEmpty = {
                incompletePresent: !!document.querySelector('[data-wf-coverage="incomplete"]'),
                hasEmptyText: document.querySelector('[data-wf-impact="true"]').textContent.includes('No affected workflows found')
            };

            // 3. Complete coverage with zero hits MUST show "No affected workflows found"
            window.showArchitecture(makePRPayload({
                coverageComplete: true,
                evaluatedWorkflowCount: 1,
                directHits: [],
                indirectHits: [],
                incompleteWorkflows: [],
                staleEvidence: [],
                emptyStateMessage: 'No affected workflows found'
            }));
            const completeEmpty = {
                hasEmptyEl: !!document.querySelector('[data-wf-empty="complete"]'),
                emptyText: (document.querySelector('[data-wf-empty="complete"]') || {}).textContent || ''
            };
            return JSON.stringify({ mixed, incompleteEmpty, completeEmpty });
        """)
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

        // Verify bridge messages from PR X-Ray clicks
        let openFiles = bridge.sent("openFile")
        XCTAssertEqual(openFiles.first?["path"] as? String, "Sources/Checkout.swift")
        XCTAssertEqual(openFiles.first?["line"] as? Int, 12)
        XCTAssertEqual(openFiles.first?["fromPR"] as? Bool, true)
        let openQA = bridge.sent("openQAScenario")
        XCTAssertEqual(openQA.first?["id"] as? String, "qa-happy")
    }
}
