import AppKit
import SwiftUI
import PDFKit
import XCTest
@testable import MarkView

/// The person is never asked anything while a PDF opens: any question is a failure of the check.
@MainActor
private struct NeverAsked: UserPrompts {
    func ask(_ prompt: UserPrompt) -> Int? { preconditionFailure("A PDF tab asks nothing, but it asked: \(prompt.title)") }
}

/// A PDF opens in a tab of its own on the shipping `TabsController`: no text, no save, no watcher, one tab per file.
enum PDFReaderRoutingTests {
    @MainActor static func run() {
        let file = URL(fileURLWithPath: "/tmp/Read only.PDF")
        let tabs = TabsController(prompts: NeverAsked())
        tabs.openDocument(file)
        precondition(FileType.from(url: file) == .pdf && !FileType.hasTextSource(file))
        precondition(tabs.openTabs.count == 1 && tabs.activeTabIndex == 0)
        precondition(!tabs.openTabs[0].isFileBacked && tabs.openTabs[0].content.isEmpty)
        guard case .pdf = tabs.openTabs[0].kind else { preconditionFailure("Not a PDF reader tab") }
        let originalID = tabs.openTabs[0].id
        tabs.saveActiveFile()
        precondition(!FileManager.default.fileExists(atPath: file.path) && tabs.lastSaveError == nil, "saving a PDF tab writes nothing")
        tabs.openDocument(URL(fileURLWithPath: "/tmp/Another.pdf"))
        precondition(tabs.openTabs.count == 2 && tabs.activeTabIndex == 1)
        tabs.openDocument(file)
        precondition(tabs.openTabs.count == 2 && tabs.activeTabIndex == 0)
        precondition(tabs.openTabs[0].id == originalID)
        tabs.shutdown()
        print("PDF workspace routing: dedicated tabs, duplicate reuse, no text/save path passed")
    }
}

/// "Close Documents" on the shipping `OpenTab` and `TabsController`: which tabs are documents, and what stays open and active.
enum TabClosingStoreTests {
    @MainActor static func run() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("markview-pdf-tabs-" + UUID().uuidString)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let workspace = WorkspaceManager(prompts: NoPrompts(), recentFilesURL: root.appendingPathComponent("recent.json"))
        defer { workspace.windowWillClose() }
        let cache = try InsightCache(workspaceURL: root, sessionId: UUID(), pagePolicy: "test")
        let cockpitHost = CockpitHost(window: workspace, tabs: workspace.tabs, tools: workspace.toolTabs,
                                      services: CockpitServices(qa: workspace.toolTabs.qa, features: workspace.flow.features,
                                                                assistants: workspace.terminals))
        let documents = documentTabs()
        let tools = try toolTabs(root: root, cockpitHost: cockpitHost, cache: cache)
        precondition(documents.allSatisfy(\.isDocument), "file, image, PDF, archive and data tabs are documents")
        precondition(tools.allSatisfy { !$0.isDocument }, "every tool tab stays when documents close")
        checkKeptToolTabs(documents: documents, tools: tools)
        checkNothingToClose(documents: documents, tools: tools)
        print("Close Documents: every tab kind classified, tool tabs kept in order, active tab handed over correctly")
    }

    @MainActor private static func tab(_ name: String, _ kind: TabKind) -> OpenTab {
        OpenTab(url: URL(fileURLWithPath: "/tmp/\(name)"), content: "", originalContent: "", kind: kind)
    }

    @MainActor private static func documentTabs() -> [OpenTab] {
        let pdfTabs = TabsController(prompts: NoPrompts())
        pdfTabs.openDocument(URL(fileURLWithPath: "/tmp/doc.pdf"))
        let documents = [tab("a.md", .file), tab("b.png", .image), pdfTabs.openTabs[0], tab("c.zip", .archive), tab("d.csv", .data)]
        return documents
    }

    @MainActor private static func toolTabs(root: URL, cockpitHost: CockpitHost, cache: InsightCache) throws -> [OpenTab] {
        let tools = [tab("t", .terminal(UUID())), tab("x", .architecture(scope: "")), tab("pr", .architecture(scope: XRayScope.pullRequest)),
                     tab("i", .insight(InsightSession(folderURL: root, mdFiles: [], graphRAG: nil, cache: cache))), tab("dep", .tool(.deployments)), tab("dis", .tool(.discussions)), tab("wf", .tool(.workflow)), tab("g", .tool(.git)),
                     tab("rev", .tool(.changeReview)), tab("gh", .github(.run(id: 1, repo: "o/r", title: "Run"))), tab("br", .browser(BrowserSession(url: nil, prompts: NoPrompts()))),
                     tab("p", .prototype(PrototypeSession(root: root, title: "p", brief: "", sources: []))), tab("ui", .uiStudio(StudioSession(root: root))), tab("ck", .cockpit(CockpitSession(root: root, workspace: cockpitHost, modelChoices: CockpitModelChoicesStore(file: root.appendingPathComponent("model-choices.json"))))),
                     tab("qa", .tool(.qa))]
        return tools
    }

    @MainActor private static func store(_ list: [OpenTab], active: Int) -> TabsController {
        let store = TabsController(prompts: NoPrompts())
        list.forEach { store.appendTab($0, activate: false) }
        store.activeTabIndex = active
        return store
    }

    private static let gitIndex = 7
    private static let workflowIndex = 6

    /// The mixed list: documents around the Git and Workflow tool tabs.
    private static func mixedTabs(documents: [OpenTab], tools: [OpenTab]) -> (list: [OpenTab], git: OpenTab, workflow: OpenTab) {
        let doc1 = documents[0], git = tools[gitIndex], doc2 = documents[1], doc3 = documents[3], workflow = tools[workflowIndex], doc4 = documents[4]
        return ([doc1, git, doc2, doc3, workflow, doc4], git, workflow)
    }

    @MainActor private static func checkKeptToolTabs(documents: [OpenTab], tools: [OpenTab]) {
        let (mixed, git, workflow) = mixedTabs(documents: documents, tools: tools)

        var s = store(mixed, active: 1)
        s.keepTabs { !$0.isDocument }
        precondition(s.openTabs.map(\.id) == [git.id, workflow.id], "only the tool tabs stay, in their order")
        precondition(s.activeTabIndex == 0, "an active tool tab stays active")

        s = store(mixed, active: 4)
        s.keepTabs { !$0.isDocument }
        precondition(s.activeTabIndex == 1 && s.openTabs[1].id == workflow.id, "the second tool tab stays active at its new index")

        s = store(mixed, active: 3)
        s.keepTabs { !$0.isDocument }
        precondition(s.activeTabIndex == 0 && s.openTabs[0].id == git.id, "a closed active document hands over to the nearest tool tab on its left")

        s = store(mixed, active: 0)
        s.keepTabs { !$0.isDocument }
        precondition(s.activeTabIndex == 0 && s.openTabs[0].id == git.id, "with no tool tab on its left the first one on its right takes over")
    }

    @MainActor private static func checkNothingToClose(documents: [OpenTab], tools: [OpenTab]) {
        let mixed = mixedTabs(documents: documents, tools: tools).list
        var s = store(documents, active: 2)
        s.keepTabs { !$0.isDocument }
        precondition(s.openTabs.isEmpty && s.activeTabIndex == -1, "with only documents open every tab closes and the Welcome tab is active")

        s = store(tools, active: 3)
        let before = s.openTabs.map(\.id)
        s.keepTabs { !$0.isDocument }
        precondition(s.openTabs.map(\.id) == before && s.activeTabIndex == 3, "with no document open nothing changes")

        s = store(mixed, active: -1)
        s.keepTabs { !$0.isDocument }
        precondition(s.activeTabIndex == -1 && s.openTabs.count == 2, "the Welcome tab stays active")
    }
}

enum PDFReaderViewTests {
    @MainActor static func run(url: URL) async throws {
        let reader = PDFReaderController()
        await reader.load(url)
        let hosting = NSHostingView(rootView: PDFReaderView(url: url, reader: reader))
        let window = NSWindow(contentRect: NSRect(x: -20000, y: -20000, width: 1000, height: 700),
                              styleMask: [.borderless], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.contentView = hosting
        defer { window.close() }
        func descendants(_ view: NSView) -> [NSView] {
            [view] + view.subviews.flatMap(descendants)
        }
        hosting.layoutSubtreeIfNeeded()
        try await PDFReaderTests.waitUntil {
            hosting.layoutSubtreeIfNeeded()
            let views = descendants(hosting)
            guard let canvas = views.compactMap({ $0 as? PDFReaderPDFView }).first,
                  let thumbnails = views.compactMap({ $0 as? PDFThumbnailView }).first else { return false }
            return canvas.document === reader.document && thumbnails.pdfView === canvas
        }
        PDFReaderTests.check(reader.pageCount == 3, "shipping SwiftUI reader mounts both the native document and thumbnails")
        reader.go(to: 3)
        PDFReaderTests.check(reader.pageNumber == 3, "mounted SwiftUI reader responds to controller navigation")
        print("PDF SwiftUI integration: document canvas, thumbnails and controls mounted successfully")
    }
}
