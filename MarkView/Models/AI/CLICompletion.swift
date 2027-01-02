import Foundation
import os
#if canImport(MarkViewCore)
import MarkViewCore
#endif

/// One-shot, non-interactive completion through an assistant's CLI (`AssistantProvider.completion`) or over ACP.
///
/// App features (selection actions, translation, diagrams, Recursive Insight) use
/// this instead of calling a provider's HTTP API, so they run on whichever CLI and
/// model the user picked in `AIAssistantPreferences`. Unlike the AI console, a
/// completion can never change files: Claude runs with no tools (or read-only ones),
/// Codex in its read-only sandbox. The prompt goes over stdin, so its size is not
/// bounded by the argument-list limit.
enum CLICompletion {

    /// How many runs one action starts at the same time when their answers do not depend on each other (`SideBySide.map`): the
    /// sections of a translation, the passages of a book chapter, the scenarios of an X-Ray trace, the attachments of an intake, the
    /// web and API branches of an End-to-End QA run (`QARunner.branchLimit`).
    static let sideBySide = 3

    /// A window's assistant captured when an operation starts, including the CLI default model (nil).
    struct Assistant: Sendable {
        let tool: CLITool
        let model: String?

        static func project(_ project: URL?) -> Assistant {
            chosen(tool: AIAssistantPreferences.backend(project: project), project: project)
        }

        /// `tool` with the model chosen for it in `project` (the toolbar's assistant menu or Settings). It never reads the model a running
        /// agent tab reports: a tab shows what its session was started with or switched to with /model, and an operation such as
        /// End-to-End QA must not follow that.
        static func chosen(tool: CLITool, project: URL?) -> Assistant {
            Assistant(tool: tool, model: AIAssistantPreferences.model(for: tool, project: project))
        }
    }

    struct Request: Sendable {
        private enum Schema: Sendable {
            case absent
            case json(Data)
            case invalid
        }
        private struct InvalidSchema: LocalizedError {
            var errorDescription: String? { "The assistant request's JSON schema is not valid JSON." }
        }
        /// The project the request works for: its assistant and models answer it (BUG-021).
        /// nil only outside any project; then the defaults apply.
        let project: URL?
        var prompt: String
        var systemPrompt: String? = nil
        /// JSON Schema the answer must match; the parsed object is `Result.structured`.
        private var schema: Schema = .absent
        var jsonSchema: [String: Any]? {
            get {
                guard case .json(let data) = schema else { return nil }
                do { return try JSONSerialization.jsonObject(with: data) as? [String: Any] }
                catch { return nil }
            }
            set {
                guard let newValue else { schema = .absent; return }
                guard JSONSerialization.isValidJSONObject(newValue) else { schema = .invalid; return }
                do { schema = .json(try JSONSerialization.data(withJSONObject: newValue)) }
                catch { schema = .invalid }
            }
        }
        /// Folder the CLI may read with its own tools. nil = no file access at all.
        var readableFolder: URL? = nil
        /// Further folders the CLI may read (a folder X-Ray's whole project); paths in the answer
        /// stay relative to `readableFolder`.
        var extraReadableFolders: [URL] = []
        /// The folders the person linked to the project are readable too. False for an answer about the project's own folder only.
        var readsLinkedFolders = true
        /// A run that reads `readableFolder` may start subagents for independent parts. False for a call whose answer is one model
        /// built from the whole folder, where each subagent reads the same code again (X-Ray's code analysis and traces, BUG-135).
        var subagents = true
        /// Wall-clock limit; nil for long-running user-controlled work with explicit cancellation.
        var timeout: TimeInterval? = 180
        /// Set only to force a CLI (translation); otherwise `tool` is the project's assistant.
        var toolOverride: CLITool? = nil
        /// An operation tied to an open window uses that window's assistant throughout the operation.
        var assistantOverride: Assistant? = nil
        /// nil = the model selected for `tool` for the project (or the CLI default).
        var model: String? = nil
        /// Reasoning effort ("low", "medium", "high"); nil = the CLI's configured default.
        /// Low roughly halves the time of large structured answers.
        var effort: String? = nil
        /// Web search and fetching for research (Claude WebSearch/WebFetch, Codex --search).
        var allowWeb = false
        /// Images the prompt refers to. Claude opens them with its Read tool (so they must lie under
        /// `readableFolder`) and the prompt names their paths; Codex also gets them attached.
        var images: [URL] = []
        /// The text answer is read by the app, not shown: assumptions the call went on with are taken out of the text (`Result.assumptions`).
        var readsAnswerText = false
        /// The work this call belongs to: what the person sees its questions and notes under. Set by `AIOperation`.
        var work: AssistantWork? = nil
        /// What the call is, from the app's list of operations. Set by `AIOperation`, which every call goes through.
        var operation: AssistantOperation? = nil
        /// What the call is about within its operation: a slug, a chapter, an environment. Never a prompt.
        var detail = ""
        /// What the call is made for, when its caller has one: a feature, a bug, a Cockpit run and its step, a QA scenario and
        /// its run. The usage ledger files the call under it.
        var task: UsageTask? = nil

        /// The rest of a request is set by name, in place or with `with`.
        init(project: URL?, prompt: String, systemPrompt: String? = nil, jsonSchema: [String: Any]? = nil,
             readableFolder: URL? = nil) {
            self.project = project
            self.prompt = prompt
            self.systemPrompt = systemPrompt
            self.readableFolder = readableFolder
            self.jsonSchema = jsonSchema
        }

        /// A copy with `change` applied.
        func with(_ change: (inout Request) -> Void) -> Request {
            var copy = self
            change(&copy)
            return copy
        }

        func validateSchema() throws {
            if case .invalid = schema { throw InvalidSchema() }
        }

        var tool: CLITool {
            get { assistantOverride?.tool ?? toolOverride ?? AIAssistantPreferences.backend(project: project) }
            set { assistantOverride = nil; toolOverride = newValue }
        }
        var resolvedModel: String? {
            if let assistantOverride { return assistantOverride.model }
            return model ?? AIAssistantPreferences.model(for: tool, project: project)
        }
        /// The project's X-Ray model for this request's CLI.
        var xrayModel: String? { AIAssistantPreferences.xrayModel(for: tool, project: project) }
    }

    struct Result: Sendable {
        private struct InvalidStructuredOutput: LocalizedError {
            var errorDescription: String? { "The assistant's structured answer is not valid JSON." }
        }
        let text: String
        private let structuredJSON: Data?
        /// Decode a fresh value for each caller so mutable Foundation objects never cross executors.
        var structured: Any? {
            guard let structuredJSON else { return nil }
            return try? JSONSerialization.jsonObject(with: structuredJSON, options: [.fragmentsAllowed])
        }
        let inputTokens: Int
        let outputTokens: Int
        /// Claude reports the cost of a run; Codex reports tokens only.
        let costUSD: Double?
        /// Tool calls the CLI refused (Claude `permission_denials`): the tool and its query or URL.
        var refused: [(tool: String, input: String)] = []
        /// What the assistant went on with because the person did not answer its question, in its own words.
        var assumptions: [String] = []
        /// The key of the call's entry in the usage ledger; nil for a result no run of an assistant produced.
        var usageKey: String? = nil

        init(text: String, structured: Any?, inputTokens: Int, outputTokens: Int, costUSD: Double?) throws {
            self.text = text
            if let structured {
                guard JSONSerialization.isValidJSONObject([structured]) else {
                    throw InvalidStructuredOutput()
                }
                structuredJSON = try JSONSerialization.data(withJSONObject: structured, options: [.fragmentsAllowed])
            } else {
                structuredJSON = nil
            }
            self.inputTokens = inputTokens
            self.outputTokens = outputTokens
            self.costUSD = costUSD
        }

        /// The answer as the feature reads it: the field with the assumptions is not part of a structured answer, and a section with them
        /// stays only in a text that is shown (`tookAssumption`: a call that took none has no section, whatever its text looks like).
        func settled(for request: Request, tookAssumption: Bool) throws -> Result {
            var (answer, value, assumptions) = (text, structured, [String]())
            if request.jsonSchema != nil {
                if let whole = value { (value, assumptions) = AssistantCallTools.separated(whole) }
            } else if tookAssumption {
                let parts = AssistantCallTools.separated(text: text)
                assumptions = parts.assumptions
                if request.readsAnswerText { answer = parts.answer }
            }
            var result = try Result(text: answer, structured: value, inputTokens: inputTokens, outputTokens: outputTokens, costUSD: costUSD)
            result.refused = refused
            result.assumptions = assumptions
            return result
        }
    }

    enum Failure: LocalizedError {
        case toolNotFound(CLITool, String)
        case failed(CLITool, String)
        case timedOut(CLITool, TimeInterval)
        case invalidOutput(CLITool, String)

        var errorDescription: String? {
            switch self {
            case .toolNotFound(let tool, let hint):
                return "\(tool.displayName) (`\(tool.binaryName)`) was not found. \(hint) "
                    + "Set the path in DDE Settings → AI CLI Tools, or pick the other assistant."
            case .failed(let tool, let detail):
                return "\(tool.displayName) failed: \(detail)"
            case .timedOut(let tool, let seconds):
                return "\(tool.displayName) did not finish within \(Int(seconds)) s."
            case .invalidOutput(let tool, let detail):
                return "\(tool.displayName) returned an answer in an unexpected format: \(detail)"
            }
        }
    }

    /// What the assistant is doing during a run, for progress displays.
    typealias Activity = CompletionActivity

    /// Run one completion. `onDelta` receives text as it arrives — token by token
    /// for Claude, the whole answer at once for Codex (it does not stream).
    /// `onActivity` reports file reads, searches and answer growth as they happen.
    /// Cancelling the calling task terminates the CLI process.
    static func run(_ request: Request,
                    onDelta: (@Sendable (String) -> Void)? = nil,
                    onActivity: (@Sendable (Activity) -> Void)? = nil) async throws -> Result {
        try request.validateSchema()
        let tool = request.tool
        let model = request.resolvedModel
        // However the run ends, the call is written to the usage ledger with what it used.
        let record = AssistantCallRecord(request, tool: tool, model: model)
        let run = Run(tool: tool, model: model, record: record)
        do {
            var result = try await reachingThePerson(request, run: run, onDelta: onDelta, onActivity: onActivity)
            result.usageKey = record.key
            record.ended(.ok)
            return result
        } catch is CancellationError {
            record.ended(.cancelled)
            throw CancellationError()
        } catch {
            if case Failure.timedOut = error { record.ended(.timeout) } else { record.ended(.failed) }
            throw error
        }
    }

    /// What every step of one run needs: the assistant, the model asked for and where the run's usage is kept.
    private struct Run {
        let tool: CLITool
        let model: String?
        let record: AssistantCallRecord
    }

    /// Runs `request` with the tools that ask the person and tell them the progress, when the app serves them.
    private static func reachingThePerson(_ request: Request, run: Run,
                                          onDelta: (@Sendable (String) -> Void)?,
                                          onActivity: (@Sendable (Activity) -> Void)?) async throws -> Result {
        let clock = run.record.clock
        // A model server has no tools to ask the person with, so its run carries no channel.
        guard run.tool.provider.server == nil, let work = request.work,
              let call = await AssistantQuestions.shared.open(work, clock: clock) else {
            return try await execute(request, run: run, channel: nil, onDelta: onDelta, onActivity: onActivity)
        }
        let outcome: Swift.Result<Result, Error>
        do {
            outcome = .success(try await execute(AssistantCallTools.equip(request), run: run,
                                                 channel: AssistantChannel(server: call.server, clock: clock),
                                                 onDelta: onDelta, onActivity: onActivity))
        } catch {
            outcome = .failure(error)
        }
        await AssistantQuestions.shared.close(call.token)
        let tookAssumption = await !AssistantQuestions.shared.assumptions(of: work).isEmpty
        return try outcome.get().settled(for: request, tookAssumption: tookAssumption)
    }

    private static func execute(_ request: Request, run: Run, channel: AssistantChannel?,
                                onDelta: (@Sendable (String) -> Void)?,
                                onActivity: (@Sendable (Activity) -> Void)?) async throws -> Result {
        let (tool, model, record) = (run.tool, run.model, run.record)
        if let server = tool.provider.server {
            return try await executeOnServer(server, request, run: run, onDelta: onDelta)
        }
        let toolPath = try path(of: tool)
        let workDir = request.readableFolder ?? scratchDirectory()
        if tool.usesACP {
            let launch = ACPAssistant.Launch(tool: tool, toolPath: toolPath, model: model, workDir: workDir, channel: channel,
                                             used: { record.reported($0) })
            return try await ACPAssistant.run(request, launch: launch, onDelta: onDelta, onActivity: onActivity)
        }

        guard let completion = tool.provider.completion else {
            throw Failure.failed(tool, "has no one-shot mode")
        }
        let launch = try completion.launch(launchRequest(request, model: model, workDir: workDir, server: channel?.server))
        defer { launch.temporaryFiles.forEach(removeTemporaryFile) }

        // The session a run keeps (`CompletionLaunch.keepsSession`) is written down while the CLI runs and deleted when it ends.
        let session = RunSession(tool: tool, executable: toolPath, record: record)
        var sink = CompletionSink(onDelta: onDelta, onActivity: onActivity)
        if launch.keepsSession {
            sink.onSession = { session.opened($0) }
        }
        let command = CompletionCommand(executable: toolPath, arguments: launch.arguments, workDir: workDir,
                                        input: launch.input, timeout: request.timeout, clock: channel?.clock)
        let invocation = Invocation(tool: tool, command: command, parser: completion.makeParser(), sink: sink,
                                    used: { record.reported($0) })
        let raw = try await output(of: invocation, deleting: session)
        return try result(of: raw, for: request, tool: tool)
    }

    /// A run on a model server: one request over HTTP. The server reads no files, runs no tools and sees no images, so a request that
    /// needs them is refused at once instead of being answered from a prompt that lacks them.
    private static func executeOnServer(_ server: any AssistantServerSupport, _ request: Request, run: Run,
                                        onDelta: (@Sendable (String) -> Void)?) async throws -> Result {
        let tool = run.tool
        guard let address = CLIToolLocator.resolve(tool) else {
            throw Failure.failed(tool, "no server address is set. Enter it in DDE Settings → AI CLI Tools.")
        }
        guard request.readableFolder == nil, request.extraReadableFolders.isEmpty else {
            throw Failure.failed(tool, "this request reads the project's files, which a model server cannot. Pick a CLI assistant for it.")
        }
        guard request.images.isEmpty else {
            throw Failure.failed(tool, "a model server cannot look at images. Pick another assistant for this request.")
        }
        guard let model = run.model, !model.isEmpty else {
            throw Failure.failed(tool, "no model is chosen, and it has no default. Choose one in the assistant menu.")
        }
        let schema = try request.jsonSchema.map { try JSONSerialization.data(withJSONObject: $0) }
        let chat = ServerChatRequest(model: model, systemPrompt: request.systemPrompt, prompt: request.prompt, schemaJSON: schema,
                                     timeout: request.timeout, onDelta: onDelta)
        do {
            let answer = try await server.chat(chat, address: address)
            run.record.reported(answer.usage)
            var raw = CompletionOutput()
            raw.text = answer.text
            raw.usage = answer.usage
            return try result(of: raw, for: request, tool: tool)
        } catch let error as AssistantServerError {
            if case .timedOut(let seconds) = error { throw Failure.timedOut(tool, seconds) }
            throw Failure.failed(tool, error.localizedDescription)
        }
    }

    private static func path(of tool: CLITool) throws -> String {
        if let toolPath = CLIToolLocator.resolve(tool) { return toolPath }
        let hint = CLIToolLocator.override(for: tool).map { "The configured path does not exist: \($0)." }
            ?? "Searched: \(CLIToolLocator.searchDirectories().joined(separator: ", "))."
        throw Failure.toolNotFound(tool, hint)
    }

    private static func launchRequest(_ request: Request, model: String?, workDir: URL, server: AgentMCPServer?) -> CompletionLaunchRequest {
        CompletionLaunchRequest(
            prompt: request.prompt, systemPrompt: request.systemPrompt, jsonSchema: request.jsonSchema,
            readableFolder: request.readableFolder, extraReadableFolders: request.extraReadableFolders,
            linkedFolders: { request.readsLinkedFolders ? request.readableFolder.map { LinkedFolders.load(project: $0).map(\.url) } ?? [] : [] },
            allowWeb: request.allowWeb, images: request.images, effort: request.effort, model: model,
            workDir: workDir, scratchDirectory: scratchDirectory, subagents: request.subagents, callServer: server)
    }

    private static func removeTemporaryFile(_ file: URL) {
        do {
            try FileManager.default.removeItem(at: file)
        } catch {
            AppLog.app.error("[CLICompletion] a run's file stays in the scratch folder: \(error.localizedDescription, privacy: .private)")
        }
    }

    /// Runs the CLI to its end, then deletes the session it kept, however the run ended.
    private static func output(of invocation: Invocation, deleting session: RunSession) async throws -> CompletionOutput {
        let raw: CompletionOutput
        do {
            raw = try await withTaskCancellationHandler {
                try await invocation.start()
            } onCancel: {
                invocation.cancel()
            }
        } catch {
            await session.delete()
            throw error
        }
        await session.delete()
        return raw
    }

    private static func result(of raw: CompletionOutput, for request: Request, tool: CLITool) throws -> Result {
        var structured = raw.structured
        if request.jsonSchema != nil && structured == nil {
            // An assistant that cannot return a structured answer separately gives the schema-shaped answer as the message text.
            guard let data = raw.text.data(using: .utf8),
                  let object = try? JSONSerialization.jsonObject(with: data) else {
                throw Failure.invalidOutput(tool, "expected JSON, got \(raw.text.prefix(200))")
            }
            structured = object
        }
        let tokens = raw.usage.total
        var result = try Result(text: raw.text, structured: structured, inputTokens: tokens.input,
                                outputTokens: tokens.output, costUSD: raw.costUSD)
        result.refused = raw.refused
        return result
    }

    // MARK: - Helpers

    /// Empty working directory for runs that must not see any files.
    private static func scratchDirectory() -> URL {
        #if MARKVIEW_HOSTED_TEST_HOST
        let environment = ProcessInfo.processInfo.environment
        if let homePath = environment["MARKVIEW_CLI_TEST_HOME"],
           environment["CFFIXED_USER_HOME"] == homePath,
           let scratchPath = environment["MARKVIEW_CLI_TEST_SCRATCH"] {
            let home = URL(fileURLWithPath: homePath).resolvingSymlinksInPath()
            let root = home.deletingLastPathComponent()
            let scratch = URL(fileURLWithPath: scratchPath).resolvingSymlinksInPath()
            let temporaryRoot = URL(fileURLWithPath: "/tmp").resolvingSymlinksInPath()
            if home.lastPathComponent == "home", root.lastPathComponent.hasPrefix("mvcli-test-"),
               home.path.hasPrefix(temporaryRoot.path + "/"),
               scratch.path == root.appendingPathComponent("scratch", isDirectory: true).path {
                createScratch(scratch)
                return scratch
            }
        }
        #endif
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("markview-cli", isDirectory: true)
        createScratch(url)
        return url
    }

    /// A folder that cannot be made is logged; the run that needs it then fails with the CLI's or the file system's own error.
    private static func createScratch(_ url: URL) {
        do {
            try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        } catch {
            AppLog.app.error("[CLICompletion] cannot create the scratch folder: \(error.localizedDescription, privacy: .private)")
        }
    }
}

// MARK: - Process plumbing

/// The command line of one run.
private struct CompletionCommand {
    let executable: String
    let arguments: [String]
    let workDir: URL
    /// What goes to the CLI's standard input.
    let input: String
    let timeout: TimeInterval?
    /// Told how to stop and restart the time limit.
    let clock: AssistantCallClock?
}

/// One CLI process: feeds stdin, hands each JSON line of its output to the provider's parser, enforces the timeout.
/// All mutable state is touched only on `queue`.
// unchecked Sendable: every mutable property is touched only on `queue`, a serial queue.
private final class Invocation: @unchecked Sendable {
    private let tool: CLITool
    private let spec: SubprocessSpec
    private let timeout: TimeInterval?
    private let parser: any CompletionStreamParser
    private let sink: CompletionSink
    private let clock: AssistantCallClock?
    /// Told what the run used when it ends, however it ends.
    private let used: @Sendable (CompletionUsage) -> Void
    private let queue = DispatchQueue(label: "markview.cli-completion")

    private var output = CompletionOutput()
    private var lineBuffer = ""
    private var stderrTail = ""
    private var cancelled = false
    private var child: SubprocessChild?
    private var ended: SubprocessExit?
    private var continuation: CheckedContinuation<CompletionOutput, Error>?

    init(tool: CLITool, command: CompletionCommand, parser: any CompletionStreamParser, sink: CompletionSink,
         used: @escaping @Sendable (CompletionUsage) -> Void) {
        self.used = used
        self.tool = tool
        self.timeout = command.timeout
        self.parser = parser
        self.sink = sink
        self.clock = command.clock
        // The prompt goes to the child's standard input, which is then closed. The timeout ends the child's whole group
        // (a CLI's own helpers included), with two seconds between the request and the kill.
        self.spec = SubprocessSpec(
            executable: command.executable, arguments: command.arguments, cwd: command.workDir, timeout: command.timeout ?? 0
        ).with {
            $0.environment = ["PATH": CLIToolLocator.subprocessPath(toolPath: command.executable)]
            $0.stdin = Data(command.input.utf8)
            $0.terminationGrace = 2
        }
    }

    func start() async throws -> CompletionOutput {
        try await withCheckedThrowingContinuation { continuation in
            queue.async { self.launch(continuation) }
        }
    }

    func cancel() {
        queue.async {
            self.cancelled = true
            self.child?.terminate()
        }
    }

    /// Runs on `queue`, which is also where the child's output and its exit are delivered, in that order.
    private func launch(_ continuation: CheckedContinuation<CompletionOutput, Error>) {
        if cancelled { continuation.resume(throwing: CancellationError()); return }
        self.continuation = continuation
        do {
            let started = try Subprocess.start(spec, queue: queue, onStdout: { [weak self] data in
                self?.consume(data)
            }, onStderr: { [weak self] data in
                guard let self else { return }
                self.stderrTail = String((self.stderrTail + String(decoding: data, as: UTF8.self)).suffix(4000))
            }, onExit: { [weak self] child, exit in
                AgentProcesses.remove(child)
                guard let self else { return }
                self.ended = exit
                self.consume(Data("\n".utf8))  // flush a final line without newline
                self.finish()
            })
            child = started
            clock?.attach(pause: { started.pauseTimeout() }, resume: { started.resumeTimeout() })
            AgentProcesses.add(started)
        } catch {
            self.continuation = nil
            continuation.resume(throwing: CLICompletion.Failure.failed(tool, error.localizedDescription))
        }
    }

    private func consume(_ data: Data) {
        lineBuffer += String(decoding: data, as: UTF8.self)
        while let newline = lineBuffer.firstIndex(of: "\n") {
            let line = String(lineBuffer[..<newline])
            lineBuffer = String(lineBuffer[lineBuffer.index(after: newline)...])
            guard let json = (try? JSONSerialization.jsonObject(with: Data(line.utf8))) as? [String: Any] else { continue }
            parser.handle(json, output: &output, sink: sink)
        }
    }

    private func finish() {
        guard let continuation else { return }
        self.continuation = nil
        used(output.usage)
        if cancelled {
            continuation.resume(throwing: CancellationError())
        } else if ended?.timedOut == true, let timeout {
            continuation.resume(throwing: CLICompletion.Failure.timedOut(tool, timeout))
        } else if let message = output.errorMessage {
            continuation.resume(throwing: CLICompletion.Failure.failed(tool, message))
        } else if let status = ended?.status, status != 0 {
            let detail = stderrTail.trimmingCharacters(in: .whitespacesAndNewlines)
            continuation.resume(throwing: CLICompletion.Failure.failed(
                tool, "exit code \(status)" + (detail.isEmpty ? "" : " — \(detail.suffix(600))")))
        } else if output.text.isEmpty && output.structured == nil {
            continuation.resume(throwing: parser.warning.map { CLICompletion.Failure.failed(tool, $0) }
                                ?? CLICompletion.Failure.invalidOutput(tool, "empty answer"))
        } else {
            continuation.resume(returning: output)
        }
    }
}
