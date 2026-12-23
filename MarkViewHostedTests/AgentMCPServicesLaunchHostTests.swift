import Foundation
import XCTest
@testable import MarkView
import MarkViewCore

/// Legacy switch migration, registration and launch filtering of the agents' MCP services.
extension AgentMCPServicesHostTests {
    // MARK: - I-3 & DEC-004: Legacy agent-wide switch migration

    func testLegacyMigrationWhenSwitchIsOffAndWhenSwitchIsOn() throws {
        let fixture = try AgentMCPFixture()
        defer { fixture.cleanup() }

        let copilot = try mcpTool("copilot")
        let claude = try mcpTool("claude")
        let codex = try mcpTool("codex")
        let cline = try mcpTool("cline")
        let agy = try mcpTool("antigravity")

        try writeRegisteredCopies(fixture)

        // Legacy switches: Copilot, Claude, Codex, Antigravity OFF; Cline ON (with markview-browser already disabled in its config)
        fixture.env.settings.set(false, for: copilot.agentToolsKey)
        fixture.env.settings.set(false, for: claude.agentToolsKey)
        fixture.env.settings.set(false, for: codex.agentToolsKey)
        fixture.env.settings.set(false, for: agy.agentToolsKey)
        fixture.env.settings.set(true, for: cline.agentToolsKey)

        AgentMCPServices.migrateAllIfNeeded(env: fixture.env)

        // Agents whose switch was OFF must have markview and markview-browser disabled in selections AND own configs; third-party untouched
        for offAgent in [copilot, claude, codex, agy] {
            XCTAssertFalse(AgentMCPServices.isEnabled("markview", for: offAgent, env: fixture.env), "\(offAgent.rawValue) markview")
            XCTAssertFalse(AgentMCPServices.isEnabled("markview-browser", for: offAgent, env: fixture.env), "\(offAgent.rawValue) markview-browser")
        }

        try assertOffAgentConfigs(fixture)
        try assertClineStatesPreserved(fixture)
    }

    /// Pre-existing registered MarkView copies + third-party servers for all 5 agents.
    private func writeRegisteredCopies(_ fixture: AgentMCPFixture) throws {
        try fixture.writeJSON(".copilot/mcp-config.json", object: [
            "mcpServers": [
                "markview": ["type": "local", "command": "/MV", "args": ["--mcp-project"]],
                "markview-browser": ["type": "local", "command": "/MV", "args": ["--mcp-browser"]],
                "corp-mcp": ["type": "http", "url": "https://corp.invalid/mcp"],
            ],
        ])
        try fixture.writeJSON(".claude.json", object: [
            "mcpServers": [
                "markview": ["type": "stdio", "command": "/MV", "args": ["--mcp-project"]],
                "markview-browser": ["type": "stdio", "command": "/MV", "args": ["--mcp-browser"]],
                "third-party": ["type": "stdio", "command": "npx"],
            ],
        ])
        try fixture.write(".codex/config.toml", content: """
        [mcp_servers.markview]
        command = "/MV"
        args = ["--mcp-project"]

        [mcp_servers.markview_browser]
        command = "/MV"
        args = ["--mcp-browser"]

        [mcp_servers.third_party]
        command = "npx"
        """)
        try fixture.writeJSON(".cline/data/settings/cline_mcp_settings.json", object: [
            "mcpServers": [
                "markview": ["transport": ["type": "stdio", "command": "/MV"], "disabled": false],
                "markview-browser": ["transport": ["type": "stdio", "command": "/MV"], "disabled": true],
                "third-party": ["transport": ["type": "stdio", "command": "npx"], "disabled": false],
            ],
        ])
        try fixture.writeJSON(".gemini/config/mcp_config.json", object: [
            "mcpServers": [
                "markview": ["command": "/MV", "args": ["--mcp-project"], "disabled": false],
                "markview-browser": ["command": "/MV", "args": ["--mcp-browser"], "disabled": false],
                "third-party": ["command": "npx", "disabled": false],
            ],
        ])
    }

    /// Verify agent configs on disk (external launch behavior).
    private func assertOffAgentConfigs(_ fixture: AgentMCPFixture) throws {
        let copilot = try mcpTool("copilot")
        let copilotDisabled = Set((try fixture.readJSON(".copilot/settings.json"))["disabledMcpServers"] as? [String] ?? [])
        XCTAssertEqual(copilotDisabled, ["markview", "markview-browser"])
        XCTAssertTrue(AgentMCPServices.discoverServices(for: copilot, env: fixture.env).first(where: { $0.name == "corp-mcp" })?.isEnabled == true)

        let claudeServers = try XCTUnwrap((try fixture.readJSON(".claude.json"))["mcpServers"] as? [String: Any])
        XCTAssertNil(claudeServers["markview"])
        XCTAssertNil(claudeServers["markview-browser"])
        XCTAssertNotNil(claudeServers["third-party"])

        let codexParsed = Dictionary(uniqueKeysWithValues: CodexTOMLMCPHelper.parseServers(in: try fixture.readText(".codex/config.toml")).map { ($0.rawName, $0.isEnabled) })
        XCTAssertEqual(codexParsed["markview"], false)
        XCTAssertEqual(codexParsed["markview_browser"], false)
        XCTAssertEqual(codexParsed["third_party"], true)

        let agyServers = try XCTUnwrap((try fixture.readJSON(".gemini/config/mcp_config.json"))["mcpServers"] as? [String: [String: Any]])
        XCTAssertEqual(agyServers["markview"]?["disabled"] as? Bool, true)
        XCTAssertEqual(agyServers["markview-browser"]?["disabled"] as? Bool, true)
        XCTAssertEqual(agyServers["third-party"]?["disabled"] as? Bool, false)
    }

    /// Cline's switch was ON: existing states preserved (markview enabled, markview-browser stays disabled, third-party enabled).
    private func assertClineStatesPreserved(_ fixture: AgentMCPFixture) throws {
        let cline = try mcpTool("cline")
        XCTAssertTrue(AgentMCPServices.isEnabled("markview", for: cline, env: fixture.env))
        XCTAssertFalse(AgentMCPServices.isEnabled("markview-browser", for: cline, env: fixture.env))
        let clineServers = try XCTUnwrap((try fixture.readJSON(".cline/data/settings/cline_mcp_settings.json"))["mcpServers"] as? [String: [String: Any]])
        XCTAssertEqual(clineServers["markview"]?["disabled"] as? Bool, false)
        XCTAssertEqual(clineServers["markview-browser"]?["disabled"] as? Bool, true)
        XCTAssertEqual(clineServers["third-party"]?["disabled"] as? Bool, false)
    }

    // MARK: - I-4 & DEC-005: Connect Agents registration honors selections and reports skipped services

    func testRegistrationHonorsSelectionsAndReportsSkippedServices() async throws {
        let fixture = try AgentMCPFixture(resolveExecutable: { "/fake/bin/\($0.binaryName)" })
        defer { fixture.cleanup() }

        let copilot = try mcpTool("copilot")
        let claude = try mcpTool("claude")
        let codex = try mcpTool("codex")
        let cline = try mcpTool("cline")

        try AgentMCPServices.setEnabled(false, service: "markview-browser", for: copilot, env: fixture.env)
        try AgentMCPServices.setEnabled(false, service: "markview-browser", for: claude, env: fixture.env)
        try AgentMCPServices.setEnabled(false, service: "markview", for: codex, env: fixture.env)
        try AgentMCPServices.setEnabled(false, service: "markview", for: cline, env: fixture.env)

        actor Recorder {
            var commands: [(String, [String])] = []
            func record(_ exe: String, _ args: [String]) { commands.append((exe, args)) }
        }
        let recorder = Recorder()

        let outcomes = await AgentBrowserRegistration.registerAll(
            executable: "/Applications/MarkView.app/Contents/MacOS/MarkView",
            env: fixture.env,
            runCommand: { exe, args in
                await recorder.record(exe, args)
                return CLIToolLocator.RunResult(exitCode: 0, stdout: "", stderr: "")
            }
        )

        let ranCommands = await recorder.commands

        assertSkippedServicesReported(outcomes)
        assertDisabledServersNeverRegistered(ranCommands)
        try assertOnlyEnabledServersWritten(fixture)
        try assertSelectionsPreserved(fixture)

        let summary = AgentBrowserRegistration.formatSummary(outcomes)
        XCTAssertTrue(summary.detail.contains("⊘"))
        XCTAssertTrue(summary.detail.contains("Skipped services remain disabled"))
    }

    /// Skipped services must be reported explicitly.
    private func assertSkippedServicesReported(_ outcomes: [AgentBrowserRegistration.Outcome]) {
        XCTAssertTrue(outcomes.contains { $0.agent == "Copilot (browser tools)" && $0.status == .skipped && $0.detail.contains("markview-browser") })
        XCTAssertTrue(outcomes.contains { $0.agent == "Copilot (project tools)" && $0.status == .registered })
        XCTAssertTrue(outcomes.contains { $0.agent == "Claude Code (browser tools)" && $0.status == .skipped })
        XCTAssertTrue(outcomes.contains { $0.agent == "Claude Code (project tools)" && $0.status == .registered })
        XCTAssertTrue(outcomes.contains { $0.agent == "Codex (project tools)" && $0.status == .skipped })
        XCTAssertTrue(outcomes.contains { $0.agent == "Codex (browser tools)" && $0.status == .registered })
        XCTAssertTrue(outcomes.contains { $0.agent == "Cline (project tools)" && $0.status == .skipped })
        XCTAssertTrue(outcomes.contains { $0.agent == "Cline (browser tools)" && $0.status == .registered })
    }

    /// CLI registration must never have been invoked for disabled servers.
    private func assertDisabledServersNeverRegistered(_ ranCommands: [(String, [String])]) {
        XCTAssertFalse(ranCommands.contains { $0.0.hasSuffix("/claude") && $0.1.contains("markview-browser") })
        XCTAssertTrue(ranCommands.contains { $0.0.hasSuffix("/claude") && $0.1.contains("add") && $0.1.contains("markview") })
        XCTAssertFalse(ranCommands.contains { $0.0.hasSuffix("/codex") && $0.1.contains("markview") })
        XCTAssertTrue(ranCommands.contains { $0.0.hasSuffix("/codex") && $0.1.contains("add") && $0.1.contains("markview_browser") })
    }

    /// JSON registration must have written only the enabled MarkView service.
    private func assertOnlyEnabledServersWritten(_ fixture: AgentMCPFixture) throws {
        let copilotMCP = try XCTUnwrap((try fixture.readJSON(".copilot/mcp-config.json"))["mcpServers"] as? [String: Any])
        XCTAssertNotNil(copilotMCP["markview"])
        XCTAssertNil(copilotMCP["markview-browser"], "Skipped service must not be written into ~/.copilot/mcp-config.json")

        let clineMCP = try XCTUnwrap((try fixture.readJSON(".cline/data/settings/cline_mcp_settings.json"))["mcpServers"] as? [String: Any])
        XCTAssertNil(clineMCP["markview"], "Skipped service must not be written into cline_mcp_settings.json")
        XCTAssertNotNil(clineMCP["markview-browser"])
    }

    /// Saved selections must still be preserved after registration, and skipped services stay excluded at launch.
    private func assertSelectionsPreserved(_ fixture: AgentMCPFixture) throws {
        let copilot = try mcpTool("copilot")
        let codex = try mcpTool("codex")
        XCTAssertFalse(AgentMCPServices.isEnabled("markview-browser", for: copilot, env: fixture.env))
        XCTAssertTrue(AgentMCPServices.isEnabled("markview", for: copilot, env: fixture.env))
        XCTAssertFalse(AgentMCPServices.isEnabled("markview", for: codex, env: fixture.env))
        XCTAssertTrue(AgentMCPServices.isEnabled("markview-browser", for: codex, env: fixture.env))
    }

    // MARK: - Launch filtering, policy block parsing, and unreadable config handling

    func testLaunchFilteringPolicyBlockAndCorruptConfigHandling() throws {
        let fixture = try AgentMCPFixture()
        defer { fixture.cleanup() }

        let copilot = try mcpTool("copilot")
        try AgentMCPServices.setEnabled(false, service: "markview-browser", for: copilot, env: fixture.env)

        let candidates = [
            AgentMCPServer(name: "markview-browser", tomlName: "markview_browser", flag: "--mcp-browser", label: "browser", command: "/MV", args: ["--mcp-browser"]),
            AgentMCPServer(name: "markview", tomlName: "markview", flag: "--mcp-project", label: "project", command: "/MV", args: ["--mcp-project"]),
        ]
        let enabled = AgentMCPServices.enabledServers(from: candidates, for: copilot, env: fixture.env)
        XCTAssertEqual(enabled.map(\.name), ["markview"])

        let launchArgs = try XCTUnwrap(copilot.provider.mcpLaunchArguments(for: enabled, quote: { $0 }))
        let joined = launchArgs.joined(separator: " ")
        XCTAssertTrue(joined.contains("\"markview\""))
        XCTAssertFalse(joined.contains("markview-browser"))

        // Policy block parsing recognizes specific blocked MarkView servers without matching unrelated servers
        XCTAssertEqual(BrowserAgentTools.blockedPolicyServer(in: "MCP server was blocked by policy: \"markview-browser\""), "markview-browser")
        XCTAssertEqual(BrowserAgentTools.blockedPolicyServer(in: "1 MCP server was blocked by policy: 'markview' (Not found in registry)"), "markview")
        XCTAssertEqual(BrowserAgentTools.blockedPolicyServer(in: "MCP server was blocked by policy: 'markview-control'"), "markview-control")
        XCTAssertNil(BrowserAgentTools.blockedPolicyServer(in: "MCP server was blocked by policy: \"github\""))
        XCTAssertNil(BrowserAgentTools.blockedPolicyServer(in: "markview-browser ready"))

        // Unreadable JSON config fails safely without overwriting or drifting saved selection
        let corruptRaw = "{not valid json"
        try fixture.write(".copilot/settings.json", content: corruptRaw)
        XCTAssertThrowsError(try AgentMCPServices.setEnabled(false, service: "markview", for: copilot, env: fixture.env)) { error in
            XCTAssertTrue(error is MCPConfigError)
        }
        XCTAssertEqual(try fixture.readText(".copilot/settings.json"), corruptRaw, "Corrupt config file must remain untouched")
        XCTAssertTrue(AgentMCPServices.isEnabled("markview", for: copilot, env: fixture.env), "Failed update must not silently save selection")
    }

    // MARK: - Real CLI verification in isolated homes (when codex / copilot CLIs are present)

    func testRealCLIExternalLaunchVerificationWhenInstalled() async throws {
        let fixture = try AgentMCPFixture()
        defer { fixture.cleanup() }

        let codex = try mcpTool("codex")
        if let codexPath = CLIToolLocator.resolve(codex) {
            try fixture.write(".codex/config.toml", content: """
            [mcp_servers.alpha]
            command = "/bin/echo"
            args = ["alpha"]

            [mcp_servers.markview-control]
            command = "/bin/echo"
            args = ["control"]
            """)
            try AgentMCPServices.setEnabled(false, service: "alpha", for: codex, env: fixture.env)
            try AgentMCPServices.setEnabled(false, service: "markview-control", for: codex, env: fixture.env)
            let afterDisable = await codex.provider.mcpConfig?.discoverFromCLI(executable: codexPath, home: fixture.home) ?? []
            XCTAssertEqual(afterDisable.first(where: { $0.name == "alpha" })?.isEnabled, false)
            XCTAssertEqual(afterDisable.first(where: { $0.name == "markview-control" })?.isEnabled, false)

            try AgentMCPServices.setEnabled(true, service: "alpha", for: codex, env: fixture.env)
            let afterEnable = await codex.provider.mcpConfig?.discoverFromCLI(executable: codexPath, home: fixture.home) ?? []
            XCTAssertEqual(afterEnable.first(where: { $0.name == "alpha" })?.isEnabled, true)
            XCTAssertEqual(afterEnable.first(where: { $0.name == "markview-control" })?.isEnabled, false)
        }

        let copilot = try mcpTool("copilot")
        if let copilotPath = CLIToolLocator.resolve(copilot) {
            try fixture.writeJSON(".copilot/mcp-config.json", object: [
                "mcpServers": [
                    "alpha": ["type": "local", "command": "/bin/echo", "args": ["hi"], "tools": ["*"]],
                    "markview-control": ["type": "local", "command": "/bin/echo", "args": ["ctl"], "tools": ["*"]],
                ],
            ])
            try AgentMCPServices.setEnabled(false, service: "alpha", for: copilot, env: fixture.env)
            try AgentMCPServices.setEnabled(false, service: "markview-control", for: copilot, env: fixture.env)
            try AgentMCPServices.setEnabled(false, service: "github-mcp-server", for: copilot, env: fixture.env)
            let afterDisable = await copilot.provider.mcpConfig?.discoverFromCLI(executable: copilotPath, home: fixture.home) ?? []
            XCTAssertEqual(afterDisable.first(where: { $0.name == "alpha" })?.isEnabled, false)
            XCTAssertEqual(afterDisable.first(where: { $0.name == "markview-control" })?.isEnabled, false)
            XCTAssertEqual(afterDisable.first(where: { $0.name == "github-mcp-server" })?.isEnabled, false)

            try AgentMCPServices.setEnabled(true, service: "alpha", for: copilot, env: fixture.env)
            let afterEnable = await copilot.provider.mcpConfig?.discoverFromCLI(executable: copilotPath, home: fixture.home) ?? []
            XCTAssertEqual(afterEnable.first(where: { $0.name == "alpha" })?.isEnabled, true)
            XCTAssertEqual(afterEnable.first(where: { $0.name == "markview-control" })?.isEnabled, false)
        }
    }
}
