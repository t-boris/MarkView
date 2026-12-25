import Foundation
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
        XCTAssertEqual(clustered.map(\.name), ["Cart"])
        XCTAssertEqual(Set(clustered.first?.units ?? []), ["Models/Cart/Store.swift", "Other/CartScreen.swift"])

        let projected = LogicalView.applyClusters(clustered, names: [:], grouping: nil, to: base)
        let logical = try XCTUnwrap(projected.view("logical"))
        XCTAssertEqual(logical.nodes.first { $0.path == "Other/CartScreen.swift" }?.parent, "l:c:c-family:Cart")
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
        let group = XRayCluster.Cluster(id: "orders", units: Array(files.prefix(2)), group: "orders", files: 2, name: "Orders")
        var snapshot = LogicalView.applyClusters([group], names: [:], grouping: nil, to: base)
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
        let source = XRayCluster.Cluster(id: "cart", units: ["A/View.swift", "B/Store.swift"], group: "cart", files: 2, name: "Cart")
        let suggested: [String: [String: Any]] = ["cart": ["split": [["files": ["A"]], ["files": ["B"]]]]]
        XCTAssertEqual(LogicalView.divided([source], names: suggested).0.map(\.units), [source.units])
    }
}
