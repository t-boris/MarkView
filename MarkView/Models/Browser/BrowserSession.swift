import WebKit
#if canImport(MarkViewCore)
import MarkViewCore
#endif

/// The page or its selection as Markdown, from `markview-page-markdown.js`.
struct PageCapture {
    enum Mode: String { case selection, page }
    var title: String
    var url: URL?
    var markdown: String
    var hasSelection: Bool
}

/// What "Save Page as…" writes.
enum PageFormat: String { case markdown, pdf }

/// One browser tab: its web view and what the tab bar and the toolbar show. Links that
/// ask for a new window open as new browser tabs; other schemes go to their apps.
@MainActor
final class BrowserSession: NSObject, ObservableObject, BrowserSaveDelegate {
    let id = UUID()
    @Published private(set) var url: URL?
    @Published private(set) var title = ""
    @Published private(set) var canGoBack = false
    @Published private(set) var canGoForward = false
    @Published private(set) var isLoading = false
    @Published private(set) var progress: Double = 0
    /// Why the last navigation failed (shown over the page with Retry), or nil.
    @Published var loadError: String?
    /// Preview Web App: what the tab is doing before the app's page is shown; nil for a
    /// plain browser tab and once the page is loaded.
    @Published var preview: WebPreviewState?
    /// "Save as Markdown" was asked for (toolbar or context menu); the tab view shows the sheet.
    @Published var saveRequest: PageCapture.Mode?
    /// The format the sheet opens with; the sheet resets it to Markdown when it closes.
    var saveFormat: PageFormat = .markdown
    /// The last download of this tab, shown in a banner until dismissed.
    @Published var download: BrowserDownload?
    /// A submitted login form the person may save (or update), shown in a bar.
    @Published var passwordPrompt: PasswordPrompt?
    /// A login form is on the page and logins are saved for its site.
    @Published var fillOffer: PasswordFillOffer?
    var downloadTargets: [ObjectIdentifier: URL] = [:]
    /// A sign-in or auth popup opened by background automation and kept hidden until the user opens it (DEC-002).
    struct PendingPopupInfo: Identifiable, Equatable {
        let id: UUID
        var url: URL?
        var title: String
        var isAvailable: Bool
    }

    enum OpenCause {
        case automated
        case manual
    }

    /// Pending hidden popups opened by automated actions in this tab, kept connected to `window.opener` (DEC-002).
    @Published var pendingPopups: [PendingPopupInfo] = []
    /// Explanation shown when the user tries to open a pending sign-in popup that is no longer available (DEC-002).
    @Published var unavailablePopupNotice: String?
    /// True while at least one hidden sign-in popup is pending on this tab.
    var hasPendingPopup: Bool { pendingPopups.contains(where: \.isAvailable) }
    /// Monotonic counter bumped whenever an automated action opens a hidden popup, so tools can report it.
    var deferredPopupSequence = 0
    /// Open `window.open` popups of this tab.
    var popups: [BrowserPopup] = []
    /// Active browser-tool calls currently running on this tab.
    private(set) var activeAutomationCount = 0
    /// Active interactive background tool calls (`background: true`) on this tab.
    private(set) var backgroundAutomationCount = 0
    /// Brief grace window after a background tool call ends so asynchronous WebKit `el.focus()` IPC cannot steal firstResponder.
    private var suppressFirstResponderUntil: Date?
    var blockedOpenPanelDuringAutomation = false
    let provenanceToken = UUID().uuidString.replacingOccurrences(of: "-", with: "")
    var pendingOpenCause: (cause: OpenCause, at: Date)?
    private var promptTask: Task<Void, Never>?
    /// The page work the person started from this tab's toolbar (picking an element, filling a login, saving the page as a PDF): a new run
    /// of a kind replaces the one before it, and closing the tab cancels what is left (`AR-19`).
    let tasks = TaskBag()
    /// The terminal tab running the dev server this preview started, if any.
    var previewTerminalID: UUID?
    /// The user is choosing an element on the page (Pick Element).
    @Published var isPicking = false
    /// The window of this tab: it opens links in new tabs, takes a picked element to the AI and runs Preview Web App's dev server.
    private(set) weak var host: (any BrowserSessionHost)?
    /// The outcome of the last pick ("Pasted into Claude", an error), shown briefly.
    @Published var pickNotice: String?
    private(set) var isClosed = false
    /// The window's Preview Web App tab (Preview Web App reuses it).
    var isAppPreview = false
    /// An agent drives this tab (`BrowserAgentExecutor`): page dialogs are answered at once and
    /// recorded in `agentDialogs` instead of stopping the page behind a modal alert.
    var agentControlled = false
    var agentDialogs: [String] = []
    let agentFrames = BrowserAgentExecutor.Frames()
    /// The name agents and the user call this tab by: T1, T2… or one the user gave ("Jira").
    @Published var agentName = "T1"
    /// The user stopped agents from using this tab; tool calls are refused until allowed again.
    @Published var agentStopped = false
    /// When an agent last used this tab (the tab shows that an agent is at work).
    @Published var agentLastUsed: Date?

    func requestMarkdownSave(_ mode: PageCapture.Mode) { saveRequest = mode }
    func requestPDFSave() { saveFormat = .pdf; saveRequest = .page }

    var suppressesFirstResponder: Bool {
        if backgroundAutomationCount > 0 { return true }
        if let until = suppressFirstResponderUntil, Date() < until { return true }
        return false
    }

    func noteManualInteraction() {
        suppressFirstResponderUntil = nil
        if activeAutomationCount == 0 {
            agentControlled = false
            pendingOpenCause = nil
        }
    }

    func beginAutomation(background: Bool) {
        activeAutomationCount += 1
        if background { backgroundAutomationCount += 1 }
        agentControlled = true
        blockedOpenPanelDuringAutomation = false
    }

    func endAutomation(background: Bool) {
        activeAutomationCount = max(0, activeAutomationCount - 1)
        if background {
            backgroundAutomationCount = max(0, backgroundAutomationCount - 1)
            suppressFirstResponderUntil = Date().addingTimeInterval(0.35)
        }
    }

    /// An agent is driving the tab right now: nobody may be at the screen to answer a page's question.
    var isAutomating: Bool { activeAutomationCount > 0 || backgroundAutomationCount > 0 }

    /// Shows the page in `webView` to the person: the popup it is in, or this tab in its window.
    func bringToFront(pageIn webView: WKWebView?) {
        if let popup = popups.first(where: { $0.webView === webView }) { popup.show() } else { host?.browserSessionBringToFront(self) }
    }

    func consumeBlockedOpenPanel() -> Bool {
        let value = blockedOpenPanelDuringAutomation
        blockedOpenPanelDuringAutomation = false
        return value
    }

    /// Ensure an unmounted background web view has a realistic viewport frame so layout and snapshots work.
    func ensureBackgroundLayoutFrame() {
        let view = webView
        if view.window == nil && (view.bounds.width < 1 || view.bounds.height < 1) {
            view.frame = NSRect(x: 0, y: 0, width: 1280, height: 800)
        }
    }

    /// Explicitly displays a pending hidden sign-in popup on user request (DEC-002).
    /// Returns `false` and sets `unavailablePopupNotice` if the popup is no longer available.
    @discardableResult
    func openPendingPopup(_ id: UUID? = nil) -> Bool {
        let targetID = id ?? pendingPopups.last?.id
        guard let targetID, let index = pendingPopups.firstIndex(where: { $0.id == targetID }) else {
            unavailablePopupNotice = "The sign-in window is no longer available. Start sign-in again manually on this page."
            return false
        }
        guard pendingPopups[index].isAvailable,
              let popup = popups.first(where: { $0.id == targetID }),
              !popup.isClosed else {
            pendingPopups.remove(at: index)
            unavailablePopupNotice = "The sign-in window is no longer available. Start sign-in again manually on this page."
            return false
        }
        pendingPopups.remove(at: index)
        unavailablePopupNotice = nil
        popup.show()
        return true
    }

    func dismissPendingPopup(_ id: UUID) {
        pendingPopups.removeAll { $0.id == id }
        if let popup = popups.first(where: { $0.id == id }) {
            popup.close()
        }
    }

    func clearUnavailablePopupNotice() {
        unavailablePopupNotice = nil
    }

    /// Exposes live popups for verification tests without surfacing raw windows to unrelated views.
    var openPopupCount: Int { popups.count }
    var visiblePopupCount: Int { popups.filter(\.isVisible).count }
    func livePopup(id: UUID) -> BrowserPopup? { popups.first { $0.id == id } }

    func handlePopupClosed(_ closed: BrowserPopup) {
        popups.removeAll { $0 === closed }
        if let index = pendingPopups.firstIndex(where: { $0.id == closed.id }) {
            pendingPopups[index].isAvailable = false
        }
    }

    func updatePendingPopupMetadata(_ popup: BrowserPopup) {
        guard let index = pendingPopups.firstIndex(where: { $0.id == popup.id }) else { return }
        pendingPopups[index].url = popup.currentURL ?? pendingPopups[index].url
        pendingPopups[index].title = popup.currentTitle
    }

    func resolveOpenCause(for navigationAction: WKNavigationAction) -> OpenCause {
        if let pending = pendingOpenCause {
            pendingOpenCause = nil
            if Date().timeIntervalSince(pending.at) < 2.0 {
                return pending.cause
            }
        }
        if activeAutomationCount > 0 { return .automated }
        if webView.window == nil { return .automated }
        return .manual
    }

    private(set) lazy var webView: BrowserWebView = makeWebView()
    private var observations: [NSKeyValueObservation] = []
    var failedURL: URL?
    private var passwordHandler: BrowserPasswordHandler?

    /// The converter script, from the editor bundle (overridable for tests outside the app).
    static var captureScriptURL = Bundle.main.url(forResource: "markview-page-markdown", withExtension: "js",
                                                  subdirectory: "Editor/js")

    /// The element picker script, from the editor bundle.
    static var pickScriptURL = Bundle.main.url(forResource: "markview-pick-element", withExtension: "js",
                                               subdirectory: "Editor/js")

    /// Where the page keeps its cookies and storage; nil is the browser's shared store. A QA player gets a store of its own
    /// (`.nonPersistent()`), so players never share a sign-in.
    private let dataStore: WKWebsiteDataStore?
    /// Page channels the owner of the session adds to the tab's own (the QA player's fault counter).
    private let extraHandlers: [WebHost.Handler]
    /// How a page's own `alert` and `confirm` reach the person (`AR-22`). A session nobody can be asked from (a QA player) has `NoPrompts`.
    let prompts: any UserPrompts
    /// The notifications of the tab's pages (BUG-190); nil for a tab nobody watches, whose pages are refused by WebKit itself.
    let notifications: BrowserNotifications?

    init(url: URL?, dataStore: WKWebsiteDataStore? = nil, extraHandlers: [WebHost.Handler] = [], host: (any BrowserSessionHost)? = nil,
         prompts: any UserPrompts, notifications: BrowserNotifications? = nil) {
        self.host = host
        self.prompts = prompts
        self.notifications = notifications
        self.url = url
        self.dataStore = dataStore
        self.extraHandlers = extraHandlers
        super.init()
        notifications?.session = self
    }

    /// The tab's name: the page title, else its host and port.
    var displayTitle: String {
        if !title.isEmpty { return title }
        guard let url else { return "New Tab" }
        if let host = url.host { return host + (url.port.map { ":\($0)" } ?? "") }
        return url.absoluteString
    }

    private func makeWebView() -> BrowserWebView {
        let passwords = BrowserPasswordHandler()
        passwords.session = self
        passwordHandler = passwords
        let configuration = WebHost.makeConfiguration(
            dataStore: dataStore.map(WebHost.DataStore.store) ?? .default,
            content: .init(
                handlers: [agentFrames.webHostHandler, .message(BrowserPasswordScript.handlerName, passwords, in: .defaultClient)]
                    + (notifications.map { [.reply(BrowserNotifications.handlerName, $0)] } ?? []) + extraHandlers,
                userScripts: userScripts()),
            permissions: .init(popups: true, elementFullscreen: true),
            // Sign-in pages (Google) refuse an embedded browser that does not name itself a Safari.
            applicationName: "Version/17.0 Safari/605.1.15")
        let view = BrowserWebView(frame: NSRect(x: 0, y: 0, width: 1280, height: 800), configuration: configuration)
        WebHost.markInspectable(view)
        view.navigationDelegate = self
        view.uiDelegate = self
        view.allowsBackForwardNavigationGestures = true
        view.allowsMagnification = true
        view.saveDelegate = self
        observePage(of: view)
        if let url { loadPage(url, in: view) }
        return view
    }

    /// The scripts every page of the tab gets.
    private func userScripts() -> [WKUserScript] {
        var scripts = [
            agentFrames.webHostScript,
            // Causal provenance for automated vs manual new-tab and popup requests (DEC-001, DEC-002).
            WKUserScript(source: BrowserAgentExecutor.Scripts.provenance(token: provenanceToken),
                         injectionTime: .atDocumentStart, forMainFrameOnly: false, in: .page),
            // The page's console and uncaught errors, kept for agents (`browser_console`).
            WKUserScript(source: Self.consoleCaptureScript, injectionTime: .atDocumentStart, forMainFrameOnly: true, in: .page),
        ]
        if notifications != nil {
            // The pages' own `Notification`, before any script of the page reads it (BUG-190).
            scripts.append(WKUserScript(source: BrowserNotificationScript.source(token: provenanceToken),
                                        injectionTime: .atDocumentStart, forMainFrameOnly: false, in: .page))
        }
        for url in [Self.captureScriptURL, Self.pickScriptURL] {
            if let url, let source = try? String(contentsOf: url, encoding: .utf8) {
                scripts.append(WKUserScript(source: source, injectionTime: .atDocumentEnd, forMainFrameOnly: true, in: .defaultClient))
            }
        }
        scripts.append(WKUserScript(source: BrowserPasswordScript.source, injectionTime: .atDocumentEnd, forMainFrameOnly: true, in: .defaultClient))
        return scripts
    }

    /// Keeps what the tab bar and the toolbar show in step with the web view.
    private func observePage(of view: BrowserWebView) {
        observations = [
            view.observe(\.url, options: [.new]) { [weak self] view, _ in
                MainActor.assumeIsolated { if let url = view.url { self?.url = url } }
            },
            view.observe(\.title, options: [.new]) { [weak self] view, _ in
                MainActor.assumeIsolated { self?.title = view.title ?? "" }
            },
            view.observe(\.canGoBack, options: [.new]) { [weak self] view, _ in
                MainActor.assumeIsolated { self?.canGoBack = view.canGoBack }
            },
            view.observe(\.canGoForward, options: [.new]) { [weak self] view, _ in
                MainActor.assumeIsolated { self?.canGoForward = view.canGoForward }
            },
            view.observe(\.isLoading, options: [.new]) { [weak self] view, _ in
                MainActor.assumeIsolated { self?.isLoading = view.isLoading }
            },
            view.observe(\.estimatedProgress, options: [.new]) { [weak self] view, _ in
                MainActor.assumeIsolated { self?.progress = view.estimatedProgress }
            },
        ]
    }

    /// Loads `url`; a local page (opened from a terminal) may read the files next to it.
    private func loadPage(_ url: URL, in view: WKWebView) {
        if url.isFileURL {
            let folder = url.deletingLastPathComponent()
            let root = localReadRoot.flatMap { folder.standardizedFileURL.path.hasPrefix($0.standardizedFileURL.path) ? $0 : nil }
            view.loadFileURL(url, allowingReadAccessTo: root ?? folder)
        } else {
            view.load(URLRequest(url: url))
        }
    }

    /// An Electron app's renderer shown as a web page: its preload APIs do not exist here, so
    /// `window.electron`, `window.api` and similar become no-op stand-ins (each call warns once in
    /// the page's console) instead of errors that stop the page.
    func standInForElectron() {
        guard !electronStandIns else { return }
        electronStandIns = true
        webView.configuration.userContentController.addUserScript(WKUserScript(
            source: Self.electronStandInScript, injectionTime: .atDocumentStart, forMainFrameOnly: true))
    }

    private var electronStandIns = false

    /// Folder a local page may read (its stylesheets, scripts and images); nil = the page's own folder.
    var localReadRoot: URL?

    func load(_ url: URL) {
        loadError = nil
        preview = nil
        self.url = url
        loadPage(url, in: webView)
    }

    /// The previewed app answers at `url`: leave the waiting state and show it.
    func showPreview(_ url: URL) {
        preview = nil
        load(url)
    }

    func goBack() { webView.goBack() }
    func goForward() { webView.goForward() }

    func reload() {
        if let failedURL, loadError != nil {
            load(failedURL)
        } else if webView.url == nil, let url {
            load(url)
        } else {
            loadError = nil
            webView.reload()
        }
    }

    func stopLoading() { webView.stopLoading() }

    /// The tab is closing: stop the page (media, timers, connections to the dev server).
    func close() {
        isClosed = true
        observations = []
        tasks.cancelAll()
        promptTask?.cancel()
        passwordPrompt = nil
        pendingPopups = []
        unavailablePopupNotice = nil
        for popup in popups { popup.close() }
        notifications?.close()
        webView.configuration.userContentController.removeScriptMessageHandler(forName: BrowserNotifications.handlerName, contentWorld: .page)
        webView.configuration.userContentController.removeScriptMessageHandler(forName: BrowserPasswordScript.handlerName, contentWorld: .defaultClient)
        webView.configuration.userContentController.removeScriptMessageHandler(forName: BrowserAgentExecutor.Frames.handler, contentWorld: .defaultClient)
        agentFrames.reset()
        webView.stopLoading()
        webView.loadHTMLString("", baseURL: nil)
    }

    /// Starts `fillPassword` for a menu item: the login of `username`, or the only one.
    func startFillPassword(username: String?) {
        tasks.store(Task { [weak self] in await self?.fillPassword(username: username) }, for: "fill-password")
    }

}

// MARK: - Saved passwords

extension BrowserSession {
    /// The tab is driven by an agent (now or a moment ago): nothing is filled into its pages.
    var agentBusy: Bool {
        agentControlled || (agentLastUsed.map { Date().timeIntervalSince($0) < 120 } ?? false)
    }

    /// A login form was submitted on `host`: offer to save the password, or to update it.
    func loginSubmitted(host: String, username: String, password: String) {
        guard !password.isEmpty, !PasswordRules.neverHosts().contains(host) else { return }
        let saved = BrowserPasswordStore.shared.password(host: host, username: username)
        if saved == password { return }
        passwordPrompt = PasswordPrompt(host: host, username: username, password: password, isUpdate: saved != nil)
        promptTask?.cancel()
        // The password is held only for a while; after that the offer is gone.
        promptTask = Task { @MainActor [weak self] in
            try? await Task.sleep(nanoseconds: 180_000_000_000)
            if !Task.isCancelled { self?.passwordPrompt = nil }
        }
    }

    func savePasswordPrompt() {
        guard let prompt = passwordPrompt else { return }
        BrowserPasswordStore.shared.save(host: prompt.host, username: prompt.username, password: prompt.password)
        dismissPasswordPrompt()
    }

    func dismissPasswordPrompt(neverForSite: Bool = false) {
        if neverForSite, let host = passwordPrompt?.host { PasswordRules.neverSave(host: host) }
        promptTask?.cancel()
        passwordPrompt = nil
    }

    /// The page shows (or no longer shows) a password field.
    func loginFormChanged(host: String, present: Bool) {
        guard present, !agentBusy, host == PasswordRules.host(of: webView.url) else { fillOffer = nil; return }
        let usernames = BrowserPasswordStore.shared.all().filter { $0.host == host }.map(\.username)
        fillOffer = usernames.isEmpty ? nil : PasswordFillOffer(host: host, usernames: usernames)
    }

    /// Fill the saved login of the page's site into its login form, on the person's request.
    /// The logins are those of the exact host the page is on now.
    @discardableResult
    func fillPassword(username: String? = nil) async -> Bool {
        guard !agentBusy, let url = webView.url, let scheme = url.scheme, let host = PasswordRules.host(of: url),
              PasswordRules.isEligible(scheme: scheme, host: host) else { return false }
        let logins = BrowserPasswordStore.shared.logins(for: host)
        guard !logins.isEmpty else { return false }
        let arguments: [String: Any] = ["logins": logins.map { ["username": $0.username, "password": $0.password] },
                                        "username": username ?? ""]
        let filled = try? await webView.callAsyncJavaScript(
            "return window.__mvFill ? window.__mvFill(logins, username) : false;",
            arguments: arguments, in: nil, contentWorld: .defaultClient)
        return filled as? Bool ?? false
    }
}
