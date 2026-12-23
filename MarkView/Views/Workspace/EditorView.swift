import SwiftUI
import WebKit
import Combine
#if canImport(MarkViewCore)
import MarkViewCore
#endif

/// NSViewRepresentable wrapper for WKWebView markdown editor
struct EditorView: NSViewRepresentable {
    @Environment(\.windowCommands) private var window
    @EnvironmentObject private var project: ProjectContext
    @EnvironmentObject private var codeXRay: CodeAndXRayCoordinator
    @EnvironmentObject private var flow: FeatureFlowCoordinator
    @EnvironmentObject private var translator: DocumentTranslator
    @EnvironmentObject private var windowUI: WindowUIState
    let research: ResearchMapController
    let insight: InsightCoordinator
    let taskBag: TaskBag
    /// The Audit of the window's project: its problems are marked in the code viewer (Project Audit, REQ-014).
    let audit: AuditHost
    @EnvironmentObject var tabs: TabsController
    @EnvironmentObject var windowTheme: WindowTheme
    @Environment(\.appFontScale) private var fontScale
    @ObservedObject private var transparencyStore = ProjectTransparencyStore.shared
    private var workspaceTransparency: Double { transparencyStore.value(for: project.projectFolder) }

    func makeNSView(context: Context) -> WKWebView {
        // Data viewers read their file through `markview-data:` (only files open in a data tab).
        let dataFiles = DataFileSchemeHandler()
        dataFiles.isAllowed = { [weak tabs] url in
            MainActor.assumeIsolated {
                tabs?.openTabs.contains { tab in
                    if case .data = tab.kind { return tab.url.standardizedFileURL.path == url.standardizedFileURL.path }
                    return false
                } ?? false
            }
        }
        // The pictures a document refers to by a relative path (BUG-061): the project folder and the folder of each open document.
        let documentFiles = context.coordinator.documentFiles
        documentFiles.allowedRoots = { [weak project, weak tabs] in
            MainActor.assumeIsolated {
                guard let project, let tabs else { return [] }
                return DocumentFiles.roots(project: project.root,
                                           documents: tabs.openTabs.filter(\.isFileBacked).map(\.url))
            }
        }

        let config = WebHost.makeConfiguration(content: .init(
            handlers: [.message("bridge", context.coordinator.bridge.messages)],
            urlSchemeHandlers: [(DataFileSchemeHandler.scheme, dataFiles), (DocumentFileSchemeHandler.scheme, documentFiles),
                                (PrototypeSchemeHandler.scheme, EditorPage.resourceHandler(root: context.coordinator.editorResourceBaseURL))]))
        let webView = WebHost.makeWebView(configuration: config)
        webView.setValue(false, forKey: "drawsBackground")
        webView.navigationDelegate = context.coordinator
        context.coordinator.webView = webView

        // Read the HTML template and inject the current theme
        if let htmlURL = Bundle.main.url(forResource: "index", withExtension: "html", subdirectory: "Editor") ??
           Bundle.main.url(forResource: "index", withExtension: "html"),
           var html = try? String(contentsOf: htmlURL, encoding: .utf8) {
            html = html.replacingOccurrences(of: "data-preset=\"classic-dark\" data-theme=\"dark\"", with: windowTheme.htmlAttributes)
            context.coordinator.editorHTML = html
        }

        context.coordinator.uiScale = fontScale
        // Always load the editor from the app bundle so local vendor assets resolve reliably.
        context.coordinator.loadEditorPage()

        return webView
    }

    func updateNSView(_ webView: WKWebView, context: Context) {
        let coordinator = context.coordinator

        // Load content when tab changes
        if let tab = tabs.activeTab {
            coordinator.pendingTab = tab
            coordinator.loadContentIfNeeded(tab.content, documentURL: tab.url, tab: tab)
        }

        // Update theme
        coordinator.setTheme(windowTheme.webArguments)
        coordinator.setUIScale(fontScale)
        coordinator.setWorkspaceTransparency(workspaceTransparency)
    }

    func makeCoordinator() -> Coordinator {
        Coordinator(self)
    }

    // MARK: - Coordinator

    class Coordinator: NSObject, WKNavigationDelegate {
        let parent: EditorView
        let bridge = WebViewBridge()
        /// Serves the pictures a document refers to; the editor page and the PDF export both use it.
        let documentFiles = DocumentFileSchemeHandler()
        weak var webView: WKWebView?

        var editorHTML: String?
        fileprivate let editorResourceBaseURL: URL
        private var currentDocumentBaseURL: URL?
        private var lastLoadedContent: String = ""
        private var lastLoadedDocumentURL: URL?
        /// Tab whose document the page shows. The page names it in its messages (BUG-031), so a tab that
        /// replaces another with the same file and text (closed and reopened) must reload to take the id.
        private var lastLoadedTabID: UUID?
        /// File whose content is in the code viewer, and a line to reveal once it is.
        private var currentCodeURL: URL?
        private var pendingCodeReveal: (url: URL, line: Int, endLine: Int?)?
        private var currentLineRevealURL: URL?
        private var lastTheme: WebThemeArguments?
        private var isEditorReady = false
        private var pendingContent: String?
        private var pendingDocumentURL: URL?
        /// Cache of the last `OpenTab` requested by `updateNSView` — read by
        /// `webView(_:didFinish:)` (the second `loadContentIfNeeded` call site) so it
        /// can route by `tab.kind` instead of falling back to the file-only path.
        var pendingTab: OpenTab?
        private let notificationObservers = NotificationObservers()

        // MARK: Insight subscription state (Recursive Insight v2, Task 7)

        /// Combine subscriptions for the currently routed insight session. Cleared on
        /// every kind switch (and on switch to a different insight session) to avoid
        /// retain cycles and stale forwarding.
        var insightCancellables = Set<AnyCancellable>()
        /// Listens for the close of an insight tab; kept while the page lives, whatever tab is shown (the blobs outlive the tab).
        private var insightBlobRelease: AnyCancellable?
        /// Re-renders the Architecture tab whenever `ArchitectureStore` changes.
        private var architectureCancellable: AnyCancellable?
        /// Which X-Ray the subscription above follows ("" = the project's).
        private weak var architectureStore: ArchitectureStore?
        private var architectureScope = ""
        private var architectureOperationsRoot: String?
        /// Pushes margin notes for the file in the code viewer.
        private var codeNotesCancellable: AnyCancellable?
        /// Pushes the progress of the AI job working on the research map the page shows.
        private var researchMapJobsCancellable: AnyCancellable?
        /// The job progress last pushed for the map on screen, so an unchanged job is not pushed again.
        private var lastPushedJob: (tab: UUID, info: ResearchMap.JobInfo?)?
        /// id (uuidString) of the insight session the coordinator is currently subscribed
        /// to. nil for `.file` tabs. Used to early-return on duplicate `loadContentIfNeeded`
        /// calls for the same insight session.
        var currentInsightSessionId: String?
        /// Per-section forwarded length (Swift `String.count`) — keyed by
        /// `InsightSection.id`. The next `$currentNodeSections` emission forwards
        /// only `String(buffer.dropFirst(lastForwardedSectionLength[id, default: 0]))`
        /// for each section. Cleared on every `$skeleton` emission (skeleton replace
        /// = new node = new section ids). Per-key shrink-detection: if the section's
        /// buffer becomes shorter than the cursor (retry path replaced the buffer),
        /// the cursor is reset to 0 and the whole new buffer is forwarded.
        var lastForwardedSectionLength: [String: Int] = [:]

        init(_ parent: EditorView) {
            self.parent = parent
            self.editorResourceBaseURL = Self.resolveEditorResourceBaseURL()
            super.init()
            bridge.delegate = self

            // NotificationCenter delivers these callbacks on the main queue. Extract value data before
            // entering the main actor; no Notification or mutable userInfo crosses the boundary.
            notificationObservers.observe(.performPDFExport) { [weak self] notification in
                let scope = notification.userInfo?[Notification.workspaceKey] as? ObjectIdentifier
                let fileName = notification.object as? String ?? "document.pdf"
                MainActor.assumeIsolated {
                    guard let self, self.parent.window.map({ scope == ObjectIdentifier($0) }) == true else { return }
                    self.exportPDF(fileName: fileName)
                }
            }

            notificationObservers.observe(.scrollToHeading) { [weak self] notification in
                let scope = notification.userInfo?[Notification.workspaceKey] as? ObjectIdentifier
                let headingID = notification.object as? String
                MainActor.assumeIsolated {
                    guard let self, self.parent.window.map({ scope == ObjectIdentifier($0) }) == true,
                          let headingID else { return }
                    self.scrollToHeading(headingID)
                }
            }

            notificationObservers.observe(.revealCodeLine) { [weak self] notification in
                let scope = notification.userInfo?[Notification.workspaceKey] as? ObjectIdentifier
                let url = notification.userInfo?["url"] as? URL
                let line = notification.userInfo?["line"] as? Int
                let endLine = notification.userInfo?["endLine"] as? Int
                MainActor.assumeIsolated {
                    guard let self, self.parent.window.map({ scope == ObjectIdentifier($0) }) == true,
                          let url, let line else { return }
                    self.pendingCodeReveal = (url.standardizedFileURL, line, endLine)
                    self.applyPendingCodeReveal()
                }
            }

            notificationObservers.observe(.revealStructure) { [weak self] notification in
                let scope = notification.userInfo?[Notification.workspaceKey] as? ObjectIdentifier
                let url = (notification.userInfo?["url"] as? URL)?.standardizedFileURL
                let path = notification.userInfo?["path"] as? String
                let line = notification.userInfo?["line"] as? Int
                MainActor.assumeIsolated {
                    guard let self, self.parent.window.map({ scope == ObjectIdentifier($0) }) == true,
                          let webView = self.webView, let url, url == self.currentLineRevealURL,
                          let path, let line else { return }
                    self.bridge.revealStructure(pathJSON: path, line: line, in: webView)
                }
            }

            notificationObservers.observe(.codeNavEvent) { [weak self] notification in
                let source = notification.object.map { ObjectIdentifier($0 as AnyObject) }
                let url = notification.userInfo?["url"] as? URL
                let json = notification.userInfo?["json"] as? String
                MainActor.assumeIsolated {
                    guard let self, source == ObjectIdentifier(self.parent.codeXRay.codeNav),
                          let webView = self.webView, let url, url == self.currentCodeURL,
                          let json else { return }
                    self.bridge.sendCodeNavEvent(json, in: webView)
                }
            }

            notificationObservers.observe(.scrollToText) { [weak self] notification in
                let scope = notification.userInfo?[Notification.workspaceKey] as? ObjectIdentifier
                let text = notification.object as? String
                let heading = notification.userInfo?["heading"] as? Bool ?? false
                MainActor.assumeIsolated {
                    guard let self, self.parent.window.map({ scope == ObjectIdentifier($0) }) == true,
                          let text else { return }
                    self.scrollToText(text, heading: heading)
                }
            }

        }

        // MARK: - Page Loading

        /// Load the editor HTML from the app bundle so bundled vendor assets remain available.
        func loadEditorPage() {
            guard let webView = webView, let html = editorHTML else { return }
            isEditorReady = false
            architectureCancellable = nil
            lastLoadedContent = ""
            // The page starts at the current interface scale, so its chrome never flashes at 100%.
            appliedUIScale = uiScale
            // The page's policy takes the Insight nonce here; a page that cannot take it loads without one (FU-26).
            let prepared = EditorPage.prepare(html)
            let page = prepared.html
                .replacingOccurrences(of: "<html lang=\"en\"", with: "<html lang=\"en\" style=\"--ui-scale: \(Double(uiScale))\"")
            // This window's own text size and panel widths injected at documentStart via WKUserScript (`EditorWindowPrefs`, `FU-10`)
            // so index.html needs no inline <script> injection.
            let windowUI = parent.windowUI
            var own: [String: String] = [:]
            for key in EditorWindowPrefs.keys {
                if let value = windowUI.existing(Setting.editorPref(key)) { own[key] = value }
            }
            let prefsScript = WKUserScript(
                source: EditorWindowPrefs.script(values: own),
                injectionTime: .atDocumentStart,
                forMainFrameOnly: true
            )
            webView.configuration.userContentController.removeAllUserScripts()
            // The contract goes in first: `mvBridge.send` validates every message against it (AR-28).
            webView.configuration.userContentController.addUserScript(bridge.messages.contract.userScript)
            webView.configuration.userContentController.addUserScript(prefsScript)
            // The editor bundle's early section applies the theme before the first paint.
            // Its guarded copy at the end of the page keeps the remaining classic scripts in order.
            let bundleURL = editorResourceBaseURL.appendingPathComponent("js/editor.bundle.js")
            if let bundle = try? String(contentsOf: bundleURL, encoding: .utf8),
               let end = bundle.range(of: "/*! MARKVIEW_EDITOR_EARLY_END */") {
                webView.configuration.userContentController.addUserScript(WKUserScript(
                    source: String(bundle[..<end.lowerBound]), injectionTime: .atDocumentStart, forMainFrameOnly: true
                ))
            }
            if let nonce = prepared.nonce {
                webView.configuration.userContentController.addUserScript(WKUserScript(
                    source: EditorPage.nonceScript(nonce),
                    injectionTime: .atDocumentStart,
                    forMainFrameOnly: true
                ))
            }
            webView.loadHTMLString(page, baseURL: EditorPage.resourceBaseURL)
        }

        // MARK: - WKNavigationDelegate

        func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
            isEditorReady = true
            // Probe: did the inline <script> in index.html actually execute and
            // define our v2 functions? Result is independent of any bridge call.
            let probeJS = """
            (function() {
                try {
                    var scripts = Array.from(document.scripts).map(function(s, i) {
                        return { i: i, src: s.src || '', tlen: s.textContent ? s.textContent.length : 0, type: s.type || '' };
                    });
                    var inlineScripts = scripts.filter(function(s) { return s.tlen > 0; });
                    return JSON.stringify({
                        bridgeAvailable: !!(window.webkit && window.webkit.messageHandlers && window.webkit.messageHandlers.bridge),
                        loadInsightSkeleton: typeof window.loadInsightSkeleton,
                        setContent: typeof window.setContent,
                        scriptCount: scripts.length,
                        inlineScriptCount: inlineScripts.length,
                        inlineScriptTotalLen: inlineScripts.reduce(function(a,s){return a+s.tlen;}, 0),
                        firstInlineLen: inlineScripts[0] ? inlineScripts[0].tlen : 0,
                        firstInlineHead: inlineScripts[0] ? document.scripts[inlineScripts[0].i].textContent.substr(0, 200) : '',
                        readyState: document.readyState,
                        href: location.href,
                        bodyLen: document.body ? document.body.innerHTML.length : -1,
                        htmlLen: document.documentElement ? document.documentElement.outerHTML.length : -1
                    });
                } catch (e) { return 'probe-threw: ' + String(e); }
            })()
            """
            webView.evaluateJavaScript(probeJS) { result, error in
                if let error = error {
                    WebViewBridge.logInsightDiag("didFinish PROBE error=\(error.localizedDescription)")
                } else {
                    WebViewBridge.logInsightDiag("didFinish PROBE result=\(String(describing: result).prefix(600))")
                }
            }
            // Load any pending content
            if let content = pendingContent {
                let docURL = pendingDocumentURL
                let tab = pendingTab
                pendingContent = nil
                pendingDocumentURL = nil
                // pendingTab intentionally retained — `updateNSView` re-writes it on
                // every redraw and subsequent `loadContentIfNeeded` calls read it.
                loadContentIfNeeded(content, documentURL: docURL, tab: tab)
            }
        }

        func webView(_ webView: WKWebView,
                      decidePolicyFor navigationAction: WKNavigationAction,
                      decisionHandler: @escaping @MainActor (WKNavigationActionPolicy) -> Void) {
            guard let url = navigationAction.request.url else {
                decisionHandler(.allow)
                return
            }

            // Allow programmatic loads (initial page load, evaluateJavaScript, etc.)
            if navigationAction.navigationType == .other {
                decisionHandler(.allow)
                return
            }

            let scheme = url.scheme?.lowercased() ?? ""

            // Fragment-only navigation (anchor links within the page)
            if url.fragment != nil, url.path == webView.url?.path {
                decisionHandler(.allow)
                return
            }

            // Local .md/.canvas file links → open in a new tab
            if scheme == "file" {
                if let citationID = PDFCitationLink.citationID(in: url.fragment) {
                    decisionHandler(.cancel)
                    Task { @MainActor in
                        self.parent.window?.openPDFCitation(id: citationID, fromNote: self.parent.tabs.activeTab?.url)
                    }
                    return
                }
                if FileType.isOpenable(url) {
                    decisionHandler(.cancel)
                    Task { @MainActor in
                        self.parent.window?.openFile(url, lineFragment: url.fragment)
                    }
                    return
                }
                // Other local files → open in Finder/default app
                decisionHandler(.cancel)
                NSWorkspace.shared.open(url)
                return
            }

            // External links → open in default browser
            if scheme == "http" || scheme == "https" || scheme == "mailto" {
                decisionHandler(.cancel)
                NSWorkspace.shared.open(url)
                return
            }

            // Everything else → cancel for safety
            decisionHandler(.cancel)
        }

        // MARK: - Content Management

        func loadContentIfNeeded(_ markdown: String, documentURL: URL? = nil, tab: OpenTab? = nil) {
            guard let webView = webView else { return }

            guard isEditorReady else {
                pendingContent = markdown
                pendingDocumentURL = documentURL
                // pendingTab is set by updateNSView; webView(_:didFinish:) will read it.
                return
            }

            // Route by tab kind. `.insight` branches early — completely bypasses the
            // standard markdown loading pipeline (no setDocumentBase, no image resolve,
            // no setContent). `.file` (or no tab — initial-load fallback) flows through
            // the existing path unchanged.
            let kind: TabKind = tab?.kind ?? .file
            currentLineRevealURL = nil
            switch kind {
            case .insight(let session):
                currentCodeURL = nil
                architectureCancellable = nil
                if let script = JS.sequence(["window.leaveCodeView", "window.leaveArchitectureView", "window.leaveDataView"].map { JS.call($0, ifDefined: true) }) {
                    webView.evaluateJavaScript(script)
                }
                lastLoadedTabID = nil
                bridge.clearDocument(in: webView)
                routeInsight(session: session, webView: webView)
                return
            case .architecture(let scope):
                routeArchitecture(scope: scope, webView: webView)
                return
            case .terminal, .image, .pdf, .archive, .tool, .github, .browser, .prototype, .uiStudio, .cockpit:
                // Drawn over the editor (TerminalTabView, ImageViewerView, GitHub views); it keeps its content.
                return
            case .data:
                guard let documentURL else { return }
                if tab?.notesView == true {
                    currentLineRevealURL = documentURL.standardizedFileURL
                    break
                }
                currentCodeURL = nil
                architectureCancellable = nil
                let loadKey = "data\u{1}\(tab?.dataRevision ?? 0)"
                guard loadKey != lastLoadedContent || documentURL.standardizedFileURL != lastLoadedDocumentURL
                        || tab?.id != lastLoadedTabID else { return }
                let reload = documentURL.standardizedFileURL == lastLoadedDocumentURL
                lastLoadedContent = loadKey
                lastLoadedDocumentURL = documentURL.standardizedFileURL
                lastLoadedTabID = tab?.id
                bridge.loadDataContent(documentURL, fileType: FileType.from(url: documentURL).rawValue, reload: reload,
                                       documentID: tab?.id, into: webView)
                return
            case .file:
                currentLineRevealURL = documentURL?.standardizedFileURL
                architectureCancellable = nil
                // If we were previously routed to an insight session, drop those subs
                // before falling back to the file pipeline (avoid leaking + stale forward).
                if currentInsightSessionId != nil {
                    insightCancellables.removeAll()
                    currentInsightSessionId = nil
                    lastForwardedSectionLength.removeAll()
                }
            }

            if let documentURL {
                let documentBaseURL = documentURL.deletingLastPathComponent()
                if currentDocumentBaseURL != documentBaseURL {
                    currentDocumentBaseURL = documentBaseURL
                    bridge.setDocumentBase(documentBaseURL, in: webView)
                }
            }

            // The mode is part of the key: switching a document to its notes view (or back)
            // reloads even though the text is the same.
            let fileType = documentURL.map { FileType.from(url: $0) } ?? .markdown
            let asNotes = tab?.notesView == true
            let loadKey = asNotes ? "notes\u{1}" + markdown : markdown
            guard loadKey != lastLoadedContent || documentURL?.standardizedFileURL != lastLoadedDocumentURL
                    || tab?.id != lastLoadedTabID else {
                applyPendingCodeReveal()
                return
            }
            // A research map already on screen is not reloaded when its text changes (an AI job added nodes, the
            // file changed on disk): the page gets a new snapshot and keeps its selection and view (DEC-009).
            if fileType == .markdown, !asNotes, let tab, tab.id == lastLoadedTabID,
               documentURL?.standardizedFileURL == lastLoadedDocumentURL,
               ResearchMap.isMap(lastLoadedContent), ResearchMap.isMap(markdown) {
                lastLoadedContent = loadKey
                bridge.setResearchMap(parent.research.snapshotJSON(text: markdown, file: tab.url),
                                      documentID: tab.id, in: webView)
                followResearchMapJobs()
                return
            }
            lastLoadedContent = loadKey
            lastLoadedDocumentURL = documentURL?.standardizedFileURL
            lastLoadedTabID = tab?.id

            // Route by file type
            currentCodeURL = nil
            if fileType == .code || asNotes, let documentURL {
                let language = FileType.sourceLanguage(for: documentURL)
                let returnLabel = asNotes && fileType != .code ? (fileType == .markdown ? "Document" : "Viewer") : ""
                bridge.loadCodeContent(.init(content: markdown, language: language,
                                             fileName: documentURL.lastPathComponent, returnLabel: returnLabel),
                                       documentID: tab?.id, into: webView)
                currentCodeURL = documentURL.standardizedFileURL
                applyPendingCodeReveal()
                routeCodeNotes(url: documentURL, webView: webView)
                return
            }
            if fileType != .markdown {
                bridge.loadStructuredContent(markdown, fileType: fileType.rawValue, documentID: tab?.id, into: webView) {}
                applyPendingCodeReveal()
                return
            }

            // The text goes to the editor exactly as it is on disk. The pictures it refers to by a relative path are
            // served to the page by `documentFiles` (BUG-061); inlining them here made the tab look modified and a save wrote them into the file.
            bridge.loadContent(markdown, documentID: tab?.id, into: webView) {}
            applyPendingCodeReveal()
        }

        /// Follows the job list while a research map is on screen: the step the assistant is on changes
        /// without the file changing, and the map view shows it.
        func followResearchMapJobs() {
            guard researchMapJobsCancellable == nil else { return }
            researchMapJobsCancellable = parent.research.jobs.$jobs
                .throttle(for: .milliseconds(500), scheduler: DispatchQueue.main, latest: true)
                .sink { [weak self] _ in
                    guard let self, let webView = self.webView, let id = self.lastLoadedTabID,
                          ResearchMap.isMap(self.lastLoadedContent),
                          let current = self.parent.tabs.openTabs.first(where: { $0.id == id }) else { return }
                    // The text of the map reaches the page when the file changes; this push is for the job's own
                    // progress (its step and start), so it is sent only when that changed.
                    let info = self.parent.research.jobs.mapJobInfo(for: current.url)
                    guard self.lastPushedJob?.tab != id || self.lastPushedJob?.info != info else { return }
                    self.lastPushedJob = (id, info)
                    self.bridge.setResearchMap(self.parent.research.snapshotJSON(text: current.content, file: current.url),
                                               documentID: id, in: webView)
                }
        }

        /// Load cached notes for the code file and keep the margin panel in sync.
        private func routeCodeNotes(url: URL, webView: WKWebView) {
            let codeXRay = parent.codeXRay
            codeXRay.prepareCodeNotes(for: url)
            // Notes change with the explanation and with the selected pull request (X-Ray).
            // The Audit's marks change with a check, with the rules and with what the person ignored.
            let audit = parent.audit
            bridge.setCodeAudit(audit.editorMarksJSON(for: parent.project.relativePath(of: url)), in: webView)
            codeNotesCancellable = codeXRay.codeExplain.$revision.map { _ in () }
                .merge(with: codeXRay.architecture.$revision.map { _ in () })
                .merge(with: audit.$run.map { _ in () })
                .merge(with: audit.$settings.map { _ in () })
                .debounce(for: .milliseconds(120), scheduler: DispatchQueue.main)
                .sink { [weak self, weak webView] _ in
                    guard let self, let webView, let current = self.currentCodeURL else { return }
                    self.bridge.setCodeNotes(self.parent.codeXRay.codeNotesJSON(for: current), in: webView)
                    self.bridge.setCodeAudit(self.parent.audit.editorMarksJSON(for: self.parent.project.relativePath(of: current)), in: webView)
                }
        }

        /// Show an X-Ray tab (the project's or a folder's) and keep it in sync with its store.
        private func routeArchitecture(scope: String, webView: WKWebView) {
            currentCodeURL = nil
            lastLoadedContent = ""   // a file opened afterwards must reload into the editor
            let store = parent.codeXRay.xrayStore(for: scope)
            let operations = scope.isEmpty ? parent.window?.projectOperations : nil
            if architectureCancellable == nil || architectureScope != scope || architectureOperationsRoot != operations?.root.path || architectureStore !== store {
                architectureCancellable?.cancel()
                architectureStore = store
                if let script = JS.call("window.leaveDataView", ifDefined: true) { webView.evaluateJavaScript(script) }
                lastLoadedTabID = nil
                bridge.clearDocument(in: webView)
                architectureScope = scope
                architectureOperationsRoot = operations?.root.path
                var rendering: Task<Void, Never>?
                let content = store.$revision
                    .debounce(for: .milliseconds(30), scheduler: DispatchQueue.main)
                    .sink { [weak self, weak webView, weak store] _ in
                        guard let self, let webView, let store else { return }
                        rendering?.cancel()
                        rendering = Task {
                            let json = await store.payloadJSON(mode: XRayScope.mode(scope: scope))
                            guard !Task.isCancelled else { return }
                            self.bridge.showArchitecture(json, in: webView)
                            self.bridge.setProcessState(store.processes.state, root: store.rootPath, in: webView)
                            self.bridge.setOrganismState(store.organism.editorState, root: store.rootPath, in: webView)
                        }
                    }
                // Analysis progress changes with every file the assistant reads: send it
                // on its own, at most a few times a second.
                let progress = store.$progress
                    .throttle(for: .milliseconds(250), scheduler: DispatchQueue.main, latest: true)
                    .sink { [weak self, weak webView, weak store] _ in
                        guard let self, let webView, let store else { return }
                        self.bridge.setArchitectureProgress(store.progressJSON(), in: webView)
                    }
                let processChanges = store.processes.$revision
                    .dropFirst()
                    .debounce(for: .milliseconds(8), scheduler: DispatchQueue.main)
                    .sink { [weak self, weak store, weak webView] _ in
                        guard let self, let store, let webView else { return }
                        self.bridge.setProcessState(store.processes.state, root: store.rootPath, in: webView)
                    }
                let organismChanges = store.organism.$revision
                    .dropFirst()
                    .debounce(for: .milliseconds(16), scheduler: DispatchQueue.main)
                    .sink { [weak self, weak store, weak webView] _ in
                        guard let self, let store, let webView else { return }
                        self.bridge.setOrganismState(store.organism.editorState, root: store.rootPath, in: webView)
                    }
                let organismSearchChanges = store.organism.$contentSearchRevision
                    .dropFirst()
                    .receive(on: DispatchQueue.main)
                    .sink { [weak self, weak store, weak webView] _ in
                        guard let self, let store, let webView else { return }
                        self.bridge.setOrganismContentSearch(store.organism.contentSearch, root: store.rootPath, in: webView)
                    }
                let operationChanges = operations?.$revision
                    .receive(on: DispatchQueue.main)
                    .sink { [weak self, weak webView, weak operations] _ in
                        guard let self, let webView, let operations else { return }
                        self.bridge.setProjectOperations(operations.payloadJSON(), in: webView)
                    }
                architectureCancellable = AnyCancellable {
                    content.cancel(); progress.cancel(); processChanges.cancel(); organismChanges.cancel(); organismSearchChanges.cancel(); rendering?.cancel(); operationChanges?.cancel()
                }
            }
        }

        /// Send a queued line reveal once its file is loaded in the editor.
        private func applyPendingCodeReveal() {
            guard let reveal = pendingCodeReveal, let webView,
                  reveal.url == currentLineRevealURL else { return }
            pendingCodeReveal = nil
            if reveal.url == currentCodeURL {
                bridge.revealCodeLine(reveal.line, endLine: reveal.endLine, in: webView)
            } else {
                bridge.revealDocumentLine(reveal.line, in: webView)
            }
        }

        // MARK: - Insight routing (Recursive Insight v2, Task 7)

        /// Route an `.insight` tab to the bridge using the v2 protocol: subscribe to
        /// `session.$skeleton`, `$currentNodeSections`, `$lastError`, `$statusMessage`
        /// and forward to the corresponding `bridge.*` setters. Idempotent: re-rendering
        /// the same session is a no-op (subscriptions are kept). All sinks capture
        /// `[weak self, weak session, weak webView]` to preserve no-retain-cycle invariant.
        private func routeInsight(session: InsightSession, webView: WKWebView) {
            let sessionId = session.id.uuidString

            WebViewBridge.logInsightDiag("routeInsight ENTRY sid=\(sessionId.prefix(8)) currentSid=\(self.currentInsightSessionId?.prefix(8) ?? "nil") skeletonAtEntry=\(session.skeleton == nil ? "nil" : "PRESENT(\(session.skeleton!.sections.count) sections)")")

            // Same session as before — already subscribed and streaming. No-op.
            if currentInsightSessionId == sessionId {
                WebViewBridge.logInsightDiag("routeInsight EARLY-RETURN: same sessionId — subscriptions already wired")
                return
            }

            // Different session (or first .insight after .file) — drop old subs, reset
            // state. The `$skeleton` subscription's first non-nil emission will paint
            // the iframe; if the skeleton is already present it replays on subscribe.
            insightCancellables.removeAll()
            currentInsightSessionId = sessionId
            lastForwardedSectionLength.removeAll()
            // Invalidate file-side dedupe so a subsequent switch back to a .file tab
            // is forced to re-render from scratch (the WebView's content is now insight).
            lastLoadedContent = ""
            currentDocumentBaseURL = nil

            // The coordinator's ordered close (Decision 11 §4, step 1) asks this page to revoke the session's blob URLs
            // BEFORE `await session.cancel()` allows new Combine emissions. The page listens until it is gone; once its web view
            // is gone, closing the tab frees the blobs anyway.
            insightBlobRelease = self.parent.insight.blobReleases.sink { [weak self] in self?.releaseInsightBlobs() }

            // Skeleton paint. compactMap drops the initial `nil` (T6 init) so the
            // iframe srcdoc is built only when a real skeleton is available. Reset
            // `lastForwardedSectionLength` BEFORE forwarding so the next
            // `$currentNodeSections` emission computes deltas from 0 against the new
            // section ids (skeleton replace = new node = new section keys).
            WebViewBridge.logInsightDiag("routeInsight SUBSCRIBE \\$skeleton sid=\(sessionId.prefix(8))")
            session.$skeleton
                .compactMap { $0 }
                .receive(on: DispatchQueue.main)
                .sink { [weak self, weak session, weak webView] skeleton in
                    WebViewBridge.logInsightDiag("\\$skeleton SINK FIRED — self=\(self == nil ? "nil" : "ok") session=\(session == nil ? "nil" : "ok") webView=\(webView == nil ? "nil" : "ok") sections=\(skeleton.sections.count)")
                    guard let self = self,
                          let session = session,
                          let webView = webView else {
                        WebViewBridge.logInsightDiag("\\$skeleton SINK aborted by guard")
                        return
                    }
                    self.lastForwardedSectionLength.removeAll()
                    let nodeId = session.currentNode()?.id.uuidString ?? ""
                    let crumbs = session.breadcrumbs().map { ($0.id.uuidString, $0.title) }
                    WebViewBridge.logInsightDiag("\\$skeleton SINK calling bridge.loadInsightSkeleton sid=\(session.id.uuidString.prefix(8)) nid=\(nodeId.prefix(8)) crumbs=\(crumbs.count)")
                    self.bridge.loadInsightSkeleton(
                        skeleton: skeleton,
                        sessionId: session.id.uuidString,
                        nodeId: nodeId,
                        breadcrumbs: crumbs,
                        into: webView
                    )
                }
                .store(in: &insightCancellables)

            // Per-section streaming deltas. dropFirst() because @Published replays the
            // current dict on subscribe — at session-route time it's either empty or
            // already mid-stream; in either case the skeleton subscription drives the
            // initial paint and we only want subsequent appends here.
            //
            // Per-key delta: for each section, compute the suffix not yet forwarded.
            // Shrink-detection (retry path may replace `buffer` with a shorter retry
            // value): if `state.buffer.count < lastLen` reset cursor to 0 and forward
            // the whole new buffer.
            // No dropFirst() — at subscribe time the @Published value may
            // already contain restored sectionStates (snapshot path) whose
            // buffers must be flushed to the iframe immediately. The empty
            // initial dict is filtered inside the sink (loop over empty
            // dict is a no-op anyway).
            session.$currentNodeSections
                .receive(on: DispatchQueue.main)
                .sink { [weak self, weak session, weak webView] sections in
                    guard let self = self,
                          let session = session,
                          let webView = webView else { return }
                    if sections.isEmpty { return }
                    let sid = session.id.uuidString
                    for (sectionId, state) in sections {
                        // FAILED sections with empty buffer → replace skeleton-
                        // loaders with an error placeholder + retry button.
                        // We use the existing updateInsightSection chunk path
                        // so the iframe's flush mechanism picks it up.
                        if state.status == .failed && state.buffer.isEmpty {
                            // Only send once per failed section.
                            if self.lastForwardedSectionLength[sectionId, default: 0] >= 1 { continue }
                            let escapedId = sectionId.replacingOccurrences(of: "\"", with: "&quot;")
                            let placeholder = """
                            <div style="padding:14px 16px;border-left:4px solid #ef4444;background:#fef2f2;border-radius:4px;font-size:13px;">
                                <strong>⚠️ Section failed to generate</strong>
                                <p style="margin:6px 0 8px;color:#7f1d1d;">The LLM call for this section failed (likely transient network/TLS error).</p>
                                <button data-retry-section="\(escapedId)" style="background:#ef4444;color:#fff;border:none;border-radius:4px;padding:6px 12px;font-size:12px;cursor:pointer;">↻ Retry this section</button>
                            </div>
                            """
                            self.lastForwardedSectionLength[sectionId] = 1
                            self.bridge.updateInsightSection(
                                sessionId: sid,
                                sectionId: sectionId,
                                htmlChunk: placeholder,
                                into: webView
                            )
                            continue
                        }
                        let bufferLen = state.buffer.count
                        var lastLen = self.lastForwardedSectionLength[sectionId, default: 0]
                        if bufferLen < lastLen {
                            // Shrink: retry replaced the buffer with a shorter value.
                            lastLen = 0
                        }
                        if bufferLen <= lastLen { continue }
                        let delta = String(state.buffer.dropFirst(lastLen))
                        if delta.isEmpty { continue }
                        self.lastForwardedSectionLength[sectionId] = bufferLen
                        self.bridge.updateInsightSection(
                            sessionId: sid,
                            sectionId: sectionId,
                            htmlChunk: delta,
                            into: webView
                        )
                    }
                }
                .store(in: &insightCancellables)

            // Error forwarding. Use the session's lastErrorRetryable flag
            // (Decision 11 §3) — non-retryable errors (noAPIKey, parse failures, 4xx,
            // a response over the size cap) must NOT show a [Retry] affordance in JS.
            session.$lastError
                .compactMap { $0 }
                .receive(on: DispatchQueue.main)
                .sink { [weak self, weak session, weak webView] errorMsg in
                    guard let self = self,
                          let session = session,
                          let webView = webView else { return }
                    self.bridge.setInsightError(
                        sessionId: session.id.uuidString,
                        message: errorMsg,
                        retryable: session.lastErrorRetryable,
                        into: webView
                    )
                }
                .store(in: &insightCancellables)

            // Status bar updates. Filter empty strings INSIDE the sink (rather
            // than .dropFirst()) so the very first non-empty status — which is
            // the "Phase 1: analyzing N files…" message published by
            // generateRoot — is always delivered. With .dropFirst() there was
            // a race: if generateRoot ran before this sink subscribed, the
            // current value at subscribe time was the Phase-1 message, and
            // .dropFirst() then swallowed it, leaving the user with NO visible
            // progress until Phase 1 finished (~60 s).
            session.$statusMessage
                .receive(on: DispatchQueue.main)
                .sink { [weak self, weak session, weak webView] status in
                    guard let self = self,
                          let session = session,
                          let webView = webView else { return }
                    if status.isEmpty { return } // skip the @Published empty initial value
                    let phase = Self.derivePhaseTag(from: status)
                    self.bridge.setInsightStatus(
                        sessionId: session.id.uuidString,
                        message: status,
                        phase: phase,
                        into: webView
                    )
                }
                .store(in: &insightCancellables)
        }

        /// Coarse status-phase tag derived from `InsightSession.statusMessage`. The
        /// parent JS uses this for status-bar tinting; loose match is fine because
        /// T6 emits a small set of canonical messages (see InsightSession.swift).
        private static func derivePhaseTag(from message: String) -> String {
            let lower = message.lowercased()
            if lower.contains("phase 1") { return "phase-1" }
            if lower.contains("phase 2") { return "phase-2" }
            if lower.hasPrefix("ready") { return "ready" }
            // Final/restored states — also drop the iframe "Initializing..."
            // banner.
            if lower.contains("complete") || lower.contains("restored from cache") || lower.contains("loaded from cache") {
                return "ready"
            }
            return ""
        }

        /// Interface text scale for the editor chrome (toolbars, panels, AI answers).
        var uiScale: CGFloat = 1
        private var appliedUIScale: CGFloat?

        func setUIScale(_ scale: CGFloat) {
            uiScale = scale
            guard let webView = webView, isEditorReady, scale != appliedUIScale else { return }
            appliedUIScale = scale
            if let script = JS.call("window.mvSetUIScale", args: [Double(scale)], ifDefined: true) { webView.evaluateJavaScript(script) }
        }

        var workspaceTransparency: Double = 0
        func setWorkspaceTransparency(_ value: Double) {
            workspaceTransparency = value.isFinite ? min(0.7, max(0, value)) : 0
            guard let webView = webView, isEditorReady else { return }
            if let script = JS.call("document.documentElement.classList.toggle", args: ["workspace-transparent", workspaceTransparency > 0]) {
                webView.evaluateJavaScript(script)
            }
        }

        func setTheme(_ arguments: WebThemeArguments) {
            guard let webView = webView, isEditorReady, arguments != lastTheme else { return }
            lastTheme = arguments
            bridge.setTheme(arguments, in: webView)
        }

        func scrollToHeading(_ headingId: String) {
            guard let webView = webView else { return }
            bridge.scrollToHeading(headingId, in: webView)
        }

        /// Scroll to `text` in the document; `heading` matches heading text only (wikilinks),
        /// so a table of contents that repeats the heading is skipped.
        func scrollToText(_ text: String, heading: Bool = false) {
            guard let webView = webView, isEditorReady,
                  let script = JS.call(heading ? "window.scrollToHeadingText" : "window.scrollToText", args: [text], ifDefined: true) else { return }
            webView.evaluateJavaScript(script, completionHandler: nil)
        }

        func exportPDF(fileName: String) {
            guard let webView = webView else { return }
            PDFExporter.exportPDF(from: webView, tab: pendingTab, fileName: fileName, documentFiles: documentFiles)
        }

        private static func resolveEditorResourceBaseURL() -> URL {
            if let htmlURL = Bundle.main.url(forResource: "index", withExtension: "html", subdirectory: "Editor") {
                return htmlURL.deletingLastPathComponent()
            }

            return Bundle.main.resourceURL ?? Bundle.main.bundleURL
        }
    }
}

// MARK: - WebViewBridge Delegate

extension EditorView.Coordinator: WebViewBridgeDelegate {
    func bridge(_ bridge: WebViewBridge, didUpdateContent content: String, documentID: UUID?) {
        Task { @MainActor in
            // Prevent re-sending: the reload check must see the text of the document on screen. Unsaved text of a
            // document the page was just switched away from (BUG-043) says nothing about it.
            if EditorDocumentRouting.reportsShownDocument(documentID: documentID, shown: self.lastLoadedTabID) {
                self.lastLoadedContent = content
            }
            self.parent.tabs.updateTabContent(content, documentID: documentID)
        }
    }

    func bridge(_ bridge: WebViewBridge, didExtractHeadings headings: [HeadingItem]) {
        Task { @MainActor in
            self.parent.tabs.updateActiveTabHeadings(headings)
        }
    }

    func bridge(_ bridge: WebViewBridge, didSelectHeading headingId: String) {
        Task { @MainActor in
            self.parent.tabs.updateActiveHeading(headingId)
        }
    }

    func bridge(_ bridge: WebViewBridge, didReceiveCodeAction action: String, payload: [String: Any]) {
        Task { @MainActor in
            if action == "notesView" {
                self.parent.window?.setNotesView(payload["show"] as? Bool ?? false,
                                                         explain: payload["explain"] as? Bool ?? false)
                return
            }
            guard let url = self.currentCodeURL else { return }
            self.parent.codeXRay.handleCodeAction(action, payload: payload, url: url)
        }
    }

    /// Runs what answers a request of the page (a picture for a node, a translation, a selection action) in the window's task bag: closing
    /// the window cancels it, and the bag lets it go when it ends (`AR-19`). Requests of one kind may overlap, so each run has a key of its own.
    private func startReply(_ kind: String, _ work: @escaping @MainActor () async -> Void) {
        // task: hops onto the main actor to put the run in the window's bag; this task itself never suspends
        Task { @MainActor in
            self.parent.taskBag.store(Task { await work() }, for: "editor-\(kind):\(UUID().uuidString)")
        }
    }

    func bridge(_ bridge: WebViewBridge, didReceiveResearchMapAction action: String, payload: [String: Any], documentID: UUID?) {
        startReply("research-map") { [weak self] in
            guard let self else { return }
            // A picture for a node is written off the main thread first; the page then gets the map as it is.
            var carried = ""
            var handled = action
            if action == "attachImage" {
                carried = await self.parent.research.attachImage(payload, documentID: documentID)
                handled = "snapshot"
            }
            guard let reply = self.parent.research.handleAction(handled, payload: payload, documentID: documentID, carriedNotice: carried),
                  let webView = self.webView else { return }
            // The tab now holds the new text: the page already has it, so the editor must not reload it (DEC-009).
            if let content = reply.content, EditorDocumentRouting.reportsShownDocument(documentID: documentID, shown: self.lastLoadedTabID) {
                self.lastLoadedContent = content
            }
            self.bridge.setResearchMap(reply.json, documentID: documentID, in: webView)
            self.followResearchMapJobs()
        }
    }

    func bridge(_ bridge: WebViewBridge, didReceiveArchitectureAction action: String, payload: [String: Any]) {
        Task { @MainActor in
            self.parent.codeXRay.handleArchitectureAction(action, payload: payload)
        }
    }

    /// The file a link to a local HTML page names, without its fragment and query; nil when there is no such file.
    private static func localPage(_ url: URL) -> URL? {
        let file = URL(fileURLWithPath: url.path).standardizedFileURL
        var isDirectory: ObjCBool = false
        guard FileManager.default.fileExists(atPath: file.path, isDirectory: &isDirectory), !isDirectory.boolValue else { return nil }
        return file
    }

    func bridge(_ bridge: WebViewBridge, didClickLink href: String) {
        Task { @MainActor in
            guard let url = URL(string: href) else { return }
            let scheme = url.scheme?.lowercased() ?? ""

            if scheme == "file" {
                if let citationID = PDFCitationLink.citationID(in: url.fragment) {
                    self.parent.window?.openPDFCitation(id: citationID, fromNote: self.parent.tabs.activeTab?.url)
                } else if FileType.isHTML(url), let page = Self.localPage(url) {
                    // A link to a local HTML page (a feature's preview) shows the page rendered, not its source.
                    self.parent.window?.openHTML(page)
                } else if FileType.isOpenable(url) {
                    self.parent.window?.openFile(url, lineFragment: url.fragment)
                } else {
                    NSWorkspace.shared.open(url)
                }
            } else if scheme == "http" || scheme == "https" || scheme == "mailto" {
                NSWorkspace.shared.open(url)
            } else if scheme == "markview-wikilink" {
                // [[Note#Heading]] — find the note in the open folder.
                let body = String(href.dropFirst("markview-wikilink:".count))
                let parts = body.split(separator: "#", maxSplits: 1).map { String($0).removingPercentEncoding ?? String($0) }
                self.parent.window?.openWikiLink(note: parts.first ?? "", heading: parts.count > 1 ? parts[1] : nil)
            }
        }
    }

    func bridge(_ bridge: WebViewBridge, didChangeEditorFontSize size: Double) {
        Task { @MainActor in self.parent.windowUI.set(size, for: Setting.editorTextSizeMirror) }
    }

    func bridge(_ bridge: WebViewBridge, didSetWindowPref key: String, value: String) {
        Task { @MainActor in self.parent.windowUI.set(value, for: Setting.editorPref(key)) }
    }

    func bridgeEditorReady(_ bridge: WebViewBridge) {
        Task { @MainActor in
            self.isEditorReady = true
            // Apply theme that was deferred while editor was loading
            self.setTheme(self.parent.windowTheme.webArguments)
            self.setUIScale(self.uiScale)
            self.setWorkspaceTransparency(self.workspaceTransparency)
            if let tab = self.parent.tabs.activeTab {
                self.pendingTab = tab
                self.loadContentIfNeeded(tab.content, documentURL: tab.url, tab: tab)
            }
        }
    }

    func bridgeSaveRequested(_ bridge: WebViewBridge, documentID: UUID?) {
        // Saves the tab whose document the page showed when it asked, which is not always the selected
        // tab (BUG-031). Insight tabs have their own Save flow (didRequestInsightSave) — the generic
        // save bridge must not touch them; `saveEditorDocument` skips every tab that is not file-backed.
        Task { @MainActor in
            self.parent.tabs.saveEditorDocument(documentID: documentID)
        }
    }

    func bridge(_ bridge: WebViewBridge, didRequestTranslation markdown: String, targetLang: String) {
        startReply("translation") { [weak self] in
            guard let self else { return }
            let error = await self.parent.translator.translate(markdown: markdown, targetLang: targetLang)
            // Only failures need reporting — success is visible as a new tab
            // filling in progressively.
            if let error, let webView = self.webView,
               let script = JS.call("window.showSelectionResult", args: ["Translation", error]) {
                _ = try? await webView.evaluateJavaScript(script)
            }
        }
    }

    func bridge(_ bridge: WebViewBridge, didRequestFeatureAction action: String, text: String, question: String) {
        Task { @MainActor in
            self.parent.flow.runFeatureAction(action, text: text, question: question)
        }
    }

    func bridge(_ bridge: WebViewBridge, didRequestSelectionAction action: String, text: String) {
        startReply("selection-action") { [weak self] in
            guard let self else { return }
            await self.parent.codeXRay.handleSelectionAction(action: action, text: text) { [weak self] title, result in
                if let webView = self?.webView,
                   let script = JS.call("window.showSelectionResult", args: [title, result]) {
                    webView.evaluateJavaScript(script) { _, _ in }
                }
            }
        }
    }

    func bridge(_ bridge: WebViewBridge, didRequestGraph type: String, prompt: String, content: String) {
        Task { @MainActor in
            if type == "edit" {
                self.parent.window?.runGraphEdit(instruction: prompt, currentMermaid: content)
            } else {
                self.parent.window?.presentGraphCreator(for: type)
            }
        }
    }

    func bridge(_ bridge: WebViewBridge, didRequestCanvasOpenFile path: String) {
        Task { @MainActor in
            self.parent.window?.openCanvasFileReference(path)
        }
    }

    func bridgeRefreshRequested(_ bridge: WebViewBridge) {
        // Insight tabs are ephemeral — reloading from the placeholder URL would
        // either fail (no file) or clobber session state if a stray write ever
        // produced one. TabsController.reloadActiveTabFromDisk also no-ops.
        Task { @MainActor in
            let tabs = self.parent.tabs
            guard let tab = tabs.activeTab, tab.isFileBacked else { return }
            if let content = tabs.reloadActiveTabFromDisk() {
                self.lastLoadedContent = content
                if let webView = self.webView {
                    self.lastLoadedTabID = tab.id
                    self.bridge.loadContent(content, documentID: tab.id, into: webView) {}
                }
            }
        }
    }

    // MARK: - Insight delegate methods (Recursive Insight v2, Task 7)
    //
    // Forward UI events from the v2 insight iframe player to the window's `InsightCoordinator`, which resolves the
    // target `InsightSession` by `sessionId` (or the selected tab) and dispatches the session method
    // (expand / navigateTo / up / save).

    func bridge(_ bridge: WebViewBridge, didReceiveInsightIframeReady sessionId: String, nodeId: String) {
        Task { @MainActor in
            self.parent.insight.didReceiveInsightIframeReady(sessionId: sessionId, nodeId: nodeId)
        }
    }

    func bridge(_ bridge: WebViewBridge, didRequestInsightDeepDive sessionId: String, sectionId: String, topicIndex: Int) {
        Task { @MainActor in
            self.parent.insight.didRequestInsightDeepDive(sessionId: sessionId, sectionId: sectionId, topicIndex: topicIndex)
        }
    }

    func bridge(_ bridge: WebViewBridge, didRequestInsightBreadcrumb sessionId: String, nodeId: String) {
        Task { @MainActor in
            self.parent.insight.didRequestInsightBreadcrumb(sessionId: sessionId, nodeId: nodeId)
        }
    }

    func bridgeRequestInsightSave(_ bridge: WebViewBridge) {
        Task { @MainActor in
            self.parent.insight.didRequestInsightSave()
        }
    }

    func bridgeRequestInsightUp(_ bridge: WebViewBridge) {
        Task { @MainActor in
            self.parent.insight.didRequestInsightUp()
        }
    }

    func bridgeRequestInsightRegenerate(_ bridge: WebViewBridge) {
        Task { @MainActor in
            self.parent.insight.didRequestInsightRegenerate()
        }
    }

    func bridgeRequestInsightCustomDeepDive(_ bridge: WebViewBridge, topic: String) {
        Task { @MainActor in
            self.parent.insight.didRequestInsightCustomDeepDive(topic: topic)
        }
    }

    func bridgeRequestInsightExploreAll(_ bridge: WebViewBridge, depth: Int) {
        Task { @MainActor in
            self.parent.insight.didRequestInsightExploreAll(depth: depth)
        }
    }

    func bridgeRequestInsightRetrySection(_ bridge: WebViewBridge, sectionId: String) {
        Task { @MainActor in
            self.parent.insight.didRequestInsightRetrySection(sectionId: sectionId)
        }
    }
}

extension EditorView.Coordinator {
    /// Revokes the blob URLs the insight iframe made for its vendored libraries (the first step of closing an insight tab).
    fileprivate func releaseInsightBlobs() {
        guard let webView else { return }
        bridge.releaseInsightBlobs(into: webView)
    }
}

#Preview {
    let workspace = WorkspaceManager(prompts: AlertPrompts())
    EditorView(research: workspace.research, insight: workspace.insight, taskBag: workspace.taskBag, audit: workspace.toolTabs.audit)
        .observingParts(of: workspace)
        .environmentObject(WindowTheme())
}
