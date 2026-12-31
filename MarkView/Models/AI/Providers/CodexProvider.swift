import Foundation
#if canImport(MarkViewCore)
import MarkViewCore
#endif

/// Codex (`codex`).
struct CodexProvider: AssistantProvider {
    let id = "codex"
    let displayName = "Codex"
    let binaryName = "codex"
    let authStatusArgs = ["login", "status"]
    let loginCommand = "login"
    let fullAccessArgs = ["--dangerously-bypass-approvals-and-sandbox"]
    /// Codex starts subagents only after a direct request; they are on by default and inherit the parent session's sandbox and
    /// approvals (docs and Codex 0.172, 2026-11-26).
    let parallelWork: AssistantParallelWork? = AssistantParallelWork(
        mechanism: "Codex subagents spawned from this session (they keep its permissions)")
    let continueArgs = ["resume", "--last"]
    let modelFlag = "-m"
    let defaultXRayModel = "gpt-5.6-luna"
    let terminalIcon = "chevron.left.forwardslash.chevron.right"
    let canSearchWeb = true
    let fixesBugsAsGoal = true
    var launchCapabilities: AgentLaunchCapabilities {
        AgentLaunchCapabilities(
            backgroundWebSearch: true,
            enforcesWebOptOutAtCLI: true,
            backgroundImages: true,
            backgroundStructuredOutput: true,
            backgroundReportsCostUSD: false,
            interactiveDelegation: true,
            remoteWork: true
        )
    }
    var usage: (any AssistantUsageSupport)? { CodexUsage() }
    var activity: (any AssistantActivitySupport)? { CodexActivity() }
    var completion: (any AssistantCompletionSupport)? { self }
    var remote: (any AssistantRemoteSupport)? { self }

    /// `/goal [<objective>|clear|edit|pause|resume]` (Codex 0.172). An objective over 4000 characters is written by the TUI to
    /// `goal-objective.md` and the goal becomes a reference to that file, so a long bug basket still fits.
    func goalPrompt(_ objective: String, closing: String) -> String { "/goal \(objective)" }

    func loginState(stdout: String, stderr: String) -> Bool? {
        // `codex login status` prints e.g. "Logged in using ChatGPT".
        let output = stdout + stderr
        if output.localizedCaseInsensitiveContains("not logged in") { return false }
        if output.localizedCaseInsensitiveContains("logged in") { return true }
        return nil
    }

    func modelOptions() -> [AIModelOption] {
        let configured = configuredModel()
        let fallback = AIModelOption(
            id: "", name: configured.map { "Default (\($0))" } ?? "Default",
            detail: configured.map { "\($0) (from ~/.codex/config.toml)" } ?? "Codex's configured model"
        )
        return [fallback] + catalog()
    }

    /// Top-level `model = "..."` from Codex's config, used to label "Default".
    func configuredModel() -> String? {
        let url = Self.home.appendingPathComponent("config.toml")
        guard let text = try? String(contentsOf: url, encoding: .utf8) else { return nil }
        for rawLine in text.components(separatedBy: .newlines) {
            let line = rawLine.trimmingCharacters(in: .whitespaces)
            if line.hasPrefix("[") { break }  // past the top-level table
            guard line.hasPrefix("model"),
                  let eq = line.firstIndex(of: "="),
                  line[..<eq].trimmingCharacters(in: .whitespaces) == "model" else { continue }
            let value = line[line.index(after: eq)...]
                .trimmingCharacters(in: CharacterSet.whitespaces.union(CharacterSet(charactersIn: "\"'")))
            return value.isEmpty ? nil : value
        }
        return nil
    }

    private static var home: URL {
        FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent(".codex")
    }

    /// Models Codex itself lists in its picker, from the cache the CLI maintains (~350 KB of JSON).
    private func catalog() -> [AIModelOption] {
        let url = Self.home.appendingPathComponent("models_cache.json")
        guard let data = try? Data(contentsOf: url),
              let root = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let models = root["models"] as? [[String: Any]] else { return [] }
        return models
            .filter { ($0["visibility"] as? String) == "list" }
            .sorted { ($0["priority"] as? Int ?? .max) < ($1["priority"] as? Int ?? .max) }
            .compactMap { model in
                guard let slug = model["slug"] as? String, !slug.isEmpty else { return nil }
                return AIModelOption(
                    id: slug,
                    name: model["display_name"] as? String ?? slug,
                    detail: model["description"] as? String ?? ""
                )
            }
    }

    // MARK: Session log

    /// `~/.codex/sessions/YYYY/MM/DD/*.jsonl`: `turn_context` lines carry the model and cwd.
    func answeredModel(in directory: URL, since: Date) -> String? {
        let root = Self.home.appendingPathComponent("sessions", isDirectory: true)
        let path = directory.standardizedFileURL.path
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = .current
        // The day folders of `since` and today (a session may cross midnight).
        let days = Set([since, Date()].map { calendar.dateComponents([.year, .month, .day], from: $0) })
        let folders = days.compactMap { day -> URL? in
            guard let y = day.year, let m = day.month, let d = day.day else { return nil }
            return root.appendingPathComponent(String(format: "%04d/%02d/%02d", y, m, d), isDirectory: true)
        }
        for file in AssistantSessionLog.recentFiles(in: folders, since: since) {
            let lines = AssistantSessionLog.lines(of: file)
            // A one-shot run in the same folder (X-Ray, a feature's assistant) is not the terminal's reply.
            if let meta = lines.first, Self.isOneShotRollout(meta) { continue }
            for object in lines where object["type"] as? String == "turn_context" {
                guard let date = AssistantSessionLog.timestamp(object), date >= since,
                      let payload = object["payload"] as? [String: Any],
                      (payload["cwd"] as? String).map({ URL(fileURLWithPath: $0).standardizedFileURL.path }) == path,
                      let model = payload["model"] as? String, !model.isEmpty else { continue }
                return model
            }
        }
        return nil
    }

    // MARK: MarkView's MCP servers

    func mcpLaunchArguments(for servers: [AgentMCPServer], quote: (String) -> String) -> [String]? {
        let toml = { (text: String) in "\"" + text.replacingOccurrences(of: "\\", with: "\\\\").replacingOccurrences(of: "\"", with: "\\\"") + "\"" }
        return servers.flatMap { server in
            ["-c", quote("mcp_servers.\(server.tomlName).command=" + toml(server.command)),
             "-c", quote("mcp_servers.\(server.tomlName).args=[" + server.args.map(toml).joined(separator: ",") + "]"),
             "-c", quote("mcp_servers.\(server.tomlName).tool_timeout_sec=\(AgentMCPServer.callTimeout)")]
        }
    }

    /// Servers in `~/.codex/config.toml`, added with Codex's own command (under a TOML-safe name).
    var mcp: AssistantMCPRegistration? {
        .commands(.init(
            remove: { ["mcp", "remove", $0.tomlName] },
            add: { server, executable in ["mcp", "add", server.tomlName, "--", executable, server.flag] },
            location: "~/.codex/config.toml"))
    }

    var mcpConfig: (any AssistantMCPConfigAdapter)? { CodexMCPConfigAdapter() }

    let skillPath: String? = ".codex/skills/markview/SKILL.md"
}

/// Codex stores MCP servers in `~/.codex/config.toml` under `[mcp_servers.<name>]` and honors `enabled = false`.
private struct CodexMCPConfigAdapter: AssistantMCPConfigAdapter {
    private static func configURL(home: URL) -> URL {
        home.appendingPathComponent(".codex/config.toml")
    }

    func canonicalName(for rawName: String) -> String {
        rawName == AgentMCPServer.markviewBrowserTomlName ? AgentMCPServer.markviewBrowserName : rawName
    }

    private func configKeys(for canonicalName: String) -> Set<String> {
        if canonicalName == AgentMCPServer.markviewBrowserName {
            return [AgentMCPServer.markviewBrowserTomlName, AgentMCPServer.markviewBrowserName]
        }
        return [canonicalName]
    }

    func discoverFromFiles(home: URL, stash: MCPDisabledServerStash) -> [DiscoveredAgentMCPServer] {
        let file = Self.configURL(home: home)
        guard let text = try? String(contentsOf: file, encoding: .utf8) else { return [] }
        let parsed = CodexTOMLMCPHelper.parseServers(in: text)
        var byCanonical: [String: DiscoveredAgentMCPServer] = [:]
        for item in parsed {
            let name = canonicalName(for: item.rawName)
            if let existing = byCanonical[name] {
                byCanonical[name] = DiscoveredAgentMCPServer(
                    name: name,
                    rawName: existing.rawName,
                    isEnabled: existing.isEnabled && item.isEnabled,
                    detail: "~/.codex/config.toml"
                )
            } else {
                byCanonical[name] = DiscoveredAgentMCPServer(
                    name: name,
                    rawName: item.rawName,
                    isEnabled: item.isEnabled,
                    detail: "~/.codex/config.toml"
                )
            }
        }
        return byCanonical.values.sorted { $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending }
    }

    func discoverFromCLI(executable: String, home: URL) async -> [DiscoveredAgentMCPServer] {
        #if canImport(MarkViewCore)
        let codexHome = home.appendingPathComponent(".codex").path
        let spec = SubprocessSpec(
            executable: executable,
            arguments: ["mcp", "list", "--json"],
            cwd: home,
            timeout: 10
        ).with { $0.environment = ["CODEX_HOME": codexHome] }
        let result = await Subprocess.run(spec)
        guard result.succeeded,
              let data = result.stdout.data(using: .utf8),
              let entries = try? JSONSerialization.jsonObject(with: data) as? [[String: Any]] else {
            return []
        }
        let configured = Set(discoverFromFiles(home: home, stash: MCPDisabledServerStash()).map(\.name))
        return entries.compactMap { entry in
            guard let raw = entry["name"] as? String, !raw.isEmpty else { return nil }
            let name = canonicalName(for: raw)
            let enabled = (entry["enabled"] as? Bool) ?? true
            let inConfig = configured.contains(name)
            return DiscoveredAgentMCPServer(
                name: name,
                rawName: raw,
                isEnabled: enabled,
                detail: inConfig ? "~/.codex/config.toml" : "Codex plugin",
                management: .init(isBuiltin: !inConfig, canToggle: inConfig,
                                  note: inConfig ? nil : "Managed by a Codex plugin outside ~/.codex/config.toml.")
            )
        }
        #else
        return []
        #endif
    }

    func setEnabled(_ enabled: Bool, serverName: String, home: URL, stash: MCPDisabledServerStash) throws {
        let file = Self.configURL(home: home)
        guard FileManager.default.fileExists(atPath: file.path) else { return }
        let text: String
        do {
            text = try String(contentsOf: file, encoding: .utf8)
        } catch {
            throw MCPConfigError.unreadableFile(path: file.path, reason: error.localizedDescription)
        }
        let result = CodexTOMLMCPHelper.updatingEnabled(enabled, forKeys: configKeys(for: serverName), in: text)
        guard result.changed else { return }
        #if canImport(MarkViewCore)
        do {
            try AtomicFile.write(result.updated, to: file)
        } catch {
            throw MCPConfigError.writeFailed(path: file.path, reason: error.localizedDescription)
        }
        #endif
    }
}

// MARK: - One-shot run

/// `codex exec --json` in its read-only sandbox; a schema answer comes back as the message text.
extension CodexProvider: AssistantCompletionSupport {
    /// What a run that may read the folder is told: Codex starts subagents only when it is asked to (codex 0.172).
    static let oneShotSubagents = "Where answering needs independent parts of the folder read (different files, modules or "
        + "questions), start subagents to read them at the same time and answer from what they return; read the files yourself "
        + "when a few are enough."

    func launch(_ request: CompletionLaunchRequest) throws -> CompletionLaunch {
        // A run that may read the folder keeps its session, so the subagents it starts for independent parts can load it (an
        // `--ephemeral` run keeps none, and every spawn fails with "no rollout"); `CLICompletion` deletes the session when the run
        // ends. A run without files, or one asked to start none, keeps no session and its subagent tools are off.
        let keepsSession = request.readableFolder != nil && request.subagents
        // Explicitly disable web search when `allowWeb` is false so user config.toml cannot bypass repository opt-out.
        var arguments = request.allowWeb ? ["--search"] : ["-c", "web_search=\"disabled\""]
        if !keepsSession { arguments += ["-c", "agents.enabled=false"] }
        if let server = request.callServer {
            // Nobody can approve a tool in this run, and a question waits for the person for as long as they need.
            arguments += (mcpLaunchArguments(for: [server], quote: { $0 }) ?? [])
                + ["-c", "mcp_servers.\(server.tomlName).default_tools_approval_mode=\"approve\""]
        }
        arguments.append("exec")
        arguments += request.images.flatMap { ["-i", $0.path] }
        arguments += ["--sandbox", "read-only", "--skip-git-repo-check"]
        if !keepsSession { arguments.append("--ephemeral") }
        arguments += ["--json", "--color", "never", "-C", request.workDir.path]
        arguments += modelArgs(request.model)
        if let effort = request.effort { arguments += ["-c", "model_reasoning_effort=\(effort)"] }
        var files: [URL] = []
        if let schema = request.jsonSchema {
            let url = request.scratchDirectory().appendingPathComponent("schema-\(UUID().uuidString).json")
            try AtomicFile.write(CompletionJSON.string(Self.strictSchema(schema)), to: url)
            files.append(url)
            arguments += ["--output-schema", url.path]
        }
        arguments.append("-")  // read the prompt from stdin
        // Codex has no system-prompt flag; the instructions lead the prompt.
        let instructions = [request.systemPrompt, keepsSession ? Self.oneShotSubagents : nil].compactMap { $0 }
        var input = request.prompt
        if !instructions.isEmpty {
            input = "<instructions>\n\(instructions.joined(separator: "\n\n"))\n</instructions>\n\n\(request.prompt)"
        }
        return CompletionLaunch(arguments: arguments, input: input, temporaryFiles: files, keepsSession: keepsSession)
    }

    func makeParser() -> any CompletionStreamParser { CodexStreamParser() }

    /// `codex delete --force` removes the session with the sessions of its subagents (files and state rows; it asks for a
    /// confirmation without `--force`).
    func deleteSessionArguments(_ id: String) -> [String]? { ["delete", "--force", id] }

    /// A rollout `rollout-<time>-<id>.jsonl` under `~/.codex/sessions` or `archived_sessions`.
    func storesSession(_ id: String) -> Bool {
        let suffix = "-\(id).jsonl"
        return ["sessions", "archived_sessions"].contains { folder in
            let root = Self.home.appendingPathComponent(folder, isDirectory: true)
            guard let files = FileManager.default.enumerator(at: root, includingPropertiesForKeys: nil) else { return false }
            return files.contains { ($0 as? URL)?.lastPathComponent.hasSuffix(suffix) == true }
        }
    }

    /// A rollout written by `codex exec` (a one-shot run or one of its subagents), not by the interactive CLI of a terminal: its
    /// first line, `session_meta`, names the `codex_exec` originator.
    static func isOneShotRollout(_ sessionMeta: [String: Any]) -> Bool {
        (sessionMeta["payload"] as? [String: Any])?["originator"] as? String == "codex_exec"
    }

    /// A rollout a session's subagent writes (`source` names the thread that spawned it), not the session's own.
    static func isSubagentRollout(_ sessionMeta: [String: Any]) -> Bool {
        ((sessionMeta["payload"] as? [String: Any])?["source"] as? [String: Any])?["subagent"] != nil
    }

    /// The session a rollout's calls belong to, from its first line: `session_id` is the rollout's own id, and for a subagent's
    /// rollout the id of the session that spawned it. A CLI that writes no `session_id` names the spawning thread, or itself.
    static func rolloutSession(_ sessionMeta: [String: Any]) -> String? {
        guard sessionMeta["type"] as? String == "session_meta", let payload = sessionMeta["payload"] as? [String: Any] else { return nil }
        let spawn = ((payload["source"] as? [String: Any])?["subagent"] as? [String: Any])?["thread_spawn"] as? [String: Any]
        let named = [payload["session_id"], spawn?["parent_thread_id"], payload["id"]].compactMap { $0 as? String }.first { !$0.isEmpty }
        return named
    }

    /// The model of the newest turn in a rollout's `lines` (oldest first) that began at or after `since`: Codex writes a turn's
    /// settings, its model included, when the turn starts, so a `/model` switch shows from the next turn on.
    static func runningModel(lines: [Data], since: Date?) -> String? {
        for data in lines.reversed() {
            guard let object = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any],
                  object["type"] as? String == "turn_context",
                  let model = (object["payload"] as? [String: Any])?["model"] as? String, !model.isEmpty else { continue }
            if let since, let date = AgentActivityParser.date(object["timestamp"]), date < since { return nil }
            return model
        }
        return nil
    }

    /// Codex (OpenAI structured outputs) accepts only strict schemas: every object
    /// closes `additionalProperties` and lists all of its properties as required.
    /// An open object with no declared properties cannot be expressed and becomes an
    /// empty object — declare the keys you need in the schema itself.
    static func strictSchema(_ schema: Any) -> Any {
        if let array = schema as? [Any] { return array.map(strictSchema) }
        guard var object = schema as? [String: Any] else { return schema }
        for (key, value) in object where value is [String: Any] || value is [Any] {
            object[key] = strictSchema(value)
        }
        if object["type"] as? String == "object" || object["properties"] != nil {
            let properties = object["properties"] as? [String: Any] ?? [:]
            object["properties"] = properties
            object["additionalProperties"] = false
            object["required"] = Array(properties.keys).sorted()
        }
        return object
    }
}

/// Codex's `--json` events: items (commands, reasoning, web searches, the agent message) and turn results.
private final class CodexStreamParser: CompletionStreamParser {
    /// Last Codex "error" event; fatal only if no answer arrives.
    private(set) var warning: String?

    func handle(_ json: [String: Any], output: inout CompletionOutput, sink: CompletionSink) {
        guard let type = json["type"] as? String else { return }
        // An event without its item reads as an empty one, which says nothing.
        let item = json["item"] as? [String: Any] ?? [:]
        switch type {
        case "thread.started":
            if let id = json["thread_id"] as? String { sink.onSession?(id) }
        case "item.started":
            if let activity = Self.startedActivity(item) { sink.onActivity?(activity) }
        case "item.completed":
            completed(item, output: &output, sink: sink)
        case "turn.completed":
            Self.recordUsage(of: json, in: &output)
        case "turn.failed":
            let error = json["error"] as? [String: Any]
            output.errorMessage = Self.readableError(error?["message"] as? String ?? "the turn failed")
        case "error":
            // Also used for non-fatal warnings (e.g. missing model metadata); only
            // `turn.failed` ends the run. Kept to explain an empty answer.
            warning = Self.readableError(json["message"] as? String ?? "unknown error")
        default:
            break
        }
    }

    /// Codex names no model in the stream, so the turn's tokens are the run's own. Its `input_tokens` is the whole input: the
    /// cached part is inside it (in its session logs `total_tokens` is `input_tokens` plus `output_tokens`).
    private static func recordUsage(of turn: [String: Any], in output: inout CompletionOutput) {
        output.usage.requests += 1
        guard let usage = turn["usage"] as? [String: Any] else { return }
        output.usage.tokens[""] = CodexProvider.tokens(usage)
    }

    private static func startedActivity(_ item: [String: Any]) -> CompletionActivity? {
        switch item["type"] as? String {
        case "command_execution": return (item["command"] as? String).map { .run($0) }
        case "reasoning": return .thinking
        case "web_search": return searchActivity(item)
        default: return nil
        }
    }

    private static func searchActivity(_ item: [String: Any]) -> CompletionActivity? {
        guard let query = item["query"] as? String, !query.isEmpty else { return nil }
        return .webSearch(query)
    }

    private func completed(_ item: [String: Any], output: inout CompletionOutput, sink: CompletionSink) {
        if item["type"] as? String == "web_search", let search = Self.searchActivity(item) {
            sink.onActivity?(search)   // listeners de-duplicate the started/completed pair
            return
        }
        guard item["type"] as? String == "agent_message", let text = item["text"] as? String else { return }
        output.text = text
        sink.onDelta?(text)
    }

    /// Codex passes API errors on as raw JSON (`{"type":"error","status":400,"error":{"message":…}}`).
    /// Keep the message, and point model problems at the place to choose another model.
    private static func readableError(_ raw: String) -> String {
        var message = raw
        if let data = raw.data(using: .utf8),
           let object = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
           let inner = (object["error"] as? [String: Any])?["message"] as? String {
            message = inner
        }
        if message.localizedCaseInsensitiveContains("model") {
            message += " Choose another Codex model in the toolbar's assistant menu (or DDE Settings)."
        }
        return message
    }
}

// MARK: - Remote Work

/// Codex hosted for a work Mac: its native sandbox stays read-only, every feature that could touch the home Mac is off, and
/// the work-computer MCP server is required and pre-approved.
extension CodexProvider {
    /// The tokens of a `usage` object, as the stream of a run and the records of a session log state them. Its `input_tokens`
    /// is the whole input: the cached part is inside it.
    static func tokens(_ usage: [String: Any]) -> UsageTokens {
        UsageTokens(input: usage["input_tokens"] as? Int ?? 0, cacheRead: usage["cached_input_tokens"] as? Int,
                    cacheWrite: usage["cache_write_input_tokens"] as? Int, output: usage["output_tokens"] as? Int ?? 0)
    }
}

extension CodexProvider: AssistantRemoteSupport {
    func arguments(_ plan: AssistantRemotePlan) throws -> [String] {
        var args = ["--no-daemon", "--dangerously-bypass-hook-trust", "--cd", plan.directory.path,
                    "--sandbox", "read-only", "--ask-for-approval", "never"]
        func override(_ key: String, _ value: String) { args += ["-c", key + "=" + value] }
        for name in ["shell_tool", "view_image", "multi_agent", "apps", "plugins", "computer_use", "browser_use", "image_generation"] {
            override("features." + name, "false")
        }
        override("features.hooks", "true")
        override("features.non_prefixed_mcp_tool_names", "false")
        override("features.skip_host_skill_discovery", "true")
        let serverKey = "mcp_servers." + plan.serverName
        override(serverKey + ".command", Self.remoteToml(plan.app))
        override(serverKey + ".args", "[" + ["--remote-workspace-mcp", "--socket", plan.socket].map(Self.remoteToml).joined(separator: ",") + "]")
        override(serverKey + ".tool_timeout_sec", "120")
        override(serverKey + ".required", "true")
        override(serverKey + ".default_tools_approval_mode", Self.remoteToml("approve"))
        override("developer_instructions", Self.remoteToml(plan.instructions))
        override("hooks.PreToolUse", "[{matcher=\".*\",hooks=[{type=\"command\",command=" + Self.remoteToml(plan.guardCommand) + ",timeout=5}]}]")
        if plan.resume { args += ["resume", plan.resumeThreadID ?? "--last"] }
        return args
    }

    /// Codex's saved thread keeps the developer messages of its first start: refresh them before resuming it.
    var refreshesThreadInstructions: Bool { true }

    private static func remoteToml(_ text: String) -> String {
        // JSON string escaping is also valid for TOML basic strings.
        let encoder = JSONEncoder(); encoder.outputFormatting = [.withoutEscapingSlashes]
        do {
            return String(decoding: try encoder.encode(text), as: UTF8.self)
        } catch {
            preconditionFailure("A string can always be encoded as JSON")
        }
    }
}

// MARK: - Activity

/// What Codex is doing: the rollout the CLI of this terminal keeps open, else the newest rollout of the last two days whose first
/// line names this folder.
struct CodexActivity: AssistantActivitySupport {
    func read(_ request: ActivityRequest) -> ActivityRead? {
        let own = AgentActivityLog.codexLog(shell: request.shell)
        guard let url = own ?? AgentActivityLog.newestCodexLog(for: request.directory) else { return nil }
        var read = AgentActivityLog.readLog(at: url, cached: request.cached, parse: { AgentActivityParser.codex(lines: $0) },
                                            // The model comes only from the rollout that belongs to this terminal's own process.
                                            model: own == nil ? nil : { CodexProvider.runningModel(lines: $0, since: request.since) })
        read?.session = own.flatMap(AgentActivityLog.codexSession)
        return read
    }
}
