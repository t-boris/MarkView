import Foundation
#if canImport(MarkViewCore)
import MarkViewCore
#endif

struct CockpitExecutionState: Decodable, Equatable {
    var status: String
    var current: Int
    var reason: String
    var neededInput: String?
    var recoveryAttempts: Int?
    var fingerprint: String
    var pendingFingerprint: String
    var results: [CockpitHostEntry]
}

/// Owns the worker and host connection for a single reviewed execution.
@MainActor
final class CockpitExecution: ObservableObject {
    enum Failure: LocalizedError {
        case alreadyRunning, approval, unavailable, prerequisiteRequired(String)
        var errorDescription: String? {
            switch self {
            case .alreadyRunning: return "An execution is already active."
            case .approval: return "The exact plan and selected starting step must be approved."
            case .unavailable: return "The execution is unavailable."
            case .prerequisiteRequired(let message): return message
            }
        }
    }

    enum RecoveryMode: Equatable, Sendable {
        case normal
        case managed(explanation: String?)
        case verifiedCompleted(stepID: UUID, evidence: String, build: String, explanation: String)
        case verifiedCleanRetry(evidence: String, explanation: String)
        case approvedWrite(actionSummary: String)
    }

    /// A delegated substitution waiting for the coordinator to adopt it at the next step boundary.
    struct PendingSubstitution {
        var record: CockpitSubstitutionRecord
        var plan: CockpitPlan
        var approval: CockpitApproval
        var step: Int
        var fingerprint: String
        var explanation: String
    }

    @Published var state: CockpitExecutionState?
    @Published var error: String?
    private let service: CockpitService
    let root: URL
    let handler: @Sendable (CockpitHostTask) async -> CockpitHostReply
    var bridge: CockpitHostBridge?
    var worker: CockpitChild?
    var endpoint: CockpitEndpoint?
    var workflowID = ""
    var queue = ""
    var poll: Task<Void, Never>?
    var starting = false
    var shutdownRequested = false
    var userRequestedStopOrPause = false
    var unexpectedInterruptionNotified = false
    var mutatingRecord = false
    var stepEvidence = CockpitStepEvidenceLog()
    var pendingSubstitution: PendingSubstitution?
    /// Fired once when an unexpected interruption occurs while MarkView remains open (not user pause/stop, shutdown, or limit).
    let onUnexpectedInterruption: (@MainActor (CockpitRun) -> Void)?
    /// The run as saved: the timeline, the steps' times and results. Published, so the run screen follows it.
    @Published var record: CockpitRun? { didSet { supervisorLog = record?.exchanges ?? [] } }
    /// The coordinator's status as last put on the timeline, so a pause or a resume is logged once.
    var loggedStatus: String?
    /// The last time a running step's agent called a MarkView tool: a sign of life too small to save each time.
    var lastActivity: Date?
    /// What the supervisor answered the step agents in this run, for the run view.
    @Published private(set) var supervisorLog: [CockpitSupervisorExchange] = []
    /// Set when a limit stopped the running step, so the run's pause says why; shown while the run is open.
    @Published var limitNotice: String?
    /// What the person has switched off during this run (DEC-028). The gate and the supervisor read it on every call, so a cut bites at
    /// once; the run's record keeps it too, so it survives a restart. It can only remove what the approved plan allows.
    @Published var liveCuts = CockpitLiveSwitches()
    /// What the person told the supervisor during this run, newest last; the supervisor and the next step's briefing read it.
    @Published var liveNotes: [CockpitCuratorNote] = []
    var limitReason: String?
    /// One time-limit watch per running step (REQ-006); each sleeps until the run's time would run out.
    var limitWatches: [UUID: Task<Void, Never>] = [:]
    /// The saves and the stop of a step this run starts without making its caller wait (a lever, a note, a refusal, a limit): they end
    /// with `shutdown()`, and none is started after it.
    private let background = TaskBag()
    /// The running steps (a group's members run at once) and what they have used of the run's limits.
    var clocks = CockpitStepClocks()
    /// Each running step's last tool call: a group's members are quiet each on their own (REQ-004).
    var stepActivity: [UUID: Date] { clocks.activity }
    var isActive: Bool { starting || worker != nil }
    var runID: UUID? { record?.id }
    /// When the run last showed a sign of life: a report, a question, a refused or an allowed MarkView call. What "no report for N minutes" counts from.
    var lastSignal: Date? { [record?.lastSignal, lastActivity].compactMap { $0 }.max() }
    func stepStatus(_ id: UUID) -> String? { record?.steps.first(where: { $0.stepID == id })?.status.rawValue }

    init(root: URL, service: CockpitService,
         onUnexpectedInterruption: (@MainActor (CockpitRun) -> Void)? = nil,
         handler: @escaping @Sendable (CockpitHostTask) async -> CockpitHostReply) {
        self.root = root
        self.service = service
        self.onUnexpectedInterruption = onUnexpectedInterruption
        self.handler = handler
    }

    func control(_ command: String) async throws {
        guard ["pause", "resume", "stop", "retry", "finish"].contains(command), worker != nil else { throw Failure.unavailable }
        if command == "pause" || command == "stop" {
            userRequestedStopOrPause = true
        } else if command == "retry" || command == "resume" {
            userRequestedStopOrPause = false
            unexpectedInterruptionNotified = false
        }
        _ = try await request("control", command: command)
    }

    /// Starts `work` for this run and keeps its task, so that `shutdown()` ends it. Nothing starts once the shutdown was asked for. Each
    /// start has a key of its own: the pieces of work do not replace one another (a limit stop that is running must not be cancelled by
    /// the note that follows it).
    func startInBackground(_ work: @escaping @MainActor (CockpitExecution) async -> Void) {
        guard !shutdownRequested else { return }
        background.store(Task { await work(self) }, for: UUID().uuidString)
    }

    /// Saves a change to the run without making the caller wait, after the saves already in flight (`updateRecord`).
    func saveInBackground(_ change: @escaping (inout CockpitRun) -> Void, failure: String) {
        startInBackground { await $0.updateRecord(change, failure: failure) }
    }

    /// Changes the saved run once no other change is in flight, waiting a little for it. A caller that is cancelled while it waits
    /// gives the change up: a cancelled `Task.sleep` returns at once, so waiting on would spin on the main actor.
    func updateRecord(_ change: (inout CockpitRun) -> Void, failure: String) async {
        let give = Date().addingTimeInterval(30)
        while mutatingRecord, Date() < give {
            guard !Task.isCancelled else { return }
            try? await Task.sleep(nanoseconds: 50_000_000)
        }
        guard !mutatingRecord, var next = record else { return }
        mutatingRecord = true
        defer { mutatingRecord = false }
        change(&next)
        do { try await save(next); record = next }
        catch { self.error = "\(failure): \(error.localizedDescription)" }
    }

    /// Closing a project must disconnect the host and stop its worker immediately.
    func shutdown(appClosing: Bool = true) {
        shutdownRequested = true
        if appClosing, var current = record, current.isUnfinished {
            current.markAppClosed()
            record = current
            do {
                try CockpitRunStore.save(current, root: root)
            } catch {
                AppLog.store.error("The run could not be saved as closed with the app: \(error.localizedDescription)")
            }
        }
        poll?.cancel(); poll = nil
        limitWatches.values.forEach { $0.cancel() }; limitWatches = [:]
        background.cancelAll()
        releaseWorker()
    }

    func request(_ action: String, plan: CockpitTemporalPlan? = nil, approval: CockpitTemporalApproval? = nil,
                 command: String? = nil, revision: CockpitTemporalRevision? = nil) async throws -> Data {
        guard let endpoint else { throw Failure.unavailable }
        return try await service.request(CockpitTemporalRequest(address: endpoint.address, queue: queue, workflowID: workflowID,
            action: action, plan: plan, approval: approval, command: command, tls: endpoint.tls, revision: revision))
    }

    /// Asks the coordinator to pause after a problem here. A request that fails is logged: the caller reports its own problem.
    func requestPause() async {
        do {
            _ = try await request("control", command: "pause")
        } catch {
            AppLog.store.error("The coordinator did not take the pause request: \(error.localizedDescription)")
        }
    }

    func startWorker(socket: String) async throws {
        endpoint = try await service.start()
        guard !shutdownRequested, !Task.isCancelled else { throw CancellationError() }
        worker = try await service.worker(socket: socket, queue: queue)
    }

    func releaseWorker() {
        worker?.stop(); worker = nil
        bridge?.stop(); bridge = nil
    }

    func save(_ record: CockpitRun) async throws {
        let root = root
        try await Task.detached { try CockpitRunStore.save(record, root: root) }.value
    }
}
