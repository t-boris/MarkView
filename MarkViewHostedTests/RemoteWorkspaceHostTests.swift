import Darwin
import Foundation
import MarkViewCore
import XCTest
@testable import MarkView

@MainActor private final class PersistentRemoteRecorder: TerminalConnectionObserver {
    var output = ""
    var exited = false
    var state = "not started"
    func connectionDidReceive(_ data: Data) { output += String(decoding: data, as: UTF8.self) }
    func connectionDidExit(_ code: Int32) { exited = true }
    func connectionDidChangeState(_ phase: RemoteConnectionState.Phase, detail: String) { state = "\(phase): \(detail)" }
}

/// The isolation the wrapper supplies to the persistent session test.
private struct PersistentRemoteIsolation {
    let fixturePath: String
    let identifier: UUID
    let relayText: String
    let relay: URL
    let scratch: URL
    let support: URL

    /// Fails the test and returns nil unless every part of the isolation is in place.
    static func resolve() throws -> PersistentRemoteIsolation? {
        let environment = ProcessInfo.processInfo.environment
        guard Bundle.main.bundleIdentifier == "com.markview.tests.apphost", AgentProcesses.count == 0,
              let homePath = environment["MARKVIEW_PERSISTENT_TEST_HOME"],
              environment["CFFIXED_USER_HOME"] == homePath, environment["HOME"] == homePath,
              environment["SHELL"] == "/bin/sh", environment["ZDOTDIR"] == homePath,
              let fixturePath = environment["MARKVIEW_PERSISTENT_TEST_FIXTURE"],
              let idText = environment["MARKVIEW_PERSISTENT_TEST_ID"], let identifier = UUID(uuidString: idText),
              let relayText = environment["MARKVIEW_PERSISTENT_TEST_RELAY"], let relay = URL(string: relayText),
              let port = loopbackPort(relay) else {
            XCTFail("Persistent remote isolation is incomplete")
            return nil
        }
        let home = URL(fileURLWithPath: homePath).resolvingSymlinksInPath()
        let scratch = home.deletingLastPathComponent()
        let fixture = URL(fileURLWithPath: fixturePath).resolvingSymlinksInPath()
        guard isScratchHome(home, scratch: scratch), isOwnedFixture(fixture, scratch: scratch),
              environment["MARKVIEW_SOCKET_DIR"].map({ URL(fileURLWithPath: $0).resolvingSymlinksInPath().path }) == scratch.path,
              Int(try String(contentsOf: scratch.appendingPathComponent("relay.port"), encoding: .ascii)) == port else {
            XCTFail("Persistent remote fixture paths or relay are invalid")
            return nil
        }
        let support = try XCTUnwrap(FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first)
        guard support.resolvingSymlinksInPath().path.hasPrefix(home.path + "/") else {
            XCTFail("Application Support must remain in the temporary home")
            return nil
        }
        return PersistentRemoteIsolation(fixturePath: fixturePath, identifier: identifier, relayText: relayText, relay: relay,
                                         scratch: scratch, support: support)
    }

    private static func loopbackPort(_ relay: URL) -> Int? {
        guard relay.scheme == "http", relay.host == "127.0.0.1", let port = relay.port, (1...65535).contains(port) else { return nil }
        return port
    }

    /// `home` in a `mvpersist-test-` folder under `/tmp`, and the home this process runs with.
    private static func isScratchHome(_ home: URL, scratch: URL) -> Bool {
        let tmp = URL(fileURLWithPath: "/tmp").resolvingSymlinksInPath()
        return home.lastPathComponent == "home" && scratch.lastPathComponent.hasPrefix("mvpersist-test-")
            && scratch.deletingLastPathComponent().path == tmp.path
            && home.path == URL(fileURLWithPath: NSHomeDirectory()).resolvingSymlinksInPath().path
    }

    private static func isOwnedFixture(_ fixture: URL, scratch: URL) -> Bool {
        fixture.path == scratch.appendingPathComponent("fixture/echo.sh").path
            && FileManager.default.isExecutableFile(atPath: fixture.path)
    }
}

/// The provider settings the persistent session test changes, as they were before it.
private struct ProviderSettingsBackup {
    private var restores: [() -> Void] = []

    init(claude: CLITool, codex: CLITool) {
        keep(Setting.cliPath(claude.rawValue))
        keep(Setting.cliPath(codex.rawValue))
        keep(Setting.openTerminalLinksInApp)
        keep(claude.agentToolsKey)
        keep(codex.agentToolsKey)
        keep(Setting.mcpServiceSelections(claude.rawValue))
        keep(Setting.mcpServiceSelections(codex.rawValue))
        keep(Setting.mcpServiceMigrated(claude.rawValue))
        keep(Setting.mcpServiceMigrated(codex.rawValue))
    }

    private mutating func keep<Value>(_ key: SettingsKey<Value>) {
        let settings = Settings.standard
        let old = settings.stored(key)
        restores.append { settings.set(old, for: key) }
    }

    func restore() {
        restores.forEach { $0() }
    }
}

/// The two windows of the persistent session test, registered with the agent tool server.
@MainActor private struct PersistentRemoteWindows {
    let workspaceA: WorkspaceManager
    let workspaceB: WorkspaceManager
    let windowA: UUID, windowB: UUID

    init(a: URL, b: URL, scratch: URL) {
        let workspaceA = WorkspaceManager(prompts: QAPlayerPrompts(), recentFilesURL: scratch.appendingPathComponent("recent-a.json"))
        let workspaceB = WorkspaceManager(prompts: QAPlayerPrompts(), recentFilesURL: scratch.appendingPathComponent("recent-b.json"))
        let windowA = UUID(), windowB = UUID()
        workspaceA.project.fileTree.rootNode = FileNode(url: a, isDirectory: true)
        workspaceB.project.fileTree.rootNode = FileNode(url: b, isDirectory: true)
        AgentToolServer.register(windowA, AgentToolWindow(workspace: { workspaceA }, root: { a }, browser: { _, _ in .init(text: "BROWSER " + windowA.uuidString) }))
        AgentToolServer.register(windowB, AgentToolWindow(workspace: { workspaceB }, root: { b }, browser: { _, _ in .init(text: "BROWSER " + windowB.uuidString) }))
        self.workspaceA = workspaceA
        self.workspaceB = workspaceB
        self.windowA = windowA
        self.windowB = windowB
    }

    func close() {
        AgentToolServer.unregister(windowA); AgentToolServer.unregister(windowB)
        workspaceA.composition.close(); workspaceB.composition.close()
        AgentToolServer.shutdown()
    }
}

/// The wrapper supplies a unique home, local echo executable and owned loopback relay.
final class PersistentRemoteHostTests: XCTestCase {
    @MainActor func testPersistentRemoteSessions() async throws {
        try XCTSkipIf(ProcessInfo.processInfo.environment["MARKVIEW_PERSISTENT_TEST_HOME"] == nil,
                      "Needs its isolated host: tools/tests/persistent-remote-host-tests.sh")
        executionTimeAllowance = 240
        guard let isolation = try PersistentRemoteIsolation.resolve() else { return }
        let (relay, scratch) = (isolation.relay, isolation.scratch)
        let (relayText, identifier) = (isolation.relayText, isolation.identifier)
        let claude = try XCTUnwrap(CLITool(rawValue: "claude"))
        let codex = try XCTUnwrap(CLITool(rawValue: "codex"))
        let saved = ProviderSettingsBackup(claude: claude, codex: codex)
        defer { saved.restore() }
        guard await pointProviders([claude, codex], atFixture: isolation.fixturePath) else { return }
        let suite = "com.markview.persistent-remote-tests." + identifier.uuidString
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite); defaults.synchronize() }
        let relaySettings = await makeRelaySettings(defaults, relay: relayText, identifier: identifier)
        let first = try RemoteInvitation(relay: relay, persistent: true)
        let second = try RemoteInvitation(relay: relay, persistent: true)
        await cycleChannels(first)
        let (a, b) = try makeWorkFolders(in: scratch)
        let windows = PersistentRemoteWindows(a: a, b: b, scratch: scratch)
        defer { windows.close() }
        var readyA = false, readyB = false
        let homeA = RemoteHostController(relaySettings: relaySettings) { phase, _ in if phase == .waiting { readyA = true } }
        let homeB = RemoteHostController(relaySettings: relaySettings) { phase, _ in if phase == .waiting { readyB = true } }
        homeA.start(code: try first.code); homeB.start(code: try second.code)
        defer { homeA.suspend(); homeB.suspend() }
        try await wait("Both home endpoints register") { readyA && readyB }
        let workA = try await RemoteTerminalConnection(invitation: first, root: a, browserWindowID: windows.windowA,
            assistant: RemoteAssistantChoice(provider: claude, model: nil, resume: true))
        let workB = try await RemoteTerminalConnection(invitation: second, root: b, browserWindowID: windows.windowB,
            assistant: RemoteAssistantChoice(provider: codex, model: nil, resume: true))
        let recorderA = PersistentRemoteRecorder(), recorderB = PersistentRemoteRecorder()
        workA.observer = recorderA; workB.observer = recorderB
        workA.start(); workB.start()
        defer { workA.stop(); workB.stop() }
        do {
            try await wait("Both real terminal fixtures start") { recorderA.output.contains("SESSION_STARTED") && recorderB.output.contains("SESSION_STARTED") }
        } catch {
            print("Fixture state: home A=\(homeA.status); home B=\(homeB.status); work A=\(recorderA.state); work B=\(recorderB.state); output bytes=\(recorderA.output.utf8.count),\(recorderB.output.utf8.count); fixture PID file exists=\(FileManager.default.fileExists(atPath: scratch.appendingPathComponent("children.pid").path))")
            throw error
        }
        try await checkStreamsStayIsolated(workA: workA, workB: workB, recorderA: recorderA, recorderB: recorderB)
        try await checkToolBridges(support: isolation.support, windows: windows)
        let initialStarts = recorderA.output.components(separatedBy: "SESSION_STARTED").count
        homeA.suspend()
        let restarted = RemoteHostController(relaySettings: relaySettings)
        restarted.start(code: try first.code)
        defer { restarted.suspend() }
        try await checkRecovery(relay: relay, initialStarts: initialStarts, recorderA: recorderA, recorderB: recorderB)
        try await checkRevocation(of: first, workB: workB, recorderA: recorderA, recorderB: recorderB)
    }

    /// Makes both providers resolve to the isolated echo fixture, with the MarkView services selected.
    @MainActor private func pointProviders(_ tools: [CLITool], atFixture fixturePath: String) async -> Bool {
        let settings = Settings.standard
        for tool in tools { CLIToolLocator.setOverride(fixturePath, for: tool) }
        settings.set(true, for: Setting.openTerminalLinksInApp)
        for tool in tools { settings.set(true, for: tool.agentToolsKey) }
        for tool in tools {
            settings.set(true, for: Setting.mcpServiceMigrated(tool.rawValue))
            AgentMCPServices.saveSelections(AgentMCPSelectionRecord(selections: [
                AgentMCPServer.markviewName: true,
                AgentMCPServer.markviewBrowserName: true,
            ]), for: tool)
        }
        return await resolve(tools, to: fixturePath)
    }

    @MainActor private func resolve(_ tools: [CLITool], to fixturePath: String) async -> Bool {
        for tool in tools {
            guard await CLIToolLocator.resolveThorough(tool) == fixturePath else {
                XCTFail("Both providers must resolve to the isolated echo fixture")
                return false
            }
        }
        return true
    }

    @MainActor private func makeRelaySettings(_ defaults: UserDefaults, relay relayText: String, identifier: UUID) async -> RemoteRelaySettings {
        Settings(defaults).set(relayText, for: Setting.remoteRelayURL)
        let relaySettings = RemoteRelaySettings(defaults: defaults,
            keychain: RemoteRelayKeychain(service: "MarkView persistent remote tests " + identifier.uuidString))
        await relaySettings.finishPendingChanges()
        return relaySettings
    }

    /// Closing a channel while it receives must not leave its receiver waiting.
    @MainActor private func cycleChannels(_ first: RemoteInvitation) async {
        for _ in 0..<50 {
            let channel = RemoteChannel(invitation: first, role: .work)
            let receiver = Task { try? await channel.receive { _ in } }
            await Task.yield()
            await channel.close()
            _ = await receiver.value
        }
    }

    private func makeWorkFolders(in scratch: URL) throws -> (URL, URL) {
        let a = scratch.appendingPathComponent("a", isDirectory: true)
        let b = scratch.appendingPathComponent("b", isDirectory: true)
        for (folder, text) in [(a, "WORK A"), (b, "WORK B")] {
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            try Data(text.utf8).write(to: folder.appendingPathComponent("identity.txt"))
        }
        return (a, b)
    }

    @MainActor private func wait(_ message: String, seconds: Double = 30, _ predicate: () -> Bool) async throws {
        let deadline = Date().addingTimeInterval(seconds)
        while !predicate(), Date() < deadline { try await Task.sleep(nanoseconds: 50_000_000) }
        guard predicate() else { XCTFail(message); throw RemoteFailure.invalid(message) }
    }

    @MainActor private func checkStreamsStayIsolated(workA: RemoteTerminalConnection, workB: RemoteTerminalConnection,
                                                     recorderA: PersistentRemoteRecorder, recorderB: PersistentRemoteRecorder) async throws {
        workA.write("ECHO_A\n"); workB.write("ECHO_B\n")
        try await wait("Terminal streams stay isolated") {
            recorderA.output.contains("ECHO_A") && recorderB.output.contains("ECHO_B") && !recorderA.output.contains("ECHO_B")
        }
    }

    /// Each session's MCP bridge reads its own workspace and reaches its own window's browser.
    @MainActor private func checkToolBridges(support: URL, windows: PersistentRemoteWindows) async throws {
        let (windowA, windowB) = (windows.windowA, windows.windowB)
        let workspaces = support.appendingPathComponent("MarkView/RemoteWorkspaces", isDirectory: true)
        let folders = try FileManager.default.contentsOfDirectory(at: workspaces, includingPropertiesForKeys: nil)
        var identities: Set<String> = [], browsers: Set<String> = []
        for folder in folders {
            guard let data = try? Data(contentsOf: folder.appendingPathComponent("mcp.json")),
                  let config = try? JSONDecoder().decode(RemoteJSON.self, from: data),
                  let socket = config["mcpServers"][RemoteWorkspaceTools.serverName]["args"].array?.last?.string else { continue }
            let file = await Task.detached { RemoteUnixRPC.call(socket: socket, id: UUID(), name: "read_file", arguments: .object(["path": .string("identity.txt")])) }.value
            let browser = await Task.detached { RemoteUnixRPC.call(socket: socket, id: UUID(), name: "browser_tabs", arguments: .object([:])) }.value
            identities.insert(file["content"].array?.first?["text"].string ?? "")
            browsers.insert(browser["content"].array?.first?["text"].string ?? "")
        }
        XCTAssertTrue(identities.contains { $0.contains("WORK A") } && identities.contains { $0.contains("WORK B") })
        XCTAssertEqual(browsers, Set(["BROWSER " + windowA.uuidString, "BROWSER " + windowB.uuidString]))
    }

    @MainActor private func checkRecovery(relay: URL, initialStarts: Int, recorderA: PersistentRemoteRecorder,
                                          recorderB: PersistentRemoteRecorder) async throws {
        try await wait("Restart restores the saved pairing") { recorderA.output.components(separatedBy: "SESSION_STARTED").count > initialStarts }
        var outage = URLRequest(url: relay.appendingPathComponent("test/outage")); outage.httpMethod = "POST"
        _ = try await URLSession.shared.data(for: outage)
        let beforeA = recorderA.output.components(separatedBy: "SESSION_STARTED").count
        let beforeB = recorderB.output.components(separatedBy: "SESSION_STARTED").count
        try await wait("Both sessions recover after an outage", seconds: 45) {
            recorderA.output.components(separatedBy: "SESSION_STARTED").count > beforeA && recorderB.output.components(separatedBy: "SESSION_STARTED").count > beforeB
        }
    }

    @MainActor private func checkRevocation(of first: RemoteInvitation, workB: RemoteTerminalConnection,
                                            recorderA: PersistentRemoteRecorder, recorderB: PersistentRemoteRecorder) async throws {
        let revoker = RemoteChannel(invitation: first, role: .work)
        try await revoker.revokeAccess()
        try await wait("Revocation ends the first session") { recorderA.exited }
        workB.write("STILL_CONNECTED\n")
        try await wait("The other session remains connected") { recorderB.output.contains("STILL_CONNECTED") }
    }
}

/// Exercises the work-computer endpoint and its private Unix bridge in an isolated test host.
final class RemoteWorkspaceHostTests: XCTestCase {
    static func check(_ condition: Bool, _ message: String) { XCTAssertTrue(condition, message) }
    static func text(_ value: RemoteJSON) -> String { value["content"].array?.first?["text"].string ?? "" }
    static func session(_ result: RemoteJSON) -> String? {
        let text = text(result)
        return text.components(separatedBy: "session_id: ").dropFirst().first?.trimmingCharacters(in: .whitespacesAndNewlines)
    }
    /// What the bridge at `path` answers to one raw request line; nil when it closes the connection without a reply.
    static func rawBridgeReply(_ path: String, line: Data) -> Data? {
        let fd = socket(AF_UNIX, SOCK_STREAM, 0)
        guard fd >= 0, var address = PrivateSocket.address(path) else { return nil }
        defer { close(fd) }
        var timeout = timeval(tv_sec: 3, tv_usec: 0)
        setsockopt(fd, SOL_SOCKET, SO_RCVTIMEO, &timeout, socklen_t(MemoryLayout<timeval>.size))
        let connected = withUnsafePointer(to: &address) { $0.withMemoryRebound(to: sockaddr.self, capacity: 1) { connect(fd, $0, socklen_t(MemoryLayout<sockaddr_un>.size)) } }
        guard connected == 0, RemoteUnixRPC.write(fd, line + Data([10])) else { return nil }
        return RemoteUnixRPC.readLine(fd)
    }
    final class Counter: @unchecked Sendable {
        private let lock = NSLock()
        private var value = 0
        func increment() { lock.lock(); value += 1; lock.unlock() }
        var count: Int { lock.lock(); defer { lock.unlock() }; return value }
    }
    static func expectFailure(_ message: String, _ body: () throws -> Void) {
        XCTAssertThrowsError(try body(), message)
    }

    func testRemoteWorkspace() async throws {
        executionTimeAllowance = 180
        guard Bundle.main.bundleIdentifier == "com.markview.tests.apphost", AgentProcesses.count == 0 else {
            XCTFail("The remote workspace test requires an isolated host with no registered child processes")
            return
        }
        let fixture = FileManager.default.temporaryDirectory.appendingPathComponent("mv-remote-tests-" + UUID().uuidString)
        try FileManager.default.createDirectory(at: fixture, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: fixture) }
        let (workRoot, homeRoot) = try makeRoots(in: fixture)
        let invitation = try checkInvitations()
        try checkFraming(invitation)

        let workspace = try await RemoteWorkspace(root: workRoot, deviceID: UUID().uuidString)
        let endpoint = WorkEndpoint(workspace: workspace)
        try await checkFileAccess(endpoint, workRoot: workRoot)
        try await checkResultCache(endpoint, workRoot: workRoot)
        try await checkCommands(endpoint, workRoot: workRoot, homeRoot: homeRoot)
        await checkCommandInput(endpoint)

        let browser = BrowserFixture()
        try await checkBrowserCalls(browser, endpoint: endpoint, workRoot: workRoot)
        checkToolListing()
        try await checkWorkspaceDescription(workspace)
        try checkProviderConfigurations(context: await workspace.describe(), fixture: fixture)
        guard await checkAppTerminationStopsCommands(endpoint) else { return }
        print("Remote workspace core checks passed.")
        if ProcessInfo.processInfo.environment["MARKVIEW_REMOTE_CORE_ONLY"] != "1" {
            try await checkUnixBridge(workspace, browser: browser)
        } else { print("Unix bridge integration not run (--core-only).") }
        await workspace.close()
        let closed = await endpoint.call("exec_command", ["cmd": .string("touch must-not-run")])
        Self.check(closed["isError"].bool == true && !FileManager.default.fileExists(atPath: workRoot.appendingPathComponent("must-not-run").path), "Disconnected workspaces must refuse commands.")
        print("Remote workspace checks passed.")
    }
}
