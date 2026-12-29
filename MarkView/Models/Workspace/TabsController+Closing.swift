import Foundation
#if canImport(MarkViewCore)
#endif

/// Closing tabs, and what the person is asked about unsaved work before it closes or an AI job reads the disk.
extension TabsController {
    // MARK: - Closing

    /// Close a tab at the given index
    func closeTab(at index: Int) {
        guard openTabs.indices.contains(index) else { return }
        let tab = openTabs[index]

        if endSessionTab(tab, at: index) { return }

        if tab.isModified {
            switch askToSave("Save changes?", "Do you want to save changes to \(tab.displayName)?") {
            case .save: saveFile(at: index)
            case .cancel: return
            case .discard: break
            }
        }
        removeTab(at: index)
    }

    /// Ends a tab that holds a session or a shell instead of a document, so it has nothing to save. False for any other tab.
    private func endSessionTab(_ tab: OpenTab, at index: Int) -> Bool {
        switch tab.kind {
        case .terminal(let terminalID):
            // A terminal tab: the window ends its shell.
            removeTab(at: index)
            eventSubject.send(.terminalClosed(terminalID))
        case .browser(let session):
            session.close()
            removeTab(at: index)
        case .uiStudio(let session):
            // task: teardown outlives the tab and the window, so it is not in `tasks`: cancelling it would leave the server running
            Task { await session.close() }
            removeTab(at: index)
        case .cockpit(let session):
            session.cancel()
            removeTab(at: index)
        case .insight(let session):
            // An Insight tab ends in the ordered cleanup of `InsightCoordinator.close` (Decision 11 §4): the window ends the session
            // first and drops the tab afterwards, so the tab stays until its cleanup is done. Insight tabs are ephemeral and never
            // carry unsaved changes.
            eventSubject.send(.insightClosed(session))
        default:
            return false
        }
        return true
    }

    /// Close every tab showing `url` or something inside it — the item was moved to the Trash,
    /// so nothing is saved: the user chose to let it go.
    func closeTabs(under url: URL) {
        let base = url.standardizedFileURL.path
        for index in openTabs.indices.reversed() {
            let tab = openTabs[index]
            switch tab.kind {
            case .file, .image, .pdf, .archive:
                let path = tab.url.standardizedFileURL.path
                if path == base || path.hasPrefix(base + "/") { removeTab(at: index) }
            default:
                continue
            }
        }
    }

    /// Close all tabs except the one at the given index
    func closeOtherTabs(except index: Int) {
        for (i, tab) in openTabs.enumerated() where i != index { if case .cockpit(let session) = tab.kind { session.cancel() } }
        keepOnlyTab(at: index)
    }

    /// Close all tabs to the right of the given index
    func closeTabsToRight(of index: Int) {
        for (i, tab) in openTabs.enumerated() where i > index { if case .cockpit(let session) = tab.kind { session.cancel() } }
        keepTabs(through: index)
    }

    /// Close every tab that shows a file and keep the tool tabs (Git, Workflow, X-Ray, QA, ...). Unsaved changes are asked about first,
    /// once for all the documents; nothing closes when the person cancels or a save fails.
    func closeDocuments() {
        let documents = openTabs.indices.filter { openTabs[$0].isDocument }
        guard !documents.isEmpty, resolveUnsavedChanges(at: documents, before: "closing the documents") else { return }
        keepTabs { !$0.isDocument }
    }

    /// Close every tab that shows a page of the web, a site or a GitHub item alike, and keep the documents and the tool tabs. The
    /// pages stop (media, timers, connections); a page has nothing to save.
    func closeBrowser() {
        for tab in openTabs { if case .browser(let session) = tab.kind { session.close() } }
        keepTabs { !$0.isWebPage }
    }

    /// Close all tabs
    func closeAllTabs() {
        for tab in openTabs { if case .cockpit(let session) = tab.kind { session.cancel() } }
        closeUIStudioSessions()
        reset()
    }

    /// Ends every UI Studio session of this window (closing the window or the folder): development servers a session
    /// started are stopped; servers that were already running are left alone (REQ-006).
    func closeUIStudioSessions() {
        for tab in openTabs {
            if case .uiStudio(let session) = tab.kind {
                // task: teardown outlives the window; cancelling it would leave the development server running
                Task { await session.close() }
            }
        }
    }

    /// Asks what to do with the unsaved changes of the tabs at `indices` before they close; `closing` finishes the question
    /// ("Save changes to ... before closing the folder?"). True when closing is safe: nothing was unsaved, everything was saved, or the person chose
    /// not to save. False when they cancelled or a save failed, so nothing is closed over unsaved work.
    func resolveUnsavedChanges(at indices: [Int], before closing: String) -> Bool {
        let unsaved = indices.filter { openTabs.indices.contains($0) && openTabs[$0].isModified }
        guard !unsaved.isEmpty else { return true }
        let message = unsaved.count == 1
            ? "Save changes to \(openTabs[unsaved[0]].displayName) before \(closing)?"
            : "Save changes to \(unsaved.count) documents before \(closing)?"
        switch askToSave(message, "Your changes will be lost if you don't save them.") {
        case .save:
            unsaved.forEach { saveFile(at: $0) }
            // saveFile only logs write errors — never close over unsaved work.
            if let failed = unsaved.compactMap({ openTabs.indices.contains($0) ? openTabs[$0] : nil }).first(where: { $0.isModified }) {
                reportFailedSave(failed.displayName)
                return false
            }
            return true
        case .discard:
            return true
        case .cancel:
            return false
        }
    }

    // MARK: - What the tabs ask the person

    /// Save, Don't Save or Cancel, for the message and detail given.
    private func askToSave(_ message: String, _ detail: String) -> UnsavedChangesAnswer {
        switch prompts.ask(UserPrompt(title: message, detail: detail, buttons: ["Save", "Don't Save", "Cancel"])) {
        case 0: return .save
        case 1: return .discard
        default: return .cancel
        }
    }

    /// Save or Cancel, before an AI job that reads the document from disk; true to save.
    private func confirmSave(_ message: String, _ detail: String) -> Bool {
        prompts.confirm(UserPrompt(title: message, detail: detail, buttons: ["Save", "Cancel"]), proceedingWith: 0)
    }

    /// A save failed while tabs were closing: nothing was closed.
    private func reportFailedSave(_ name: String) {
        prompts.inform("Couldn't save \(name)", "Nothing was closed, so no changes are lost.")
    }

    /// A file cannot be shown as text; true when the person wants it opened in the app the system picks.
    func offerDefaultApp(_ url: URL, _ error: Error) -> Bool {
        prompts.confirm(UserPrompt(title: "Cannot show \(url.lastPathComponent) as text", detail: error.localizedDescription,
                                   buttons: ["OK", "Open in Default App"]), proceedingWith: 1)
    }

    // MARK: - Before an AI job reads the disk

    /// Before a research job reads `file`: unsaved edits in its tab are saved, or the person cancels (DEC-014). True when the file on
    /// disk is current.
    func saveBeforeReading(_ file: URL, action: String) -> Bool {
        guard let index = openTabs.firstIndex(where: { $0.url.standardizedFileURL == file.standardizedFileURL && $0.isFileBacked }),
              openTabs[index].isModified else { return true }
        guard confirmSave("Save changes to \(openTabs[index].displayName) before \(action)?",
                          "The AI works on the document as it is saved on disk.") else { return false }
        saveFile(at: index)
        return !openTabs[index].isModified
    }

    /// A handoff is a disk snapshot: every modified tab of a file inside `folder` is saved first, one question per document. True when
    /// nothing is left unsaved.
    func saveBeforeHandoff(under folder: URL) -> Bool {
        let prefix = folder.standardizedFileURL.path + "/"
        for index in openTabs.indices where openTabs[index].isFileBacked && openTabs[index].isModified &&
            openTabs[index].url.standardizedFileURL.path.hasPrefix(prefix) {
            guard confirmSave("Save changes to \(openTabs[index].displayName) before handoff?",
                              "The handoff captures files as saved on disk.") else { return false }
            saveFile(at: index)
            if openTabs[index].isModified { return false }
        }
        return true
    }
}
