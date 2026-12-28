import Combine
import Foundation
import WebKit
#if canImport(MarkViewCore)
import MarkViewCore
#endif

@MainActor
protocol StudioWindowServices: AnyObject, Sendable {
    func studioEditorBuffers(root: URL) -> [String: String]
    func studioRecordUsage(_ input: Int, _ output: Int, _ cost: Double)
    func studioOpenFile(_ url: URL)
    func studioFeatureStore() -> FeatureStore?
    func studioDidExportFeature(_ slug: String)
    /// The GitHub repository the window pushes to, while the GitHub integration is on and signed in (DEC-018); nil otherwise.
    func studioPushRepository() -> GitHubRepo?
    /// UI Studio moved a branch of the repository: the Git panel looks again.
    func studioDidChangeBranches()
}

extension StudioWindowServices {
    func studioEditorBuffers(root: URL) -> [String: String] { [:] }
    func studioRecordUsage(_ input: Int, _ output: Int, _ cost: Double) {}
    func studioOpenFile(_ url: URL) {}
    func studioFeatureStore() -> FeatureStore? { nil }
    func studioDidExportFeature(_ slug: String) {}
    func studioPushRepository() -> GitHubRepo? { nil }
    func studioDidChangeBranches() {}
}

/// One UI Studio session (feature "MarkView UI Studio"): the project's real web interface running from its development
/// server in a managed browser, its requests answered by the simulated environment, with element selection, questions and
/// source changes by the project assistant, reproducible scenarios and revision-linked captures.
@MainActor
final class StudioSession: NSObject, ObservableObject, Identifiable {
    let id = UUID()
    let token = UUID().uuidString
    let root: URL
    let webView: WKWebView
    let preparation = StudioPreparationQueue(limits: StudioSession.preparationLimits)
    /// The application's map (REQ-014): its API surface, prepared in the background once per application.
    private(set) lazy var mapping = StudioEnvironmentMapper(routeScanner: { [weak self] in
        await self?.requestPath.routeHandlers() ?? []
    })
    /// What the session did and saw, redacted (REQ-011): the log drawer and `.dde/studio/session.log`.
    let sessionLog: StudioLog

    /// The bounds of rule preparation for new sessions (overridable for tests outside the app).
    static var preparationLimits = StudioPreparationLimits()
    /// Bound the wait for a requested screen while its simulated dependencies are being prepared.
    static var expectedStateTimeout: TimeInterval = 45

    @Published var targets: [WebAppTarget] = []
    @Published var target: WebAppTarget?
    @Published var state: StudioSessionState = .analyzing
    @Published var stateDetail = ""
    @Published var appURL: URL?
    @Published var ownsServer = false
    @Published var serverLog = ""
    @Published var removedEnvironment: [String] = []
    /// The environment the session's server was last started with: what its output asks for runs in the same one.
    var launchEnvironment: [String: String]?
    /// The server is being started: one that ends now is the start's to read and follow, not a failure to show.
    var serverComingUp = false
    @Published var disclosures: [String] = []
    @Published var limitations: [String] = []
    @Published var spec: StudioEnvironmentSpec
    @Published var savedScenarios: [StudioScenario] = []
    /// The application's screens and what is prepared for each (REQ-021).
    @Published var screenBook = StudioScreenBook()
    /// The screens being prepared ahead by the assistant, and the sources' current hashes (staleness).
    @Published var preparingScreens: Set<String> = []
    @Published var screenWork: ScreenWork?
    @Published var screenHashes: [String: String] = [:]
    var screenTask: Task<Void, Never>?
    /// The one-time review of the environment (DEC-015): the task waiting to run it, and whether this open already tried.
    var reviewTask: Task<Void, Never>?
    var environmentReviewTried = false
    /// Why the last restoration did not end on the scenario's page; nil when it did. A page that is somewhere else is not "ready".
    var restoreProblem: String?
    /// The databases the server opens itself (DEC-016), as the env files name them. Their addresses hold passwords: memory only.
    var databaseConnections: [StudioDatabaseConnection] = []
    /// What came of the test database at this start of the server; nil when the application has no database of its own.
    @Published var databaseState: StudioDatabaseState?
    /// The variables the server was started with, the database ones pointing at the test database: the project's own commands
    /// (its migrations) run with the same. Memory only.
    var databaseEnvironment: [String: String] = [:]
    /// The assistant's filling of the test database: the task waiting to run it, and whether this open already tried.
    var databaseSeedTask: Task<Void, Never>?
    var databaseSeedTried = false
    /// Builds the test database anew at the next start of the server.
    var rebuildsDatabase = false
    @Published var scenario: StudioScenario {
        didSet {
            if !changeFlow.tryingScenario { rememberActiveScenario() }
            if let undo = repair.repairUndo, undo.scenarioID != scenario.id { repair.repairUndo = nil }
        }
    }
    /// The scenario id last written to the project's session data (BUG-087).
    private var rememberedScenarioID: String?

    private func rememberActiveScenario() {
        guard scenario.id != rememberedScenarioID else { return }
        rememberedScenarioID = scenario.id
        let root = root, id = scenario.id
        io.async { StudioStore.saveActiveScenarioID(id, root: root) }
    }
    /// Service addresses of the development server (REQ-007): simulated through the gateway, or real.
    @Published var serverConnections: [StudioServerConnection] = []
    /// Secret variables the server reads; each gets a test value unless kept real.
    @Published var serverSecrets: [String] = []
    /// What is not simulated on the server side, and why.
    @Published var serverNotes: [String] = []
    @Published var zoom: Double? = nil
    @Published var notice: String? {
        didSet { if let notice, notice != oldValue { sessionLog.add(.notice, problem: StudioLogFormat.looksLikeError(notice), notice) } }
    }
    /// The images in the request box, waiting to be sent with the next request (REQ-005); the box edits them through a binding.
    @Published var attachments = ImageAttachmentList()

    @Published var events: [EventRecord] = []
    @Published var dependencies: [StudioDependency] = []
    @Published var buildError: String?
    /// The last capture of working code, shown as stale while a change does not build (EDIT-08, AC-15).
    @Published var stalePreview: StudioCapture?
    @Published var recordedSteps: [StudioStep] = []
    @Published var route = "/"
    @Published var rejectedMessages = 0
    weak var windowServices: (any StudioWindowServices)?

    var simulator: StudioSimulator
    var server: StudioDevServer?
    var failedInstallFolder: URL?
    var ruleListID: String?
    /// Whether the connection policy is in force: without it nothing is blocked and no SDK needs a stand-in.
    var policyInstalled = false
    var appOrigin: StudioBridge.Origin?
    /// Main-frame page loads committed so far: tells a replay step that loaded another page from one that failed.
    var pageCommits = 0
    /// The real time at which the scenario's test clock shows its test time: set by every restore, shared by the page and the
    /// development server, so the clock runs on across page loads (DEC-006).
    var clockAnchor = Date()
    /// The listeners the simulated connections point at, by variable (REQ-007).
    var gateway: StudioGateway?
    var gatewayPorts: [String: UInt16] = [:]
    /// The gateway's WebSocket and event-stream events, read in order.
    var gatewayStreams: Task<Void, Never>?
    /// Hashes of the project's secret values (from its env files), to redact them from requests; never the values.
    var secretHashes: [String: String] = [:] {
        didSet { sessionLog.secretHashes = secretHashes }
    }
    /// The clock file the server's Node processes follow (DEC-006), in a folder of this session.
    var clockFile: URL?
    /// Whether the server MarkView started was given the clock file (not a webpack server).
    var serverFollowsClock = false
    /// Preparations ahead of a page by route (BUG-074): started while the server starts, awaited before the page loads.
    var aheadTasks: [String: Task<Void, Never>] = [:]
    /// Routes prepared ahead in this session, whatever came of it, so a failure is not asked again on every Reset.
    var aheadTried: Set<String> = []
    /// The server was just started and has not compiled a page yet, so the next load may take minutes (BUG-076).
    var firstLoadAfterStart = false
    /// A restore is preparing, loading or replaying the page: its own end decides the state (BUG-076).
    var restoringPage = false
    /// The development server's output as whole lines for the log.
    var serverLines = StudioLogLines()
    /// The address of the main frame's provisional navigation, for the "from" of a server redirect.
    var navigationURL: URL?
    /// The navigation of the session's last own load: only its end, or a failure that is not another navigation's cancellation,
    /// ends the wait for the page.
    var loadNavigation: WKNavigation?
    /// Navigations that leave the application and are answered by the session (REQ-010).
    var simulatedNavigation = StudioSimulatedNavigation()

    /// The Node preload that gives the server the scenario's clock, time zone and locale (DEC-006).
    static var nodePreloadURL = Bundle.main.url(forResource: "markview-ui-studio-node", withExtension: "cjs", subdirectory: "Editor/js")
    /// The globals an Electron renderer's preload exposes, simulated as the preload bridge (REQ-016).
    var electronGlobals: [String] = []
    var startTask: Task<Void, Never>?
    var loadWaiters: [CheckedContinuation<Bool, Never>] = []
    private let handler = StudioMessageHandler()
    let redactor: StudioRedactor
    let io = DispatchQueue(label: "markview.ui-studio.io")
    var closed = false
    /// The folder with the page runtime's parts (`StudioRuntime.parts`), from the editor bundle (overridable for tests outside the app).
    static var runtimeFolder = Bundle.main.url(forResource: StudioRuntime.parts[0], withExtension: nil, subdirectory: "Editor/js")?.deletingLastPathComponent()
    static var runtimeSource: String? { runtimeFolder.flatMap(StudioRuntime.source(in:)) }

    init(root: URL) {
        self.root = root.standardizedFileURL
        let loaded = StudioStore.loadEnvironment(root) ?? StudioEnvironmentSpec()
        spec = loaded
        redactor = StudioRedactor(fields: loaded.confidentialFields)
        sessionLog = StudioLog(root: self.root, redactor: redactor, queue: io)
        var base = StudioScenario(id: "builtin-populated", name: "Populated", kind: .populated)
        base.role = .tester(role: loaded.testUserRole)
        // The simulated sign-in answers with an account the test database has (DEC-016).
        if let user = loaded.database?.users?.first { base.role.user = user }
        let builtin = StudioScenarioCompatibility.presets(spec: loaded, base: base)
        var first = builtin[0]
        // Open on the scenario the last session ended on, so the data the person asked for is still there (BUG-087). One that was
        // deleted, or whose contracts changed since (it needs an update), is not opened silently: the built-in one is, with a notice.
        var needsUpdate: String?
        if let id = StudioStore.loadActiveScenarioID(self.root), id != first.id,
           let remembered = (builtin + StudioStore.loadScenarios(self.root)).first(where: { $0.id == id }) {
            if remembered.id.hasPrefix("builtin-") || StudioScenarioCompatibility.problems(remembered, spec: loaded).isEmpty {
                first = remembered
            } else {
                needsUpdate = remembered.name
            }
        }
        rememberedScenarioID = first.id
        scenario = first
        simulator = StudioSimulator(spec: loaded, scenario: first)

        let configuration = WebHost.makeConfiguration(
            dataStore: .nonPersistent,
            content: .init(handlers: [.reply(StudioBridge.handlerName, handler)]),
            permissions: .init(popups: true),
            applicationName: "Version/17.0 Safari/605.1.15 MarkViewUIStudio")
        webView = WebHost.makeWebView(frame: CGRect(x: 0, y: 0, width: first.viewport.width, height: first.viewport.height),
                                      configuration: configuration)
        super.init()
        preparation.recordEvents.sink { [weak self] record in self?.logPreparation(record) }.store(in: &partChanges)
        wireMapping()
        handler.session = self
        webView.navigationDelegate = self
        webView.uiDelegate = self
        webView.allowsBackForwardNavigationGestures = false
        webView.allowsMagnification = false
        applyTheme()

        savedScenarios = StudioStore.loadScenarios(root)
        rebuildDependencies()
        Self.registerTermination()
        if let needsUpdate { notice = "The scenario \(needsUpdate) needs an update, so UI Studio opened on Populated. Update it in the Scenario menu." }
    }

    // MARK: - Parts that own their state (AR-16)

    // The session is the one object the views observe; each part below owns the state of one responsibility and is created when it is first
    // used. What the views, the tests and the other parts read from the session is forwarded in UIStudioSession+Parts.swift.

    private var partChanges: Set<AnyCancellable> = []

    /// A part's changes are the session's changes: the views observe the session only.
    private func adopt<Part: ObservableObject>(_ part: Part) -> Part where Part.ObjectWillChangePublisher == ObservableObjectPublisher {
        part.objectWillChange.sink { [weak self] in self?.objectWillChange.send() }.store(in: &partChanges)
        return part
    }

    /// The work in progress: the busy banner, and the turn the assistant is answering.
    private(set) lazy var workStore = adopt(StudioWork(session: self))

    /// The operations of the session and the conversation the assistant remembers.
    private(set) lazy var historyStore = adopt(StudioHistory(session: self))

    /// The request box: a request answered, checked and recorded, and the undo of what it did.
    private(set) lazy var changeFlow = adopt(StudioChangeFlow(session: self))

    /// The pull request the changes are collected in, built beside the working tree.
    private(set) lazy var handoff = adopt(StudioHandoff(session: self))

    /// The pictures of the preview and the comparison of two of them.
    private(set) lazy var captureStore = adopt(StudioCaptures(session: self))

    /// The feature packages exported from the session.
    private(set) lazy var packageStore = adopt(StudioPackages(session: self))

    /// The requests of the page and of the server, the simulated connections, and the rules that arrive late.
    private(set) lazy var requestPath = adopt(StudioRequestPath(session: self))

    /// Problems and repair: what came of this open's repairs, the last fix for Undo, and the sign-in page the application sent the page to.
    private(set) lazy var repair = adopt(StudioRepair(session: self))

    /// The mode, and the element picked in the page.
    private(set) lazy var elementPicker = adopt(StudioElementPicker(session: self))

    /// The page's cookies and storage kept for later restores.
    private(set) lazy var keptData = adopt(StudioKeptData(session: self))

    /// A refresh of the server's visible output is already scheduled (BUG-082).
    var serverLogRefreshPending = false

    /// The dependencies the page reported, by id.
    var observed: [String: StudioDependency] = [:]
}
