import XCTest
@testable import MarkViewCore

/// A project had two folders of MarkView's own, `.dde` and `.markview`; `ProjectPaths.adoptLegacyFolder` brings the second into
/// the first, once, and loses nothing on the way.
final class ProjectFolderAdoptionTests: XCTestCase {
    private var root: URL!
    private let fm = FileManager.default

    override func setUpWithError() throws {
        root = fm.temporaryDirectory.appendingPathComponent("mvcore-adopt-\(UUID().uuidString)").resolvingSymlinksInPath()
        try fm.createDirectory(at: root, withIntermediateDirectories: true)
    }

    override func tearDown() {
        try? fm.removeItem(at: root)
    }

    private func write(_ text: String, _ relative: String) throws {
        let file = root.appendingPathComponent(relative)
        try fm.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
        try text.write(to: file, atomically: true, encoding: .utf8)
    }

    private func read(_ relative: String) -> String? {
        try? String(contentsOf: root.appendingPathComponent(relative), encoding: .utf8)
    }

    private func exists(_ relative: String) -> Bool { fm.fileExists(atPath: root.appendingPathComponent(relative).path) }

    func testEverythingMovesToTheSamePlaceUnderTheLocalFolderAndTheOldFolderGoes() throws {
        try write("operations", ".markview/operations.json")
        try write("server", ".markview/preview.json")
        try write("checkout", ".markview/qa/scenarios/checkout.json")
        try write("links", ".markview/qa/workflow-links.json")
        try write("environment", ".markview/studio/environment.json")
        try write("empty", ".markview/studio/scenarios/empty.json")
        try write("finder", ".markview/.DS_Store")

        let adopted = ProjectPaths.adoptLegacyFolder(root)

        // A folder `.dde` did not have moves whole, so it is named once.
        XCTAssertEqual(adopted.moved, ["operations.json", "preview.json", "qa", "studio"])
        XCTAssertEqual(adopted.left, [])
        XCTAssertEqual(read(".dde/operations.json"), "operations")
        XCTAssertEqual(read(".dde/preview.json"), "server")
        XCTAssertEqual(read(".dde/qa/scenarios/checkout.json"), "checkout")
        XCTAssertEqual(read(".dde/qa/workflow-links.json"), "links")
        XCTAssertEqual(read(".dde/studio/environment.json"), "environment")
        XCTAssertEqual(read(".dde/studio/scenarios/empty.json"), "empty")
        XCTAssertFalse(exists(".markview"), "the old folder is gone")
        XCTAssertEqual(ProjectPaths.operationsFile(root).path, root.appendingPathComponent(".dde/operations.json").path)
        XCTAssertEqual(ProjectPaths.previewFile(root).path, root.appendingPathComponent(".dde/preview.json").path)

        XCTAssertTrue(ProjectPaths.adoptLegacyFolder(root).isEmpty, "a second call has nothing to do")
    }

    func testAFolderBothHaveIsMergedAndWhatTheLocalFolderHoldsIsKept() throws {
        // What a project looks like after runs and sessions: `.dde/qa` and `.dde/studio` exist with their own files.
        try write("*\n", ".dde/qa/.gitignore")
        try write("run", ".dde/qa/runs/r1/run.json")
        try write("history", ".dde/studio/history.json")
        try write("newer", ".dde/studio/scenarios/empty.json")
        try write("checkout", ".markview/qa/scenarios/checkout.json")
        try write("environment", ".markview/studio/environment.json")
        try write("older", ".markview/studio/scenarios/empty.json")
        try write("full", ".markview/studio/scenarios/full.json")

        let adopted = ProjectPaths.adoptLegacyFolder(root)

        XCTAssertEqual(adopted.moved, ["qa/scenarios", "studio/environment.json", "studio/scenarios/full.json"])
        XCTAssertEqual(adopted.left, ["studio/scenarios/empty.json"])
        XCTAssertFalse(adopted.isEmpty)
        XCTAssertEqual(read(".dde/qa/scenarios/checkout.json"), "checkout")
        XCTAssertEqual(read(".dde/qa/runs/r1/run.json"), "run", "what was there stays")
        XCTAssertEqual(read(".dde/qa/.gitignore"), "*\n")
        XCTAssertEqual(read(".dde/studio/history.json"), "history")
        XCTAssertEqual(read(".dde/studio/environment.json"), "environment")
        XCTAssertEqual(read(".dde/studio/scenarios/full.json"), "full")
        // The same name in both: neither copy is lost, and the one in `.dde` is not replaced.
        XCTAssertEqual(read(".dde/studio/scenarios/empty.json"), "newer")
        XCTAssertEqual(read(".markview/studio/scenarios/empty.json"), "older")
        XCTAssertFalse(exists(".markview/qa"), "an emptied folder goes")
        XCTAssertTrue(adopted.summary.contains("studio/scenarios/empty.json"), adopted.summary)
    }

    func testAnOldFolderThatIsALinkIsNotFollowed() throws {
        let elsewhere = root.appendingPathComponent("shared")
        try write("server", "shared/preview.json")
        try fm.createSymbolicLink(at: ProjectPaths.legacyFolder(root), withDestinationURL: elsewhere)

        let adopted = ProjectPaths.adoptLegacyFolder(root)

        XCTAssertEqual(adopted.moved, [])
        XCTAssertEqual(adopted.left, ["."])
        XCTAssertEqual(read("shared/preview.json"), "server", "what the link points at is not touched")
        XCTAssertFalse(exists(".dde/preview.json"))
    }

    func testAProjectWithoutTheOldFolderIsLeftAlone() throws {
        try write("run", ".dde/qa/runs/r1/run.json")
        XCTAssertTrue(ProjectPaths.adoptLegacyFolder(root).isEmpty)
        XCTAssertFalse(exists(".markview"))
        // A file of that name is not the folder.
        try write("not a folder", ".markview")
        XCTAssertTrue(ProjectPaths.adoptLegacyFolder(root).isEmpty)
        XCTAssertEqual(read(".markview"), "not a folder")
    }

    // MARK: "Remove MarkView data"

    func testRemovingTheLocalDataLeavesWhatTheProjectsPeopleMade() throws {
        for kept in ["operations.json", "preview.json", "qa/scenarios/checkout.json", "qa/workflow-links.json", "qa/conflicts/checkout-1.json",
                     "studio/environment.json", "studio/scenarios/empty.json", "studio/packages/cart.json", "studio/screens.json",
                     "studio/screens-apps-admin.json", "qa/.gitignore", "studio/.gitignore"] {
            try write("kept", ".dde/" + kept)
        }
        for gone in ["state.db", "cache/xray/a.json", "workflow/workflow.json", "cockpit/runs/r.json", "qa/runs/r1/run.json", "qa/inputs/a/b.png",
                     "studio/history.json", "studio/captures/c.png", "studio/session.log", "studio/screens/not-a-list.json", ".gitignore"] {
            try write("gone", ".dde/" + gone)
        }

        XCTAssertEqual(ProjectPaths.removeLocalData(root), [])

        // Every file that is still there.
        let left = (fm.subpaths(atPath: root.appendingPathComponent(".dde").path) ?? []).filter { read(".dde/" + $0) != nil }.sorted()
        XCTAssertEqual(left, [
            "operations.json", "preview.json", "qa/.gitignore", "qa/conflicts/checkout-1.json", "qa/scenarios/checkout.json", "qa/workflow-links.json",
            "studio/.gitignore", "studio/environment.json", "studio/packages/cart.json", "studio/scenarios/empty.json", "studio/screens-apps-admin.json",
            "studio/screens.json",
        ])
        XCTAssertFalse(exists(".dde/qa/runs"))
        XCTAssertFalse(exists(".dde/cache"))
    }

    func testRemovingTheLocalDataOfAProjectWithNothingKeptRemovesTheFolder() throws {
        try write("db", ".dde/state.db")
        try write("*\n", ".dde/qa/.gitignore")
        try write("run", ".dde/qa/runs/r1/run.json")
        try write("*\n", ".dde/studio/.gitignore")
        try write("log", ".dde/studio/session.log")

        XCTAssertEqual(ProjectPaths.removeLocalData(root), [])
        XCTAssertFalse(exists(".dde"), "nothing of the project's people was there, so nothing stays")
        XCTAssertEqual(ProjectPaths.removeLocalData(root), [], "a project without the folder has nothing to remove")
    }

    func testOnlyTheNamedFilesAreKept() {
        for kept in ["operations.json", "preview.json", "qa/scenarios", "qa/workflow-links.json", "qa/conflicts", "studio/environment.json",
                     "studio/scenarios", "studio/packages", "studio/screens.json", "studio/screens-web.json"] {
            XCTAssertTrue(ProjectPaths.isKeptProjectFile(kept), kept)
        }
        for gone in ["state.db", "qa", "studio", "qa/runs", "studio/history.json", "studio/screens", "studio/screens/a.json", "studio/captures.json",
                     "cockpit/operations.json", "screens.json"] {
            XCTAssertFalse(ProjectPaths.isKeptProjectFile(gone), gone)
        }
    }
}
