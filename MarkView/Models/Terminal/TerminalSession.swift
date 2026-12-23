import AppKit
import Combine
import Darwin
import WebKit
#if canImport(MarkViewCore)
import MarkViewCore
#endif

/// An alternate process endpoint. The terminal renderer and prompt delivery do not depend on
/// whether bytes come from a local PTY or an authenticated remote connection.
@MainActor
protocol TerminalConnectionObserver: AnyObject {
    func connectionDidReceive(_ data: Data)
    func connectionDidExit(_ code: Int32)
    func connectionDidChangeState(_ phase: RemoteConnectionState.Phase, detail: String)
}

@MainActor
protocol TerminalConnection: AnyObject {
    var observer: (any TerminalConnectionObserver)? { get set }
    func start()
    func write(_ text: String)
    func resize(cols: Int, rows: Int)
    func stop()
}

/// Where a terminal sends what the person opens in it: a file goes to the editor of the window, a web address to its browser tab.
/// The window's `AITerminalsHost` is the target of its terminals (`AITerminalsController`).
@MainActor
protocol TerminalLinkTarget: AnyObject {
    func openFile(_ url: URL, line: Int?, endLine: Int?)
    func openInAppBrowser(_ url: URL)
}

/// Receives the one-time notification when a terminal is explicitly stopped or restarted.
@MainActor
protocol TerminalCloseObserver: AnyObject {
    func terminalWillClose()
}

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
    private var connectionEventsActive = false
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
    private var resumeCommand: String?
    /// A project operation executes this exact string as one argument to the login shell.
    /// It is never typed into an ordinary terminal tab.
    let operationCommand: String?
    private let exitSubject = PassthroughSubject<Int32, Never>()
    var exitEvents: AnyPublisher<Int32, Never> { exitSubject.eraseToAnyPublisher() }
    /// A cockpit assignment must be interrupted if its terminal is closed or restarted.
    weak var closeObserver: (any TerminalCloseObserver)?
    /// Everything the process prints, as it arrives (e.g. to find a dev server's address).
    private let outputSubject = PassthroughSubject<Data, Never>()
    var outputEvents: AnyPublisher<Data, Never> { outputSubject.eraseToAnyPublisher() }
    private let launchFailureSubject = PassthroughSubject<String, Never>()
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

    @Published private(set) var isRunning = false
    @Published private(set) var exitCode: Int32?

    private(set) lazy var webView: WKWebView = makeWebView()
    /// The page's messages (channel "terminal" of `bridge-contract.json`), checked, decoded and handed to `registerMessageHandlers`.
    let messages = TypedWebBridge(channel: "terminal")
    /// Dictation into this terminal. Owned by the session, so a recording survives switching
    /// tabs and panels (the microphone button is only a view of it).
    private(set) lazy var dictation = WhisperClient()
    /// A finished recording is being transcribed.
    @Published var transcribing = false
    private var masterFD: Int32 = -1
    /// Everything typed or pasted goes through it: complete and in order even when the PTY is full.
    private var input: PTYWriter?
    private var childPID: pid_t = 0
    /// The terminal's shell process: agents started in it are its descendants.
    var shellPID: pid_t { childPID }
    /// The window whose browser tabs agents in this terminal drive (`AgentToolServer`).
    var browserWindowID: UUID?
    private var operationStartedOnce = false
    private var readSource: DispatchSourceRead?
    private var exitSource: DispatchSourceProcess?
    private var pageReady = false
    private var pendingOutput = Data()
    private var outputDropped = false
    private var outputEvaluationsInFlight = 0
    private var exitMarkerPending: Int32?
    private var flushScheduled = false
    private var startupSent = false
    /// When the shell started (for `pasteWhenReady`); nil before the page asked for it.
    private var startedAt: Date?
    /// When the running process started; nil before the first start.
    var runningSince: Date? { isRunning ? startedAt : nil }
    /// When the startup command was typed, and when the terminal last printed anything:
    /// a paste waits until the assistant has come up and gone quiet.
    private var startupSentAt: Date?
    /// When the program in the terminal last printed something; nil until it has.
    private(set) var lastOutputAt: Date?
    private var pendingPastes: [(text: String, submit: Bool, queued: Date)] = []
    /// The poll that waits for the terminal to be ready for a queued paste: a job of the app's scheduler that keeps running in the
    /// background (an unattended run still needs its prompt), and the staggered delivery of a batch (`AR-19`).
    private var pasteKey: String { "terminal-paste-" + id.uuidString }
    private var pasteDelivery: Task<Void, Never>?
    /// What the session started besides its shell: links being resolved or followed, and a dictation being written out. Ending the shell
    /// ends them (`AR-19`).
    private let tasks = TaskBag()
    private var size = winsize(ws_row: 30, ws_col: 120, ws_xpixel: 0, ws_ypixel: 0)
    /// Interface text scale for the terminal glyphs; the host view keeps it current.
    private var fontScale = AppFontScale.storedFactor

    init(directory: URL, profile: TerminalProfile = .shell, startupCommand: String? = nil,
         resumeCommand: String? = nil, title: String? = nil, model: String? = nil,
         operationCommand: String? = nil, links: (any TerminalLinkTarget)? = nil,
         openExternalURL: @escaping (URL) -> Void = { NSWorkspace.shared.open($0) }) {
        self.links = links
        self.openExternalURL = openExternalURL
        self.directory = directory
        self.profile = profile
        self.startupCommand = startupCommand
        self.model = model
        self.resumeCommand = resumeCommand
        self.operationCommand = operationCommand
        self.title = title ?? profile.title
        super.init()
        registerMessageHandlers()
    }

    // MARK: - Web view

    /// The terminal page (overridable for tests that run outside the app bundle).
    static var pageURL = Bundle.main.url(forResource: "terminal", withExtension: "html", subdirectory: "Editor")

    private func makeWebView() -> WKWebView {
        let configuration = WebHost.makeConfiguration(content: .init(
            handlers: [.message("terminal", messages)],
            userScripts: [
                // `mvBridge.send` in the page validates every message against the contract (AR-28).
                messages.contract.userScript,
                // The first fit already uses the current scale, so the PTY starts with the final grid.
                // The first paint already has the window's theme (the page is created lazily, after the host applied it).
                WKUserScript(
                    source: "window.mvFontScale = \(Double(fontScale)); window.mvOperation = \(operationCommand != nil); \(themeFirstPaint)",
                    injectionTime: .atDocumentStart, forMainFrameOnly: true),
            ]))
        let view = WebHost.makeWebView(configuration: configuration)
        if let page = Self.pageURL {
            view.loadFileURL(page, allowingReadAccessTo: page.deletingLastPathComponent())
        }
        return view
    }

    private func registerMessageHandlers() {
        messages.on(TerminalMessage.Ready.self) { [weak self] message in
            guard let self else { return }
            pageReady = true
            resize(cols: message.payload.cols, rows: message.payload.rows)
            if let themeArguments { callPage("window.mvSetTheme", themeArguments.list) }
            applyFontScale()
            if masterFD < 0 && (operationCommand == nil || !operationStartedOnce) { start() }
            else { flush() }
            if outputDropped { callPage("window.mvDropped") }
        }
        messages.on(TerminalMessage.Input.self) { [weak self] message in
            guard let self, isRunning else { return }
            write(message.payload.data)
        }
        messages.on(TerminalMessage.Resize.self) { [weak self] message in
            self?.resize(cols: message.payload.cols, rows: message.payload.rows)
        }
        messages.on(TerminalMessage.PasteFiles.self) { [weak self] _ in
            self?.pasteClipboardFiles()
        }
        messages.on(TerminalMessage.Link.self) { [weak self] message in
            self?.activateLink(message.payload.url)
        }
        messages.on(TerminalMessage.ResolveLinks.self) { [weak self] message in
            self?.resolveLinks(message.payload.paths, request: message.payload.request)
        }
    }

    private var linkDirectoryProbe: (foreground: pid_t, shell: pid_t, fallback: URL) {
        (masterFD >= 0 ? tcgetpgrp(masterFD) : 0, childPID, directory)
    }

    private func resolveLinks(_ paths: [String], request: Int) {
        let probe = linkDirectoryProbe
        tasks.store(Task {
            let valid = await Task.detached(priority: .userInitiated) {
                let cwd = TerminalLink.workingDirectory(foregroundPID: probe.foreground, shellPID: probe.shell, fallback: probe.fallback)
                return paths.filter { if case .file = TerminalLink.resolve($0, directory: cwd) { return true }; return false }
            }.value
            guard !Task.isCancelled, let script = JS.call("window.mvResolvedLinks", args: [request, valid], ifDefined: true) else { return }
            _ = try? await webView.evaluateJavaScript(script)
        }, for: "resolve-links:\(request)")
    }

    /// Shared by regex URLs, OSC 8 hyperlinks and detected local paths.
    func activateLink(_ text: String) {
        let probe = linkDirectoryProbe
        // Every followed link has a key of its own: two clicks are two links.
        tasks.store(Task {
            let target = await Task.detached(priority: .userInitiated) {
                let cwd = TerminalLink.workingDirectory(foregroundPID: probe.foreground, shellPID: probe.shell, fallback: probe.fallback)
                return TerminalLink.resolve(text, directory: cwd)
            }.value
            switch target {
            case .web(let url):
                if let links, TerminalBrowserBridge.isEnabled,
                   ["http", "https"].contains(url.scheme?.lowercased() ?? "") {
                    links.openInAppBrowser(url)
                } else {
                    openExternalURL(url)
                }
            case .file(let url, let line):
                if FileType.isOpenable(url), let links { links.openFile(url, line: line, endLine: nil) }
                else { openExternalURL(url) }
            case nil: break
            }
        }, for: "open-link:\(UUID().uuidString)")
    }

    /// The person stopped the dictation: the recording is transcribed and the text typed at the prompt. A failure stays in
    /// `dictation.error`; a transcript without words calls `nothingHeard`, so the view can tell the person why that may be.
    func startFinishingDictation(nothingHeard: @escaping () -> Void) {
        transcribing = true
        tasks.store(Task { [weak self] in
            guard let self else { return }
            let text = await dictation.stopRecording()
            transcribing = false
            guard let text else { return }
            if text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty { nothingHeard() } else { paste(text) }
        }, for: "dictation")
    }

    /// The theme of the window this terminal is shown in, as the arguments of the page's `mvSetTheme`
    /// (`WindowTheme.webArguments`); kept so the page gets it again when it reloads. Nil until the view has given it.
    private var themeArguments: WebThemeArguments?
    /// The same theme as <html> attributes, set at document start so a reload paints it from the first frame.
    private var themeFirstPaint = ""

    /// `arguments` and `firstPaint` are `WindowTheme.webArguments` and `WindowTheme.firstPaintScript`.
    func applyTheme(arguments: WebThemeArguments, firstPaint: String) {
        themeArguments = arguments
        themeFirstPaint = firstPaint
        guard pageReady else { return }
        callPage("window.mvSetTheme", arguments.list)
    }

    /// Calls a function of the terminal page when it has defined it (`JS.call`: the arguments are JSON, never script text).
    private func callPage(_ function: String, _ args: [Any] = []) {
        guard let script = JS.call(function, args: args, ifDefined: true) else { return }
        webView.evaluateJavaScript(script)
    }

    func setFontScale(_ scale: CGFloat) {
        guard scale != fontScale else { return }
        fontScale = scale
        applyFontScale()
    }

    /// The page refits and posts `resize` when the grid changes, which resizes the PTY.
    private func applyFontScale() {
        guard pageReady else { return }
        callPage("window.mvSetFontScale", [Double(fontScale)])
    }

    func refit() {
        // The page may finish loading while its web view is still offscreen. Refitting
        // after attachment must also bootstrap the first `ready` message.
        callPage("window.mvRefit")
    }

    func focus() {
        webView.window?.makeFirstResponder(webView)
        callPage("window.mvFocus")
    }

    // MARK: - Process

    /// Start the user's login shell in `directory` on a new PTY.
    func start() {
        if let connection {
            guard !isRunning else { flush(); return }
            exitCode = nil; isRunning = true; startedAt = Date()
            connectionEventsActive = true
            connection.resize(cols: Int(size.ws_col), rows: Int(size.ws_row))
            connection.start()
            return
        }
        guard masterFD < 0 else { return }
        if operationCommand != nil {
            guard !operationStartedOnce else { return }
            operationStartedOnce = true
        }
        exitCode = nil
        startupSent = false
        startupSentAt = nil
        lastOutputAt = nil
        let shell = ProcessInfo.processInfo.environment["SHELL"].flatMap { $0.isEmpty ? nil : $0 } ?? "/bin/zsh"
        var environment = ProcessInfo.processInfo.environment
        // Markers of a Claude Code session MarkView may have been launched from: inherited,
        // they make claude in this terminal act as that session's child (no transcripts).
        // The login shell sets the user's own CLAUDE_CODE_* settings again from its rc files.
        for key in environment.keys where key == "CLAUDECODE" || key.hasPrefix("CLAUDE_CODE_") {
            environment[key] = nil
        }
        // Color switches of the tool shell MarkView may have been launched from (Claude Code sets
        // NO_COLOR=1): inherited, every CLI in this color terminal prints black and white.
        // A user's own setting comes back from their rc files.
        environment["NO_COLOR"] = nil
        environment["FORCE_COLOR"] = nil
        // Claude Code in these terminals always keeps its session transcripts (resume, history).
        environment["CLAUDE_CODE_FORCE_SESSION_PERSISTENCE"] = "1"
        environment["TERM"] = "xterm-256color"
        environment["COLORTERM"] = "truecolor"
        environment["TERM_PROGRAM"] = "MarkView"
        if environment["LANG"] == nil { environment["LANG"] = "en_US.UTF-8" }
        if links != nil {
            environment.merge(TerminalBrowserBridge.environment(for: self, shell: shell, inherited: environment)) { $1 }
        }

        // Everything the child needs is prepared before fork: after fork only
        // async-signal-safe calls (close, chdir, execve, _exit) are allowed.
        let argv: [UnsafeMutablePointer<CChar>?] = operationCommand.map {
            [strdup(shell), strdup("-l"), strdup("-c"), strdup($0), nil]
        } ?? [strdup(shell), strdup("-l"), nil]
        let envp: [UnsafeMutablePointer<CChar>?] = environment.map { strdup("\($0.key)=\($0.value)") } + [nil]
        let directoryPath = strdup(directory.path)
        let shellPath = strdup(shell)
        defer {
            argv.forEach { free($0) }
            envp.forEach { free($0) }
            free(directoryPath)
            free(shellPath)
        }
        var master: Int32 = -1
        var windowSize = size
        let descriptorLimit = getdtablesize()
        let pid = forkpty(&master, nil, nil, &windowSize)
        if pid == 0 {
            TerminalChildProcess.closeInheritedDescriptors(upTo: descriptorLimit)
            guard chdir(directoryPath!) == 0 else { _exit(126) }
            _ = execve(shellPath!, argv, envp)
            _exit(127)
        }
        guard pid > 0 else {
            let reason = String(cString: strerror(errno))
            deliver(Data("\r\nCould not start a process: \(reason)\r\n".utf8))
            launchFailureSubject.send(reason)
            return
        }
        masterFD = master
        childPID = pid
        isRunning = true
        startedAt = Date()
        _ = fcntl(master, F_SETFL, fcntl(master, F_GETFL) | O_NONBLOCK)
        input = PTYWriter(fd: master)

        let read = DispatchSource.makeReadSource(fileDescriptor: master, queue: .global(qos: .userInitiated))
        read.setEventHandler { [weak self] in
            var buffer = [UInt8](repeating: 0, count: 65536)
            let count = Darwin.read(master, &buffer, buffer.count)
            guard count > 0 else { return }
            let data = Data(buffer[0..<count])
            Task { @MainActor in self?.deliver(data) }
        }
        read.resume()
        readSource = read

        let exit = DispatchSource.makeProcessSource(identifier: pid, eventMask: .exit, queue: .main)
        exit.setEventHandler { [weak self] in
            MainActor.assumeIsolated {
                guard let self, self.childPID == pid else { return }
                var status: Int32 = 0
                guard waitpid(pid, &status, 0) == pid else { return }
                self.processExited(status: status)
            }
        }
        exit.resume()
        exitSource = exit
    }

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

    private func processExited(status: Int32) {
        // The exit event can precede the last PTY read event. Drain it before closing.
        if masterFD >= 0 {
            var buffer = [UInt8](repeating: 0, count: 65536)
            while true {
                let count = Darwin.read(masterFD, &buffer, buffer.count)
                if count <= 0 { break }
                deliver(Data(buffer[0..<count]))
            }
        }
        releasePTY()
        childPID = 0
        isRunning = false
        exitCode = (status & 0x7f) == 0 ? (status >> 8) & 0xff : 128 + (status & 0x7f)
        exitMarkerPending = exitCode ?? 127
        flush()
        finishOutputDisplayIfReady()
        exitSubject.send(exitCode ?? 127)
    }

    /// Signal the whole foreground operation group, including non-detached children.
    func signalProcessGroup(_ signal: Int32) {
        guard operationCommand != nil, childPID > 0 else { return }
        let foreground = masterFD >= 0 ? tcgetpgrp(masterFD) : 0
        if foreground > 0 && foreground != childPID { _ = kill(-foreground, signal) }
        _ = kill(-childPID, signal)
        _ = kill(childPID, signal)
    }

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

    /// Stops watching the PTY and closes its master once the read source and the write source have let go of it.
    /// Cancelling a dispatch source is asynchronous; closing a descriptor that a source still watches is an error in
    /// libdispatch that can end the app (BUG-147).
    private func releasePTY() {
        exitSource?.cancel(); exitSource = nil
        let master = masterFD
        masterFD = -1
        let released = DispatchGroup()
        if let readSource {
            released.enter()
            readSource.setCancelHandler { released.leave() }
            readSource.cancel()
        }
        readSource = nil
        if let input {
            released.enter()
            input.cancel { released.leave() }
        }
        input = nil
        guard master >= 0 else { return }
        released.notify(queue: .global(qos: .utility)) { close(master) }
    }

    func duplicateCockpitPTY() -> (descriptor: Int32, shell: pid_t)? {
        guard masterFD >= 0, childPID > 0 else { return nil }
        let descriptor = dup(masterFD)
        return descriptor >= 0 ? (descriptor, childPID) : nil
    }

    // MARK: - Input and output

    /// Keystrokes or text into the terminal, as if typed. Text longer than the PTY takes at
    /// once is sent as the program reads it (`PTYWriter`), never cut off.
    func write(_ text: String) {
        if let connection { connection.write(text); return }
        input?.write(Data(text.utf8))
    }

    /// Insert text as a paste: full-screen programs (claude, codex) take it as one block,
    /// newlines included, without running it. `submit` presses Enter afterwards.
    func paste(_ text: String, submit: Bool = false) {
        pasteInBackground(text, submit: submit)
        focus()
    }

    /// The same paste without taking the keyboard: for a line MarkView types on its own while the person works elsewhere
    /// (Cockpit's request for a report, DEC-041).
    func pasteInBackground(_ text: String, submit: Bool = false) {
        write("\u{1b}[200~" + text + "\u{1b}[201~")
        if submit {
            // Give the program a moment to take the paste before Enter.
            // task: Enter 0.25 s after a paste so the program takes it first; weak self, writes to this session only
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.25) { [weak self] in self?.write("\r") }
        }
    }

    /// Paste of something that is not text: files copied in Finder are typed as their paths;
    /// an image (a screenshot) is saved as a PNG and its path typed. Claude Code and Codex
    /// attach an image given by its path.
    func pasteClipboardFiles(from pasteboard: NSPasteboard = .general) {
        var paths: [String] = []
        if let urls = pasteboard.readObjects(forClasses: [NSURL.self], options: [.urlReadingFileURLsOnly: true]) as? [URL],
           !urls.isEmpty {
            paths = urls.map(\.path)
        } else if let image = NSImage(pasteboard: pasteboard), let tiff = image.tiffRepresentation,
                  let png = NSBitmapImageRep(data: tiff)?.representation(using: .png, properties: [:]) {
            let folder = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask)[0]
                .appendingPathComponent("MarkView/pasted-images", isDirectory: true)
            try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            let file = folder.appendingPathComponent("image-\(Int(Date().timeIntervalSince1970 * 1000)).png")
            guard (try? AtomicFile.write(png, to: file)) != nil else { return }
            paths = [file.path]
        }
        guard !paths.isEmpty else { return }
        // Escaped the way Terminal does for a dropped file.
        let escaped = paths.map { path in
            path.reduce(into: "") { out, character in
                if " '\"()[]{}&;$`!*?<>|#~\\".contains(character) { out.append("\\") }
                out.append(character)
            }
        }
        paste(escaped.joined(separator: " "))
    }

    /// Like `paste`, but only once the terminal is ready for it: the shell is running, the
    /// startup command (the assistant; Claude updates itself first) has been typed, and the
    /// output has been quiet for 2 s — the assistant waits at its prompt. After 45 s it is
    /// pasted anyway. A session that is already up gets it at once.
    func pasteWhenReady(_ text: String, submit: Bool) {
        pendingPastes.append((text, submit, Date()))
        deliverPendingPastes()
        guard !pendingPastes.isEmpty, !PollingScheduler.app.keys.contains(pasteKey) else { return }
        let key = pasteKey
        PollingScheduler.app.every(0.5, key: key, pausesWhenHidden: false) { [weak self] in
            guard let self else { PollingScheduler.app.stop(key: key); return }
            self.deliverPendingPastes()
        }
    }

    /// A prompt is waiting for the terminal to be ready for it.
    var hasPendingPaste: Bool { !pendingPastes.isEmpty }

    /// The terminal is back at its shell: no program started from it is in the foreground. nil while that says nothing:
    /// a terminal without a local PTY, a start command not typed yet, a prompt still waiting to be pasted.
    var shellInForeground: Bool? {
        guard masterFD >= 0, childPID > 0, !hasPendingPaste, startupSentAt != nil || (startupCommand?.isEmpty ?? true) else { return nil }
        let group = tcgetpgrp(masterFD)
        return group > 0 ? group == childPID : nil
    }

    /// The last `lines` rows of what the terminal shows, scrollback included; nil until its page has loaded
    /// (a terminal that was never shown has no screen yet).
    func screenTail(lines: Int) async -> String? {
        guard pageReady else { return nil }
        guard let script = JS.call("window.mvTail", args: [max(1, min(lines, 400))], ifDefined: true) else { return nil }
        let value = try? await webView.evaluateJavaScript(script)
        return value as? String
    }

    /// The terminal printed something in the last `seconds` (the program in it is working).
    func printed(within seconds: TimeInterval) -> Bool {
        lastOutputAt.map { Date().timeIntervalSince($0) < seconds } ?? false
    }

    private var readyForPaste: Bool {
        guard (masterFD >= 0 || (connection != nil && isRunning)), let startedAt else { return false }
        let now = Date()
        let settled = startupCommand?.isEmpty ?? true
            ? now.timeIntervalSince(startedAt) > 1
            : startupSentAt.map { now.timeIntervalSince($0) > 2 } ?? false
        let quiet = lastOutputAt.map { now.timeIntervalSince($0) > 2 } ?? true
        return settled && quiet
    }

    private func deliverPendingPastes() {
        guard let first = pendingPastes.first else {
            PollingScheduler.app.stop(key: pasteKey)
            return
        }
        guard readyForPaste || Date().timeIntervalSince(first.queued) > 45 else { return }
        let pastes = pendingPastes
        pendingPastes = []
        PollingScheduler.app.stop(key: pasteKey)
        // A batch goes out one prompt every 0.6 s, and a later batch waits for this one.
        let previous = pasteDelivery
        pasteDelivery = Task { [weak self] in
            await previous?.value
            for (index, item) in pastes.enumerated() {
                if index > 0 { try? await Task.sleep(nanoseconds: 600_000_000) }
                guard !Task.isCancelled, let self else { return }
                self.paste(item.text, submit: item.submit)
            }
        }
    }

    private func resize(cols: Int, rows: Int) {
        size.ws_col = UInt16(max(2, min(1000, cols)))
        size.ws_row = UInt16(max(2, min(1000, rows)))
        if let connection { connection.resize(cols: Int(size.ws_col), rows: Int(size.ws_row)); return }
        guard masterFD >= 0 else { return }
        var windowSize = size
        _ = ioctl(masterFD, TIOCSWINSZ, &windowSize)
    }

    /// The host uses the same PTY resizing path as its web view; validate network dimensions here.
    func resizeForConnection(cols: Int, rows: Int) { resize(cols: cols, rows: rows) }

    /// Preserve UTF-8 and terminal escape bytes across network chunk boundaries.
    func writeBytesForConnection(_ data: Data) { input?.write(data) }

    /// Output to the page, batched per frame; the startup command goes in once the
    /// shell has printed its prompt.
    private func deliver(_ data: Data) {
        pendingOutput.append(data)
        outputSubject.send(data)
        if operationCommand != nil && pendingOutput.count > 16_000_000 {
            pendingOutput.removeFirst(pendingOutput.count - 8_000_000)
            outputDropped = true
            if pageReady { callPage("window.mvDropped") }
        }
        lastOutputAt = Date()
        if !startupSent, let command = resumeCommand ?? startupCommand, !command.isEmpty {
            startupSent = true
            resumeCommand = nil
            // task: types the startup command 0.4 s after the shell is up; weak self, writes to this session only
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.4) { [weak self] in
                self?.write(command + "\r")
                self?.startupSentAt = Date()
            }
        }
        guard pageReady, !flushScheduled else { return }
        flushScheduled = true
        // task: coalesces output into one flush per frame; flushScheduled keeps it to one pending hop
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.016) { [weak self] in self?.flush() }
    }

    private func flush() {
        flushScheduled = false
        guard pageReady, !pendingOutput.isEmpty else {
            finishOutputDisplayIfReady()
            return
        }
        let count = min(pendingOutput.count, 32_768)
        let chunk = pendingOutput.prefix(count).base64EncodedString()
        pendingOutput.removeFirst(count)
        guard let script = JS.call("window.mvWrite", args: [chunk]) else { return }
        outputEvaluationsInFlight += 1
        webView.evaluateJavaScript(script) { [weak self] _, _ in
            DispatchQueue.main.async {
                guard let self else { return }
                self.outputEvaluationsInFlight -= 1
                self.finishOutputDisplayIfReady()
            }
        }
        if !pendingOutput.isEmpty {
            flushScheduled = true
            // task: the next frame's flush; flushScheduled keeps it to one pending hop
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.016) { [weak self] in self?.flush() }
        }
    }

    private func finishOutputDisplayIfReady() {
        guard pageReady, pendingOutput.isEmpty, outputEvaluationsInFlight == 0,
              let code = exitMarkerPending else { return }
        exitMarkerPending = nil
        callPage("window.mvExited", [Int(code)])
    }
}
