import Foundation
import AppKit
import Darwin
import MarkViewCore
import XCTest
@testable import MarkView

extension EditorHostTests {
    @MainActor func testRealAITerminalsLifecycleAndPersistence() throws {
        let root = URL(fileURLWithPath: "/tmp", isDirectory: true).appendingPathComponent("mv-ai-" + UUID().uuidString, isDirectory: true)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let settings = Settings.standard
        let savedKey = savedTerminalsKey(for: root)
        let oldSaved = settings.stored(savedKey)
        let claude = try XCTUnwrap(CLITool(rawValue: "claude"))
        let codex = try XCTUnwrap(CLITool(rawValue: "codex"))
        let restoreTools = overrideMCPTools(true, for: [claude, codex])
        let oldBackend = settings.stored(Setting.aiBackend)
        let environment = SavedEnvironment(["MARKVIEW_SOCKET_DIR"])
        settings.set(nil, for: savedKey)
        setenv("MARKVIEW_SOCKET_DIR", root.path, 1)
        defer {
            settings.set(oldSaved, for: savedKey)
            restoreTools()
            settings.set(oldBackend, for: Setting.aiBackend)
            environment.restore()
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
        let second = try assertOpeningTerminals(in: window, root: root)
        try assertSavedProfilesFollowTheTabs(window.terminals, shown: second, root: root)
        guard let restored = try assertProfilesRestore(into: other, root: root) else { return }
        try assertPromptsReachTheAssistant(other.terminals, assistant: restored.assistant, shell: restored.shell)
    }

    /// Opens terminals by profile, model and resume; returns the second Claude Code terminal.
    @MainActor private func assertOpeningTerminals(in window: WorkspaceManager, root: URL) throws -> TerminalSession {
        let claude = try XCTUnwrap(CLITool(rawValue: "claude"))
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
        return second
    }

    @MainActor private func assertSavedProfilesFollowTheTabs(_ terminals: AITerminalsController, shown second: TerminalSession,
                                                             root: URL) throws {
        let settings = Settings.standard
        let savedKey = savedTerminalsKey(for: root)
        let codex = try XCTUnwrap(CLITool(rawValue: "codex"))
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
    }

    /// Restores the saved profiles into another window; nil when they did not come back.
    @MainActor private func assertProfilesRestore(into other: WorkspaceManager, root: URL) throws
        -> (assistant: TerminalSession, shell: TerminalSession)? {
        let settings = Settings.standard
        let savedKey = savedTerminalsKey(for: root)
        let claude = try XCTUnwrap(CLITool(rawValue: "claude"))
        other.project.fileTree.rootNode = FileNode(url: root, isDirectory: true)
        other.terminals.workspaceRoot = root
        XCTAssertEqual(other.terminals.sessions.map(\.profile.rawValue), ["claude", "claude", "shell"])
        guard other.terminals.sessions.count == 3 else { XCTFail("The saved terminals must be restored"); return nil }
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
        return (restoredAssistant, restoredShell)
    }

    @MainActor private func assertPromptsReachTheAssistant(_ terminals: AITerminalsController, assistant restoredAssistant: TerminalSession,
                                                           shell restoredShell: TerminalSession) throws {
        let settings = Settings.standard
        let claude = try XCTUnwrap(CLITool(rawValue: "claude"))
        let codex = try XCTUnwrap(CLITool(rawValue: "codex"))
        XCTAssertTrue(terminals.assistantTerminal === restoredAssistant)
        XCTAssertEqual(terminals.currentAssistant?.tool, claude)
        XCTAssertFalse(terminals.assistantIsBusy)
        let receiver = terminals.sendToAssistant("isolated prompt", submit: true, work: .parts)
        XCTAssertTrue(receiver === restoredAssistant)
        XCTAssertEqual(terminals.shownID, restoredAssistant.id)
        XCTAssertTrue(restoredAssistant.hasPendingPaste)
        var requestedProfile: TerminalProfile?
        let direct = terminals.sendToAssistant(submit: false, to: restoredShell) { session in
            requestedProfile = session.profile
            return "shell prompt"
        }
        XCTAssertTrue(direct === restoredShell)
        XCTAssertEqual(requestedProfile, .shell)
        XCTAssertTrue(restoredShell.hasPendingPaste)
        XCTAssertNil(terminals.sendToAssistant(submit: true, to: restoredShell) { _ in nil })
        terminals.closeAITerminal(restoredAssistant.id)
        XCTAssertNil(terminals.assistantTerminal)
        XCTAssertNil(terminals.currentAssistant)
        settings.set(codex.rawValue, for: Setting.aiBackend)
        let fresh = try XCTUnwrap(terminals.sendToAssistant("open a new assistant", submit: true, work: .parts))
        XCTAssertEqual(fresh.profile, TerminalProfile(codex))
        XCTAssertTrue(fresh.hasPendingPaste)
        XCTAssertFalse(fresh.isRunning)
    }

    @MainActor func testRealAITerminalResumesWithoutStartingAnAssistant() async throws {
        let root = URL(fileURLWithPath: "/tmp", isDirectory: true).appendingPathComponent("mv-resume-" + UUID().uuidString, isDirectory: true)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let shell = try fixtureShell(in: root, source: """
        #!/bin/sh
        printf 'fixture ready\\n'
        IFS= read -r line || exit 1
        printf '%s' "$line" > command.txt
        while IFS= read -r line; do :; done
        """)
        let environment = SavedEnvironment(["SHELL", "MARKVIEW_SOCKET_DIR"])
        let settings = Settings.standard
        let savedKey = savedTerminalsKey(for: root)
        let oldSaved = settings.stored(savedKey)
        let codex = try XCTUnwrap(CLITool(rawValue: "codex"))
        let restoreTools = overrideMCPTools(false, for: [codex])
        setenv("SHELL", shell.path, 1)
        setenv("MARKVIEW_SOCKET_DIR", root.path, 1)
        defer {
            settings.set(oldSaved, for: savedKey)
            restoreTools()
            environment.restore()
        }
        let window = WorkspaceManager(prompts: QAPlayerPrompts(), recentFilesURL: root.appendingPathComponent("recent.json"))
        defer { closeTerminalTestWindow(window, socketRoot: root) }
        window.project.fileTree.rootNode = FileNode(url: root, isDirectory: true)
        let terminal = try XCTUnwrap(window.terminals.openAITerminal(TerminalProfile(codex), resuming: true))
        terminal.start()
        let pid = terminal.shellPID
        XCTAssertGreaterThan(pid, 0)
        let commandFile = root.appendingPathComponent("command.txt")
        try await waitForTerminalFile(commandFile)
        let command = try String(contentsOf: commandFile, encoding: .utf8)
        XCTAssertTrue(command.contains("resume --last"), "The restored terminal sends the provider's resume command")
        if let reap = terminal.terminate() { await reap.value }
        XCTAssertEqual(kill(pid, 0), -1)
        try FileManager.default.removeItem(at: commandFile)
        window.terminals.restartAITerminal()
        let restartedPID = terminal.shellPID
        XCTAssertGreaterThan(restartedPID, 0)
        try await waitForTerminalFile(commandFile)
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
        let shell = try fixtureShell(in: root, source: """
        #!/bin/sh
        printf 'fixture ready\\n'
        IFS= read -r line || exit 1
        printf 'started' > started.txt
        IFS= read -r line || exit 1
        printf '%s' "$line" > prompt.txt
        while IFS= read -r line; do :; done
        """)
        let settings = Settings.standard
        let savedKey = savedTerminalsKey(for: root)
        let oldSaved = settings.stored(savedKey)
        let codex = try XCTUnwrap(CLITool(rawValue: "codex"))
        let restoreTools = overrideMCPTools(false, for: [codex])
        let environment = SavedEnvironment(["SHELL", "MARKVIEW_SOCKET_DIR"])
        setenv("SHELL", shell.path, 1)
        setenv("MARKVIEW_SOCKET_DIR", root.path, 1)
        defer {
            settings.set(oldSaved, for: savedKey)
            restoreTools()
            environment.restore()
        }
        let window = WorkspaceManager(prompts: QAPlayerPrompts(), recentFilesURL: root.appendingPathComponent("recent.json"))
        defer { closeTerminalTestWindow(window, socketRoot: root) }
        window.project.fileTree.rootNode = FileNode(url: root, isDirectory: true)
        let terminals = window.terminals
        let terminal = try XCTUnwrap(terminals.openAITerminal(TerminalProfile(codex)))
        terminal.start()
        let pid = terminal.shellPID
        XCTAssertGreaterThan(pid, 0)
        let started = root.appendingPathComponent("started.txt")
        try await waitForTerminalFile(started)
        XCTAssertTrue(FileManager.default.fileExists(atPath: started.path))
        XCTAssertTrue(terminals.assistantIsBusy)
        let receiver = terminals.sendToAssistant("test prompt from fixture", submit: true, work: .parts)
        XCTAssertTrue(receiver === terminal)
        XCTAssertTrue(terminal.hasPendingPaste)
        let promptFile = root.appendingPathComponent("prompt.txt")
        try await waitForTerminalFile(promptFile, polls: 800)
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
        let savedKey = savedTerminalsKey(for: root)
        let oldSaved = settings.stored(savedKey)
        let claude = try XCTUnwrap(CLITool(rawValue: "claude"))
        let restoreTools = overrideMCPTools(false, for: [claude])
        let environment = SavedEnvironment(["MARKVIEW_SOCKET_DIR"])
        setenv("MARKVIEW_SOCKET_DIR", base.path, 1)
        defer {
            settings.set(oldSaved, for: savedKey)
            restoreTools()
            environment.restore()
        }
        let window = WorkspaceManager(prompts: QAPlayerPrompts(), recentFilesURL: base.appendingPathComponent("window.json"))
        let tasks = TaskBag()
        let polling = PollingScheduler()
        let terminals = AITerminalsController(host: window, project: project, tasks: tasks, polling: polling, prompts: QAPlayerPrompts())
        defer {
            terminals.stopAll()
            tasks.cancelAll()
            polling.stopAll()
            closeTerminalTestWindow(window, socketRoot: base)
        }
        XCTAssertTrue(polling.keys.contains { $0.hasPrefix("agent-activity-") })
        XCTAssertEqual(polling.runningCount, 1)
        polling.setWindowVisible(false)
        XCTAssertEqual(polling.runningCount, 0)
        polling.setWindowVisible(true)
        XCTAssertEqual(polling.runningCount, 1)
        let terminal = try XCTUnwrap(terminals.openAITerminal(TerminalProfile(claude)))
        let command = try XCTUnwrap(terminal.startupCommand)
        // The linked folder travels in the session's settings: `--add-dir` makes Claude Code ask at its start (BUG-176).
        XCTAssertFalse(command.contains("--add-dir"))
        XCTAssertTrue(command.contains("--settings"))
        XCTAssertTrue(command.contains("\"additionalDirectories\":[\"" + linked.standardizedFileURL.path + "\"]"))
        XCTAssertFalse(terminal.isRunning)
    }
}
