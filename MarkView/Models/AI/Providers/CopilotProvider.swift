import Foundation
#if canImport(MarkViewCore)
import MarkViewCore
#endif

/// GitHub Copilot CLI 1.x (`copilot`), driven over the Agent Client Protocol (`ACPAssistant`).
struct CopilotProvider: AssistantProvider, AssistantACPSupport {
    let id = "copilot"
    let displayName = "Copilot"
    let binaryName = "copilot"
    let authStatusArgs: [String] = []
    let loginCommand = "login"
    let fullAccessArgs = ["--allow-all"]
    /// /fleet only tells the agent to split the work into todos and run the independent ones as parallel subagents; no setting turns it
    /// on, and it does not work over ACP (`copilot help parallel-work`, Copilot CLI 1.0.114, 2026-11-26).
    let parallelWork: AssistantParallelWork? = AssistantParallelWork(
        mechanism: "parallel subagents, as /fleet does (split the work into todos and run the independent ones as subagents)")
    let continueArgs = ["--continue"]
    let terminalIcon = "airplane"
    var usage: (any AssistantUsageSupport)? { CopilotUsage() }
    var activity: (any AssistantActivitySupport)? { CopilotActivity() }
    /// An organisation's policy may allow only listed MCP servers; Copilot then says so at every start (BUG-025).
    let reportsMCPPolicyBlock = true
    let fixesBugsAsGoal = true

    /// `/autopilot <objective>` sets an autopilot objective, which Copilot works on without waiting for the person (Copilot CLI
    /// 1.0.114, `copilot help commands`).
    func goalPrompt(_ objective: String, closing: String) -> String { "/autopilot \(objective)" }

    var acp: (any AssistantACPSupport)? { self }

    func modelOptions() -> [AIModelOption] {
        [AIModelOption(id: "", name: "Default", detail: "Copilot's configured model")] + AssistantModelCache.cached(id)
    }

    func launchProfile(effort: String?, server: AgentMCPServer?) -> ACPLaunchProfile {
        // Only these tools exist for the model: no shell, no edits, no web, no subagents.
        var arguments = ["--acp", "--no-auto-update", "--no-ask-user", "--disable-builtin-mcps",
                         "--no-custom-instructions"]
        if let effort { arguments += ["--reasoning-effort", effort] }
        // Copilot starts the servers of its command line, not those of `session/new` (1.0, checked live 2026-12-24).
        if let server { arguments += mcpLaunchArguments(for: [server], quote: { $0 }) ?? [] }
        arguments += ["--available-tools", "view", "grep", "glob"]
        if let server { arguments += AssistantCallTools.names.map { "\(server.name)-\($0)" } }
        return ACPLaunchProfile(arguments: arguments, readOnlyMode: nil, noticePrefix: "Info: Disabled tools:")
    }

    /// Copilot lists models per account, so a list means signed in.
    var probe: ACPProbeProfile {
        ACPProbeProfile(minimumMajorVersion: 1, installCommand: "npm i -g @github/copilot@latest",
                        silentExitMessage: nil, modelListImpliesSignedIn: true)
    }

    func mcpLaunchArguments(for servers: [AgentMCPServer], quote: (String) -> String) -> [String]? {
        let config: [String: Any] = ["mcpServers": Dictionary(uniqueKeysWithValues: servers.map {
            ($0.name, ["type": "local", "command": $0.command, "args": $0.args, "tools": ["*"], "timeout": AgentMCPServer.callTimeout * 1_000] as [String: Any]) })]
        guard let data = try? JSONSerialization.data(withJSONObject: config, options: [.withoutEscapingSlashes]),
              let json = String(data: data, encoding: .utf8) else { return [] }
        return ["--additional-mcp-config", quote(json)]
    }

    /// An entry in `~/.copilot/mcp-config.json`, written by Connect Agents (a terminal gets its servers per session).
    var mcp: AssistantMCPRegistration? {
        .jsonFile(.init(
            relativePath: ".copilot/mcp-config.json",
            entry: { executable, server in ["type": "local", "command": executable, "args": [server.flag], "tools": ["*"], "timeout": AgentMCPServer.callTimeout * 1_000] },
            isCurrent: { _, _ in true },
            checkedAtStart: false))
    }

    var mcpConfig: (any AssistantMCPConfigAdapter)? { CopilotMCPConfigAdapter() }

    let skillPath: String? = ".copilot/skills/markview/SKILL.md"
    let instructionFiles = [".github/copilot-instructions.md"]
}

/// Copilot CLI stores user MCP servers in `~/.copilot/mcp-config.json` and disabled server names
/// (for both user and built-in servers) in `~/.copilot/settings.json` under `disabledMcpServers`.
private struct CopilotMCPConfigAdapter: AssistantMCPConfigAdapter {
    private static func mcpConfigURL(home: URL) -> URL {
        home.appendingPathComponent(".copilot/mcp-config.json")
    }

    private static func settingsURL(home: URL) -> URL {
        home.appendingPathComponent(".copilot/settings.json")
    }

    func discoverFromFiles(home: URL, stash: MCPDisabledServerStash) -> [DiscoveredAgentMCPServer] {
        let settingsRoot = (try? JSONMCPConfigHelper.readRoot(from: Self.settingsURL(home: home))) ?? [:]
        let disabled = Set(settingsRoot["disabledMcpServers"] as? [String] ?? [])

        var discovered: [String: DiscoveredAgentMCPServer] = [:]
        if let mcpRoot = try? JSONMCPConfigHelper.readRoot(from: Self.mcpConfigURL(home: home)),
           let servers = mcpRoot["mcpServers"] as? [String: Any] {
            for name in servers.keys.sorted() where servers[name] is [String: Any] {
                discovered[name] = DiscoveredAgentMCPServer(
                    name: name,
                    isEnabled: !disabled.contains(name),
                    detail: "~/.copilot/mcp-config.json"
                )
            }
        }
        // Surface any server listed in `disabledMcpServers` that isn't in mcp-config.json (e.g. a disabled built-in server).
        for name in disabled.sorted() where discovered[name] == nil {
            let isLaunchMarkView = AgentMCPServer.launchServiceNames.contains(name)
            discovered[name] = DiscoveredAgentMCPServer(
                name: name,
                isEnabled: false,
                detail: "~/.copilot/settings.json",
                management: .init(isBuiltin: !isLaunchMarkView)
            )
        }
        return discovered.values.sorted { $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending }
    }

    func discoverFromCLI(executable: String, home: URL) async -> [DiscoveredAgentMCPServer] {
        #if canImport(MarkViewCore)
        let copilotHome = home.appendingPathComponent(".copilot").path
        let spec = SubprocessSpec(
            executable: executable,
            arguments: ["mcp", "list", "--json"],
            cwd: home,
            timeout: 10
        ).with { $0.environment = ["COPILOT_HOME": copilotHome] }
        let result = await Subprocess.run(spec)
        guard result.succeeded,
              let data = result.stdout.data(using: .utf8),
              let root = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let servers = root["mcpServers"] as? [String: Any] else {
            return []
        }
        var found: [DiscoveredAgentMCPServer] = []
        for name in servers.keys.sorted() {
            guard let entry = servers[name] as? [String: Any] else { continue }
            let source = (entry["source"] as? String) ?? "user"
            // Skip workspace-scoped servers so the per-Mac configuration stays independent of CWD.
            if source == "workspace" { continue }
            let enabled = (entry["enabled"] as? Bool) ?? true
            let isBuiltin = source != "user"
            let detail: String
            switch source {
            case "user": detail = "~/.copilot/mcp-config.json"
            case "builtin": detail = "Copilot built-in"
            case "plugin": detail = "Copilot plugin"
            default: detail = "Copilot (\(source))"
            }
            found.append(DiscoveredAgentMCPServer(
                name: name,
                isEnabled: enabled,
                detail: detail,
                management: .init(isBuiltin: isBuiltin)
            ))
        }
        return found
        #else
        return []
        #endif
    }

    func setEnabled(_ enabled: Bool, serverName: String, home: URL, stash: MCPDisabledServerStash) throws {
        let file = Self.settingsURL(home: home)
        if enabled && !FileManager.default.fileExists(atPath: file.path) {
            return
        }
        var root = try JSONMCPConfigHelper.readRoot(from: file)
        var disabled = root["disabledMcpServers"] as? [String] ?? []
        if enabled {
            let before = disabled.count
            disabled.removeAll { $0 == serverName }
            guard disabled.count != before else { return }
        } else {
            guard !disabled.contains(serverName) else { return }
            disabled.append(serverName)
        }
        if disabled.isEmpty {
            root.removeValue(forKey: "disabledMcpServers")
        } else {
            root["disabledMcpServers"] = disabled
        }
        try JSONMCPConfigHelper.writeRoot(root, to: file)
    }
}

// MARK: - Activity

/// What Copilot is doing: the last finished turn of the folder in `~/.copilot/session-store.db`.
struct CopilotActivity: AssistantActivitySupport {
    func read(_ request: ActivityRequest) -> ActivityRead? {
        guard let turn = AgentActivityLog.copilotTurn(directory: request.directory) else { return nil }
        return ActivityRead(source: request.directory, size: 0, date: Date(),
                            activity: AgentActivityParser.copilot(userMessage: turn.user, response: turn.response, busy: request.printing))
    }
}
