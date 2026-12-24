import Foundation
import AppKit
import Darwin
import MarkViewCore
import XCTest
@testable import MarkView

@MainActor
final class TerminalPolicyPrompts: UserPrompts {
    var answers: [Int?] = []
    private(set) var asked: [UserPrompt] = []
    func ask(_ prompt: UserPrompt) -> Int? {
        asked.append(prompt)
        return answers.isEmpty ? nil : answers.removeFirst()
    }
}

/// Environment variables as they were, to put back when a test ends.
struct SavedEnvironment {
    private let values: [(name: String, value: String?)]

    init(_ names: [String]) {
        values = names.map { name in (name, getenv(name).map { String(cString: $0) }) }
    }

    func restore() {
        for (name, value) in values {
            if let value { setenv(name, value, 1) } else { unsetenv(name) }
        }
    }
}

/// The settings key under which the AI terminals of a project folder are saved.
func savedTerminalsKey(for root: URL) -> SettingsKey<[String: Any]> {
    Setting.aiTerminals(folder: String(ContentHash.of(root.standardizedFileURL.path).prefix(12)))
}

/// An executable script that stands in for the user's shell.
func fixtureShell(in root: URL, source: String) throws -> URL {
    let shell = root.appendingPathComponent("fixture-shell")
    try source.write(to: shell, atomically: true, encoding: .utf8)
    try FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: shell.path)
    return shell
}

/// Polls until the fixture has written the file; the caller's assertions report a file that never came.
@MainActor
func waitForTerminalFile(_ url: URL, polls: Int = 500) async throws {
    for _ in 0..<polls where !FileManager.default.fileExists(atPath: url.path) {
        try await Task.sleep(nanoseconds: 10_000_000)
    }
}

@MainActor
func closeTerminalTestWindow(_ window: WorkspaceManager, socketRoot: URL) {
    AgentToolServer.unregister(window.browser.controlID)
    window.composition.close()
    if AgentToolServer.socketPath?.hasPrefix(socketRoot.path + "/") == true { AgentToolServer.shutdown() }
}

extension EditorHostTests {
    func overrideMCPTools(_ enabled: Bool, for tools: [CLITool]) -> () -> Void {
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
}
