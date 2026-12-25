import AppKit
import MarkViewCore

/// Everything a window does with code and the project's X-Ray: the margin notes of the code viewer (Explain, ratings, freshness,
/// filters), go to definition and find usages, the AI answers about selected code and selected text, the X-Ray tabs (the project's, a
/// folder's, a pull request's) with their store, and the requests an X-Ray page sends. It owns that state and its background work
/// (`AR-14` step 11, `AR-19`); `WorkspaceManager` holds one and no longer holds any X-Ray state or dispatches X-Ray requests.
@MainActor
final class CodeAndXRayCoordinator: ObservableObject {
    /// The project's X-Ray (scope "") and the pull-request X-Ray (`XRayScope.pullRequest`).
    let architecture = ArchitectureStore()
    /// AI margin notes for code files (code viewer → Explain).
    let codeExplain = CodeExplainStore()
    /// Go to definition / find usages, jump history and AI answers about selected code.
    let codeNav = CodeNavigationStore()
    /// The Development view of the open project: one state and one session for all its X-Ray tabs, in memory only.
    private(set) lazy var development = DevelopmentSession(project: project, drawnPaths: { [weak self] in
        Set(self?.architecture.snapshot?.views.flatMap { $0.nodes.compactMap(\.path) } ?? [])
    }, organismCoverage: { [weak self] in
        guard let self else { return nil }
        let organisms = [self.architecture.organism] + self.folderXRays.values.map(\.organism)
        return organisms.first { $0.state.model != nil }?.state.includeTestsAndDocs
    }, onStructureChanged: { [weak self] in
        guard let self, let root = self.project.root, !self.architecture.isBusy, self.architecture.snapshot != nil else { return }
        self.architecture.scan(root: root, db: self.project.database)
    })
    /// The one-off filter of this window (typed into an X-Ray or notes filter box); other windows have their own.
    private(set) var temporaryFilter: ImportanceRater.Filter?


    /// What an AI action on selected text is doing, shown in the bar over the editor.
    struct SelectionActionState: Identifiable {
        enum Phase { case running, completed, stopped, failed }
        let id: UUID
        let title: String
        let scope: String
        let assistant: String
        let started: Date
        var stage: String = "Starting"
        var partial: String = ""
        var phase: Phase = .running
    }
    @Published private(set) var selectionActions: [UUID: SelectionActionState] = [:]

    let project: any ProjectProviding
    private(set) weak var host: (any CodeXRayHost)?
    /// What tells the person that a fix could not be sent to the pull request (`AR-22`).
    let prompts: any UserPrompts
    /// Folder X-Rays by folder path (relative to the project root). The project's own X-Ray is `architecture` (scope "").
    var folderXRays: [String: ArchitectureStore] = [:]
    /// The coordinator's own one-off background work (`AR-19`): cancelled when the folder switches or the window closes.
    let tasks = TaskBag()
    private var selectionTasks: [UUID: Task<CLICompletion.Result, Error>] = [:]
    private var stoppedSelectionActions: Set<UUID> = []

    init(project: any ProjectProviding, host: any CodeXRayHost, prompts: any UserPrompts) {
        self.project = project
        self.host = host
        self.prompts = prompts
    }

    /// A folder opens or closes: the stores start over and the work started for the old project stops.
    func reset() {
        tasks.cancelAll()
        development.reset()
        architecture.reset()
        // The folders' X-Rays go with the project, and so does what each of them was still doing.
        folderXRays.values.forEach { $0.reset() }
        folderXRays = [:]
        codeNav.reset()
        codeExplain.reset()
    }

    /// The window closes: the work of the coordinator ends with it, the AI actions on selected text included.
    func close() {
        reset()
        selectionTasks.values.forEach { $0.cancel() }
        selectionTasks.removeAll()
    }

    // MARK: - Selection actions

    func stopSelectionAction(_ id: UUID) {
        stoppedSelectionActions.insert(id)
        selectionTasks[id]?.cancel()
        if var state = selectionActions[id] {
            state.stage = "Stopping…"
            selectionActions[id] = state
        }
    }

    func dismissSelectionAction(_ id: UUID) { selectionActions.removeValue(forKey: id) }

    /// Handle selection actions: translate or explain selected text via the selected AI CLI.
    /// Result is shown in a popup — see `DocumentTranslator` for the whole-document
    /// path, which produces a translated copy in a new tab instead.
    func handleSelectionAction(action: String, text: String, completion: @escaping (String, String) -> Void) async {
        let (systemPrompt, title) = Self.selectionPrompt(for: action)
        var request = CLICompletion.Request(project: project.aiProject, prompt: text, systemPrompt: systemPrompt)
        request.timeout = 120
        let id = beginSelectionAction(title: title, request: request)
        let task = startSelectionTask(id, request: request)
        defer {
            selectionTasks.removeValue(forKey: id)
            stoppedSelectionActions.remove(id)
        }
        do {
            let result = try await task.value
            if stoppedSelectionActions.contains(id) {
                completion(title, stoppedSelectionText(id))
                return
            }
            result.record(in: project.database)
            finishSelectionAction(id, phase: .completed, stage: "Completed")
            completion(title, result.text)
        } catch {
            if error is CancellationError || stoppedSelectionActions.contains(id) {
                completion(title, stoppedSelectionText(id))
                return
            }
            finishSelectionAction(id, phase: .failed, stage: error.localizedDescription)
            completion(title, "Error: \(error.localizedDescription)")
        }
    }

    private static func selectionPrompt(for action: String) -> (system: String, title: String) {
        switch action {
        case "translate_ru":
            return ("You are a professional translator. Translate the user's text to Russian word-for-word. Do NOT summarize, do NOT shorten, do NOT skip anything. Translate every single sentence. Return ONLY the translated text in markdown format.", "Translation to Russian")
        case "translate_en":
            return ("You are a professional translator. Translate the user's text to English word-for-word. Do NOT summarize, do NOT shorten, do NOT skip anything. Translate every single sentence. Return ONLY the translated text in markdown format.", "Translation to English")
        case "explain":
            return ("You are a knowledgeable assistant. Explain the following text clearly and concisely. Use markdown formatting. If it contains technical terms, define them. If it contains code, explain what it does.", "Explanation")
        default:
            return ("Process the following text.", "Result")
        }
    }

    /// Show the bar of a new selection action and return its id.
    private func beginSelectionAction(title: String, request: CLICompletion.Request) -> UUID {
        let id = UUID()
        let scope = host?.activeTabURL.map { project.relativePath(of: $0) } ?? "Selected text"
        let assistant = AIAssistantPreferences.summary(tool: request.tool,
            model: request.model ?? AIAssistantPreferences.model(for: request.tool, project: request.project) ?? "")
        selectionActions[id] = SelectionActionState(id: id, title: title,
            scope: "\(scope) · selected text", assistant: assistant, started: Date())
        return id
    }

    /// Ask for the answer in a task that `stopSelectionAction` and `close` can cancel.
    private func startSelectionTask(_ id: UUID, request: CLICompletion.Request) -> Task<CLICompletion.Result, Error> {
        let task = Task { [weak self] in
            try await AIOperation<CLICompletion.Request, CLICompletion.Result>.ask(request, name: "selection-action", onDelta: { [weak self] delta in
                Task { @MainActor in self?.appendSelectionAnswer(delta, to: id) }
            }, onActivity: { [weak self] activity in
                Task { @MainActor in self?.showSelectionActivity(activity, of: id) }
            })
        }
        selectionTasks[id] = task
        return task
    }

    private func appendSelectionAnswer(_ delta: String, to id: UUID) {
        guard var state = selectionActions[id], state.phase == .running else { return }
        state.partial += delta
        state.stage = "Writing answer"
        selectionActions[id] = state
    }

    private func showSelectionActivity(_ activity: CLICompletion.Activity, of id: UUID) {
        guard var state = selectionActions[id], state.phase == .running else { return }
        state.stage = Self.selectionStage(for: activity)
        selectionActions[id] = state
    }

    private static func selectionStage(for activity: CLICompletion.Activity) -> String {
        switch activity {
        case .thinking: return "Thinking"
        case .writing, .answerDelta: return "Writing answer"
        case .read, .search, .run: return "Reading project context"
        case .webSearch, .webFetch: return "Reading web context"
        }
    }

    /// Close the bar of a stopped action and give back what was written before it stopped.
    private func stoppedSelectionText(_ id: UUID) -> String {
        finishSelectionAction(id, phase: .stopped, stage: "Stopped · partial answer retained")
        return selectionActions[id]?.partial ?? "Stopped"
    }

    private func finishSelectionAction(_ id: UUID, phase: SelectionActionState.Phase, stage: String) {
        guard var state = selectionActions[id] else { return }
        state.phase = phase
        state.stage = stage
        selectionActions[id] = state
    }

    // MARK: - AI filters

    /// AI filters available to the code viewer: Importance and the user's own.
    var aiFilters: [ImportanceRater.Filter] { ImportanceRater.allFilters(temporary: temporaryFilter) }

    /// Create or delete a user filter (from the Architecture tab or the code viewer).
    func createFilter(name: String, criterion: String) {
        ImportanceRater.addFilter(name: name, criterion: criterion)
        allXRayStores.forEach { $0.filters.filtersChanged() }
        codeExplain.filtersChanged()
    }

    /// The one-off AI filter from a filter box (X-Ray or notes); empty clears it.
    func setTemporaryFilter(_ criterion: String) {
        let previous = temporaryFilter
        temporaryFilter = ImportanceRater.temporaryFilter(for: criterion)
        allXRayStores.forEach { $0.filters.temporaryFilter = temporaryFilter }
        if let previous {
            architecture.filters.forgetRatings(filterId: previous.id, db: project.database)
            folderXRays.values.forEach { $0.filters.forgetRatings(filterId: previous.id, db: nil) }
        }
        allXRayStores.forEach { $0.filters.filtersChanged() }
        codeExplain.filtersChanged()
    }

    func deleteFilter(id: String) {
        if ImportanceRater.isTemporary(id) {
            if temporaryFilter?.id == id { setTemporaryFilter("") }
            return
        }
        ImportanceRater.removeFilter(id: id)
        architecture.filters.forgetRatings(filterId: id, db: project.database)
        codeExplain.filtersChanged()
    }
}
