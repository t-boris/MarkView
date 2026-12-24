import AppKit
import SwiftUI
import XCTest
import MarkViewCore
@testable import MarkView

private struct GraphProbePrompts: UserPrompts {
    func ask(_ prompt: UserPrompt) -> Int? { nil }
}

/// The markdown document of the project with the most headings.
private func documentWithMostHeadings(in root: URL) -> String {
    var best = ""
    var maxHeadings = 0
    for relative in BackgroundFileScans.markdownPaths(in: root) {
        let url = root.appendingPathComponent(relative)
        guard let size = try? url.resourceValues(forKeys: [.fileSizeKey]).fileSize, size <= 5_000_000,
              let text = try? String(contentsOf: url, encoding: .utf8) else { continue }
        let count = headingCount(text)
        if count > maxHeadings { maxHeadings = count; best = text }
    }
    return best
}

private func headingCount(_ text: String) -> Int {
    text.components(separatedBy: "\n").filter { line in
        let hashes = line.prefix { $0 == "#" }.count
        return (1...6).contains(hashes) && line.dropFirst(hashes).first == " "
    }.count
}

private func headingItems(in contents: String) -> [HeadingItem] {
    contents.split(separator: "\n").enumerated().compactMap { index, line in
        let hashes = line.prefix { $0 == "#" }.count
        guard (1...6).contains(hashes), line.dropFirst(hashes).first == " " else { return nil }
        let text = line.dropFirst(hashes).trimmingCharacters(in: .whitespaces)
        guard !text.isEmpty else { return nil }
        return HeadingItem(id: "heading-\(index)", level: hashes, text: text)
    }
}

/// The largest markdown document of the project that is not over five megabytes.
private func largestDocument(in root: URL) -> URL? {
    BackgroundFileScans.markdownPaths(in: root).compactMap { relative -> (URL, Int)? in
        let url = root.appendingPathComponent(relative)
        guard let size = try? url.resourceValues(forKeys: [.fileSizeKey]).fileSize, size > 0, size <= 5_000_000 else { return nil }
        return (url, size)
    }.max { $0.1 < $1.1 }?.0
}

/// Opens the view five times in a window off screen; before the last one is closed the stall timer stops and the view must show
/// `text`. Returns the longest gap of the main queue in milliseconds.
@MainActor
private func longestStallOpening<Content: View>(_ view: () -> Content, size: CGSize, settle: UInt64, showing text: String, _ failure: String) async throws -> Double {
    let monitor = MainStallMonitor()
    defer { monitor.cancel() }
    NSApp.accessibilitySetValue(true, forAttribute: NSAccessibility.Attribute(rawValue: "AXEnhancedUserInterface"))
    for iteration in 0..<5 {
        let probe = OffscreenProbeWindow(view(), width: size.width, height: size.height)
        try await Task.sleep(nanoseconds: settle)
        if iteration == 4 {
            monitor.cancel()
            XCTAssertTrue(AccessibilityProbe.contains(probe.hosting, text: text), failure)
        }
        probe.close()
        try await Task.sleep(nanoseconds: 100_000_000)
    }
    return monitor.largest["idle"] ?? 0
}

/// Optional real-project probes receive TEST_RUNNER_MARKVIEW_GRAPH_PROFILE_ROOT or TEST_RUNNER_MARKVIEW_TOC_PROFILE_ROOT
/// from xcodebuild; the accessibility checks use temporary synthetic documents and run without either variable.
final class GraphPerformanceProbe: XCTestCase {
    /// Supply a scratch copy of a project database containing a saved process.
    @MainActor func testProcessUpdateSizeOnSavedArchitecture() async throws {
        guard let path = ProcessInfo.processInfo.environment["MARKVIEW_PROCESS_PROFILE_ROOT"] else { throw XCTSkip("No process profile fixture.") }
        let db = try await SemanticDatabase.open(workspacePath: URL(fileURLWithPath: path))
        let loaded = await db.loadArchitecture()
        let snapshot = try XCTUnwrap(loaded)
        let scenario = try XCTUnwrap(snapshot.processGraphs?.first)
        let store = ArchitectureStore()
        store.show(snapshot)
        let start = Date()
        let full = await store.payloadJSON()
        let fullTime = Date().timeIntervalSince(start)
        let revision = store.revision
        let select = Date()
        store.processes.loadLevel(scenario: scenario.id, parent: nil)
        let delta = try JSONEncoder().encode(store.processes.state)
        let selectionTime = Date().timeIntervalSince(select)
        XCTAssertEqual(store.revision, revision)
        XCTAssertLessThan(delta.count, full.utf8.count)
        print("Process profile: \(snapshot.views.reduce(0) { $0 + $1.nodes.count }) architecture nodes; full payload \(full.utf8.count) bytes in \(fullTime) s; process level \(delta.count) bytes in \(selectionTime) s")
    }

    @MainActor func testContentsAccessibilityAndSelection() async throws {
        let headings = (0..<120).map { HeadingItem(id: "heading-\($0)", level: 1, text: "Fixture heading \($0)") }
        let tab = OpenTab(url: URL(fileURLWithPath: "/tmp/toc-accessibility.md"), content: "", originalContent: "", headings: headings)
        let scroll = DocumentScrollSideTable()
        var selected: String?
        let probe = OffscreenProbeWindow(TOCHeadingsListView(tab: tab, scrollState: scroll, onSelectHeading: { selected = $0 }),
                                         width: 350, height: 700)
        defer { probe.close() }
        NSApp.accessibilitySetValue(true, forAttribute: NSAccessibility.Attribute(rawValue: "AXEnhancedUserInterface"))
        probe.hosting.layoutSubtreeIfNeeded()
        try await Task.sleep(nanoseconds: 300_000_000)
        var labels: [String] = []
        var last: NSObject?
        AccessibilityProbe.walk(probe.hosting, target: "Fixture heading 119", labels: &labels, pressable: &last)
        XCTAssertTrue(labels.contains { $0.contains("Fixture heading 0") })
        let button = try XCTUnwrap(last, "The last heading must be reachable by accessibility.")
        XCTAssertTrue(try AccessibilityProbe.press(button))
        XCTAssertEqual(selected, "heading-119")
    }

    @MainActor func testOpenContentsOnProjectDocument() async throws {
        guard let path = ProcessInfo.processInfo.environment["MARKVIEW_TOC_PROFILE_ROOT"], !path.isEmpty else {
            throw XCTSkip("Set MARKVIEW_TOC_PROFILE_ROOT to run the local profiling probe.")
        }
        let root = URL(fileURLWithPath: path, isDirectory: true)
        let contents = await Task.detached { documentWithMostHeadings(in: root) }.value
        let headings = headingItems(in: contents)
        XCTAssertGreaterThan(headings.count, 100)
        let lastHeading = try XCTUnwrap(headings.last).text
        let tab = OpenTab(url: URL(fileURLWithPath: "/tmp/graph-profile.md"), content: "", originalContent: "", headings: headings)
        let scroll = DocumentScrollSideTable()
        print("TOC_PROFILE_START headings=\(headings.count)")
        let maxInterval = try await longestStallOpening(
            { TOCHeadingsListView(tab: tab, scrollState: scroll, onSelectHeading: { _ in }) },
            size: CGSize(width: 350, height: 700), settle: 500_000_000,
            showing: lastHeading, "The last heading must be accessible before the timing is accepted.")
        print("TOC_PROFILE_MAX_INTERVAL_MS \(String(format: "%.1f", maxInterval))")
    }

    @MainActor func testDocumentListAccessibilityAndSelection() async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("graph-a11y-" + UUID().uuidString)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }
        for index in 0..<120 {
            let file = root.appendingPathComponent(String(format: "fixture-%03d.md", index))
            try "# Fixture\n".write(to: file, atomically: true, encoding: .utf8)
        }
        let manager = WorkspaceManager(prompts: GraphProbePrompts(), recentFilesURL: root.appendingPathComponent("recent-files.json"))
        manager.project.fileTree.rootNode = FileNode(url: root, isDirectory: true)
        let view = GraphCreatorSheet(workspaceManager: manager, isPresented: .constant(true)).environmentObject(manager.tabs)
        let probe = OffscreenProbeWindow(view, width: 500, height: 550)
        defer { probe.close() }
        NSApp.accessibilitySetValue(true, forAttribute: NSAccessibility.Attribute(rawValue: "AXEnhancedUserInterface"))
        probe.hosting.layoutSubtreeIfNeeded()
        try await Task.sleep(nanoseconds: 1_000_000_000)

        var labels: [String] = []
        var last: NSObject?
        AccessibilityProbe.walk(probe.hosting, target: "fixture-119.md", labels: &labels, pressable: &last)
        XCTAssertTrue(labels.contains { $0.contains("fixture-000.md") }, "Accessibility labels: \(labels.prefix(25))")
        let button = try XCTUnwrap(last, "The last document must be reachable by accessibility; labels: \(labels.prefix(25))")
        XCTAssertTrue(try AccessibilityProbe.press(button))
        try await Task.sleep(nanoseconds: 200_000_000)
        labels.removeAll()
        AccessibilityProbe.walk(probe.hosting, target: "fixture-119.md", labels: &labels, pressable: &last)
        XCTAssertTrue(labels.contains { $0.contains("1 selected") }, "Accessibility selection must update the graph's selection.")
    }

    @MainActor func testOpenGraphCreatorOnProject() async throws {
        guard let path = ProcessInfo.processInfo.environment["MARKVIEW_GRAPH_PROFILE_ROOT"], !path.isEmpty else {
            throw XCTSkip("Set MARKVIEW_GRAPH_PROFILE_ROOT to run the local profiling probe.")
        }
        let root = URL(fileURLWithPath: path, isDirectory: true)
        let files = await Task.detached { BackgroundFileScans.markdownPaths(in: root) }.value
        XCTAssertGreaterThan(files.count, 100)
        let lastFile = try XCTUnwrap(files.last)
        let recentFiles = FileManager.default.temporaryDirectory.appendingPathComponent("graph-profile-recents-" + UUID().uuidString + ".json")
        defer { try? FileManager.default.removeItem(at: recentFiles) }
        let manager = WorkspaceManager(prompts: GraphProbePrompts(), recentFilesURL: recentFiles)
        manager.project.fileTree.rootNode = FileNode(url: root, isDirectory: true)
        print("GRAPH_PROFILE_START files=\(files.count)")
        let maxInterval = try await longestStallOpening(
            { GraphCreatorSheet(workspaceManager: manager, isPresented: .constant(true)).environmentObject(manager.tabs) },
            size: CGSize(width: 500, height: 550), settle: 800_000_000,
            showing: lastFile, "The document list must be loaded before the timing is accepted.")
        print("GRAPH_PROFILE_MAX_INTERVAL_MS \(String(format: "%.1f", maxInterval))")
    }

    @MainActor func testLargeProjectActionTimings() async throws {
        guard let path = ProcessInfo.processInfo.environment["MARKVIEW_ACTION_PROFILE_ROOT"], !path.isEmpty else {
            throw XCTSkip("Set MARKVIEW_ACTION_PROFILE_ROOT to run the local profiling probe.")
        }
        let root = URL(fileURLWithPath: path, isDirectory: true)
        let foundDocument = await Task.detached { largestDocument(in: root) }.value
        let document = try XCTUnwrap(foundDocument)
        let suite = "action-profile-" + UUID().uuidString
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let temp = FileManager.default.temporaryDirectory.appendingPathComponent("action-profile-" + UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: temp) }
        let context = ProjectContext(prompts: NoPrompts(), recentFilesURL: temp, settings: Settings(defaults))
        let tabs = TabsController(prompts: NoPrompts())
        defer { tabs.shutdown() }
        let monitor = MainStallMonitor()
        defer { monitor.cancel() }
        try await Task.sleep(nanoseconds: 200_000_000)
        monitor.action = "tree-load"
        for _ in 0..<3 {
            let loaded = await context.loadTree(of: root)
            XCTAssertTrue(loaded)
            try await Task.sleep(nanoseconds: 100_000_000)
        }
        XCTAssertNotNil(context.rootNode)
        monitor.action = "document-open"
        for _ in 0..<3 {
            await tabs.openTextFile(document)
            XCTAssertEqual(tabs.openTabs.count, 1)
            tabs.removeTab(at: 0)
            try await Task.sleep(nanoseconds: 100_000_000)
        }
        monitor.action = "idle"
        let largest = monitor.largest
        print("ACTION_PROFILE tree-load_ms=\(String(format: "%.1f", largest["tree-load"] ?? 0)) document-open_ms=\(String(format: "%.1f", largest["document-open"] ?? 0))")
    }
}
