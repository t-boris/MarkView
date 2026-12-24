import SwiftUI
import WebKit
import Combine
#if canImport(MarkViewCore)
import MarkViewCore
#endif

/// One state of a document tab, as the page is asked to show it.
private struct DocumentLoad {
    let markdown: String
    let documentURL: URL?
    let tab: OpenTab?

    var fileType: FileType { documentURL.map { FileType.from(url: $0) } ?? .markdown }
    var asNotes: Bool { tab?.notesView == true }
    /// The mode is part of the key: switching a document to its notes view (or back)
    /// reloads even though the text is the same.
    var key: String { asNotes ? "notes\u{1}" + markdown : markdown }
}

/// What the page shows for the selected tab, and keeping it in step with it.
extension EditorView.Coordinator {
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
            showInsight(session: session, webView: webView)
            return
        case .architecture(let scope):
            routeArchitecture(scope: scope, webView: webView)
            return
        case .terminal, .image, .pdf, .archive, .tool, .github, .browser, .prototype, .uiStudio, .cockpit:
            // Drawn over the editor (TerminalTabView, ImageViewerView, GitHub views); it keeps its content.
            return
        case .data:
            guard let documentURL else { return }
            guard tab?.notesView == true else {
                loadDataTab(documentURL, tab: tab, webView: webView)
                return
            }
            currentLineRevealURL = documentURL.standardizedFileURL
        case .file:
            leaveOtherViewsForFile(documentURL)
        }

        loadDocument(DocumentLoad(markdown: markdown, documentURL: documentURL, tab: tab), webView: webView)
    }

    private func showInsight(session: InsightSession, webView: WKWebView) {
        currentCodeURL = nil
        architectureCancellable = nil
        if let script = JS.sequence(["window.leaveCodeView", "window.leaveArchitectureView", "window.leaveDataView"].map { JS.call($0, ifDefined: true) }) {
            webView.evaluateJavaScript(script)
        }
        lastLoadedTabID = nil
        bridge.clearDocument(in: webView)
        routeInsight(session: session, webView: webView)
    }

    private func loadDataTab(_ documentURL: URL, tab: OpenTab?, webView: WKWebView) {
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
    }

    private func leaveOtherViewsForFile(_ documentURL: URL?) {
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

    private func loadDocument(_ load: DocumentLoad, webView: WKWebView) {
        updateDocumentBase(load.documentURL, webView: webView)

        let loadKey = load.key
        guard loadKey != lastLoadedContent || load.documentURL?.standardizedFileURL != lastLoadedDocumentURL
                || load.tab?.id != lastLoadedTabID else {
            applyPendingCodeReveal()
            return
        }
        if updateShownResearchMap(load, webView: webView) { return }
        lastLoadedContent = loadKey
        lastLoadedDocumentURL = load.documentURL?.standardizedFileURL
        lastLoadedTabID = load.tab?.id

        render(load, webView: webView)
    }

    private func updateDocumentBase(_ documentURL: URL?, webView: WKWebView) {
        if let documentURL {
            let documentBaseURL = documentURL.deletingLastPathComponent()
            if currentDocumentBaseURL != documentBaseURL {
                currentDocumentBaseURL = documentBaseURL
                bridge.setDocumentBase(documentBaseURL, in: webView)
            }
        }
    }

    /// A research map already on screen is not reloaded when its text changes (an AI job added nodes, the
    /// file changed on disk): the page gets a new snapshot and keeps its selection and view (DEC-009).
    /// False when this load is not such a change.
    private func updateShownResearchMap(_ load: DocumentLoad, webView: WKWebView) -> Bool {
        guard load.fileType == .markdown, !load.asNotes, let tab = load.tab, tab.id == lastLoadedTabID,
              load.documentURL?.standardizedFileURL == lastLoadedDocumentURL,
              ResearchMap.isMap(lastLoadedContent), ResearchMap.isMap(load.markdown) else { return false }
        lastLoadedContent = load.key
        bridge.setResearchMap(parent.research.snapshotJSON(text: load.markdown, file: tab.url),
                              documentID: tab.id, in: webView)
        followResearchMapJobs()
        return true
    }

    /// Route by file type.
    private func render(_ load: DocumentLoad, webView: WKWebView) {
        currentCodeURL = nil
        let fileType = load.fileType
        if fileType == .code || load.asNotes, let documentURL = load.documentURL {
            renderCode(load, documentURL: documentURL, webView: webView)
            return
        }
        if fileType != .markdown {
            bridge.loadStructuredContent(load.markdown, fileType: fileType.rawValue, documentID: load.tab?.id, into: webView) {}
            applyPendingCodeReveal()
            return
        }

        // The text goes to the editor exactly as it is on disk. The pictures it refers to by a relative path are
        // served to the page by `documentFiles` (BUG-061); inlining them here made the tab look modified and a save wrote them into the file.
        bridge.loadContent(load.markdown, documentID: load.tab?.id, into: webView) {}
        applyPendingCodeReveal()
    }

    private func renderCode(_ load: DocumentLoad, documentURL: URL, webView: WKWebView) {
        let fileType = load.fileType
        let language = FileType.sourceLanguage(for: documentURL)
        let returnLabel = load.asNotes && fileType != .code ? (fileType == .markdown ? "Document" : "Viewer") : ""
        bridge.loadCodeContent(.init(content: load.markdown, language: language,
                                     fileName: documentURL.lastPathComponent, returnLabel: returnLabel),
                               documentID: load.tab?.id, into: webView)
        currentCodeURL = documentURL.standardizedFileURL
        applyPendingCodeReveal()
        routeCodeNotes(url: documentURL, webView: webView)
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

    /// Send a queued line reveal once its file is loaded in the editor.
    func applyPendingCodeReveal() {
        guard let reveal = pendingCodeReveal, let webView,
              reveal.url == currentLineRevealURL else { return }
        pendingCodeReveal = nil
        if reveal.url == currentCodeURL {
            bridge.revealCodeLine(reveal.line, endLine: reveal.endLine, in: webView)
        } else {
            bridge.revealDocumentLine(reveal.line, in: webView)
        }
    }

    func setUIScale(_ scale: CGFloat) {
        uiScale = scale
        guard let webView = webView, isEditorReady, scale != appliedUIScale else { return }
        appliedUIScale = scale
        if let script = JS.call("window.mvSetUIScale", args: [Double(scale)], ifDefined: true) { webView.evaluateJavaScript(script) }
    }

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
}
