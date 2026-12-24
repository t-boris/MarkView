import AppKit
import MarkViewCore
import WebKit
import XCTest
@testable import MarkView

/// Exercise the shipping control runner and window registry in the isolated host.
final class ControlToolRunnerTests: XCTestCase {
    @MainActor
    func testRoutesControlRequestsToTheSelectedRealWorkspace() async throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("markview-control-host-" + UUID().uuidString)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let first = WorkspaceManager(prompts: QAPlayerPrompts(), recentFilesURL: folder.appendingPathComponent("first.json"))
        let second = WorkspaceManager(prompts: QAPlayerPrompts(), recentFilesURL: folder.appendingPathComponent("second.json"))
        let firstWindow = NSWindow(contentRect: NSRect(x: -30000, y: -30000, width: 100, height: 100),
                                   styleMask: [.borderless], backing: .buffered, defer: false)
        let secondWindow = NSWindow(contentRect: NSRect(x: -30000, y: -30000, width: 100, height: 100),
                                    styleMask: [.borderless], backing: .buffered, defer: false)
        firstWindow.title = "First test window"
        secondWindow.title = "Second test window"
        first.hostWindow = firstWindow
        second.hostWindow = secondWindow
        let firstID = UUID()
        let secondID = UUID()
        AgentToolServer.register(firstID, AgentToolWindow(workspace: { first }, root: { nil }))
        AgentToolServer.register(secondID, AgentToolWindow(workspace: { second }, root: { nil }))
        defer {
            AgentToolServer.unregister(firstID)
            AgentToolServer.unregister(secondID)
            first.windowWillClose()
            second.windowWillClose()
        }
        let caller = ControlToolRunner.Caller(pids: [], folder: folder.path)
        let list = await ControlToolRunner.run("markview_windows", [:], caller: caller)
        XCTAssertFalse(list.isError)
        XCTAssertTrue(list.text.contains("First test window"))
        XCTAssertTrue(list.text.contains("Second test window"))
        let chosen = try ControlToolRunner.window(["window": secondID.uuidString], caller: caller)
        XCTAssertEqual(chosen.id, secondID)
        XCTAssertTrue((chosen.workspace as AnyObject) === second)
        let ambiguous = await ControlToolRunner.run("markview_agents", [:], caller: caller)
        XCTAssertTrue(ambiguous.isError)
        XCTAssertTrue(ambiguous.text.contains("Several windows"))
        let missing = await ControlToolRunner.run("markview_agents", ["window": "missing-window"], caller: caller)
        XCTAssertTrue(missing.isError)
    }
    /// A closed window leaves the control tools' list when it closes, even while something still holds its workspace (BUG-134):
    /// `markview_windows` no longer shows it, and `markview_open_project` no longer answers that its folder is already open.
    @MainActor
    func testAClosedWindowLeavesTheWindowList() async throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("markview-closed-window-" + UUID().uuidString)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let workspace = WorkspaceManager(prompts: QAPlayerPrompts(), recentFilesURL: folder.appendingPathComponent("recent.json"))
        let window = NSWindow(contentRect: NSRect(x: -30000, y: -30000, width: 100, height: 100),
                              styleMask: [.borderless], backing: .buffered, defer: false)
        window.title = "Closed window " + UUID().uuidString
        workspace.hostWindow = window
        // Opening the folder offers the window to agents (`BrowserHost.register`).
        workspace.openFolder(folder)
        for _ in 0..<500 where workspace.projectFolder == nil || workspace.rootNode == nil {
            try await Task.sleep(nanoseconds: 10_000_000)
        }
        let project = try XCTUnwrap(workspace.projectFolder).path
        let id = workspace.browser.controlID
        defer { AgentToolServer.unregister(id) }
        let caller = ControlToolRunner.Caller(pids: [], folder: folder.path)
        let open = await ControlToolRunner.run("markview_windows", [:], caller: caller)
        XCTAssertTrue(open.text.contains(window.title), open.text)
        let reopenWhileOpen = await ControlToolRunner.run("markview_open_project", ["path": project, "window": id.uuidString], caller: caller)
        XCTAssertTrue(reopenWhileOpen.text.contains("already open"), reopenWhileOpen.text)

        // What closing the window runs (`WindowSessionController`'s willClose handler).
        workspace.windowWillClose()
        let listed = await ControlToolRunner.run("markview_windows", [:], caller: caller)
        XCTAssertFalse(listed.text.contains(window.title), listed.text)
        XCTAssertFalse(AgentToolServer.liveWindows().contains { $0.id == id })
        let reopen = await ControlToolRunner.run("markview_open_project", ["path": project, "window": id.uuidString], caller: caller)
        XCTAssertFalse(reopen.text.contains("already open"), reopen.text)
        withExtendedLifetime((workspace, window)) {}
    }

    func testStaleSocketCleanupKeepsLiveAndUnrelatedFiles() throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("markview-stale-test-" + UUID().uuidString)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let stale = folder.appendingPathComponent("mv-browser-2147483647.sock")
        let token = URL(fileURLWithPath: PrivateSocket.tokenPath(forSocket: stale.path))
        let live = folder.appendingPathComponent("mv-browser-\(ProcessInfo.processInfo.processIdentifier).sock")
        let unrelated = folder.appendingPathComponent("another.sock")
        for file in [stale, token, live, unrelated] { try Data().write(to: file) }
        AgentToolServer.removeStaleSockets(near: live.path)
        XCTAssertFalse(FileManager.default.fileExists(atPath: stale.path))
        XCTAssertFalse(FileManager.default.fileExists(atPath: token.path))
        XCTAssertTrue(FileManager.default.fileExists(atPath: live.path))
        XCTAssertTrue(FileManager.default.fileExists(atPath: unrelated.path))
    }

    /// A send is pasted as it was written (an answer, a follow-up); a task with `work` and a goal get the agent's own request to run
    /// independent work at the same time, and an unknown shape is refused.
    @MainActor
    func testAgentSendAsksForParallelWorkOnlyForATaskOrAGoal() async throws {
        let claude = try XCTUnwrap(CLITool(rawValue: "claude"))
        let parts = try XCTUnwrap(ParallelWork.parts.request(for: claude.provider))
        let items = try XCTUnwrap(ParallelWork.items.request(for: claude.provider))
        XCTAssertEqual(try ControlToolRunner.agentPrompt("yes", goal: false, work: nil, tool: claude), "yes")
        XCTAssertEqual(try ControlToolRunner.agentPrompt("Fix the build", goal: false, work: .parts, tool: claude), "Fix the build " + parts)
        XCTAssertEqual(try ControlToolRunner.agentPrompt("Review a.swift and b.swift", goal: false, work: .items, tool: claude),
                       "Review a.swift and b.swift " + items)
        XCTAssertEqual(try ControlToolRunner.agentPrompt("tests pass", goal: true, work: nil, tool: claude), "/goal tests pass " + parts)
        XCTAssertEqual(try ControlToolRunner.agentPrompt("all fixed", goal: true, work: .items, tool: claude), "/goal all fixed " + items)
        XCTAssertEqual(try ControlToolRunner.agentPrompt("ls", goal: false, work: .parts, tool: nil), "ls", "a shell gets the text as it is")
        XCTAssertThrowsError(try ControlToolRunner.agentPrompt("tests pass", goal: true, work: nil, tool: nil), "a goal needs an agent")
        XCTAssertNil(try ControlToolRunner.parallelWork([:]))
        XCTAssertEqual(try ControlToolRunner.parallelWork(["work": "items"]), .items)
        XCTAssertThrowsError(try ControlToolRunner.parallelWork(["work": "everything"]))
    }
}

// Exercise the real app types, private socket and WebKit without touching user windows or website data.
/// One raw control request without the client's automatic token: what the server answers, nil when it closes silently.
private func rawControlReply(_ path: String, _ request: [String: Any]) -> BrowserAgentTools.Reply? {
    let fd = socket(AF_UNIX, SOCK_STREAM, 0)
    guard fd >= 0, var address = PrivateSocket.address(path), let body = try? JSONSerialization.data(withJSONObject: request) else { return nil }
    defer { close(fd) }
    var timeout = timeval(tv_sec: 5, tv_usec: 0)
    setsockopt(fd, SOL_SOCKET, SO_RCVTIMEO, &timeout, socklen_t(MemoryLayout<timeval>.size))
    let connected = withUnsafePointer(to: &address) { $0.withMemoryRebound(to: sockaddr.self, capacity: 1) { connect(fd, $0, socklen_t(MemoryLayout<sockaddr_un>.size)) } }
    guard connected == 0, BrowserAgentTools.writeAll(fd, body + Data("\n".utf8)),
          let line = BrowserAgentTools.readLine(fd), let object = (try? JSONSerialization.jsonObject(with: line)) as? [String: Any] else { return nil }
    return BrowserAgentTools.Reply(json: object)
}

/// The settings the relay test changes, as they were before it ran.
private struct AgentSettingsSnapshot {
    let restore: () -> Void

    init(claude: CLITool, codex: CLITool) {
        let settings = Settings.standard
        let browserSetting = settings.stored(Setting.openTerminalLinksInApp)
        let claudeSetting = settings.stored(claude.agentToolsKey)
        let codexSetting = settings.stored(codex.agentToolsKey)
        let claudeSel = settings.stored(Setting.mcpServiceSelections(claude.rawValue))
        let codexSel = settings.stored(Setting.mcpServiceSelections(codex.rawValue))
        let claudeMig = settings.stored(Setting.mcpServiceMigrated(claude.rawValue))
        let codexMig = settings.stored(Setting.mcpServiceMigrated(codex.rawValue))
        restore = {
            settings.set(browserSetting, for: Setting.openTerminalLinksInApp)
            settings.set(claudeSetting, for: claude.agentToolsKey)
            settings.set(codexSetting, for: codex.agentToolsKey)
            settings.set(claudeSel, for: Setting.mcpServiceSelections(claude.rawValue))
            settings.set(codexSel, for: Setting.mcpServiceSelections(codex.rawValue))
            settings.set(claudeMig, for: Setting.mcpServiceMigrated(claude.rawValue))
            settings.set(codexMig, for: Setting.mcpServiceMigrated(codex.rawValue))
        }
    }
}

/// Two registered windows with a browser tab each, and a remote endpoint bound to the first one.
@MainActor private struct RelayHarness {
    let root: URL
    let codex: CLITool
    let workspace: WorkspaceManager
    let other: WorkspaceManager
    let session: BrowserSession
    let unrelated: BrowserSession
    let featureStore = FeatureStore()
    let window: NSWindow
    let id = UUID()
    let otherID = UUID()
    private(set) var endpoint: RemoteWorkspace?

    init(root: URL, codex: CLITool) {
        self.root = root
        self.codex = codex
        workspace = WorkspaceManager(prompts: QAPlayerPrompts(), recentFilesURL: root.appendingPathComponent("recent1.json"))
        other = WorkspaceManager(prompts: QAPlayerPrompts(), recentFilesURL: root.appendingPathComponent("recent2.json"))
        workspace.terminals.workspaceRoot = root; other.terminals.workspaceRoot = root
        session = BrowserSession(url: nil, dataStore: .nonPersistent(), prompts: QAPlayerPrompts())
        unrelated = BrowserSession(url: nil, dataStore: .nonPersistent(), prompts: QAPlayerPrompts())
        featureStore.setup(root: root)
        session.agentName = "WorkTab"; unrelated.agentName = "OtherWindow"
        window = NSWindow(contentRect: .init(x: 0, y: 0, width: 480, height: 320), styleMask: [.titled], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.contentView = session.webView
        workspace.hostWindow = window
        session.webView.loadHTMLString("<title>Relay fixture</title><button onclick=\"document.querySelector('p').textContent='clicked'\">Run</button><p>work page</p>", baseURL: URL(string: "http://localhost"))
        AgentToolServer.register(id, Self.registration(workspace, session, root: root, features: featureStore))
        AgentToolServer.register(otherID, Self.registration(other, unrelated, root: root, features: featureStore))
    }

    mutating func connect() async throws {
        let boundWindow = id, root = root, codex = codex
        endpoint = try await RemoteWorkspace(root: root, deviceID: "test-device", browserCall: { name, args in
            await RemoteBrowserRelay.perform(name, arguments: args, window: boundWindow, root: root, agent: codex)
        })
    }

    private static func registration(_ workspace: WorkspaceManager, _ tab: BrowserSession, root: URL, features featureStore: FeatureStore) -> AgentToolWindow {
        let tabs = BrowserAgentTabs(tabs: { [tab] }, active: { tab }, open: { _, _ in tab })
        return .init(workspace: { workspace }, root: { root }, features: { featureStore }, browser: { tool, args in await tabs.run(tool, args) })
    }

    func close() {
        AgentToolServer.unregister(id)
        AgentToolServer.unregister(otherID)
        featureStore.reset()
        session.close()
        unrelated.close()
        workspace.windowWillClose()
        other.windowWillClose()
    }

    func call(_ name: String, _ args: [String: RemoteJSON] = [:]) async -> RemoteJSON {
        await endpoint?.call(id: UUID(), name: name, arguments: .object(args)) ?? .null
    }

    func text(_ reply: RemoteJSON) -> String { reply["content"].array?.first?["text"].string ?? "" }

    func check(_ condition: Bool, _ message: String, file: StaticString = #filePath, line: UInt = #line) {
        XCTAssertTrue(condition, message, file: file, line: line)
    }
}

/// The live control socket with the instance token read from its file.
private struct ControlSocket {
    let path: String
    let token: String
}

final class RemoteBrowserHostTests: XCTestCase {
    @MainActor func testRemoteRelayAndControlSocket() async throws {
        let claude = try XCTUnwrap(CLITool(rawValue: "claude"))
        let codex = try XCTUnwrap(CLITool(rawValue: "codex"))
        let saved = AgentSettingsSnapshot(claude: claude, codex: codex)
        defer { saved.restore() }
        enableAgentTools(for: [claude, codex])
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("mv-browser-" + UUID().uuidString)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }
        var requestedWindow: URL?
        AgentToolServer.setWindowOpener { folder in requestedWindow = folder; return true }
        defer { AgentToolServer.setWindowOpener { _ in false } }
        XCTAssertTrue(AgentToolServer.openWindow(folder: root))
        XCTAssertEqual(requestedWindow, root, "The injected window opener works before any window is registered")
        var relay = RelayHarness(root: root, codex: codex)
        defer { relay.close() }
        try await relay.connect()
        try await checkRemoteBrowsing(relay, claude: claude)
        let control = try checkControlSocketFiles(relay)
        await checkControlSocketAuthentication(relay, control)
        await checkControlSocketWindowBinding(relay, control)
        await checkRevocations(relay)
        await relay.endpoint?.close()
    }

    @MainActor private func enableAgentTools(for tools: [CLITool]) {
        let settings = Settings.standard
        settings.set(true, for: Setting.openTerminalLinksInApp)
        for tool in tools { settings.set(true, for: tool.agentToolsKey) }
        for tool in tools {
            settings.set(true, for: Setting.mcpServiceMigrated(tool.rawValue))
            AgentMCPServices.saveSelections(AgentMCPSelectionRecord(selections: [
                AgentMCPServer.markviewName: true,
                AgentMCPServer.markviewBrowserName: true,
            ]), for: tool)
        }
    }

    @MainActor private func checkRemoteBrowsing(_ relay: RelayHarness, claude: CLITool) async throws {
        let deadline = Date().addingTimeInterval(15)
        while relay.session.webView.title != "Relay fixture", Date() < deadline { try await Task.sleep(nanoseconds: 100_000_000) }
        let tabs = await relay.call("browser_tabs", ["project_folder": .string("/home/wrong-project")])
        relay.check(relay.text(tabs).contains("WorkTab") && !relay.text(tabs).contains("OtherWindow"), "Remote discovery is bound to the connected window even with another window and misleading folder")
        let snapshot = await relay.call("browser_snapshot")
        relay.check(relay.text(snapshot).contains("Relay fixture") && relay.text(snapshot).contains("[e1]"), "Real WKWebView snapshot returns the open page and element refs")
        _ = await relay.call("browser_click", ["tab": .string("WorkTab"), "ref": .string("e1")])
        let clicked = await relay.call("browser_snapshot")
        relay.check(relay.text(clicked).contains("clicked"), "Remote click changes the work page")
        try await checkFieldPreviews(relay)
        try await checkScreenshotAndOmittedArguments(relay, claude: claude)
    }

    @MainActor private func checkFieldPreviews(_ relay: RelayHarness) async throws {
        let question = "[QA-PACKAGE-20261111-212347-UTC] Здравствуйте! Я выбрал пакет „Праздник двух мастеров 20261111-01“. Подскажите, что нужно уточнить перед покупкой?"
        _ = try await relay.session.webView.callAsyncJavaScript("""
            for (const [type, value] of [['textarea', question], ['textarea', 'x'.repeat(4100)], ['password', 'fixture-password-hidden']]) {
              const el = document.createElement(type === 'password' ? 'input' : 'textarea');
              if (type === 'password') el.type = type;
              el.value = value;
              document.body.appendChild(el);
            }
            """, arguments: ["question": question], in: nil, contentWorld: .page)
        let fields = relay.text(await relay.call("browser_snapshot"))
        relay.check(fields.contains(question), "A 146-character QA chat draft is shown completely, not silently shortened to 60 characters")
        relay.check(fields.contains("[value truncated: 4100 characters total]"), "Oversized field previews explicitly say they are truncated")
        relay.check(!fields.contains("fixture-password-hidden"), "Full field previews still never expose password values")
    }

    @MainActor private func checkScreenshotAndOmittedArguments(_ relay: RelayHarness, claude: CLITool) async throws {
        let image = await relay.call("browser_screenshot")
        relay.check(image["content"].array?.contains { isPNGImage($0) } == true, "Real page screenshot returns an MCP PNG image")
        let noArgs = await RemoteBrowserRelay.perform("browser_tabs", arguments: .null, window: relay.id, root: relay.root, agent: claude)
        relay.check(relay.text(noArgs).contains("WorkTab"), "MCP calls with omitted optional arguments work for Claude too")
    }

    private func isPNGImage(_ content: RemoteJSON) -> Bool {
        content["type"].string == "image" && content["mimeType"].string == "image/png" && !(content["data"].string ?? "").isEmpty
    }

    // AR-40: the control socket serves only a caller that holds the instance token. The blocking calls run off the
    // main actor, which the server's tool calls need.
    @MainActor private func checkControlSocketFiles(_ relay: RelayHarness) throws -> ControlSocket {
        guard let controlSocket = AgentToolServer.socketPath else { fatalError("the control socket is not listening") }
        if let socketDirectory = ProcessInfo.processInfo.environment["MARKVIEW_SOCKET_DIR"] {
            XCTAssertEqual((controlSocket as NSString).deletingLastPathComponent, socketDirectory)
        }
        let controlToken = PrivateSocket.readToken(forSocket: controlSocket) ?? ""
        let tokenMode = permissions(atPath: PrivateSocket.tokenPath(forSocket: controlSocket))
        let socketMode = permissions(atPath: controlSocket)
        relay.check(controlToken.count == 64 && tokenMode == 0o600 && socketMode == 0o600, "The control socket and its 256-bit token file are private to this user")
        return ControlSocket(path: controlSocket, token: controlToken)
    }

    /// The POSIX mode of a file, nil when it cannot be read, which fails the privacy check.
    private func permissions(atPath path: String) -> Int? {
        (try? FileManager.default.attributesOfItem(atPath: path)[.posixPermissions] as? NSNumber)?.intValue
    }

    private func tabsRequest(_ relay: RelayHarness) -> [String: Any] {
        ["tool": "browser_tabs", "window": relay.id.uuidString, "arguments": [String: Any]()]
    }

    @MainActor private func checkControlSocketAuthentication(_ relay: RelayHarness, _ control: ControlSocket) async {
        let controlSocket = control.path, controlToken = control.token
        let tabsRequest = tabsRequest(relay)
        let controlReplies = await Task.detached { () -> [BrowserAgentTools.Reply?] in
            [rawControlReply(controlSocket, tabsRequest),
             rawControlReply(controlSocket, tabsRequest.merging(["token": "wrong"]) { $1 }),
             rawControlReply(controlSocket, tabsRequest.merging(["token": ""]) { $1 }),
             rawControlReply(controlSocket, tabsRequest.merging(["token": controlToken]) { $1 })]
        }.value
        relay.check(refusedWithoutRunning(Array(controlReplies.prefix(3))),
                    "A control request without the token, with a wrong one or an empty one is refused and runs no tool")
        relay.check(controlReplies[3]?.isError == false && controlReplies[3]?.text.contains("WorkTab") == true, "A control request with the token is served")
    }

    /// The first reply says authentication failed, every reply is an error and none lists the tabs.
    private func refusedWithoutRunning(_ replies: [BrowserAgentTools.Reply?]) -> Bool {
        replies[0]?.text.contains("authentication failed") == true && replies.allSatisfy { $0?.isError == true }
            && !replies.contains { $0?.text.contains("WorkTab") == true }
    }

    @MainActor private func checkControlSocketWindowBinding(_ relay: RelayHarness, _ control: ControlSocket) async {
        let controlSocket = control.path, controlToken = control.token
        let tabsRequest = tabsRequest(relay)
        let root = relay.root
        let spoofed: [String: Any] = ["tool": "browser_tabs", "token": controlToken, "cwd": root.path,
                                      "folderDeclared": true, "cwdTrusted": true, "pids": [Int(getpid())], "arguments": [String: Any]()]
        let spoofedReply = await Task.detached { rawControlReply(controlSocket, spoofed) }.value
        relay.check(spoofedReply?.isError == true && !(spoofedReply?.text.contains("WorkTab") ?? false),
              "A forged folder and process ancestry cannot select a window")
        let pinned = tabsRequest.merging(["token": controlToken, "cwd": "/outside-the-window"]) { $1 }
        let pinnedReply = await Task.detached { rawControlReply(controlSocket, pinned) }.value
        relay.check(pinnedReply?.isError == false && pinnedReply?.text.contains("WorkTab") == true,
              "A forged outside folder is ignored for a window-bound request")
        await checkLegacyProjectFolder(relay, control)
        let viaClient = await Task.detached { BrowserAgentTools.request(socket: controlSocket, payload: tabsRequest, timeout: 5) }.value
        relay.check(viaClient.text.contains("WorkTab"), "The MCP client finds the token file by itself and is served")
    }

    @MainActor private func checkLegacyProjectFolder(_ relay: RelayHarness, _ control: ControlSocket) async {
        let controlSocket = control.path, controlToken = control.token
        let root = relay.root, id = relay.id
        let legacyMismatch: [String: Any] = ["tool": "markview_list_features", "window": id.uuidString, "token": controlToken,
                                              "arguments": ["project_folder": "/outside-the-window"]]
        let mismatchReply = await Task.detached { rawControlReply(controlSocket, legacyMismatch) }.value
        relay.check(mismatchReply?.isError == true && mismatchReply?.text.contains("Nothing was done") == true,
              "A legacy project folder outside a pinned window is refused before a project tool runs")
        let legacyMatch: [String: Any] = ["tool": "markview_list_features", "window": id.uuidString, "token": controlToken,
                                           "arguments": ["project_folder": root.path]]
        let matchReply = await Task.detached { rawControlReply(controlSocket, legacyMatch) }.value
        relay.check(matchReply?.isError == false && matchReply?.text == "No features yet.",
              "A matching legacy project folder allows the selected project tool")
    }

    @MainActor private func checkRevocations(_ relay: RelayHarness) async {
        relay.session.agentStopped = true
        let stopped = await relay.call("browser_click", ["ref": .string("e1")])
        relay.check(stopped["isError"].bool == true && relay.text(stopped).contains("stopped"), "The user's stopped tab is respected")
        relay.session.agentStopped = false
        await checkAgentOptOut(relay)
        await checkTerminalBrowserOptOut(relay)
        let invalid = await RemoteBrowserRelay.perform("write_file", arguments: .object([:]), window: relay.id, root: relay.root, agent: relay.codex)
        relay.check(invalid["isError"].bool == true, "The browser endpoint refuses project and filesystem tools")
        relay.workspace.terminals.workspaceRoot = relay.root.appendingPathComponent("changed")
        let changed = await relay.call("browser_tabs")
        relay.check(changed["isError"].bool == true, "Changing the connected project revokes browser access")
        relay.workspace.terminals.workspaceRoot = relay.root
        AgentToolServer.unregister(relay.id)
        let closed = await relay.call("browser_tabs")
        relay.check(closed["isError"].bool == true && !relay.text(closed).contains("OtherWindow"), "Closing the window never falls back to another project")
    }

    @MainActor private func checkAgentOptOut(_ relay: RelayHarness) async {
        let codex = relay.codex
        let codexSelKey = Setting.mcpServiceSelections(codex.rawValue)
        let codexMigKey = Setting.mcpServiceMigrated(codex.rawValue)
        let oldCodexSel = Settings.standard.stored(codexSelKey)
        let oldCodexMig = Settings.standard.stored(codexMigKey)
        Settings.standard.set(true, for: codexMigKey)
        AgentMCPServices.saveSelections(AgentMCPSelectionRecord(selections: [BrowserAgentTools.serverName: false]), for: codex)
        let disabled = await relay.call("browser_tabs")
        relay.check(disabled["isError"].bool == true, "Per-agent browser opt-out is respected")
        Settings.standard.set(oldCodexSel, for: codexSelKey)
        Settings.standard.set(oldCodexMig, for: codexMigKey)
    }

    @MainActor private func checkTerminalBrowserOptOut(_ relay: RelayHarness) async {
        Settings.standard.set(false, for: Setting.openTerminalLinksInApp)
        let globalDisabled = await relay.call("browser_tabs")
        relay.check(globalDisabled["isError"].bool == true, "Terminal browser opt-out is respected")
        Settings.standard.set(true, for: Setting.openTerminalLinksInApp)
    }
}
