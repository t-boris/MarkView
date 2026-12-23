import Foundation
#if canImport(MarkViewCore)
import MarkViewCore
#endif
import OSLog

// End-to-End QA (feature end-to-end-qa, DEC-001..003, DEC-005, DEC-011, REQ-002, REQ-003): the run itself. Every selected branch is a check
// of its own: its baseline is restored, its players sign in, its condition is brought about, and then its steps are carried out one after
// another, each by a loop of "look at the page, ask the assistant, do what it says". Web and API branches that leave each other's data
// alone run side by side (`branchLimit`); the others take turns. The rules of an outcome are QACheckMachine's; the approval and the
// production confirmations are QAGate's. The browser, the assistant and the observer are passed in, so the whole run is checked by the
// app-hosted QA tests.

/// What one run checks.
struct QARunJob {
    var id: String
    var scenario: QAScenario
    var plan: QAExecutionPlan
    var gate: QAGate
}

/// What a run works with: who drives the pages, who decides, who is asked for a yes and who is told what happens.
struct QARunServices {
    var factory: QADriverFactory
    var assistant: QAAssistant
    var confirm: @Sendable (QAConfirmation) async -> Bool
    weak var observer: QARunObserver? = nil
    var now: () -> Date = Date.init
}

actor QARunner {
    struct Config {
        /// How many times the assistant may choose the same action on a page that has not changed before the step is given up as going in circles.
        /// A step has no other limit: a long form or a slow page needs as many actions as it needs (the person can always stop the run).
        var maxRepeats = 4
        /// Failed actions in a row before the step is given up as blocked.
        var maxFailedActions = 3
        /// Unusable answers of the assistant in a row before the step is given up as blocked.
        var maxBadAnswers = 2
        var captureFrames = true
        var captureInputs = true
        var keepSessions = false
        var startPoint: QAStartPoint? = nil
        /// Measure each new screen of a step in the page (for the review).
        var measureScreens = true
    }

    enum Outcome {
        case done
        case notMet(String)
        case blocked(QABlockReason, String)
        case interrupted
        case jump(String)
        case refresh

        /// The person stopped the run or moved it to another step, so what is being done is left where it is.
        var leavesStep: Bool {
            switch self {
            case .interrupted, .jump: return true
            case .done, .notMet, .blocked, .refresh: return false
            }
        }
    }

    final class Tally {
        var effort = QAEffort()
    }

    /// What one branch in progress has of its own; the branches running side by side share only the run's timeline and gate.
    final class Lane {
        let branch: QABranch
        /// The sessions of its players, by player (and application, for an API or an attached native application).
        var drivers: [String: QAActorDriver] = [:]
        /// The screen each player showed last, so that a screen is new only once.
        var lastScreen: [String: String] = [:]
        /// Only its completed scenario steps, never another branch's accounts or preparation.
        var context: [String] = []
        /// Seconds it waited while the run was paused, which no step's time counts.
        var paused = 0.0
        init(_ branch: QABranch) { self.branch = branch }
    }

    let scenario: QAScenario
    let plan: QAExecutionPlan
    private(set) var gate: QAGate
    let factory: QADriverFactory
    let assistant: QAAssistant
    private let runID: String
    private let confirm: @Sendable (QAConfirmation) async -> Bool
    private weak var observer: QARunObserver?
    let now: () -> Date
    let config: Config
    /// The language the scenario is written in, named once; the assistant is asked to narrate in it (REQ-009).
    let language: String?

    private let control: QARunControl
    let sessions: QARunSessions
    /// The person is asked one thing at a time, whichever branch asks.
    private let asking = SideBySide.Slots(limit: 1)
    var startedAt = Date()
    private var timeline: [QATimelineEntry] = []
    var recordedSteps: [QARecordedStep] = []

    init(job: QARunJob, services: QARunServices, config: Config = Config(), control: QARunControl = QARunControl(),
         sessions: QARunSessions = QARunSessions()) {
        self.control = control
        self.sessions = sessions
        self.scenario = job.scenario
        self.plan = job.plan
        self.gate = job.gate
        self.factory = services.factory
        self.assistant = services.assistant
        self.runID = job.id
        self.confirm = services.confirm
        self.observer = services.observer
        self.now = services.now
        self.config = config
        self.language = QALanguage.name(of: job.scenario)
    }

    // MARK: The run

    /// How many branches are checked at the same time. A native check takes its turn (its clicks land at points of the screen, and an
    /// attached application is one process), and so does every branch of a run that restores a baseline or brings about a state or
    /// data condition: that changes data the other branches use. Web and API branches without them run side by side.
    static func branchLimit(scenario: QAScenario, branches: [QABranch]) -> Int {
        if scenario.appKind == .nativeMacOS || scenario.baseline != nil { return 1 }
        let changesData = branches.contains { branch in
            scenario.conditions(of: branch).contains { $0.condition.kind == .state || $0.condition.kind == .data }
        }
        return changesData ? 1 : CLICompletion.sideBySide
    }

    func run() async -> QARunRecord {
        startedAt = now()
        recordedSteps = []
        var record = QARunRecord(id: runID, scenarioID: scenario.id, targetID: plan.target?.id ?? "", targetKind: plan.target?.kind ?? .local,
                                 selected: plan.branches.map(\.id), startedAt: startedAt)
        record.startPoint = config.startPoint
        emit(.runStarted(id: runID, branches: record.selected))
        let branches = plan.branches
        var results = [QACheckResult?](repeating: nil, count: branches.count)
        do {
            _ = try await SideBySide.map(branches, limit: Self.branchLimit(scenario: scenario, branches: branches), work: { [self] branch in
                await checkOrSkip(branch)
            }, done: { index, result in
                results[index] = result
                emit(.branchFinished(result))
                // A branch the person stopped stops the run: the others in progress are interrupted at their next step, and none starts.
                if result.verdict.interruption == .stoppedByUser { control.stop() }
            })
        } catch {
            // A cancelled run starts no more branches and throws once those in progress have ended; the rest are recorded below.
            AppLog.app.info("QA run ended before every branch was checked: \(error.localizedDescription)")
        }
        // The results are kept in the order of the plan, whichever branch ended first.
        for (index, branch) in branches.enumerated() {
            if let result = results[index] {
                record.record(result)
            } else {
                let result = skipped(branch, QACheckVerdict(outcome: .uncovered, reason: Self.notExecuted))
                record.record(result)
                emit(.branchFinished(result))
            }
        }
        // An attached user process is leased only for this execution, including on Stop and failure.
        await sessions.closeAttached()
        record.finishedAt = now()
        record.timeline = timeline
        record.recordedSteps = recordedSteps.isEmpty ? nil : recordedSteps
        emit(.runFinished(record))
        return record
    }

    private static let notExecuted = "Not executed: the run was stopped."

    /// A branch with no check: the run continues another branch, or it was stopped before this one began.
    private func checkOrSkip(_ branch: QABranch) async -> QACheckResult {
        if let start = config.startPoint, !plan.branches.contains(where: { $0.id == start.branch && $0.nodes.contains(start.node) }) {
            return skipped(branch, QACheckVerdict(outcome: .blocked, reason: "The selected starting point is not in the approved plan.", blockReason: .other))
        }
        if let start = config.startPoint, start.branch != branch.id {
            return skipped(branch, QACheckVerdict(outcome: .uncovered, reason: "Not executed: another branch was selected for continuation."))
        }
        if isStopped { return skipped(branch, QACheckVerdict(outcome: .uncovered, reason: Self.notExecuted)) }
        let result = await check(Lane(branch))
        if !config.keepSessions { await sessions.close(branch: branch.id) }
        return result
    }

    private func skipped(_ branch: QABranch, _ verdict: QACheckVerdict) -> QACheckResult {
        let at = now()
        return QACheckResult(branch: branch.id, verdict: verdict, startedAt: at, finishedAt: at)
    }

    /// The person pressed Stop, or the run's task was cancelled.
    var isStopped: Bool { control.isStopped || Task.isCancelled }

    // MARK: Helpers

    func failure(of outcome: Outcome) -> (reason: QABlockReason, message: String)? {
        switch outcome {
        case .done, .interrupted, .jump, .refresh: return nil
        case .notMet(let message): return (.other, message)
        case .blocked(let reason, let message): return (reason, message)
        }
    }

    /// nil means proceed. A jump is accepted only within the branch's own approved steps, never during preparation.
    func checkpoint(_ lane: Lane, node: String?) async -> Outcome {
        let branch = lane.branch
        var pausedAt: Date?
        let command = await control.checkpoint {
            pausedAt = now()
            self.note(branch, node, nil, .observation, "Execution paused.")
            self.emit(.paused(branch: branch.id, true))
        }
        if let pausedAt {
            lane.paused += now().timeIntervalSince(pausedAt)
            note(branch, node, nil, .observation, "Execution resumed.")
            emit(.paused(branch: branch.id, false))
        }
        switch command {
        case .stop: return .interrupted
        case .jump(let target) where node != nil && branch.nodes.contains(target): return .jump(target)
        case .jump, .proceed: return pausedAt != nil ? .refresh : .done
        }
    }

    func firstApp(of branch: QABranch) -> QAApp {
        for id in branch.nodes { if let node = scenario.node(id), let app = scenario.app(scenario.appID(of: node) ?? "") { return app } }
        return scenario.apps.first ?? QAApp(id: "app", name: "Application")
    }

    /// Whether the gate lets this thing be done: nil when it does, otherwise why not. A thing that needs the person's yes asks for it,
    /// one question at a time: a branch waits for the question before it to be answered, then reads the gate again, because that yes
    /// may cover its own action as well.
    func permit(_ id: String) async -> String? {
        guard case .needsConfirmation = gate.decision(for: id) else { return await answer(id) }
        do {
            return try await asking.run {
                if isStopped { return "The run was stopped." }
                return await answer(id)
            }
        } catch {
            return "The run was stopped."
        }
    }

    private func answer(_ id: String) async -> String? {
        switch gate.decision(for: id) {
        case .allowed: return nil
        case .refused(let message): return message
        case .needsConfirmation(let confirmation):
            if await confirm(confirmation) { gate.confirm(confirmation.id); return nil }
            return "You did not confirm: \(confirmation.title)."
        }
    }

    func line(_ actor: String?, _ narration: String, fallback: String) -> String {
        let text = narration.isEmpty ? fallback : narration
        guard let actor, scenario.actors.count > 1, let name = scenario.actors.first(where: { $0.id == actor })?.name else { return text }
        return "\(name): \(text)"
    }

    func note(_ branch: QABranch, _ node: String?, _ actor: String?, _ kind: QATimelineEntry.Kind, _ text: String) {
        let entry = QATimelineEntry(id: timeline.count + 1, time: max(0, now().timeIntervalSince(startedAt)), branch: branch.id, node: node, actor: actor, kind: kind, text: text)
        timeline.append(entry)
        emit(.narration(entry))
    }

    func emit(_ event: QARunEvent) { observer?.handle(event) }

    func describe(_ error: Error) -> String { (error as? LocalizedError)?.errorDescription ?? String(describing: error) }
}

enum QARunnerError: Error, LocalizedError {
    case noAddress(String)

    var errorDescription: String? {
        switch self {
        case .noAddress(let app): return "The environment does not say where \(app) runs."
        }
    }
}
