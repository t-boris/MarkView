import AppKit
import Combine
import MarkViewCore

/// What the window's session (`WindowSessionController`) needs of a window beyond restoring it: its theme, a signal when anything the
/// session records changed, the shutdown that ends what the window started, and what keeps the window open.
@MainActor
protocol WindowSessionWindow: WindowSessionHost {
    var theme: WindowTheme { get }
    var taskBag: TaskBag { get }
    var projectOperations: ProjectOperationsStore? { get }
    /// The assistants running in the window's AI panel, by title: closing the window stops them, so it asks first (BUG-137).
    var runningAssistantTitles: [String] { get }
    /// How the window asks the person before it closes over a running project operation (`AR-22`) or running assistants.
    var prompts: any UserPrompts { get }
    /// Fires when anything the saved session records changes: the tabs, the panels, the theme, the interface state, the project.
    var sessionChanges: AnyPublisher<Void, Never> { get }
    /// Files opened from outside the app on their own (Finder, Quick Action): the documents, nothing around them.
    func openDocumentsOnly(_ urls: [URL])
    /// The window closes: everything it started stops.
    func windowWillClose()
}

/// App-owned restoration works even when macOS is set to close windows on quit.
@MainActor
final class WindowSessionController {
    static let shared = WindowSessionController()
    static let sceneID = "workspace"

    private final class Entry {
        weak var window: NSWindow?
        weak var workspace: (any WindowSessionWindow)?
        var restoring = true
        var subscriptions = Set<AnyCancellable>()
        var closeDelegate: WindowCloseDelegate?
        init(window: NSWindow, workspace: any WindowSessionWindow) {
            self.window = window
            self.workspace = workspace
        }
    }

    private let storage: WindowSessionStorage
    private let loadedArchive: Task<WindowSessionArchive?, Never>
    private var loaded = false
    private var openedStartupWindows = false
    private var restoredFocus = false
    private var pending: [UUID: WorkspaceWindowState] = [:]
    private var order: [UUID] = []
    private var entries: [UUID: Entry] = [:]
    /// The delayed save of the sessions; a new request replaces it (`AR-19`).
    private let tasks = TaskBag()
    private var revision = 0
    private(set) var terminating = false

    init() {
        let support = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        let bundleID = Bundle.main.bundleIdentifier ?? "com.markview.MarkView"
        let directory = bundleID == "com.markview.MarkView" ? "MarkView" : "MarkView-" + bundleID
        let storage = WindowSessionStorage(url: support.appendingPathComponent(directory)
            .appendingPathComponent("windowSessions.json"))
        self.storage = storage
        loadedArchive = Task { await storage.load() }
    }

    /// The scene's way to open a window with a given id: kept from the last window that attached.
    private var openSceneWindow: ((UUID) -> Void)?

    /// Open a new window for `folder` (agents driving MarkView): its saved state is the folder, which the window restores
    /// when it attaches. False when no window has attached yet to give the open action, or MarkView is quitting.
    func openWorkspaceWindow(folder: URL) -> Bool {
        guard let open = openSceneWindow, !terminating else { return false }
        let id = UUID()
        pending[id] = WorkspaceWindowState(id: id, folder: folder)
        open(id)
        return true
    }

    /// Files a new window shows on their own once it attaches, by the id of that window: no other window can take them.
    private var pendingDocuments: [UUID: [URL]] = [:]

    /// Open a new window that shows `files` as documents, without the file tree and the agents panel (plain files opened
    /// from Finder). False when no window has attached yet to give the open action, or MarkView is quitting.
    func openDocumentWindow(files: [URL]) -> Bool {
        guard let open = openSceneWindow, !terminating, !files.isEmpty else { return false }
        let id = UUID()
        pendingDocuments[id] = files
        open(id)
        return true
    }

    func attach(id: UUID, window: NSWindow, workspace: any WindowSessionWindow, openWindow: @escaping (UUID) -> Void) async {
        openSceneWindow = openWindow
        AgentToolServer.setWindowOpener { [weak self] folder in
            self?.openWorkspaceWindow(folder: folder) ?? false
        }
        let closedBeforeLoad = await loadSessions(watching: window)
        guard entries[id] == nil, !terminating, !closedBeforeLoad else { return }

        let state = claimState(for: id)
        if !order.contains(id) { order.append(id) }
        let entry = makeEntry(window: window, workspace: workspace)
        entries[id] = entry
        applyAppearance(of: state, to: window, workspace: workspace)
        observe(entry, id: id, window: window, workspace: workspace)

        // Value-based WindowGroup opens each saved identity at most once.
        for other in order where other != id && entries[other] == nil {
            openWindow(other)
        }
        if let state { await restore(state, on: window, into: workspace) }
        guard entries[id] === entry else { return } // closed while its folder was loading
        finishRestoring(entry, id: id, workspace: workspace)
    }

    /// Waits for the saved sessions and takes them in once per launch. True when `window` closed while they were being read.
    private func loadSessions(watching window: NSWindow) async -> Bool {
        var closed = false
        let closeObserver = NotificationCenter.default.publisher(for: NSWindow.willCloseNotification)
            .filter { ($0.object as? NSWindow) === window }
            .sink { _ in closed = true }
        defer { closeObserver.cancel() }
        let archive = await loadedArchive.value
        if !loaded {
            loaded = true
            adopt(archive)
        }
        return closed
    }

    private func adopt(_ archive: WindowSessionArchive?) {
        var windows = archive?.windows ?? []
        // One-time migration from versions that only remembered one folder.
        if archive == nil, let path = Settings.standard.stored(Setting.lastFolder) {
            windows = [WorkspaceWindowState(id: UUID(), folder: URL(fileURLWithPath: path))]
        }
        order = windows.map(\.id)
        pending = Dictionary(uniqueKeysWithValues: windows.map { ($0.id, $0) })
    }

    /// The saved state the window `id` restores, if any.
    private func claimState(for id: UUID) -> WorkspaceWindowState? {
        let state = pending[id]
        guard !openedStartupWindows else { return state }
        openedStartupWindows = true
        // The launch-created default window takes the first saved session.
        guard state == nil, let first = order.first, var initial = pending.removeValue(forKey: first) else { return state }
        initial.id = id
        order[0] = id
        pending[id] = initial
        return initial
    }

    private func makeEntry(window: NSWindow, workspace: any WindowSessionWindow) -> Entry {
        let entry = Entry(window: window, workspace: workspace)
        let closeDelegate = WindowCloseDelegate(previous: window.delegate, workspace: workspace)
        entry.closeDelegate = closeDelegate
        window.delegate = closeDelegate
        // Native restoration otherwise races us and creates extra empty windows.
        window.isRestorable = false
        return entry
    }

    private func applyAppearance(of state: WorkspaceWindowState?, to window: NSWindow, workspace: any WindowSessionWindow) {
        // The window takes its own saved theme before anything is drawn; a window without one keeps the starting theme.
        if let saved = state?.theme { workspace.theme.restore(saved) }
        workspace.theme.attach(window)
        if state?.frame == nil {
            window.setContentSize(NSSize(width: 1200, height: 800))
            window.center()
        }
    }

    private func observe(_ entry: Entry, id: UUID, window: NSWindow, workspace: any WindowSessionWindow) {
        workspace.sessionChanges
            .sink { [weak self] in self?.scheduleSave() }
            .store(in: &entry.subscriptions)
        for name in [NSWindow.didMoveNotification, NSWindow.didResizeNotification,
                     NSWindow.didMiniaturizeNotification, NSWindow.didDeminiaturizeNotification] {
            NotificationCenter.default.publisher(for: name)
                .filter { ($0.object as? NSWindow) === window }
                .sink { [weak self] _ in self?.scheduleSave() }
                .store(in: &entry.subscriptions)
        }
        NotificationCenter.default.publisher(for: NSWindow.willCloseNotification)
            .filter { ($0.object as? NSWindow) === window }
            .sink { [weak self, weak workspace] _ in
                workspace?.windowWillClose()
                self?.remove(id)
            }
            .store(in: &entry.subscriptions)
    }

    private func restore(_ state: WorkspaceWindowState, on window: NSWindow, into workspace: any WindowSessionWindow) async {
        if let frame = state.frame { restoreFrame(frame, on: window) }
        await WindowSessionSnapshotter.restore(state, into: workspace)
        if state.minimized { window.miniaturize(nil) }
    }

    /// The window is restored: it is saved from now on, takes the files waiting for it, and the last one brings the front window forward.
    private func finishRestoring(_ entry: Entry, id: UUID, workspace: any WindowSessionWindow) {
        entry.restoring = false
        pending.removeValue(forKey: id)
        if let files = pendingDocuments.removeValue(forKey: id) { workspace.openDocumentsOnly(files) }
        if pending.isEmpty, !restoredFocus {
            restoredFocus = true
            if let first = order.first, let front = entries[first]?.window, !front.isMiniaturized {
                front.makeKeyAndOrderFront(nil)
            }
        }
        scheduleSave()
    }

    private func remove(_ id: UUID) {
        guard !terminating else { return }
        entries.removeValue(forKey: id)
        pending.removeValue(forKey: id)
        order.removeAll { $0 == id }
        // The Finder request poll runs while a window is open; a request waits in its file for the next one.
        if entries.isEmpty { FinderOpenRequests.shared.stop() }
        scheduleSave()
    }

    private func archive() -> WindowSessionArchive {
        var states = pending
        for (id, entry) in entries where !entry.restoring {
            guard let window = entry.window, let workspace = entry.workspace else { continue }
            var state = WindowSessionSnapshotter.snapshot(of: workspace, id: id)
            state.frame = window.frame
            state.minimized = window.isMiniaturized
            states[id] = state
        }
        let frontToBack = NSApp.orderedWindows.compactMap { window in
            entries.first { $0.value.window === window }?.key
        }
        var seen = Set<UUID>()
        let ids = (frontToBack + order).filter { seen.insert($0).inserted }
        return WindowSessionArchive(windows: ids.compactMap { states[$0] })
    }

    private func scheduleSave() {
        guard !terminating else { return }
        tasks.store(Task { [weak self] in
            do { try await Task.sleep(nanoseconds: 400_000_000) } catch { return }
            guard let self, !self.terminating else { return }
            self.revision += 1
            do {
                if case .refused(let announce) = try await self.storage.save(self.archive(), revision: self.revision), announce {
                    self.announceRefusedSave()
                }
            } catch {
                AppLog.windowSession.error("Could not save window sessions: \(error.localizedDescription)")
            }
        }, for: "save")
    }

    /// The refusal reaches the user once per launch, in the banner every window already has for save errors, on the
    /// front window (`WindowSessionStorage` decides when it is the first one).
    private func announceRefusedSave() {
        AppLog.windowSession.error("Autosave refused: windowSessions.json was written by a newer MarkView and is left untouched.")
        let workspace = NSApp.orderedWindows.lazy.compactMap { window in self.entries.values.first { $0.window === window }?.workspace }.first
            ?? entries.values.lazy.compactMap(\.workspace).first
        workspace?.tabs.lastSaveError = "The saved windows were written by a newer MarkView and are left untouched. Windows you open now will not be remembered."
    }

    /// Never fails and never holds up the quit: see `WindowSessionStorage.saveAtQuit`.
    func saveBeforeTermination() async {
        terminating = true
        tasks.cancel(key: "save")
        // If quit arrives before the first window attached, retain the loaded archive.
        let previous = await loadedArchive.value
        revision += 1
        await storage.saveAtQuit(loaded ? archive() : previous ?? WindowSessionArchive(windows: []), revision: revision)
    }

    private func restoreFrame(_ frame: CGRect, on window: NSWindow) {
        guard [frame.minX, frame.minY, frame.width, frame.height].allSatisfy(\.isFinite),
              frame.width > 0, frame.height > 0,
              let screen = NSScreen.screens.first(where: { $0.visibleFrame.intersects(frame) }) ?? NSScreen.main else { return }
        let visible = screen.visibleFrame
        let size = NSSize(width: min(max(frame.width, 900), visible.width),
                          height: min(max(frame.height, 600), visible.height))
        let origin = NSPoint(x: min(max(frame.minX, visible.minX), visible.maxX - size.width),
                             y: min(max(frame.minY, visible.minY), visible.maxY - size.height))
        window.setFrame(NSRect(origin: origin, size: size), display: true)
    }
}

/// The window delegate is only touched on AppKit's main thread, even when NSObject is queried from elsewhere.
// unchecked Sendable: the weak delegate is assigned at main-actor initialization and read only after the main-thread guard.
private final class MainThreadWindowDelegate: @unchecked Sendable {
    private weak var delegate: NSWindowDelegate?

    @MainActor init(_ delegate: NSWindowDelegate?) { self.delegate = delegate }

    func responds(to selector: Selector?) -> Bool {
        guard Thread.isMainThread else { return false }
        return delegate?.responds(to: selector) == true
    }

    func target(for selector: Selector?) -> Any? {
        guard Thread.isMainThread, delegate?.responds(to: selector) == true else { return nil }
        return delegate
    }
}

/// Intercepts the close button while assistants run in the window or a project's subprocesses are alive, while
/// forwarding other window delegate messages to SwiftUI's original delegate on the main thread.
@MainActor
final class WindowCloseDelegate: NSObject, NSWindowDelegate {
    private let previous: NSWindowDelegate?
    private nonisolated let forwarding: MainThreadWindowDelegate
    weak var workspace: (any WindowSessionWindow)?
    private var closeAfterStop = false

    init(previous: NSWindowDelegate?, workspace: any WindowSessionWindow) {
        self.previous = previous
        self.forwarding = MainThreadWindowDelegate(previous)
        self.workspace = workspace
    }

    nonisolated override func responds(to selector: Selector!) -> Bool {
        super.responds(to: selector) || forwarding.responds(to: selector)
    }

    nonisolated override func forwardingTarget(for selector: Selector!) -> Any? {
        forwarding.target(for: selector) ?? super.forwardingTarget(for: selector)
    }

    /// Closing ends the window's terminals; assistants still working are stopped only when the person says so (BUG-137).
    private func personAllowsStoppingAssistants(in workspace: any WindowSessionWindow) -> Bool {
        let assistants = workspace.runningAssistantTitles
        guard !assistants.isEmpty else { return true }
        let stop = UserPrompt(
            title: "Stop the running agents and close this window?",
            detail: assistants.joined(separator: "\n"),
            buttons: ["Keep working", "Stop agents and close"])
        return workspace.prompts.confirm(stop, proceedingWith: 1)
    }

    /// True when no project operation is running. Otherwise the person is asked, and a window they let go closes itself once the
    /// operations have stopped.
    private func closesStoppingOperations(of workspace: any WindowSessionWindow, window sender: NSWindow) -> Bool {
        guard let store = workspace.projectOperations else { return true }
        let active = store.runs.values.filter(\.isActive)
        guard !active.isEmpty else { return true }
        let stop = UserPrompt(
            title: "Stop running project operations before closing this window?",
            detail: active.map { $0.snapshot.label + ($0.snapshot.environment.map { " (\($0))" } ?? "") }.joined(separator: "\n"),
            buttons: ["Keep working", "Stop operations and close"])
        guard workspace.prompts.confirm(stop, proceedingWith: 1) else { return false }
        store.cancelForClose()
        workspace.taskBag.store(Task { [weak self, weak sender] in
            while !Task.isCancelled, store.runs.values.contains(where: \.isActive) {
                try? await Task.sleep(nanoseconds: 250_000_000)
            }
            guard !Task.isCancelled, let self, let sender else { return }
            self.closeAfterStop = true
            sender.performClose(nil)
            self.closeAfterStop = false
        }, for: "close-after-stop")
        return false
    }

    func windowShouldClose(_ sender: NSWindow) -> Bool {
        let originalAllows = previous?.windowShouldClose?(sender) ?? true
        guard originalAllows else { return false }
        guard !closeAfterStop, let workspace else { return true }
        guard personAllowsStoppingAssistants(in: workspace) else { return false }
        return closesStoppingOperations(of: workspace, window: sender)
    }
}
