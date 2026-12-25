import SwiftUI
import WebKit
import Combine
#if canImport(MarkViewCore)
import MarkViewCore
#endif

/// NSViewRepresentable wrapper for WKWebView markdown editor
struct EditorView: NSViewRepresentable {
    @Environment(\.windowCommands) var window
    @EnvironmentObject var project: ProjectContext
    @EnvironmentObject var codeXRay: CodeAndXRayCoordinator
    @EnvironmentObject var flow: FeatureFlowCoordinator
    @EnvironmentObject var translator: DocumentTranslator
    @EnvironmentObject var windowUI: WindowUIState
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
            MainActor.assumeIsolated { tabs?.hasDataTab(for: url) ?? false }
        }
        // The pictures a document refers to by a relative path (BUG-061): the project folder and the folder of each open document.
        let documentFiles = context.coordinator.documentFiles
        documentFiles.allowedRoots = { [weak project, weak tabs, weak codeXRay] in
            MainActor.assumeIsolated {
                guard let project, let tabs else { return [] }
                var roots = DocumentFiles.roots(project: project.root,
                                                documents: tabs.openTabs.filter(\.isFileBacked).map(\.url))
                if let xrayPath = codeXRay?.architecture.rootPath {
                    let xrayRoot = URL(fileURLWithPath: xrayPath, isDirectory: true).standardizedFileURL.resolvingSymlinksInPath()
                    if !roots.contains(xrayRoot) { roots.append(xrayRoot) }
                }
                return roots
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

    @MainActor
    class Coordinator: NSObject {
        let parent: EditorView
        let bridge = WebViewBridge()
        /// Serves the pictures a document refers to; the editor page and the PDF export both use it.
        let documentFiles = DocumentFileSchemeHandler()
        weak var webView: WKWebView?

        var editorHTML: String?
        let editorResourceBaseURL: URL
        var currentDocumentBaseURL: URL?
        var lastLoadedContent: String = ""
        var lastLoadedDocumentURL: URL?
        /// Tab whose document the page shows. The page names it in its messages (BUG-031), so a tab that
        /// replaces another with the same file and text (closed and reopened) must reload to take the id.
        var lastLoadedTabID: UUID?
        /// File whose content is in the code viewer, and a line to reveal once it is.
        var currentCodeURL: URL?
        var pendingCodeReveal: (url: URL, line: Int, endLine: Int?)?
        var currentLineRevealURL: URL?
        var lastTheme: WebThemeArguments?
        var isEditorReady = false
        var pendingContent: String?
        var pendingDocumentURL: URL?
        /// Cache of the last `OpenTab` requested by `updateNSView` — read by
        /// `webView(_:didFinish:)` (the second `loadContentIfNeeded` call site) so it
        /// can route by `tab.kind` instead of falling back to the file-only path.
        var pendingTab: OpenTab?
        let notificationObservers = NotificationObservers()

        // MARK: Insight subscription state (Recursive Insight v2, Task 7)

        /// Combine subscriptions for the currently routed insight session. Cleared on
        /// every kind switch (and on switch to a different insight session) to avoid
        /// retain cycles and stale forwarding.
        var insightCancellables = Set<AnyCancellable>()
        /// Listens for the close of an insight tab; kept while the page lives, whatever tab is shown (the blobs outlive the tab).
        var insightBlobRelease: AnyCancellable?
        /// Re-renders the Architecture tab whenever `ArchitectureStore` changes.
        var architectureCancellable: AnyCancellable?
        /// Which X-Ray the subscription above follows ("" = the project's).
        weak var architectureStore: ArchitectureStore?
        var architectureScope = ""
        var architectureOperationsRoot: String?
        /// Pushes margin notes for the file in the code viewer.
        var codeNotesCancellable: AnyCancellable?
        /// Pushes the progress of the AI job working on the research map the page shows.
        var researchMapJobsCancellable: AnyCancellable?
        /// The job progress last pushed for the map on screen, so an unchanged job is not pushed again.
        var lastPushedJob: (tab: UUID, info: ResearchMap.JobInfo?)?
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

        /// Interface text scale for the editor chrome (toolbars, panels, AI answers).
        var uiScale: CGFloat = 1
        var appliedUIScale: CGFloat?
        var workspaceTransparency: Double = 0

        init(_ parent: EditorView) {
            self.parent = parent
            self.editorResourceBaseURL = Self.resolveEditorResourceBaseURL()
            super.init()
            bridge.delegate = self
            observeWindowNotifications()
        }
    }
}

private extension TabsController {
    /// Whether `url` is the file of an open data tab.
    func hasDataTab(for url: URL) -> Bool {
        openTabs.contains { tab in
            if case .data = tab.kind { return tab.url.standardizedFileURL.path == url.standardizedFileURL.path }
            return false
        }
    }
}

#Preview {
    let workspace = WorkspaceManager(prompts: AlertPrompts())
    EditorView(research: workspace.research, insight: workspace.insight, taskBag: workspace.taskBag, audit: workspace.toolTabs.audit)
        .observingParts(of: workspace)
        .environmentObject(WindowTheme())
}
