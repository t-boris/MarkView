import Foundation
import XCTest
@testable import MarkView
import MarkViewCore

/// A temporary home folder with its own settings, where the agents' MCP configs are written and read back.
struct AgentMCPFixture {
    let root: URL
    let home: URL
    let stashURL: URL
    let suiteName: String
    let defaults: UserDefaults
    let env: AgentMCPEnvironment

    init(resolveExecutable: @escaping @Sendable (CLITool) -> String? = { _ in nil }) throws {
        root = FileManager.default.temporaryDirectory
            .appendingPathComponent("mv-mcp-tests-" + UUID().uuidString, isDirectory: true)
        home = root.appendingPathComponent("home", isDirectory: true)
        stashURL = root.appendingPathComponent("stash/mcp-disabled-servers.json")
        try FileManager.default.createDirectory(at: home, withIntermediateDirectories: true)
        suiteName = "com.markview.mcp-tests." + UUID().uuidString
        defaults = try XCTUnwrap(UserDefaults(suiteName: suiteName))
        defaults.removePersistentDomain(forName: suiteName)
        env = AgentMCPEnvironment(
            settings: Settings(defaults),
            homeDirectory: home,
            stash: MCPDisabledServerStash(fileURL: stashURL),
            resolveExecutable: resolveExecutable
        )
    }

    func cleanup() {
        defaults.removePersistentDomain(forName: suiteName)
        try? FileManager.default.removeItem(at: root)
    }

    func write(_ relativePath: String, content: String) throws {
        let url = home.appendingPathComponent(relativePath)
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data(content.utf8).write(to: url)
    }

    func writeJSON(_ relativePath: String, object: [String: Any]) throws {
        let url = home.appendingPathComponent(relativePath)
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        let data = try JSONSerialization.data(withJSONObject: object, options: [.prettyPrinted, .sortedKeys])
        try data.write(to: url)
    }

    func readJSON(_ relativePath: String) throws -> [String: Any] {
        let url = home.appendingPathComponent(relativePath)
        let data = try Data(contentsOf: url)
        return try XCTUnwrap(try JSONSerialization.jsonObject(with: data) as? [String: Any])
    }

    func readText(_ relativePath: String) throws -> String {
        try String(contentsOf: home.appendingPathComponent(relativePath), encoding: .utf8)
    }
}

func mcpTool(_ id: String) throws -> CLITool {
    try XCTUnwrap(CLITool(rawValue: id))
}
