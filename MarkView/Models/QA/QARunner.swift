import Foundation
#if canImport(MarkViewCore)
import MarkViewCore
#endif

// End-to-End QA (feature end-to-end-qa, DEC-001..003, DEC-005, DEC-011, REQ-002, REQ-003): the run itself. Every selected branch is a check
// of its own: its baseline is restored, its players sign in, its condition is brought about, and then its steps are carried out one after
// another, each by a loop of "look at the page, ask the assistant, do what it says". Web and API branches that leave each other's data
// alone run side by side (`branchLimit`); the others take turns. The rules of an outcome are QACheckMachine's; the approval and the
// production confirmations are QAGate's. The browser, the assistant and the observer are passed in, so the whole run is checked by the
// app-hosted QA tests.

/// One browser (or application) session that belongs to one player. Sessions of different players never share cookies or storage.
protocol QAActorDriver: AnyObject, Sendable {
    func open(_ address: String) async throws
    func observe() async throws -> QAObservation
    /// Does what the action says and answers, in a few words, what came of it. A failed action throws.
    func perform(_ action: QAAction) async throws -> String
    func screenshot() async -> Data?
    func inputMark(for action: QAAction) async -> QAInputMark
    /// Captures live DOM locator candidates and field metadata for a web action right before execution.
    func recordedTarget(for action: QAAction) async -> QARecordedTargetCapture?
    /// Makes the session's requests fail, wait or answer with a status; the fault is armed before the page loads.
    func arm(_ fault: QAFault) async throws
    /// How many requests the armed faults have met so far.
    func faultHits() async -> Int
    /// What the page shows by measure (small text, low contrast, clipped content…) for the review; nil when it cannot be measured.
    func measure() async -> QAPageEvidence?
    func close() async
    func sessionIdentity() async -> String?
}

extension QAActorDriver {
    func sessionIdentity() async -> String? { nil }
    func measure() async -> QAPageEvidence? { nil }
    func inputMark(for action: QAAction) async -> QAInputMark { QAInputMark(kind: action.kind, direction: action.direction) }
    func recordedTarget(for action: QAAction) async -> QARecordedTargetCapture? { nil }
}

struct QADriverRequest: Sendable {
    /// Nil for the session that prepares data and is nobody's.
    var actor: QAActor?
    var app: QAApp
    /// Where the application is, in the chosen environment: a web address, or the bundle identifier of the installed application.
    var address: String
    var login: QALoginReference?
    var startupPolicy: QANativeStartupPolicy = .launch
}

/// API steps execute the saved request once and check its response without an assistant deciding the verdict.
protocol QAAPIExecuting: AnyObject, Sendable {
    func execute(_ request: QAAPIRequest) async throws -> QAAPIResult
}

protocol QADriverFactory: AnyObject, Sendable {
    func makeDriver(_ request: QADriverRequest) async throws -> QAActorDriver
}

/// The assistant: one structured answer to one prompt. What it costs is the caller's to account for.
protocol QAAssistant: AnyObject, Sendable {
    func decide(system: String, prompt: String, schema: [String: Any], isolation: isolated (any Actor)?) async throws -> Any?
}

/// One look at an actor's page. `isNew` when it is a screen that actor had not shown before (REQ-008): only such a screen is measured and
/// worth a review.
struct QAScreenEvent {
    var branch: String
    var node: String?
    var actor: String?
    var observation: QAObservation
    var isNew: Bool
    var png: Data?
    var evidence: QAPageEvidence?
    /// What the step has cost so far, and what the branch has cost up to now.
    var stepEffort: QAEffort
    var branchEffort: QAEffort
}

enum QARunEvent {
    case runStarted(id: String, branches: [String])
    case branchStarted(branch: String, label: String)
    case narration(QATimelineEntry)
    /// What an actor's page showed at one turn.
    case screen(QAScreenEvent)
    case paused(branch: String, Bool)
    /// The target and a clean picture immediately before input; failed attempts reuse that same picture.
    case input(branch: String, actor: String?, mark: QAInputMark, png: Data?)
    case nodeStarted(branch: String, node: String, actor: String?, title: String)
    case nodeFinished(branch: String, node: String, effort: QAEffort)
    case branchFinished(QACheckResult)
    case runFinished(QARunRecord)
}

protocol QARunObserver: AnyObject, Sendable {
    func handle(_ event: QARunEvent)
}

/// One execution owns this gate. All state is protected because UI requests can race an assistant response. Every branch in progress
/// stops at the gate while the run is paused: Resume and Stop reach each of them.
// unchecked Sendable: `lock` guards every mutable field: the UI and the assistant's response race on them.
final class QARunControl: @unchecked Sendable {
    enum Command { case proceed, jump(String), stop }
    private let lock = NSLock()
    private var requested = false
    private var stopped = false
    private var waiting: [CheckedContinuation<Command, Never>] = []
    private var next: Command = .proceed
    var isStopped: Bool { lock.withLock { stopped } }
    func pause() { lock.lock(); if !stopped { requested = true }; lock.unlock() }
    func resume(at node: String? = nil) {
        lock.lock()
        guard !stopped else { lock.unlock(); return }
        requested = false
        let command: Command = node.map(Command.jump) ?? .proceed
        let continuations = waiting
        waiting = []
        next = continuations.isEmpty ? command : .proceed
        lock.unlock()
        // A jump is taken only by the branch that has its step (QARunner.checkpoint); the others go on where they were.
        for continuation in continuations { continuation.resume(returning: command) }
    }
    func stop() {
        lock.lock(); stopped = true; requested = false
        let continuations = waiting; waiting = []
        lock.unlock()
        for continuation in continuations { continuation.resume(returning: .stop) }
    }
    func checkpoint(isolation: isolated (any Actor)? = #isolation, onPause: () -> Void) async -> Command {
        await withTaskCancellationHandler(operation: {
            await withCheckedContinuation { continuation in
                lock.lock()
                if stopped || Task.isCancelled { lock.unlock(); continuation.resume(returning: .stop) }
                else if requested {
                    waiting.append(continuation); onPause(); lock.unlock()
                } else { let command = next; next = .proceed; lock.unlock(); continuation.resume(returning: command) }
            }
        }, onCancel: { self.stop() })
    }
}

/// Live sessions are retained by the window for explicit retries. A branch never borrows another branch's cookies or native process.
/// Closing invalidates in-flight opens, including when a window disappears during driver creation.
actor QARunSessions {
    private var drivers: [String: QAActorDriver] = [:]
    private var generation: UInt64 = 0
    private var attachedGeneration: UInt64 = 0
    func session(key: String, request: QADriverRequest, factory: QADriverFactory) async throws -> QAActorDriver {
        if let driver = drivers[key] { return driver }
        let expected = generation, expectedAttached = attachedGeneration
        let attached = key.hasPrefix("attach|")
        let driver = try await factory.makeDriver(request)
        guard generation == expected, !attached || attachedGeneration == expectedAttached, !Task.isCancelled else {
            await driver.close()
            throw CancellationError()
        }
        do { try await driver.open(request.address) } catch { await driver.close(); throw error }
        guard generation == expected, !attached || attachedGeneration == expectedAttached, !Task.isCancelled else {
            await driver.close()
            throw CancellationError()
        }
        if let existing = drivers[key] {
            await driver.close()
            guard generation == expected, !attached || attachedGeneration == expectedAttached,
                  let retained = drivers[key], retained === existing, !Task.isCancelled else { throw CancellationError() }
            return existing
        }
        drivers[key] = driver
        return driver
    }
    func close() async {
        generation &+= 1
        let open = Array(drivers.values); drivers = [:]
        for driver in open { await driver.close() }
    }
    /// Closes the sessions of one branch that has ended. The branches still in progress keep theirs, and no open of theirs is undone.
    func close(branch: String) async {
        let keys = drivers.keys.filter { $0.hasPrefix(branch + "|") }
        let open = keys.compactMap { drivers.removeValue(forKey: $0) }
        for driver in open { await driver.close() }
    }
    func closeAttached() async {
        attachedGeneration &+= 1
        let keys = drivers.keys.filter { $0.hasPrefix("attach|") }
        let open = keys.compactMap { drivers.removeValue(forKey: $0) }
        for driver in open { await driver.close() }
    }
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

    private enum Outcome {
        case done
        case notMet(String)
        case blocked(QABlockReason, String)
        case interrupted
        case jump(String)
        case refresh
    }

    private final class Tally {
        var effort = QAEffort()
    }

    /// What one branch in progress has of its own; the branches running side by side share only the run's timeline and gate.
    private final class Lane {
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
    private let factory: QADriverFactory
    private let assistant: QAAssistant
    private let runID: String
    private let confirm: @Sendable (QAConfirmation) async -> Bool
    private weak var observer: QARunObserver?
    private let now: () -> Date
    private let config: Config
    /// The language the scenario is written in, named once; the assistant is asked to narrate in it (REQ-009).
    private let language: String?

    private let control: QARunControl
    private let sessions: QARunSessions
    /// The person is asked one thing at a time, whichever branch asks.
    private let asking = SideBySide.Slots(limit: 1)
    private var startedAt = Date()
    private var timeline: [QATimelineEntry] = []
    private var recordedSteps: [QARecordedStep] = []

    init(scenario: QAScenario, plan: QAExecutionPlan, gate: QAGate, factory: QADriverFactory, assistant: QAAssistant, runID: String,
         confirm: @escaping @Sendable (QAConfirmation) async -> Bool, observer: QARunObserver? = nil, now: @escaping () -> Date = Date.init,
         config: Config = Config(), control: QARunControl = QARunControl(), sessions: QARunSessions = QARunSessions()) {
        self.control = control
        self.sessions = sessions
        self.scenario = scenario
        self.plan = plan
        self.gate = gate
        self.factory = factory
        self.assistant = assistant
        self.runID = runID
        self.confirm = confirm
        self.observer = observer
        self.now = now
        self.config = config
        self.language = QALanguage.name(of: scenario)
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
        // A cancelled run starts no more branches and throws once those in progress have ended; the rest are recorded below.
        _ = try? await SideBySide.map(branches, limit: Self.branchLimit(scenario: scenario, branches: branches), work: { [self] branch in
            await checkOrSkip(branch)
        }, done: { index, result in
            results[index] = result
            emit(.branchFinished(result))
            // A branch the person stopped stops the run: the others in progress are interrupted at their next step, and none starts.
            if result.verdict.interruption == .stoppedByUser { control.stop() }
        })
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
    private var isStopped: Bool { control.isStopped || Task.isCancelled }

    // MARK: One check

    private func check(_ lane: Lane) async -> QACheckResult {
        let branch = lane.branch
        let started = now()
        var machine = QACheckMachine(conditionRequired: !scenario.conditions(of: branch).isEmpty)
        var steps: [QAStepEffort] = []
        var total = QAEffort()
        var armed: [String] = []
        emit(.branchStarted(branch: branch.id, label: scenario.label(of: branch)))

        // A refusal that came because the person pressed Stop is an interruption, not a missing approval.
        func refused(_ event: QACheckEvent) { machine.apply(isStopped ? .interrupted(.stoppedByUser, "Stopped by the person.") : event) }
        func result() -> QACheckResult {
            var verdict = machine.verdict ?? QACheckVerdict(outcome: .interrupted, reason: "The check ended without a verdict.", interruption: .other)
            let skipped = branch.nodes.filter { !machine.nodesMet.contains($0) && $0 != verdict.node }
            if verdict.outcome == .passed, !skipped.isEmpty || config.startPoint != nil {
                verdict = QACheckVerdict(outcome: .uncovered, reason: "The selected steps passed in current application state; preparation or \(skipped.count) bypassed steps were not tested.")
            }
            var finished = QACheckResult(branch: branch.id, verdict: verdict, nodesMet: machine.nodesMet, startedAt: started, finishedAt: now(),
                                         effort: total, steps: steps)
            finished.skippedNodes = skipped.isEmpty ? nil : skipped
            note(branch, nil, nil, .result, "\(verdict.outcome.label): \(verdict.reason)")
            return finished
        }

        // Baseline, accounts and sign-ins.
        guard gate.canPrepare else {
            machine.apply(.baselineFailed(.approvalMissing, "The plan was not approved."))
            return result()
        }
        if let start = config.startPoint, !branch.nodes.contains(start.node) {
            machine.apply(.baselineFailed(.other, "The selected starting step is not in this branch.")); return result()
        }
        if config.startPoint == nil {
            if let baseline = scenario.baseline {
                if let refusal = await permit("baseline:\(branch.id)") {
                    refused(.baselineFailed(.approvalMissing, refusal))
                    return result()
                }
                if baseline.isManual {
                    // The person said it is done (`permit` above); the assistant only has the application's pages and cannot restore a snapshot.
                    note(branch, nil, nil, .preparation, "Baseline restored by the person: \(baseline.establish)")
                } else {
                    let app = firstApp(of: branch)
                    note(branch, nil, nil, .preparation, "Restoring the baseline: \(baseline.establish)")
                    let outcome = await runSetup(lane, app: app, establish: baseline.establish, verify: baseline.verify, title: "Restore the baseline")
                    if case .interrupted = outcome { machine.apply(.interrupted(.stoppedByUser, "Stopped by the person.")); return result() }
                    if let failure = failure(of: outcome) {
                        // The assistant has only the application's pages: when the baseline needs more, the person has to do it (or drop the baseline).
                        let hint = failure.reason == .launchFailed ? "" : " If only a person can bring this about, switch on \"I restore it myself\" under Baseline in Setup; if it is not needed, switch the baseline off."
                        machine.apply(.baselineFailed(failure.reason == .launchFailed ? .launchFailed : .baselineNotEstablished, failure.message + hint))
                        return result()
                    }
                }
            }
            for actorID in scenario.actors(in: branch) {
                guard let actor = scenario.actors.first(where: { $0.id == actorID }) else { continue }
                let stepID = plan.preparation.first { $0.actor == actorID && ($0.kind == .createAccount || $0.kind == .login) }
                guard let step = stepID else { continue }
                if let refusal = await permit(step.id) {
                    refused(.baselineFailed(.approvalMissing, refusal))
                    return result()
                }
                let app = scenario.app(actor.app ?? firstApp(of: branch).id) ?? firstApp(of: branch)
                let driver: QAActorDriver
                do { driver = try await session(for: actor, app: app, in: lane) } catch {
                    machine.apply(.baselineFailed(.launchFailed, "The application could not be opened: \(describe(error))"))
                    return result()
                }
                note(branch, nil, actor.id, .preparation, step.title)
                let task = QAStepTask(id: step.id, kind: .act,
                                      title: step.kind == .login ? "Sign in as \(actor.name)" : "Create a new test account for \(actor.name) and sign in",
                                      detail: step.kind == .login ? "Use the placeholders {{username}} and {{password}}; the real values are supplied for you." : "Use a made-up name and address of the form qa-<random>@example.com and a made-up password.",
                                      actorName: actor.name, appName: app.name)
                let outcome = await perform(task, lane: lane, node: nil, actor: actor.id, driver: driver, tally: Tally())
                if case .interrupted = outcome { machine.apply(.interrupted(.stoppedByUser, "Stopped by the person.")); return result() }
                if let failure = failure(of: outcome) {
                    machine.apply(.baselineFailed(step.kind == .login ? .loginFailed : .other, failure.message))
                    return result()
                }
            }
        }
        machine.apply(.baselineEstablished)

        // The condition of the branch.
        if config.startPoint == nil {
            for (nodeID, condition) in scenario.conditions(of: branch) {
                if let refusal = await permit("condition:\(branch.id):\(nodeID)") {
                    refused(.conditionNotAchieved(refusal))
                    return result()
                }
                if let fault = condition.fault, condition.kind == .networkFault || condition.kind == .delay {
                    guard let node = scenario.node(nodeID), let actorID = scenario.actorID(of: node), let actor = scenario.actors.first(where: { $0.id == actorID }),
                          let app = scenario.app(scenario.appID(of: node) ?? "") else {
                        machine.apply(.conditionNotAchieved("The step of the condition has no player or application."))
                        return result()
                    }
                    do {
                        let target = try await session(for: actor, app: app, in: lane)
                        try await target.arm(fault)
                    } catch {
                        machine.apply(.conditionNotAchieved("The fault could not be armed: \(describe(error))"))
                        return result()
                    }
                    armed.append(actorID)
                    note(branch, nodeID, actorID, .preparation, condition.establish)
                } else if condition.isManual {
                    note(branch, nodeID, nil, .preparation, "Set up by the person: \(condition.establish)")
                } else {
                    let node = scenario.node(nodeID)
                    let actor = node?.actor.flatMap { id in scenario.actors.first { $0.id == id } }
                    let app = node.flatMap { scenario.app(scenario.appID(of: $0) ?? "") } ?? firstApp(of: branch)
                    note(branch, nodeID, actor?.id, .preparation, condition.establish)
                    let outcome = await runSetup(lane, app: app, establish: condition.establish, verify: condition.verify, title: "Bring about the condition", actor: actor)
                    if case .interrupted = outcome { machine.apply(.interrupted(.stoppedByUser, "Stopped by the person.")); return result() }
                    if let failure = failure(of: outcome) {
                        machine.apply(.conditionNotAchieved(failure.message))
                        return result()
                    }
                }
            }
        } else if let point = config.startPoint {
            note(branch, point.node, nil, .preparation, "Starting at \(scenario.node(point.node)?.title ?? point.node) using current application state. Earlier steps and preparation are skipped.")
        }
        if machine.phase == .condition { machine.apply(.conditionVerified) }

        // The steps.
        var index = config.startPoint.flatMap { branch.nodes.firstIndex(of: $0.node) } ?? 0
        while index < branch.nodes.count {
            switch await checkpoint(lane, node: branch.nodes[index]) {
            case .interrupted: machine.apply(.interrupted(.stoppedByUser, "Stopped by the person.")); return result()
            case .jump(let target):
                index = branch.nodes.firstIndex(of: target) ?? index
                lane.context = []
                note(branch, target, nil, .observation, "Continuing at \(scenario.node(target)?.title ?? target) using current application state.")
            default: break
            }
            let nodeID = branch.nodes[index]
            index += 1
            guard let node = scenario.node(nodeID) else { continue }
            if Task.isCancelled { machine.apply(.interrupted(.stoppedByUser, "Stopped by the person.")); break }
            let actorID = scenario.actorID(of: node)
            let actor = actorID.flatMap { id in scenario.actors.first { $0.id == id } }
            if let refusal = await permit("node:\(node.id)") {
                refused(.cannotProceed(node.id, .approvalMissing, refusal))
                break
            }
            guard let app = scenario.app(scenario.appID(of: node) ?? "") else {
                machine.apply(.cannotProceed(node.id, .other, "The step has no application."))
                break
            }
            let driver: QAActorDriver
            do { driver = try await session(for: actor, app: app, in: lane) } catch {
                machine.apply(.cannotProceed(node.id, .launchFailed, "The application could not be opened: \(describe(error))"))
                break
            }
            emit(.nodeStarted(branch: branch.id, node: node.id, actor: actor?.id, title: node.title))
            let tally = Tally()
            let began = now()
            let pauseBefore = lane.paused
            let task = QAStepTask(id: node.id, kind: node.kind == .check || node.kind == .failure ? .verify : .act, title: node.title, detail: node.detail,
                                  actorName: actor?.name ?? "the user", appName: app.name)
            let outcome: Outcome
            if scenario.appKind == .api {
                if let api = node.api, let executor = driver as? QAAPIExecuting {
                    do {
                        try Task.checkCancellation()
                        let boundary = await checkpoint(lane, node: node.id)
                        switch boundary {
                        case .jump, .interrupted: outcome = boundary
                        default:
                            note(branch, node.id, actor?.id, .action, node.title)
                            let response = try await executor.execute(api)
                            note(branch, node.id, actor?.id, .observation, response.evidence)
                            outcome = response.passed ? .done : .notMet(response.evidence)
                        }
                    } catch is CancellationError { outcome = .interrupted }
                    catch { outcome = .blocked(.other, describe(error)) }
                } else if node.kind == .alternative || node.kind == .failure {
                    outcome = .done
                } else { outcome = .blocked(.other, "The API step has no executable request.") }
            } else {
                outcome = await perform(task, lane: lane, node: node.id, actor: actor?.id, driver: driver, tally: tally, branchBefore: total)
            }
            tally.effort.milliseconds = max(0, Int((now().timeIntervalSince(began) - (lane.paused - pauseBefore)) * 1000))
            total = total + tally.effort
            steps.append(QAStepEffort(node: node.id, actor: actor?.id, effort: tally.effort))
            emit(.nodeFinished(branch: branch.id, node: node.id, effort: tally.effort))
            switch outcome {
            case .refresh: break
            case .jump(let target):
                index = branch.nodes.firstIndex(of: target) ?? index
                lane.context = []
                note(branch, target, nil, .observation, "Continuing at \(scenario.node(target)?.title ?? target) using current application state.")
            case .done: machine.apply(.nodeMet(node.id))
            case .notMet(let message): machine.apply(.checkNotMet(node.id, message))
            case .blocked(let reason, let message): machine.apply(.cannotProceed(node.id, reason, message))
            case .interrupted: machine.apply(.interrupted(.stoppedByUser, "Stopped by the person."))
            }
            if machine.verdict != nil { break }
        }
        if machine.verdict == nil {
            var unmet: String?
            for actorID in armed {
                if let target = lane.drivers[actorID], await target.faultHits() == 0 { unmet = "The network fault was never met, so the branch did not run under its condition." }
            }
            if let unmet { machine.apply(.conditionNotAchieved(unmet)) } else { machine.apply(.allNodesDone) }
        }
        return result()
    }

    // MARK: Setup tasks

    /// Carries out what the person wrote to prepare the application (restore a baseline, bring about a condition), then checks it.
    private func runSetup(_ lane: Lane, app: QAApp, establish: String, verify: String, title: String, actor: QAActor? = nil) async -> Outcome {
        let driver: QAActorDriver
        do { driver = try await session(for: actor, app: app, in: lane) } catch { return .blocked(.launchFailed, "The application could not be opened: \(describe(error))") }
        let doing = QAStepTask(id: "setup", kind: .act, title: title, detail: establish, actorName: actor?.name ?? "the test", appName: app.name, allowsHTTP: true)
        let evidence = scenario.appKind == .nativeMacOS ? QAPreparationEvidence() : nil
        let first = await perform(doing, lane: lane, node: nil, actor: actor?.id, driver: driver, tally: Tally(), capturePreparation: evidence)
        guard case .done = first else { return first }
        let checking = QAStepTask(id: "setup", kind: .verify, title: "Confirm: \(title.lowercased())", detail: verify, actorName: actor?.name ?? "the test", appName: app.name, allowsHTTP: true)
        return await perform(checking, lane: lane, node: nil, actor: actor?.id, driver: driver, tally: Tally(), preparationEvidence: evidence?.observations ?? [])
    }

    private func failure(of outcome: Outcome) -> (reason: QABlockReason, message: String)? {
        switch outcome {
        case .done, .interrupted, .jump, .refresh: return nil
        case .notMet(let message): return (.other, message)
        case .blocked(let reason, let message): return (reason, message)
        }
    }

    // MARK: One step: look, ask, do

    private func perform(_ task: QAStepTask, lane: Lane, node: String?, actor: String?, driver: QAActorDriver, tally: Tally,
                         branchBefore: QAEffort = QAEffort(), capturePreparation: QAPreparationEvidence? = nil, preparationEvidence: [String] = []) async -> Outcome {
        let branch = lane.branch
        var history: [QAHistoryItem] = []
        var failed = 0, bad = 0
        var chosen: [String: Int] = [:]
        while true {
            let boundary = await checkpoint(lane, node: node)
            if case .interrupted = boundary { return boundary }; if case .jump = boundary { return boundary }
            let observation: QAObservation
            do { observation = try await driver.observe() } catch is CancellationError { return .interrupted } catch {
                return .blocked(.other, "The page could not be read: \(describe(error))")
            }
            capturePreparation?.record(observation)
            let key = actor ?? "setup"
            let signature = QAScreen.signature(address: observation.address, snapshot: observation.snapshot)
            let isNew = lane.lastScreen[key] != signature
            lane.lastScreen[key] = signature
            if isNew && node != nil { tally.effort.screens += 1 }
            let png = config.captureFrames ? await driver.screenshot() : nil
            let evidence = (isNew && node != nil && config.measureScreens) ? await driver.measure() : nil
            emit(.screen(QAScreenEvent(branch: branch.id, node: node, actor: actor, observation: observation, isNew: isNew, png: png, evidence: evidence,
                                       stepEffort: tally.effort, branchEffort: branchBefore + tally.effort)))

            let decision: QADecision
            do {
                let answer = try await assistant.decide(system: QAStepPrompt.systemPrompt(scenario.appKind),
                                                        prompt: QAStepPrompt.prompt(kind: scenario.appKind, task: task, goal: scenario.goal, history: history, observation: observation, language: language, branchContext: lane.context, branchPlan: QAStepPrompt.branchPlan(scenario: scenario, branch: branch), preparationEvidence: preparationEvidence),
                                                        schema: QAStepPrompt.schema, isolation: self)
                decision = try QAStepPrompt.parse(answer, kind: scenario.appKind, allowsHTTP: task.allowsHTTP)
            } catch is CancellationError {
                return .interrupted
            } catch is QAStepPrompt.ParseError {
                bad += 1
                history.append(QAHistoryItem(narration: "", action: "(unusable answer)", result: "Answer again with one valid move."))
                if bad > config.maxBadAnswers { return .blocked(.other, "The assistant's answers could not be used.") }
                continue
            } catch {
                return .blocked(.other, "The assistant did not answer: \(describe(error))")
            }
            bad = 0
            // A response may arrive after Pause was pressed. Never execute that stale response before checking the control gate.
            let boundaryAfterAnswer = await checkpoint(lane, node: node)
            if case .interrupted = boundaryAfterAnswer { return boundaryAfterAnswer }
            if case .jump = boundaryAfterAnswer { return boundaryAfterAnswer }
            if case .refresh = boundaryAfterAnswer { continue }

            switch decision.move {
            case .done:
                if let node {
                    lane.context.append("Step \(node) · \(task.actorName) · \(task.title)\nLast address: \(observation.address)\n\(QAStepPrompt.progress(history))\nCompletion: \(decision.narration)")
                }
                note(branch, node, actor, task.kind == .verify ? .observation : .action, line(actor, decision.narration, fallback: task.kind == .verify ? "The expectation holds." : "Done."))
                return .done
            case .notMet(let reason):
                note(branch, node, actor, .observation, line(actor, decision.narration, fallback: reason))
                return .notMet(reason)
            case .blocked(let reason, let message):
                note(branch, node, actor, .observation, line(actor, decision.narration, fallback: message))
                return .blocked(reason, message)
            case .act(let action):
                // The same action on the same, unchanged page again and again is a loop; anything that moves the page on is progress.
                // A full DOM snapshot can stay identical across real scrolls. Screen grouping ignores numeric
                // changes, but the loop guard must preserve the measured position, including the end of a page.
                let repeatKey = signature + "|" + observation.positionSignature + "|" + action.summary
                let times = (chosen[repeatKey] ?? 0) + 1
                chosen[repeatKey] = times
                if times >= config.maxRepeats {
                    return .blocked(.stepStuck, "The step is going in circles: \"\(action.summary)\" was chosen \(times) times on a page that did not change.")
                }
                note(branch, node, actor, .action, line(actor, decision.narration, fallback: action.summary))
                var mark = await driver.inputMark(for: action)
                let before = config.captureInputs ? await driver.screenshot() : nil
                if config.captureInputs { emit(.input(branch: branch.id, actor: actor, mark: mark, png: before)) }
                let shouldRecordWebStep = scenario.appKind == .web && action.kind != .http && action.kind != .inspect
                let capture = shouldRecordWebStep ? await driver.recordedTarget(for: action) : nil
                do {
                    let outcome = try await driver.perform(action)
                    failed = 0
                    if node != nil { action.addEffort(to: &tally.effort) }
                    if shouldRecordWebStep {
                        recordWebAction(action, task: task, branch: branch, node: node, actor: actor,
                                        narration: decision.narration, observation: observation, capture: capture)
                    }
                    history.append(QAHistoryItem(narration: decision.narration, action: action.summary, result: outcome))
                } catch is CancellationError {
                    return .interrupted
                } catch {
                    mark.failed = true
                    if config.captureInputs { emit(.input(branch: branch.id, actor: actor, mark: mark, png: before)) }
                    failed += 1
                    history.append(QAHistoryItem(narration: decision.narration, action: action.summary, result: "failed: \(describe(error))"))
                    if failed >= config.maxFailedActions {
                        return .blocked(.elementNotFound, "The action \"\(action.summary)\" failed \(failed) times: \(describe(error))")
                    }
                }
            }
        }
    }

    // MARK: Helpers

    private func session(for actor: QAActor?, app: QAApp, in lane: Lane) async throws -> QAActorDriver {
        guard let address = plan.target?.locations[app.id]?.address(for: scenario.appKind) else { throw QARunnerError.noAddress(app.name) }
        let policy = plan.target?.locations[app.id]?.application?.effectiveStartupPolicy ?? .launch
        // Baseline preparation belongs to the first player using this application in the branch.
        // It must not acquire a second lease before that player's first step.
        let owner: QAActor? = if actor == nil && scenario.appKind == .nativeMacOS && policy == .attach,
                                 let node = lane.branch.nodes.compactMap({ scenario.node($0) }).first(where: { scenario.appID(of: $0) == app.id }),
                                 let id = scenario.actorID(of: node) {
            scenario.actors.first { $0.id == id }
        } else { actor }
        let key = scenario.appKind == .api || (scenario.appKind == .nativeMacOS && policy == .attach)
            ? "\(owner?.id ?? "setup"):\(app.id)" : (owner?.id ?? "setup")
        if let existing = lane.drivers[key] { return existing }
        let request = QADriverRequest(actor: owner, app: app, address: address, login: owner?.login, startupPolicy: policy)
        let sessionKey = scenario.appKind == .nativeMacOS && policy == .attach
            ? "attach|\(scenario.id)|\(plan.target?.id ?? "")|\(address)|\(key)" : "\(lane.branch.id)|\(key)"
        let created = try await sessions.session(key: sessionKey, request: request, factory: factory)
        lane.drivers[key] = created
        if scenario.appKind == .web {
            recordInitialNavigation(branch: lane.branch, actor: owner?.id, app: app, address: request.address)
        }
        if let identity = await created.sessionIdentity() {
            note(lane.branch, nil, actor?.id, .preparation, identity)
        }
        return created
    }

    private func recordInitialNavigation(branch: QABranch, actor: String?, app: QAApp, address: String) {
        let scrubbed = QASecretGuard.scrubURL(address)
        guard !scrubbed.url.isEmpty else { return }
        let alreadyRecorded = recordedSteps.contains {
            $0.branch == branch.id && $0.kind == .navigate && $0.node == nil && $0.value == scrubbed.url
        }
        guard !alreadyRecorded else { return }
        recordedSteps.append(QARecordedStep(
            id: "rec-\(recordedSteps.count + 1)",
            time: max(0, now().timeIntervalSince(startedAt)),
            branch: branch.id,
            node: nil,
            actor: actor,
            app: app.id,
            kind: .navigate,
            description: app.name.isEmpty ? "Open application" : "Open \(app.name)",
            pageURL: scrubbed.url,
            value: scrubbed.url,
            secretRedacted: scrubbed.redacted,
            changesData: .no,
            source: .recorded
        ))
    }

    private func recordWebAction(_ action: QAAction, task: QAStepTask, branch: QABranch, node: String?, actor: String?,
                                 narration: String, observation: QAObservation, capture: QARecordedTargetCapture?) {
        let rawPageURL = (capture?.pageURL.isEmpty == false ? capture?.pageURL : nil) ?? observation.address
        let scrubbedPage = QASecretGuard.scrubURL(rawPageURL)
        var value = ""
        var valueKind: QARecordedValueKind = .plain
        var envVarName: String? = nil
        var direction = "down"
        var amount = 0
        var valueRedacted = false

        switch action.kind {
        case .fill:
            let sanitized = QASecretGuard.sanitizeInputValue(
                action.text,
                isSecretField: capture?.isSecretField == true,
                fieldName: capture?.fieldName
            )
            value = sanitized.value
            valueKind = sanitized.kind
            envVarName = sanitized.envVarName
            valueRedacted = sanitized.redacted
        case .click:
            if capture?.isFileInput == true {
                valueKind = .fileUpload
                value = QATestImage.fileName
            }
        case .navigate:
            let scrubbedTarget = QASecretGuard.scrubURL(action.url)
            value = scrubbedTarget.url
            valueRedacted = scrubbedTarget.redacted
        case .select, .key:
            let sanitized = QASecretGuard.sanitizeInputValue(
                action.text,
                isSecretField: false,
                fieldName: nil
            )
            value = sanitized.value
            valueKind = sanitized.kind
            envVarName = sanitized.envVarName
            valueRedacted = sanitized.redacted
        case .scroll:
            direction = action.direction.isEmpty ? "down" : action.direction
        case .wait:
            amount = action.amount
        case .inspect, .http:
            return
        }

        let changesData: QADataChange
        if let node, let scenarioNode = scenario.node(node) {
            changesData = scenarioNode.kind == .check ? .no : scenarioNode.changesData
        } else if plan.preparation.first(where: { $0.id == task.id })?.kind == .createAccount {
            changesData = .yes
        } else {
            changesData = .no
        }

        let description: String
        if !narration.isEmpty && QASecretGuard.detectLeakedSecrets(in: narration).isEmpty {
            description = narration
        } else if valueRedacted || !QASecretGuard.detectLeakedSecrets(in: action.summary).isEmpty {
            switch action.kind {
            case .fill:
                description = "Fill \(capture?.locator?.summary ?? "field") from $\(envVarName ?? "QA_SECRET")"
            case .navigate:
                description = "open \(value)"
            case .select:
                description = "Select option"
            case .key:
                description = "Press key"
            default:
                description = action.summary
            }
        } else {
            description = narration.isEmpty ? action.summary : narration
        }

        recordedSteps.append(QARecordedStep(
            id: "rec-\(recordedSteps.count + 1)",
            time: max(0, now().timeIntervalSince(startedAt)),
            branch: branch.id,
            node: node,
            actor: actor,
            app: node.flatMap { scenario.node($0).flatMap { scenario.appID(of: $0) } },
            kind: action.kind,
            description: description,
            pageURL: scrubbedPage.url,
            locator: capture?.locator,
            value: value,
            valueKind: valueKind,
            envVarName: envVarName,
            direction: direction,
            amount: amount,
            secretRedacted: scrubbedPage.redacted || valueRedacted,
            changesData: changesData,
            source: .recorded
        ))
    }

    /// nil means proceed. A jump is accepted only within the branch's own approved steps, never during preparation.
    private func checkpoint(_ lane: Lane, node: String?) async -> Outcome {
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

    private func firstApp(of branch: QABranch) -> QAApp {
        for id in branch.nodes { if let node = scenario.node(id), let app = scenario.app(scenario.appID(of: node) ?? "") { return app } }
        return scenario.apps.first ?? QAApp(id: "app", name: "Application")
    }

    /// Whether the gate lets this thing be done: nil when it does, otherwise why not. A thing that needs the person's yes asks for it,
    /// one question at a time: a branch waits for the question before it to be answered, then reads the gate again, because that yes
    /// may cover its own action as well.
    private func permit(_ id: String) async -> String? {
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

    private func line(_ actor: String?, _ narration: String, fallback: String) -> String {
        let text = narration.isEmpty ? fallback : narration
        guard let actor, scenario.actors.count > 1, let name = scenario.actors.first(where: { $0.id == actor })?.name else { return text }
        return "\(name): \(text)"
    }

    private func note(_ branch: QABranch, _ node: String?, _ actor: String?, _ kind: QATimelineEntry.Kind, _ text: String) {
        let entry = QATimelineEntry(id: timeline.count + 1, time: max(0, now().timeIntervalSince(startedAt)), branch: branch.id, node: node, actor: actor, kind: kind, text: text)
        timeline.append(entry)
        emit(.narration(entry))
    }

    private func emit(_ event: QARunEvent) { observer?.handle(event) }

    private func describe(_ error: Error) -> String { (error as? LocalizedError)?.errorDescription ?? String(describing: error) }
}

enum QARunnerError: Error, LocalizedError {
    case noAddress(String)

    var errorDescription: String? {
        switch self {
        case .noAddress(let app): return "The environment does not say where \(app) runs."
        }
    }
}
