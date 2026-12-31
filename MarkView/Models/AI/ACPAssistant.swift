import Foundation
#if canImport(MarkViewCore)
import MarkViewCore
#endif

/// Assistants driven over the Agent Client Protocol (`<cli> --acp`): JSON-RPC 2.0 over
/// stdio — Cline and GitHub Copilot.
///
/// Why ACP: every tool call that needs approval asks the client
/// (`session/request_permission`, with the tool's kind), which makes a read-only run
/// enforceable — MarkView allows only reads inside the project and searches, and
/// refuses shell commands, edits and everything else. Prompts travel over stdin with no
/// size limit. On top of that each assistant is started read-only where it can be:
/// Cline in Plan mode (its editing tools off), Copilot with only its view/grep/glob
/// tools available to the model.
///
/// Neither has a schema flag nor a system prompt over ACP, so the instructions and the
/// JSON schema lead the prompt, and a malformed JSON answer gets one repair turn.
enum ACPAssistant {
    private static func profile(_ tool: CLITool, effort: String?, server: AgentMCPServer?) -> ACPLaunchProfile {
        guard let support = tool.provider.acp else { preconditionFailure("\(tool.displayName) does not run over ACP") }
        return support.launchProfile(effort: effort, server: server)
    }

    /// Which assistant is started for a request, and where.
    struct Launch {
        let tool: CLITool
        let toolPath: String
        let model: String?
        let workDir: URL
        /// How the run reaches the person; nil when the app serves no tools.
        let channel: AssistantChannel?
        /// Told what the run used when it ends, however it ends.
        let used: @Sendable (CompletionUsage) -> Void
    }

    /// Ask `launch.tool` once. Mirrors `CLICompletion.run` for the other assistants.
    static func run(_ request: CLICompletion.Request, launch: Launch,
                    onDelta: (@Sendable (String) -> Void)?,
                    onActivity: (@Sendable (CLICompletion.Activity) -> Void)?) async throws -> CLICompletion.Result {
        let tool = launch.tool
        let profile = profile(tool, effort: request.effort, server: launch.channel?.server)
        let state = ACPRunState(onDelta: onDelta, onActivity: onActivity, noticePrefix: profile.noticePrefix)
        defer { launch.used(state.usage) }
        let command = ACPConnection.Command(executable: launch.toolPath, arguments: profile.arguments, workDir: launch.workDir)
        let connection = ACPConnection(tool: tool, command: command,
                                       permit: permission(for: request, server: launch.channel?.server), onUpdate: { update in state.receive(update) })

        return try await withTaskCancellationHandler {
            try await connection.start()
            defer { connection.close() }
            let limit = limit(for: request, tool: tool, connection: connection)
            defer { limit?.cancel() }
            if let limit { launch.channel?.clock.attach(pause: { limit.pause() }, resume: { limit.resume() }) }

            try await openSession(launch, profile: profile, connection: connection)
            return try await complete(request, in: Session(tool: tool, connection: connection, state: state))
        } onCancel: {
            connection.cancel()
        }
    }

    /// Reads inside the project (and the further readable folders) and searches; nothing when
    /// the request may not see files. The tools that ask the person are allowed in every run.
    private static func permission(for request: CLICompletion.Request, server: AgentMCPServer?) -> (ACPConnection.ToolCall) -> Bool {
        let root = request.readableFolder?.standardizedFileURL
        let roots = [root].compactMap { $0 } + request.extraReadableFolders.map(\.standardizedFileURL)
        return { call in
            if let server, call.isTool(of: server) { return true }
            guard let root else { return false }
            switch call.kind {
            case "search":
                return true
            case "read":
                // A search without paths runs in the working directory: the project.
                return requestedPaths(call.input).allSatisfy { isInside($0, roots: roots, relativeTo: root) }
            default:
                return false
            }
        }
    }

    private static func requestedPaths(_ input: [String: Any]) -> [String] {
        var paths = ((input["files"] as? [[String: Any]]) ?? []).compactMap { $0["path"] as? String }
        paths += [input["path"] as? String].compactMap { $0 }
        paths += (input["paths"] as? [String]) ?? [input["paths"] as? String].compactMap { $0 }
        return paths
    }

    private static func isInside(_ path: String, roots: [URL], relativeTo root: URL) -> Bool {
        let url = path.hasPrefix("/") ? URL(fileURLWithPath: path) : root.appendingPathComponent(path)
        let full = url.standardizedFileURL.path
        return roots.contains { full == $0.path || full.hasPrefix($0.path + "/") }
    }

    /// The request's own time limit: when it passes, the connection fails as timed out.
    private static func limit(for request: CLICompletion.Request, tool: CLITool, connection: ACPConnection) -> PausableDeadline? {
        request.timeout.map { seconds in
            PausableDeadline(seconds: seconds, queue: .global(qos: .utility)) { connection.fail(.timedOut(tool, seconds)) }
        }
    }

    /// The handshake: a session in the working directory, in the read-only mode and with the model asked for.
    private static func openSession(_ launch: Launch, profile: ACPLaunchProfile, connection: ACPConnection) async throws {
        _ = try await connection.request("initialize", [
            "protocolVersion": 1,
            "clientCapabilities": ["fs": ["readTextFile": false, "writeTextFile": false], "terminal": false],
            "clientInfo": ["name": "MarkView", "version": Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? ""],
        ])
        let session = try await connection.request("session/new", [
            "cwd": launch.workDir.path,
            "mcpServers": [profile.sessionServer].compactMap { $0 }.map {
                ["name": $0.name, "command": $0.command, "args": $0.args, "env": [String]()] as [String: Any]
            },
        ])
        guard let sessionId = session["sessionId"] as? String else {
            throw CLICompletion.Failure.invalidOutput(launch.tool, "no session id")
        }
        connection.sessionId = sessionId
        // Cline's Plan mode turns its editing tools off; the permissions above refuse the rest.
        if let mode = profile.readOnlyMode {
            _ = try await connection.request("session/set_mode", ["sessionId": sessionId, "modeId": mode])
        }
        if let model = launch.model, !model.isEmpty {
            try await choose(model, offeredBy: session, tool: launch.tool, connection: connection)
        }
    }

    private static func choose(_ model: String, offeredBy session: [String: Any], tool: CLITool,
                               connection: ACPConnection) async throws {
        // Cline accepts any model id and then answers nothing: check it against the account.
        let offered = ((session["models"] as? [String: Any])?["availableModels"] as? [[String: Any]] ?? [])
            .compactMap { $0["modelId"] as? String }
        if !offered.isEmpty, !offered.contains(model) {
            throw CLICompletion.Failure.failed(tool, "model “\(model)” is not offered by your \(tool.displayName) account. "
                + "Choose another \(tool.displayName) model in the toolbar's assistant menu.")
        }
        do {
            _ = try await connection.request("session/set_model", ["sessionId": session["sessionId"] ?? "", "modelId": model])
        } catch {
            throw CLICompletion.Failure.failed(tool, "model “\(model)” is not available: \(error.localizedDescription) "
                + "Choose another \(tool.displayName) model in the toolbar's assistant menu.")
        }
    }

    /// The answer to `request`, read as JSON when the request has a schema.
    private static func complete(_ request: CLICompletion.Request, in session: Session) async throws -> CLICompletion.Result {
        var reply = try await answer(composePrompt(request), in: session, schema: request.jsonSchema)
        var structured: Any?
        if let schema = request.jsonSchema {
            let read = try await structuredAnswer(reply, schema: schema, in: session)
            (reply, structured) = (read.reply, read.structured)
        }
        guard !reply.text.isEmpty || structured != nil else {
            throw CLICompletion.Failure.invalidOutput(session.tool, "empty answer")
        }
        let tokens = session.state.usage.total
        return try CLICompletion.Result(text: reply.text, structured: structured, inputTokens: tokens.input,
                                        outputTokens: tokens.output, costUSD: nil)
    }

    /// The JSON object of `first`, asking once more when it is complete but malformed.
    private static func structuredAnswer(_ first: Answer, schema: [String: Any],
                                         in session: Session) async throws -> (reply: Answer, structured: Any) {
        if let structured = parseJSON(first.text, schema: schema) { return (first, structured) }
        // A repair turn only helps a complete but malformed answer; re-sending a long one
        // that already hit the output limit just truncates it again.
        if !looksCutOff(first.text) {
            // One repair turn in the same session: the model sees its own answer.
            let repaired = try await answer("""
                Your last answer was not one valid JSON object matching the schema. Reply again with \
                only that JSON object — no prose, no Markdown fences.
                """, in: session, schema: schema)
            if let structured = parseJSON(repaired.text, schema: schema) { return (repaired, structured) }
        }
        throw CLICompletion.Failure.invalidOutput(session.tool, unreadable(first))
    }

    /// Why an answer that has no JSON object could not be read.
    private static func unreadable(_ reply: Answer) -> String {
        guard looksCutOff(reply.text) else { return "expected JSON, got \(reply.text.prefix(200))" }
        var turns = ""
        if reply.continuations > 0 {
            turns = " after \(reply.continuations) continuation turn" + (reply.continuations == 1 ? "" : "s")
        }
        return "the answer was cut off before its JSON ended (\(reply.text.count) characters" + turns + "). "
            + "Choose a model with a larger output limit, or split the request into smaller steps."
    }

    /// Instructions first (ACP has no system prompt), then the schema, then the prompt.
    private static func composePrompt(_ request: CLICompletion.Request) -> String {
        var parts: [String] = []
        if let system = request.systemPrompt { parts.append("<instructions>\n\(system)\n</instructions>") }
        if let schema = request.jsonSchema,
           let data = try? JSONSerialization.data(withJSONObject: schema, options: [.sortedKeys]) {
            parts.append("""
                <answer-format>
                Answer with exactly one JSON object that matches this JSON Schema, and nothing else — no \
                prose before or after it, no Markdown code fence:
                \(String(decoding: data, as: UTF8.self))
                </answer-format>
                """)
        }
        if request.readableFolder == nil {
            parts.append("Answer from the text given here; use no tools but the ones of MarkView named above, if any.")
        } else {
            // Refused calls cost a round trip each: say up front what works (provider-neutral wording).
            parts.append("Tools: only read-only file inspection and codebase search tools are available. Shell commands, "
                + "edits and web fetches are refused, so do not try them. The tools of MarkView named above, if any, work too.")
        }
        parts.append(request.prompt)
        return parts.joined(separator: "\n\n")
    }

    // MARK: - Models

    /// Start the assistant, open a session (no prompt, no tokens) and return the models it offers (`ACPModelListing`).
    static func listModels(_ tool: CLITool, toolPath: String) async throws -> [AIModelOption] {
        // Listing models runs no tool and needs no updates.
        let command = ACPConnection.Command(executable: toolPath, arguments: profile(tool, effort: nil, server: nil).arguments,
                                            workDir: FileManager.default.temporaryDirectory)
        let connection = ACPConnection(tool: tool, command: command,
                                       permit: { _ in false }, onUpdate: { _ in })
        try await connection.start()
        defer { connection.close() }
        _ = try await connection.request("initialize", [
            "protocolVersion": 1,
            "clientCapabilities": ["fs": ["readTextFile": false, "writeTextFile": false], "terminal": false],
        ])
        let session = try await connection.request("session/new", [
            "cwd": FileManager.default.temporaryDirectory.path, "mcpServers": [],
        ])
        let available = ((session["models"] as? [String: Any])?["availableModels"] as? [[String: Any]]) ?? []
        let models = available.compactMap { row -> AIModelOption? in
            guard let id = row["modelId"] as? String, !id.isEmpty else { return nil }
            // Copilot says how many premium requests a call costs ("0x" = included).
            let usage = ((row["_meta"] as? [String: Any])?["copilotUsage"] as? String).map { " · \($0) premium requests" } ?? ""
            return AIModelOption(id: id, name: row["name"] as? String ?? id, detail: (row["description"] as? String ?? id) + usage)
        }
        return models
    }
}
