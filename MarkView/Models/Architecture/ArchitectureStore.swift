import Foundation
#if canImport(MarkViewCore)
import MarkViewCore
#endif

/// State behind the Architecture tab: the persisted snapshot (Modules, Deployment,
/// Docs views and documentation coverage), progress of scans and AI passes, and the
/// pull-request overlay.
///
/// The work is split into extensions by responsibility (`ArchitectureStore+*.swift`): scan, persistence, assistant calls,
/// the Analyze stages, code analysis and traces, the automatic pipeline, contents, explanations, the page payload and the Book.
@MainActor
final class ArchitectureStore: ObservableObject {
    /// Language for rating reasons; nil keeps the model's default (document language).
    /// Labels on the X-Ray diagram (names of subsystems, components, folders, deployment
    /// nodes) follow the language of the files they name — English for code and English
    /// material, Russian for Russian notes; every text — purposes, summaries, the system
    /// description, reasons — is in the AI language chosen in the toolbar.
    static var graphLanguage: String { "labels:source|text:" + ActionOutputLanguage.current }
    static var reasonLanguage: String? {
        ActionOutputLanguage.current == ActionOutputLanguage.documentLanguage ? nil : ActionOutputLanguage.current
    }
    static var graphLanguageLine: String {
        let text = ActionOutputLanguage.current == ActionOutputLanguage.documentLanguage
            ? "the language the project's documents and code comments mostly use"
            : ActionOutputLanguage.current
        return "Names and titles (the short labels drawn on the diagram) are in the language of the files they name: "
            + "use the \"name in\" language given for each item; name a subsystem in the language most of its items "
            + "use; English where none is given. Write every purpose, summary, description and reason in "
            + "\(text). Keep code identifiers, file paths and the fixed enum values of the JSON schema exactly as specified."
    }

    /// The Pull request X-Ray: its changes, the loaded change, its review and chat.
    private(set) lazy var review = ChangeReviewStore(host: self)
    /// The importance rating, the person's filters, the search and "I need to understand" answers.
    private(set) lazy var filters = XRayFilterStore(host: self)
    private(set) lazy var processes = ProcessGraphStore(host: self)
    let living = LivingMapStore()
    /// The applications, services and links of the project, as last read.
    @Published var systemRecord: SystemMapRecord?
    var sourceIndex: SourceIndexSnapshot?
    /// The entry points of `sourceIndex` and what each reaches, read from the code.
    /// Every entry point of `sourceIndex` with its path; nil while they are being read.
    var entryScenarios: [EntryScenario]? = []
    /// What `entryScenarios` were read from.
    var scenarioSource: ScenarioSource?
    /// The stage that goes on while the ones after it run; they do not complete it.
    var stageAlongside: String?
    @Published var snapshot: ArchitectureSnapshot?
    @Published var status: String?
    @Published var error: String?
    /// Bumped on every change the web view must re-render.
    @Published var revision = 0
    /// Live progress of the AI analysis. Sent to the web view on its own (throttled),
    /// so the large snapshot payload is not re-sent for every file the assistant reads.
    @Published var progress: AnalysisProgress?
    /// The work this store starts (`AR-19`), one key per kind: "open" (the stored snapshot, then a scan), "scan", "analysis" (every AI
    /// pass that holds the run flag), "refresh" (the wait of the automatic refresh), "outline" (the local file outlines), and per item
    /// "outline:<path>", "edge:<key>" with its "edge-refresh:<key>", "describe:<node>". A new start of a key replaces the work of the
    /// old one, `cancelAnalysis` ends the "analysis" key, and `reset` (a project switch, the window's close) ends them all, so nothing
    /// is committed after it.
    let tasks = TaskBag()
    /// The lease on `busy`, `progress` and the run's own state: `beginRun` gives it out, `endRun` of a run that no longer holds it does
    /// nothing. A run cancelled by `reset` finishes after the flags were cleared, and the run that replaced it may own them by then.
    var runToken = 0

    /// A change re-renders the web view: the status line is part of the payload.
    @Published var automaticState: AutomaticState = .idle {
        didSet { if oldValue != automaticState { revision += 1 } }
    }
    /// Timestamps behind the automatic refresh; `AutoAnalysisScheduler` decides, this store acts.
    var scheduler = AutoAnalysisScheduler()
    /// Where the automatic analysis runs, set by `startAutomaticCodeAnalysis`; nil until then,
    /// so file changes of a project it never started for are ignored.
    var automaticContext: (root: URL, db: SemanticDatabase?)?
    /// Reports changes below the project root (the file tree only sees its top level);
    /// started with `automaticContext`, stopped by `reset`.
    var changeWatcher: ProjectChangeWatcher?
    /// A folder's own X-Ray is kept here (JSON) instead of the project database, and its
    /// AI answers are cached in `cacheDirectory` — both inside the project's `.dde`, so
    /// nothing is written into the folder itself.
    var persistenceFile: URL?
    var cacheDirectory: URL?
    /// Root folder of this X-Ray (the project or one of its folders), for the web view.
    var rootPath: String?
    /// The project a folder X-Ray belongs to; its assistant choice answers (BUG-021).
    var projectRoot: URL?
    /// The project whose assistant, model and X-Ray model this X-Ray uses.
    var project: URL? { projectRoot ?? rootPath.map { URL(fileURLWithPath: $0, isDirectory: true) } }
    /// Answer characters per parallel AI call, summed into `progress.answerChars`.
    var answerByCall: [Int: Int] = [:]
    /// What a stage of Analyze shows unsaved (`update(save: false)`); the run saves it when it ends, also after a Stop or a failure.
    var showsUnsaved = false
    /// The Book's counts while it is annotated (`annotateBook`). In Analyze the Book runs beside the naming, whose counts
    /// `progress` shows meanwhile, so the Book's reach `progress` only in its own step, or at once in "Describe remaining chapters".
    var bookProgress: (done: Int, total: Int, scope: String?, current: String?)?

    var busy = false
    /// Signature of the deployment config files in the latest scan.
    var pendingDeploymentSignature: String?
    /// Run the AI analysis once the scan started by `open` finishes, if never analysed.
    /// Node ids with an on-demand description in flight.
    var describing: Set<String> = []
    /// What each file is made of (`XRayContent`), by project-relative path; drawn under
    /// the file boxes of the Logical view.
    var outlines: [String: XRayContent.Outline] = [:]
    /// Files the assistant is outlining right now.
    var outlining: Set<String> = []
    /// The save in flight: snapshots reach the database in the order they were committed.
    var databaseSave: Task<Void, Never>?
    /// The AI's explanations of links, by "view|source|target".
    var edgeNotes: [String: EdgeNote] = [:]

    /// A new workspace, or the window's close: everything this store and its parts started stops and nothing of it is committed
    /// after this. A scan or analysis of the old workspace must neither commit nor clear the flags of the next run (R11): its work is
    /// cancelled and the run lease moves past its cleanup.
    func reset() {
        tasks.cancelAll()
        runToken += 1
        busy = false
        progress = nil
        review.reset()
        answerByCall = [:]
        showsUnsaved = false
        bookProgress = nil
        scheduler = AutoAnalysisScheduler()
        automaticContext = nil
        changeWatcher?.stop()
        changeWatcher = nil
        automaticState = .idle
        filters.reset()
        processes.reset()
        systemRecord = nil
        living.reset()
        rootPath = nil
        sourceIndex = nil
        entryScenarios = []
        scenarioSource = nil
        stageAlongside = nil
        snapshot = nil
        outlines = [:]
        outlining = []
        describing = []
        edgeNotes = [:]
        status = nil
        error = nil
        revision += 1
    }

    // MARK: - Load and scan

    /// Show the stored architecture right away, then rescan in the background so
    /// the view catches up with code changed since. The scan is cheap (no AI);
    /// AI descriptions are kept and only changed modules are re-described later.
    func open(root: URL, db: SemanticDatabase?) {
        rootPath = root.standardizedFileURL.path
        tasks.store(Task {
            // The scan keeps the AI descriptions of the stored snapshot, so it starts once that is loaded.
            await loadStoredSnapshot(db: db, root: root)
            guard !Task.isCancelled, rootPath == root.standardizedFileURL.path else { return }
            scan(root: root, db: db)
            review.refreshPRSources(root: root)
        }, for: "open")
    }

    /// Window restoration displays the previous view without starting new AI work.
    func restoreCached(root: URL, db: SemanticDatabase?) {
        rootPath = root.standardizedFileURL.path
        tasks.store(Task {
            await loadStoredSnapshot(db: db, root: root)
            guard !Task.isCancelled, rootPath == root.standardizedFileURL.path else { return }
            // Local cached/declaration outlines restore drill-down without starting AI.
            outlineContents(root: root)
        }, for: "open")
    }

    /// The saved architecture, when nothing is loaded yet. The database is read on its own actor, so a slow read
    /// never holds the main thread; a snapshot that arrived meanwhile (or another project) wins.
    private func loadStoredSnapshot(db: SemanticDatabase?, root: URL) async {
        guard snapshot == nil else { return }
        let stored = await storedSnapshot(db: db)
        guard !Task.isCancelled, snapshot == nil, rootPath == root.standardizedFileURL.path, let found = stored else { return }
        let indexed = await Task.detached { try? SourceCodeIndex.stored(root: root, scope: "xray") }.value
        guard !Task.isCancelled, snapshot == nil, rootPath == root.standardizedFileURL.path else { return }
        let current = indexed.flatMap { found.logicalSignature == "source-index:" + $0.id ? $0 : nil }
        if let current {
            sourceIndex = current
            entryScenarios = nil
        }
        snapshot = found
        if !(found.processGraphs ?? []).isEmpty { review.recomputeWorkflowImpact(root: root) }
        revision += 1
        // Following the entry points takes seconds on a large project, so the views do not wait for it.
        guard let current else { return }
        let source = await ScenarioSource.read(current, root: root)
        let scenarios = await Self.scenarios(of: current, from: source, root: root)
        // A scan or another project may have replaced the index meanwhile.
        guard !Task.isCancelled, rootPath == root.standardizedFileURL.path, sourceIndex?.id == current.id else { return }
        entryScenarios = scenarios
        scenarioSource = source
        revision += 1
    }

    /// Take the run flag for a new scan or analysis; `endRun` with the returned token releases it.
    func beginRun() -> Int {
        busy = true
        error = nil
        runToken += 1
        return runToken
    }

    /// Release the run flag and progress, unless `reset` or a later run already owns them.
    func endRun(_ token: Int) {
        guard token == runToken else { return }
        busy = false
        progress = nil
        stageAlongside = nil
        answerByCall = [:]
        setStatus(nil)
        // A file change that arrived during the run waits for its end (`.waitForRun`).
        armAutomaticRefresh()
    }

    func setStatus(_ text: String?) {
        status = text
        revision += 1
    }
}

extension ArchitectureStore: ArchitectureHost {
    var isBusy: Bool { busy }

    func processView(_ view: String) async -> ArchView? {
        guard let snapshot else { return nil }
        let outlines = self.outlines, index = sourceIndex
        return try? await ProcessGraphSource.offMain {
            let detailed = XRayContent.addingOutlines(to: snapshot, outlines: outlines)
            return view == "code" ? CodeArchitecture.view(detailed, index: index) : detailed.view(view)
        }
    }

    func outline(for path: String) -> XRayContent.Outline? { outlines[path] }

    func bump() { revision += 1 }

    func show(_ next: ArchitectureSnapshot) { snapshot = next }

    func setError(_ message: String?) { error = message }

    func assistantCall(_ request: CLICompletion.Request, as operation: AssistantOperation, root: URL, db: SemanticDatabase?, call: Int,
                       fresh: Bool) async throws -> [String: Any] {
        try await xrayCall(request, as: operation, root: root, db: db, call: call, options: XRayCallOptions(fresh: fresh))
    }
}
