import AppKit
import Combine
import Foundation
#if canImport(MarkViewCore)
import MarkViewCore
#endif

/// What the person answered when asked about unsaved changes.
enum UnsavedChangesAnswer {
    case save, discard, cancel
}

/// What happened to the tabs that the rest of the window reacts to. The controller knows nothing of the window around it: it only says so.
enum TabsEvent {
    /// A document was written to disk.
    case saved(URL)
    /// Open tabs took the text of files that changed on disk (an assistant, a command, a branch switch).
    case reloadedFromDisk
    /// The person closed a terminal tab; its shell is the window's to end.
    case terminalClosed(UUID)
    /// The person closed an Insight tab; ending its session in the ordered cleanup (Decision 11 §4) and then dropping the tab are the window's.
    case insightClosed(InsightSession)
}

/// Everything about the tabs a window has open (`AR-14` step 5): which ones, which is active, opening, saving, closing, reloading what
/// changed on disk, and the scroll position and active heading of each document. Views that show tabs observe this object directly, so
/// typing in the editor redraws what shows the tabs and nothing else (`AR-15`).
@MainActor
final class TabsController: ObservableObject {
    @Published private(set) var openTabs: [OpenTab] = []
    /// -1 is the pinned Welcome tab, also while other tabs are open.
    @Published var activeTabIndex = -1
    /// The banner above the window after a failed save (or a refused autosave of the window session).
    @Published var lastSaveError: String?
    /// Per-tab scroll position and active heading. Neither is a property of `OpenTab`: the editor reports them continuously, and a
    /// change here reaches no view that observes the tabs (`AR-15`).
    let scroll = DocumentScrollSideTable()

    let eventSubject = PassthroughSubject<TabsEvent, Never>()
    var events: AnyPublisher<TabsEvent, Never> { eventSubject.eraseToAnyPublisher() }

    /// How the tabs ask the person about unsaved changes and files that cannot be shown (`AR-22`).
    let prompts: any UserPrompts
    /// Background work of the tabs: loading a document, the check for files that changed on disk, a data file's notes. Cancelled with
    /// the window (`shutdown`), keyed so a second request replaces the first.
    let tasks = TaskBag()
    /// The window's scheduler, which runs the watch of open files only while the window is on screen (`AR-19`); the window sets its own.
    var polling = PollingScheduler.app
    /// Last seen modification dates of open files (to reload what the assistant changed).
    var openFileDates: [URL: Date] = [:]
    /// Bumped whenever the tabs are emptied, so a document that was still loading for the old folder is dropped when it arrives.
    private(set) var generation = 0
    init(prompts: any UserPrompts) {
        self.prompts = prompts
    }

    var activeTab: OpenTab? {
        openTabs.indices.contains(activeTabIndex) ? openTabs[activeTabIndex] : nil
    }

    // MARK: - The tabs

    func reset() {
        let removed = openTabs.map(\.id)
        generation += 1
        openTabs = []
        activeTabIndex = -1
        forget(removed)
    }

    func firstIndex(of url: URL) -> Int? {
        openTabs.firstIndex(where: { $0.url == url })
    }

    @discardableResult
    func selectTab(matching url: URL) -> Int? {
        guard let index = firstIndex(of: url) else { return nil }
        activeTabIndex = index
        return index
    }

    func appendTab(_ tab: OpenTab, activate: Bool = true) {
        openTabs.append(tab)
        if activate {
            activeTabIndex = openTabs.count - 1
        }
    }

    func updateTab(at index: Int, _ mutate: (inout OpenTab) -> Void) {
        guard openTabs.indices.contains(index) else { return }
        var tab = openTabs[index]
        mutate(&tab)
        openTabs[index] = tab
    }

    func updateActiveTab(_ mutate: (inout OpenTab) -> Void) {
        updateTab(at: activeTabIndex, mutate)
    }

    func removeTab(at index: Int) {
        guard openTabs.indices.contains(index) else { return }
        let removedID = openTabs[index].id
        openTabs.remove(at: index)
        normalizeActiveTabIndex(preferred: activeTabIndex)
        forget([removedID])
    }

    /// Drag and drop in the tab bar: the tab `id` takes the position `target` (the one it moves before); the active tab stays active.
    func moveTab(id: UUID, to target: Int) {
        guard let from = openTabs.firstIndex(where: { $0.id == id }) else { return }
        let activeID = activeTab?.id
        let tab = openTabs.remove(at: from)
        let destination = min(max(0, target > from ? target - 1 : target), openTabs.count)
        openTabs.insert(tab, at: destination)
        if let activeID, let index = openTabs.firstIndex(where: { $0.id == activeID }) { activeTabIndex = index }
    }

    func keepOnlyTab(at index: Int) {
        guard openTabs.indices.contains(index) else { return }
        let kept = openTabs[index]
        let removed = openTabs.enumerated().compactMap { $0.offset == index ? nil : $0.element.id }
        openTabs = [kept]
        activeTabIndex = 0
        forget(removed)
    }

    /// Keeps the tabs `isIncluded` accepts, in their order. The active tab stays active when it stays open; otherwise `TabClosing` picks
    /// the neighbour (or the Welcome tab).
    func keepTabs(where isIncluded: (OpenTab) -> Bool) {
        let keep = openTabs.map(isIncluded)
        let removed = zip(openTabs, keep).compactMap { $0.1 ? nil : $0.0.id }
        let active = TabClosing.activeIndex(afterKeeping: keep, active: activeTabIndex)
        openTabs = zip(openTabs, keep).filter(\.1).map(\.0)
        activeTabIndex = active
        forget(removed)
    }

    func keepTabs(through index: Int) {
        guard openTabs.indices.contains(index) else { return }
        let removed = openTabs.dropFirst(index + 1).map(\.id)
        openTabs = Array(openTabs.prefix(index + 1))
        normalizeActiveTabIndex(preferred: activeTabIndex)
        forget(removed)
    }

    func normalizeActiveTabIndex(preferred: Int? = nil) {
        let candidate = preferred ?? activeTabIndex

        // -1 selects the pinned Welcome tab, including while other tabs are open.
        if candidate == -1 { activeTabIndex = -1; return }

        guard !openTabs.isEmpty else {
            activeTabIndex = -1
            return
        }

        activeTabIndex = min(max(candidate, 0), openTabs.count - 1)
    }

    /// The per-tab side table drops what it held for tabs that are gone (`FU-11`).
    private func forget(_ removed: [UUID]) {
        for id in removed { scroll.removeTab(id) }
    }

    /// The window is closing: nothing the tabs started keeps running, and the UI Studio sessions end with it.
    func shutdown() {
        closeUIStudioSessions()
        stopWatchingOpenFiles()
        tasks.cancelAll()
    }
}
