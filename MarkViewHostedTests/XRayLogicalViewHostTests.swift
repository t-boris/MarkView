import Foundation
import WebKit
import XCTest
import MarkViewCore
@testable import MarkView

final class XRayLogicalViewHostTests: XCTestCase {
    func testUsesIndexedEvidenceAndExactMembershipAcrossFolders() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let sources = [
            "Models/Cart/Store.swift": "struct CartStore { let count: Int }",
            "Other/CartScreen.swift": "struct CartView { let store: CartStore }",
            "Models/Cart/Unrelated.swift": "struct Unrelated { let value: Int }",
        ]
        let indexed = try SourceCodeIndex.snapshot(root: root, texts: sources, scope: "xray")
        let modules = ArchView(id: "modules", nodes: sources.keys.sorted().map { path in
            ArchNode(id: "m:" + path, parent: "m:", kind: "file", name: path, path: path, language: "swift")
        }, edges: [])
        var base = ArchitectureSnapshot(views: [modules], coverage: [:], metrics: [:], deploymentHints: [], scannedAt: Date())
        let plan = XRayDigest.plan(root: root, modules: modules, indexed: indexed)
        base.logicalSignature = plan.signature
        let clustered = XRayCluster.clusters(plan: plan)
        XCTAssertEqual(clustered.map(\.name), ["CartStore"])
        XCTAssertEqual(Set(clustered.first?.units ?? []), ["Models/Cart/Store.swift", "Other/CartScreen.swift"])

        let projected = LogicalView.applyClusters(clustered, to: base)
        let logical = try XCTUnwrap(projected.view("logical"))
        XCTAssertEqual(logical.nodes.first { $0.path == "Other/CartScreen.swift" }?.parent, "l:c:c-system:Models/Cart/Store.swift")
        XCTAssertEqual(logical.nodes.first { $0.path == "Models/Cart/Unrelated.swift" }?.parent, "l:c:_other")
        XCTAssertFalse(logical.nodes.contains { $0.kind == "dir" })
        let code = CodeArchitecture.view(projected)
        XCTAssertFalse(code.nodes.contains { $0.kind == "dir" })
        XCTAssertEqual(code.nodes.filter { $0.kind == "layer" }.map(\.name), ["Indexed components", "Unclassified code"])
    }

    func testCodeUsesCurrentIndexAlongsideFreshAnalysisAndWithoutStaleOwnership() throws {
        let files = ["one.ts", "two.ts", "unresolved.ts"]
        let root = ArchNode(id: "m:", kind: "root", name: "Project", signature: "current")
        let modules = ArchView(id: "modules", nodes: [root] + files.map { path in
            ArchNode(id: "m:" + path, parent: "m:", kind: "file", name: path, path: path, language: "typescript")
        }, edges: [])
        let base = ArchitectureSnapshot(views: [modules], coverage: [:], metrics: [:], deploymentHints: [], scannedAt: Date())
        let group = XRayCluster.Cluster(id: "orders", units: Array(files.prefix(2)), name: "Orders")
        var snapshot = LogicalView.applyClusters([group], to: base)
        let prior = CodeArchitectureModel.Component(id: "previous", name: "Saved component", purpose: "", parent: "",
                                                    layer: "application", paths: ["one.ts"], evidence: "one.ts:1")
        snapshot.codeModel = CodeArchitectureModel(name: "Older build", purpose: "", components: [prior], signature: "old")
        let stale = CodeArchitecture.view(snapshot)
        XCTAssertFalse(stale.nodes.contains { $0.name == prior.name })
        XCTAssertEqual(stale.nodes.first { $0.name == "Orders" }?.files, 2)
        XCTAssertEqual(stale.nodes.first { $0.id == "code:f:unresolved.ts" }?.role, "other")

        snapshot.codeModel?.signature = "current"
        let current = CodeArchitecture.view(snapshot)
        XCTAssertEqual(current.nodes.first { $0.name == prior.name }?.files, 1)
        XCTAssertEqual(current.nodes.first { $0.name == "Orders" }?.files, 1)
        XCTAssertEqual(current.nodes.first { $0.id == "code:f:two.ts" }?.role, "indexed")

        let coverage = CodeArchitecture.coverage(modules: modules, model: snapshot.codeModel, skipped: [],
                                                 capabilities: .current, indexedPaths: CodeArchitecture.indexedPaths(snapshot))
        XCTAssertEqual(coverage.unassignedFiles, 1)
        XCTAssertEqual(coverage.languages.first?.partial, 1)
    }

    func testUnrelatedDirectoriesCannotSplitAComponent() {
        let modules = ArchView(id: "modules", nodes: ["A/View.swift", "B/Store.swift"].map {
            ArchNode(id: "m:" + $0, kind: "file", name: $0, path: $0, language: "swift")
        }, edges: [])
        let base = ArchitectureSnapshot(views: [modules], coverage: [:], overrides: ["A": "c-cart"], deploymentHints: [], scannedAt: Date())
        let source = XRayCluster.Cluster(id: "cart", units: ["B/Store.swift"], name: "Cart")
        let mapped = LogicalView.applyClusters([source], to: base)
        XCTAssertNil(mapped.view("modules")?.nodes.first { $0.path == "A/View.swift" }?.component)
        XCTAssertEqual(mapped.view("modules")?.nodes.last?.component, "c-cart")
    }
}

extension XRayLogicalViewHostTests {
    func testFunctionalAndTechnicalTreesShareOnlyDeclarationEvidence() throws {
        let path = "mixed.swift"
        let text = "func submitOrder() { checkRisk() }\nfunc checkRisk() {}"
        let index = SourceCodeIndex.analyze(texts: [path: text])
        let symbols = index.declarations(in: path)
        let submit = try XCTUnwrap(symbols.first { $0.name == "submitOrder" })
        let risk = try XCTUnwrap(symbols.first { $0.name == "checkRisk" })
        let modules = ArchView(id: "modules", nodes: [
            ArchNode(id: "m:", kind: "root", name: "Desk", signature: "fresh"),
            ArchNode(id: "m:" + path, parent: "m:", kind: "file", name: path, path: path, language: "swift")
        ], edges: [])
        let model = CodeArchitectureModel(name: "Desk", purpose: "", components: [
            .init(id: "trade", name: "Dispatcher", purpose: "", parent: "", layer: "Trading runtime",
                  paths: [path], evidence: path + ":1", declarations: [submit.id]),
            .init(id: "risk", name: "Limits", purpose: "", parent: "trade", layer: "Evaluation",
                  paths: [path], evidence: path + ":2", declarations: [risk.id])
        ], signature: "fresh")
        let feature = FeatureEvidence(id: "order", title: "Create orders", path: "proposal.md", detail: "")
        let input = InterpretationInput(index: index, files: [path], features: [feature], model: model)
        let source = try XCTUnwrap(input.sources.first { $0.value == [submit.id] }?.key)
        let check = try XCTUnwrap(input.sources.first { $0.value == [risk.id] }?.key)
        var map = ArchitectureInterpretation(capabilities: [
            .init(id: "orders", name: "Orders", purpose: "", parent: "", layer: "Customer workflows",
                  sources: [], features: [], uses: [], partial: false),
            .init(id: "create", name: "Place order", purpose: "", parent: "orders", layer: "Placement",
                  sources: [source], features: ["f0"], uses: ["check"], partial: true),
            .init(id: "check", name: "Verify exposure", purpose: "", parent: "", layer: "Safeguards",
                  sources: [check], features: [], uses: [], partial: false)
        ], organs: [.init(id: "orders", name: "Execution", purpose: "Routes orders", members: ["t0", "t1"], system: "Trading")])
        var snapshot = ArchitectureSnapshot(views: [modules], coverage: [:], deploymentHints: [], scannedAt: Date(),
                                            codeModel: model, interpretation: try map.resolved(in: input), features: [feature])
        let code = CodeArchitecture.view(snapshot, index: index)
        XCTAssertEqual(code.nodes.filter { $0.kind == "file" }.count, 1)
        XCTAssertEqual(code.nodes.filter { $0.kind == "moduleRef" }.count, 1)
        XCTAssertEqual(code.nodes.filter { $0.name == "Dispatcher" }.count, 1)
        XCTAssertTrue(code.nodes.contains { $0.name == "Evaluation" && $0.parent == "code:component:cm:c:trade" })
        let audit = CodeArchitecture.auditMembership(code, index: index)
        XCTAssertNil(audit.members[path]?.layer, "a shared file has no single safe Audit layer")
        XCTAssertTrue(audit.members[path]?.name.contains("Limits") == true)
        let logical = FunctionalArchitecture.view(snapshot, index: index, code: code)
        XCTAssertFalse(logical.nodes.contains { $0.kind == "file" || $0.name == "Dispatcher" })
        XCTAssertEqual(logical.nodes.first { $0.name == "Place order" }?.implementations, ["code:d:" + submit.id])
        XCTAssertEqual(logical.nodes.first { $0.name == "Place order" }?.tech, "Partial")
        XCTAssertEqual(logical.nodes.first { $0.kind == "reference" }?.reference, "behavior:c:check")
        XCTAssertTrue(logical.edges.contains { $0.source == "behavior:c:create" && $0.target == "behavior:c:check" })
        let request = OrganismAnalysisRequest(repoRoot: URL(fileURLWithPath: "."), includeTestsAndDocs: false,
                                              processEntryHints: [], architecture: snapshot, index: index)
        XCTAssertEqual(request.proposals(in: index).first?.paths, [path])
        XCTAssertEqual(request.proposals(in: index).first?.system, "Trading")
        XCTAssertTrue(request.proposals(in: SourceCodeIndex.analyze(texts: [path: "func edited() {}"])).isEmpty)
        snapshot.codeModel?.signature = "previous"
        XCTAssertTrue(CodeArchitecture.view(snapshot, index: index).nodes.contains { $0.name == "Dispatcher" })
        map.capabilities[0].parent = "create"
        XCTAssertThrowsError(try map.resolved(in: input))
        map.capabilities[0].parent = ""
        map.capabilities[1].sources = ["invented"]
        XCTAssertThrowsError(try map.resolved(in: input))
    }
}

extension XRayLogicalViewHostTests {
    @MainActor
    func testDeploymentRejectsUnknownModulesAndCyclicHosts() {
        let node = ["id": "client", "parent": "", "runs": ["group:app"]] as [String: Any]
        XCTAssertEqual(ArchitectureStore.deploymentIDs(["nodes": [node]], allowed: ["group:app"]), ["client"])
        XCTAssertTrue(ArchitectureStore.deploymentIDs(["nodes": [node]], allowed: []).isEmpty)
        let cycle = [["id": "a", "parent": "b", "runs": []], ["id": "b", "parent": "a", "runs": []]]
        XCTAssertTrue(ArchitectureStore.deploymentIDs(["nodes": cycle], allowed: []).isEmpty)
    }

    @MainActor
    func testShippingPageProjectsOperationsAndNavigatesToSource() async throws {
        let path = "one.swift"
        let index = SourceCodeIndex.analyze(texts: [path: "func submitOrder() {}\nfunc cancelOrder() {}"])
        let modules = ArchView(id: "modules", nodes: [
            ArchNode(id: "m:", kind: "root", name: "Example"),
            ArchNode(id: "m:" + path, parent: "m:", kind: "file", name: path, path: path, language: "swift")
        ], edges: [])
        let store = ArchitectureStore()
        defer { store.reset() }
        store.sourceIndex = index
        store.snapshot = LogicalView.apply(ArchitectureSnapshot(views: [modules], coverage: [:], deploymentHints: [], scannedAt: Date()))
        let scope = try await ProcessDomain.resolve(ProcessTarget(view: "logical", node: "behavior:action:Submit order"), host: store)
        XCTAssertEqual(scope.paths, [path])
        XCTAssertEqual(scope.entryRanges[path]?.first?.lowerBound, 1)
        XCTAssertEqual(scope.entryRanges[path]?.count, 1)
        let payload = await store.payloadJSON()
        let page = try CodeArchitecturePage()
        defer { page.close() }
        for _ in 0..<300 where !page.loaded.done { try await Task.sleep(for: .milliseconds(50)) }
        XCTAssertTrue(page.loaded.done)
        let result = try await page.web.callAsyncJavaScript("""
        try {
        window.showArchitecture(\(payload));
        const graph = document.getElementById('arch-graph');
        for (let i=0; i<100 && !graph._cyreg?.cy; i++) await new Promise(r=>setTimeout(r,50));
        document.querySelector('[data-arch-view="logical"]').click();
        await new Promise(r=>setTimeout(r,450));
        const cy = graph._cyreg.cy;
        const submit = cy.getElementById('behavior:action:Submit order');
        if (!submit.length || !submit.parent().data('fill')) return JSON.stringify(cy.nodes().map(n=>n.id()));
        submit.emit('tap');
        const jump = Array.from(document.querySelectorAll('#arch-details .arch-path')).find(b=>b.textContent.includes('submitOrder'));
        if (!jump) return document.getElementById('arch-details').textContent;
        jump.click();
        await new Promise(r=>setTimeout(r,300));
        const selected = cy.nodes(':selected').first();
        const back = Array.from(document.querySelectorAll('#arch-details .arch-path')).find(b=>b.textContent.includes('Submit order'));
        const selection = [selected.id(), !!back, document.querySelector('[data-arch-view].on').dataset.archView];
        document.querySelector('[data-arch-view="docs"]').click();
        const reader = document.querySelector('.project-reader');
        return selection.concat(!!reader?.querySelector('article h1'), !!reader?.querySelector('figure')).join('|');
        } catch (error) { return String(error) + " " + error.stack; }
        """, arguments: [:], in: nil, contentWorld: .page) as? String
        XCTAssertEqual(result, "code:d:one.swift:1:submitOrder|true|code|true|true")
    }

    @MainActor
    func testProgressStagesAndBookMarkdownAndOrgansChapter() async throws {
        // BUG-167: multi-stage pipeline tracks active, completed, pending, and skipped stages.
        let store = ArchitectureStore()
        defer { store.reset() }
        store.beginPipeline(
            stages: [("scan", "Scan"), ("code", "Code map"), ("functional", "Logical map"), ("deployment", "Deployment")]
        )
        XCTAssertEqual(store.progress?.stages?.map(\.status), [.active, .pending, .pending, .pending])
        store.advanceStage("code", title: "Mapping code", usesAssistant: true, detail: "Reading files")
        XCTAssertEqual(store.progress?.stages?.map(\.status), [.completed, .active, .pending, .pending])
        store.markStage("deployment", status: .skipped)
        XCTAssertEqual(store.progress?.stages?.last?.status, .skipped)

        // BUG-171: excerpt strips duplicate H1, avoids mid-fence/mid-link cuts, and marks truncation cleanly.
        let doc = "# Payments\n\n## Overview\n\nSee [Guide](guide.md) and **bold** details.\n\n```swift\nlet total = 42\n```\n\n"
            + String(repeating: "Extra narrative sentence for truncation check. ", count: 20)
        let excerpt = FeatureEvidence.excerpt(from: doc, title: "Payments", limit: 160)
        XCTAssertFalse(excerpt.detail.hasPrefix("# Payments"))
        XCTAssertTrue(excerpt.truncated)
        XCTAssertFalse(excerpt.detail.contains("```swift") && !excerpt.detail.hasSuffix("```"))

        let index = SourceCodeIndex.analyze(texts: ["Pay.swift": "func chargeCard() {}"])
        let modules = ArchView(id: "modules", nodes: [
            ArchNode(id: "m:", kind: "root", name: "Shop"),
            ArchNode(id: "m:Pay.swift", parent: "m:", kind: "file", name: "Pay.swift", path: "Pay.swift", language: "swift")
        ], edges: [])
        let docs = ArchView(id: "docs", nodes: [
            ArchNode(id: "d:", kind: "root", name: "Shop"),
            ArchNode(id: "d:payments", parent: "d:", kind: "doc", name: "Payments", path: "docs/payments.md",
                     summary: excerpt.detail, summaryTruncated: excerpt.truncated)
        ], edges: [])
        store.sourceIndex = index
        store.snapshot = LogicalView.apply(ArchitectureSnapshot(views: [modules, docs], coverage: [:], deploymentHints: [], scannedAt: Date()))
        let payload = await store.payloadJSON()
        let page = try CodeArchitecturePage()
        defer { page.close() }
        for _ in 0..<300 where !page.loaded.done { try await Task.sleep(for: .milliseconds(50)) }
        let bookCheck = try await page.web.callAsyncJavaScript("""
        try {
        window.showArchitecture(\(payload));
        document.querySelector('[data-arch-view="docs"]').click();
        await new Promise(r=>setTimeout(r,200));
        const reader = document.querySelector('.project-reader');
        const navButtons = Array.from(reader.querySelectorAll('nav button'));
        const organsBtn = navButtons.find(b => b.textContent.includes('Organs and systems'));
        if (!organsBtn) return 'missing-organs-chapter';
        organsBtn.click();
        const absence = !!reader.querySelector('.book-absence');
        const docsBtn = navButtons.find(b => b.textContent.includes('Project documents'));
        if (!docsBtn) return 'missing-docs-chapter';
        docsBtn.click();
        const details = Array.from(reader.querySelectorAll('article details')).find(d => d.textContent.includes('Payments'));
        if (!details) return 'missing-payments-details';
        details.open = true;
        details.dispatchEvent(new Event('toggle'));
        const hasRenderedHeading = !!details.querySelector('.book-markdown h2');
        const hasBold = !!details.querySelector('.book-markdown strong');
        const hasRawHashes = (details.querySelector('.book-markdown')?.textContent || '').includes('## Overview');
        const hasTruncatedNotice = !!details.querySelector('[data-book-truncated="true"]');
        return [absence, hasRenderedHeading, hasBold, !hasRawHashes, hasTruncatedNotice].join('|');
        } catch (error) { return String(error); }
        """, arguments: [:], in: nil, contentWorld: .page) as? String
        XCTAssertEqual(bookCheck, "true|true|true|true|true")
    }

    @MainActor
    func testFunctionalActionParsingFiltersBadIDsAndCapsOverflowInsteadOfFailingShard() {
        let allowed: Set<String> = ["s0", "s1", "s2"]
        let mixed: [String: Any] = [
            "actions": [
                ["name": " Submit orders ", "sources": [" s0 ", "s999", "s0"]],
                ["name": "Hallucinated only", "sources": ["s888"]],
                ["name": "", "sources": ["s1"]],
                ["name": "Cancel orders", "sources": ["s1", "s2"]]
            ]
        ]
        let parsed = ArchitectureStore.actions(mixed, allowed: allowed)
        XCTAssertEqual(parsed, [
            .init(name: "Submit orders", sources: ["s0"]),
            .init(name: "Cancel orders", sources: ["s1", "s2"])
        ])
        let allInvalid: [String: Any] = ["actions": [["name": "Bad", "sources": ["s999"]]]]
        XCTAssertNil(ArchitectureStore.actions(allInvalid, allowed: allowed))
    }
}
