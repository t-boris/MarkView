import Foundation
import os

/// What an agent run left behind: its text (the final answer, or what streamed before it
/// stopped), what it read, fetched and searched, and why it stopped early.
struct JobOutcome {
    var text: String
    var reads: [String]
    var urls: [String]
    var queries: [String]
    /// Why the run stopped early (cancel, timeout, error, no answer).
    var failure: String?
    /// The CLI refused web searches or fetches: the findings lack what they would have found.
    var webRefused: String? = nil

    /// Workspace-relative files read, in order, without duplicates or files outside the root.
    func filesRead(root: URL) -> [String] {
        var result: [String] = []
        let base = root.standardizedFileURL.path + "/"
        for path in reads {
            let full = path.hasPrefix("/") ? URL(fileURLWithPath: path).standardizedFileURL.path
                : root.appendingPathComponent(path).standardizedFileURL.path
            guard full.hasPrefix(base) else { continue }
            let relative = String(full.dropFirst(base.count))
            if !result.contains(relative) { result.append(relative) }
        }
        return result
    }
}

/// What one agent run of a job asks for.
struct AgentRun: Sendable {
    var prompt: String
    /// The project the agent reads.
    var root: URL
    var web: Bool
    /// Ignored when `system` is given.
    var titled: Bool = false
    /// The system prompt; nil for the research one.
    var system: String? = nil
    /// The progress line while the answer streams.
    var writing: String = "Writing the report"
    var toolOverride: CLITool? = nil
    var effort: String? = nil
    var operation: AssistantOperation
    /// What the run is about within its operation: a branch, a check.
    var detail = ""
}

/// Who follows a run while it works; called on the CLI's background threads.
struct AgentRunObservers: Sendable {
    var onText: (@Sendable (String) -> Void)? = nil
    var onQuery: (@Sendable (String) -> Void)? = nil
}

/// A compact helper call that answers with JSON of a given schema.
struct StructuredAsk {
    var prompt: String
    var system: String
    var schema: [String: Any]
    var root: URL
    var readableFolder: URL? = nil
    var toolOverride: CLITool? = nil
    var effort: String = "low"
    var timeout: TimeInterval? = nil
    var operation: AssistantOperation
    var detail = ""
}

/// A running job as its body sees it: progress updates and the agent run.
@MainActor
final class JobHandle {
    let id: UUID
    private weak var owner: ResearchJobs?

    init(id: UUID, owner: ResearchJobs) {
        self.id = id
        self.owner = owner
    }

    func update(_ step: String) { owner?.setStep(step, for: id) }

    /// Runs the agent over the run's root with the research system prompt. Cancel, errors and the
    /// timeout end it early; the text streamed so far is kept (DEC-004, DEC-012).
    func run(_ run: AgentRun, observers: AgentRunObservers = AgentRunObservers()) async -> JobOutcome {
        let minutes = ResearchSettings.timeoutMinutes
        let request = completionRequest(run, minutes: minutes)
        let log = RunLog()
        let started = Date()
        update("Thinking")
        do {
            let result = try await AIOperation<CLICompletion.Request, CLICompletion.Result>.ask(request, as: run.operation,
                onDelta: { log.append(text: $0); observers.onText?($0) },
                onActivity: activityHandler(for: run, log: log, observers: observers))
            result.record(in: owner?.project.database)
            return Self.outcome(of: result, log: log)
        } catch {
            let snapshot = log.snapshot()
            let failure = Self.failureDescription(error, started: started, timeoutMinutes: minutes)
            return JobOutcome(text: snapshot.text, reads: snapshot.reads, urls: snapshot.urls, queries: snapshot.queries, failure: failure)
        }
    }

    private func completionRequest(_ run: AgentRun, minutes: Int) -> CLICompletion.Request {
        var request = CLICompletion.Request(project: run.root, prompt: run.prompt,
                                            systemPrompt: run.system ?? ResearchPrompt.system(web: run.web, titled: run.titled),
                                            readableFolder: run.root)
        request.allowWeb = run.web
        request.toolOverride = run.toolOverride
        request.effort = run.effort
        request.detail = run.detail
        request.timeout = TimeInterval(minutes * 60)
        return request
    }

    /// Turns the run's activity into progress lines and passes text breaks and web queries to the observers.
    private func activityHandler(for run: AgentRun, log: RunLog,
                                 observers: AgentRunObservers) -> @Sendable (CLICompletion.Activity) -> Void {
        let root = run.root, writing = run.writing
        return { [weak self] activity in
            switch activity {
            case .writing, .answerDelta: break
            // A tool call or a pause ends the text block the agent was writing, and the CLI hands over the next block
            // with nothing between them ("First line." + "NODE {…}"): the break keeps a node line on its own line.
            default: observers.onText?("\n")
            }
            if case .webSearch(let query) = activity { observers.onQuery?(query) }
            guard var step = log.record(activity, root: root) else { return }
            if case .writing = activity { step = writing }
            Task { @MainActor in self?.update(step) }
        }
    }

    private static func outcome(of result: CLICompletion.Result, log: RunLog) -> JobOutcome {
        let snapshot = log.snapshot()
        let text = result.text.isEmpty ? snapshot.text : result.text
        // Refused web calls were never sent: they leave the lists, and the run lost web access (DEC-004).
        let refusedWeb = result.refused.filter { isWebTool($0.tool) }
        return JobOutcome(text: text, reads: snapshot.reads,
                          urls: snapshot.urls.filter { url in !refusedWeb.contains { $0.input == url } },
                          queries: snapshot.queries.filter { query in !refusedWeb.contains { $0.input == query } },
                          failure: text.isEmpty ? "the assistant returned no answer" : nil,
                          webRefused: refusedWeb.isEmpty ? nil
                            : "web access was refused (\(refusedWeb.count) search or fetch call\(refusedWeb.count == 1 ? "" : "s"))")
    }

    private static func failureDescription(_ error: Error, started: Date, timeoutMinutes: Int) -> String {
        let elapsed = Int(Date().timeIntervalSince(started))
        if error is CancellationError || Task.isCancelled {
            return "cancelled after \(elapsed / 60):\(String(format: "%02d", elapsed % 60))"
        }
        if case CLICompletion.Failure.timedOut = error {
            return "timed out after \(timeoutMinutes) min"
        }
        return "the assistant stopped: \(error.localizedDescription)"
    }

    /// Runs a compact structured helper call (inquiry planning, claim verification, synthesis) with no file writes.
    func runStructured<T: Decodable>(_ ask: StructuredAsk) async -> T? {
        var request = CLICompletion.Request(project: ask.root, prompt: ask.prompt, systemPrompt: ask.system,
                                            jsonSchema: ask.schema, readableFolder: ask.readableFolder)
        request.allowWeb = false
        request.toolOverride = ask.toolOverride
        request.effort = ask.effort
        request.detail = ask.detail
        request.timeout = ask.timeout ?? min(TimeInterval(ResearchSettings.timeoutMinutes * 60), 180)
        let operation = AIOperation<CLICompletion.Request, T>(
            ask.operation,
            maxRepairAttempts: 1,
            allowTextSalvage: true,
            buildRequest: { $0 },
            onResult: { [weak self] result in
                await MainActor.run { result.record(in: self?.owner?.project.database) }
            }
        )
        do {
            return try await operation.execute(request).output
        } catch {
            return nil
        }
    }

    private static func isWebTool(_ name: String) -> Bool {
        let lower = name.lowercased()
        return lower == "websearch" || lower == "webfetch" || lower == "search_web"
            || lower == "read_url_content" || lower == "read_url"
            || lower.contains("web") || lower.contains("url")
    }
}

/// Collects a run's streamed text and tool use from the CLI's background callbacks.
private final class RunLog: Sendable {
    private struct State: Sendable {
        var text = ""
        var reads: [String] = []
        var urls: [String] = []
        var queries: [String] = []
    }
    private let state = OSAllocatedUnfairLock(initialState: State())

    func append(text part: String) { state.withLock { $0.text += part } }

    /// Records the activity; returns the progress line for it, if any.
    func record(_ activity: CLICompletion.Activity, root: URL) -> String? {
        state.withLock { Self.noteSources(of: activity, in: &$0) }
        return Self.progressLine(for: activity, base: root.standardizedFileURL.path + "/")
    }

    private static func noteSources(of activity: CLICompletion.Activity, in state: inout State) {
        switch activity {
        case .read(let path):
            state.reads.append(path)
        case .webSearch(let query):
            if !state.queries.contains(query) { state.queries.append(query) }
        case .webFetch(let url):
            if !state.urls.contains(url) { state.urls.append(url) }
        default:
            break
        }
    }

    private static func shortened(_ path: String, base: String) -> String {
        path.hasPrefix(base) ? String(path.dropFirst(base.count)) : path
    }

    private static func progressLine(for activity: CLICompletion.Activity, base: String) -> String? {
        switch activity {
        case .read(let path):
            return "Reading " + shortened(path, base: base)
        case .search(let pattern):
            return "Searching “\(pattern.prefix(50))”"
        case .run(let command):
            return "Running " + String(command.prefix(60))
        case .webSearch(let query):
            return "Searching the web: “\(query.prefix(60))”"
        case .webFetch(let url):
            return "Reading " + String(url.prefix(70))
        case .thinking:
            return "Thinking"
        case .writing:
            return "Writing the report"
        case .answerDelta:
            return nil
        }
    }

    func snapshot() -> (text: String, reads: [String], urls: [String], queries: [String]) {
        state.withLock { ($0.text, $0.reads, $0.urls, $0.queries) }
    }
}
