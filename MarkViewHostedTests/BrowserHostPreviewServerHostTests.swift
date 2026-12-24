import Foundation
import AppKit
import Darwin
import MarkViewCore
import XCTest
@testable import MarkView

/// Makes `source` the shell of the terminals opened from now on, with sockets in `root`; the returned closure puts the
/// environment back.
private func useFixtureShell(_ source: String, in root: URL) throws -> () -> Void {
    let shell = root.appendingPathComponent("fixture-shell")
    try source.write(to: shell, atomically: true, encoding: .utf8)
    try FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: shell.path)
    let oldShell = getenv("SHELL").map { String(cString: $0) }
    let oldSocketDirectory = getenv("MARKVIEW_SOCKET_DIR").map { String(cString: $0) }
    setenv("SHELL", shell.path, 1)
    setenv("MARKVIEW_SOCKET_DIR", root.path, 1)
    return {
        restoreEnvironment("SHELL", to: oldShell)
        restoreEnvironment("MARKVIEW_SOCKET_DIR", to: oldSocketDirectory)
    }
}

/// Waits up to five seconds for the file to appear.
private func waitForFile(_ url: URL) async throws {
    for _ in 0..<500 where !FileManager.default.fileExists(atPath: url.path) {
        try await Task.sleep(nanoseconds: 10_000_000)
    }
}

extension EditorHostTests {
    @MainActor func testRealBrowserHostStartsAndCancelsPreviewTerminal() async throws {
        let root = URL(fileURLWithPath: "/tmp", isDirectory: true).appendingPathComponent("mv-server-" + UUID().uuidString, isDirectory: true)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let server = try BrowserFixtureServer()
        let shellSource = """
        #!/bin/sh
        printf 'fixture ready\\n'
        IFS= read -r line || exit 1
        printf '%s' "$line" > received.txt
        IFS= read -r line || exit 1
        printf 'Local: http://localhost:\(server.port)/\\n'
        printf 'emitted' > emitted.txt
        while IFS= read -r line; do :; done
        """
        let restore = try useFixtureShell(shellSource, in: root)
        defer { restore() }
        let window = WorkspaceManager(prompts: QAPlayerPrompts(), recentFilesURL: root.appendingPathComponent("recent.json"))
        window.project.fileTree.rootNode = FileNode(url: root, isDirectory: true)
        let browser = window.browser
        let session = browser.open(nil)
        let target = WebAppTarget(folder: root, label: "fixture", command: "fixture-command", ports: [], reuseRunningServer: false)
        browser.browserSession(session, startWebApp: target)
        defer {
            AgentToolServer.unregister(browser.controlID)
            window.composition.close()
            if AgentToolServer.socketPath?.hasPrefix(root.path + "/") == true { AgentToolServer.shutdown() }
            withExtendedLifetime(server) {}
        }
        let terminal = try await assertPreviewStartsItsServer(window: window, session: session, target: target, root: root)
        try await assertClosingStopsTheServerWatch(browser: browser, session: session, terminal: terminal, root: root)
    }

    /// The preview's terminal runs the target's command in its folder, and the preview waits for the server.
    @MainActor private func assertPreviewStartsItsServer(window: WorkspaceManager, session: BrowserSession, target: WebAppTarget,
                                                         root: URL) async throws -> TerminalSession {
        for _ in 0..<500 {
            if session.previewTerminalID != nil { break }
            try await Task.sleep(nanoseconds: 10_000_000)
        }
        let terminalID = try XCTUnwrap(session.previewTerminalID)
        let terminal = try XCTUnwrap(window.terminals.tabTerminal(terminalID))
        XCTAssertEqual(terminal.directory.standardizedFileURL, root.standardizedFileURL)
        XCTAssertEqual(terminal.startupCommand, "fixture-command")
        XCTAssertTrue(terminal.isRunning)
        if case .starting(let found, started: true) = session.preview {
            XCTAssertEqual(found, target)
        } else {
            XCTFail("The preview must wait for its started server")
        }
        let received = root.appendingPathComponent("received.txt")
        try await waitForFile(received)
        XCTAssertEqual(try String(contentsOf: received, encoding: .utf8), "fixture-command")
        window.browser.browserSessionShowTerminal(session)
        XCTAssertEqual(window.tabs.activeTabIndex, 1)
        return terminal
    }

    @MainActor private func assertClosingStopsTheServerWatch(browser: BrowserHost, session: BrowserSession, terminal: TerminalSession,
                                                             root: URL) async throws {
        let pid = terminal.shellPID
        XCTAssertGreaterThan(pid, 0)
        browser.close()
        terminal.write("emit\r")
        let emitted = root.appendingPathComponent("emitted.txt")
        try await waitForFile(emitted)
        XCTAssertTrue(FileManager.default.fileExists(atPath: emitted.path))
        try await Task.sleep(nanoseconds: 1_000_000_000)
        XCTAssertNil(session.url, "Output arriving after the browser closes must not load a page")
        if case .starting = session.preview {} else { XCTFail("Closing the host must not report a server timeout") }
        if let reap = terminal.terminate() { await reap.value }
        XCTAssertEqual(kill(pid, 0), -1)
        XCTAssertFalse(terminal.isRunning)
    }

    @MainActor func testRealBrowserHostPreviewOccupiedAndReusableServer() async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("browser-listener-" + UUID().uuidString, isDirectory: true)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }
        // The project's own server: only one started from the project's folder is reused (BUG-156).
        let server = try await ProjectFolderServer(folder: root)
        let port = server.port
        let window = WorkspaceManager(prompts: QAPlayerPrompts(), recentFilesURL: root.appendingPathComponent("recent.json"))
        defer { window.composition.close() }
        window.project.fileTree.rootNode = FileNode(url: root, isDirectory: true)
        let browser = window.browser
        let busy = browser.open(nil)
        let isolated = WebAppTarget(folder: root, label: "fixture", command: "must-not-run", ports: [port], reuseRunningServer: false)
        browser.browserSession(busy, startWebApp: isolated)
        for _ in 0..<500 {
            if case .portInUse = busy.preview { break }
            try await Task.sleep(nanoseconds: 10_000_000)
        }
        if case .portInUse(let target, let occupiedPort) = busy.preview {
            XCTAssertEqual(target, isolated)
            XCTAssertEqual(occupiedPort, port)
        } else {
            XCTFail("An isolated preview must refuse a port owned by another server")
        }
        XCTAssertNil(busy.previewTerminalID)
        XCTAssertEqual(window.tabs.openTabs.count, 1)
        let reusable = browser.open(nil)
        var shared = isolated
        shared.reuseRunningServer = true
        browser.browserSession(reusable, startWebApp: shared)
        for _ in 0..<500 {
            if reusable.url?.port == port { break }
            try await Task.sleep(nanoseconds: 10_000_000)
        }
        XCTAssertEqual(reusable.url?.port, port)
        XCTAssertNil(reusable.preview)
        XCTAssertNil(reusable.previewTerminalID)
        XCTAssertEqual(window.tabs.openTabs.count, 2)
        withExtendedLifetime(server) {}
    }

    @MainActor func testRealBrowserHostReusesRememberedPreviewTerminal() async throws {
        let root = URL(fileURLWithPath: "/tmp", isDirectory: true).appendingPathComponent("mv-reuse-" + UUID().uuidString, isDirectory: true)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let oldSocketDirectory = getenv("MARKVIEW_SOCKET_DIR").map { String(cString: $0) }
        setenv("MARKVIEW_SOCKET_DIR", root.path, 1)
        defer {
            if let oldSocketDirectory { setenv("MARKVIEW_SOCKET_DIR", oldSocketDirectory, 1) }
            else { unsetenv("MARKVIEW_SOCKET_DIR") }
        }
        let window = WorkspaceManager(prompts: QAPlayerPrompts(), recentFilesURL: root.appendingPathComponent("recent.json"))
        defer {
            AgentToolServer.unregister(window.browser.controlID)
            window.composition.close()
            if AgentToolServer.socketPath?.hasPrefix(root.path + "/") == true { AgentToolServer.shutdown() }
        }
        window.project.fileTree.rootNode = FileNode(url: root, isDirectory: true)
        let existing = window.openTerminal(in: root, startupCommand: "unused-fixture-command", activate: false)
        window.terminals.rememberPreviewTerminal(existing, forApp: root.standardizedFileURL.path)
        let browser = window.browser
        let session = browser.open(nil)
        let target = WebAppTarget(folder: root, label: "fixture", command: "unused-fixture-command", ports: [], reuseRunningServer: true)
        browser.browserSession(session, startWebApp: target)
        for _ in 0..<500 {
            if session.previewTerminalID != nil { break }
            try await Task.sleep(nanoseconds: 10_000_000)
        }
        XCTAssertEqual(session.previewTerminalID, existing.id)
        XCTAssertFalse(existing.isRunning)
        XCTAssertEqual(window.tabs.openTabs.count, 2)
        if case .starting(let found, started: true) = session.preview {
            XCTAssertEqual(found, target)
        } else {
            XCTFail("The existing terminal must be watched for its server")
        }
        browser.close()
    }

    @MainActor func testRealBrowserHostUsesServerAddressPrintedByTerminal() async throws {
        let root = URL(fileURLWithPath: "/tmp", isDirectory: true).appendingPathComponent("mv-output-" + UUID().uuidString, isDirectory: true)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let own = try await ProjectFolderServer(folder: root)
        let shown = try await previewOfPrintedAddress(own.port, root: root)
        XCTAssertEqual(shown.url?.port, own.port)
        XCTAssertNil(shown.preview)
        // A printed address another project's server also listens on is never shown: either could answer (BUG-156).
        let other = try BrowserFixtureServer()
        let refused = try await previewOfPrintedAddress(other.port, root: root)
        XCTAssertNil(refused.url)
        if case .portInUse(_, let port) = refused.preview { XCTAssertEqual(port, other.port) } else { XCTFail("\(String(describing: refused.preview))") }
        withExtendedLifetime(own) {}
        withExtendedLifetime(other) {}
    }

    /// What a Browser tab of a project in `root` shows once its dev server's terminal printed `http://localhost:<port>/`. The
    /// terminal's shell is ended with the tab.
    @MainActor private func previewOfPrintedAddress(_ port: Int, root: URL) async throws -> (url: URL?, preview: WebPreviewState?) {
        let shellSource = """
        #!/bin/sh
        printf 'fixture ready\\n'
        IFS= read -r line || exit 1
        printf 'Local: http://localhost:\(port)/\\n'
        while IFS= read -r line; do :; done
        """
        let restore = try useFixtureShell(shellSource, in: root)
        defer { restore() }
        let window = WorkspaceManager(prompts: QAPlayerPrompts(), recentFilesURL: root.appendingPathComponent("recent.json"))
        window.project.fileTree.rootNode = FileNode(url: root, isDirectory: true)
        let browser = window.browser
        defer {
            AgentToolServer.unregister(browser.controlID)
            window.composition.close()
            if AgentToolServer.socketPath?.hasPrefix(root.path + "/") == true { AgentToolServer.shutdown() }
        }
        let session = browser.open(nil)
        let target = WebAppTarget(folder: root, label: "fixture", command: "fixture-command", ports: [], reuseRunningServer: false)
        browser.browserSession(session, startWebApp: target)
        for _ in 0..<800 {
            if session.url?.port == port { break }
            if case .portInUse = session.preview { break }
            try await Task.sleep(nanoseconds: 10_000_000)
        }
        let result = (session.url, session.preview)
        let terminalID = try XCTUnwrap(session.previewTerminalID)
        let terminal = try XCTUnwrap(window.terminals.tabTerminal(terminalID))
        let pid = terminal.shellPID
        XCTAssertGreaterThan(pid, 0)
        browser.close()
        if let reap = terminal.terminate() { await reap.value }
        XCTAssertEqual(kill(pid, 0), -1)
        return result
    }
}
