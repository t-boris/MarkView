import Foundation
import AppKit
import Darwin
import MarkViewCore
import XCTest
@testable import MarkView

@MainActor
private final class TerminalPolicyPrompts: UserPrompts {
    var answers: [Int?] = []
    private(set) var asked: [UserPrompt] = []
    func ask(_ prompt: UserPrompt) -> Int? {
        asked.append(prompt)
        return answers.isEmpty ? nil : answers.removeFirst()
    }
}



extension EditorHostTests {
    private func overrideMCPTools(_ enabled: Bool, for tools: [CLITool]) -> () -> Void {
        let settings = Settings.standard
        let saved: [(CLITool, Bool?, Data?, Bool?)] = tools.map { tool in
            (tool,
             settings.stored(tool.agentToolsKey),
             settings.stored(Setting.mcpServiceSelections(tool.rawValue)),
             settings.stored(Setting.mcpServiceMigrated(tool.rawValue)))
        }
        for tool in tools {
            settings.set(enabled, for: tool.agentToolsKey)
            settings.set(true, for: Setting.mcpServiceMigrated(tool.rawValue))
            AgentMCPServices.saveSelections(AgentMCPSelectionRecord(selections: [
                AgentMCPServer.markviewName: enabled,
                AgentMCPServer.markviewBrowserName: enabled,
            ]), for: tool)
        }
        return {
            for (tool, oldLegacy, oldSel, oldMig) in saved {
                settings.set(oldLegacy, for: tool.agentToolsKey)
                settings.set(oldSel, for: Setting.mcpServiceSelections(tool.rawValue))
                settings.set(oldMig, for: Setting.mcpServiceMigrated(tool.rawValue))
            }
        }
    }

    @MainActor func testRealAITerminalsLifecycleAndPersistence() throws {
        let root = URL(fileURLWithPath: "/tmp", isDirectory: true).appendingPathComponent("mv-ai-" + UUID().uuidString, isDirectory: true)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let settings = Settings.standard
        let savedKey = Setting.aiTerminals(folder: String(ContentHash.of(root.standardizedFileURL.path).prefix(12)))
        let oldSaved = settings.stored(savedKey)
        let claude = try XCTUnwrap(CLITool(rawValue: "claude"))
        let codex = try XCTUnwrap(CLITool(rawValue: "codex"))
        let restoreTools = overrideMCPTools(true, for: [claude, codex])
        let oldBackend = settings.stored(Setting.aiBackend)
        let oldSocketDirectory = getenv("MARKVIEW_SOCKET_DIR").map { String(cString: $0) }
        settings.set(nil, for: savedKey)
        setenv("MARKVIEW_SOCKET_DIR", root.path, 1)
        defer {
            settings.set(oldSaved, for: savedKey)
            restoreTools()
            settings.set(oldBackend, for: Setting.aiBackend)
            if let oldSocketDirectory { setenv("MARKVIEW_SOCKET_DIR", oldSocketDirectory, 1) }
            else { unsetenv("MARKVIEW_SOCKET_DIR") }
        }
        let window = WorkspaceManager(prompts: QAPlayerPrompts(), recentFilesURL: root.appendingPathComponent("recent.json"))
        let other = WorkspaceManager(prompts: QAPlayerPrompts(), recentFilesURL: root.appendingPathComponent("other.json"))
        defer {
            AgentToolServer.unregister(window.browser.controlID)
            AgentToolServer.unregister(other.browser.controlID)
            window.composition.close()
            other.composition.close()
            if AgentToolServer.socketPath?.hasPrefix(root.path + "/") == true { AgentToolServer.shutdown() }
        }
        let terminals = window.terminals
        XCTAssertTrue(terminals.activity.provider === terminals)
        XCTAssertNil(terminals.root)
        XCTAssertTrue(terminals.sessions.isEmpty)
        XCTAssertNil(terminals.openAITerminal(TerminalProfile(claude)))
        XCTAssertNil(terminals.ensureAITerminal())
        window.project.fileTree.rootNode = FileNode(url: root, isDirectory: true)
        XCTAssertEqual(terminals.root?.standardizedFileURL, root.standardizedFileURL)
        XCTAssertNil(terminals.workspaceRoot)
        let first = try XCTUnwrap(terminals.openAITerminal(TerminalProfile(claude)))
        let second = try XCTUnwrap(terminals.openAITerminal(TerminalProfile(claude)))
        let shell = try XCTUnwrap(terminals.openAITerminal(.shell))
        XCTAssertEqual(first.directory.standardizedFileURL, root.standardizedFileURL)
        XCTAssertEqual(first.title, "Claude Code")
        XCTAssertEqual(second.title, "Claude Code 2")
        XCTAssertEqual(shell.title, "Shell")
        XCTAssertNil(shell.startupCommand)
        XCTAssertTrue(first.startupCommand?.contains(" update && ") == true)
        XCTAssertTrue(first.startupCommand?.contains("--mcp-config") == true)
        XCTAssertEqual(first.browserWindowID, window.browser.controlID)
        XCTAssertTrue(terminals.shown === shell)
        XCTAssertTrue(terminals.assistantTerminal === first)
        XCTAssertTrue(terminals.sessions.allSatisfy { !$0.isRunning })
        let model = try XCTUnwrap(terminals.openAITerminal(TerminalProfile(codex), model: "gpt-fixture"))
        XCTAssertEqual(model.model, "gpt-fixture")
        XCTAssertTrue(model.startupCommand?.contains("gpt-fixture") == true)
        // A Cockpit step's terminal is named after the model it runs, not the project's choice (BUG-144).
        XCTAssertEqual(model.title, "Codex · gpt-fixture")
        let resumed = try XCTUnwrap(terminals.openAITerminal(TerminalProfile(codex), resuming: true))
        XCTAssertEqual(resumed.profile, TerminalProfile(codex))
        terminals.closeAITerminal(model.id)
        terminals.closeAITerminal(resumed.id)
        terminals.workspaceRoot = root
        terminals.shownID = second.id
        let saved = try XCTUnwrap(settings.stored(savedKey))
        XCTAssertEqual(saved["profiles"] as? [String], ["claude", "claude", "shell"])
        XCTAssertEqual(saved["shown"] as? Int, 1)
        terminals.stopAll()
        XCTAssertTrue(terminals.sessions.isEmpty)
        XCTAssertNil(terminals.shownID)
        XCTAssertEqual(settings.stored(savedKey)?["profiles"] as? [String], ["claude", "claude", "shell"])
        other.project.fileTree.rootNode = FileNode(url: root, isDirectory: true)
        other.terminals.workspaceRoot = root
        XCTAssertEqual(other.terminals.sessions.map(\.profile.rawValue), ["claude", "claude", "shell"])
        guard other.terminals.sessions.count == 3 else { XCTFail("The saved terminals must be restored"); return }
        XCTAssertEqual(other.terminals.shown?.profile, TerminalProfile(claude))
        XCTAssertTrue(other.terminals.shown === other.terminals.sessions[1])
        XCTAssertTrue(other.terminals.sessions.allSatisfy { !$0.isRunning })
        let restoredIDs = other.terminals.sessions.map(\.id)
        other.terminals.closeAITerminal(restoredIDs[1])
        XCTAssertEqual(other.terminals.shownID, restoredIDs[2])
        XCTAssertEqual(settings.stored(savedKey)?["profiles"] as? [String], ["claude", "shell"])
        other.terminals.closeAITerminal(UUID())
        XCTAssertEqual(other.terminals.sessions.count, 2)
        let restoredAssistant = try XCTUnwrap(other.terminals.sessions.first)
        let restoredShell = try XCTUnwrap(other.terminals.sessions.last)
        XCTAssertTrue(other.terminals.assistantTerminal === restoredAssistant)
        XCTAssertEqual(other.terminals.currentAssistant?.tool, claude)
        XCTAssertFalse(other.terminals.assistantIsBusy)
        let receiver = other.terminals.sendToAssistant("isolated prompt", submit: true, work: .parts)
        XCTAssertTrue(receiver === restoredAssistant)
        XCTAssertEqual(other.terminals.shownID, restoredAssistant.id)
        XCTAssertTrue(restoredAssistant.hasPendingPaste)
        var requestedProfile: TerminalProfile?
        let direct = other.terminals.sendToAssistant(submit: false, to: restoredShell) { session in
            requestedProfile = session.profile
            return "shell prompt"
        }
        XCTAssertTrue(direct === restoredShell)
        XCTAssertEqual(requestedProfile, .shell)
        XCTAssertTrue(restoredShell.hasPendingPaste)
        XCTAssertNil(other.terminals.sendToAssistant(submit: true, to: restoredShell) { _ in nil })
        other.terminals.closeAITerminal(restoredAssistant.id)
        XCTAssertNil(other.terminals.assistantTerminal)
        XCTAssertNil(other.terminals.currentAssistant)
        settings.set(codex.rawValue, for: Setting.aiBackend)
        let fresh = try XCTUnwrap(other.terminals.sendToAssistant("open a new assistant", submit: true, work: .parts))
        XCTAssertEqual(fresh.profile, TerminalProfile(codex))
        XCTAssertTrue(fresh.hasPendingPaste)
        XCTAssertFalse(fresh.isRunning)
    }

    @MainActor func testRealAITerminalResumesWithoutStartingAnAssistant() async throws {
        let root = URL(fileURLWithPath: "/tmp", isDirectory: true).appendingPathComponent("mv-resume-" + UUID().uuidString, isDirectory: true)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let shell = root.appendingPathComponent("fixture-shell")
        let shellSource = """
        #!/bin/sh
        printf 'fixture ready\\n'
        IFS= read -r line || exit 1
        printf '%s' "$line" > command.txt
        while IFS= read -r line; do :; done
        """
        try shellSource.write(to: shell, atomically: true, encoding: .utf8)
        try FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: shell.path)
        let oldShell = getenv("SHELL").map { String(cString: $0) }
        let oldSocketDirectory = getenv("MARKVIEW_SOCKET_DIR").map { String(cString: $0) }
        let settings = Settings.standard
        let savedKey = Setting.aiTerminals(folder: String(ContentHash.of(root.standardizedFileURL.path).prefix(12)))
        let oldSaved = settings.stored(savedKey)
        let codex = try XCTUnwrap(CLITool(rawValue: "codex"))
        let restoreTools = overrideMCPTools(false, for: [codex])
        setenv("SHELL", shell.path, 1)
        setenv("MARKVIEW_SOCKET_DIR", root.path, 1)
        defer {
            settings.set(oldSaved, for: savedKey)
            restoreTools()
            if let oldShell { setenv("SHELL", oldShell, 1) } else { unsetenv("SHELL") }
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
        let terminal = try XCTUnwrap(window.terminals.openAITerminal(TerminalProfile(codex), resuming: true))
        terminal.start()
        let pid = terminal.shellPID
        XCTAssertGreaterThan(pid, 0)
        let commandFile = root.appendingPathComponent("command.txt")
        for _ in 0..<500 where !FileManager.default.fileExists(atPath: commandFile.path) {
            try await Task.sleep(nanoseconds: 10_000_000)
        }
        let command = try String(contentsOf: commandFile, encoding: .utf8)
        XCTAssertTrue(command.contains("resume --last"), "The restored terminal sends the provider's resume command")
        if let reap = terminal.terminate() { await reap.value }
        XCTAssertEqual(kill(pid, 0), -1)
        try FileManager.default.removeItem(at: commandFile)
        window.terminals.restartAITerminal()
        let restartedPID = terminal.shellPID
        XCTAssertGreaterThan(restartedPID, 0)
        for _ in 0..<500 where !FileManager.default.fileExists(atPath: commandFile.path) {
            try await Task.sleep(nanoseconds: 10_000_000)
        }
        let restartedCommand = try String(contentsOf: commandFile, encoding: .utf8)
        XCTAssertFalse(restartedCommand.contains("resume --last"), "An explicit restart uses the ordinary startup command")
        XCTAssertEqual(terminal.profile, TerminalProfile(codex))
        if let reap = terminal.terminate() { await reap.value }
        XCTAssertEqual(kill(restartedPID, 0), -1)
    }

    @MainActor func testRealAITerminalPromptDeliveryAndActivity() async throws {
        let root = URL(fileURLWithPath: "/tmp", isDirectory: true).appendingPathComponent("mv-prompt-" + UUID().uuidString, isDirectory: true)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let shell = root.appendingPathComponent("fixture-shell")
        let shellSource = """
        #!/bin/sh
        printf 'fixture ready\\n'
        IFS= read -r line || exit 1
        printf 'started' > started.txt
        IFS= read -r line || exit 1
        printf '%s' "$line" > prompt.txt
        while IFS= read -r line; do :; done
        """
        try shellSource.write(to: shell, atomically: true, encoding: .utf8)
        try FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: shell.path)
        let settings = Settings.standard
        let savedKey = Setting.aiTerminals(folder: String(ContentHash.of(root.standardizedFileURL.path).prefix(12)))
        let oldSaved = settings.stored(savedKey)
        let codex = try XCTUnwrap(CLITool(rawValue: "codex"))
        let restoreTools = overrideMCPTools(false, for: [codex])
        let oldShell = getenv("SHELL").map { String(cString: $0) }
        let oldSocketDirectory = getenv("MARKVIEW_SOCKET_DIR").map { String(cString: $0) }
        setenv("SHELL", shell.path, 1)
        setenv("MARKVIEW_SOCKET_DIR", root.path, 1)
        defer {
            settings.set(oldSaved, for: savedKey)
            restoreTools()
            if let oldShell { setenv("SHELL", oldShell, 1) } else { unsetenv("SHELL") }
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
        let terminals = window.terminals
        let terminal = try XCTUnwrap(terminals.openAITerminal(TerminalProfile(codex)))
        terminal.start()
        let pid = terminal.shellPID
        XCTAssertGreaterThan(pid, 0)
        let started = root.appendingPathComponent("started.txt")
        for _ in 0..<500 where !FileManager.default.fileExists(atPath: started.path) {
            try await Task.sleep(nanoseconds: 10_000_000)
        }
        XCTAssertTrue(FileManager.default.fileExists(atPath: started.path))
        XCTAssertTrue(terminals.assistantIsBusy)
        let receiver = terminals.sendToAssistant("test prompt from fixture", submit: true, work: .parts)
        XCTAssertTrue(receiver === terminal)
        XCTAssertTrue(terminal.hasPendingPaste)
        let promptFile = root.appendingPathComponent("prompt.txt")
        for _ in 0..<800 where !FileManager.default.fileExists(atPath: promptFile.path) {
            try await Task.sleep(nanoseconds: 10_000_000)
        }
        let received = try String(contentsOf: promptFile, encoding: .utf8)
        XCTAssertTrue(received.contains("test prompt from fixture"))
        XCTAssertFalse(terminal.hasPendingPaste)
        if let reap = terminal.terminate() { await reap.value }
        XCTAssertEqual(kill(pid, 0), -1)
        XCTAssertFalse(terminals.assistantIsBusy)
    }

    @MainActor func testRealAITerminalReceivesLinkedProjectFolders() throws {
        let base = URL(fileURLWithPath: "/tmp", isDirectory: true).appendingPathComponent("mv-linked-" + UUID().uuidString, isDirectory: true)
        let root = base.appendingPathComponent("project", isDirectory: true)
        let linked = base.appendingPathComponent("linked docs", isDirectory: true)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: linked, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: base) }
        let suite = "mv-linked-" + UUID().uuidString
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let project = ProjectContext(prompts: QAPlayerPrompts(), recentFilesURL: base.appendingPathComponent("recent.json"), settings: Settings(defaults))
        defer { project.close() }
        project.beginOpening(root)
        project.fileTree.rootNode = FileNode(url: root, isDirectory: true)
        XCTAssertTrue(project.linkFolders([linked]).isEmpty)
        let settings = Settings.standard
        let savedKey = Setting.aiTerminals(folder: String(ContentHash.of(root.standardizedFileURL.path).prefix(12)))
        let oldSaved = settings.stored(savedKey)
        let claude = try XCTUnwrap(CLITool(rawValue: "claude"))
        let restoreTools = overrideMCPTools(false, for: [claude])
        let oldSocketDirectory = getenv("MARKVIEW_SOCKET_DIR").map { String(cString: $0) }
        setenv("MARKVIEW_SOCKET_DIR", base.path, 1)
        defer {
            settings.set(oldSaved, for: savedKey)
            restoreTools()
            if let oldSocketDirectory { setenv("MARKVIEW_SOCKET_DIR", oldSocketDirectory, 1) }
            else { unsetenv("MARKVIEW_SOCKET_DIR") }
        }
        let window = WorkspaceManager(prompts: QAPlayerPrompts(), recentFilesURL: base.appendingPathComponent("window.json"))
        let tasks = TaskBag()
        let polling = PollingScheduler()
        let terminals = AITerminalsController(host: window, project: project, tasks: tasks, polling: polling, prompts: QAPlayerPrompts())
        defer {
            terminals.stopAll()
            tasks.cancelAll()
            polling.stopAll()
            AgentToolServer.unregister(window.browser.controlID)
            window.composition.close()
            if AgentToolServer.socketPath?.hasPrefix(base.path + "/") == true { AgentToolServer.shutdown() }
        }
        XCTAssertTrue(polling.keys.contains { $0.hasPrefix("agent-activity-") })
        XCTAssertEqual(polling.runningCount, 1)
        polling.setWindowVisible(false)
        XCTAssertEqual(polling.runningCount, 0)
        polling.setWindowVisible(true)
        XCTAssertEqual(polling.runningCount, 1)
        let terminal = try XCTUnwrap(terminals.openAITerminal(TerminalProfile(claude)))
        let command = try XCTUnwrap(terminal.startupCommand)
        XCTAssertTrue(command.contains("--add-dir"))
        XCTAssertTrue(command.contains("'" + linked.standardizedFileURL.path + "'"))
        XCTAssertFalse(terminal.isRunning)
    }

    @MainActor func testRealRemoteAITerminalStaysOutOfLocalSavedProfiles() async throws {
        let root = URL(fileURLWithPath: "/tmp", isDirectory: true).appendingPathComponent("mv-remote-" + UUID().uuidString, isDirectory: true)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let settings = Settings.standard
        let savedKey = Setting.aiTerminals(folder: String(ContentHash.of(root.standardizedFileURL.path).prefix(12)))
        let oldSaved = settings.stored(savedKey)
        let codex = try XCTUnwrap(CLITool(rawValue: "codex"))
        let restoreTools = overrideMCPTools(false, for: [codex])
        let oldDeviceID = settings.stored(Setting.remoteDeviceID)
        let oldSocketDirectory = getenv("MARKVIEW_SOCKET_DIR").map { String(cString: $0) }
        settings.set(nil, for: savedKey)
        setenv("MARKVIEW_SOCKET_DIR", root.path, 1)
        defer {
            settings.set(oldSaved, for: savedKey)
            restoreTools()
            settings.set(oldDeviceID, for: Setting.remoteDeviceID)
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
        let terminals = window.terminals
        terminals.workspaceRoot = root
        let local = try XCTUnwrap(terminals.openAITerminal(TerminalProfile(codex)))
        let server = try BrowserFixtureServer()
        let relay = try XCTUnwrap(URL(string: "http://127.0.0.1:\(server.port)"))
        let invitation = try RemoteInvitation(relay: relay, persistent: true)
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
        withExtendedLifetime(server) {}
    }

    @MainActor func testRealAITerminalPolicyPromptAndRestart() async throws {
        let root = URL(fileURLWithPath: "/tmp", isDirectory: true).appendingPathComponent("mv-policy-" + UUID().uuidString, isDirectory: true)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let shell = root.appendingPathComponent("fixture-shell")
        let shellSource = """
        #!/bin/sh
        printf 'fixture ready\\n'
        while IFS= read -r line; do
          printf 'MCP server was blocked by policy: "markview-browser"\\n'
        done
        """
        try shellSource.write(to: shell, atomically: true, encoding: .utf8)
        try FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: shell.path)
        let settings = Settings.standard
        let savedKey = Setting.aiTerminals(folder: String(ContentHash.of(root.standardizedFileURL.path).prefix(12)))
        let oldSaved = settings.stored(savedKey)
        let copilot = try XCTUnwrap(CLITool(rawValue: "copilot"))
        let restoreTools = overrideMCPTools(true, for: [copilot])
        let copilotSettingsURL = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent(".copilot/settings.json")
        let oldCopilotSettingsData = try? Data(contentsOf: copilotSettingsURL)
        let oldShell = getenv("SHELL").map { String(cString: $0) }
        let oldSocketDirectory = getenv("MARKVIEW_SOCKET_DIR").map { String(cString: $0) }
        setenv("SHELL", shell.path, 1)
        setenv("MARKVIEW_SOCKET_DIR", root.path, 1)
        defer {
            settings.set(oldSaved, for: savedKey)
            restoreTools()
            if let oldCopilotSettingsData {
                try? AtomicFile.write(oldCopilotSettingsData, to: copilotSettingsURL)
            } else {
                try? FileManager.default.removeItem(at: copilotSettingsURL)
            }
            if let oldShell { setenv("SHELL", oldShell, 1) } else { unsetenv("SHELL") }
            if let oldSocketDirectory { setenv("MARKVIEW_SOCKET_DIR", oldSocketDirectory, 1) }
            else { unsetenv("MARKVIEW_SOCKET_DIR") }
        }
        let prompts = TerminalPolicyPrompts()
        prompts.answers = [1, nil, 0]
        let window = WorkspaceManager(prompts: prompts, recentFilesURL: root.appendingPathComponent("recent.json"))
        defer {
            AgentToolServer.unregister(window.browser.controlID)
            window.composition.close()
            if AgentToolServer.socketPath?.hasPrefix(root.path + "/") == true { AgentToolServer.shutdown() }
        }
        window.project.fileTree.rootNode = FileNode(url: root, isDirectory: true)
        let terminal = try XCTUnwrap(window.terminals.openAITerminal(TerminalProfile(copilot)))
        terminal.start()
        let originalPID = terminal.shellPID
        XCTAssertGreaterThan(originalPID, 0)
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
        let shell = root.appendingPathComponent("fixture-shell")
        let shellSource = """
        #!/bin/sh
        printf 'fixture ready\\n'
        IFS= read -r line || exit 1
        printf 'started' > started.txt
        IFS= read -r line || exit 1
        printf '%s' "$line" > model-command.txt
        while IFS= read -r line; do :; done
        """
        try shellSource.write(to: shell, atomically: true, encoding: .utf8)
        try FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: shell.path)
        let settings = Settings.standard
        let savedKey = Setting.aiTerminals(folder: String(ContentHash.of(root.standardizedFileURL.path).prefix(12)))
        let oldSaved = settings.stored(savedKey)
        let claude = try XCTUnwrap(CLITool(rawValue: "claude"))
        let restoreTools = overrideMCPTools(false, for: [claude])
        let modelKey = Setting.cliModel(claude.rawValue)
        let oldModel = settings.stored(modelKey)
        let oldShell = getenv("SHELL").map { String(cString: $0) }
        let oldSocketDirectory = getenv("MARKVIEW_SOCKET_DIR").map { String(cString: $0) }
        settings.set("", for: modelKey)
        setenv("SHELL", shell.path, 1)
        setenv("MARKVIEW_SOCKET_DIR", root.path, 1)
        defer {
            settings.set(oldSaved, for: savedKey)
            restoreTools()
            settings.set(oldModel, for: modelKey)
            if let oldShell { setenv("SHELL", oldShell, 1) } else { unsetenv("SHELL") }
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
        let terminals = window.terminals
        let terminal = try XCTUnwrap(terminals.openAITerminal(TerminalProfile(claude)))
        XCTAssertNil(terminal.model)
        terminal.start()
        let pid = terminal.shellPID
        XCTAssertGreaterThan(pid, 0)
        let started = root.appendingPathComponent("started.txt")
        for _ in 0..<500 where !FileManager.default.fileExists(atPath: started.path) {
            try await Task.sleep(nanoseconds: 10_000_000)
        }
        XCTAssertTrue(FileManager.default.fileExists(atPath: started.path))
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
        for _ in 0..<500 where !FileManager.default.fileExists(atPath: commandFile.path) {
            try await Task.sleep(nanoseconds: 10_000_000)
        }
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

        // Every assistant's tab follows the model its own log names, not only one MarkView can switch live: a Codex step's
        // terminal starts with the step's model, and `/model` inside the session renames the tab.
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
        for _ in 0..<500 where !FileManager.default.fileExists(atPath: started.path) {
            try await Task.sleep(nanoseconds: 10_000_000)
        }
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

}

extension EditorHostTests {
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
        let savedKey = Setting.aiTerminals(folder: String(ContentHash.of(root.standardizedFileURL.path).prefix(12)))
        let oldPath = settings.stored(pathKey), oldSaved = settings.stored(savedKey)
        let restoreTools = overrideMCPTools(false, for: [claude])
        let oldSocketDirectory = getenv("MARKVIEW_SOCKET_DIR").map { String(cString: $0) }
        setenv("MARKVIEW_SOCKET_DIR", root.path, 1)
        defer {
            settings.set(oldPath, for: pathKey)
            settings.set(oldSaved, for: savedKey)
            restoreTools()
            if let oldSocketDirectory { setenv("MARKVIEW_SOCKET_DIR", oldSocketDirectory, 1) }
            else { unsetenv("MARKVIEW_SOCKET_DIR") }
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
        defer {
            AgentToolServer.unregister(window.browser.controlID)
            window.composition.close()
            if AgentToolServer.socketPath?.hasPrefix(root.path + "/") == true { AgentToolServer.shutdown() }
        }
        window.project.fileTree.rootNode = FileNode(url: root, isDirectory: true)
        let host = NSWindow(contentRect: NSRect(x: -20000, y: -20000, width: 300, height: 200),
                            styleMask: [.titled], backing: .buffered, defer: false)
        host.isReleasedWhenClosed = false
        let delegate = WindowCloseDelegate(previous: nil, workspace: window)
        let shell = try XCTUnwrap(window.terminals.openAITerminal(.shell))
        shell.start()
        for _ in 0..<500 where !shell.isRunning { try await Task.sleep(nanoseconds: 10_000_000) }
        XCTAssertTrue(shell.isRunning)
        XCTAssertTrue(delegate.windowShouldClose(host), "a shell alone closes with the window")
        XCTAssertTrue(prompts.asked.isEmpty)

        let agent = try XCTUnwrap(window.terminals.openAITerminal(TerminalProfile(claude)))
        agent.start()
        var pid: pid_t = 0
        for _ in 0..<1500 where pid == 0 {
            pid = (try? String(contentsOf: pidFile, encoding: .utf8)).flatMap { pid_t($0.trimmingCharacters(in: .whitespacesAndNewlines)) } ?? 0
            if pid == 0 { try await Task.sleep(nanoseconds: 10_000_000) }
        }
        XCTAssertGreaterThan(pid, 0, "the stand-in assistant started")
        prompts.answers = [0]
        XCTAssertFalse(delegate.windowShouldClose(host), "Keep working keeps the window")
        XCTAssertEqual(prompts.asked.last?.title, "Stop the running agents and close this window?")
        XCTAssertEqual(prompts.asked.last?.detail, agent.title)
        XCTAssertEqual(prompts.asked.last?.buttons, ["Keep working", "Stop agents and close"])
        XCTAssertEqual(kill(pid, 0), 0, "the assistant keeps working")
        prompts.answers = [1]
        XCTAssertTrue(delegate.windowShouldClose(host))

        // What the window's close runs once it may close (`WindowSessionController`'s willClose handler).
        window.windowWillClose()
        XCTAssertTrue(window.terminals.sessions.isEmpty)
        XCTAssertFalse(agent.isRunning)
        XCTAssertFalse(shell.isRunning)
        for _ in 0..<1000 where kill(pid, 0) == 0 { try await Task.sleep(nanoseconds: 10_000_000) }
        XCTAssertNotEqual(kill(pid, 0), 0, "the assistant's process ended with the window")
        XCTAssertEqual(settings.stored(savedKey)?["profiles"] as? [String], ["shell", "claude"],
                       "the folder's AI terminals come back when it opens again")
        withExtendedLifetime(host) {}
    }
}
