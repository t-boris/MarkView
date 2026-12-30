import Foundation
import AppKit
import Combine
import MarkViewCore

/// What the Cockpit needs of the window it runs in: the window, its assistants, its QA model and bug features, and its tabs (whether the
/// Cockpit's own is shown, bringing it forward, opening a file). `CockpitHost` is the one implementation, built from the window's parts
/// (`AR-14` step 10).
@MainActor
protocol CockpitWindow: CockpitQAWindow {
    var hostWindow: NSWindow? { get }
    func showAIConsole()
    var assistants: any AssistantProviding { get }
    var features: FeatureStore { get }
    /// Whether the tab the person is looking at is the Cockpit's own.
    var cockpitTabIsActive: Bool { get }
    /// Brings the Cockpit's own tab forward.
    func showCockpitTool()
    /// Shows `url` in a tab of the window.
    func openFile(_ url: URL)
    /// Hands the feature to the assistant terminal with its checklist (the direct mode of "Implement with AI", REQ-001).
    func handOffDirectly(_ feature: CockpitFeatureContext)
}

/// The Cockpit of one window: the plan on screen, the run it is running and the saved runs. Its work is split into extensions
/// (`CockpitSession+…`); they are the only writers of the published state besides the screens' own fields.
@MainActor
final class CockpitSession: ObservableObject {
    let root: URL
    @Published var goal = ""
    @Published var controls = CockpitControls.newPlan
    /// The switches of the plan the person last approved in this project (`CockpitControlsMemory`); nil before the first one.
    @Published var rememberedControls: CockpitControls?
    @Published var refinement = ""
    @Published var plan: CockpitPlan?
    /// What the planner proposed for a plan of this window (`proposalOnScreen` is the one of the plan on screen).
    @Published var proposal: CockpitProposal?
    /// The person's choices of agent and model in the plans they approved, shared by every window.
    let modelChoices: CockpitModelChoicesStore
    /// Which of the Cockpit's two screens is open: the plan editor, the run this window is running, or a saved run.
    enum Screen: Equatable { case plan, live, saved(UUID) }
    @Published var screen: Screen = .plan
    /// The goal or the controls on screen changed after the plan was written, so its steps were not re-checked against them.
    @Published var planNeedsRecheck = false
    /// The agents that can run a step here, with their models: what the pickers offer.
    @Published var agents: [CockpitAgentChoice] = []
    /// Who writes the plan: an agent's display name and one of its models; nil is the project's own assistant. Kept per project.
    @Published var plannerAgent: String? { didSet { savePlannerChoice() } }
    @Published var plannerModel: String? { didSet { savePlannerChoice() } }
    private var restoringPlannerChoice = true
    var choseInitialScreen = false
    @Published var busy = false
    @Published var error: String?
    @Published var savedRuns: [CockpitRun] = []
    @Published var savedQAResults: [CockpitLinkedResult] = []
    @Published var execution: CockpitExecution?
    @Published var runningPlan: CockpitPlan?
    @Published var pendingPlan: CockpitPlan?
    @Published var revisingExecution = false
    @Published var currentProgress: CockpitProgress?
    @Published var recoveryRun: CockpitRun?
    @Published var loadingRecovery = false
    /// Preferred starting step index when opening Plan from a paused run; consumed by `CockpitPlanScreen`.
    @Published var preferredStartStep: Int? = nil
    @Published var qaScenarios: [QAScenario] = []
    @Published var deletedQARuns: Set<String> = []
    @Published var qaTargets: [String: String] = [:]
    var qaLogins: Set<QALoginReference> = []
    @Published var startingExecution = false
    /// The feature plans prepared from Build, one per feature (REQ-001), and the one on the plan screen; nil for a plan of the
    /// person's own goal.
    @Published var drafts: [CockpitDraft] = []
    @Published var draft: CockpitDraft?
    /// Why the last Start did not start: an unfinished run of the project, a missing capability (REQ-001, REQ-002).
    @Published var startBlocker: String?
    /// The steps the last managed start or continuation skipped, with the evidence that supports each (DEC-027).
    @Published var evidenceNote: [String] = []
    @Published var continuingManaged = false
    /// The runs whose supervisor is answering the person's message now (talk-to-the-supervisor-of-a-paused-cockpit).
    @Published var answeringRuns: Set<UUID> = []
    /// The runs whose supervisor decides a stop in the owner's place now (`CockpitAutopilot`), each with the stop's key
    /// (`CockpitAutopilot.pauseKey`), from the question until the run is past that stop.
    @Published var decidingRuns: [UUID: String] = [:]
    /// The stops (`CockpitAutopilot.pauseKey`) the supervisor was asked to decide, so that each is asked once.
    var decidedPauses: Set<String> = []
    /// Pre-launch feasibility report for the plan on screen (REQ-001, DEC-031).
    @Published var feasibilityReport: CockpitFeasibilityReport?
    var lastFeasibilityEnvironment: CockpitFeasibilityEnvironment?
    var lastFeasibilityCheckedAt: Date?
    var closingProject = false
    var reconcilingRunID: UUID?
    private(set) weak var workspace: (any CockpitWindow)?
    let notifier = CockpitNotifier()
    /// The reads, the replan and the controls that are running, keyed so that a new one replaces the old; closing the project cancels them (`AR-19`).
    let tasks = TaskBag()
    var observedRecord: CockpitRun?
    /// The once-a-minute look for a step that went silent, a job of the app's scheduler (`AR-19`). It keeps running while the app is in the
    /// background: that is when the person needs the notice.
    private let silenceKey = "cockpit-silence-" + UUID().uuidString
    private var noticeClicks: AnyCancellable?
    var executionChange: AnyCancellable?
    var executionTask: Task<Void, Never>?
    var loadedTerminalStatus: String?
    struct ReviewedExecution { var plan: CockpitPlan; var productionConfirmed: Bool }
    var reviewedExecutions: [String: ReviewedExecution] = [:]
    var activeStepTerminals: [UUID: UUID] = [:]
    var lastStartedTerminalID: UUID?
    var task: Task<Void, Never>?

    init(root: URL, workspace: any CockpitWindow, modelChoices: CockpitModelChoicesStore) {
        self.root = root; self.workspace = workspace; self.modelChoices = modelChoices
        let key = ProjectAIChoice.key(root)
        plannerAgent = Settings.standard.stored(Setting.cockpitPlannerAgent(project: key))
        plannerModel = Settings.standard.stored(Setting.cockpitPlannerModel(project: key))
        restoringPlannerChoice = false
        loadRememberedControls()
        loadRuns()
        noticeClicks = NotificationCenter.default.publisher(for: .cockpitNoticeOpened).sink { [weak self] note in
            guard let self, let path = note.userInfo?["cockpitRoot"] as? String,
                  URL(fileURLWithPath: path).standardizedFileURL == self.root.standardizedFileURL else { return }
            let id = (note.userInfo?["cockpitRunID"] as? String).flatMap(UUID.init(uuidString:))
            // task: hops onto the main actor from a notification callback; it only shows a run and holds nothing of its own
            Task { @MainActor in self.showRun(id) }
        }
    }

    /// Brings the running step's agent terminal forward: where its questions and permission prompts are.
    func showAgentTerminal(stepID: UUID? = nil) {
        workspace?.hostWindow?.makeKeyAndOrderFront(nil)
        if let stepID, let terminalID = activeStepTerminals[stepID] {
            workspace?.assistants.showAITerminal(terminalID)
            return
        }
        if let runningStep = execution?.record?.currentMembers.compactMap({ index -> UUID? in
            guard let record = execution?.record, record.steps.indices.contains(index),
                  record.steps[index].status == .running else { return nil }
            return record.steps[index].stepID
        }).first, let terminalID = activeStepTerminals[runningStep] {
            workspace?.assistants.showAITerminal(terminalID)
            return
        }
        if let lastID = lastStartedTerminalID {
            workspace?.assistants.showAITerminal(lastID)
            return
        }
        workspace?.showAIConsole()
    }

    /// A notification was clicked: bring this window forward and open the run it was about.
    private func showRun(_ id: UUID?) {
        workspace?.hostWindow?.makeKeyAndOrderFront(nil)
        workspace?.showCockpitTool()
        if let id { screen = execution?.runID == id ? .live : .saved(id) }
    }

    // MARK: Telling the person

    /// Whether the person is looking at the Cockpit right now: then the screen says it and a notification would only repeat it.
    private var watching: Bool {
        guard NSApp.isActive, let workspace, workspace.hostWindow?.isKeyWindow == true, workspace.cockpitTabIsActive else { return false }
        return true
    }

    func observe(_ execution: CockpitExecution) {
        guard let record = execution.record else { return }
        let before = observedRecord?.id == record.id ? observedRecord : nil
        observedRecord = record
        // A decision of the supervisor ends once the run is past the stop it decided.
        if let key = decidingRuns[record.id], CockpitAutopilot.pauseKey(record) != key { endDeciding(record.id) }
        // A stop that waits for the owner goes to the supervisor first; nobody is told unless it cannot decide (REQ-001).
        let takes = decideIfWaiting(record)
        let limitReached = execution.limitNotice.map { record.waitingReason == $0 } ?? false
        guard !takes, decidingRuns[record.id] == nil,
              let notice = CockpitNotice.transition(from: before, to: record, limitReached: limitReached) else { return }
        if let parked = CockpitParkedItems(finished: record) {
            // One notice in the window says it; the system's is only for a person who has no window of the project in front.
            AssistantQuestions.shared.itemsWait(parked.count, run: record.id, summary: parked.summary, project: root)
            if AssistantQuestions.shared.isInFront(AssistantQuestions.key(of: root)) { return }
        }
        tell(notice, runID: record.id)
    }

    /// Tells the person `notice` about the run `runID`, unless they are looking at the Cockpit.
    func tell(_ notice: CockpitNotice, runID: UUID) {
        guard !watching else { return }
        notifier.send(notice, root: root, runID: runID)
    }

    /// A step that shows no sign of life for a long time may be waiting for an answer in its terminal, which nothing else here can see.
    func watchSilence(_ execution: CockpitExecution) {
        let key = silenceKey
        PollingScheduler.app.every(60, key: key, pausesWhenHidden: false) { [weak self, weak execution] in
            guard let self, let execution, let record = execution.record else { PollingScheduler.app.stop(key: key); return }
            let now = Date()
            // In a group each member is quiet on its own; the warning names the quietest one (REQ-004).
            if record.isSilent(now: now, activity: execution.lastSignal, stepActivity: execution.stepActivity),
               let quiet = record.quietestStep(now: now, activity: execution.lastSignal, stepActivity: execution.stepActivity),
               let notice = CockpitNotice.silence(of: record, minutes: Int(quiet.seconds / 60), step: quiet.index), !self.watching {
                self.notifier.send(notice, root: self.root, runID: record.id)
            }
        }
    }

    /// Reads the switches of the plan the person last approved in this project. They become the switches on screen while the
    /// person has chosen nothing here yet: no plan, no draft and the defaults untouched.
    func loadRememberedControls() {
        let root = root
        tasks.store(Task { [weak self] in
            let remembered = await Task.detached { CockpitControlsMemory.read(root) }.value
            guard let self, !Task.isCancelled, let remembered else { return }
            self.rememberedControls = remembered
            if self.plan == nil, self.draft == nil, self.controls == .newPlan { self.controls = remembered }
        }, for: "controls-memory-read")
    }

    /// What a new plan starts with: the switches the person last approved in this project, the defaults before the first approval.
    var startingControls: CockpitControls { rememberedControls ?? .newPlan }

    /// The person approved a plan with `controls`: the next plan of the project starts with them.
    func remember(_ controls: CockpitControls) {
        guard controls != rememberedControls else { return }
        rememberedControls = controls
        let root = root
        tasks.store(Task { [weak self] in
            do { try await Task.detached { try CockpitControlsMemory.write(controls, root: root) }.value }
            catch { self?.error = "The switches could not be remembered for the next plan: \(error.localizedDescription)" }
        }, for: "controls-memory-write")
    }

    private func savePlannerChoice() {
        guard !restoringPlannerChoice else { return }
        let key = ProjectAIChoice.key(root)
        Settings.standard.set(plannerAgent, for: Setting.cockpitPlannerAgent(project: key))
        Settings.standard.set(plannerModel, for: Setting.cockpitPlannerModel(project: key))
    }

    func closeProject() {
        closingProject = true
        persistDraft()
        CockpitAdmission.release(root: root, owner: self)
        PollingScheduler.app.stop(key: silenceKey)
        tasks.cancelAll()
        cancel()
        executionTask?.cancel()
        execution?.shutdown()
    }
}
