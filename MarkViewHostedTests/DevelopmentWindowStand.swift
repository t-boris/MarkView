import AppKit
import Foundation
import MarkViewCore
import SwiftUI
import WebKit
import XCTest
@testable import MarkView

/// A real window on a project under the home folder: the window's own parts, the real editor view and its page, off
/// screen. Nothing tells the app or the page about a change but the page's own controls and the files on disk.
@MainActor
final class DevelopmentWindowStand {
    let base: URL
    let root: URL
    let workspace: WorkspaceManager
    let window: NSWindow
    private let hosting: NSView
    private let restoreSettings: () -> Void
    private(set) var web: WKWebView!

    var session: DevelopmentSession { workspace.codeXRay.development }

    /// Writes `files` into a new project folder; `prepare` runs on it before the window opens it.
    init(files: [String: String], prepare: (URL) async throws -> Void = { _ in }) async throws {
        // Under the home folder: file events of the temporary folder are not delivered.
        base = FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent(".markview-development-window-" + UUID().uuidString, isDirectory: true)
        root = base.appendingPathComponent("shop", isDirectory: true)
        restoreSettings = xrayQuietSettings()
        workspace = WorkspaceManager(prompts: QAPlayerPrompts(), recentFilesURL: base.appendingPathComponent("recent.json"))
        let editor = EditorView(research: workspace.research, insight: workspace.insight, taskBag: workspace.taskBag, audit: workspace.toolTabs.audit)
            .observingParts(of: workspace)
            .environmentObject(workspace.theme)
        hosting = NSHostingView(rootView: editor)
        window = NSWindow(contentRect: NSRect(x: -30000, y: -30000, width: 1200, height: 800),
                          styleMask: [.borderless], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.contentView = hosting
        window.orderBack(nil)
        for (path, text) in files { try write(text, to: path) }
        try await prepare(root)

        let opened = await workspace.openFolder(root).value
        XCTAssertTrue(opened)
        workspace.codeXRay.openArchitecture()
        try await xrayWaitForScan(workspace.codeXRay.architecture)
        try await xrayWait(1000) { self.web = Self.findWebView(self.hosting); return self.web != nil }
        XCTAssertNotNil(web, "the editor's page")
    }

    func close() async {
        workspace.windowWillClose()
        window.close()
        restoreSettings()
        // The window's index process of this project is a copy of the test host, which does not end by itself.
        _ = await Subprocess.run(SubprocessSpec(
            executable: "/usr/bin/pkill", arguments: ["-f", "--", "--dde-index " + base.path], timeout: 10, maxOutputBytes: 4096))
        try? FileManager.default.removeItem(at: base)
    }

    func write(_ text: String, to path: String) throws {
        let url = root.appendingPathComponent(path)
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try text.write(to: url, atomically: true, encoding: .utf8)
    }

    private static func findWebView(_ view: NSView) -> WKWebView? {
        if let webView = view as? WKWebView { return webView }
        for child in view.subviews { if let found = findWebView(child) { return found } }
        return nil
    }

    /// Runs `script` in the page; nil while the page cannot answer.
    func page(_ script: String, _ arguments: [String: Any] = [:]) async -> String? {
        try? await web.callAsyncJavaScript(script, arguments: arguments, in: nil, contentWorld: .page) as? String
    }

    /// Waits until the page answers `expected` to `script`, and returns its last answer.
    func waitFor(_ expected: String, _ script: String, _ arguments: [String: Any] = [:]) async throws -> String? {
        var answer: String?
        for _ in 0..<1000 {
            answer = await page(script, arguments)
            if answer == expected { break }
            try await Task.sleep(nanoseconds: 20_000_000)
        }
        return answer
    }

    /// Shows the Structure view of the X-Ray on screen with every folder open; "drawn" once it is there.
    static let structure = """
        const A = window.MVArchitecture;
        if (!A || !A.ui.payload || !A.ui.payload.snapshot) return 'no x-ray';
        if (A.ui.view !== 'modules') document.querySelector('[data-arch-view="modules"]').click();
        if (!A.cy || !A.cy.nodes().length) return 'no graph';
        A.currentView().nodes.forEach(n => A.ui.expanded.modules.add(n.id));
        A.render();
        return 'drawn';
        """
}
