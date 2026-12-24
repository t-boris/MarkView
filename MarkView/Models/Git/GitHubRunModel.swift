import Foundation
import Combine
#if canImport(MarkViewCore)
import MarkViewCore
#endif

// MARK: - One workflow run (its editor tab)

@MainActor
final class GitHubRunModel: ObservableObject {
    let runId: Int
    /// The run's repository (fixed, whatever the Git tab selects later).
    let client: GitHubClient
    private weak var store: GitHubStore?

    @Published private(set) var run: GHRun?
    @Published private(set) var jobs: [GHJob] = []
    @Published var selectedJob: Int?
    /// Log lines by job, then by step number.
    @Published private(set) var logs: [Int: [Int: [GHLogLine]]] = [:]
    @Published private(set) var loadingLog: Set<Int> = []
    @Published var error: String?
    @Published private(set) var busy = false
    /// The AI's reading of the failure (streamed).
    @Published private(set) var explanation = ""
    @Published private(set) var explaining = false
    private var refreshing = false
    /// The model's reads, the log loads, the action and the explanation; the store closes the model when its repository goes.
    private let tasks = TaskBag()

    init(runId: Int, client: GitHubClient, store: GitHubStore) {
        self.runId = runId
        self.client = client
        self.store = store
        refresh()
    }

    var isLive: Bool { run?.isActive ?? true }

    var selected: GHJob? { jobs.first { $0.databaseId == selectedJob } ?? jobs.first }

    func refresh() {
        guard !refreshing else { return }
        refreshing = true
        tasks.store(Task { await reload() }, for: "refresh")
    }

    private func reload() async {
        defer { refreshing = false }
        do {
            async let runValue = client.run(runId)
            async let jobsValue = client.jobs(run: runId)
            let (run, jobs) = try await (runValue, jobsValue)
            guard !Task.isCancelled else { return }
            show(run, jobs)
        } catch { if !Task.isCancelled { self.error = error.localizedDescription } }
    }

    private func show(_ run: GHRun, _ jobs: [GHJob]) {
        self.run = run
        self.jobs = jobs
        if selectedJob == nil || !jobs.contains(where: { $0.databaseId == selectedJob }) {
            selectedJob = (jobs.first { $0.outcome == .failure } ?? jobs.first)?.databaseId
        }
        error = nil
        // The shown job finished: its log is available now.
        if let job = selected, job.outcome != .running, logs[job.databaseId] == nil { loadLog(job) }
    }

    /// The store lets go of the model (another repository, or the folder closed): what it was doing stops.
    func close() { tasks.cancelAll() }

    func select(_ job: GHJob) {
        selectedJob = job.databaseId
        if logs[job.databaseId] == nil, job.outcome != .running { loadLog(job) }
    }

    func loadLog(_ job: GHJob) {
        guard !loadingLog.contains(job.databaseId) else { return }
        loadingLog.insert(job.databaseId)
        tasks.store(Task {
            defer { loadingLog.remove(job.databaseId) }
            do {
                let text = try await client.jobLog(job.databaseId)
                let steps = job.steps ?? []
                let split = await Task.detached { GHJobLog.split(text, steps: steps) }.value
                guard !Task.isCancelled else { return }
                logs[job.databaseId] = split
            } catch { if !Task.isCancelled { self.error = "Log of \(job.name): \(error.localizedDescription)" } }
        }, for: "log:\(job.databaseId)")
    }

    func rerun(failedOnly: Bool) { act("Re-run") { try await $0.rerun(self.runId, failedOnly: failedOnly) } }
    func cancel() { act("Cancel") { try await $0.cancel(self.runId) } }

    private func act(_ label: String, _ action: @escaping (GitHubClient) async throws -> Void) {
        guard let store else { return }
        busy = true
        tasks.store(Task {
            error = await store.perform(label, client: client, action)
            busy = false
            logs = [:]
            try? await Task.sleep(nanoseconds: 2_000_000_000)
            guard !Task.isCancelled else { return }
            refresh()
            store.refreshRuns()
        }, for: "act")
    }

    /// The failed steps' log, last lines of each — what the AI gets.
    func failureText(limit: Int = 300) -> String {
        guard let run else { return "" }
        var text = "Workflow \"\(run.workflowName)\" run #\(run.number) on branch \(run.headBranch) (\(run.event)): \(run.conclusion ?? run.status).\n"
        for job in jobs where job.outcome == .failure {
            text += "\nJob \"\(job.name)\" failed."
            let failedSteps = (job.steps ?? []).filter { $0.outcome == .failure }
            for step in failedSteps {
                text += "\nStep \"\(step.name)\" failed. Last log lines:\n```\n"
                let lines = logs[job.databaseId]?[step.number] ?? []
                text += lines.suffix(limit).map(\.text).joined(separator: "\n")
                text += "\n```\n"
            }
            if failedSteps.isEmpty, let all = logs[job.databaseId]?.sorted(by: { $0.key < $1.key }).flatMap(\.value) {
                text += "\n```\n" + all.suffix(limit).map(\.text).joined(separator: "\n") + "\n```\n"
            }
        }
        return text
    }

    /// Load the logs of the failed jobs (needed before the AI can read them).
    func loadFailedLogs() async {
        for job in jobs where job.outcome == .failure && logs[job.databaseId] == nil {
            if let text = try? await client.jobLog(job.databaseId) {
                let steps = job.steps ?? []
                logs[job.databaseId] = await Task.detached { GHJobLog.split(text, steps: steps) }.value
            }
        }
    }

    func explainFailure(db: SemanticDatabase?) {
        guard !explaining else { return }
        explaining = true
        explanation = ""
        tasks.store(Task { await streamExplanation(db: db) }, for: "explain")
    }

    private func streamExplanation(db: SemanticDatabase?) async {
        await loadFailedLogs()
        let request = explanationRequest()
        let streamed = StreamedText()
        do {
            let result = try await AIOperation<CLICompletion.Request, CLICompletion.Result>.ask(request, name: "github-explain-failure", onDelta: { text in
                // task: hops onto the main actor to show the streamed text; it holds nothing of its own
                Task { @MainActor in
                    streamed.value += text
                    self.explanation = streamed.value
                }
            })
            result.record(in: db)
            if !result.text.isEmpty { explanation = result.text }
        } catch is CancellationError {
        } catch { explanation = "Failed: \(error.localizedDescription)" }
        explaining = false
    }

    private func explanationRequest() -> CLICompletion.Request {
        var request = CLICompletion.Request(
            project: store?.root,
            prompt: failureText(),
            systemPrompt: """
            You are a senior engineer reading a failed GitHub Actions run. Say in a few sentences what failed \
            and the most likely cause, quoting the decisive log line; then what to change to fix it (files, \
            commands, workflow settings). Plain text, short paragraphs or bullets, no headings.
            """ + "\n\n" + ActionOutputLanguage.explanationLine())
        request.model = request.xrayModel
        request.effort = "low"
        request.timeout = 300
        return request
    }
}
