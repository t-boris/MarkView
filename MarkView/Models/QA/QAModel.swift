import Foundation
#if canImport(MarkViewCore)
import MarkViewCore
#endif

// End-to-End QA (feature end-to-end-qa, REQ-001): the state of the QA tab. It keeps the scenarios of the project, the one being
// edited, and the generation in progress. Every edit is saved a moment later, off the main thread, so a scenario and its edits survive
// closing the tab, the window and the app (DEC-006).

@MainActor
final class QAModel: ObservableObject {
    enum Phase: Equatable {
        case idle
        case generating(attempt: Int, activity: String)
        case failed(String)
    }

    @Published private(set) var root: URL?
    @Published var scenarios: [QAScenario] = []
    /// When the assistant was asked to write the scenario; the sheet shows how long it has been working.
    @Published var generationStarted: Date?
    @Published var generationAssistant = ""
    /// This window's assistants: the shown assistant takes precedence over the project's fallback.
    weak var assistants: (any AssistantProviding)?
    var selectedAssistant: CLICompletion.Assistant {
        assistants?.currentAssistant ?? CLICompletion.Assistant.project(root)
    }
    var assistantSummary: String {
        let assistant = selectedAssistant
        return AIAssistantPreferences.summary(tool: assistant.tool, model: assistant.model ?? "")
    }
    @Published var unreadable: [QAUnreadable] = []
    @Published var summaryBusy = false
    @Published var summaryError: String?
    var summaryTask: Task<Void, Never>?
    var summaryToken = UUID()
    @Published var current: QAScenario?
    @Published var selectedNode: String?
    @Published var selectedEdge: QAEdge?
    /// The branch the pointer is over in the list: its steps are lit in the graph.
    @Published var lit: String?
    @Published var phase: Phase = .idle
    /// A line about what the last generation or save did, shown until the next action.
    @Published var notice: String?
    /// The environment the person chose to check; nil until they choose (or the scenario has one).
    @Published var targetID: String? { didSet { refreshGate() } }
    /// The logins the browser's password store holds (never the passwords), to choose a player's login from.
    @Published private(set) var savedLogins: [SavedLogin] = []
    /// The approval of the current plan. Nil until the person approves; it never outlives a change to the plan (DEC-002).
    @Published var gate: QAGate?

    /// The run in progress, or the last one (REQ-003). It outlives switching to another scenario.
    let run = QARunModel()
#if MARKVIEW_HOSTED_TEST_HOST
    /// The isolated app host supplies fixture identities instead of reading the person's Keychain.
    var testSavedLogins: [SavedLogin]?
#endif
    /// The runs of the scenario on disk, to look at again and mark (REQ-015).
    let archive = QARunArchive()

    var saveTask: Task<Void, Never>?
    /// The reads of the scenarios and the saved logins, keyed so that a new one replaces the old; closing the tool cancels them (`AR-19`).
    let tasks = TaskBag()
    private var cockpitReservation: UUID?
    var writeTail: Task<Void, Never>?
    var writesPending = 0
    var diskVersions: [String: QAScenario] = [:]
    var conflictedFiles: Set<String> = []
    var unsavedConflicts: Set<String> = []
    var generation: Task<Void, Never>?
    let saveDelay: UInt64 = 500_000_000

    var problems: [QAProblem] { current?.problems() ?? [] }

    /// What a run of the chosen branches against the chosen environment would do, as the scenario is now.
    var plan: QAExecutionPlan? {
        guard let current else { return nil }
        return QAPlanner.make(current, targetID: effectiveTargetID, savedLogins: Set(savedLogins.map { QALoginReference(host: $0.host, username: $0.username) }))
    }

    /// The chosen environment, or the only one there is.
    var effectiveTargetID: String? {
        guard let current else { return nil }
        if let targetID, current.target(targetID) != nil { return targetID }
        return current.targets.count == 1 ? current.targets[0].id : nil
    }
    var isGenerating: Bool { if case .generating = phase { return true } else { return false } }

    // MARK: Project

    /// Points the model at a project. The scenarios are read off the main thread.
    func attach(root newRoot: URL?) {
        guard newRoot != root else { return }
        cockpitReservation = nil
        flush()
        run.releaseSessions()
        generation?.cancel()
        cancelSummary()
        root = newRoot
        archive.end()
        archive.root = newRoot
        archive.close()
        scenarios = []
        unreadable = []
        current = nil
        selectedNode = nil
        selectedEdge = nil
        phase = .idle
        notice = nil
        targetID = nil
        gate = nil
        reload()
    }

    func reload() {
        guard let root else { return }
        tasks.store(Task { [weak self] in
            let listing = await Task.detached(priority: .userInitiated) { QAStore.loadScenarios(root) }.value
            guard !Task.isCancelled, let self, self.root == root else { return }
            self.scenarios = listing.scenarios
            self.unreadable = listing.unreadable
            if let id = self.current?.id, !listing.scenarios.contains(where: { $0.id == id }), self.saveTask == nil { self.current = nil }
        }, for: "reload")
    }

    // MARK: Opening and creating

    func open(_ id: String) {
        guard current?.id != id else { return }
        flush()
        guard let scenario = scenarios.first(where: { $0.id == id }) else { return }
        cancelSummary()
        current = scenario
        if let root { diskVersions[root.path + "/" + scenario.id] = scenario }
        refreshSummary()
        selectedNode = nil
        selectedEdge = nil
        lit = nil
        notice = nil
        targetID = nil
        gate = nil
    }

    func close() {
        tasks.cancelAll()
        archive.end()
        cancelSummary()
        flush()
        current = nil
        selectedNode = nil
        selectedEdge = nil
        targetID = nil
        gate = nil
    }

    /// Adds a scenario to the project and opens it.
    func add(_ scenario: QAScenario) {
        flush()
        cancelSummary()
        current = scenario
        refreshSummary()
        selectedNode = nil
        selectedEdge = nil
        targetID = nil
        gate = nil
        upsert(scenario)
        save(scenario)
    }

    /// Makes a copy of a scenario and opens it: the copy is a scenario of its own, ready to be changed.
    func duplicate(_ id: String) {
        flush()
        guard let source = current?.id == id ? current : scenarios.first(where: { $0.id == id }) else { return }
        add(source.duplicated(existingIDs: existingIDs))
    }

    func delete(_ id: String) {
        guard let root else { return }
        if current?.id == id { current = nil; saveTask?.cancel(); saveTask = nil }
        scenarios.removeAll { $0.id == id }
        // task: the scenario's files go off the main thread; once the person asked, the deletion runs to its end, whatever closes meanwhile
        Task.detached { QAStore.deleteScenario(id, root: root) }
    }

    var existingIDs: Set<String> { Set(scenarios.map(\.id)) }

    // MARK: Editing

    /// Applies an edit to the open scenario and saves it shortly after.
    func edit(_ change: (inout QAScenario) -> Void) {
        guard var scenario = current else { return }
        change(&scenario)
        guard scenario != current else { return }
        current = scenario
        upsert(scenario)
        saveSoon()
        refreshGate()
    }

    // MARK: Approval (DEC-002)

    /// Gives the approval the plan as it is now: a plan that is no longer the one approved loses the approval.
    private func refreshGate() {
        guard var gate, let plan else { self.gate = nil; return }
        gate.update(plan: plan)
        self.gate = gate
    }

    /// Approves the plan as shown. On production the person has acknowledged the list of actions that change data.
    func approve(acknowledgedProduction: Bool) {
        guard let plan else { return }
        var next = QAGate(plan: plan)
        guard next.approve(acknowledgedProduction: acknowledgedProduction) else { return }
        gate = next
    }

    func withdrawApproval() { gate = nil }

    /// Starts the check of the chosen branches. Only an approved plan runs; the run takes its own copy of the scenario and the approval.
    func reserveForCockpit() -> UUID? {
        guard cockpitReservation == nil, !run.isRunning else { return nil }
        let token = UUID(); cockpitReservation = token; return token
    }

    func releaseCockpitReservation(_ token: UUID) {
        if cockpitReservation == token { cockpitReservation = nil }
    }

    func startRun(from point: QAStartPoint? = nil, cockpitToken: UUID? = nil) {
        guard cockpitReservation == cockpitToken else { return }
        guard let current, let plan, let gate, let root, gate.canPrepare, !run.isRunning else { return }
        // A native check drives and watches another application, which the system has to allow first (the Run panel says what is missing).
        if current.appKind == .nativeMacOS && QANativePermissions.current != .granted { return }
        if let point, !plan.branches.contains(where: { $0.id == point.branch && $0.nodes.contains(point.node) }) { return }
        flush()
        run.start(QARunModel.Launch(scenario: current, plan: plan, gate: gate, root: root, assistant: selectedAssistant, startPoint: point))
    }

    /// Reads the saved logins (user names and hosts only) off the main thread.
    func loadSavedLogins() {
        tasks.store(Task { [weak self] in
            await self?.refreshSavedLogins()
        }, for: "logins")
    }

    func refreshSavedLogins() async {
#if MARKVIEW_HOSTED_TEST_HOST
        if let testSavedLogins {
            savedLogins = testSavedLogins
            refreshGate()
            return
        }
#endif
        let logins = await Task.detached(priority: .utility) { BrowserPasswordStore.shared.all() }.value
        savedLogins = logins
        refreshGate()
    }

    /// Saves a login in the browser's Keychain store (the one a scenario's login reference points into) off the main thread and refreshes the list.
    /// False when the Keychain refused it. The password is held only for the call.
    func saveLogin(host: String, username: String, password: String) async -> Bool {
        let saved = await Task.detached(priority: .userInitiated) { BrowserPasswordStore.shared.save(host: host, username: username, password: password) }.value
        if saved { savedLogins = await Task.detached(priority: .utility) { BrowserPasswordStore.shared.all() }.value }
        return saved
    }

    private func upsert(_ scenario: QAScenario) {
        if let index = scenarios.firstIndex(where: { $0.id == scenario.id }) { scenarios[index] = scenario } else {
            scenarios.append(scenario)
            scenarios.sort { ($0.title.lowercased(), $0.id) < ($1.title.lowercased(), $1.id) }
        }
    }

    /// Forgets a summary being written, so that it cannot land on another scenario.
    func cancelSummary() {
        summaryTask?.cancel(); summaryToken = UUID(); summaryBusy = false; summaryError = nil
    }
}
