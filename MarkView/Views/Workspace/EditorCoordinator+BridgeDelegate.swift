import SwiftUI
import WebKit
#if canImport(MarkViewCore)
import MarkViewCore
#endif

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
                self.openLocalFileLink(url)
            } else if scheme == "http" || scheme == "https" || scheme == "mailto" {
                NSWorkspace.shared.open(url)
            } else if scheme == "markview-wikilink" {
                self.openWikiLink(href)
            }
        }
    }

    private func openLocalFileLink(_ url: URL) {
        if let citationID = PDFCitationLink.citationID(in: url.fragment) {
            parent.window?.openPDFCitation(id: citationID, fromNote: parent.tabs.activeTab?.url)
        } else if FileType.isHTML(url), let page = Self.localPage(url) {
            // A link to a local HTML page (a feature's preview) shows the page rendered, not its source.
            parent.window?.openHTML(page)
        } else if FileType.isOpenable(url) {
            parent.window?.openFile(url, lineFragment: url.fragment)
        } else {
            NSWorkspace.shared.open(url)
        }
    }

    /// `[[Note#Heading]]` — find the note in the open folder.
    private func openWikiLink(_ href: String) {
        let body = String(href.dropFirst("markview-wikilink:".count))
        let parts = body.split(separator: "#", maxSplits: 1).map { String($0).removingPercentEncoding ?? String($0) }
        parent.window?.openWikiLink(note: parts.first ?? "", heading: parts.count > 1 ? parts[1] : nil)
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
                do {
                    _ = try await webView.evaluateJavaScript(script)
                } catch {
                    AppLog.bridge.error("Could not show the translation failure in the page: \(error.localizedDescription)")
                }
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
                self?.showSelectionResult(title: title, result: result)
            }
        }
    }

    private func showSelectionResult(title: String, result: String) {
        if let webView, let script = JS.call("window.showSelectionResult", args: [title, result]) {
            webView.evaluateJavaScript(script) { _, _ in }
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
            guard let content = tabs.reloadActiveTabFromDisk() else { return }
            self.lastLoadedContent = content
            if let webView = self.webView {
                self.lastLoadedTabID = tab.id
                self.bridge.loadContent(content, documentID: tab.id, into: webView) {}
            }
        }
    }
}
