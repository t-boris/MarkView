import Combine
import WebKit
#if canImport(MarkViewCore)
import MarkViewCore
#endif

/// One embedded terminal: a login shell on a pseudo-terminal (PTY) that Swift owns,
/// drawn by xterm.js in its own web view (`Resources/Editor/terminal.html`).
///
/// The web view lives as long as the session, so switching tabs or panels never
/// loses the screen. Output is read on a background queue and sent to the page in
/// batches; keystrokes and size changes come back through the "terminal" handler.
@MainActor
final class TerminalSession: NSObject, ObservableObject, Identifiable, TerminalConnectionObserver {
    var connection: TerminalConnection? {
        didSet {
            guard oldValue !== connection else { return }
            oldValue?.observer = nil
            connection?.observer = self
            connectionEventsActive = false
        }
    }
    var connectionEventsActive = false
    var isRemote: Bool { connection != nil }
    @Published var remoteConnectionState: RemoteConnectionState?
    let id = UUID()
    let directory: URL
    /// Typed into the shell once it is up (e.g. "claude --model sonnet"), or nil.
    private(set) var startupCommand: String?
    /// The model the assistant was started with (nil: the CLI's own default, or not an assistant).
    /// The tab title shows it, and the AI panel compares it with the toolbar's choice.
    private(set) var model: String?
    /// The model the assistant's own log named last in this run (nil before the first reading). The
    /// first reading of an assistant started without a model is the CLI's default, not a switch.
    var observedModel: String?
    /// The model the Agents header asked this Claude Code session to switch to with `/model`. The
    /// session's log confirms it later; until then it tells an explicit pick from the model the
    /// session started with (see `AITerminalsController.liveModelReported`).
    var pendingModelPick: String?
    /// When this run began (created or started again). A model picked in MarkView after it restarts
    /// the assistant; one remembered from the running session (`/model`) does not.
    private(set) var launchedAt = Date()
    /// Typed instead of `startupCommand` on the first start only: continues the assistant's
    /// previous session after a relaunch (BUG-005). Restarts run `startupCommand`.
    var resumeCommand: String?
    /// A project operation executes this exact string as one argument to the login shell.
    /// It is never typed into an ordinary terminal tab.
    let operationCommand: String?
    let exitSubject = PassthroughSubject<Int32, Never>()
    var exitEvents: AnyPublisher<Int32, Never> { exitSubject.eraseToAnyPublisher() }
    /// A cockpit assignment must be interrupted if its terminal is closed or restarted.
    weak var closeObserver: (any TerminalCloseObserver)?
    /// Everything the process prints, as it arrives (e.g. to find a dev server's address).
    let outputSubject = PassthroughSubject<Data, Never>()
    var outputEvents: AnyPublisher<Data, Never> { outputSubject.eraseToAnyPublisher() }
    let launchFailureSubject = PassthroughSubject<String, Never>()
    var launchFailureEvents: AnyPublisher<String, Never> { launchFailureSubject.eraseToAnyPublisher() }
    /// What it runs; a shell for terminals opened in folders.
    @Published private(set) var profile: TerminalProfile
    /// Tab title in the AI panel ("Claude Code", "Codex 2").
    var title: String
    /// The window this terminal belongs to, for both AI-panel terminals and folder terminal tabs: files open in its editor and web
    /// addresses in its browser tab (links clicked here, and pages programs in it open: `TerminalBrowserBridge`). Nil, as for a project
    /// operation, keeps the default apps.
    private(set) weak var links: (any TerminalLinkTarget)?
    let openExternalURL: (URL) -> Void

    @Published var isRunning = false
    @Published var exitCode: Int32?

    private(set) lazy var webView: WKWebView = makeWebView()
    /// The page's messages (channel "terminal" of `bridge-contract.json`), checked, decoded and handed to `registerMessageHandlers`.
    let messages = TypedWebBridge(channel: "terminal")
    /// Dictation into this terminal. Owned by the session, so a recording survives switching
    /// tabs and panels (the microphone button is only a view of it).
    private(set) lazy var dictation = WhisperClient()
    /// A finished recording is being transcribed.
    @Published var transcribing = false
    var masterFD: Int32 = -1
    /// Everything typed or pasted goes through it: complete and in order even when the PTY is full.
    var input: PTYWriter?
    var childPID: pid_t = 0
    /// The terminal's shell process: agents started in it are its descendants.
    var shellPID: pid_t { childPID }
    /// The window whose browser tabs agents in this terminal drive (`AgentToolServer`).
    var browserWindowID: UUID?
    var operationStartedOnce = false
    var readSource: DispatchSourceRead?
    var exitSource: DispatchSourceProcess?
    var pageReady = false
    var pendingOutput = Data()
    var outputDropped = false
    var outputEvaluationsInFlight = 0
    var exitMarkerPending: Int32?
    var flushScheduled = false
    var startupSent = false
    /// Who asks when the assistant here asks: this terminal, or the Cockpit step it was opened for.
    lazy var askerID = id
    /// What the person is typing, for an answer to a question asked here.
    var typedLine = TypedLine()
    /// When the shell started (for `pasteWhenReady`); nil before the page asked for it.
    var startedAt: Date?
    /// When the running process started; nil before the first start.
    var runningSince: Date? { isRunning ? startedAt : nil }
    /// When the startup command was typed, and when the terminal last printed anything:
    /// a paste waits until the assistant has come up and gone quiet.
    var startupSentAt: Date?
    /// When the program in the terminal last printed something; nil until it has.
    var lastOutputAt: Date?
    var pendingPastes: [(text: String, submit: Bool, queued: Date)] = []
    /// The poll that waits for the terminal to be ready for a queued paste: a job of the app's scheduler that keeps running in the
    /// background (an unattended run still needs its prompt), and the staggered delivery of a batch (`AR-19`).
    var pasteKey: String { "terminal-paste-" + id.uuidString }
    var pasteDelivery: Task<Void, Never>?
    /// What the session started besides its shell: links being resolved or followed, and a dictation being written out. Ending the shell
    /// ends them (`AR-19`).
    let tasks = TaskBag()
    var size = winsize(ws_row: 30, ws_col: 120, ws_xpixel: 0, ws_ypixel: 0)
    /// Interface text scale for the terminal glyphs; the host view keeps it current.
    var fontScale = AppFontScale.storedFactor

    /// The theme of the window this terminal is shown in, as the arguments of the page's `mvSetTheme`
    /// (`WindowTheme.webArguments`); kept so the page gets it again when it reloads. Nil until the view has given it.
    var themeArguments: WebThemeArguments?
    /// The same theme as <html> attributes, set at document start so a reload paints it from the first frame.
    var themeFirstPaint = ""

    /// The terminal page (overridable for tests that run outside the app bundle).
    static var pageURL = Bundle.main.url(forResource: "terminal", withExtension: "html", subdirectory: "Editor")

    init(directory: URL, profile: TerminalProfile = .shell, title: String? = nil,
         launch: TerminalLaunch = TerminalLaunch(), opening: TerminalOpening = TerminalOpening()) {
        self.links = opening.links
        self.openExternalURL = opening.openExternalURL
        self.directory = directory
        self.profile = profile
        self.startupCommand = launch.startupCommand
        self.model = launch.model
        self.resumeCommand = launch.resumeCommand
        self.operationCommand = launch.operationCommand
        self.title = title ?? profile.title
        super.init()
        registerMessageHandlers()
    }

    // MARK: - Remote connection

    func connectionDidReceive(_ data: Data) {
        guard connectionEventsActive else { return }
        deliver(data)
    }

    func connectionDidExit(_ code: Int32) {
        guard connectionEventsActive else { return }
        isRunning = false; exitCode = code; exitMarkerPending = code
        flush(); exitSubject.send(code)
    }

    func connectionDidChangeState(_ phase: RemoteConnectionState.Phase, detail: String) {
        remoteConnectionState = .init(phase: phase, detail: detail, lastSeen: phase == .online ? Date() : nil)
    }

    // MARK: - Restart and end

    /// Start again (same folder; optionally a new startup command). The terminal is fully
    /// reset: a program killed mid-run (claude, codex) never switched its modes off, and a
    /// leftover mouse-tracking mode would type mouse reports into the new shell.
    func restart(startupCommand command: String? = nil) {
        if let command { startupCommand = command }
        restartProcess()
    }

    /// Restart running something else (the toolbar switched the assistant).
    func restart(profile newProfile: TerminalProfile, startupCommand command: String?, title newTitle: String,
                 model newModel: String?) {
        profile = newProfile
        startupCommand = command
        title = newTitle
        model = newModel
        restartProcess()
    }

    /// The assistant reported another model than the one it was started with (the user switched
    /// with `/model` inside the session): the tab shows it; the conversation goes on.
    func adoptRunningModel(_ newModel: String) {
        model = newModel
        title = Self.title(title, model: newModel)
    }

    /// `title` with its model part ("Codex · gpt-6.3") replaced by `model`; a title without one gets
    /// it appended. Tab titles stay unique because the part before " · " is kept.
    nonisolated static func title(_ title: String, model: String) -> String {
        guard let range = title.range(of: " · ", options: .backwards) else { return title + " · " + model }
        return String(title[..<range.lowerBound]) + " · " + model
    }

    private func restartProcess() {
        guard connection == nil else {
            deliver(Data("\r\nOpen Remote Assistants and choose Reconnect on the saved connection. Your assistant conversation is kept on the home computer.\r\n".utf8))
            return
        }
        resumeCommand = nil
        launchedAt = Date()
        observedModel = nil
        pendingModelPick = nil
        terminate()
        pendingOutput.removeAll()
        outputDropped = false
        exitMarkerPending = nil
        callPage("window.mvReset")
        start()
    }

    /// End the shell and everything started in it.
    @discardableResult func terminate(beforeReap: (@Sendable () async -> Void)? = nil) -> Task<Void, Never>? {
        let observer = closeObserver
        closeObserver = nil
        observer?.terminalWillClose()
        AssistantQuestions.shared.askerEnded(askerID, reason: "The terminal was closed")
        tasks.cancelAll()
        connection?.stop()
        let stoppedPID = childPID
        childPID = 0
        releasePTY()
        let reaping = stoppedPID > 0 ? TerminalChildProcess.stopAndReap(stoppedPID, beforeReap: beforeReap) : nil
        isRunning = false
        exitCode = 130
        if pageReady { callPage("window.mvExited", [130]) }
        return reaping
    }

    /// A cockpit step has finished or was interrupted. Stop its foreground job before the
    /// coordinator advances; the shell itself is reaped by the normal terminal shutdown.
    @discardableResult func terminateCockpitStep(beforeReap: (@Sendable () async -> Void)? = nil) -> Task<Void, Never>? {
        if masterFD >= 0 {
            let foreground = tcgetpgrp(masterFD)
            if foreground > 0 { _ = kill(-foreground, SIGKILL) }
        }
        // App termination cannot wait for a later escalation task; kill the shell's group now too.
        if childPID > 0 { _ = kill(-childPID, SIGKILL); _ = kill(childPID, SIGKILL) }
        return terminate(beforeReap: beforeReap)
    }
}
