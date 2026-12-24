import Foundation
import XCTest
@testable import MarkViewCore

final class OrganismModelAndLayoutTests: XCTestCase {

    // MARK: - Helpers

    func makeTempGitRepo(name: String) throws -> URL {
        let dir = FileManager.default.temporaryDirectory
            .appendingPathComponent("mv-organism-\(name)-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        addTeardownBlock { try? FileManager.default.removeItem(at: dir) }

        try runGit(["init", "-b", "main"], in: dir)
        try runGit(["config", "user.name", "Organism Test"], in: dir)
        try runGit(["config", "user.email", "organism@example.com"], in: dir)
        return dir
    }

    @discardableResult
    func runGit(_ args: [String], in dir: URL) throws -> String {
        let res = Subprocess.runBlocking(SubprocessSpec(
            executable: "git",
            arguments: ["-C", dir.path] + args,
            timeout: 20
        ))
        guard res.succeeded else {
            throw XCTSkip("git \(args.joined(separator: " ")) failed: \(res.stderr)")
        }
        return res.stdout.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    func writeRepoFile(_ relPath: String, content: String, in repo: URL) throws {
        try AtomicFile.write(content, to: repo.appendingPathComponent(relPath))
    }

    func writeRepoData(_ relPath: String, data: Data, in repo: URL) throws {
        try AtomicFile.write(data, to: repo.appendingPathComponent(relPath))
    }

    @discardableResult
    func commitAll(_ message: String, in repo: URL) throws -> String {
        try runGit(["add", "-A"], in: repo)
        try runGit(["commit", "-m", message], in: repo)
        return try runGit(["rev-parse", "HEAD"], in: repo)
    }

    // MARK: - Test 4: Folder Scope Filtering (DEC-011)

    func testFolderScopeFilteringPreservesCoordinatesAndRestoresOverview() throws {
        let rev = String(repeating: "c", count: 40)
        let model = OrganismModelBuilder.buildFromFiles(
            snapshotId: OrganismSnapshotIdentity.committedId(gitRevision: rev),
            sourceKind: .committed,
            gitRevision: rev,
            files: [
                "go.mod": "module example.com/org\n\ngo 1.22\n",
                "cmd/api/main.go": "package main\n\nimport \"example.com/org/services/billing\"\n\nfunc main() { billing.Bill() }\n",
                "services/billing/bill.go": "package billing\n\nimport \"example.com/org/services/ledger\"\n\nfunc Bill() { ledger.Record() }\n",
                "services/ledger/record.go": "package ledger\n\nfunc Record() {}\n",
            ]
        )
        let fullLayout = OrganismLayoutEngine.computeInitialLayout(model: model)

        // Apply folder scope "services".
        let scoped = OrganismLayoutEngine.applyFolderScope(model: model, layout: fullLayout, folderPath: "services")
        XCTAssertEqual(scoped.folderPath, "services")

        let visibleModules = Set(scoped.model.modules.map(\.id))
        XCTAssertEqual(visibleModules, ["mod:services/billing", "mod:services/ledger"])
        XCTAssertFalse(visibleModules.contains("mod:cmd/api"))
        XCTAssertFalse(visibleModules.contains("mod:."))

        let visibleFiles = Set(scoped.model.files.map(\.filePath))
        XCTAssertEqual(visibleFiles, ["services/billing/bill.go", "services/ledger/record.go"])

        // Only internal vessel (billing -> ledger) remains; cross-boundary (cmd/api -> billing) is filtered out.
        XCTAssertEqual(scoped.model.moduleVessels.count, 1)
        XCTAssertEqual(scoped.model.moduleVessels[0].sourceModuleId, "mod:services/billing")
        XCTAssertEqual(scoped.model.moduleVessels[0].targetModuleId, "mod:services/ledger")

        XCTAssertEqual(scoped.model.fileDependencies.count, 1)
        XCTAssertEqual(scoped.model.fileDependencies[0].sourceFileId, "file:services/billing/bill.go")
        XCTAssertEqual(scoped.model.fileDependencies[0].targetFileId, "file:services/ledger/record.go")

        // Visible elements retain their exact saved repository map coordinates.
        for (modId, placement) in scoped.layout.modulePositions {
            XCTAssertEqual(placement, fullLayout.modulePositions[modId])
        }
        for (fileId, placement) in scoped.layout.filePositions {
            XCTAssertEqual(placement, fullLayout.filePositions[fileId])
        }
        for (fnId, placement) in scoped.layout.functionPositions {
            XCTAssertEqual(placement, fullLayout.functionPositions[fnId])
        }
        XCTAssertEqual(scoped.layout.camera, fullLayout.camera)

        // Returning to repository overview restores every hidden element at its exact saved coordinates.
        let restored = OrganismLayoutEngine.applyFolderScope(model: model, layout: fullLayout, folderPath: nil)
        XCTAssertNil(restored.folderPath)
        XCTAssertEqual(restored.model.modules.count, model.modules.count)
        XCTAssertEqual(restored.model.moduleVessels.count, model.moduleVessels.count)
        XCTAssertEqual(restored.layout.modulePositions, fullLayout.modulePositions)
        XCTAssertEqual(restored.layout.filePositions, fullLayout.filePositions)
        XCTAssertEqual(restored.layout.functionPositions, fullLayout.functionPositions)
    }

    // MARK: - Test 5: Enclosing Type Clustering Inside File Cell

    func testFunctionsClusterByEnclosingTypeInsideFileCell() throws {
        let rev = String(repeating: "d", count: 40)
        let model = OrganismModelBuilder.buildFromFiles(
            snapshotId: OrganismSnapshotIdentity.committedId(gitRevision: rev),
            sourceKind: .committed,
            gitRevision: rev,
            files: [
                "Sources/Billing.swift": """
                struct Invoice {
                    func total() -> Int { return 1 }
                    func tax() -> Int { return 2 }
                    func format() -> String { return "x" }
                }

                struct Receipt {
                    func printLine() -> String { return "y" }
                    func timestamp() -> Int { return 3 }
                    func footer() -> String { return "z" }
                }
                """
            ]
        )
        let layout = OrganismLayoutEngine.computeInitialLayout(model: model)
        let filePlacement = try XCTUnwrap(layout.filePositions["file:Sources/Billing.swift"])

        let invoiceFns = model.functions.filter { $0.enclosingType == "Invoice" }
        let receiptFns = model.functions.filter { $0.enclosingType == "Receipt" }
        XCTAssertEqual(invoiceFns.count, 3)
        XCTAssertEqual(receiptFns.count, 3)

        // All functions strictly inside file cell.
        for fn in model.functions {
            let p = try XCTUnwrap(layout.functionPositions[fn.id])
            XCTAssertLessThanOrEqual(
                p.position.distance(to: filePlacement.position) + p.radius,
                filePlacement.radius + 1e-6
            )
        }

        // Mean intra-type distance < mean inter-type distance.
        let intraInvoice = try meanDistance(invoiceFns, invoiceFns, sameSet: true, in: layout)
        let intraReceipt = try meanDistance(receiptFns, receiptFns, sameSet: true, in: layout)
        let inter = try meanDistance(invoiceFns, receiptFns, sameSet: false, in: layout)
        XCTAssertLessThan((intraInvoice + intraReceipt) * 0.5, inter)
    }

    func testOverloadedFunctionsDisambiguateWithoutLineNumbersAndMultilinePythonImports() throws {
        let rev = String(repeating: "e", count: 40)
        let baseFiles: [String: String] = [
            "Sources/Overload.swift": """
            struct Router {
                func route(_ path: String) -> Int { return 1 }
                func route(_ id: Int) -> Int { return 2 }
            }
            """,
            "app/runner.py": """
            from services import (
                billing,
                ledger,
            )

            def main():
                return 0
            """,
            "services/billing.py": "def charge():\n    return 1\n",
            "services/ledger.py": "def record():\n    return 2\n",
        ]
        let model1 = OrganismModelBuilder.buildFromFiles(
            snapshotId: OrganismSnapshotIdentity.committedId(gitRevision: rev),
            sourceKind: .committed,
            gitRevision: rev,
            files: baseFiles
        )
        let routes = model1.functions.filter { $0.name == "route" }.sorted { $0.sourceLocation.line < $1.sourceLocation.line }
        XCTAssertEqual(routes.count, 2)
        XCTAssertEqual(routes[0].id, "fn:Sources|Sources/Overload.swift|Router|route")
        XCTAssertEqual(routes[1].id, "fn:Sources|Sources/Overload.swift|Router|route#2")

        // Leading comment shifts lines without changing overloaded function IDs.
        var shiftedFiles = baseFiles
        shiftedFiles["Sources/Overload.swift"] = "// comment\n" + (baseFiles["Sources/Overload.swift"] ?? "")
        let model2 = OrganismModelBuilder.buildFromFiles(
            snapshotId: OrganismSnapshotIdentity.committedId(gitRevision: rev),
            sourceKind: .committed,
            gitRevision: rev,
            files: shiftedFiles
        )
        let shiftedRoutes = model2.functions.filter { $0.name == "route" }.sorted { $0.sourceLocation.line < $1.sourceLocation.line }
        XCTAssertEqual(shiftedRoutes.map(\.id), routes.map(\.id))
        XCTAssertEqual(shiftedRoutes[0].sourceLocation.line, routes[0].sourceLocation.line + 1)
        XCTAssertEqual(shiftedRoutes[1].sourceLocation.line, routes[1].sourceLocation.line + 1)

        // Multi-line Python `from services import (billing, ledger)` resolves both submodules.
        let pyTargets = Set(model1.fileDependencies.filter { $0.sourceFileId == "file:app/runner.py" }.map(\.targetFileId))
        XCTAssertEqual(pyTargets, ["file:services/billing.py", "file:services/ledger.py"])
    }

    private func meanDistance(
        _ a: [OrganismFunction], _ b: [OrganismFunction], sameSet: Bool, in layout: OrganismLayoutSnapshot
    ) throws -> Double {
        var sum = 0.0
        var count = 0
        for i in 0..<a.count {
            let startJ = sameSet ? (i + 1) : 0
            for j in startJ..<b.count {
                let pa = try XCTUnwrap(layout.functionPositions[a[i].id])
                let pb = try XCTUnwrap(layout.functionPositions[b[j].id])
                sum += pa.position.distance(to: pb.position)
                count += 1
            }
        }
        return sum / Double(max(1, count))
    }
}
