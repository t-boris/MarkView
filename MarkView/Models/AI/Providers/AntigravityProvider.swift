import Foundation
#if canImport(MarkViewCore)
import MarkViewCore
#endif

/// Google Antigravity CLI (`agy`), the successor of Gemini CLI. Terminals use its interactive mode, one-shot
/// requests its print mode with stream-json (`CLICompletion`).
struct AntigravityProvider: AssistantProvider {
    let id = "antigravity"
    let displayName = "Antigravity"
    let binaryName = "agy"
    let authStatusArgs: [String] = []
    let loginCommand = ""
    let fullAccessArgs = ["--dangerously-skip-permissions"]
    /// The agent starts concurrent subagents with its `invoke_subagent` tool (built-ins research, browser, self); `/run-workflow`
    /// asks the person to approve its script unless the permission preset allows it, so it is not asked for (docs and agy 1.5.18,
    /// 2026-11-26).
    let parallelWork: AssistantParallelWork? = AssistantParallelWork(
        mechanism: "subagents started with the invoke_subagent tool (its self subagent for work like the session's own)")
    let continueArgs = ["--continue"]
    let terminalIcon = "wand.and.stars"
    let canSearchWeb = true
    let instructionFiles = ["GEMINI.md"]
    let fixesBugsAsGoal = true
    /// `/goal`: "Run until the specified goal is completely finished" (agy 1.5.18; its changelog removed the goal's run limit).
    func goalPrompt(_ objective: String, closing: String) -> String { "/goal \(objective)" }
    var launchCapabilities: AgentLaunchCapabilities {
        // `agy --settings` enforces `read_url(*)` deny at CLI level; `search_web` has no separate permission action in agy 1.5.17.
        AgentLaunchCapabilities(
            backgroundWebSearch: true,
            enforcesWebOptOutAtCLI: false,
            backgroundImages: false,
            backgroundStructuredOutput: true,
            backgroundReportsCostUSD: false,
            interactiveDelegation: true,
            remoteWork: false
        )
    }
    var usage: (any AssistantUsageSupport)? { AntigravityUsage() }
    var activity: (any AssistantActivitySupport)? { AntigravityActivity() }
    var completion: (any AssistantCompletionSupport)? { self }

    func modelOptions() -> [AIModelOption] {
        // The account's models, as `agy models` listed them at the last check (Settings, menus).
        [AIModelOption(id: "", name: "Default", detail: "Antigravity's configured model")] + AssistantModelCache.cached(id)
    }
    var modelListing: (any AssistantModelListing)? { AntigravityModels() }

    /// Antigravity keeps its servers in its own configuration. They are written there, not added with `agy mcp add`, which cannot set
    /// how long a tool may take.
    var mcp: AssistantMCPRegistration? {
        .jsonFile(.init(
            relativePath: ".gemini/config/mcp_config.json",
            entry: { executable, server in ["command": executable, "args": [server.flag], "timeoutSeconds": AgentMCPServer.callTimeout] },
            isCurrent: { entry, executable in
                entry["command"] as? String == executable && entry["disabled"] as? Bool != true
                    && entry["timeoutSeconds"] as? Int == AgentMCPServer.callTimeout
            },
            checkedAtStart: true))
    }

    var mcpConfig: (any AssistantMCPConfigAdapter)? { AntigravityMCPConfigAdapter() }
}

/// Antigravity CLI (`agy`) stores MCP servers in `~/.gemini/config/mcp_config.json` with a per-server `"disabled"` boolean.
private struct AntigravityMCPConfigAdapter: AssistantMCPConfigAdapter {
    private static func configURL(home: URL) -> URL {
        home.appendingPathComponent(".gemini/config/mcp_config.json")
    }

    func discoverFromFiles(home: URL, stash: MCPDisabledServerStash) -> [DiscoveredAgentMCPServer] {
        JSONMCPConfigHelper.discoverDisabledFlagServers(
            from: Self.configURL(home: home),
            detail: "~/.gemini/config/mcp_config.json"
        )
    }

    func setEnabled(_ enabled: Bool, serverName: String, home: URL, stash: MCPDisabledServerStash) throws {
        try JSONMCPConfigHelper.setDisabledFlag(!enabled, serverName: serverName, in: Self.configURL(home: home))
    }
}

// MARK: - One-shot run

/// Print mode with NDJSON on stdin. The default permission mode cannot ask anyone, so writes are denied; `--sandbox`
/// restricts its terminal. A schema answer arrives as `structured_output`.
extension AntigravityProvider: AssistantCompletionSupport {
    func launch(_ request: CompletionLaunchRequest) throws -> CompletionLaunch {
        var arguments = ["--input-format", "stream-json", "--output-format", "stream-json",
                         "--sandbox", "--disable-slash-commands", "-p="]
        var deny = ["write_file(*)", "command(*)", "execute_url(*)", "download_url(*)"]
        var allow: [String] = []
        if request.readableFolder == nil { deny.append("read_file(*)") }
        if request.allowWeb { allow.append("read_url(*)") } else { deny.append("read_url(*)") }
        var files: [URL] = []
        if let server = request.callServer {
            // A denial of every server beats a permission for one, so the person's own servers are denied by name.
            deny += Self.ownServers().map { "mcp(\($0)/*)" }
            allow.append("mcp(\(server.name)/*)")
            let folder = try Self.workspace(with: server, in: request.scratchDirectory())
            files.append(folder)
            arguments += ["--add-dir", folder.path]
        } else {
            deny.append("mcp(*)")
        }
        arguments += ["--settings", try CompletionJSON.string(["permissions": ["allow": allow, "deny": deny]])]
        let selection = Self.modelAndEffort(model: request.model, effort: request.effort,
                                            listed: AssistantModelCache.cached(id).map(\.id))
        arguments += modelArgs(selection.model)
        if let effort = selection.effort { arguments += ["--effort", effort] }
        if let schema = request.jsonSchema { arguments += ["--json-schema", try CompletionJSON.string(schema)] }
        if request.readableFolder != nil {
            let folders = (request.linkedFolders() + request.extraReadableFolders)
                .filter { FileManager.default.fileExists(atPath: $0.path) }
            arguments += folders.flatMap { ["--add-dir", $0.path] }
        }
        // No system-prompt flag: the instructions lead the prompt.
        let webGuard = request.allowWeb ? nil : "Web access is disabled for this run: do not call search_web or read_url_content."
        let instructions = [webGuard, request.systemPrompt].compactMap { $0 }.joined(separator: "\n\n")
        let text = instructions.isEmpty ? request.prompt : "<instructions>\n\(instructions)\n</instructions>\n\n\(request.prompt)"
        let input = try CompletionJSON.string(["event": "user", "message": ["content": text]]) + "\n"
        return CompletionLaunch(arguments: arguments, input: input, temporaryFiles: files)
    }

    /// The servers of the person's own agy settings.
    private static func ownServers() -> [String] {
        AntigravityMCPConfigAdapter().discoverFromFiles(home: FileManager.default.homeDirectoryForCurrentUser, stash: MCPDisabledServerStash()).map(\.rawName)
    }

    /// agy has no flag for a server of one run; it reads `.agents/mcp_config.json` of every folder it is given.
    private static func workspace(with server: AgentMCPServer, in scratch: URL) throws -> URL {
        let folder = scratch.appendingPathComponent("call-\(UUID().uuidString)", isDirectory: true)
        let settings = folder.appendingPathComponent(".agents", isDirectory: true)
        try FileManager.default.createDirectory(at: settings, withIntermediateDirectories: true)
        let entry: [String: Any] = ["command": server.command, "args": server.args, "timeoutSeconds": AgentMCPServer.callTimeout]
        let config = ["mcpServers": [server.name: entry]]
        try AtomicFile.write(CompletionJSON.string(config), to: settings.appendingPathComponent("mcp_config.json"))
        return folder
    }

    func makeParser() -> any CompletionStreamParser { AntigravityStreamParser() }

    /// The efforts agy names (`agy --help`, 1.5.20).
    private static let efforts: Set<String> = ["low", "medium", "high", "xhigh", "max"]

    /// The model of the newest step in a conversation's transcript `lines` (oldest first) made at or after `since`: each step of
    /// the model names the model that made it, so a `/model` switch shows from the next step on.
    static func runningModel(transcript lines: [Data], since: Date?) -> String? {
        for data in lines.reversed() {
            guard let object = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any],
                  let model = object["model"] as? String, !model.isEmpty else { continue }
            if let since, let date = AgentActivityParser.date(object["created_at"]), date < since { return nil }
            return model
        }
        return nil
    }

    /// The model and effort one run passes to agy. agy takes `--effort` with its default model, never with a model id that
    /// `agy models` lists: such an id carries its effort (`gemini-4-neon-high`; another effort "conflicts") or has none (the
    /// Orchestrator models; "--effort is not supported"), agy 1.5.20 (BUG-140). As with Claude and Codex, the person chooses the
    /// model and the operation its effort: the chosen model's listed sibling at that effort runs (`gemini-4-neon-low`), and a
    /// model with no listed sibling at that effort runs as chosen.
    static func modelAndEffort(model: String?, effort: String?, listed: [String]) -> (model: String?, effort: String?) {
        guard let model, !model.isEmpty else { return (nil, effort) }
        guard let effort, let dash = model.lastIndex(of: "-"),
              efforts.contains(String(model[model.index(after: dash)...])) else { return (model, nil) }
        let sibling = String(model[..<dash]) + "-" + effort
        return (listed.contains(sibling) ? sibling : model, nil)
    }
}

/// `agy --output-format stream-json`: `step_update` events (answer text, tool steps) and one final `result`.
private final class AntigravityStreamParser: CompletionStreamParser {
    private var answerChars = 0
    private var streamedText = ""
    /// What each finished model response of the run used, by its step: a run that is stopped before its `result` has used them.
    private var responses: [Int: UsageTokens] = [:]

    func handle(_ json: [String: Any], output: inout CompletionOutput, sink: CompletionSink) {
        switch json["event"] as? String {
        case "step_update":
            guard let step = json["step_update"] as? [String: Any] else { return }
            updated(step, sink: sink)
            if let usage = step["usage"] as? [String: Any], let index = step["step_index"] as? Int {
                responses[index] = Self.tokens(usage)
                output.usage.tokens[""] = responses.values.reduce(into: UsageTokens()) { $0.add($1) }
                output.usage.requests = responses.count
            }
        case "result":
            if let result = json["result"] as? [String: Any] { finished(result, output: &output) }
        default:
            break
        }
    }

    /// agy names no model in the stream, so the tokens are the run's own. It counts cache reads apart from `input_tokens`
    /// (its own records show a step with 3,419 input and 142,647 cache-read tokens); the ledger's input is both.
    private static func tokens(_ usage: [String: Any]) -> UsageTokens {
        let read = usage["cache_read_tokens"] as? Int
        return UsageTokens(input: (usage["input_tokens"] as? Int ?? 0) + (read ?? 0), cacheRead: read,
                           output: usage["output_tokens"] as? Int ?? 0)
    }

    private func updated(_ step: [String: Any], sink: CompletionSink) {
        switch step["step_type"] as? String {
        case "agent_response":
            guard let text = step["text_delta"] as? String, !text.isEmpty else { return }
            streamedText += text
            answerChars += text.count
            sink.onActivity?(.writing(answerChars))
            sink.onDelta?(text)
        case "tool":
            guard step["state"] as? String == "ACTIVE", let info = step["tool_info"] as? [String: Any] else { return }
            let parameters = info["parameters"] as? [String: Any] ?? [:]
            if let activity = Self.activity(ofTool: step["tool_name"] as? String, parameters: parameters) {
                sink.onActivity?(activity)
            }
        default:
            break
        }
    }

    private static func activity(ofTool name: String?, parameters: [String: Any]) -> CompletionActivity? {
        let value = { (keys: [String]) -> String in
            keys.lazy.compactMap { parameters[$0] as? String }.first
                ?? parameters.values.compactMap { $0 as? String }.first ?? ""
        }
        switch name {
        case "view_file", "read_file", "list_dir": return .read(value(["AbsolutePath", "DirectoryPath", "Path"]))
        case "grep_search", "find_by_name": return .search(value(["Query", "Pattern"]))
        case "run_command": return .run(value(["CommandLine"]))
        case "search_web": return .webSearch(value(["query", "Query"]))
        case "read_url_content": return .webFetch(value(["Url", "URL"]))
        default: return nil
        }
    }

    private func finished(_ result: [String: Any], output: inout CompletionOutput) {
        output.text = result["response"] as? String ?? streamedText
        output.structured = result["structured_output"]
        // The run's own total stands for its steps (it is their sum).
        if let usage = result["usage"] as? [String: Any] { output.usage.tokens[""] = Self.tokens(usage) }
        for denial in result["denied_actions"] as? [[String: Any]] ?? [] {
            output.refused.append((denial["display_name"] as? String ?? "tool", denial["action"] as? String ?? ""))
        }
        if result["status"] as? String != "SUCCESS" {
            output.errorMessage = result["error"] as? String ?? "the run ended with status \(result["status"] as? String ?? "unknown")"
        }
    }
}

// MARK: - Models

/// `agy models` (agy 1.5.18): "Fetching available models..." on stderr, then one `<id>\t<name>` line per model the signed-in
/// account offers on stdout. Like `/usage` it runs with `--log-file /dev/null` and is cut at 25 s: a signed-out CLI waits for a
/// pasted sign-in code, and its prompt is never kept.
struct AntigravityModels: AssistantModelListing {
    func listModels(_ tool: CLITool, toolPath: String) async throws -> [AIModelOption] {
        let run = await CLIToolLocator.run(toolPath, ["--log-file", "/dev/null", "models"], timeout: 25)
        let models = Self.parse(run.stdout)
        guard run.exitCode == 0, !models.isEmpty else {
            throw CLICompletion.Failure.failed(tool, run.exitCode == -2 ? "agy models did not answer in 25 s (signed out?)"
                                                                        : "agy models listed no models (exit \(run.exitCode))")
        }
        return models
    }

    static func parse(_ output: String) -> [AIModelOption] {
        output.split(separator: "\n").compactMap { line in
            let parts = line.split(separator: "\t", maxSplits: 1).map { $0.trimmingCharacters(in: .whitespaces) }
            guard parts.count == 2, !parts[0].isEmpty, !parts[0].contains(" "), !parts[1].isEmpty else { return nil }
            return AIModelOption(id: parts[0], name: parts[1], detail: "")
        }
    }
}

// MARK: - Usage

/// Antigravity's quota (DEC-020): MarkView reads no token and the CLI keeps no readable logs; its own `/usage` command
/// signs in itself and asks Google. `--log-file /dev/null` keeps every call from leaving a log file behind, and a
/// signed-out CLI waits for a pasted code, so the call is cut at 25 s. The sign-in prompt (it carries a login link) is
/// classified and dropped: it is never stored or logged.
struct AntigravityUsage: AssistantUsageSupport {
    let shortName = "Antigravity"
    let dataDirectoryName = ".gemini/antigravity-cli"
    /// For Antigravity every try starts a sign-in prompt that only ends at our timeout, so it waits longer (DEC-020).
    let signedOutInterval: TimeInterval? = 30 * 60

    func fetchOfficial(using transport: any UsageTransport) async -> UsageFetchResult {
        guard let path = transport.resolve(AntigravityProvider().tool) else {
            return .failed(reason: "the agy command was not found", retryAfter: nil)
        }
        let run = await transport.run(path, ["--print-timeout", "20s", "--log-file", "/dev/null",
                                             "--output-format", "json", "-p", "/usage"], timeout: 25)
        switch Self.interpret(exitCode: run.exitCode, stdout: run.stdout, stderr: run.stderr) {
        case .windows(let windows): return .success(windows)
        case .signedOut: return .signedOut
        case .failed(let reason): return .failed(reason: reason, retryAfter: nil)
        }
    }

    /// `agy --output-format json -p "/usage"` (DEC-020): `command.data.groups[].buckets[]` with `window`
    /// ("5h" / "weekly"), `remaining_fraction` and `reset_time`. Models share a bucket inside a group, so the
    /// group name is the window's scope. A bucket nobody has used reports a reset time of now + window that moves
    /// on every call, so it gets none (it would show a countdown that never runs down).
    static func parse(_ data: Data) -> [QuotaWindow]? {
        guard let root = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let command = root["command"] as? [String: Any],
              let payload = command["data"] as? [String: Any],
              let groups = payload["groups"] as? [[String: Any]] else { return nil }
        var windows: [QuotaWindow] = []
        for (groupIndex, group) in groups.enumerated() {
            let groupName = (group["name"] as? String).flatMap { $0.isEmpty ? nil : $0 } ?? "Group \(groupIndex + 1)"
            for (bucketIndex, bucket) in (group["buckets"] as? [[String: Any]] ?? []).enumerated() {
                if let window = window(of: bucket, group: groupName, position: "\(groupIndex)_\(bucketIndex)") {
                    windows.append(window)
                }
            }
        }
        return windows.isEmpty ? nil : windows
    }

    /// One bucket of a model group; `position` names a bucket that has no id of its own.
    private static func window(of bucket: [String: Any], group: String, position: String) -> QuotaWindow? {
        guard let remaining = OfficialUsageParser.number(bucket["remaining_fraction"]), remaining.isFinite else { return nil }
        var short = group
        if short.lowercased().hasSuffix(" models") { short = String(short.dropLast(" models".count)) }
        let kind = bucket["window"] as? String
        let (label, title, duration) = span(of: kind)
        let untouched = remaining >= 1 - 1e-9
        let id = (bucket["id"] as? String).flatMap { $0.isEmpty ? nil : $0 } ?? "\(position)_\(kind ?? "limit")"
        return QuotaWindow(id: id, label: "\(short) \(label)", title: "\(group) · \(title)",
                           percentUsed: min(100, max(0, (1 - remaining) * 100)),
                           resetsAt: untouched ? nil : OfficialUsageParser.isoDate(bucket["reset_time"]),
                           duration: duration, source: .official, modelScope: group)
    }

    private static func span(of kind: String?) -> (label: String, title: String, duration: TimeInterval?) {
        switch kind {
        case "5h": return ("5h", "5-hour", OfficialUsageParser.fiveHours)
        case "weekly": return ("wk", "Weekly", OfficialUsageParser.week)
        default: return (kind ?? "limit", kind ?? "Limit", nil)
        }
    }

    /// What reading Antigravity's usage made of one `agy` run (DEC-020): the windows, "signed out" (the CLI
    /// printed its sign-in prompt instead of an answer), or why there is nothing.
    enum Run: Equatable, Sendable {
        case windows([QuotaWindow])
        case signedOut
        case failed(String)
    }

    /// `exitCode` -1 is "could not start" and -2 "stopped at our timeout" (`CLIToolLocator.run`). A signed-out
    /// CLI waits for a pasted code, so its prompt can arrive together with the timeout.
    static func interpret(exitCode: Int32, stdout: String, stderr: String) -> Run {
        if let windows = parse(Data(stdout.utf8)) { return .windows(windows) }
        let text = (stdout + "\n" + stderr).lowercased()
        if text.contains("authentication required") || text.contains("authentication failed") { return .signedOut }
        switch exitCode {
        case -1: return .failed("could not start the agy command")
        case -2: return .failed("agy did not answer in time")
        default: return .failed("response not recognised")
        }
    }
}

// MARK: - Activity

/// What Antigravity is doing: the conversation the CLI of this terminal keeps open, else the newest top-level conversation of the
/// folder, in its conversation summaries.
struct AntigravityActivity: AssistantActivitySupport {
    func read(_ request: ActivityRequest) -> ActivityRead? {
        let own = AgentActivityLog.antigravityConversationID(shell: request.shell)
        guard let conversation = own.flatMap({ AgentActivityLog.antigravityConversation(id: $0) })
                ?? AgentActivityLog.antigravityConversation(directory: request.directory) else { return nil }
        // The model comes only from the conversation that belongs to this terminal's own process.
        let model = own.flatMap {
            AntigravityProvider.runningModel(transcript: AgentActivityLog.tail(of: AgentActivityLog.antigravityTranscript($0)),
                                             since: request.since)
        }
        return ActivityRead(source: request.directory, size: 0, date: Date(),
                            activity: AgentActivityParser.antigravity(title: conversation.title, preview: conversation.preview,
                                                                     status: conversation.status, busy: request.printing),
                            model: model)
    }
}
