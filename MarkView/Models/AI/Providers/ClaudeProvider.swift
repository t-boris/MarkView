import Foundation
#if canImport(MarkViewCore)
import MarkViewCore
#endif

/// Claude Code (`claude`).
struct ClaudeProvider: AssistantProvider {
    let id = "claude"
    let displayName = "Claude Code"
    let compactName = "Claude"
    let binaryName = "claude"
    let authStatusArgs = ["auth", "status"]
    let loginCommand = "auth login"
    let fullAccessArgs = ["--dangerously-skip-permissions"]
    /// Subagents start with the Agent tool (it was called Task before 2.1.63); a dynamic workflow starts only when the prompt asks for
    /// one in words, never in `-p`, and without approval under bypass permissions (docs and Claude Code 2.1.332, 2026-11-26).
    let parallelWork: AssistantParallelWork? = AssistantParallelWork(
        mechanism: "subagents started with the Agent tool",
        itemsMechanism: "a workflow (use a workflow for them; when workflows are not available, subagents started with the Agent tool)")
    let continueArgs = ["--continue"]
    let defaultXRayModel = "sonnet"
    let terminalIcon = "sparkle"
    /// Claude Code updates itself before every start.
    let updateArgs = ["update"]
    let canSearchWeb = true
    let fixesBugsAsGoal = true
    var launchCapabilities: AgentLaunchCapabilities {
        AgentLaunchCapabilities(
            backgroundWebSearch: true,
            enforcesWebOptOutAtCLI: true,
            backgroundImages: true,
            backgroundStructuredOutput: true,
            backgroundReportsCostUSD: true,
            interactiveDelegation: true,
            remoteWork: true
        )
    }
    var liveModelSwitch: (any AssistantLiveModelSwitch)? { ClaudeSessionModel.liveSwitch }
    var usage: (any AssistantUsageSupport)? { ClaudeUsage() }
    var activity: (any AssistantActivitySupport)? { ClaudeActivity() }
    var completion: (any AssistantCompletionSupport)? { self }
    var remote: (any AssistantRemoteSupport)? { self }

    func goalPrompt(_ objective: String, closing: String) -> String { "/goal \(objective)" }

    func loginState(stdout: String, stderr: String) -> Bool? {
        // `claude auth status` emits JSON with a "loggedIn" boolean.
        if let data = stdout.data(using: .utf8),
           let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
           let flag = json["loggedIn"] as? Bool {
            return flag
        }
        return (stdout + stderr).localizedCaseInsensitiveContains("logged in") ? true : nil
    }

    /// The folders as additional directories in the session's settings (BUG-176). Since 2.1.326 an interactive Claude Code
    /// stops at its start with a question for every `--add-dir` folder it has not been started in before; a directory
    /// named in `--settings` is taken without one (checked with 2.1.352). The command carries one `--settings` only.
    /// Codex reads the whole disk in its read-only sandbox; Cline and Copilot have no such option.
    func terminalFolderArgs(_ folders: [URL]) -> [String] {
        guard !folders.isEmpty else { return [] }
        let settings = ["permissions": ["additionalDirectories": folders.map(\.path)]]
        guard let data = try? JSONSerialization.data(withJSONObject: settings, options: [.withoutEscapingSlashes]),
              let json = String(data: data, encoding: .utf8) else { return [] }
        return ["--settings", json]
    }

    func modelOptions() -> [AIModelOption] {
        // Aliases resolve to the newest model of each family, so the list does not go stale when Claude Code ships a new version.
        [
            AIModelOption(id: "", name: "Default", detail: "Claude Code's configured model"),
            AIModelOption(id: "fable", name: "Fable", detail: "Latest Fable — most capable"),
            AIModelOption(id: "opus", name: "Opus", detail: "Latest Opus"),
            AIModelOption(id: "sonnet", name: "Sonnet", detail: "Latest Sonnet — balanced"),
            AIModelOption(id: "haiku", name: "Haiku", detail: "Latest Haiku — fastest"),
        ]
    }

    /// `~/.claude/settings.json` "model".
    func configuredModel() -> String? {
        let url = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent(".claude/settings.json")
        guard let data = try? Data(contentsOf: url),
              let object = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let model = (object["model"] as? String)?.trimmingCharacters(in: .whitespaces), !model.isEmpty else { return nil }
        return model
    }

    // MARK: Session log

    /// Claude Code has a session log for `directory`: `claude --continue` has something to resume there.
    func hasSession(in directory: URL) -> Bool {
        let files = (try? FileManager.default.contentsOfDirectory(atPath: Self.sessionFolder(for: directory).path)) ?? []
        return files.contains { $0.hasSuffix(".jsonl") }
    }

    /// `~/.claude/projects/<cwd, non-alphanumerics as "-">/*.jsonl`: assistant lines carry `message.model`.
    func answeredModel(in directory: URL, since: Date) -> String? {
        for file in AssistantSessionLog.recentFiles(in: [Self.sessionFolder(for: directory)], since: since) {
            for object in AssistantSessionLog.lines(of: file) where object["type"] as? String == "assistant" {
                guard let date = AssistantSessionLog.timestamp(object), date >= since,
                      let model = (object["message"] as? [String: Any])?["model"] as? String,
                      !model.isEmpty, !model.hasPrefix("<") else { continue }  // "<synthetic>" replies
                return model
            }
        }
        return nil
    }

    private static func sessionFolder(for directory: URL) -> URL {
        let name = String(directory.standardizedFileURL.path.map { $0.isASCII && ($0.isLetter || $0.isNumber) ? $0 : "-" })
        return FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent(".claude/projects")
            .appendingPathComponent(name, isDirectory: true)
    }

    // MARK: MarkView's MCP servers

    func mcpLaunchArguments(for servers: [AgentMCPServer], quote: (String) -> String) -> [String]? {
        let config: [String: Any] = ["mcpServers": Dictionary(uniqueKeysWithValues: servers.map {
            ($0.name, ["command": $0.command, "args": $0.args] as [String: Any]) })]
        guard let data = try? JSONSerialization.data(withJSONObject: config, options: [.withoutEscapingSlashes]),
              let json = String(data: data, encoding: .utf8) else { return [] }
        return ["--mcp-config", quote(json)]
    }

    /// A user-scope MCP server, added with Claude Code's own command.
    var mcp: AssistantMCPRegistration? {
        .commands(.init(
            remove: { ["mcp", "remove", "--scope", "user", $0.name] },
            add: { server, executable in ["mcp", "add", "--scope", "user", server.name, "--", executable, server.flag] },
            location: "user scope"))
    }

    var mcpConfig: (any AssistantMCPConfigAdapter)? { ClaudeMCPConfigAdapter() }

    let skillPath: String? = ".claude/skills/markview/SKILL.md"
}

/// Claude Code stores user-scope MCP servers in `~/.claude.json` under `mcpServers` and has no global
/// `disabled` flag (it connects to every entry in `mcpServers`). Disabling removes the server from
/// `~/.claude.json` and preserves its exact JSON definition in `MCPDisabledServerStash` so re-enabling
/// restores it verbatim without modifying unrelated settings.
private struct ClaudeMCPConfigAdapter: AssistantMCPConfigAdapter {
    private static let agentID = "claude"

    private static func configURL(home: URL) -> URL {
        home.appendingPathComponent(".claude.json")
    }

    func discoverFromFiles(home: URL, stash: MCPDisabledServerStash) -> [DiscoveredAgentMCPServer] {
        let file = Self.configURL(home: home)
        let activeNames: Set<String>
        if let root = try? JSONMCPConfigHelper.readRoot(from: file),
           let servers = root["mcpServers"] as? [String: Any] {
            activeNames = Set(servers.compactMap { ($0.value is [String: Any]) ? $0.key : nil })
        } else {
            activeNames = []
        }
        let stashed = stash.stashedServers(for: Self.agentID)
        var discovered: [DiscoveredAgentMCPServer] = activeNames.sorted().map { name in
            DiscoveredAgentMCPServer(name: name, isEnabled: true, detail: "~/.claude.json")
        }
        for name in stashed.keys.sorted() where !activeNames.contains(name) {
            discovered.append(DiscoveredAgentMCPServer(name: name, isEnabled: false, detail: "~/.claude.json (disabled)"))
        }
        return discovered.sorted { $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending }
    }

    func setEnabled(_ enabled: Bool, serverName: String, home: URL, stash: MCPDisabledServerStash) throws {
        let file = Self.configURL(home: home)
        if !enabled {
            guard FileManager.default.fileExists(atPath: file.path) else { return }
            var root = try JSONMCPConfigHelper.readRoot(from: file)
            guard var servers = root["mcpServers"] as? [String: Any],
                  let entry = servers[serverName] as? [String: Any] else { return }
            // Save the original entry first so a write failure never loses the user's configuration.
            try stash.stash(serverName: serverName, definition: entry, for: Self.agentID)
            servers.removeValue(forKey: serverName)
            root["mcpServers"] = servers
            try JSONMCPConfigHelper.writeRoot(root, to: file)
        } else {
            guard let restored = stash.entry(serverName: serverName, for: Self.agentID) else { return }
            var root = try JSONMCPConfigHelper.readRoot(from: file)
            var servers = root["mcpServers"] as? [String: Any] ?? [:]
            if servers[serverName] == nil {
                servers[serverName] = restored
                root["mcpServers"] = servers
                try JSONMCPConfigHelper.writeRoot(root, to: file)
            }
            try stash.remove(serverName: serverName, for: Self.agentID)
        }
    }
}

// MARK: - One-shot run

/// `claude -p` with stream-json output: no tools unless the request reads files (read-only ones) or searches the web.
extension ClaudeProvider: AssistantCompletionSupport {
    /// The read-only tools of a run that may read files. `Agent` lets Claude hand independent reads to subagents running side
    /// by side; a subagent gets only the tools of the run, so it cannot write either. A run asked to start none
    /// (`CompletionLaunchRequest.subagents`) has the first three.
    static let readingTools = ["Read", "Grep", "Glob", "Agent"]

    /// Nothing of the person's own Claude Code setup reaches a run: no settings file (hooks, plugins, CLAUDE.md), memory, skill or MCP
    /// server. `--safe-mode` says the same in one word but also refuses the server a run is given with `--mcp-config`.
    private static let isolation = ["--setting-sources", "", "--settings", #"{"autoMemoryEnabled":false}"#, "--strict-mcp-config",
                                    "--disable-slash-commands"]

    func launch(_ request: CompletionLaunchRequest) throws -> CompletionLaunch {
        var tools: [String] = []
        if request.readableFolder != nil { tools += request.subagents ? Self.readingTools : Self.readingTools.filter { $0 != "Agent" } }
        if request.allowWeb { tools += ["WebSearch", "WebFetch"] }
        var arguments = ["-p"] + Self.isolation + ["--no-session-persistence",
                         "--output-format", "stream-json", "--verbose", "--include-partial-messages",
                         "--tools", tools.joined(separator: ",")]
        // Headless runs cannot ask for permission: web tools must be pre-approved, or the
        // CLI refuses every search (and fetches outside its built-in allowlist).
        var allowed = request.allowWeb ? ["WebSearch", "WebFetch"] : []
        if let server = request.callServer {
            arguments += ["--mcp-config", try CompletionJSON.string(["mcpServers": [server.name: ["command": server.command, "args": server.args]]])]
            allowed += AssistantCallTools.names.map { "mcp__\(server.name)__\($0)" }
        }
        if !allowed.isEmpty { arguments += ["--allowedTools", allowed.joined(separator: ",")] }
        // The project's linked folders (Task 59) and any further folders are readable too.
        if request.readableFolder != nil {
            arguments += (request.linkedFolders() + request.extraReadableFolders)
                .filter { FileManager.default.fileExists(atPath: $0.path) }
                .flatMap { ["--add-dir", $0.path] }
        }
        arguments += modelArgs(request.model)
        if let effort = request.effort { arguments += ["--effort", effort] }
        if let system = request.systemPrompt {
            arguments += ["--system-prompt", system]
        }
        if let schema = request.jsonSchema {
            arguments += ["--json-schema", try CompletionJSON.string(schema)]
        }
        return CompletionLaunch(arguments: arguments, input: request.prompt)
    }

    func makeParser() -> any CompletionStreamParser { ClaudeStreamParser() }
}

/// Claude's `stream-json` events: partial messages (text, thinking, tool input), tool use, and one final `result`.
private final class ClaudeStreamParser: CompletionStreamParser {
    /// Tool of the content block being streamed, so tool input is not counted as answer.
    private var blockTool: String?
    private var answerChars = 0
    private var thinkingChars = 0
    private var thinkingTicked = 0
    private var streamedText = ""
    private var meter = ClaudeRunMeter()

    func handle(_ json: [String: Any], output: inout CompletionOutput, sink: CompletionSink) {
        switch json["type"] as? String {
        case "system":
            if json["subtype"] as? String == "init", let model = json["model"] as? String, !model.isEmpty { output.usage.model = model }
        case "stream_event":
            if let event = json["event"] as? [String: Any] {
                streamed(event, sink: sink)
                meter.streamed(event, message: json["api_message_id"] as? String)
            }
        case "assistant":
            reportToolUses(in: json, sink: sink)
            if let message = json["message"] as? [String: Any] { meter.reported(message) }
        case "result":
            meter.settled(json, model: output.usage.model)
            finished(json, output: &output)
        default:
            break
        }
        output.usage.tokens = meter.tokens
        output.usage.requests = meter.turns
    }

    private func streamed(_ event: [String: Any], sink: CompletionSink) {
        if event["type"] as? String == "content_block_start" {
            blockStarted(event["content_block"] as? [String: Any], sink: sink)
            return
        }
        guard event["type"] as? String == "content_block_delta",
              let delta = event["delta"] as? [String: Any] else { return }
        switch delta["type"] as? String {
        case "thinking_delta":
            if let text = delta["thinking"] as? String { thought(text, sink: sink) }
        case "input_json_delta":
            if let part = delta["partial_json"] as? String { toolInput(part, sink: sink) }
        case "text_delta":
            if let text = delta["text"] as? String { answered(text, sink: sink) }
        default:
            break
        }
    }

    private func blockStarted(_ block: [String: Any]?, sink: CompletionSink) {
        blockTool = block?["type"] as? String == "tool_use" ? block?["name"] as? String : nil
        if block?["type"] as? String == "thinking" { sink.onActivity?(.thinking) }
    }

    private func thought(_ text: String, sink: CompletionSink) {
        // A long reasoning phase would look like a hang: report it every few thousand characters.
        thinkingChars += text.count
        if thinkingChars - thinkingTicked >= 1500 {
            thinkingTicked = thinkingChars
            sink.onActivity?(.thinking)
        }
    }

    private func toolInput(_ part: String, sink: CompletionSink) {
        // Structured output arrives as the input of a final tool call; a subagent's task is not part of the answer.
        guard !(ClaudeProvider.readingTools + ["WebSearch", "WebFetch"]).contains(blockTool ?? "") else { return }
        answerChars += part.count
        sink.onActivity?(.writing(answerChars))
        sink.onActivity?(.answerDelta(part))
    }

    private func answered(_ text: String, sink: CompletionSink) {
        streamedText += text
        answerChars += text.count
        sink.onActivity?(.writing(answerChars))
        sink.onActivity?(.answerDelta(text))
        sink.onDelta?(text)
    }

    private func reportToolUses(in json: [String: Any], sink: CompletionSink) {
        let content = (json["message"] as? [String: Any])?["content"] as? [[String: Any]] ?? []
        for block in content where block["type"] as? String == "tool_use" {
            let input = block["input"] as? [String: Any] ?? [:]
            if let activity = Self.activity(ofTool: block["name"] as? String, input: input) { sink.onActivity?(activity) }
        }
    }

    private static func activity(ofTool name: String?, input: [String: Any]) -> CompletionActivity? {
        switch name {
        case "Read": return (input["file_path"] as? String).map { .read($0) }
        case "Grep", "Glob": return .search(input["pattern"] as? String ?? "")
        case "WebSearch": return (input["query"] as? String).map { .webSearch($0) }
        case "WebFetch": return (input["url"] as? String).map { .webFetch($0) }
        default: return nil
        }
    }

    private func finished(_ json: [String: Any], output: inout CompletionOutput) {
        output.text = json["result"] as? String ?? streamedText
        output.structured = json["structured_output"]
        for denial in json["permission_denials"] as? [[String: Any]] ?? [] {
            let input = denial["tool_input"] as? [String: Any] ?? [:]
            output.refused.append((denial["tool_name"] as? String ?? "tool",
                                   input["query"] as? String ?? input["url"] as? String ?? input["file_path"] as? String ?? ""))
        }
        output.costUSD = json["total_cost_usd"] as? Double
        if json["is_error"] as? Bool == true {
            output.errorMessage = output.text.isEmpty ? "the run reported an error" : output.text
        }
    }
}

// MARK: - Remote Work

/// Claude Code hosted for a work Mac: only the work computer's MCP server, a hook that denies native home tools.
extension ClaudeProvider: AssistantRemoteSupport {
    func arguments(_ plan: AssistantRemotePlan) throws -> [String] {
        let hooks: [String: Any] = ["PreToolUse": [["matcher": ".*", "hooks": [
            ["type": "command", "command": plan.guardCommand, "timeout": 5] as [String: Any]]] as [String: Any]]]
        let settings = try plan.writeJSON(["hooks": hooks], "claude-settings.json")
        var args = ["--tools", "", "--strict-mcp-config", "--mcp-config", plan.mcpConfig.path,
                    "--settings", settings.path, "--setting-sources", "", "--append-system-prompt", plan.instructions,
                    "--allowedTools", plan.toolPrefix + "*", "--dangerously-skip-permissions"]
        if plan.resume { args.insert("--continue", at: 0) }
        return args
    }
}

// MARK: - Activity

/// What Claude Code is doing: the log of the CLI process of this terminal (`~/.claude/sessions/<pid>.json` names it, so tabs
/// of one folder do not mix up), else the newest log of the folder.
struct ClaudeActivity: AssistantActivitySupport {
    func read(_ request: ActivityRequest) -> ActivityRead? {
        let own = AgentActivityLog.claudeLog(shell: request.shell)
        guard let url = own ?? AgentActivityLog.newestClaudeLog(for: request.directory) else { return nil }
        let reader = ClaudeSessionModel.liveSwitch
        var read = AgentActivityLog.readLog(at: url, cached: request.cached, parse: { AgentActivityParser.claude(lines: $0) },
                                            // The model comes only from the log that belongs to this terminal's own process.
                                            model: own == nil ? nil : { reader.reading(lines: $0, since: request.since)?.model })
        // The CLI names a session's log after the session.
        read?.session = own?.deletingPathExtension().lastPathComponent
        return read
    }
}

/// What a Claude run has used so far, by model. A run reports it twice over: each `result` event carries the run's totals
/// by model (`modelUsage`: the calls of its subagents and helpers included, which the event's own `usage` leaves out), and
/// every message carries its own figures while it is written. The totals stand for everything up to their event; the
/// messages after it are added, so a run that is stopped before its next `result` keeps what it had reported. A run has
/// more than one `result` when a subagent it left in the background finishes after the first.
private struct ClaudeRunMeter {
    private var totals: [String: UsageTokens] = [:]
    /// The messages since the last `result`, by their id: a message is reported several times, each time with larger figures.
    private var open: [String: (model: String, tokens: UsageTokens)] = [:]
    private(set) var turns = 0

    var tokens: [String: UsageTokens] {
        open.values.reduce(into: totals) { $0[$1.model, default: UsageTokens()].add($1.tokens) }
    }

    /// One event of the message stream: `message_start` names the message and its model, `message_delta` its final figures.
    mutating func streamed(_ event: [String: Any], message id: String?) {
        switch event["type"] as? String {
        case "message_start":
            if let message = event["message"] as? [String: Any] { reported(message) }
        case "message_delta":
            guard let id, let usage = event["usage"] as? [String: Any], let known = open[id] else { return }
            raise(id, model: known.model, to: usage)
        default:
            break
        }
    }

    /// A message as an `assistant` event or a `message_start` gives it.
    mutating func reported(_ message: [String: Any]) {
        guard let id = message["id"] as? String, let usage = message["usage"] as? [String: Any] else { return }
        raise(id, model: message["model"] as? String ?? open[id]?.model ?? "", to: usage)
    }

    /// A `result` event. One without `modelUsage` (an older Claude Code) adds its own `usage` under the run's model.
    mutating func settled(_ result: [String: Any], model: String?) {
        turns += result["num_turns"] as? Int ?? 0
        if let byModel = result["modelUsage"] as? [String: [String: Any]], !byModel.isEmpty {
            totals = byModel.mapValues { use in
                let (read, written) = (use["cacheReadInputTokens"] as? Int ?? 0, use["cacheCreationInputTokens"] as? Int ?? 0)
                return UsageTokens(input: (use["inputTokens"] as? Int ?? 0) + read + written, cacheRead: read, cacheWrite: written,
                                   output: use["outputTokens"] as? Int ?? 0)
            }
        } else if let usage = result["usage"] as? [String: Any] {
            totals[model ?? "", default: UsageTokens()].add(ClaudeProvider.tokens(usage))
        }
        open.removeAll()
    }

    private mutating func raise(_ id: String, model: String, to usage: [String: Any]) {
        var message = open[id] ?? (model: model, tokens: UsageTokens())
        message.tokens.raise(to: ClaudeProvider.tokens(usage))
        open[id] = message
    }

}

extension ClaudeProvider {
    /// The tokens of a `usage` object, as the stream of a run and the lines of a session log state them. Claude counts new
    /// input, cache writes and cache reads apart; the ledger's input is all three.
    static func tokens(_ usage: [String: Any]) -> UsageTokens {
        let (read, written) = (usage["cache_read_input_tokens"] as? Int ?? 0, usage["cache_creation_input_tokens"] as? Int ?? 0)
        return UsageTokens(input: (usage["input_tokens"] as? Int ?? 0) + read + written, cacheRead: read, cacheWrite: written,
                           output: usage["output_tokens"] as? Int ?? 0)
    }
}
