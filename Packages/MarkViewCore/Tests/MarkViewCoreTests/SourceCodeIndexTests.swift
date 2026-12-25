import Foundation
import XCTest
@testable import MarkViewCore

final class SourceCodeIndexTests: XCTestCase {
    func testSharedGenerationsAndIncrementalResolution() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        var files = [
            "Left/Service.swift": "struct OrderService { let store: OrderStore }",
            "Other/Store.swift": "struct OrderStore { let value: Int }",
        ]
        let first = try SourceCodeIndex.snapshot(root: root, texts: files, scope: "audit", historical: true)
        XCTAssertEqual(first.parsedFileCount, 2)
        XCTAssertEqual(first.groups.map(\.name), ["OrderStore"])
        XCTAssertTrue(first.relations.contains { $0.name == "OrderStore" && $0.targetPath == "Other/Store.swift" })

        let xray = try SourceCodeIndex.snapshot(root: root, texts: files, scope: "xray")
        XCTAssertEqual(xray.id, first.id)
        XCTAssertEqual(SourceCodeIndex.analyze(texts: files).id, xray.id)
        XCTAssertEqual(xray.parsedFileCount, 0)
        XCTAssertEqual(xray.resolvedFileCount, 0)

        files["Other/Store.swift"] = "struct OrderStore { let value: String }"
        let body = try SourceCodeIndex.snapshot(root: root, texts: files, scope: "xray")
        XCTAssertEqual(body.parsedFileCount, 1)
        XCTAssertEqual(body.resolvedFileCount, 1)

        files["Other/Store.swift"] = "struct AlternateStore { let value: Int }"
        let renamed = try SourceCodeIndex.snapshot(root: root, texts: files, scope: "xray")
        XCTAssertEqual(renamed.parsedFileCount, 1)
        XCTAssertEqual(renamed.resolvedFileCount, 2)
        XCTAssertEqual(renamed.relations, SourceCodeIndex.analyze(texts: files).relations)
        XCTAssertEqual(try SourceCodeIndex.stored(root: root, scope: "xray")?.id, renamed.id)
        XCTAssertTrue(try SourceCodeIndex.declarations(root: root, snapshot: renamed.id, name: "OrderStore").isEmpty)
        XCTAssertEqual(try SourceCodeIndex.declarations(root: root, snapshot: first.id, name: "OrderStore").count, 1)
    }

    func testGoPackagesAndAliasedCrossPackageCallsUseDeclarations() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let main = "cmd/unrelated/main.go"
        let target = "packages/go/internal/calculate.go"
        let files = [
            main: "// Command risk evaluates margin.\npackage main\nimport calc \"example.com/project/packages/go/internal\"\nfunc main() { calc.Margin() }",
            "packages/go/internal/first.go": "package optionsmath\nfunc Other() {}",
            target: "package optionsmath\nfunc Margin() {}",
        ]
        let manifests = ["go.mod": "module example.com/project"]
        let graph = try SourceCodeIndex.snapshot(root: root, texts: files, configurations: manifests, scope: "xray")
        XCTAssertEqual(graph.groups.map(\.paths), [[main, target]])
        let call = try XCTUnwrap(graph.relations.first { $0.kind == .calls && $0.name == "Margin" })
        XCTAssertEqual(call.source.filePath, main)
        XCTAssertEqual(call.targetPath, target)
        XCTAssertNotNil(call.targetDeclaration)
        XCTAssertTrue(try SourceCodeIndex.relations(root: root, snapshot: graph.id, path: target, incoming: true).contains(call))
    }

}

extension SourceCodeIndexTests {
    func testSystemsFollowLinksAndIgnoreFolders() {
        var files = [
            "one/Cart.swift": "struct Cart { let prices: PriceBook }",
            "two/PriceBook.swift": "struct PriceBook {}",
            "one/Mail.swift": "struct Mail { let queue: Outbox }",
            "two/Outbox.swift": "struct Outbox {}",
            "one/Lonely.swift": "struct Lonely {}",
        ]
        let groups = SourceCodeIndex.analyze(texts: files).groups
        XCTAssertEqual(groups.map(\.paths), [["one/Mail.swift", "two/Outbox.swift"], ["one/Cart.swift", "two/PriceBook.swift"]])

        // A file everything uses joins one system and does not glue the others together.
        files["shared/Log.swift"] = "struct Log {}"
        for (index, path) in ["one/Cart.swift", "one/Mail.swift"].enumerated() {
            files[path]? += "\nstruct Extra\(index) { let log: Log }"
        }
        for index in 0..<8 { files["use/User\(index).swift"] = "struct User\(index) { let log: Log }" }
        let shared = SourceCodeIndex.analyze(texts: files).groups
        XCTAssertTrue(shared.contains { $0.paths.contains("one/Cart.swift") && !$0.paths.contains("one/Mail.swift") })
        XCTAssertEqual(shared.filter { $0.paths.contains("shared/Log.swift") }.count, 1)
    }

    func testCallsReachTheSamePackageAndTheSameTypeInAnotherFile() {
        let index = SourceCodeIndex.analyze(texts: [
            "a/one.go": "package orders\nfunc Run() { check() }",
            "a/two.go": "package orders\nfunc check() {}",
            "b/Store.swift": "final class Store {\n    func save() { flush() }\n}",
            "c/Store+Disk.swift": "extension Store {\n    func flush() {}\n}",
        ])
        let calls = index.relations.filter { $0.kind == .calls }.map { $0.source.filePath + " > " + $0.targetPath }
        XCTAssertEqual(calls, ["a/one.go > a/two.go", "b/Store.swift > c/Store+Disk.swift"])
    }

    func testNamedCommandsHaveRealApplicationEntryPoints() {
        let index = SourceCodeIndex.analyze(texts: ["x/main.go": "package main\nfunc main() {}"],
                                            configurations: ["x/go.mod": "module example.org/execution\n"])
        XCTAssertEqual(index.groups.first?.paths, ["x/main.go"])
        XCTAssertEqual(index.groups.first?.layer, "application")
        XCTAssertEqual(index.groups.first?.layerEvidence?.first?.line, 2)
    }

    func testProductionOrgansExcludeTestsAndRejectChangedMembers() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let file = "Order.swift", test = "Tests/OrderTests.swift"
        let files = [file: "func sendOrder() {}", test: "func testSend() {}"]
        let source = try SourceCodeIndex.snapshot(root: root, texts: files, scope: "xray")
        let live = try SourceCodeIndex.snapshot(root: root, texts: files.filter { $0.key == file }, scope: "live")
        let organ = OrganismProposal(id: "execution", name: "Execution", purpose: "Routes orders", paths: [file, test])
        XCTAssertEqual(organ.validated(from: source, against: live, productionOnly: true)?.paths, [file])
        XCTAssertNil(organ.validated(from: source, against: live, productionOnly: false))
        let changed = try SourceCodeIndex.snapshot(root: root, texts: [file: "func sendOrder() { save() }"], scope: "live")
        XCTAssertNil(organ.validated(from: source, against: changed, productionOnly: true))
    }

    func testOrganProposalsUniteModulesWithoutChangingTheirIdentities() {
        let files = ["a/a.swift": "func sendOrder() {}", "b/b.swift": "func submitOrder() {}", "c/c.swift": "func other() {}"]
        var model = OrganismModelBuilder.buildFromFiles(snapshotId: "fixture", sourceKind: .liveWorkspace, gitRevision: "example", files: files)
        let original = model.modules.map(\.id)
        model.organProposals = [.init(id: "execution", name: "Execution", purpose: "Routes orders", paths: ["a/a.swift", "b/b.swift"], system: "Trading", role: .muscular)]
        let organs = OrganismOrganGrouping.group(model: model)
        XCTAssertEqual(organs.first { $0.name == "Execution" }?.moduleIds.count, 2)
        XCTAssertEqual(organs.first { $0.name == "Execution" }?.runtimeSystem, "Trading")
        XCTAssertEqual(organs.first { $0.name == "Execution" }?.runtimeRole, .muscular)
        XCTAssertEqual(organs.flatMap(\.moduleIds).sorted(), original.sorted())
        XCTAssertEqual(organs.first { $0.name == "Execution" }?.evidence?.responsibility, "Routes orders")
    }
}
