import Foundation
import MarkViewCore

/// A result shown in the Feature tab: an answer to a contextual action or a chat turn, with
/// what can be done with it.
struct FeatureResult: Identifiable {
    let id = UUID()
    var title: String
    var text: String
    var pending: Bool
    var feature: String?
    /// A Mermaid diagram that can be saved into the feature.
    var diagram: String?
    /// The discussion looks like it reached a decision (spec §16).
    var decision: DecisionCandidate?
}

struct DecisionCandidate: Hashable {
    var title: String
    var context: String
    var alternatives: [String]
    var decision: String
    var reason: String
}

/// The AI side of feature workspaces: guided discovery, review, resolution, research,
/// contextual actions and implementation planning. Every answer is structured (JSON schema),
/// and what is kept is written to the feature's Markdown files by `FeatureStore`.
@MainActor
final class FeatureAssistant: ObservableObject {
    unowned let store: FeatureStore

    /// Running jobs, e.g. "explore:<slug>", "answer:Q-003", "review:<slug>".
    @Published private(set) var running: Set<String> = []
    /// The fact extractions of sources run `CLICompletion.sideBySide` at a time, however many are started together.
    let factSlots = SideBySide.Slots(limit: CLICompletion.sideBySide)
    @Published var results: [FeatureResult] = []
    @Published var error: String?

    struct ActionState {
        enum Phase { case running, completed, stopped, failed }
        let key: String
        let title: String
        let scope: String
        let assistant: String
        let output: String
        let started: Date
        var stage: String
        var partial: String = ""
        var phase: Phase = .running
    }
    @Published private(set) var actions: [String: ActionState] = [:]
    private var actionTasks: [String: Task<CLICompletion.Result, Error>] = [:]
    private var stopRequested: Set<String> = []

    func stopAction(_ key: String) {
        stopRequested.insert(key)
        if var state = actions[key] {
            state.stage = "Stopping…"
            actions[key] = state
        }
        actionTasks[key]?.cancel()
    }
    func dismissAction(_ key: String) { actions.removeValue(forKey: key) }

    /// Voice notes for sources; owned here so a recording survives switching panels.
    let voice = WhisperClient()

    /// The project whose search database the assistant records its runs in and reads related documents from. Set by the feature flow when a folder opens.
    weak var project: (any ProjectProviding)?
    /// The GitHub client of the folder's repository, nil while the integration is off or the repository is not known.
    func gitHubClient() -> GitHubClient? { store.gitHub?.client }
    /// The store is a new-project draft (Start a Project from Scratch): the "feature" is the whole
    /// project, specified before its folder exists.
    var projectDiscovery = false

    init(store: FeatureStore) {
        self.store = store
    }

    func isRunning(_ key: String) -> Bool { running.contains(key) || preparing.contains(key) }

    /// Runs `work` with `key` shown as running from its first step, so a step that saves files or reads git before its AI call is
    /// busy at once.
    func whilePreparing(_ key: String, _ work: () async -> Void) async {
        preparing.insert(key)
        defer { preparing.remove(key) }
        await work()
    }

    /// Starts `work` as the job `key` of the project's panels and returns at once (`AR-19`): the task is kept by the store's jobs, so
    /// the folder switching or the window closing ends it. A job of that key that still runs is not started again: the answer is the
    /// one a second run of an AI step always gave ("That is already running"), and false, so that a caller that clears what the person
    /// typed does so only when the job started. `work` gets the assistant it was started on. Name the job like the AI step it runs
    /// ("explore:<slug>", "review:<slug>") so that the step's own key and the job agree on what is running.
    @discardableResult
    func start(_ key: String, _ work: @escaping @MainActor (FeatureAssistant) async -> Void) -> Bool {
        // The job holds the store as well as the assistant, which holds it `unowned`: a step that was cancelled by the store's reset (the
        // sheet of a new project closes) runs on to its next check and reads the store once more, and the store may have no other owner.
        let pinned = store
        guard store.jobs.start(key, { [self] in
            await work(self)
            withExtendedLifetime(pinned) {}
        }) else {
            error = "That is already running — wait for it to finish."
            return false
        }
        return true
    }

    /// "Decide all for me" progress per feature: findings done, total.
    @Published var decideProgress: [String: (done: Int, total: Int)] = [:]
    /// The settlement apply running per feature (`applyDecisions`).
    var applying: [String: Task<ApplyOutcome, Never>] = [:]

    /// What an apply of the pending settlements did: the objects it rewrote ("REQ-002", "the overview"), whether it handed a UI
    /// change to the preview, and whether it failed (the settlements stay pending for the next apply).
    struct ApplyOutcome: Sendable {
        var written: [String] = []
        var previewHandled = false
        var failed = false
    }

    /// Steps being prepared (context, files) before their AI call — shown as running at once.
    @Published var preparing: Set<String> = []
}

extension FeatureAssistant {
    // MARK: - Running a request

    /// The facilitator's instructions. Conversation (questions, options, explanations, replies)
    /// is in the user's AI language; the specification's own text stays English (user decision).
    private static var system: String {
        let language = ActionOutputLanguage.current
        let conversation = language == ActionOutputLanguage.documentLanguage
            ? "the language the user writes in (the project's documents' language when unclear)" : language
        return """
        You are the facilitator of a documentation-driven workspace. The team specifies features in \
        Markdown before building them: ideas become questions, decisions and requirements. Your job is \
        convergence toward an implementation-ready specification — find what is missing, ask the most \
        useful question, propose alternatives, challenge assumptions, spot contradictions and edge cases. \
        Never present an inference as a fact: keep project facts, external facts, AI inferences, user \
        decisions and open assumptions apart. Be concise. You may read the project's files (read-only) \
        to check what already exists.

        Language: write what you say to the user — questions, their "why", options with pros and cons, \
        understanding notes, suggestions, replies, explanations, resolution questions and options, the \
        answer or resolution you chose when asked to decide yourself (`chosen`) — in \
        \(conversation). Write \
        the specification itself — requirement titles, statements and acceptance criteria, decision \
        texts, finding titles and details, research claims and summaries, source summaries and facts — \
        in English. Keep JSON enum values exactly as specified.
        """
    }

    /// Added to the facilitator's instructions for a new-project draft (DEC-007, DEC-016, DEC-021).
    private static let projectDiscoveryNote = """
    This workspace is a draft of a NEW project that does not exist yet: no folder, no code, no \
    repository. The "feature" you see is the whole project. Clarify what the user wants to build \
    until its intent is clear: the goal, who it is for, the core workflow, and a first direction for \
    the kind of project and its architecture. Record what is decided as decisions and requirements. \
    Mark a question blocking only when the project brief (its goal and what the first version must \
    do) cannot be confirmed without the answer; everything else is not blocking and may stay open \
    for later work. Do not choose technology the user has not asked for, and do not plan files, \
    templates or deployment. There are no project documents yet: "the language the user writes in" \
    is the language of the user's idea (the Original request source).
    """

    /// How one question is put to the assistant.
    struct AskOptions {
        var web = false
        /// "low" for the many small calls; "medium" where the answer shapes the specification (intake, discovery rounds) —
        /// a few slower calls instead of many shallow ones.
        var effort = "low"
        var timeout: TimeInterval = 400
        /// A folder the assistant reads in place of the project (the validity check reads an export of main).
        var readable: URL?
    }

    /// Marks `key` as running; false when a run of that key still goes on.
    func claimRunning(_ key: String) -> Bool { running.insert(key).inserted }
    func releaseRunning(_ key: String) { running.remove(key) }

    /// One call of `operation`, shown and stopped under `key`: the operation's id, then what it is about ("explore:<slug>").
    /// `task` is the feature or the bug the call is made for; nil for a call made for none, or for one that does not exist yet.
    func run(_ key: String, as operation: AssistantOperation, for task: UsageTask?, prompt: String, schema: [String: Any]?,
             options: AskOptions = AskOptions(), onDelta: (@Sendable (String) -> Void)? = nil) async -> CLICompletion.Result? {
        guard claimRunning(key) else {
            error = "That is already running — wait for it to finish."
            return nil
        }
        defer { releaseRunning(key) }
        // The answer belongs to this folder: dropped if another folder was opened meanwhile.
        let folder = store.root
        var request = makeRequest(key, as: operation, prompt: prompt, schema: schema, options: options)
        request.task = task
        showStarting(key, request: request, folder: folder)
        // An intake makes the file its assumptions belong to only after this call, and gathers them itself.
        let intake = AssumptionCollector.current
        let assumed = intake ?? AssumptionCollector()
        let call = AssumptionCollector.$current.withValue(assumed) { assistantTask(key, as: operation, request: request, onDelta: onDelta) }
        actionTasks[key] = call
        defer {
            actionTasks.removeValue(forKey: key)
            stopRequested.remove(key)
        }
        do {
            let result = try await withTaskCancellationHandler {
                try await call.value
            } onCancel: {
                call.cancel()
            }
            let accepted = accept(result, of: key, askedIn: folder)
            if accepted != nil, intake == nil, let folder, let subject = subject(of: key) {
                AssistantAssumptions.shared.keep(assumed, for: subject, in: folder, outdated: .work(operation.title))
            }
            return accepted
        } catch is CancellationError {
            markStopped(key)
            return nil
        } catch {
            recordFailure(error, of: key)
            return nil
        }
    }

    /// The report or the feature folder a work is about, from its key ("explore:<slug>", "bug:<id>", "resolve:<object id>"). A quick
    /// feature lists its assumptions in its own overview, and a suggestion for the basket is about no one of them.
    private func subject(of key: String) -> URL? {
        let parts = key.split(separator: ":").map(String.init)
        guard let work = parts.first, !["intake", "basket"].contains(work) else { return nil }
        if let bug = store.bugs.first(where: { parts.contains($0.key) }) { return bug.url }
        return (store.features.first { parts.contains($0.slug) } ?? store.active)?.folder
    }

    /// Makes a feature or a bug and files what its calls assumed under what was made.
    func filingAssumptions(_ make: () async -> IntakeOutcome?) async -> IntakeOutcome? {
        let assumed = AssumptionCollector()
        guard let outcome = await AssumptionCollector.$current.withValue(assumed, operation: { await make() }) else { return nil }
        if let root = store.root, let made = outcome.feature.flatMap(store.feature)?.folder ?? outcome.file {
            AssistantAssumptions.shared.keep(assumed, for: made, in: root, outdated: .none)
        }
        return outcome
    }

    private func makeRequest(_ key: String, as operation: AssistantOperation, prompt: String, schema: [String: Any]?,
                             options: AskOptions) -> CLICompletion.Request {
        let system = projectDiscovery ? Self.system + "\n\n" + Self.projectDiscoveryNote : Self.system
        var request = CLICompletion.Request(project: store.root, prompt: prompt, systemPrompt: system,
                                            jsonSchema: schema, readableFolder: options.readable ?? store.root)
        request.allowWeb = options.web
        request.effort = options.effort
        request.timeout = options.timeout
        // What the key adds to the operation's id says what the call is about.
        let id = operation.rawValue
        request.detail = key.hasPrefix(id + ":") ? String(key.dropFirst(id.count + 1)) : ""
        return request
    }

    private func showStarting(_ key: String, request: CLICompletion.Request, folder: URL?) {
        let model = request.model ?? AIAssistantPreferences.model(for: request.tool, project: request.project) ?? "default model"
        actions[key] = ActionState(key: key, title: Self.title(for: key),
                                   scope: folder?.path ?? "Selected text",
                                   assistant: "\(request.tool.displayName) · \(model)",
                                   output: folder.map { "Work · \($0.lastPathComponent)" } ?? "Work result",
                                   started: Date(), stage: "Starting")
    }

    /// The assistant call itself, whose partial answer and activity are shown on the action's card.
    private func assistantTask(_ key: String, as operation: AssistantOperation, request: CLICompletion.Request,
                               onDelta: (@Sendable (String) -> Void)?) -> Task<CLICompletion.Result, Error> {
        let showText = partialAnswerReport(key, onDelta: onDelta)
        let showActivity = activityReport(key)
        return Task {
            try await AIOperation<CLICompletion.Request, CLICompletion.Result>.ask(request, as: operation, onDelta: showText,
                                                                                   onActivity: showActivity)
        }
    }

    private func partialAnswerReport(_ key: String, onDelta: (@Sendable (String) -> Void)?) -> @Sendable (String) -> Void {
        { [weak self] text in
            onDelta?(text)
            Task { @MainActor in
                self?.updateRunningAction(key) { state in
                    state.partial += text
                    state.stage = "Writing answer"
                }
            }
        }
    }

    private func activityReport(_ key: String) -> @Sendable (CLICompletion.Activity) -> Void {
        { [weak self] activity in
            Task { @MainActor in
                self?.updateRunningAction(key) { $0.stage = Self.stage(for: activity) }
            }
        }
    }

    private func updateRunningAction(_ key: String, _ change: (inout ActionState) -> Void) {
        guard var state = actions[key], state.phase == .running else { return }
        change(&state)
        actions[key] = state
    }

    private static func stage(for activity: CLICompletion.Activity) -> String {
        switch activity {
        case .read: return "Reading project files"
        case .search: return "Searching project"
        case .run: return "Inspecting project"
        case .webSearch: return "Searching the web"
        case .webFetch: return "Reading a web source"
        case .thinking: return "Thinking"
        case .writing, .answerDelta: return "Writing answer"
        }
    }

    /// The answer of a finished call: nil when the person stopped it or another folder was opened meanwhile.
    private func accept(_ result: CLICompletion.Result, of key: String, askedIn folder: URL?) -> CLICompletion.Result? {
        if stopRequested.contains(key) {
            markStopped(key)
            return nil
        }
        guard store.root == folder else { return nil }
        result.record(in: project?.database)
        error = nil
        // Successful work is available in its document or result. Keep only failed and
        // stopped cards so their error or partial output remains readable in Tasks.
        actions.removeValue(forKey: key)
        return result
    }

    private func recordFailure(_ failure: Error, of key: String) {
        if stopRequested.contains(key) {
            markStopped(key)
            return
        }
        error = failure.localizedDescription
        if var state = actions[key] {
            state.phase = .failed
            state.stage = failure.localizedDescription
            actions[key] = state
        }
    }

    private func markStopped(_ key: String) {
        if var state = actions[key] {
            state.phase = .stopped
            state.stage = "Stopped · partial answer retained"
            actions[key] = state
        }
    }

    /// The card titles of the jobs, by the part of their key before the first colon.
    private static let jobTitles: [String: String] = [
        "explore": "Ask questions",
        "answer": "Process answers",
        "review": "Review feature",
        "research": "Research feature",
        "chat": "Discuss feature",
        "preview": "Generate HTML preview",
        "discuss": "Discuss bug",
        "validity": "Check bug validity",
        "decompose": "Plan implementation",
        "consolidate": "Consolidate requirements",
        "resolveopts": "Resolve finding",
    ]

    private static func title(for key: String) -> String {
        let parts = key.split(separator: ":")
        if parts.first == "action", parts.count > 1 {
            return FeatureAction(rawValue: String(parts[1]))?.title ?? "Selected text"
        }
        guard let job = parts.first.map(String.init) else { return "AI action" }
        if job == "intake", parts.count > 1, let made = IntakeKind.allCases.first(where: { $0.call?.rawValue == "intake:" + parts[1] }) {
            return made.title
        }
        return jobTitles[job] ?? job.capitalized
    }

    /// A structured answer (the JSON object), or nil when it failed (see `error`).
    func structured(_ key: String, as operation: AssistantOperation, for task: UsageTask?, prompt: String, schema: [String: Any],
                    options: AskOptions = AskOptions()) async -> [String: Any]? {
        guard let result = await run(key, as: operation, for: task, prompt: prompt, schema: schema, options: options) else { return nil }
        return Self.answer(result)
    }

    /// Files the call that made a feature or a bug under what it made: the call was made before that had a name.
    func file(_ result: CLICompletion.Result, under task: UsageTask) {
        guard let key = result.usageKey else { return }
        AssistantUsage.ledger.assign(key: key, to: task)
    }

    /// The structured answer; what the call assumed because nobody answered its question joins the answer's own list of assumptions.
    static func answer(_ result: CLICompletion.Result) -> [String: Any]? {
        var object = result.structured as? [String: Any]
        if let own = object?["assumptions"] as? [String] { object?["assumptions"] = own + result.assumptions.filter { !own.contains($0) } }
        return object
    }
}
