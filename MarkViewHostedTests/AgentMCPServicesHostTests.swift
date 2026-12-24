import Foundation
import XCTest
@testable import MarkView
import MarkViewCore

private let codexToml = """
# Top comment
model = "gpt-5.4"

[projects."/Users/dev/app"]
trust_level = "trusted"

[mcp_servers.markview_browser]
command = "/Applications/MarkView.app/Contents/MacOS/MarkView"
args = ["--mcp-browser"]

[mcp_servers.markview-control]
command = "/Applications/MarkView.app/Contents/MacOS/MarkView"
args = ["--mcp-control"]

[mcp_servers.node_repl]
command = "/usr/local/bin/node_repl"

[mcp_servers.node_repl.env]
FOO = "bar"

[mcp_servers.openaiDeveloperDocs]
url = "https://developers.openai.com/mcp"
enabled = true # keep comment
"""

final class AgentMCPServicesHostTests: XCTestCase {
    // MARK: - I-1 & I-2: Discovery and applying selections across all 5 supported agents

    func testDiscoverAndToggleAllSupportedAgentsWithFixtures() throws {
        let fixture = try AgentMCPFixture()
        defer { fixture.cleanup() }

        try assertClaudeToggles(fixture)
        try assertCodexToggles(fixture)
        try assertClineToggles(fixture)
        try assertCopilotToggles(fixture)
        try assertAntigravityToggles(fixture)
    }

    // 1. Claude Code (~/.claude.json + stash)
    private func assertClaudeToggles(_ fixture: AgentMCPFixture) throws {
        let claude = try mcpTool("claude")
        try fixture.writeJSON(".claude.json", object: [
            "theme": "dark",
            "oauthAccount": ["email": "user@example.com"],
            "mcpServers": [
                "Neon": ["type": "http", "url": "https://mcp.neon.tech", "headers": ["Authorization": "Bearer secret"]],
                "markview-browser": ["type": "stdio", "command": "/Applications/MarkView.app/Contents/MacOS/MarkView", "args": ["--mcp-browser"]],
                "markview-control": ["type": "stdio", "command": "/Applications/MarkView.app/Contents/MacOS/MarkView", "args": ["--mcp-control"]],
            ],
        ])

        let claudeInitial = AgentMCPServices.discoverServices(for: claude, env: fixture.env)
        XCTAssertEqual(Set(claudeInitial.map(\.name)), ["markview", "markview-browser", "markview-control", "Neon"])
        XCTAssertTrue(claudeInitial.allSatisfy(\.isEnabled))

        // Disable third-party Neon and markview-control independently
        try AgentMCPServices.setEnabled(false, service: "Neon", for: claude, env: fixture.env)
        try AgentMCPServices.setEnabled(false, service: "markview-control", for: claude, env: fixture.env)

        let claudeJSONAfterDisable = try fixture.readJSON(".claude.json")
        XCTAssertEqual(claudeJSONAfterDisable["theme"] as? String, "dark")
        let claudeServersAfterDisable = try XCTUnwrap(claudeJSONAfterDisable["mcpServers"] as? [String: Any])
        XCTAssertNil(claudeServersAfterDisable["Neon"], "Disabled server must be removed from ~/.claude.json so external launches cannot connect")
        XCTAssertNil(claudeServersAfterDisable["markview-control"])
        XCTAssertNotNil(claudeServersAfterDisable["markview-browser"], "Unrelated servers must stay untouched")

        let claudeAfterDisable = AgentMCPServices.discoverServices(for: claude, env: fixture.env)
        XCTAssertEqual(claudeAfterDisable.first(where: { $0.name == "Neon" })?.isEnabled, false)
        XCTAssertEqual(claudeAfterDisable.first(where: { $0.name == "markview-control" })?.isEnabled, false)
        XCTAssertEqual(claudeAfterDisable.first(where: { $0.name == "markview-browser" })?.isEnabled, true)

        // Re-enable Neon: exact config (headers, url, type) must be restored without altering unrelated settings
        try AgentMCPServices.setEnabled(true, service: "Neon", for: claude, env: fixture.env)
        let claudeJSONAfterEnable = try fixture.readJSON(".claude.json")
        XCTAssertEqual(claudeJSONAfterEnable["theme"] as? String, "dark")
        let claudeServersAfterEnable = try XCTUnwrap(claudeJSONAfterEnable["mcpServers"] as? [String: Any])
        let restoredNeon = try XCTUnwrap(claudeServersAfterEnable["Neon"] as? [String: Any])
        XCTAssertEqual(restoredNeon["url"] as? String, "https://mcp.neon.tech")
        XCTAssertEqual((restoredNeon["headers"] as? [String: String])?["Authorization"], "Bearer secret")
        XCTAssertNil(claudeServersAfterEnable["markview-control"], "Other disabled server must stay disabled")
    }

    // 2. Codex (~/.codex/config.toml)
    private func assertCodexToggles(_ fixture: AgentMCPFixture) throws {
        let codex = try mcpTool("codex")
        try fixture.write(".codex/config.toml", content: codexToml)

        let codexInitial = AgentMCPServices.discoverServices(for: codex, env: fixture.env)
        XCTAssertEqual(Set(codexInitial.map(\.name)), ["markview", "markview-browser", "markview-control", "node_repl", "openaiDeveloperDocs"])
        XCTAssertTrue(codexInitial.allSatisfy(\.isEnabled))

        try AgentMCPServices.setEnabled(false, service: "markview-browser", for: codex, env: fixture.env)
        try AgentMCPServices.setEnabled(false, service: "markview-control", for: codex, env: fixture.env)
        try AgentMCPServices.setEnabled(false, service: "node_repl", for: codex, env: fixture.env)
        try AgentMCPServices.setEnabled(false, service: "openaiDeveloperDocs", for: codex, env: fixture.env)

        let codexTextAfterDisable = try fixture.readText(".codex/config.toml")
        XCTAssertTrue(codexTextAfterDisable.contains("# Top comment"))
        XCTAssertTrue(codexTextAfterDisable.contains("[projects.\"/Users/dev/app\"]"))
        XCTAssertTrue(codexTextAfterDisable.contains("[mcp_servers.node_repl.env]\nFOO = \"bar\""))
        XCTAssertTrue(codexTextAfterDisable.contains("enabled = false # keep comment"))

        let codexAfterDisable = AgentMCPServices.discoverServices(for: codex, env: fixture.env)
        XCTAssertEqual(codexAfterDisable.first(where: { $0.name == "markview-browser" })?.isEnabled, false)
        XCTAssertEqual(codexAfterDisable.first(where: { $0.name == "markview-control" })?.isEnabled, false)
        XCTAssertEqual(codexAfterDisable.first(where: { $0.name == "node_repl" })?.isEnabled, false)
        XCTAssertEqual(codexAfterDisable.first(where: { $0.name == "openaiDeveloperDocs" })?.isEnabled, false)
        XCTAssertEqual(codexAfterDisable.first(where: { $0.name == "markview" })?.isEnabled, true)

        try AgentMCPServices.setEnabled(true, service: "node_repl", for: codex, env: fixture.env)
        let codexAfterReenable = AgentMCPServices.discoverServices(for: codex, env: fixture.env)
        XCTAssertEqual(codexAfterReenable.first(where: { $0.name == "node_repl" })?.isEnabled, true)
        XCTAssertEqual(codexAfterReenable.first(where: { $0.name == "markview-browser" })?.isEnabled, false)
    }

    // 3. Cline (~/.cline/data/settings/cline_mcp_settings.json)
    private func assertClineToggles(_ fixture: AgentMCPFixture) throws {
        let cline = try mcpTool("cline")
        try fixture.writeJSON(".cline/data/settings/cline_mcp_settings.json", object: [
            "otherKey": 42,
            "mcpServers": [
                "cloud-run": ["transport": ["type": "stdio", "command": "npx"], "disabled": false, "timeout": 60],
                "markview": ["transport": ["type": "stdio", "command": "/MV", "args": ["--mcp-project"]], "disabled": false],
                "markview-browser": ["transport": ["type": "stdio", "command": "/MV", "args": ["--mcp-browser"]], "disabled": false],
                "markview-control": ["transport": ["type": "stdio", "command": "/MV", "args": ["--mcp-control"]], "disabled": false],
            ],
        ])

        try AgentMCPServices.setEnabled(false, service: "cloud-run", for: cline, env: fixture.env)
        try AgentMCPServices.setEnabled(false, service: "markview-control", for: cline, env: fixture.env)
        let clineJSON = try fixture.readJSON(".cline/data/settings/cline_mcp_settings.json")
        XCTAssertEqual(clineJSON["otherKey"] as? Int, 42)
        let clineServers = try XCTUnwrap(clineJSON["mcpServers"] as? [String: [String: Any]])
        XCTAssertEqual(clineServers["cloud-run"]?["disabled"] as? Bool, true)
        XCTAssertEqual(clineServers["cloud-run"]?["timeout"] as? Int, 60)
        XCTAssertEqual(clineServers["markview-control"]?["disabled"] as? Bool, true)
        XCTAssertEqual(clineServers["markview"]?["disabled"] as? Bool, false)

        try AgentMCPServices.setEnabled(true, service: "cloud-run", for: cline, env: fixture.env)
        let clineRestored = try XCTUnwrap((try fixture.readJSON(".cline/data/settings/cline_mcp_settings.json"))["mcpServers"] as? [String: [String: Any]])
        XCTAssertEqual(clineRestored["cloud-run"]?["disabled"] as? Bool, false)
        XCTAssertEqual(clineRestored["cloud-run"]?["timeout"] as? Int, 60)
    }

    // 4. Copilot (~/.copilot/mcp-config.json + ~/.copilot/settings.json)
    private func assertCopilotToggles(_ fixture: AgentMCPFixture) throws {
        let copilot = try mcpTool("copilot")
        try fixture.writeJSON(".copilot/mcp-config.json", object: [
            "mcpServers": [
                "markview-browser": ["type": "local", "command": "/MV", "args": ["--mcp-browser"], "tools": ["*"]],
                "markview-control": ["type": "local", "command": "/MV", "args": ["--mcp-control"], "tools": ["*"]],
                "third-party": ["type": "http", "url": "https://example.invalid/mcp"],
            ],
        ])
        try fixture.writeJSON(".copilot/settings.json", object: [
            "model": "gpt-5",
            "theme": "auto",
        ])

        try AgentMCPServices.setEnabled(false, service: "third-party", for: copilot, env: fixture.env)
        try AgentMCPServices.setEnabled(false, service: "markview-control", for: copilot, env: fixture.env)
        try AgentMCPServices.setEnabled(false, service: "github-mcp-server", for: copilot, env: fixture.env)

        let copilotSettings = try fixture.readJSON(".copilot/settings.json")
        XCTAssertEqual(copilotSettings["model"] as? String, "gpt-5")
        XCTAssertEqual(copilotSettings["theme"] as? String, "auto")
        let disabledList = Set(copilotSettings["disabledMcpServers"] as? [String] ?? [])
        XCTAssertEqual(disabledList, ["third-party", "markview-control", "github-mcp-server"])

        try AgentMCPServices.setEnabled(true, service: "third-party", for: copilot, env: fixture.env)
        let copilotAfterEnable = try fixture.readJSON(".copilot/settings.json")
        XCTAssertEqual(Set(copilotAfterEnable["disabledMcpServers"] as? [String] ?? []), ["markview-control", "github-mcp-server"])
    }

    // 5. Antigravity (~/.gemini/config/mcp_config.json)
    private func assertAntigravityToggles(_ fixture: AgentMCPFixture) throws {
        let agy = try mcpTool("antigravity")
        try fixture.writeJSON(".gemini/config/mcp_config.json", object: [
            "mcpServers": [
                "markview": ["command": "/MV", "args": ["--mcp-project"], "disabled": false],
                "markview-browser": ["command": "/MV", "args": ["--mcp-browser"], "disabled": false],
                "markview-control": ["command": "/MV", "args": ["--mcp-control"], "disabled": false],
                "tolaria": ["command": "node", "args": ["server.js"], "disabled": false],
            ],
        ])

        try AgentMCPServices.setEnabled(false, service: "tolaria", for: agy, env: fixture.env)
        try AgentMCPServices.setEnabled(false, service: "markview-control", for: agy, env: fixture.env)
        let agyServers = try XCTUnwrap((try fixture.readJSON(".gemini/config/mcp_config.json"))["mcpServers"] as? [String: [String: Any]])
        XCTAssertEqual(agyServers["tolaria"]?["disabled"] as? Bool, true)
        XCTAssertEqual(agyServers["markview-control"]?["disabled"] as? Bool, true)
        XCTAssertEqual(agyServers["markview"]?["disabled"] as? Bool, false)

        try AgentMCPServices.setEnabled(true, service: "tolaria", for: agy, env: fixture.env)
        let agyRestored = try XCTUnwrap((try fixture.readJSON(".gemini/config/mcp_config.json"))["mcpServers"] as? [String: [String: Any]])
        XCTAssertEqual(agyRestored["tolaria"]?["disabled"] as? Bool, false)
    }

    // MARK: - Q-004, Q-006, DEC-006: Per-agent isolation & newly discovered services

    func testPerAgentIsolationAndNewlyDiscoveredServicePreservation() throws {
        let fixture = try AgentMCPFixture()
        defer { fixture.cleanup() }

        let copilot = try mcpTool("copilot")
        let claude = try mcpTool("claude")

        // markview-control must NOT appear when not configured for an agent
        let copilotBefore = AgentMCPServices.discoverServices(for: copilot, env: fixture.env)
        XCTAssertNil(copilotBefore.first(where: { $0.name == "markview-control" }))

        // Disable markview-browser only for Copilot
        try AgentMCPServices.setEnabled(false, service: "markview-browser", for: copilot, env: fixture.env)
        XCTAssertFalse(AgentMCPServices.isEnabled("markview-browser", for: copilot, env: fixture.env))
        XCTAssertTrue(AgentMCPServices.isEnabled("markview", for: copilot, env: fixture.env))
        XCTAssertTrue(AgentMCPServices.isEnabled("markview-browser", for: claude, env: fixture.env),
                      "Disabling a service for one agent must not affect other agents")

        // Newly discovered services added AFTER initial configuration keep their agent-configured state (Q-006)
        try fixture.writeJSON(".copilot/mcp-config.json", object: [
            "mcpServers": [
                "newly-added-enabled": ["type": "local", "command": "/bin/echo"],
                "newly-added-disabled": ["type": "local", "command": "/bin/echo"],
                "markview-control": ["type": "local", "command": "/MV", "args": ["--mcp-control"]],
            ],
        ])
        var copilotSettings = try fixture.readJSON(".copilot/settings.json")
        var disabled = copilotSettings["disabledMcpServers"] as? [String] ?? []
        disabled.append("newly-added-disabled")
        copilotSettings["disabledMcpServers"] = disabled
        try fixture.writeJSON(".copilot/settings.json", object: copilotSettings)

        let copilotAfter = AgentMCPServices.discoverServices(for: copilot, env: fixture.env)
        XCTAssertEqual(copilotAfter.first(where: { $0.name == "newly-added-enabled" })?.isEnabled, true)
        XCTAssertEqual(copilotAfter.first(where: { $0.name == "newly-added-disabled" })?.isEnabled, false)
        XCTAssertEqual(copilotAfter.first(where: { $0.name == "markview-control" })?.isEnabled, true)
        XCTAssertEqual(copilotAfter.first(where: { $0.name == "markview-browser" })?.isEnabled, false)
    }
}
