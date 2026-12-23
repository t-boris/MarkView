import Foundation
import AppKit
import Darwin
import MarkViewCore
import XCTest
@testable import MarkView

final class BrowserFixtureServer {
    let port: Int
    private let source: DispatchSourceRead

    init() throws {
        let descriptor = socket(AF_INET, SOCK_STREAM, 0)
        guard descriptor >= 0 else { throw POSIXError(.EIO) }
        var address = sockaddr_in()
        address.sin_family = sa_family_t(AF_INET)
        address.sin_addr.s_addr = inet_addr("127.0.0.1")
        address.sin_port = 0
        let bound = withUnsafePointer(to: &address) {
            $0.withMemoryRebound(to: sockaddr.self, capacity: 1) { Darwin.bind(descriptor, $0, socklen_t(MemoryLayout<sockaddr_in>.size)) }
        }
        guard bound == 0, listen(descriptor, 8) == 0 else { Darwin.close(descriptor); throw POSIXError(.EIO) }
        var length = socklen_t(MemoryLayout<sockaddr_in>.size)
        let found = withUnsafeMutablePointer(to: &address) {
            $0.withMemoryRebound(to: sockaddr.self, capacity: 1) { getsockname(descriptor, $0, &length) }
        }
        guard found == 0 else { Darwin.close(descriptor); throw POSIXError(.EIO) }
        port = Int(UInt16(bigEndian: address.sin_port))
        source = DispatchSource.makeReadSource(fileDescriptor: descriptor, queue: .global())
        source.setEventHandler {
            let client = accept(descriptor, nil, nil)
            guard client >= 0 else { return }
            var noSigPipe: Int32 = 1
            setsockopt(client, SOL_SOCKET, SO_NOSIGPIPE, &noSigPipe, socklen_t(MemoryLayout<Int32>.size))
            let response = Array("HTTP/1.1 200 OK\r\nContent-Length: 2\r\nConnection: close\r\n\r\nok".utf8)
            _ = response.withUnsafeBytes { Darwin.write(client, $0.baseAddress, $0.count) }
            Darwin.close(client)
        }
        source.setCancelHandler { Darwin.close(descriptor) }
        source.resume()
    }

    deinit { source.cancel() }
}

/// A development server started from `folder`, as a project's own is (`python3 -m http.server` on a free port). Only a server whose
/// process was started from the project's folder is the project's (BUG-156): `BrowserFixtureServer` runs in the test's own process
/// and stands for another project's.
final class ProjectFolderServer {
    let port: Int
    private let process: Process

    init(folder: URL) async throws {
        let process = Process(), output = Pipe()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/env")
        process.arguments = ["python3", "-u", "-m", "http.server", "0", "--bind", "127.0.0.1"]
        process.currentDirectoryURL = folder
        process.standardOutput = output
        process.standardError = FileHandle.nullDevice
        try process.run()
        self.process = process
        // "Serving HTTP on 127.0.0.1 port 53412 (http://127.0.0.1:53412/) ..."
        let printed = await Task.detached { () -> Int? in
            var text = ""
            while !text.contains("\n") {
                let data = output.fileHandleForReading.availableData
                if data.isEmpty { break }
                text += String(decoding: data, as: UTF8.self)
            }
            return text.range(of: #"port (\d+)"#, options: .regularExpression)
                .flatMap { Int(text[$0].dropFirst("port ".count)) }
        }.value
        guard let printed else { process.terminate(); throw POSIXError(.EADDRNOTAVAIL) }
        port = printed
        for _ in 0..<200 where await !WebAppPreview.isListening(port) { try await Task.sleep(nanoseconds: 50_000_000) }
    }

    deinit { process.terminate() }
}

/// A listening socket on a free local port, added to `listeners` for the caller to close, as the address of `path` on it.
private func localAddress(_ path: String, keeping listeners: inout [Int32]) throws -> URL {
    let descriptor = socket(AF_INET, SOCK_STREAM, 0)
    guard descriptor >= 0 else { throw POSIXError(.EIO) }
    listeners.append(descriptor)
    var address = sockaddr_in()
    address.sin_family = sa_family_t(AF_INET)
    address.sin_addr.s_addr = inet_addr("127.0.0.1")
    address.sin_port = 0
    let bound = withUnsafePointer(to: &address) {
        $0.withMemoryRebound(to: sockaddr.self, capacity: 1) { Darwin.bind(descriptor, $0, socklen_t(MemoryLayout<sockaddr_in>.size)) }
    }
    guard bound == 0, listen(descriptor, 8) == 0 else { throw POSIXError(.EIO) }
    var length = socklen_t(MemoryLayout<sockaddr_in>.size)
    let found = withUnsafeMutablePointer(to: &address) {
        $0.withMemoryRebound(to: sockaddr.self, capacity: 1) { getsockname(descriptor, $0, &length) }
    }
    guard found == 0 else { throw POSIXError(.EIO) }
    return try XCTUnwrap(URL(string: "http://127.0.0.1:\(UInt16(bigEndian: address.sin_port))/\(path)"))
}

/// Puts an environment variable of the test host back to what it was.
func restoreEnvironment(_ name: String, to old: String?) {
    if let old { setenv(name, old, 1) } else { unsetenv(name) }
}

/// Turns on the in-app browser and MarkView's MCP services for `agent`, with sockets in `socketDirectory`; the returned
/// closure puts the settings and the environment back.
@MainActor private func enableBrowserTools(for agent: CLITool, socketDirectory: URL) -> () -> Void {
    let settings = Settings.standard
    let oldBrowserSetting = settings.stored(Setting.openTerminalLinksInApp)
    let oldAgentSetting = settings.stored(agent.agentToolsKey)
    let oldAgentSel = settings.stored(Setting.mcpServiceSelections(agent.rawValue))
    let oldAgentMig = settings.stored(Setting.mcpServiceMigrated(agent.rawValue))
    let oldSocketDirectory = getenv("MARKVIEW_SOCKET_DIR").map { String(cString: $0) }
    settings.set(true, for: Setting.openTerminalLinksInApp)
    settings.set(true, for: agent.agentToolsKey)
    settings.set(true, for: Setting.mcpServiceMigrated(agent.rawValue))
    AgentMCPServices.saveSelections(AgentMCPSelectionRecord(selections: [
        AgentMCPServer.markviewName: true,
        AgentMCPServer.markviewBrowserName: true,
    ]), for: agent)
    setenv("MARKVIEW_SOCKET_DIR", socketDirectory.path, 1)
    return {
        settings.set(oldBrowserSetting, for: Setting.openTerminalLinksInApp)
        settings.set(oldAgentSetting, for: agent.agentToolsKey)
        settings.set(oldAgentSel, for: Setting.mcpServiceSelections(agent.rawValue))
        settings.set(oldAgentMig, for: Setting.mcpServiceMigrated(agent.rawValue))
        restoreEnvironment("MARKVIEW_SOCKET_DIR", to: oldSocketDirectory)
    }
}

/// A tool call as the relay makes it for one window's agent.
private struct AgentRelay {
    let window: UUID
    let root: URL
    let agent: CLITool

    @MainActor func callAsFunction(_ tool: String, _ args: [String: Any] = [:]) async -> BrowserAgentTools.Reply {
        await AgentToolServer.performForRelay(tool, args, window: window, root: root, agent: agent)
    }
}

extension EditorHostTests {
    @MainActor func testRealBrowserHostTabLifecycle() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("browser-routing-" + UUID().uuidString, isDirectory: true)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let window = WorkspaceManager(prompts: QAPlayerPrompts(), recentFilesURL: root.appendingPathComponent("recent.json"))
        defer { window.composition.close() }
        window.project.fileTree.rootNode = FileNode(url: root, isDirectory: true)
        window.chrome.showCenter = false
        window.layout.workspaceArea = .work
        let browser = window.browser
        let first = browser.open(nil)
        XCTAssertEqual(first.agentName, "T1")
        XCTAssertEqual(window.tabs.openTabs.count, 1)
        XCTAssertEqual(window.tabs.activeTabIndex, 0)
        XCTAssertTrue(window.chrome.showCenter)
        XCTAssertEqual(window.layout.workspaceArea, .files)
        XCTAssertEqual(window.tabs.openTabs[0].url.deletingLastPathComponent().path, root.path)
        if case .browser(let session) = window.tabs.openTabs[0].kind {
            XCTAssertTrue(session === first)
        } else {
            XCTFail("The new tab must contain the browser session")
        }
        first.agentName = "Jira"
        let second = browser.open(nil)
        let third = browser.open(nil)
        XCTAssertEqual(second.agentName, "T1")
        XCTAssertEqual(third.agentName, "T2")
        XCTAssertEqual(browser.sessions.map(\.id), [first.id, second.id, third.id])
        window.chrome.showCenter = false
        window.layout.workspaceArea = .work
        browser.show(first)
        XCTAssertEqual(window.tabs.activeTabIndex, 0)
        XCTAssertEqual(window.layout.workspaceArea, .files)
        XCTAssertTrue(window.chrome.showCenter)
        browser.show(BrowserSession(url: nil, prompts: NoPrompts()))
        XCTAssertEqual(window.tabs.activeTabIndex, 0)
        window.chrome.showCenter = false
        let fourth = browser.open(nil, activate: false)
        XCTAssertEqual(fourth.agentName, "T3")
        XCTAssertEqual(window.tabs.activeTabIndex, 0)
        XCTAssertFalse(window.chrome.showCenter)
        browser.browserSession(first, openInNewTab: try XCTUnwrap(URL(string: "http://127.0.0.1:1/new")))
        XCTAssertEqual(browser.sessions.count, 5)
        XCTAssertEqual(browser.sessions.last?.url?.path, "/new")
        XCTAssertEqual(window.tabs.activeTabIndex, 4)
    }

    @MainActor func testRealBrowserHostLocalHTMLRouting() async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("browser-html-" + UUID().uuidString, isDirectory: true)
        let site = root.appendingPathComponent("site", isDirectory: true)
        try FileManager.default.createDirectory(at: site, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let page = site.appendingPathComponent("index.html")
        try "<html><head><title>Original fixture</title></head><body>Isolated fixture</body></html>".write(to: page, atomically: true, encoding: .utf8)
        let window = WorkspaceManager(prompts: QAPlayerPrompts(), recentFilesURL: root.appendingPathComponent("recent.json"))
        defer { window.composition.close() }
        window.project.fileTree.rootNode = FileNode(url: root, isDirectory: true)
        let browser = window.browser
        browser.openHTML(site.appendingPathComponent("missing.html"))
        browser.openHTML(site.appendingPathComponent("notes.md"))
        XCTAssertTrue(browser.sessions.isEmpty)
        browser.openHTML(page)
        let first = try XCTUnwrap(browser.sessions.first)
        XCTAssertEqual(first.url?.standardizedFileURL, page.standardizedFileURL)
        XCTAssertEqual(first.localReadRoot?.standardizedFileURL, root.standardizedFileURL)
        for _ in 0..<500 where first.webView.title != "Original fixture" {
            try await Task.sleep(nanoseconds: 10_000_000)
        }
        XCTAssertEqual(first.webView.title, "Original fixture")
        _ = try await first.webView.evaluateJavaScript("document.title = 'Changed fixture'")
        for _ in 0..<500 where first.webView.title != "Changed fixture" {
            try await Task.sleep(nanoseconds: 10_000_000)
        }
        XCTAssertEqual(first.webView.title, "Changed fixture")
        browser.open(nil)
        XCTAssertEqual(window.tabs.activeTabIndex, 1)
        browser.openHTML(page)
        XCTAssertEqual(browser.sessions.count, 2)
        XCTAssertTrue(browser.sessions.first === first)
        XCTAssertEqual(window.tabs.activeTabIndex, 0)
        XCTAssertEqual(first.url?.standardizedFileURL, page.standardizedFileURL)
        for _ in 0..<500 where first.webView.title != "Original fixture" {
            try await Task.sleep(nanoseconds: 10_000_000)
        }
        XCTAssertEqual(first.webView.title, "Original fixture", "Reopening the file reloads the existing tab")
    }

    @MainActor func testRealBrowserHostPreviewSelection() async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("browser-preview-" + UUID().uuidString, isDirectory: true)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let empty = WorkspaceManager(prompts: QAPlayerPrompts(), recentFilesURL: root.appendingPathComponent("empty.json"))
        defer { empty.composition.close() }
        empty.browser.previewWebApp()
        let emptyPreview = try XCTUnwrap(empty.browser.sessions.first)
        XCTAssertTrue(emptyPreview.isAppPreview)
        XCTAssertEqual(emptyPreview.preview, .noApp(problem: nil))
        XCTAssertTrue(empty.tabs.openTabs[0].url.path.hasPrefix(FileManager.default.temporaryDirectory.path))

        for name in ["api", "web"] {
            let config = root.appendingPathComponent(name).appendingPathComponent(".markview", isDirectory: true)
            try FileManager.default.createDirectory(at: config, withIntermediateDirectories: true)
            try #"{"command":"npm run dev","ports":[12345],"reuseRunningServer":false}"#
                .write(to: config.appendingPathComponent("preview.json"), atomically: true, encoding: .utf8)
        }
        let window = WorkspaceManager(prompts: QAPlayerPrompts(), recentFilesURL: root.appendingPathComponent("recent.json"))
        defer { window.composition.close() }
        window.project.fileTree.rootNode = FileNode(url: root, isDirectory: true)
        window.browser.previewWebApp()
        let preview = try XCTUnwrap(window.browser.sessions.first)
        for _ in 0..<500 {
            if case .choose = preview.preview { break }
            try await Task.sleep(nanoseconds: 10_000_000)
        }
        guard case .choose(let targets) = preview.preview else {
            XCTFail("The preview must offer both discovered applications")
            return
        }
        XCTAssertEqual(Set(targets.map(\.label)), Set(["api", "web"]))
        window.browser.previewWebApp()
        XCTAssertEqual(window.browser.sessions.count, 1)
        XCTAssertTrue(window.browser.sessions.first === preview)
        XCTAssertEqual(window.tabs.activeTabIndex, 0)
    }

    @MainActor func testRealBrowserHostAgentRegistration() async throws {
        let root = URL(fileURLWithPath: "/tmp", isDirectory: true).appendingPathComponent("mv-agent-" + UUID().uuidString, isDirectory: true)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let agent = try XCTUnwrap(CLITool(rawValue: "codex"))
        let restore = enableBrowserTools(for: agent, socketDirectory: root)
        defer { restore() }
        let window = WorkspaceManager(prompts: QAPlayerPrompts(), recentFilesURL: root.appendingPathComponent("recent.json"))
        window.project.fileTree.rootNode = FileNode(url: root, isDirectory: true)
        window.terminals.workspaceRoot = root
        let host = window.browser
        host.register()
        let createdListener = AgentToolServer.socketPath?.hasPrefix(root.path + "/") == true
        defer {
            AgentToolServer.unregister(host.controlID)
            window.composition.close()
            if createdListener { AgentToolServer.shutdown() }
        }
        let call = AgentRelay(window: host.controlID, root: root, agent: agent)
        let empty = await call("browser_tabs")
        XCTAssertFalse(empty.isError)
        XCTAssertTrue(empty.text.contains("No browser tabs are open"))
        let first = try await assertFirstTabOpensInBackground(call, window: window)
        try await assertListingFollowsTheUsersTab(call, window: window, first: first)
        await assertBackgroundSnapshotAndStop(call, window: window, first: first)
    }

    // AC1: Starting from Welcome (-1), browser_open_tab opens in the background and keeps Welcome selected.
    @MainActor private func assertFirstTabOpensInBackground(_ call: AgentRelay, window: WorkspaceManager) async throws -> BrowserSession {
        let host = window.browser
        XCTAssertEqual(window.tabs.activeTabIndex, -1)
        window.layout.workspaceArea = .work
        window.chrome.showCenter = false
        let opened = await call("browser_open_tab", ["name": "Jira"])
        XCTAssertFalse(opened.isError)
        XCTAssertTrue(opened.text.contains("Opened tab Jira"))
        XCTAssertEqual(window.tabs.activeTabIndex, -1, "Opening the first browser tab must keep Welcome selected")
        XCTAssertEqual(window.layout.workspaceArea, .work)
        XCTAssertFalse(window.chrome.showCenter)
        let first = try XCTUnwrap(host.sessions.first)
        XCTAssertEqual(first.agentName, "Jira")
        XCTAssertNotNil(first.agentLastUsed)
        return first
    }

    @MainActor private func assertListingFollowsTheUsersTab(_ call: AgentRelay, window: WorkspaceManager, first: BrowserSession) async throws {
        let host = window.browser
        let list = await call("browser_tabs")
        XCTAssertTrue(list.text.contains("Jira"))
        XCTAssertFalse(list.text.contains("[active]"), "Welcome is active, so no browser tab is marked [active]")
        first.webView.loadHTMLString("<title>Isolated agent fixture</title><p>Host routing works</p>", baseURL: nil)
        for _ in 0..<500 where first.webView.title != "Isolated agent fixture" {
            try await Task.sleep(nanoseconds: 10_000_000)
        }
        XCTAssertEqual(first.webView.title, "Isolated agent fixture")
        let second = await call("browser_open_tab")
        XCTAssertTrue(second.text.contains("Opened tab T1"))
        XCTAssertEqual(host.sessions.map(\.agentName), ["Jira", "T1"])
        XCTAssertEqual(window.tabs.activeTabIndex, -1, "Opening a second tab must not steal tab selection")
        // User manually selects T1; browser_tabs must reflect the user's actual active tab.
        window.tabs.activeTabIndex = 1
        let activeList = await call("browser_tabs")
        XCTAssertTrue(activeList.text.contains("T1:") && activeList.text.contains("[active]"))
        XCTAssertFalse(activeList.text.split(separator: "\n").first { $0.contains("Jira:") }?.contains("[active]") == true)
    }

    // Inspecting Jira in the background must keep T1 selected and preserve workspace area and panel visibility.
    @MainActor private func assertBackgroundSnapshotAndStop(_ call: AgentRelay, window: WorkspaceManager, first: BrowserSession) async {
        window.layout.workspaceArea = .work
        window.chrome.showCenter = false
        let snapshot = await call("browser_snapshot", ["tab": "Jira"])
        XCTAssertFalse(snapshot.isError, snapshot.text)
        XCTAssertTrue(snapshot.text.contains("Isolated agent fixture"))
        XCTAssertTrue(snapshot.text.contains("Host routing works"))
        XCTAssertEqual(window.tabs.activeTabIndex, 1, "Background snapshot must not switch the user's active tab")
        XCTAssertEqual(window.layout.workspaceArea, .work)
        XCTAssertFalse(window.chrome.showCenter)
        XCTAssertNotNil(first.agentLastUsed)
        let missing = await call("browser_click", ["tab": "Nowhere"])
        XCTAssertTrue(missing.isError)
        XCTAssertTrue(missing.text.contains("No single browser tab matches"))
        first.agentStopped = true
        let stopped = await call("browser_click", ["tab": "Jira"])
        XCTAssertTrue(stopped.isError)
        XCTAssertTrue(stopped.text.contains("stopped agent control"))
        first.agentStopped = false
        let allowedAgain = await call("browser_snapshot", ["tab": "Jira"])
        XCTAssertFalse(allowedAgain.isError, "Allowing control again must let agent calls resume")
    }

    @MainActor func testRealBrowserHostReusesTabsForProgramPages() async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("browser-pages-" + UUID().uuidString, isDirectory: true)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }
        var listeners: [Int32] = []
        defer { for descriptor in listeners { Darwin.close(descriptor) } }
        let firstURL = try localAddress("first", keeping: &listeners)
        let otherURL = try localAddress("other", keeping: &listeners)
        let thirdURL = try localAddress("third", keeping: &listeners)
        let fourthURL = try localAddress("fourth", keeping: &listeners)
        let note = root.appendingPathComponent("note.md")
        try "fixture".write(to: note, atomically: true, encoding: .utf8)
        let window = WorkspaceManager(prompts: QAPlayerPrompts(), recentFilesURL: root.appendingPathComponent("recent.json"))
        defer { window.composition.close() }
        window.project.fileTree.rootNode = FileNode(url: root, isDirectory: true)
        let browser = window.browser
        browser.openInAppBrowser(firstURL)
        let first = try XCTUnwrap(browser.sessions.first)
        XCTAssertEqual(first.url, firstURL)
        let other = browser.open(otherURL)
        let sameServer = try XCTUnwrap(URL(string: "next", relativeTo: firstURL)?.absoluteURL)
        browser.openInAppBrowser(sameServer)
        XCTAssertEqual(browser.sessions.count, 2)
        XCTAssertEqual(first.url, sameServer)
        XCTAssertEqual(other.url, otherURL)
        XCTAssertEqual(window.tabs.activeTabIndex, 0)
        window.tabs.activeTabIndex = 1
        browser.openInAppBrowser(thirdURL)
        XCTAssertEqual(other.url, thirdURL)
        XCTAssertEqual(window.tabs.activeTabIndex, 1)
        first.isAppPreview = true
        await window.tabs.openTextFile(note)
        browser.openInAppBrowser(fourthURL)
        XCTAssertEqual(first.url, fourthURL)
        XCTAssertEqual(other.url, thirdURL)
        first.isAppPreview = false
        await window.tabs.openTextFile(note)
        browser.openInAppBrowser(otherURL)
        XCTAssertEqual(first.url, otherURL)
        XCTAssertEqual(browser.sessions.count, 2)
        XCTAssertEqual(window.tabs.activeTabIndex, 0)
    }
}
