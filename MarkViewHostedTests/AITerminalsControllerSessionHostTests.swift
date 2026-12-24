import Foundation
import AppKit
import Darwin
import MarkViewCore
import XCTest
@testable import MarkView

extension EditorHostTests {
    @MainActor func testRealRemoteAITerminalStaysOutOfLocalSavedProfiles() async throws {
        let root = URL(fileURLWithPath: "/tmp", isDirectory: true).appendingPathComponent("mv-remote-" + UUID().uuidString, isDirectory: true)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let settings = Settings.standard
        let savedKey = savedTerminalsKey(for: root)
        let oldSaved = settings.stored(savedKey)
        let codex = try XCTUnwrap(CLITool(rawValue: "codex"))
        let restoreTools = overrideMCPTools(false, for: [codex])
        let oldDeviceID = settings.stored(Setting.remoteDeviceID)
        let environment = SavedEnvironment(["MARKVIEW_SOCKET_DIR"])
        settings.set(nil, for: savedKey)
        setenv("MARKVIEW_SOCKET_DIR", root.path, 1)
        defer {
            settings.set(oldSaved, for: savedKey)
            restoreTools()
            settings.set(oldDeviceID, for: Setting.remoteDeviceID)
            environment.restore()
        }
        let window = WorkspaceManager(prompts: QAPlayerPrompts(), recentFilesURL: root.appendingPathComponent("recent.json"))
        defer { closeTerminalTestWindow(window, socketRoot: root) }
        window.project.fileTree.rootNode = FileNode(url: root, isDirectory: true)
        let terminals = window.terminals
        terminals.workspaceRoot = root
        let local = try XCTUnwrap(terminals.openAITerminal(TerminalProfile(codex)))
        let server = try BrowserFixtureServer()
        let relay = try XCTUnwrap(URL(string: "http://127.0.0.1:\(server.port)"))
        let invitation = try RemoteInvitation(relay: relay, persistent: true)
        let connectionID = UUID()
        try await assertRemoteTerminalIsNotSaved(terminals, invitation: invitation, local: local, root: root)
        try await assertRefusedConnectionsChangeNothing(terminals, invitation: invitation, local: local, root: root)
        withExtendedLifetime(server) {}
    }

    @MainActor private func assertRemoteTerminalIsNotSaved(_ terminals: AITerminalsController, invitation: RemoteInvitation,
                                                           local: TerminalSession, root: URL) async throws {
        let settings = Settings.standard
        let savedKey = savedTerminalsKey(for: root)
        let codex = try XCTUnwrap(CLITool(rawValue: "codex"))
        let connectionID = UUID()
        let remote = try await terminals.openRemoteAITerminal(code: invitation.code, provider: codex, model: nil, resume: true,
                                                               savedConnectionID: connectionID)
        XCTAssertTrue(remote.isRemote)
        XCTAssertFalse(remote.isRunning, "The fixture must not connect to a relay")
        XCTAssertEqual(remote.title, "Home · Codex")
        XCTAssertTrue(terminals.shown === remote)
        terminals.switchModel(of: remote, to: "fixture-model")
        XCTAssertNil(remote.model)
        XCTAssertFalse(remote.isRunning)
        XCTAssertEqual(settings.stored(savedKey)?["profiles"] as? [String], ["codex"])
        remote.start()
        for _ in 0..<500 where RemoteConnectionsStore.shared.state(connectionID).phase == .offline {
            try await Task.sleep(nanoseconds: 10_000_000)
        }
        XCTAssertNotEqual(RemoteConnectionsStore.shared.state(connectionID).phase, .offline)
        terminals.closeAITerminal(remote.id)
        XCTAssertEqual(RemoteConnectionsStore.shared.state(connectionID).phase, .offline)
        XCTAssertTrue(terminals.shown === local)
    }

    @MainActor private func assertRefusedConnectionsChangeNothing(_ terminals: AITerminalsController, invitation: RemoteInvitation,
                                                                  local: TerminalSession, root: URL) async throws {
        let settings = Settings.standard
        let savedKey = savedTerminalsKey(for: root)
        let codex = try XCTUnwrap(CLITool(rawValue: "codex"))
        do {
            _ = try await terminals.openRemoteAITerminal(code: "invalid", provider: codex, model: nil, resume: false)
            XCTFail("An invalid invitation must be refused")
        } catch {
            XCTAssertEqual(terminals.sessions.count, 1)
            XCTAssertTrue(terminals.sessions.first === local)
        }
        let otherRoot = root.appendingPathComponent("other", isDirectory: true)
        try FileManager.default.createDirectory(at: otherRoot, withIntermediateDirectories: true)
        var refusedConnection: RemoteTerminalConnection?
        RemoteTerminalConnection.testOnInitialized = { connection in
            refusedConnection = connection
            terminals.workspaceRoot = otherRoot
        }
        defer { RemoteTerminalConnection.testOnInitialized = nil }
        do {
            _ = try await terminals.openRemoteAITerminal(code: invitation.code, provider: codex, model: nil, resume: false)
            XCTFail("A connection for the old project must be refused")
        } catch {
            XCTAssertEqual(terminals.sessions.count, 1)
            XCTAssertTrue(terminals.sessions.first === local)
            XCTAssertTrue(refusedConnection?.testIsStopped == true)
            XCTAssertEqual(settings.stored(savedKey)?["profiles"] as? [String], ["codex"])
        }
    }

    @MainActor func testRealAITerminalPolicyPromptAndRestart() async throws {
        let root = URL(fileURLWithPath: "/tmp", isDirectory: true).appendingPathComponent("mv-policy-" + UUID().uuidString, isDirectory: true)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let shell = try fixtureShell(in: root, source: """
        #!/bin/sh
        printf 'fixture ready\\n'
        while IFS= read -r line; do
          printf 'MCP server was blocked by policy: "markview-browser"\\n'
        done
        """)
        let settings = Settings.standard
        let savedKey = savedTerminalsKey(for: root)
        let oldSaved = settings.stored(savedKey)
        let copilot = try XCTUnwrap(CLITool(rawValue: "copilot"))
        let restoreTools = overrideMCPTools(true, for: [copilot])
        let copilotSettingsURL = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent(".copilot/settings.json")
        let oldCopilotSettingsData = try? Data(contentsOf: copilotSettingsURL)
        let environment = SavedEnvironment(["SHELL", "MARKVIEW_SOCKET_DIR"])
        setenv("SHELL", shell.path, 1)
        setenv("MARKVIEW_SOCKET_DIR", root.path, 1)
        defer {
            settings.set(oldSaved, for: savedKey)
            restoreTools()
            restoreFile(at: copilotSettingsURL, to: oldCopilotSettingsData)
            environment.restore()
        }
        let prompts = TerminalPolicyPrompts()
        prompts.answers = [1, nil, 0]
        let window = WorkspaceManager(prompts: prompts, recentFilesURL: root.appendingPathComponent("recent.json"))
        defer { closeTerminalTestWindow(window, socketRoot: root) }
        window.project.fileTree.rootNode = FileNode(url: root, isDirectory: true)
        let terminal = try XCTUnwrap(window.terminals.openAITerminal(TerminalProfile(copilot)))
        terminal.start()
        let originalPID = terminal.shellPID
        XCTAssertGreaterThan(originalPID, 0)
        try await assertPolicyBlockAsksAndRestartsOnce(terminal, prompts: prompts, originalPID: originalPID)
    }

    private func restoreFile(at url: URL, to data: Data?) {
        if let data {
            try? AtomicFile.write(data, to: url)
        } else {
            try? FileManager.default.removeItem(at: url)
        }
    }

    @MainActor private func assertPolicyBlockAsksAndRestartsOnce(_ terminal: TerminalSession, prompts: TerminalPolicyPrompts,
                                                                originalPID: pid_t) async throws {
        let copilot = try XCTUnwrap(CLITool(rawValue: "copilot"))
        for _ in 0..<500 where prompts.asked.count < 1 { try await Task.sleep(nanoseconds: 10_000_000) }
        XCTAssertEqual(prompts.asked.count, 1)
        XCTAssertEqual(prompts.asked.first?.buttons, ["Restart Copilot Without It", "Later"])
        XCTAssertTrue(prompts.asked.first?.detail.contains("markview-browser") == true)
        XCTAssertFalse(copilot.isMCPServiceEnabled(BrowserAgentTools.serverName))
        XCTAssertTrue(copilot.isMCPServiceEnabled(ProjectAgentTools.serverName), "Policy block on markview-browser must keep markview enabled")
        XCTAssertEqual(terminal.shellPID, originalPID, "Later must leave the terminal running")
        try AgentMCPServices.setEnabled(true, service: BrowserAgentTools.serverName, for: copilot)
        terminal.write("again\r")
        for _ in 0..<500 where prompts.asked.count < 2 { try await Task.sleep(nanoseconds: 10_000_000) }
        XCTAssertEqual(prompts.asked.count, 2)
        XCTAssertEqual(terminal.shellPID, originalPID, "No answer must leave the terminal running")
        try AgentMCPServices.setEnabled(true, service: BrowserAgentTools.serverName, for: copilot)
        terminal.write("again\r")
        for _ in 0..<500 where prompts.asked.count < 3 { try await Task.sleep(nanoseconds: 10_000_000) }
        XCTAssertEqual(prompts.asked.count, 3)
        XCTAssertNotEqual(terminal.shellPID, originalPID)
        XCTAssertTrue(terminal.startupCommand?.contains("--continue") == true)
        XCTAssertTrue(terminal.startupCommand?.contains("--additional-mcp-config") == true)
        XCTAssertTrue(terminal.startupCommand?.contains("--mcp-project") == true)
        XCTAssertFalse(terminal.startupCommand?.contains("markview-browser") == true)
        let restartedPID = terminal.shellPID
        XCTAssertGreaterThan(restartedPID, 0)
        if let reap = terminal.terminate() { await reap.value }
        for _ in 0..<500 where kill(originalPID, 0) == 0 { try await Task.sleep(nanoseconds: 10_000_000) }
        XCTAssertEqual(kill(originalPID, 0), -1)
        XCTAssertEqual(kill(restartedPID, 0), -1)
    }

    @MainActor func testRealAITerminalLiveModelChanges() async throws {
        let root = URL(fileURLWithPath: "/tmp", isDirectory: true).appendingPathComponent("mv-model-" + UUID().uuidString, isDirectory: true)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let shell = try fixtureShell(in: root, source: """
        #!/bin/sh
        printf 'fixture ready\\n'
        IFS= read -r line || exit 1
        printf 'started' > started.txt
        IFS= read -r line || exit 1
        printf '%s' "$line" > model-command.txt
        while IFS= read -r line; do :; done
        """)
        let settings = Settings.standard
        let savedKey = savedTerminalsKey(for: root)
        let oldSaved = settings.stored(savedKey)
        let claude = try XCTUnwrap(CLITool(rawValue: "claude"))
        let restoreTools = overrideMCPTools(false, for: [claude])
        let modelKey = Setting.cliModel(claude.rawValue)
        let oldModel = settings.stored(modelKey)
        let environment = SavedEnvironment(["SHELL", "MARKVIEW_SOCKET_DIR"])
        settings.set("", for: modelKey)
        setenv("SHELL", shell.path, 1)
        setenv("MARKVIEW_SOCKET_DIR", root.path, 1)
        defer {
            settings.set(oldSaved, for: savedKey)
            restoreTools()
            settings.set(oldModel, for: modelKey)
            environment.restore()
        }
        let window = WorkspaceManager(prompts: QAPlayerPrompts(), recentFilesURL: root.appendingPathComponent("recent.json"))
        defer { closeTerminalTestWindow(window, socketRoot: root) }
        window.project.fileTree.rootNode = FileNode(url: root, isDirectory: true)
        let terminals = window.terminals
        let terminal = try XCTUnwrap(terminals.openAITerminal(TerminalProfile(claude)))
        XCTAssertNil(terminal.model)
        terminal.start()
        let pid = terminal.shellPID
        XCTAssertGreaterThan(pid, 0)
        let started = root.appendingPathComponent("started.txt")
        try await waitForTerminalFile(started)
        XCTAssertTrue(FileManager.default.fileExists(atPath: started.path))
        try await assertLiveReportsRenameTheTerminal(terminal, in: terminals, root: root)
        try await assertCodexTabFollowsItsLog(in: terminals, started: started)
    }

    @MainActor private func assertLiveReportsRenameTheTerminal(_ terminal: TerminalSession, in terminals: AITerminalsController,
                                                               root: URL) async throws {
        let settings = Settings.standard
        let claude = try XCTUnwrap(CLITool(rawValue: "claude"))
        let modelKey = Setting.cliModel(claude.rawValue)
        let pid = terminal.shellPID
        terminals.liveModelReported("opus", terminalID: terminal.id)
        XCTAssertEqual(terminal.observedModel, "opus")
        XCTAssertNil(terminal.model, "The first report names the CLI default, not a model choice")
        terminals.liveModelReported("sonnet", terminalID: terminal.id)
        XCTAssertEqual(terminal.model, "sonnet")
        XCTAssertTrue(terminal.title.contains("sonnet"))
        XCTAssertEqual(settings.value(modelKey), "sonnet")
        for _ in 0..<500 where terminal.printed(within: 3) { try await Task.sleep(nanoseconds: 10_000_000) }
        XCTAssertFalse(terminals.assistantIsBusy)
        terminals.switchModel(of: terminal, to: "opus")
        XCTAssertEqual(terminal.pendingModelPick, "opus")
        let commandFile = root.appendingPathComponent("model-command.txt")
        try await waitForTerminalFile(commandFile)
        let command = try String(contentsOf: commandFile, encoding: .utf8)
        XCTAssertTrue(command.contains("/model opus"))
        terminals.liveModelReported("opus", terminalID: terminal.id)
        XCTAssertNil(terminal.pendingModelPick)
        XCTAssertEqual(terminal.model, "opus")
        XCTAssertEqual(settings.value(modelKey), "opus")
        if let reap = terminal.terminate() { await reap.value }
        XCTAssertEqual(kill(pid, 0), -1)
        terminals.liveModelReported("haiku", terminalID: terminal.id)
        XCTAssertEqual(terminal.model, "opus", "Reports for a stopped terminal are ignored")
    }

    // Every assistant's tab follows the model its own log names, not only one MarkView can switch live: a Codex step's
    // terminal starts with the step's model, and `/model` inside the session renames the tab.
    @MainActor private func assertCodexTabFollowsItsLog(in terminals: AITerminalsController, started: URL) async throws {
        let settings = Settings.standard
        let codex = try XCTUnwrap(CLITool(rawValue: "codex"))
        let restoreCodexTools = overrideMCPTools(false, for: [codex])
        let codexKey = Setting.cliModel(codex.rawValue)
        let oldCodexModel = settings.stored(codexKey)
        defer {
            restoreCodexTools()
            settings.set(oldCodexModel, for: codexKey)
        }
        try FileManager.default.removeItem(at: started)
        let step = try XCTUnwrap(terminals.openAITerminal(TerminalProfile(codex), model: "gpt-start"))
        XCTAssertEqual(step.title, "Codex · gpt-start")
        step.start()
        let stepPID = step.shellPID
        try await waitForTerminalFile(started)
        XCTAssertTrue(FileManager.default.fileExists(atPath: started.path))
        terminals.liveModelReported("gpt-start", terminalID: step.id)
        XCTAssertEqual(step.title, "Codex · gpt-start")
        terminals.liveModelReported("gpt-switched", terminalID: step.id)
        XCTAssertEqual(step.model, "gpt-switched")
        XCTAssertEqual(step.title, "Codex · gpt-switched")
        XCTAssertEqual(settings.value(codexKey), "gpt-switched")
        if let reap = step.terminate() { await reap.value }
        XCTAssertEqual(kill(stepPID, 0), -1)
    }

    /// Closing a window with an assistant at work in its AI panel asks first (BUG-137): "Keep working" keeps the window and the
    /// assistant, "Stop agents and close" lets it close, and the close ends every terminal of the window, the assistant's process
    /// included. A window with only a shell closes without a question.
    @MainActor func testClosingAWindowAsksBeforeStoppingItsAgents() async throws {
        let root = URL(fileURLWithPath: "/tmp", isDirectory: true).appendingPathComponent("mv-close-" + UUID().uuidString, isDirectory: true)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let settings = Settings.standard
        let claude = try XCTUnwrap(CLITool(rawValue: "claude"))
        let pathKey = Setting.cliPath(claude.rawValue)
        let savedKey = savedTerminalsKey(for: root)
        let oldPath = settings.stored(pathKey), oldSaved = settings.stored(savedKey)
        let restoreTools = overrideMCPTools(false, for: [claude])
        let environment = SavedEnvironment(["MARKVIEW_SOCKET_DIR"])
        setenv("MARKVIEW_SOCKET_DIR", root.path, 1)
        defer {
            settings.set(oldPath, for: pathKey)
            settings.set(oldSaved, for: savedKey)
            restoreTools()
            environment.restore()
        }
        // A stand-in for the assistant: past its update step it writes its process id and waits, as an agent at work does.
        let pidFile = root.appendingPathComponent("agent.pid")
        let fake = root.appendingPathComponent("claude")
        try ("#!/bin/sh\n[ \"$1\" = update ] && exit 0\necho $$ > '" + pidFile.path + "'\nexec sleep 300\n")
            .write(to: fake, atomically: true, encoding: .utf8)
        try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: fake.path)
        settings.set(fake.path, for: pathKey)

        let prompts = TerminalPolicyPrompts()
        let window = WorkspaceManager(prompts: prompts, recentFilesURL: root.appendingPathComponent("recent.json"))
        defer { closeTerminalTestWindow(window, socketRoot: root) }
        window.project.fileTree.rootNode = FileNode(url: root, isDirectory: true)
        let host = NSWindow(contentRect: NSRect(x: -20000, y: -20000, width: 300, height: 200),
                            styleMask: [.titled], backing: .buffered, defer: false)
        host.isReleasedWhenClosed = false
        let delegate = WindowCloseDelegate(previous: nil, workspace: window)
        let shell = try await assertShellAloneClosesWithTheWindow(window, delegate: delegate, host: host, prompts: prompts)
        let agent = try XCTUnwrap(window.terminals.openAITerminal(TerminalProfile(claude)))
        agent.start()
        let pid = try await standInProcessID(writtenTo: pidFile)
        XCTAssertGreaterThan(pid, 0, "the stand-in assistant started")
        prompts.answers = [0]
        XCTAssertFalse(delegate.windowShouldClose(host), "Keep working keeps the window")
        XCTAssertEqual(prompts.asked.last?.title, "Stop the running agents and close this window?")
        XCTAssertEqual(prompts.asked.last?.detail, agent.title)
        XCTAssertEqual(prompts.asked.last?.buttons, ["Keep working", "Stop agents and close"])
        XCTAssertEqual(kill(pid, 0), 0, "the assistant keeps working")
        prompts.answers = [1]
        XCTAssertTrue(delegate.windowShouldClose(host))

        try await assertClosingEndsEveryTerminal(of: window, agent: (agent, pid), shell: shell, savedKey: savedKey)
        withExtendedLifetime(host) {}
    }

    @MainActor private func assertShellAloneClosesWithTheWindow(_ window: WorkspaceManager, delegate: WindowCloseDelegate, host: NSWindow,
                                                                prompts: TerminalPolicyPrompts) async throws -> TerminalSession {
        let shell = try XCTUnwrap(window.terminals.openAITerminal(.shell))
        shell.start()
        for _ in 0..<500 where !shell.isRunning { try await Task.sleep(nanoseconds: 10_000_000) }
        XCTAssertTrue(shell.isRunning)
        XCTAssertTrue(delegate.windowShouldClose(host), "a shell alone closes with the window")
        XCTAssertTrue(prompts.asked.isEmpty)
        return shell
    }

    /// The process id the stand-in assistant wrote; 0 when it never did.
    @MainActor private func standInProcessID(writtenTo pidFile: URL) async throws -> pid_t {
        var pid: pid_t = 0
        for _ in 0..<1500 where pid == 0 {
            pid = (try? String(contentsOf: pidFile, encoding: .utf8)).flatMap { pid_t($0.trimmingCharacters(in: .whitespacesAndNewlines)) } ?? 0
            if pid == 0 { try await Task.sleep(nanoseconds: 10_000_000) }
        }
        return pid
    }

    @MainActor private func assertClosingEndsEveryTerminal(of window: WorkspaceManager, agent: (session: TerminalSession, pid: pid_t),
                                                           shell: TerminalSession, savedKey: SettingsKey<[String: Any]>) async throws {
        let settings = Settings.standard
        let pid = agent.pid
        // What the window's close runs once it may close (`WindowSessionController`'s willClose handler).
        window.windowWillClose()
        XCTAssertTrue(window.terminals.sessions.isEmpty)
        XCTAssertFalse(agent.session.isRunning)
        XCTAssertFalse(shell.isRunning)
        for _ in 0..<1000 where kill(pid, 0) == 0 { try await Task.sleep(nanoseconds: 10_000_000) }
        XCTAssertNotEqual(kill(pid, 0), 0, "the assistant's process ended with the window")
        XCTAssertEqual(settings.stored(savedKey)?["profiles"] as? [String], ["shell", "claude"],
                       "the folder's AI terminals come back when it opens again")
    }
}
