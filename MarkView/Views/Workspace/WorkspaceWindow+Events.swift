import SwiftUI
import UniformTypeIdentifiers
#if canImport(MarkViewCore)
import MarkViewCore
#endif

/// What a workspace window reacts to and presents: notifications, sheets, its title and session, and the files it is asked to open.
extension WorkspaceWindow {
    /// Drops, menu commands, the tab the person switches to and the folder picker.
    func followingWorkspace<Content: View>(_ content: Content) -> some View {
        content
        .onDrop(of: [UTType.fileURL], isTargeted: nil) { providers in
            handleFileDrop(providers)
        }
        .onReceive(NotificationCenter.default.publisher(for: .exportPDFRequested)) { notification in
            if notification.isFor(workspaceManager) { exportPDF() }
        }
        .onChange(of: tabs.activeTab?.id) { _ in showArea(for: tabs.activeTab) }
        // NOTE: Do NOT use .onOpenURL — it causes SwiftUI to intercept
        // folder URLs, preventing application:open: from receiving them.
        .focusedSceneValue(\.workspaceManager, workspaceManager)
        .focusedSceneValue(\.workspaceHasFolder, fileTree.rootNode != nil)
        .fileImporter(isPresented: $showFolderPicker, allowedContentTypes: [.folder]) { result in
            if case .success(let url) = result {
                workspaceManager.openFolder(url)
            }
        }
        .onReceive(NotificationCenter.default.publisher(for: .showFolderPicker)) { _ in
            guard isActiveWindow else { return }
            showFolderPicker = true
        }
        .overlay(alignment: .bottomTrailing) { AIToolJobsBanner(jobs: workspaceManager.aiJobs) }
    }

    private func showArea(for tab: OpenTab?) {
        guard let tab else {
            if layout.workspaceArea == .projectMap { layout.workspaceArea = .files }
            return
        }
        switch tab.kind {
        case .file, .image, .pdf, .archive, .tool, .terminal, .browser, .data, .prototype, .uiStudio, .cockpit:
            showFilesArea(for: tab)
        case .architecture, .insight:
            layout.workspaceArea = .projectMap
        case .github(let item):
            showGitArea(for: item)
        }
        chrome.showCenter = true
    }

    private func showFilesArea(for tab: OpenTab) {
        lastFilesTab = tab.id
        layout.workspaceArea = .files
        if case .file = tab.kind,
           let feature = workspaceManager.flow.features.locate(tab.url)?.feature {
            workspaceManager.flow.showFeatureContext(feature.slug)
        }
    }

    private func showGitArea(for item: GitHubItem) {
        layout.workspaceArea = .files
        switch item {
        case .issue: layout.gitSection = .issues
        case .pullRequest: layout.gitSection = .pullRequests
        case .run: layout.gitSection = .actions
        }
    }

    /// The sheets that work on documents and the project's features.
    func presentingDocumentSheets<Content: View>(_ content: Content) -> some View {
        content
        .sheet(item: $requests.pdfBookSelection) { selection in
            BookPDFExportView(selection: selection, project: workspaceManager.aiProject,
                              drafts: workspaceManager.pdfBookDrafts, database: workspaceManager.semanticDatabase)
        }
        .sheet(isPresented: graphCreatorSheetBinding) {
            GraphCreatorSheet(
                workspaceManager: workspaceManager,
                isPresented: graphCreatorSheetBinding,
                preselectedType: requests.pendingGraphCreatorType ?? "architecture"
            )
        }
        .sheet(isPresented: $requests.showPrototypeCreator) {
            PrototypeCreatorSheet(workspaceManager: workspaceManager, prototypes: workspaceManager.toolTabs.prototypes, isPresented: $requests.showPrototypeCreator,
                                  mode: requests.prototypeCreatorMode)
        }
        .sheet(isPresented: Binding(get: { requests.doneRequest != nil },
                                    set: { if !$0 { requests.doneRequest = nil } })) {
            if let url = requests.doneRequest {
                DefinitionOfDoneSheet(root: workspaceManager.projectFolder, feature: url, launch: workspaceManager.flow.launchOptions(for: url),
                                      onStart: { done in workspaceManager.flow.startImplementation(url, done: done) },
                                      onPrepareCockpit: { done in workspaceManager.prepareCockpitImplementation(url, done: done) },
                                      previewLink: workspaceManager.flow.previewToReview(for: url)?.link,
                                      onOpenPreview: { workspaceManager.flow.openPreview(of: url) })
            }
        }
        .sheet(isPresented: $chrome.showGlobalSearch) {
            SharedSearchView()
                .environmentObject(workspaceManager)
                .windowThemed(workspaceManager.theme)
        }
    }

    /// The sheets of project operations, intake, new projects and publishing.
    func presentingProjectSheets<Content: View>(_ content: Content) -> some View {
        content
        .sheet(isPresented: $requests.operationConsoleVisible) {
            if let store = workspaceManager.projectOperations {
                ProjectOperationConsole(store: store)
            }
        }
        .sheet(item: $requests.operationEditRequest) { request in operationEditor(for: request) }
        .sheet(item: $requests.intake) { request in
            IntakeSheet(request: request, flow: workspaceManager.flow, research: workspaceManager.research, codeXRay: workspaceManager.codeXRay)
        }
        .sheet(item: $requests.newProject) { request in
            NewProjectSheet(request: request, workspaceManager: workspaceManager)
        }
        .sheet(isPresented: $requests.gitHubPublishRequested) { gitHubPublishSheet }
    }

    @ViewBuilder
    private func operationEditor(for request: ProjectOperationEditRequest) -> some View {
        if let store = workspaceManager.projectOperations {
            let nodes = workspaceManager.codeXRay.architecture.snapshot?.view("deployment")?.nodes
                .filter { !["root", "moduleRef", "step"].contains($0.kind) }
                .map { ProjectOperation.Node(id: $0.id, name: $0.name) } ?? []
            ProjectOperationEditor(store: store, request: request, deploymentNodes: nodes)
        }
    }

    @ViewBuilder
    private var gitHubPublishSheet: some View {
        if let root = fileTree.rootNode?.url {
            GitHubPublishSheet(root: root, workspaceManager: workspaceManager)
        } else {
            VStack(spacing: 10) {
                Text("Open a folder first, then publish it to GitHub.")
                Button("Close") { requests.gitHubPublishRequested = false }.keyboardShortcut(.defaultAction)
            }
            .padding(20)
        }
    }

    /// The window's own state for the views below, its title, and what follows the open folder.
    func carryingWindowIdentity<Content: View>(_ content: Content) -> some View {
        content
        // One for the whole window: `@WindowStorage` in any view below reads this window's own values.
        .environmentObject(workspaceManager.windowUI)
        .environment(\.openDictationSettings, { [weak workspaceManager] in
            Task { @MainActor in DDESettingsWindow.show(workspace: workspaceManager) }
        })
        .navigationTitle(WindowTitle.text(version: MarkViewApp.version, folderName: workspaceFolderName))
        .background(WindowAccessor(window: $hostWindowRef))
        .onChange(of: fileTree.rootNode?.url) { _ in updateWindowIdentity() }
        .task(id: fileTree.rootNode?.url) {
            await changeReview.open(fileTree.rootNode?.url)
            while !Task.isCancelled {
                do { try await Task.sleep(nanoseconds: 120_000_000_000) }
                catch { break }
                await changeReview.refresh()
            }
        }
        .onChange(of: workspaceManager.project.rootOpenedAsFolder) { _ in updateWindowIdentity() }
    }

    /// Finder requests, the window becoming known or key, and the session restore.
    func takingOpenRequests<Content: View>(_ content: Content) -> some View {
        content
        // Finder "Open With" / Quick Action: requests wait in
        // MarkViewApp.pendingOpenURLs until the active window takes them.
        // Drain on every moment this window may have become eligible — a new
        // request, its NSWindow becoming known (cold launch: the request
        // arrives before WindowAccessor resolves), or the window becoming key.
        .onReceive(NotificationCenter.default.publisher(for: .openInActiveWindow)) { _ in
            drainPendingOpens(trigger: "request")
        }
        .onChange(of: hostWindowRef) { ref in
            if let window = ref.window { workspaceManager.theme.attach(window) }
            updateWindowIdentity()
            attachWindowSession()
        }
        .onReceive(NotificationCenter.default.publisher(for: NSWindow.didBecomeKeyNotification)) { note in
            guard let window = note.object as? NSWindow, window === hostWindow else { return }
            drainPendingOpens(trigger: "didBecomeKey")
        }
        .onAppear {
            // File › New Project… from a window with a folder: this new window takes it.
            if MarkViewApp.pendingNewProject {
                MarkViewApp.pendingNewProject = false
                requests.newProject = NewProjectRequest()
            }
        }
    }

    /// Title, proxy icon and project color follow the workspace root: every way of opening,
    /// restoring or closing a folder changes `rootNode`.
    private func updateWindowIdentity() {
        let root = fileTree.rootNode?.url
        workspaceFolderName = root.map(WindowTitle.folderName(of:))
        hostWindow?.titleVisibility = .hidden
        hostWindow?.titlebarAppearsTransparent = true
        hostWindow?.styleMask.insert(.fullSizeContentView)
        hostWindow?.isMovableByWindowBackground = true
        hostWindow?.representedURL = root
        projectKey = workspaceManager.projectFolder.map(ProjectColor.projectKey(for:))
        // Agents driving MarkView see every window, also one with nothing open yet.
        workspaceManager.hostWindow = hostWindow
        if hostWindow != nil { workspaceManager.browser.register() }
    }

    private func attachWindowSession() {
        guard let window = hostWindow, !sessionAttached else { return }
        sessionAttached = true
        workspaceManager.taskBag.store(Task { @MainActor in
            // The controller keeps this action for every window it opens later: it captures the action only, not this view and
            // its window (BUG-138).
            await WindowSessionController.shared.attach(id: windowSessionID, window: window, workspace: workspaceManager) { [openWindow] id in
                openWindow(id: WindowSessionController.sceneID, value: id)
            }
            restorationComplete = true
            drainPendingOpens(trigger: "restorationComplete")
        }, for: "attach-session")
    }

    /// True when this view's window should receive "open in active window"
    /// requests: the key window, or the frontmost visible window while the app
    /// is still activating and no window is key yet.
    private var isActiveWindow: Bool {
        guard let hostWindow else { return false }
        if let key = NSApp.keyWindow { return hostWindow === key }
        let frontmost = NSApp.orderedWindows.first { $0.isVisible && !$0.className.contains("Panel") }
        return hostWindow === frontmost
    }

    /// Open all queued external requests in this window if it is the active one.
    /// The queue is emptied before opening, so exactly one window takes them.
    private func drainPendingOpens(trigger: String) {
        guard restorationComplete, !MarkViewApp.pendingOpenURLs.isEmpty, isActiveWindow else { return }
        let urls = MarkViewApp.pendingOpenURLs
        MarkViewApp.pendingOpenURLs.removeAll()
        WorkspaceManager.debugLog("openInActiveWindow (\(trigger), window empty: \(workspaceManager.isBlank)): opening \(urls.map(\.path))")
        // Plain files on their own are shown as documents, without the file tree and the agents panel: in this window when
        // it is empty, else in a window of their own, so a project window keeps its panels. A request with a folder in
        // it, and a window that cannot open another one yet, open as before.
        let files = urls.filter { !isFolder($0) }
        if files.count == urls.count {
            if workspaceManager.isBlank {
                workspaceManager.openDocumentsOnly(files)
                return
            }
            if WindowSessionController.shared.openDocumentWindow(files: files) { return }
        }
        for url in urls { openURL(url) }
    }

    private func isFolder(_ url: URL) -> Bool {
        (try? url.resourceValues(forKeys: [.isDirectoryKey]).isDirectory) ?? false
    }

    private func openURL(_ url: URL) {
        if isFolder(url) { workspaceManager.openFolder(url) } else { workspaceManager.openFile(url) }
    }

    private var graphCreatorSheetBinding: Binding<Bool> {
        Binding(
            get: { requests.pendingGraphCreatorType != nil },
            set: { isPresented in
                if !isPresented {
                    workspaceManager.dismissGraphCreator()
                }
            }
        )
    }

    private func exportPDF() {
        guard tabs.activeTabIndex >= 0,
              tabs.activeTabIndex < tabs.openTabs.count else { return }

        let activeTab = tabs.openTabs[tabs.activeTabIndex]
        let fileName = activeTab.url.deletingPathExtension().lastPathComponent + ".pdf"
        NotificationCenter.default.post(.performPDFExport, for: workspaceManager, object: fileName)
    }

    private func handleFileDrop(_ providers: [NSItemProvider]) -> Bool {
        for provider in providers {
            provider.loadItem(forTypeIdentifier: UTType.fileURL.identifier, options: nil) { data, _ in
                guard let data = data as? Data,
                      let path = String(data: data, encoding: .utf8),
                      let url = URL(string: path) else { return }

                DispatchQueue.main.async { openDropped(url) }
            }
        }
        return true
    }

    private func openDropped(_ url: URL) {
        if isFolder(url) {
            workspaceManager.openFolder(url)
        } else if FileType.isOpenable(url) {
            workspaceManager.openFile(url)
        }
    }
}
