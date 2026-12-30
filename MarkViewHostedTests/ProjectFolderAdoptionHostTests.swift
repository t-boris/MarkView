import Foundation
import MarkViewCore
import XCTest
@testable import MarkView

/// A project as an earlier MarkView left it keeps its QA scenarios, its operations, UI Studio's environment and the declared
/// server in `.markview`. Opening it brings them into `.dde`, and the app's own stores read them there.
@MainActor
final class ProjectFolderAdoptionHostTests: XCTestCase {
    private let fm = FileManager.default

    private func scenario() -> QAScenario {
        QAScenario(
            id: "checkout", title: "Checkout with a card", goal: "A buyer pays", appKind: .web,
            apps: [QAApp(id: "shop", name: "Shop")],
            targets: [QATarget(id: "local", kind: .local, name: "Local", locations: ["shop": QALocation(url: "http://localhost:3000")])],
            actors: [QAActor(id: "buyer", name: "Buyer", createTestAccount: true)],
            nodes: [QANode(id: "n1", kind: .action, title: "Pay", detail: "Pay with the test card", actor: "buyer", changesData: .yes),
                    QANode(id: "n2", kind: .check, title: "Confirmation is shown", detail: "The confirmation is shown", actor: "buyer")],
            edges: [QAEdge(from: "n1", to: "n2")],
            start: "n1", created: Date(timeIntervalSince1970: 1_800_000_000), updated: Date(timeIntervalSince1970: 1_800_000_000))
    }

    /// Writes the project with the app's own stores, then puts the files where the earlier version kept them.
    private func earlierProject() throws -> URL {
        let root = fm.temporaryDirectory.appendingPathComponent("markview-one-folder-" + UUID().uuidString).resolvingSymlinksInPath()
        try fm.createDirectory(at: root, withIntermediateDirectories: true)
        addTeardownBlock { try? FileManager.default.removeItem(at: root) }
        try QAStore.saveScenario(scenario(), root: root)
        var environment = StudioEnvironmentSpec()
        environment.allowedRequests = ["/locales/*"]
        try StudioStore.saveEnvironment(environment, root: root)
        try #"{"version": 1, "operations": [], "team": "storefront"}"#.write(to: ProjectPaths.operationsFile(root), atomically: true, encoding: .utf8)
        // A run stays where runs always were, so `.dde/qa` exists when the scenarios come.
        try fm.createDirectory(at: QAStore.runsFolder(root).appendingPathComponent("r1"), withIntermediateDirectories: true)

        let old = ProjectPaths.legacyFolder(root)
        try fm.createDirectory(at: old.appendingPathComponent("qa"), withIntermediateDirectories: true)
        try fm.createDirectory(at: old.appendingPathComponent("studio"), withIntermediateDirectories: true)
        try fm.moveItem(at: QAStore.scenariosFolder(root), to: old.appendingPathComponent("qa/scenarios"))
        try fm.moveItem(at: StudioStore.environmentURL(root), to: old.appendingPathComponent("studio/environment.json"))
        try fm.moveItem(at: ProjectPaths.operationsFile(root), to: old.appendingPathComponent("operations.json"))
        // One of the project's applications declares its own server.
        let web = ProjectPaths.legacyFolder(root.appendingPathComponent("web"))
        try fm.createDirectory(at: web, withIntermediateDirectories: true)
        try #"{"command": "npm run dev", "port": 4321}"#.write(to: web.appendingPathComponent("preview.json"), atomically: true, encoding: .utf8)
        return root
    }

    func testOpeningAProjectBringsWhatTheOldFolderHeldIntoTheLocalFolder() async throws {
        let root = try earlierProject()
        XCTAssertEqual(QAStore.loadScenarios(root).scenarios.map(\.id), [], "before the project is opened the stores find nothing")
        XCTAssertNil(StudioStore.loadEnvironment(root))

        let workspace = WorkspaceManager(prompts: NoPrompts(), recentFilesURL: root.appendingPathComponent("recent.json"))
        addTeardownBlock { @MainActor in workspace.windowWillClose() }
        let opened = await workspace.openFolder(root).value
        XCTAssertTrue(opened)

        let listing = QAStore.loadScenarios(root)
        XCTAssertEqual(listing.scenarios.map(\.id), ["checkout"])
        XCTAssertEqual(listing.unreadable, [])
        XCTAssertEqual(StudioStore.loadEnvironment(root)?.allowedRequests, ["/locales/*"])
        XCTAssertNotNil(try ProjectOperationsFile.read(root: root).extra["team"], "the operations file is read where it is now")
        XCTAssertTrue(fm.fileExists(atPath: QAStore.runsFolder(root).appendingPathComponent("r1").path), "the runs stay")
        XCTAssertFalse(fm.fileExists(atPath: ProjectPaths.legacyFolder(root).path), "the old folder is gone")

        // The declaration of an application folder comes over where it is looked for.
        let web = root.appendingPathComponent("web")
        let target = try XCTUnwrap(WebAppPreview.configuredTarget(in: web, label: "web"))
        XCTAssertEqual(target.command, "npm run dev")
        XCTAssertEqual(target.ports, [4321])
        XCTAssertTrue(fm.fileExists(atPath: ProjectPaths.previewFile(web).path))
        XCTAssertFalse(fm.fileExists(atPath: ProjectPaths.legacyFolder(web).path))
    }
}
