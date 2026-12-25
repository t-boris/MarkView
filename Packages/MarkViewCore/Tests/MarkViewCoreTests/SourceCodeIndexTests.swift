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
        XCTAssertEqual(first.groups.map(\.name), ["Order"])
        XCTAssertTrue(first.relations.contains { $0.name == "OrderStore" && $0.targetPath == "Other/Store.swift" })

        let xray = try SourceCodeIndex.snapshot(root: root, texts: files, scope: "xray")
        XCTAssertEqual(xray.id, first.id)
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
        XCTAssertEqual(graph.groups.map(\.name), ["optionsmath", "risk"])
        let call = try XCTUnwrap(graph.relations.first { $0.kind == .calls && $0.name == "Margin" })
        XCTAssertEqual(call.source.filePath, main)
        XCTAssertEqual(call.targetPath, target)
        XCTAssertNotNil(call.targetDeclaration)
        XCTAssertTrue(try SourceCodeIndex.relations(root: root, snapshot: graph.id, path: target, incoming: true).contains(call))
        XCTAssertTrue(try SourceCodeIndex.crossings(root: root, snapshot: graph.id).contains { $0.kind == .calls && $0.count == 1 })
    }
    func testScriptPackageMembershipFollowsDeclaredEntryAndImports() {
        let files = [
            "shell/entry.ts": "import { start } from '../shared/start';\nstart();",
            "shared/start.ts": "export function start() {}",
            "shell/unrelated.ts": "export function other() {}",
            "shell/event.go": "package events\nfunc Send() {}",
            "shell/more.go": "package events\nfunc Check() {}",
        ]
        let source = SourceCodeIndex.analyze(
            texts: files, configurations: [
                "go.mod": "module example.com/probe",
                "shell/package.json": #"{"name":"@example/shell","source":"entry.ts","exports":{"./event":"./event.go"}}"#,
            ]
        )
        let package = source.groups.first { $0.name == "@example/shell" }
        XCTAssertEqual(package?.paths, ["shared/start.ts", "shell/entry.ts", "shell/event.go"])
        XCTAssertEqual(source.groups.first { $0.name == "events" }?.paths, ["shell/more.go"])
        XCTAssertEqual(package?.evidence.first?.filePath, "shell/package.json")
    }

}
