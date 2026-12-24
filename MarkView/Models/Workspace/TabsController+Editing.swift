import Combine
import Foundation
#if canImport(MarkViewCore)
import MarkViewCore
#endif

/// What the editor page reports about its document, and writing documents to disk.
extension TabsController {
    // MARK: - The editor page

    /// Index of the tab a message from the editor page belongs to (see `EditorDocumentRouting`), or nil when
    /// the message must be dropped. Logs when the page's document is not the selected tab: that is the state
    /// that once let one file's text be saved over another (BUG-031).
    func editorTabIndex(documentID: UUID?, event: String) -> Int? {
        guard let index = EditorDocumentRouting.targetIndex(documentID: documentID, tabIDs: openTabs.map(\.id),
                                                            activeIndex: activeTabIndex) else {
            if documentID != nil { AppLog.workspace.debug("[Editor] \(event) dropped: the tab it belongs to is closed") }
            return nil
        }
        if documentID != nil, index != activeTabIndex {
            let active = activeTab?.displayName ?? "none"
            AppLog.workspace.debug("[Editor] \(event) for \(self.openTabs[index].displayName) while \(active) is selected")
        }
        return index
    }

    /// Update the content of the tab the editor page is showing (`documentID`); a page that names no document
    /// updates the selected tab, as before.
    /// Insight tabs own their content via `InsightSession`; the JS bridge must
    /// not write back into `tab.content` because (a) it would race with the SSE
    /// stream, and (b) `isModified` would flip true and prime an unwanted Cmd+S
    /// write to the placeholder URL.
    func updateTabContent(_ content: String, documentID: UUID?) {
        guard let index = editorTabIndex(documentID: documentID, event: "content update") else { return }
        updateTab(at: index) { tab in
            if !tab.isFileBacked { return }
            tab.content = content
            tab.isModified = (content != tab.originalContent)
        }
    }

    /// Update the headings for the active tab
    func updateActiveTabHeadings(_ headings: [HeadingItem]) {
        updateActiveTab { tab in
            tab.headings = headings
        }
    }

    /// The editor's active heading of the active tab, kept in the side table for the Contents panel.
    func updateActiveHeading(_ headingId: String) {
        guard let tab = activeTab else { return }
        scroll.setActiveHeading(headingId, for: tab.id)
    }

    /// Reload the active tab from disk and return the fresh content for the editor.
    /// Insight tabs are skipped: their URL is a placeholder that never exists on disk
    /// (see `InsightCoordinator.start`). Reading it back would either fail (today) or,
    /// worse, clobber `tab.content` with stale data if a stray write ever produced
    /// the file. Returning nil leaves the insight player's state untouched.
    func reloadActiveTabFromDisk() -> String? {
        let index = activeTabIndex
        guard openTabs.indices.contains(index), openTabs[index].isFileBacked else { return nil }
        guard let content = try? String(contentsOf: openTabs[index].url, encoding: .utf8) else { return nil }
        updateTab(at: index) { tab in
            tab.content = content
            tab.originalContent = content
            tab.isModified = false
        }
        return content
    }

    // MARK: - Saving

    /// Save the active tab's file.
    /// Insight tabs are ephemeral (Decision 10 §7 / Task 7): the placeholder URL
    /// `.insight-<uuid>` must NEVER be written to disk. Cmd+S on an insight tab
    /// is a no-op here — the insight player has its own Save flow that calls
    /// `didRequestInsightSave` (NSSavePanel + sanitized filename + node body only).
    func saveActiveFile() {
        guard let tab = activeTab, tab.isFileBacked else { return }
        saveFile(at: activeTabIndex)
    }

    /// Save the tab the editor page asked to save (`documentID`), which is not always the selected tab: the
    /// page names the document it shows, and only that tab's file is written (BUG-031). A page that names no
    /// document saves the selected tab, as before.
    func saveEditorDocument(documentID: UUID?) {
        guard let index = editorTabIndex(documentID: documentID, event: "save"),
              openTabs[index].isFileBacked else { return }
        saveFile(at: index)
    }

    /// Save a file at the given index.
    /// Defense-in-depth: insight tabs are guarded here too — even if a future
    /// caller forgets the kind-check, the placeholder URL never reaches `write(to:)`.
    func saveFile(at index: Int) {
        guard openTabs.indices.contains(index) else { return }

        let tab = openTabs[index]
        if !tab.isFileBacked { return }
        do {
            try AtomicFile.write(Data(tab.content.utf8), to: tab.url, permissions: nil)
            lastSaveError = nil
            updateTab(at: index) { mutableTab in
                mutableTab.isModified = false
                mutableTab.originalContent = tab.content // new baseline
            }
            eventSubject.send(.saved(tab.url))
        } catch {
            lastSaveError = "Could not save “\(tab.displayName)”: \(error.localizedDescription)"
            AppLog.workspace.error("Error saving file: \(error)")
        }
    }
}
