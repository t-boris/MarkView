import Foundation
import XCTest
@testable import MarkViewCore

extension OrganismAnatomyTests {
    // MARK: - Test 8: Git Revision Production Filtering, Full Anatomy Enrichment & Revision Diff (DEC-020)

    func testBuildGitRevisionFilteringAndRevisionDiffAnalyzer() throws {
        let dir = FileManager.default.temporaryDirectory
            .appendingPathComponent("mv-org-revdiff-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }
        let baseSha = try commitBaseRevision(in: dir)

        // 1. Default buildGitRevision excludes tests & docs and runs full protocol/I/O/security enrichment over commit blobs!
        let baseProd = try OrganismAnatomyAnalyzer.buildGitRevisionWithFiles(
            repoRoot: dir, gitRevision: baseSha, includeTestsAndDocs: false
        )
        XCTAssertEqual(baseProd.resolvedCommit, baseSha)
        XCTAssertFalse(baseProd.model.files.contains { $0.filePath == "api/server_test.go" })
        XCTAssertFalse(baseProd.model.files.contains { $0.filePath == "docs/README.md" })
        let baseAnatomy = try XCTUnwrap(baseProd.model.anatomy)
        XCTAssertEqual(baseAnatomy.profile.includesTestsAndDocs, false)
        XCTAssertGreaterThanOrEqual(baseAnatomy.profile.excludedFilesCount, 2)
        XCTAssertFalse(baseAnatomy.externalExchanges.isEmpty, "Real commit blobs must populate external boundaries")
        XCTAssertNotNil(baseAnatomy.security, "Real commit blobs must populate security posture")

        // With includeTestsAndDocs: true, tests & docs ARE included
        let baseAll = try OrganismAnatomyAnalyzer.buildGitRevision(
            repoRoot: dir, gitRevision: baseSha, includeTestsAndDocs: true
        )
        XCTAssertTrue(baseAll.model.files.contains { $0.filePath == "api/server_test.go" })
        XCTAssertTrue(baseAll.model.files.contains { $0.filePath == "docs/README.md" })
        XCTAssertEqual(baseAll.model.anatomy?.profile.includesTestsAndDocs, true)

        try mutateWorkingTree(dir)
        let targetLive = try OrganismAnatomyAnalyzer.buildLiveWorkspaceWithFiles(
            repoRoot: dir, includeTestsAndDocs: false
        )
        let diff = OrganismRevisionDiffAnalyzer.diff(
            base: OrganismDiffSnapshot(model: baseProd.model, files: baseProd.files, label: "main"),
            baseLayout: baseProd.layout,
            target: OrganismDiffSnapshot(model: targetLive.model, files: targetLive.files, label: "Live Local"),
            includeTestsAndDocs: false
        )

        assertModuleDiff(diff)
        try assertFileAndFunctionDiff(diff)

        let scoped = OrganismRevisionDiffAnalyzer.applyFolderScope(diff, folderPath: "billing")
        XCTAssertEqual(scoped.addedModuleCount, 1)
        XCTAssertEqual(scoped.modifiedModuleCount, 0)
        XCTAssertEqual(scoped.removedModuleCount, 0)
        XCTAssertEqual(scoped.files.map(\.filePath), ["billing/charge.go"])
    }

    private func git(_ args: [String], in dir: URL) throws -> String {
        let res = Subprocess.runBlocking(SubprocessSpec(
            executable: "/usr/bin/env",
            arguments: ["git", "-C", dir.path] + args,
            timeout: 15,
            maxOutputBytes: 1024 * 1024
        ))
        XCTAssertTrue(res.succeeded, "git \(args.joined(separator: " ")) failed: \(res.stderr)")
        return res.stdout.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private func commitBaseRevision(in dir: URL) throws -> String {
        _ = try git(["init", "-q"], in: dir)
        _ = try git(["config", "user.name", "Test User"], in: dir)
        _ = try git(["config", "user.email", "test@example.com"], in: dir)

        try writeFile("go.mod", content: "module example.com/fixture\n", in: dir)
        try writeFile("api/server.go", content: """
        package api
        import "net/http"
        func Start() {
            http.HandleFunc("/orders", handleOrders)
            _ = http.ListenAndServe(":8080", nil)
        }
        func handleOrders(w http.ResponseWriter, r *http.Request) {}
        """, in: dir)
        try writeFile("legacy/old.go", content: """
        package legacy
        func OldTask() int { return 1 }
        """, in: dir)
        try writeFile("api/server_test.go", content: "package api\nfunc TestStart() {}\n", in: dir)
        try writeFile("docs/README.md", content: "# API Docs\n", in: dir)
        _ = try git(["add", "."], in: dir)
        _ = try git(["commit", "-q", "-m", "Base commit"], in: dir)
        return try git(["rev-parse", "HEAD"], in: dir)
    }

    private func mutateWorkingTree(_ dir: URL) throws {
        // 2. Mutate working tree: modify api/server.go (add auth guard!), remove legacy/old.go, add billing/charge.go
        try writeFile("api/server.go", content: """
        package api
        import "net/http"
        func Start() {
            http.HandleFunc("/orders", handleOrders)
            _ = http.ListenAndServeTLS(":443", "cert.pem", "key.pem", nil)
        }
        func handleOrders(w http.ResponseWriter, r *http.Request) {
            _ = r.Header.Get("Authorization")
        }
        """, in: dir)
        try FileManager.default.removeItem(at: dir.appendingPathComponent("legacy/old.go"))
        try writeFile("billing/charge.go", content: """
        package billing
        func Charge(amount int) int { return amount * 2 }
        """, in: dir)
    }

    private func assertModuleDiff(_ diff: OrganismRevisionDiff) {
        XCTAssertEqual(diff.addedModuleCount, 1)
        XCTAssertEqual(diff.modifiedModuleCount, 1)
        XCTAssertEqual(diff.removedModuleCount, 1)
        XCTAssertTrue(diff.modules.contains { $0.moduleId == "mod:source:go:example.com/fixture/billing:billing" && $0.status == .added })
        XCTAssertTrue(diff.modules.contains { $0.moduleId == "mod:source:go:example.com/fixture/api:api" && $0.status == .modified && $0.modifiedFiles == ["api/server.go"] })
        XCTAssertTrue(diff.modules.contains { $0.moduleId == "mod:source:go:example.com/fixture/legacy:legacy" && $0.status == .removed && $0.removedFiles == ["legacy/old.go"] })
        XCTAssertEqual(diff.removedModuleModels.map(\.id), ["mod:source:go:example.com/fixture/legacy:legacy"])
        XCTAssertNotNil(diff.removedModulePositions["mod:source:go:example.com/fixture/legacy:legacy"])
        XCTAssertFalse(diff.security?.addedControlIds.isEmpty ?? true, "Adding Authorization + TLS should register new security controls")
    }

    private func assertFileAndFunctionDiff(_ diff: OrganismRevisionDiff) throws {
        // File- and function-level diff entries for deep Changes-Only drill-down (DEC-021)
        let apiFileDiff = try XCTUnwrap(diff.files.first { $0.filePath == "api/server.go" })
        XCTAssertEqual(apiFileDiff.status, .modified)
        XCTAssertTrue(apiFileDiff.functions.contains { $0.name == "Start" && $0.status == .modified })
        XCTAssertTrue(apiFileDiff.functions.contains { $0.name == "handleOrders" && $0.status == .modified })
        let billingFileDiff = try XCTUnwrap(diff.files.first { $0.filePath == "billing/charge.go" })
        XCTAssertEqual(billingFileDiff.status, .added)
        XCTAssertTrue(billingFileDiff.functions.contains { $0.name == "Charge" && $0.status == .added })
        let legacyFileDiff = try XCTUnwrap(diff.files.first { $0.filePath == "legacy/old.go" })
        XCTAssertEqual(legacyFileDiff.status, .removed)
        XCTAssertTrue(legacyFileDiff.functions.contains { $0.name == "OldTask" && $0.status == .removed })
    }
}
