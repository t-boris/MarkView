import Foundation
import XCTest
@testable import MarkViewCore

extension OrganismModelAndLayoutTests {
    // MARK: - Test 2: Local-Edit Snapshot Capture Including Untracked Files & Working-Tree Immutability

    func testLocalEditSnapshotCaptureAndImmutabilityAfterWorkingTreeMutations() throws {
        let repo = try makeTempGitRepo(name: "local-edits")
        try writeRepoFile("go.mod", content: "module example.com/local\n\ngo 1.22\n", in: repo)
        try writeRepoFile("app/main.go", content: "package main\n\nfunc main() {}\n", in: repo)
        let baseCommit = try commitAll("Base commit", in: repo)

        // Modify tracked file AND add an untracked file.
        let editedMain = "package main\n\nimport \"example.com/local/helper\"\n\nfunc main() {\n\thelper.Run()\n}\n"
        let untrackedHelper = "package helper\n\nfunc Run() int {\n\treturn 7\n}\n"
        try writeRepoFile("app/main.go", content: editedMain, in: repo)
        try writeRepoFile("helper/run.go", content: untrackedHelper, in: repo)

        let capture1 = try OrganismModelBuilder.captureWorkingTreeSnapshot(repoRoot: repo)
        let committedId = OrganismSnapshotIdentity.committedId(gitRevision: baseCommit)

        XCTAssertEqual(capture1.gitRevision, baseCommit)
        XCTAssertNotEqual(capture1.snapshotId, committedId, "Local-edit snapshot must be distinct from base commit")
        XCTAssertTrue(capture1.snapshotId.hasPrefix("local:\(baseCommit):"))
        XCTAssertEqual(String(data: try XCTUnwrap(capture1.files["app/main.go"]), encoding: .utf8), editedMain)
        XCTAssertEqual(String(data: try XCTUnwrap(capture1.files["helper/run.go"]), encoding: .utf8), untrackedHelper)

        try persistAndSaveSnapshot(capture1, baseCommit: baseCommit, in: repo)

        // Different local edit at the same base commit produces a distinct snapshot identity.
        try writeRepoFile("helper/run.go", content: "package helper\n\nfunc Run() int {\n\treturn 99\n}\n", in: repo)
        let capture2 = try OrganismModelBuilder.captureWorkingTreeSnapshot(repoRoot: repo)
        XCTAssertEqual(capture2.gitRevision, baseCommit)
        XCTAssertNotEqual(capture2.snapshotId, capture1.snapshotId)
        XCTAssertNotEqual(capture2.snapshotId, committedId)

        // Now mutate AND delete working-tree files.
        try writeRepoFile("app/main.go", content: "package main\n// completely overwritten\nfunc main() {}\n", in: repo)
        try FileManager.default.removeItem(at: repo.appendingPathComponent("helper/run.go"))
        try assertCapturedSources(of: capture1.snapshotId, in: repo, main: editedMain, helper: untrackedHelper)

        try assertOverlaySnapshot(repo: repo, baseCommit: baseCommit)
        assertPathTraversalRejected(snapshotId: capture1.snapshotId, repo: repo)
    }

    private func persistAndSaveSnapshot(
        _ capture1: (snapshotId: String, gitRevision: String, files: [String: Data]), baseCommit: String, in repo: URL
    ) throws {
        let persistedDir = try OrganismStorage.persistCapturedSources(
            capture1.files,
            snapshotId: capture1.snapshotId,
            in: repo
        )
        let capturedModel = try OrganismModelBuilder.buildFromCapturedDirectory(
            sourceDirectory: persistedDir,
            snapshotId: capture1.snapshotId,
            gitRevision: baseCommit
        )
        XCTAssertEqual(capturedModel.sourceKind, .localEdits)
        XCTAssertNotNil(capturedModel.files.first { $0.filePath == "helper/run.go" })
        XCTAssertNotNil(capturedModel.functions.first { $0.name == "Run" })

        let capturedLayout = OrganismLayoutEngine.computeInitialLayout(model: capturedModel)
        let relSources = OrganismStorage.capturedSourcesRelativePath(for: capture1.snapshotId, in: repo)
        try OrganismStorage.saveSnapshot(
            OrganismSnapshotArtifact(model: capturedModel, layout: capturedLayout, capturedSourcesRelativePath: relSources),
            in: repo
        )
    }

    private func assertCapturedSources(of snapshotId: String, in repo: URL, main editedMain: String, helper untrackedHelper: String) throws {
        // Captured snapshot 1 files remain intact and readable unchanged!
        let savedMainURL = try XCTUnwrap(
            OrganismStorage.capturedSourceFileURL(snapshotId: snapshotId, relativePath: "app/main.go", in: repo)
        )
        let savedHelperURL = try XCTUnwrap(
            OrganismStorage.capturedSourceFileURL(snapshotId: snapshotId, relativePath: "helper/run.go", in: repo)
        )
        XCTAssertEqual(try String(contentsOf: savedMainURL, encoding: .utf8), editedMain)
        XCTAssertEqual(try String(contentsOf: savedHelperURL, encoding: .utf8), untrackedHelper)
    }

    private func assertOverlaySnapshot(repo: URL, baseCommit: String) throws {
        let committedId = OrganismSnapshotIdentity.committedId(gitRevision: baseCommit)
        // Overlay materialization also captures untracked overlay files + deletions cleanly.
        let overlayDir = FileManager.default.temporaryDirectory.appendingPathComponent("mv-overlay-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: overlayDir, withIntermediateDirectories: true)
        addTeardownBlock { try? FileManager.default.removeItem(at: overlayDir) }
        try writeRepoFile("extra/overlay_only.go", content: "package extra\nfunc Overlay() {}\n", in: overlayDir)
        let overlay = try OrganismModelBuilder.materializeLocalOverlaySnapshot(
            repoRoot: repo,
            baseCommit: baseCommit,
            overlayDirectory: overlayDir,
            deletedFiles: ["app/main.go"]
        )
        XCTAssertNil(overlay.files["app/main.go"])
        XCTAssertNotNil(overlay.files["extra/overlay_only.go"])
        XCTAssertNotNil(overlay.files["go.mod"])
        XCTAssertNotEqual(overlay.snapshotId, committedId)
    }

    private func assertPathTraversalRejected(snapshotId: String, repo: URL) {
        // Path traversal is rejected by OrganismStorage.
        XCTAssertThrowsError(try OrganismStorage.persistCapturedSources(
            ["../escape.txt": Data("bad".utf8)],
            snapshotId: snapshotId,
            in: repo
        ))
        XCTAssertNil(OrganismStorage.capturedSourceFileURL(
            snapshotId: snapshotId,
            relativePath: "../escape.txt",
            in: repo
        ))
    }
}
