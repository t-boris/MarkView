import Foundation
import MarkViewCore
import XCTest
@testable import MarkView

@MainActor
final class ResearchMapFixtureWindow: ResearchHost {
    struct Tab {
        let id = UUID()
        var url: URL
        var text: String
        var modified: Bool
    }

    var tabs: [Tab] = []
    var selected = 0
    var events: [String] = []
    var opened: [(url: URL, line: Int?, endLine: Int?)] = []

    func tab(_ file: URL) -> Tab? { tabs.first { $0.url.standardizedFileURL == file.standardizedFileURL } }

    func researchTab(for file: URL) -> ResearchTabText? {
        tab(file).map { ResearchTabText(text: $0.text, isModified: $0.modified) }
    }

    func researchTabSaved(_ file: URL, text: String) {
        guard let index = tabs.firstIndex(where: { $0.url.standardizedFileURL == file.standardizedFileURL }) else { return }
        tabs[index].text = text
        tabs[index].modified = false
        events.append("saved")
    }

    func researchEditorFile(documentID: UUID?, event: String) -> URL? {
        if let documentID { return tabs.first { $0.id == documentID }?.url }
        return tabs.indices.contains(selected) ? tabs[selected].url : nil
    }

    func researchWatchOpenFiles() { events.append("watch") }
    func openFile(_ url: URL) { opened.append((url, nil, nil)) }
    func openFile(_ url: URL, line: Int?, endLine: Int?) { opened.append((url, line, endLine)) }
    func refreshFileTree() { events.append("refresh") }
    func saveBeforeResearch(_ file: URL, action: String) -> Bool { true }
    func researchDocumentChanged(_ file: URL, content: String, applyToEdited: (String) -> String?) -> Bool { true }
    func exportResearchPDF(_ markdown: String, fileName: String, near mapFile: URL) { events.append("pdf:\(fileName)") }
}

extension EditorHostTests {
    @MainActor func testResearchMapControllerRules() async {
        let suite = ResearchMapControllerSuite()
        defer { suite.removeSandbox() }
        await suite.run()
    }
}

/// The rules of `ResearchMapController` over real files in a sandbox and a fixture window.
@MainActor
final class ResearchMapControllerSuite {
    typealias Env = (project: URL, map: URL, window: ResearchMapFixtureWindow, controller: ResearchMapController, tasks: TaskBag)

    let fm = FileManager.default
    let sandbox: URL

    init() {
        sandbox = fm.temporaryDirectory.appendingPathComponent("research-map-controller-tests-\(UUID().uuidString)", isDirectory: true)
        try? fm.createDirectory(at: sandbox, withIntermediateDirectories: true)
    }

    func removeSandbox() {
        try? fm.removeItem(at: sandbox)
    }

    func check(_ condition: Bool, _ label: String, line: UInt = #line) {
        XCTAssertTrue(condition, label, line: line)
    }

    func run() async {
        print("=== Research maps of a window (AR-14 step 3) ===")

        // 1. The single writer of a map file.
        print("\n-- the map file")
        checkMapFile()

        // 2. The page.
        print("\n-- the page's actions")
        checkPageActions()

        // 3. What a job hands to the next snapshot.
        print("\n-- notes from the jobs")
        checkJobNotes()

        // 4. A map the app left researching.
        print("\n-- an interrupted map")
        await checkInterruptedResearch()

        // 5. A picture for a node.
        print("\n-- a picture for a node")
        await checkNodePicture()

        // 6. The jobs' tasks belong to the window.
        print("\n-- jobs and the window's task bag")
        await checkJobsAndTaskBag()

        // 7. The files a research reads.
        print("\n-- the files a research reads")
        await checkResearchScope()
    }
}

extension ResearchMapControllerSuite {
    func write(_ text: String, to url: URL) {
        try? fm.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try? text.write(to: url, atomically: true, encoding: .utf8)
    }

    func read(_ url: URL) -> String { (try? String(contentsOf: url, encoding: .utf8)) ?? "" }

    func parsed(_ text: String) -> ResearchMap? {
        if case .success(let map) = ResearchMap.parse(text) { return map }
        return nil
    }

    func snapshot(_ reply: ResearchMapController.Reply?) -> [String: Any] {
        guard let reply, let object = try? JSONSerialization.jsonObject(with: Data(reply.json.utf8)) as? [String: Any] else { return [:] }
        return object
    }

    func waitUntil(_ seconds: Double = 5, _ condition: @MainActor () -> Bool) async -> Bool {
        let deadline = Date().addingTimeInterval(seconds)
        while Date() < deadline {
            if await condition() { return true }
            try? await Task.sleep(nanoseconds: 20_000_000)
        }
        return await condition()
    }

    /// A map in a fresh project: the root node and the `docs/notes.md` the sources point at.
    @MainActor
    func makeProject(_ name: String, complete: Bool = true) -> (project: URL, map: URL, window: ResearchMapFixtureWindow, controller: ResearchMapController, tasks: TaskBag) {
        let project = sandbox.appendingPathComponent(name, isDirectory: true)
        let map = project.appendingPathComponent("docs/research/map.md")
        var model = ResearchMap.new(id: "map-\(name)", question: "How does login work?", created: "2026-01-01", targets: [], attachments: [])
        if complete { model.markComplete() }
        write(model.markdown(), to: map)
        write("line 1\nline 2\nline 3\nline 4\nline 5\n", to: project.appendingPathComponent("docs/notes.md"))
        let window = ResearchMapFixtureWindow()
        let context = StubProject(aiProjectTracksRoot: true)
        context.root = project
        let tasks = TaskBag()
        return (project, map, window, ResearchMapController(host: window, project: context, tasks: tasks), tasks)
    }

    private func checkMapFile() {
        let env = makeProject("writer")
        checkWriterBasics(env)
        checkWriterExternalEdits(env)
        checkWriterRefusals(env)
    }

    private func checkPageActions() {
        let env = makeProject("page")
        env.window.tabs = [.init(url: env.map, text: read(env.map), modified: false)]
        let documentID = env.window.tabs[0].id
        checkPageDispatch(env, documentID: documentID)
        let createdID = checkPageEdits(env, documentID: documentID)
        checkPageRefusals(env, documentID: documentID, createdID: createdID)
        checkPageSources(env, documentID: documentID, createdID: createdID)
    }

    private func checkInterruptedResearch() async {
        checkInterruptedMap()
        await checkRunningJobKeepsResearching()
    }

    private func checkJobsAndTaskBag() async {
        await checkJobsOnOneMap()
        await checkStopOnMap()
    }
}
