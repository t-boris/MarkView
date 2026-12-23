import Combine
import Foundation
#if canImport(MarkViewCore)
import MarkViewCore
#endif

/// Open tabs following what happens to their files on disk: rewritten by a job, moved, or changed by someone else.
extension TabsController {
    /// A job rewrote `file` on disk: its tab shows the new text; a tab with unsaved edits gets the same change applied by `applyToEdited`
    /// so nothing typed is lost. False when the tab has unsaved edits that conflict with the change.
    @discardableResult
    func fileRewritten(_ file: URL, content: String, applyToEdited: (String) -> String?) -> Bool {
        guard let index = openTabs.firstIndex(where: { $0.url.standardizedFileURL == file.standardizedFileURL && $0.isFileBacked }) else { return true }
        if !openTabs[index].isModified {
            updateTab(at: index) { tab in
                tab.content = content
                tab.originalContent = content
                tab.isModified = false
            }
        } else if let edited = applyToEdited(openTabs[index].content) {
            updateTab(at: index) { tab in
                tab.content = edited
                tab.originalContent = content
                tab.isModified = edited != content
            }
        } else {
            return false
        }
        return true
    }

    /// Open tabs of moved files (or files inside moved folders) point at their new place.
    func follow(moved: [(URL, URL)]) {
        for (source, destination) in moved {
            for index in openTabs.indices {
                let path = openTabs[index].url.standardizedFileURL.path
                guard path == source.path || path.hasPrefix(source.path + "/") else { continue }
                let moved = URL(fileURLWithPath: destination.path + path.dropFirst(source.path.count))
                updateTab(at: index) { $0.url = moved }
            }
        }
    }

    // MARK: - Files that change on disk

    /// While terminals run, reload open files an assistant (or a command) changed on disk —
    /// only tabs without unsaved edits, so nothing typed here is lost. The loop checks every two seconds while the window is on screen
    /// (the window's `PollingScheduler`, `AR-19`); the disk is read off the main thread and one check ends before the next begins (`AR-42`).
    func startWatchingOpenFiles() {
        guard !polling.keys.contains(Self.watchKey) else { return }
        let polling = polling
        polling.every(2, key: Self.watchKey) { [weak self] in
            guard let self else { polling.stop(key: Self.watchKey); return }
            await self.reloadChangedOpenFiles()
        }
    }

    func stopWatchingOpenFiles() {
        polling.stop(key: Self.watchKey)
    }

    private static let watchKey = "watch-open-files"

    /// `all` reloads every unmodified tab whose file differs, not only files newer than last seen
    /// (a branch switch can restore older modification dates).
    func reloadChangedOpenFiles(all: Bool = false) async {
        let files = filesToCheck()
        guard !files.isEmpty else { return }
        let readings = await Self.read(files, all: all)

        var changed = false
        for reading in readings {
            let url = reading.file.url
            openFileDates[url] = reading.date
            guard let index = firstIndex(of: url) else { continue }
            if reading.file.kind == .data {
                if reading.isNewer { reloadDataTab(at: index) }
            } else if reloadTextTab(at: index, from: reading) {
                changed = true
            }
        }
        if changed { eventSubject.send(.reloadedFromDisk) }
    }

    /// The open tabs whose file may be read again: data tabs, and text tabs without unsaved edits.
    private func filesToCheck() -> [BackgroundFileScans.OpenFile] {
        openTabs.compactMap { tab in
            if case .data = tab.kind {
                // Data tabs: the viewer reads the file again (a followed log scrolls to the new end).
                return .init(url: tab.url, kind: .data, seen: openFileDates[tab.url], loaded: "")
            }
            guard tab.isFileBacked, !tab.isModified else { return nil }
            return .init(url: tab.url, kind: .text, seen: openFileDates[tab.url], loaded: tab.originalContent)
        }
    }

    private func reloadDataTab(at index: Int) {
        guard case .data = openTabs[index].kind else { return }
        updateTab(at: index) { $0.dataRevision += 1 }
        if openTabs[index].notesView {
            refreshDataNotes(openTabs[index].url, revision: openTabs[index].dataRevision)
        }
    }

    /// True when the tab took the new text.
    private func reloadTextTab(at index: Int, from reading: BackgroundFileScans.OpenFileReading) -> Bool {
        guard let text = reading.changedText else { return false }
        // The tab was edited, or reloaded by a faster check, while the file was being read: leave it.
        guard openTabs[index].isFileBacked, !openTabs[index].isModified,
              openTabs[index].originalContent == reading.file.loaded else { return false }
        updateTab(at: index) { tab in
            tab.content = text
            tab.originalContent = text
            tab.isModified = false
        }
        return true
    }

    private nonisolated static func read(_ files: [BackgroundFileScans.OpenFile], all: Bool) async -> [BackgroundFileScans.OpenFileReading] {
        BackgroundFileScans.read(files, all: all)
    }

    /// Keep a data file's textual Explain source in step with the viewer's reloads.
    private func refreshDataNotes(_ url: URL, revision: Int) {
        tasks.store(Task { [weak self] in
            let text = try? await Self.readText(at: url)
            guard let self, let index = self.firstIndex(of: url), case .data = self.openTabs[index].kind,
                  self.openTabs[index].notesView, self.openTabs[index].dataRevision == revision else { return }
            self.updateTab(at: index) { tab in
                if let text {
                    tab.content = text
                    tab.originalContent = text
                } else {
                    tab.notesView = false
                }
            }
        }, for: "notes:" + url.path)
    }
}
