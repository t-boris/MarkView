import SwiftUI
import UniformTypeIdentifiers
import os
#if canImport(MarkViewCore)
import MarkViewCore
#endif

// MARK: - Custom UTType for Markdown
extension UTType {
    static let markdownText = UTType(importedAs: "net.daringfireball.markdown", conformingTo: .plainText)
}

// MARK: - Custom NSApplication subclass
// Captures open-document Apple Events BEFORE SwiftUI can intercept them.
// Set as NSPrincipalClass in Info.plist.
class MarkViewApplication: NSApplication {
    /// URLs received via Apple Events before any UI is ready
    static var launchURLs: [URL] = []
    private static func debugLog(_ msg: String) {
        AppLog.app.debug("[NSApp] \(msg)")
    }

    override init() {
        super.init()
        Self.debugLog("MarkViewApplication init — registering Apple Event handler")
        NSAppleEventManager.shared().setEventHandler(
            self,
            andSelector: #selector(handleOpenDocumentsEvent(_:withReplyEvent:)),
            forEventClass: AEEventClass(kCoreEventClass),
            andEventID: AEEventID(kAEOpenDocuments)
        )
    }

    required init?(coder: NSCoder) {
        super.init(coder: coder)
    }

    @objc private func handleOpenDocumentsEvent(_ event: NSAppleEventDescriptor, withReplyEvent reply: NSAppleEventDescriptor) {
        Self.debugLog("handleOpenDocumentsEvent fired")
        guard let docList = event.paramDescriptor(forKeyword: keyDirectObject) else {
            Self.debugLog("  no keyDirectObject")
            return
        }
        for i in 1...docList.numberOfItems {
            guard let desc = docList.atIndex(i) else { continue }
            if let fileURLDesc = desc.coerce(toDescriptorType: typeFileURL) {
                let data = fileURLDesc.data
                if let urlString = String(data: data, encoding: .utf8),
                   let url = URL(string: urlString) {
                    Self.launchURLs.append(url)
                    Self.debugLog("  captured URL: \(url.path)")
                }
            } else if let pathDesc = desc.coerce(toDescriptorType: typeUTF8Text),
                      let path = pathDesc.stringValue {
                Self.launchURLs.append(URL(fileURLWithPath: path))
                Self.debugLog("  captured path: \(path)")
            }
        }
        Self.debugLog("  total captured: \(Self.launchURLs.count)")
    }
}

final class MarkViewAppDelegate: NSObject, NSApplicationDelegate {
    var onOpenURLs: (([URL]) -> Void)?

    func applicationSupportsSecureRestorableState(_ app: NSApplication) -> Bool {
        true
    }

    func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
        // task: the quit itself: it answers `.terminateLater` and replies when the stores have saved; nothing may cancel it
        Task { @MainActor in
            guard await ProjectOperationsStore.stopAllBeforeQuit(prompts: AlertPrompts()) else {
                sender.reply(toApplicationShouldTerminate: false)
                return
            }
            AssistantQuestions.shared.freezeRecord()
            await RemoteRelaySettings.finishBeforeQuit()
            await RemoteConnectionsStore.shared.finishPendingChanges()
            // The window session is saved on a best-effort basis: an unwritable file never cancels the quit.
            await WindowSessionController.shared.saveBeforeTermination()
            await CockpitAgentRegistry.cancelAllAndWait(reason: "MarkView is closing.")
            sender.reply(toApplicationShouldTerminate: true)
        }
        return .terminateLater
    }

    /// Quitting for real (not when the user keeps a running project operation): stop the assistants of headless runs
    /// so none keeps working, and spending tokens, for a window that is gone.
    func applicationWillTerminate(_ notification: Notification) {
        AgentToolServer.shutdown()
        RemoteConnectionsStore.shared.suspend()
        CockpitAgentRegistry.cancelAll(reason: "MarkView is closing.")
        AgentProcesses.terminateAll()
    }


    func log(_ msg: String) {
        AppLog.appDelegate.debug("[AppDelegate] \(msg)")
    }

    func applicationDidFinishLaunching(_ notification: Notification) {
        log("applicationDidFinishLaunching")
        // Migrate legacy agent-wide MCP switches into per-service selections and agent configs once at startup (DEC-004).
        DispatchQueue.global(qos: .utility).async {
            AgentMCPServices.migrateAllIfNeeded()
        }
        // Listen for agents from the start, not when the first folder opens: an agent that drives the app opens it.
        _ = AgentToolServer.socketPath
        AssistantNotifier.start()
        // task: one sweep at launch of the sessions one-shot runs of a MarkView that crashed left on disk; it touches no window
        Task.detached(priority: .utility) { await KeptSessions.deleteLeftovers() }
        // The calls recorded before the usage ledger are read into it once; a later start finds it done.
        DispatchQueue.global(qos: .utility).async { EarlierCallLog.bringIn() }
        // The assistants' own session logs are read into the usage ledger from now on, whoever started the sessions.
        SessionUsageIntake.shared.start()
        // One app-wide poll for Finder Quick Action requests (`AR-19`): started with the app, so a request is taken with or without a
        // window; `enqueueOpen` holds it until a window shows it.
        FinderOpenRequests.shared.start { MarkViewApp.enqueueOpen($0) }
        ensureWindowExists()
    }

    func applicationDidBecomeActive(_ notification: Notification) {
        ensureWindowExists()
    }

    private func ensureWindowExists() {
        // task: one-shot check 0.3 s after launch that a window exists; touches only NSApp
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.3) {
            let visibleWindows = NSApp.windows.filter { ($0.isVisible || $0.isMiniaturized) && !$0.className.contains("Panel") }
            if visibleWindows.isEmpty {
                AppLog.appDelegate.debug("[AppDelegate] No visible windows — creating one")
                // SwiftUI's built-in new window action
                NSApp.sendAction(#selector(NSResponder.newWindowForTab(_:)), to: nil, from: nil)
            }
        }
    }

    func application(_ application: NSApplication, open urls: [URL]) {
        log("application:open: \(urls.count) URLs")
        for url in urls {
            log("  URL: \(url.path)")
        }
        MarkViewApp.enqueueOpen(urls)
    }
}

struct MarkViewApp: App {
    @NSApplicationDelegateAdaptor(MarkViewAppDelegate.self) private var appDelegate
    @FocusedValue(\.workspaceManager) private var activeWorkspace
    @FocusedValue(\.workspaceHasFolder) private var activeWorkspaceHasFolder
    /// The layout presets of View > Layout (`AR-33`).
    @ObservedObject private var layouts = LayoutCatalog.shared

    /// Marketing version from Info.plist, shown in each workspace window's title (ContentView).
    static let version = Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? ""

    init() {
        _ = RemoteConnectionsStore.shared
    }

    var body: some Scene {
        Self.debugLogStatic("MarkViewApp body evaluated")
        return WindowGroup(id: WindowSessionController.sceneID, for: UUID.self) { id in
            ContentView(windowSessionID: id.wrappedValue)
                .appFontScaled()
                .frame(minWidth: 900, minHeight: 600)
                .onAppear { handleOpenRequests() }
        } defaultValue: {
            UUID()
        }
        .commands {
            fileCommands
            viewCommands
        }
    }

    private func handleOpenRequests() {
        appDelegate.log("ContentView onAppear START")
        // Handle files/folders opened via Finder Services
        appDelegate.onOpenURLs = { urls in
            appDelegate.log("onOpenURLs callback fired with \(urls.count) URLs")
            Self.enqueueOpen(urls)
        }

        appDelegate.log("ContentView onAppear: handler set")
    }

    // MARK: - File Menu

    @CommandsBuilder private var fileCommands: some Commands {
        CommandGroup(after: .newItem) {
            openAndCloseItems
            Divider()

            Button("Link Folder…") {
                activeWorkspace?.project.chooseFoldersToLink()
            }
            .disabled(activeWorkspaceHasFolder != true)

            Divider()
            metadataItems
        }

        CommandGroup(replacing: .saveItem) {
            Button("Save") {
                activeWorkspace?.tabs.saveActiveFile()
            }
            .keyboardShortcut("s", modifiers: .command)
        }

        CommandGroup(after: .saveItem) {
            Button("Export PDF Book…") { activeWorkspace?.presentPDFBook() }
                .keyboardShortcut("e", modifiers: [.command, .shift])
                .disabled(activeWorkspace == nil)
            Button("Export PDF...") {
                exportPDF()
            }
            .keyboardShortcut("e", modifiers: .command)
        }
    }

    @ViewBuilder private var openAndCloseItems: some View {
        Button("Open File...") {
            openFile()
        }
        .keyboardShortcut("o", modifiers: .command)

        Button("Open Folder...") {
            NotificationCenter.default.post(name: .showFolderPicker, object: nil)
        }
        .keyboardShortcut("o", modifiers: [.command, .shift])

        Button("New Project…") {
            newProject()
        }

        Button("Publish to GitHub…") {
            activeWorkspace?.requests.gitHubPublishRequested = true
        }
        .disabled(activeWorkspaceHasFolder != true)

        Button("Close Folder") {
            activeWorkspace?.closeFolder()
        }
        .disabled(activeWorkspaceHasFolder != true)
    }

    @ViewBuilder private var metadataItems: some View {
        Button("Recreate Metadata…") {
            activeWorkspace?.removeMetadata(recreate: true)
        }
        .disabled(activeWorkspaceHasFolder != true)

        Button("Remove Metadata…") {
            activeWorkspace?.removeMetadata(recreate: false)
        }
        .disabled(activeWorkspaceHasFolder != true)
    }

    // MARK: - View Menu

    @CommandsBuilder private var viewCommands: some Commands {
        CommandGroup(after: .toolbar) {
            Divider()
            panelItems

            toolMenuItems(.afterAgents)

            codeAndBrowserItems

            toolMenuItems(.afterWebPreview)

            Divider()

            Menu("Layout") {
                LayoutMenuItems(library: layouts.library, enabled: activeWorkspaceHasFolder == true,
                                apply: { activeWorkspace?.applyLayoutPreset($0) }, reload: { layouts.startReload() })
            }
        }

        CommandGroup(after: .appSettings) {
            Button("DDE Settings...") {
                DDESettingsWindow.show(workspace: activeWorkspace)
            }
            .keyboardShortcut(",", modifiers: [.command, .shift])
        }
    }

    @ViewBuilder private var panelItems: some View {
        Button("Search Project…") {
            activeWorkspace?.chrome.showGlobalSearch = true
        }
        .keyboardShortcut("k", modifiers: [.command, .shift])

        Button("Theme…") {
            activeWorkspace?.theme.showsPicker = true
        }
        .keyboardShortcut("t", modifiers: [.command, .shift])

        Button("Toggle File Tree") {
            activeWorkspace?.chrome.toggleNavigation()
        }
        .keyboardShortcut("1", modifiers: [.command])

        Button("Toggle Right Panel") {
            activeWorkspace?.chrome.toggleRightPanel()
        }
        .keyboardShortcut("2", modifiers: [.command])

        Button("Agents") {
            activeWorkspace?.toggleAIConsole()
        }
        .keyboardShortcut("3", modifiers: [.command])
    }

    @ViewBuilder private var codeAndBrowserItems: some View {
        Button("X-Ray") {
            activeWorkspace?.codeXRay.openArchitecture()
        }
        .keyboardShortcut("4", modifiers: [.command])
        .disabled(activeWorkspaceHasFolder != true)

        Button("Browser") {
            activeWorkspace?.browser.open(nil)
        }
        .keyboardShortcut("5", modifiers: [.command])

        Button("Preview Web App") {
            activeWorkspace?.browser.previewWebApp()
        }
        .keyboardShortcut("6", modifiers: [.command])
        .disabled(activeWorkspaceHasFolder != true)
    }

    /// A window without a folder takes the new project; otherwise a new window does.
    private func newProject() {
        if let workspace = activeWorkspace, activeWorkspaceHasFolder != true {
            workspace.requests.newProject = NewProjectRequest()
        } else {
            Self.pendingNewProject = true
            newWindow()
        }
    }

    /// The View menu items of the tools registered for `slot` (`ToolRegistry`), in the registry's order.
    @ViewBuilder
    private func toolMenuItems(_ slot: ToolMenuSlot) -> some View {
        ForEach(ToolRegistry.shared.menuTools(slot)) { tool in
            Button(tool.title) {
                activeWorkspace?.openTool(tool.id)
            }
            .keyboardShortcut(tool.shortcut?.keyboardShortcut)
            .disabled(tool.menu?.requiresFolder == true && activeWorkspaceHasFolder != true)
        }
    }

    // MARK: - File Actions

    /// Check if Finder Quick Action wrote a path for us to open
    private static func debugLogStatic(_ msg: String) {
        AppLog.finder.debug("[Static] \(msg)")
    }

    private func openFile() {
        let panel = NSOpenPanel()
        panel.showsHiddenFiles = true
        panel.allowsMultipleSelection = false
        panel.canChooseDirectories = false

        panel.begin { [weak activeWorkspace] response in
            if response == .OK, let url = panel.url {
                activeWorkspace?.openFile(url)
            }
        }
    }

    /// File › New Project… asked for a new window: it shows the new-project sheet on appearing.
    static var pendingNewProject = false
    /// Files/folders requested from outside (Finder "Open With", Quick Action)
    /// that no window has taken yet. Durable until drained, so a request that
    /// arrives before any window is ready is never lost.
    static var pendingOpenURLs: [URL] = []

    /// Queue external open requests and signal windows to drain the queue.
    /// The active window's ContentView takes them (see `drainPendingOpens`).
    static func enqueueOpen(_ urls: [URL]) {
        guard !urls.isEmpty else { return }
        pendingOpenURLs.append(contentsOf: urls)
        debugLogStatic("enqueueOpen: \(urls.map(\.path)) (queue=\(pendingOpenURLs.count))")
        NotificationCenter.default.post(name: .openInActiveWindow, object: nil)
    }

    private func newWindow() {
        // Use SwiftUI's built-in new window action (we kept .newItem intact)
        NSApp.sendAction(#selector(NSResponder.newWindowForTab(_:)), to: nil, from: nil)
    }

    private func exportPDF() {
        guard let activeWorkspace else { return }
        NotificationCenter.default.post(.exportPDFRequested, for: activeWorkspace)
    }
}

// MARK: - Notifications for one window

extension NotificationCenter {
    /// Posts a notification that is for one window only: every window's observers hear it, and the ones of other windows ignore it
    /// (`Notification.isFor`). A scroll, a reveal or an export started in one window must not move another window.
    func post(_ name: Notification.Name, for workspace: any WindowCommands, object: Any? = nil, userInfo: [AnyHashable: Any] = [:]) {
        var info = userInfo
        info[Notification.workspaceKey] = ObjectIdentifier(workspace)
        post(name: name, object: object, userInfo: info)
    }
}

extension Notification {
    static let workspaceKey = "workspace"

    /// True when this notification was posted for `workspace`'s window. One posted for no window is for none.
    func isFor(_ workspace: any WindowCommands) -> Bool {
        (userInfo?[Self.workspaceKey] as? ObjectIdentifier) == ObjectIdentifier(workspace)
    }
}

// MARK: - Tool shortcuts
extension ToolShortcut {
    /// The SwiftUI shortcut of the registry's plain-data shortcut.
    var keyboardShortcut: KeyboardShortcut {
        var flags: EventModifiers = []
        if modifiers.contains(.command) { flags.insert(.command) }
        if modifiers.contains(.control) { flags.insert(.control) }
        if modifiers.contains(.option) { flags.insert(.option) }
        if modifiers.contains(.shift) { flags.insert(.shift) }
        return KeyboardShortcut(KeyEquivalent(key), modifiers: flags)
    }
}

// MARK: - Notification Names
extension Notification.Name {
    static let exportPDFRequested = Notification.Name("exportPDFRequested")
    static let openInActiveWindow = Notification.Name("openInActiveWindow")
    static let showFolderPicker = Notification.Name("showFolderPicker")
    static let performPDFExport = Notification.Name("PerformPDFExport")
    static let scrollToHeading = Notification.Name("ScrollToHeading")
    static let scrollToText = Notification.Name("ScrollToText")
    /// userInfo: "url" (URL), "line" (Int), optional "endLine" (Int).
    static let revealCodeLine = Notification.Name("RevealCodeLine")
    /// The Contents panel picked a key of a JSON / YAML file (`url`, `path` JSON, `line`).
    static let revealStructure = Notification.Name("RevealStructure")
}

// MARK: - Markdown Document Type
struct MarkdownDocument: FileDocument {
    static var readableContentTypes: [UTType] { [.markdownText, .plainText] }

    var text: String = ""

    init() {}

    init(configuration: ReadConfiguration) throws {
        if let data = configuration.file.regularFileContents {
            text = String(decoding: data, as: UTF8.self)
        }
    }

    func fileWrapper(configuration: WriteConfiguration) throws -> FileWrapper {
        let data = Data(text.utf8)
        return FileWrapper(regularFileWithContents: data)
    }
}
