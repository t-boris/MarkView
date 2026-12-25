import Foundation
import MarkViewCore
import XCTest
@testable import MarkView

/// The open project of a Development session under test: one folder, nothing linked.
@MainActor
final class DevelopmentProject: ProjectProviding {
    let root: URL?
    init(root: URL) { self.root = root }
    var aiProject: URL? { root }
    var linkedFolderURLs: [URL] { [] }
    var searchRoots: [URL] { root.map { [$0] } ?? [] }
    var database: SemanticDatabase? { nil }
    func relativePath(of url: URL) -> String { url.lastPathComponent }
    func markdownFiles(in folder: URL) -> [URL] { [] }
    func cacheDirectory(for url: URL) -> URL { url.deletingLastPathComponent() }
    func refreshFileTree() {}
    func containerRoot(for url: URL) -> URL? { root }
}

/// The Development session on a real project folder: the files are changed on disk, the session's own watcher
/// notices, and what the X-Ray page receives is read back.
@MainActor
final class DevelopmentSessionHostTests: XCTestCase {
    private var root: URL!
    private var store: ArchitectureStore!
    private var session: DevelopmentSession!
    private var restoreSettings: (() -> Void)?

    private let model = "Sources/App/Model.swift"
    private let viewThing = "Sources/App/ViewThing.swift"
    private let original = "struct Model { var id = 1 }\n"

    override func setUp() async throws {
        // Under the home folder: file events of the temporary folder are not delivered.
        root = FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent(".markview-development-test-" + UUID().uuidString, isDirectory: true)
        let sources = root.appendingPathComponent("Sources/App", isDirectory: true)
        try FileManager.default.createDirectory(at: sources, withIntermediateDirectories: true)
        try xrayWriteSources(sources)
        restoreSettings = xrayQuietSettings()
        store = ArchitectureStore()
        store.open(root: root, db: nil)
        try await xrayWaitForScan(store)
        session = DevelopmentSession(project: DevelopmentProject(root: root), drawnPaths: { [store] in
            Set(store?.snapshot?.views.flatMap { $0.nodes.compactMap(\.path) } ?? [])
        }, organismCoverage: { false })
    }

    override func tearDown() async throws {
        session.reset()
        store.reset()
        restoreSettings?()
        try? FileManager.default.removeItem(at: root)
    }

    // MARK: - Helpers

    private func write(_ text: String, to path: String) throws {
        let url = root.appendingPathComponent(path)
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try text.write(to: url, atomically: true, encoding: .utf8)
    }

    /// What the project X-Ray's page is sent.
    private func state() async throws -> [String: Any] {
        let json = await session.stateJSON(scope: "", store: store, project: store)
        return try XCTUnwrap(JSONSerialization.jsonObject(with: Data(json.utf8)) as? [String: Any])
    }

    private func switchOn() async throws {
        session.setOn(true)
        try await xrayWait(1000) { self.session.isReady }
        XCTAssertTrue(session.isReady, "the baseline is taken")
    }

    /// Waits for the session's own watcher to report: nothing in the test tells the session that a file changed.
    private func waitForChanges(_ paths: Set<String>) async throws {
        try await xrayWait(2000) { Set(self.session.changes.map(\.path)) == paths }
        XCTAssertEqual(Set(session.changes.map(\.path)), paths)
    }

    private func nodeID(path: String, view: String = "modules") throws -> String {
        try XCTUnwrap(store.snapshot?.view(view)?.nodes.first { $0.path == path }?.id)
    }

    private func rescan() async throws {
        store.scan(root: root, db: nil)
        try await Task.sleep(nanoseconds: 50_000_000)
        try await xrayWaitForScan(store)
    }

    private func marks(_ state: [String: Any]) -> [String: [String: Any]] { state["marks"] as? [String: [String: Any]] ?? [:] }
    private func counts(_ state: [String: Any]) -> [String: Int] { state["counts"] as? [String: Int] ?? [:] }

    // MARK: - Tests

    func testOffSendsNothingAndTheFirstSwitchOnStartsAnIdleSession() async throws {
        var sent = try await state()
        XCTAssertEqual(sent["on"] as? Bool, false)
        XCTAssertNil(sent["marks"].flatMap { ($0 as? [String: Any])?.isEmpty == false ? $0 : nil })
        XCTAssertNil(session.startedAt)

        try await switchOn()
        sent = try await state()
        XCTAssertEqual(sent["on"] as? Bool, true)
        XCTAssertEqual(sent["ready"] as? Bool, true)
        XCTAssertNotNil(sent["startedAt"] as? Double)
        XCTAssertEqual(counts(sent)["project"], 0)
        XCTAssertTrue(marks(sent).isEmpty, "nothing differs from the baseline: nothing is marked")
    }

    func testAChangedFileIsMarkedWithItsParentsAndLosesTheMarkWhenItIsIdenticalAgain() async throws {
        try await switchOn()
        try write("struct Model {\n    var id = 1\n    func pick(_ flag: Bool) -> Int {\n        if flag { return 1 }\n        return 2\n    }\n}\n", to: model)
        try await waitForChanges([model])
        try await xrayWait(1000) { self.session.ledger.pending(self.session.changes.map(DevelopmentSession.fileChange)).isEmpty }

        var sent = try await state()
        let file = try nodeID(path: model), other = try nodeID(path: viewThing)
        let mark = try XCTUnwrap(marks(sent)[file])
        XCTAssertEqual(mark["status"] as? String, "modified")
        XCTAssertEqual(mark["active"] as? Bool, true, "changed within the last 60 seconds")
        XCTAssertNil(marks(sent)[other], "an unchanged file is not marked")
        let parent = try XCTUnwrap(store.snapshot?.view("modules")?.nodes.first { $0.id == file }?.parent)
        XCTAssertNotNil(marks(sent)[parent], "the folder of a changed file follows it")
        XCTAssertEqual(counts(sent)["inScope"], 1)

        let detail = try XCTUnwrap(((sent["files"] as? [[String: Any]])?.first)?["detail"] as? [String: Any])
        XCTAssertEqual(detail["path"] as? String, model)
        XCTAssertEqual(detail["locBefore"] as? Int, 1)
        XCTAssertEqual(detail["locAfter"] as? Int, 7)
        XCTAssertEqual(detail["complexityBefore"] as? Int, 1)
        XCTAssertEqual(detail["complexityAfter"] as? Int, 2)
        let functions = try XCTUnwrap(detail["functions"] as? [[String: Any]])
        XCTAssertEqual(functions.first { $0["name"] as? String == "pick" }?["status"] as? String, "added")

        // Off and on again: the same session, the same marks.
        let started = session.startedAt
        session.setOn(false)
        sent = try await state()
        XCTAssertEqual(sent["on"] as? Bool, false)
        session.setOn(true)
        sent = try await state()
        XCTAssertEqual(session.startedAt, started)
        XCTAssertNotNil(marks(sent)[file])

        // The line-by-line difference is the one from the baseline.
        XCTAssertTrue(session.inspect(model))
        XCTAssertEqual(session.inspected?.change.before, original)
        XCTAssertFalse(session.inspect(viewThing), "a file that does not differ has no difference to open")

        try write(original, to: model)
        try await waitForChanges([])
        sent = try await state()
        XCTAssertTrue(marks(sent).isEmpty, "identical to the baseline again: the mark is gone at once")
        XCTAssertEqual(counts(sent)["project"], 0)
        XCTAssertNil(session.inspected)
    }

    func testARemovedFileStaysAsAGhostUntilStartOver() async throws {
        try await switchOn()
        _ = try await state()   // the picture drawn at the baseline
        let removedID = try nodeID(path: viewThing)
        try FileManager.default.removeItem(at: root.appendingPathComponent(viewThing))
        try await waitForChanges([viewThing])

        var sent = try await state()
        XCTAssertEqual(marks(sent)[removedID]?["status"] as? String, "removed", "still drawn by the X-Ray: marked removed in place")

        try await rescan()
        XCTAssertNil(store.snapshot?.view("modules")?.nodes.first { $0.path == viewThing }, "the X-Ray no longer has the file")
        sent = try await state()
        let ghosts = try XCTUnwrap((sent["ghosts"] as? [String: [[String: Any]]])?["modules"])
        let ghost = try XCTUnwrap(ghosts.first { $0["path"] as? String == viewThing })
        let ghostID = try XCTUnwrap(ghost["id"] as? String)
        XCTAssertEqual(marks(sent)[ghostID]?["status"] as? String, "removed")
        XCTAssertEqual(counts(sent)["inScope"], 1)

        let before = try XCTUnwrap(session.startedAt)
        session.startOver()
        try await xrayWait(1000) { self.session.isReady }
        sent = try await state()
        XCTAssertGreaterThan(try XCTUnwrap(session.startedAt), before)
        XCTAssertTrue(marks(sent).isEmpty)
        XCTAssertTrue((sent["ghosts"] as? [String: Any] ?? [:]).isEmpty, "Start over clears the removed elements")
        XCTAssertEqual(counts(sent)["project"], 0)
    }

    func testAnAddedFileIsMarkedOnceTheXRayHasItAndIgnoredFoldersCountNothing() async throws {
        try await switchOn()
        let added = "Sources/App/Extra.swift"
        try write("struct Extra {}\n", to: added)
        try write("module.exports = 1\n", to: "node_modules/pkg/index.js")
        try await waitForChanges([added])

        if store.snapshot?.view("modules")?.nodes.contains(where: { $0.path == added }) == false {
            let early = try await state()
            XCTAssertEqual(counts(early)["project"], 0, "no X-Ray element stands for the new file yet: not even a count")
        }

        try await rescan()
        let sent = try await state()
        XCTAssertEqual(marks(sent)[try nodeID(path: added)]?["status"] as? String, "added")
        XCTAssertEqual(counts(sent)["project"], 1, "the dependency folder adds nothing")
    }

    func testAFolderTabCountsTheChangesOutsideItsScope() async throws {
        try write("print(1)\n", to: "Tools/run.swift")
        try await rescan()
        let folder = ArchitectureStore()
        defer { folder.reset() }
        folder.open(root: root.appendingPathComponent("Tools", isDirectory: true), db: nil)
        try await xrayWaitForScan(folder)
        try await switchOn()
        try write("struct Model { var id = 2 }\n", to: model)
        try await waitForChanges([model])

        let json = await session.stateJSON(scope: "Tools", store: folder, project: store)
        let sent = try XCTUnwrap(JSONSerialization.jsonObject(with: Data(json.utf8)) as? [String: Any])
        XCTAssertEqual(sent["scope"] as? String, "folder")
        XCTAssertEqual(counts(sent)["inScope"], 0)
        XCTAssertEqual(counts(sent)["project"], 1, "one change, outside this folder")
        XCTAssertTrue(marks(sent).isEmpty)
    }

    func testModifiedFileIsMarkedInCodeAndLogicalViewsWithSourceIndex() async throws {
        try write("struct OrderService {\n    func submitOrder() {}\n    func cancelOrder() {}\n}\n", to: model)
        try await rescan()
        XCTAssertNotNil(store.sourceIndex, "scan should populate sourceIndex")
        try await switchOn()

        try write("struct OrderService {\n    func submitOrder() { _ = 1 }\n    func cancelOrder() {}\n}\n", to: model)
        try await waitForChanges([model])
        let sent = try await state()
        let markMap = marks(sent)

        let snap = try XCTUnwrap(store.snapshot)
        let index = try XCTUnwrap(store.sourceIndex)
        let code = CodeArchitecture.view(snap, index: index)
        let functional = FunctionalArchitecture.view(snap, index: index, code: code)
        let codeFile = try XCTUnwrap(code.nodes.first { $0.path == model })
        XCTAssertEqual(markMap[codeFile.id]?["status"] as? String, "modified",
                       "Code view file node must be marked WIP when sourceIndex is present")
        if let codeParent = codeFile.parent {
            XCTAssertNotNil(markMap[codeParent], "Code view parent component/layer must inherit WIP mark")
        }
        let action = try XCTUnwrap(functional.nodes.first { $0.name == "Submit order" })
        XCTAssertEqual(markMap[action.id]?["status"] as? String, "modified",
                       "Logical view action backed by modified implementation must be marked WIP")
        if let logicalParent = action.parent {
            XCTAssertNotNil(markMap[logicalParent], "Logical view parent domain must inherit WIP mark")
        }
    }
}
