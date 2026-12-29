import AppKit
import Darwin
import Foundation
import MarkViewCore
import XCTest
@testable import MarkView

extension EditorHostTests {
    /// The commands of a console tab's menu on real terminals: an assistant at work (a stand-in that waits, as an agent does), a
    /// shell at its prompt, a terminal whose program never ran and the shown shell. Close Inactive closes the ones nothing works
    /// in and asks nothing; Close All to the Left would end the assistant, so it asks once, Cancel closes nothing and End ends
    /// its process; Close All closes what is left.
    @MainActor func testConsoleTabCommandsCloseTerminals() async throws {
        let root = URL(fileURLWithPath: "/tmp", isDirectory: true).appendingPathComponent("mv-tabs-" + UUID().uuidString, isDirectory: true)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let settings = Settings.standard
        let claude = try XCTUnwrap(CLITool(rawValue: "claude")), codex = try XCTUnwrap(CLITool(rawValue: "codex"))
        let pathKey = Setting.cliPath(claude.rawValue)
        let savedKey = savedTerminalsKey(for: root)
        let oldPath = settings.stored(pathKey), oldSaved = settings.stored(savedKey)
        let restoreTools = overrideMCPTools(false, for: [claude, codex])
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
        let terminals = window.terminals

        let idle = try XCTUnwrap(terminals.openAITerminal(.shell))
        let agent = try XCTUnwrap(terminals.openAITerminal(TerminalProfile(claude)))
        let ended = try XCTUnwrap(terminals.openAITerminal(TerminalProfile(codex)))
        let shown = try XCTUnwrap(terminals.openAITerminal(.shell))
        for shell in [idle, shown] {
            shell.start()
            for _ in 0..<500 where shell.shellInForeground != true { try await Task.sleep(nanoseconds: 10_000_000) }
            XCTAssertEqual(shell.shellInForeground, true, "the shell waits at its prompt")
        }
        agent.start()
        let pid = try await consoleStandInProcessID(writtenTo: pidFile)
        XCTAssertGreaterThan(pid, 0, "the stand-in assistant started")
        XCTAssertTrue(terminals.shown === shown)
        XCTAssertEqual([idle, agent, ended, shown].map(terminals.isInactive), [true, false, true, true])

        // Close Inactive: the shell at its prompt and the terminal that never ran go; the assistant and the shown one stay.
        XCTAssertEqual(terminals.terminals(closedBy: .inactive).map(\.id), [idle.id, ended.id])
        terminals.closeAITerminals(.inactive)
        XCTAssertEqual(terminals.sessions.map(\.id), [agent.id, shown.id])
        XCTAssertTrue(terminals.shown === shown)
        XCTAssertFalse(idle.isRunning, "a closed terminal ends what runs in it")
        XCTAssertTrue(prompts.asked.isEmpty, "nothing at work was closed, so nothing is asked")
        XCTAssertEqual(settings.stored(savedKey)?["profiles"] as? [String], ["claude", "shell"])

        try await assertEndingAnAssistantAsksOnce(terminals, prompts: prompts, agent: (agent, pid), shown: shown)

        // Close All: the shown one goes too; it waits at its prompt, so nothing is asked.
        let late = try XCTUnwrap(terminals.openAITerminal(TerminalProfile(codex)))
        terminals.shownID = shown.id
        terminals.closeAITerminals(.leftOf(late.id))
        XCTAssertEqual(terminals.sessions.map(\.id), [late.id], "the shown terminal was to the left: the one asked from is shown")
        XCTAssertTrue(terminals.shown === late)
        XCTAssertFalse(shown.isRunning)
        terminals.closeAITerminals(.all)
        XCTAssertTrue(terminals.sessions.isEmpty)
        XCTAssertNil(terminals.shown)
        XCTAssertEqual(prompts.asked.count, 3, "terminals nothing works in close without a question")
    }

    /// Close All to the Left of the shown shell would end the assistant: one question; Cancel and no answer close nothing; End
    /// ends its process.
    @MainActor private func assertEndingAnAssistantAsksOnce(_ terminals: AITerminalsController, prompts: TerminalPolicyPrompts,
                                                            agent: (session: TerminalSession, pid: pid_t), shown: TerminalSession) async throws {
        XCTAssertTrue(terminals.terminals(closedBy: .leftOf(agent.session.id)).isEmpty, "nothing is to the left of the first terminal")
        prompts.answers = [0]
        terminals.closeAITerminals(.leftOf(shown.id))
        XCTAssertEqual(prompts.asked.count, 1)
        XCTAssertEqual(prompts.asked.last?.title, "\(agent.session.title) is at work. End it?")
        XCTAssertEqual(prompts.asked.last?.buttons, ["Cancel", "End"])
        XCTAssertEqual(terminals.sessions.map(\.id), [agent.session.id, shown.id], "Cancel closes nothing")
        XCTAssertEqual(kill(agent.pid, 0), 0, "the assistant keeps working")
        prompts.answers = [nil]
        terminals.closeAITerminals(.all)
        XCTAssertEqual(terminals.sessions.count, 2, "no answer closes nothing")

        prompts.answers = [1]
        terminals.closeAITerminals(.leftOf(shown.id))
        XCTAssertEqual(prompts.asked.count, 3)
        XCTAssertEqual(terminals.sessions.map(\.id), [shown.id])
        XCTAssertTrue(terminals.shown === shown)
        for _ in 0..<1000 where kill(agent.pid, 0) == 0 { try await Task.sleep(nanoseconds: 10_000_000) }
        XCTAssertNotEqual(kill(agent.pid, 0), 0, "End ends the assistant's process")
    }

    /// The process id the stand-in assistant wrote; 0 when it never did.
    @MainActor private func consoleStandInProcessID(writtenTo pidFile: URL) async throws -> pid_t {
        var pid: pid_t = 0
        for _ in 0..<1500 where pid == 0 {
            pid = (try? String(contentsOf: pidFile, encoding: .utf8)).flatMap { pid_t($0.trimmingCharacters(in: .whitespacesAndNewlines)) } ?? 0
            if pid == 0 { try await Task.sleep(nanoseconds: 10_000_000) }
        }
        return pid
    }
}
