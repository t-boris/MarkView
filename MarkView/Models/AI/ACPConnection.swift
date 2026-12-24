import Foundation
#if canImport(MarkViewCore)
import MarkViewCore
#endif

// MARK: - JSON-RPC connection

/// One `<cli> --acp` process and its JSON-RPC traffic. All state lives on `queue`.
// unchecked Sendable: all state is touched only on `queue`, a serial queue; `permit` and `onUpdate` are fixed at construction.
final class ACPConnection: @unchecked Sendable {
    /// What the process is started as.
    struct Command {
        let executable: String
        let arguments: [String]
        let workDir: URL
    }

    /// A tool call the assistant asks permission for.
    struct ToolCall {
        let kind: String
        /// What the assistant called it when it announced the call ("markview_call-markview_ask"), else in the request itself.
        let title: String
        let input: [String: Any]

        /// Whether it calls a tool of `server`: never a command or an edit, whatever its title says.
        func isTool(of server: AgentMCPServer) -> Bool {
            ["other", "read"].contains(kind) && title.contains(server.name) && AssistantCallTools.names.contains(where: title.contains)
        }
    }

    /// Whether a tool call may run.
    let permit: (ToolCall) -> Bool
    /// `session/update` notifications (the `update` object).
    let onUpdate: ([String: Any]) -> Void
    var sessionId: String?

    private let tool: CLITool
    private let spec: SubprocessSpec
    private let queue = DispatchQueue(label: "markview.acp")
    private var child: SubprocessChild?
    private var nextId = 1
    private var pending: [Int: CheckedContinuation<Data, Error>] = [:]
    private var lineBuffer = Data()
    private var stderrTail = ""
    private var failure: Error?
    /// The titles of the announced tool calls, by id: a permission request may carry only a short one.
    private var titles: [String: String] = [:]

    init(tool: CLITool, command: Command,
         permit: @escaping (ToolCall) -> Bool, onUpdate: @escaping ([String: Any]) -> Void) {
        self.tool = tool
        self.permit = permit
        self.onUpdate = onUpdate
        // Standard input stays open for the JSON-RPC requests; a stop ends the child's whole group two seconds after the request.
        self.spec = SubprocessSpec(
            executable: command.executable, arguments: command.arguments, cwd: command.workDir, timeout: 0
        ).with {
            $0.environment = ["PATH": CLIToolLocator.subprocessPath(toolPath: command.executable)]
            $0.keepsInputOpen = true
            $0.terminationGrace = 2
        }
    }

    func start() async throws {
        try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, Error>) in
            queue.async { self.launch(continuation) }
        }
    }

    /// Starts the process on `queue`, where its output and its exit are delivered too (in that order).
    private func launch(_ continuation: CheckedContinuation<Void, Error>) {
        do {
            let started = try Subprocess.start(spec, queue: queue, onStdout: { [weak self] data in
                self?.consume(data)
            }, onStderr: { [weak self] data in
                guard let self else { return }
                self.stderrTail = String((self.stderrTail + String(decoding: data, as: UTF8.self)).suffix(3000))
            }, onExit: { [weak self] child, exit in
                AgentProcesses.remove(child)
                guard let self else { return }
                let detail = self.stderrTail.trimmingCharacters(in: .whitespacesAndNewlines)
                let killed = exit.signaled && exit.status == SIGKILL
                let name = self.tool.displayName
                let message = (killed ? self.tool.provider.acp?.killedMessage : nil)
                    ?? "\(name) exited (\(exit.status))" + (detail.isEmpty ? "" : ": \(detail.suffix(400))")
                self.failAll(self.failure ?? CLICompletion.Failure.failed(self.tool, message))
            })
            child = started
            AgentProcesses.add(started)
            continuation.resume()
        } catch {
            continuation.resume(throwing: CLICompletion.Failure.failed(tool, error.localizedDescription))
        }
    }

    /// Send a request and wait for its result.
    func request(_ method: String, _ params: [String: Any]) async throws -> [String: Any] {
        // The parameters reach the queue as JSON bytes (a Sendable value), not as a `[String: Any]`.
        let encoded = try JSONSerialization.data(withJSONObject: params)
        let result: Data = try await withCheckedThrowingContinuation { continuation in
            queue.async {
                if let failure = self.failure { continuation.resume(throwing: failure); return }
                let id = self.nextId
                self.nextId += 1
                self.pending[id] = continuation
                let params = (try? JSONSerialization.jsonObject(with: encoded)) ?? [String: Any]()
                self.write(["jsonrpc": "2.0", "id": id, "method": method, "params": params])
            }
        }
        guard let object = try JSONSerialization.jsonObject(with: result) as? [String: Any] else {
            throw CLICompletion.Failure.invalidOutput(tool, "the ACP response was not a JSON object")
        }
        return object
    }

    /// Stop the turn (if any) and the process; waiting requests end as cancelled.
    func cancel() {
        queue.async {
            if let sessionId = self.sessionId {
                self.write(["jsonrpc": "2.0", "method": "session/cancel", "params": ["sessionId": sessionId]])
            }
            self.failAll(CancellationError())
        }
        // task: the kill that follows a polite stop 1 s later; weak self, and terminate() is idempotent
        queue.asyncAfter(deadline: .now() + 1) { [weak self] in self?.terminate() }
    }

    /// End everything with `error` (a timeout).
    func fail(_ error: CLICompletion.Failure) {
        queue.async {
            self.failAll(error)
            self.terminate()
        }
    }

    func close() {
        queue.async { self.terminate() }
    }

    // MARK: - Private (on queue)

    private func terminate() {
        child?.closeInput()
        child?.terminate()
    }

    private func failAll(_ error: Error) {
        if failure == nil { failure = error }
        let waiting = pending
        pending.removeAll()
        waiting.values.forEach { $0.resume(throwing: failure ?? error) }
    }

    private func write(_ message: [String: Any]) {
        guard let child else { return }  // not started: there is nobody to send to
        do {
            var data = try JSONSerialization.data(withJSONObject: message)
            data.append(0x0A)
            try child.writeInput(data)
        } catch {
            // The waiting request ends through the process's exit or the request's timeout.
            AppLog.app.error("ACP: a message could not be sent to \(self.tool.displayName): \(error.localizedDescription)")
        }
    }

    private func consume(_ data: Data) {
        lineBuffer.append(data)
        while let newline = lineBuffer.firstIndex(of: 0x0A) {
            let line = lineBuffer[lineBuffer.startIndex..<newline]
            lineBuffer = Data(lineBuffer[lineBuffer.index(after: newline)...])
            guard let message = (try? JSONSerialization.jsonObject(with: line)) as? [String: Any] else { continue }
            handle(message)
        }
    }

    private func handle(_ message: [String: Any]) {
        let method = message["method"] as? String
        // A response to one of our requests.
        if method == nil, let id = (message["id"] as? NSNumber)?.intValue, let continuation = pending.removeValue(forKey: id) {
            if let error = message["error"] as? [String: Any] {
                continuation.resume(throwing: CLICompletion.Failure.failed(tool, Self.readable(error, tool: tool)))
            } else {
                do {
                    let result = message["result"] as? [String: Any] ?? [:]
                    continuation.resume(returning: try JSONSerialization.data(withJSONObject: result))
                } catch {
                    continuation.resume(throwing: CLICompletion.Failure.invalidOutput(tool, "the ACP response was not valid JSON"))
                }
            }
            return
        }
        guard let method else { return }
        let params = message["params"] as? [String: Any] ?? [:]
        // A request from Cline: only permissions are answered; the rest is declined.
        if let id = message["id"] {
            if method == "session/request_permission" {
                let call = params["toolCall"] as? [String: Any] ?? [:]
                let title = (call["toolCallId"] as? String).flatMap { titles[$0] } ?? call["title"] as? String ?? ""
                let allowed = permit(ToolCall(kind: call["kind"] as? String ?? "other", title: title, input: call["rawInput"] as? [String: Any] ?? [:]))
                let options = params["options"] as? [[String: Any]] ?? []
                let wanted = allowed ? ["allow_once", "allow_always"] : ["reject_once", "reject_always"]
                if let option = options.first(where: { wanted.contains($0["kind"] as? String ?? "") }),
                   let optionId = option["optionId"] {
                    write(["jsonrpc": "2.0", "id": id, "result": ["outcome": ["outcome": "selected", "optionId": optionId]]])
                } else {
                    write(["jsonrpc": "2.0", "id": id, "result": ["outcome": ["outcome": "cancelled"]]])
                }
            } else {
                write(["jsonrpc": "2.0", "id": id, "error": ["code": -32601, "message": "\(method) is not supported by MarkView"]])
            }
            return
        }
        if method == "session/update", let update = params["update"] as? [String: Any] {
            if update["sessionUpdate"] as? String == "tool_call", let call = update["toolCallId"] as? String { titles[call] = update["title"] as? String }
            onUpdate(update)
        }
    }

    /// A JSON-RPC error as a sentence; sign-in problems say how to sign in.
    private static func readable(_ error: [String: Any], tool: CLITool) -> String {
        var message = error["message"] as? String ?? "error \(error["code"] ?? "")"
        if let data = error["data"] as? [String: Any], let detail = data["message"] as? String ?? data["details"] as? String {
            message += ": " + detail
        } else if let detail = error["data"] as? String {
            message += ": " + detail
        }
        if message.localizedCaseInsensitiveContains("unauthorized") || message.localizedCaseInsensitiveContains("auth") {
            message += " — sign in with `\(tool.binaryName) \(tool.loginCommand)` (DDE Settings → \(tool.displayName) → Login in Terminal)."
        }
        return message
    }
}
