import SwiftUI
import MarkViewCore

// End-to-End QA (feature end-to-end-qa, REQ-003, REQ-008, REQ-009): the state of a run on screen. It starts the runner, shows what each
// player's page looks like, keeps the feed of what is happening and what the review finds, asks the person for the yes that production
// needs, records the video of each branch with its subtitles, and saves the run when it ends. Branches that run side by side each have
// their players' pictures and their recording; their results, reviews and findings follow the order of the plan. The run itself
// (QARunner) knows nothing of this; it only tells what happens.

/// Carries the runner's events, in order, from whatever thread it runs on to the model.
private final class QAEventSink: QARunObserver {
    let continuation: AsyncStream<QARunEvent>.Continuation
    init(_ continuation: AsyncStream<QARunEvent>.Continuation) { self.continuation = continuation }
    func handle(_ event: QARunEvent) { continuation.yield(event) }
}

@MainActor
final class QARunModel: ObservableObject {
    static let setupPlayer = "setup"
    /// A run reviews at most this many screens, whatever their number, so its cost stays bounded.
    static let maxReviews = 40

    @Published var isPaused = false
    @Published var pauseRequested = false
    private var control: QARunControl?
    private var sessions = QARunSessions()
    @Published var phase: Phase = .idle
    @Published var players: [Player] = []
    @Published var feed: [FeedItem] = []
    /// In the order of the plan, whichever branch ended first.
    @Published var results: [QACheckResult] = []
    @Published var findings: [QAFinding] = []
    /// The branches in progress, in the order of the plan, and the step each is at.
    @Published var running: [String] = []
    @Published var runningNodes: [String: String] = [:]
    @Published var record: QARunRecord?
    /// The label of every branch of the run, and how many there are.
    @Published private(set) var labels: [String: String] = [:]
    @Published private(set) var branchCount = 0
    /// The recording of each branch, once it is written.
    @Published var videos: [String: URL] = [:]
    /// What the run waits for the person to say yes or no to.
    @Published private(set) var question: QAConfirmation?
    @Published var notice: String?
    /// The bug reports this run filed or found filed already, in the order of its checks and findings; final once the run has finished.
    @Published var filedBugIDs: [String] = []
    @Published var costUSD: Double?
    /// Screens waiting for, or in, the review.
    @Published var reviewing = 0
    /// The live view is hidden after "Back to the scenario" and comes back with "Show the run".
    @Published private(set) var dismissed = false
    /// The video is on unless the person turns it off before a run (REQ-009).
    @Published var recordVideo: Bool { didSet { Settings.standard.set(recordVideo, for: Setting.qaRecordVideo) } }
    @Published var reviewDepth: ReviewDepth { didSet { Settings.standard.set(reviewDepth.rawValue, for: Setting.qaReviewDepth) } }

    private(set) var scenario: QAScenario?
    private(set) var plan: QAExecutionPlan?
    private(set) var root: URL?
    var runID = ""
    var runStart = Date()
    private var runTask: Task<Void, Never>?
    private var consumer: Task<Void, Never>?
    private var reviewer: Task<Void, Never>?
    /// The deletion of the older runs the retention rule gives up, started with a run; a newer run's replaces it, and the model going away ends it.
    private var pruning: Task<Void, Never>?
    private var sink: QAEventSink?
    var assistant: QACLIAssistant?
    var selectedAssistant: CLICompletion.Assistant?
#if MARKVIEW_HOSTED_TEST_HOST
    /// The isolated app host uses local fixtures for the runner instead of a real browser or assistant.
    var testDriverFactory: (any QADriverFactory)?
    var testRunnerAssistant: (any QAAssistant)?
#endif
    private var answer: CheckedContinuation<Bool, Never>?
    var nextFeedID = 1
    var reviewCost = 0.0
    /// True when the run lets its branches run side by side: a player's tile and every line of the feed then name their branch.
    var sideBySide = false
    var pausedBranches: Set<String> = []
    /// True once the window has gone to another project during the run: the window's filer now files into that project, so the
    /// run's bugs are not filed (`releaseSessions`).
    var projectLeft = false

    /// Where the bugs of a run are filed (REQ-007). Set by the window that owns the project's bug reports; without it nothing is filed.
    var bugFiler: QABugFiler?
    /// The runs that results outside QA link to; set by the window that owns them. Without it no run is pruned.
    var runLinks: (any QARunLinks)?

    // The review of the screens. Each branch has its queue, and the queues are reviewed one after another in the order of the plan,
    // so that every review is told the findings before it and the findings are numbered the same way whichever branch ends first.
    var reviewQueues: [String: AsyncStream<ReviewJob>.Continuation] = [:]
    /// The screens each branch has queued for the review, by signature: a branch never queues one screen twice or more than a run reviews.
    var queued: [String: Set<String>] = [:]
    /// The screens reviewed in the run, by signature: a screen two branches show is reviewed once, in the earlier branch of the plan.
    var reviewed: Set<String> = []
    /// The newest new screen of each step in progress, by `tile(branch, node)`. It is reviewed once the next one appears (then it was
    /// shown mid-step) or the step ends (then it is the screen the step ended on), so the review is told which it is.
    var pendingScreen: [String: PendingScreen] = [:]
    var reviewsMade = 0

    // The pictures of the branches in progress, by branch and then player (`setupPlayer` for the preparation).
    var recordings: [String: Recording] = [:]
    /// The same screens as taken (PNG) and their numbers in the run, for the viewer.
    var screenshots: [String: [String: Data]] = [:]
    var screenNumbers: [String: [String: Int]] = [:]
    var screenCount = 0
    var thumbnails: [String: [String: NSImage]] = [:]
    var videoTasks: [Task<Void, Never>] = []
    /// When the recording of each branch began, in seconds from the start of the run: a finding's time is counted from the run's start.
    var videoStarts: [String: Double] = [:]

    var isRunning: Bool { phase == .running }
    var activeRunID: String? { isRunning ? runID : nil }
    var projectRoot: URL? { root }
    /// The branch in progress when only one is: "Continue from step" picks a step of it, and Cockpit names it.
    var currentBranch: String? { running.count == 1 ? running.first : nil }
    var currentNode: String? { currentBranch.flatMap { runningNodes[$0] } }

    init() {
        recordVideo = Settings.standard.value(Setting.qaRecordVideo)
        reviewDepth = ReviewDepth(rawValue: Settings.standard.value(Setting.qaReviewDepth)) ?? .screens
    }

    deinit {
        runTask?.cancel()
        pruning?.cancel()
        control?.stop()
        let retained = sessions
        // task: the browser sessions close after the run is gone; cancelling it would leave them open
        Task { await retained.close() }
    }

    func dismiss() { dismissed = true }
    func show() { dismissed = false }

    var triageTail: Task<Void, Never>?

    // MARK: Start and stop

    func start(_ launch: Launch) {
        guard phase != .running, launch.gate.canPrepare else { return }
        let oldSessions = replaceSessions(for: launch)
        let control = QARunControl()
        self.control = control
        reset()
        adopt(launch)
        QAStore.prepareLocalFolder(launch.root)

        let runID = QAStore.newRunID(at: Date())
        self.runID = runID
        pruneRuns(of: launch.scenario.id, root: launch.root, keeping: runID)
        let (events, continuation) = AsyncStream.makeStream(of: QARunEvent.self)
        let runner = makeRunner(launch, runID: runID, observer: QAEventSink(continuation), control: control)
        startReviewer(of: launch.plan.branches)
        consumer = Task { [weak self] in
            for await event in events { self?.handle(event) }
        }
        runTask = Task { [weak self] in
            await oldSessions?.close()
            _ = await runner.run()
            continuation.finish()
            await self?.consumer?.value
            self?.finishReviewQueues()
            await self?.reviewer?.value
            // Stop cancels this task to end the checks in progress, but what the run found is still saved and its bugs filed
            // (BUG-133): the finish runs detached from this task, so that cancellation does not reach it.
            await Task.detached { [weak self] in await self?.finishRun() }.value
        }
    }

    /// A run that continues from a step keeps the players' sessions; any other gets new ones, and the old are handed back to be closed.
    private func replaceSessions(for launch: Launch) -> QARunSessions? {
        let scenario = launch.scenario
        let reuse = launch.startPoint != nil && self.root == launch.root && self.scenario?.id == scenario.id && self.plan?.target == launch.plan.target
            && self.scenario?.actors == scenario.actors && self.scenario?.appKind == scenario.appKind
        if reuse { return nil }
        let old = sessions
        sessions = QARunSessions()
        return old
    }

    private func adopt(_ launch: Launch) {
        let scenario = launch.scenario, plan = launch.plan
        self.scenario = scenario
        self.plan = plan
        root = launch.root
        phase = .running
        dismissed = false
        runStart = Date()
        labels = scenario.displayLabels(for: plan.branches)
        branchCount = plan.branches.count
        sideBySide = plan.branches.count > 1 && QARunner.branchLimit(scenario: scenario, branches: plan.branches) > 1
    }

    /// The older runs of this scenario that the retention rule gives up are deleted in the background (Q-010); the new run is never one.
    private func pruneRuns(of scenarioID: String, root: URL, keeping runID: String) {
        pruning?.cancel()
        pruning = Task.detached(priority: .utility) { [filer = self.bugFiler, links = self.runLinks] in
            await QARunCleanup.prune(root: root, scenarioID: scenarioID, runInProgress: runID, filer: filer, links: links)
        }
    }

    private func makeRunner(_ launch: Launch, runID: String, observer sink: QAEventSink, control: QARunControl) -> QARunner {
        let root = launch.root
        selectedAssistant = launch.assistant ?? .project(root)
        let assistant = QACLIAssistant(project: root, assistant: selectedAssistant, for: .qa(scenario: launch.scenario.id, run: runID))
        self.sink = sink
        self.assistant = assistant
        let factory = Self.driverFactory(for: launch.scenario.appKind)
#if MARKVIEW_HOSTED_TEST_HOST
        let runnerFactory = testDriverFactory ?? factory
        let runnerAssistant: any QAAssistant = testRunnerAssistant ?? assistant
#else
        let runnerFactory = factory
        let runnerAssistant: any QAAssistant = assistant
#endif
        var config = QARunner.Config()
        config.captureInputs = recordVideo
        config.keepSessions = true
        config.startPoint = launch.startPoint
        let job = QARunJob(id: runID, scenario: launch.scenario, plan: launch.plan, gate: launch.gate)
        let services = QARunServices(factory: runnerFactory, assistant: runnerAssistant,
                                     confirm: { [weak self] confirmation in await self?.ask(confirmation) ?? false }, observer: sink)
        return QARunner(job: job, services: services, config: config, control: control, sessions: sessions)
    }

    private static func driverFactory(for kind: QAAppKind) -> any QADriverFactory {
        switch kind {
        case .web: return QAWebDriverFactory()
        case .api: return QAAPIDriverFactory()
        case .nativeMacOS: return QANativeDriverFactory()
        }
    }

    /// One queue of screens for each branch, reviewed one after another in the order of the plan.
    private func startReviewer(of branches: [QABranch]) {
        var queues: [AsyncStream<ReviewJob>] = []
        for branch in branches {
            let (queue, continuation) = AsyncStream.makeStream(of: ReviewJob.self)
            queues.append(queue)
            reviewQueues[branch.id] = continuation
        }
        reviewer = Task { [weak self] in
            // A queue ends when its branch has ended; a later branch's screens wait until then.
            for queue in queues {
                await Self.review(queue, on: { self })
            }
        }
    }

    /// Reviews one branch's screens in order; ends at once when the model is gone.
    private static func review(_ queue: AsyncStream<ReviewJob>, on model: () -> QARunModel?) async {
        for await job in queue {
            guard let owner = model() else { return }
            await owner.review(job)
        }
    }

    /// Stops the run: the branches in progress are interrupted and the ones not started stay uncovered.
    func stop() {
        control?.stop()
        runTask?.cancel()
        reviewer?.cancel()
        reply(false)
    }

    func pause() {
        guard isRunning, !isPaused else { return }
        pauseRequested = true
        control?.pause()
    }

    func resume(at node: String? = nil) {
        guard isRunning else { return }
        if let node, !(scenario?.enumerateBranches().branches.first { $0.id == currentBranch }?.nodes.contains(node) ?? false) { return }
        pauseRequested = false
        control?.resume(at: node)
    }

    var restartBranches: [QABranch] { plan?.branches ?? [] }

    var continuationSteps: [QANode] {
        guard let scenario, let branch = scenario.enumerateBranches().branches.first(where: { $0.id == currentBranch }) else { return [] }
        return branch.nodes.compactMap { scenario.node($0) }
    }

    /// Called on project changes; wait for the active runner before closing its players. A run in progress is stopped and files
    /// no bugs: they belong to its project, not to the one the window opens.
    func releaseSessions() {
        if isRunning { projectLeft = true }
        stop()
        let task = runTask, old = sessions
        sessions = QARunSessions()
        // task: the old sessions close once the run has ended; cancelling it would leave them open
        Task { await task?.value; await old.close() }
    }

    func reply(_ yes: Bool) {
        question = nil
        answer?.resume(returning: yes)
        answer = nil
    }

    private func ask(_ confirmation: QAConfirmation) async -> Bool {
        if Task.isCancelled { return false }
        return await withCheckedContinuation { continuation in
            question = confirmation
            answer = continuation
        }
    }

    private func reset() {
        isPaused = false
        pauseRequested = false
        feed = []
        screenshots = [:]
        screenNumbers = [:]
        screenCount = 0
        results = []
        findings = []
        videos = [:]
        record = nil
        notice = nil
        filedBugIDs = []
        projectLeft = false
        costUSD = nil
        question = nil
        players = []
        running = []
        runningNodes = [:]
        pausedBranches = []
        recordings = [:]
        thumbnails = [:]
        reviewing = 0
        reviewQueues = [:]
        queued = [:]
        reviewed = []
        videoTasks = []
        videoStarts = [:]
        pendingScreen = [:]
        reviewsMade = 0
        reviewCost = 0
        nextFeedID = 1
    }
}
