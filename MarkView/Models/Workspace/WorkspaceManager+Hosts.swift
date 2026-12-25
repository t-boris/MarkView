import AppKit

// The narrow host protocols the window's parts ask of their window (`AR-17`).

/// What the terminals read of the window: the browser agents drive, and the editor (`AITerminalsController`).
extension WorkspaceManager: FileOperationsHost {}

/// The commands a view of this window asks of the window as a whole (`AR-14`): the window puts itself in its views' environment.
extension WorkspaceManager: WindowCommands {
    func openHTML(_ url: URL) { browser.openHTML(url) }
    func startInsight(at url: URL) { insight.start(at: url) }
    func discuss(about url: URL) { toolTabs.discussions.discuss(about: url) }
    func openTerminal(in folder: URL) { openTerminal(in: folder, startupCommand: nil, title: nil, activate: true) }

    func showSettings() { DDESettingsWindow.show(workspace: self) }
}

extension WorkspaceManager: AITerminalsHost {
    var browserControlID: UUID { browser.controlID }
    func registerBrowserControl() { browser.register() }
    func openInAppBrowser(_ url: URL) { browser.openInAppBrowser(url) }
    func terminalStarted() { tabs.startWatchingOpenFiles() }
}

/// What the window's browser asks of the window (`BrowserHost`).
extension WorkspaceManager: BrowserHostWindow {
    var controlWorkspace: any AgentControlWindow { self }
    var controlFeatures: FeatureStore { flow.features }
    var controlDeployments: DeploymentStore { toolTabs.deployments.store }
    var controlDiscussions: DiscussionStore { toolTabs.discussions.store }
}

/// The dev server Preview Web App starts is one of the window's terminals, and a picked page element goes to the shown AI terminal.
extension AITerminalsController: DevServerTerminals {}

/// What the research maps and jobs read of the window's tabs and do to them and to files (`ResearchMapController`).
extension WorkspaceManager: ResearchHost {
    func researchTab(for file: URL) -> ResearchTabText? {
        let path = file.standardizedFileURL.path
        guard let tab = tabs.openTabs.first(where: { $0.isFileBacked && $0.url.standardizedFileURL.path == path }) else { return nil }
        return ResearchTabText(text: tab.content, isModified: tab.isModified)
    }

    func researchTabSaved(_ file: URL, text: String) {
        let path = file.standardizedFileURL.path
        guard let index = tabs.openTabs.firstIndex(where: { $0.isFileBacked && $0.url.standardizedFileURL.path == path }) else { return }
        tabs.updateTab(at: index) { tab in
            tab.content = text
            tab.originalContent = text
            tab.isModified = false
        }
    }

    func researchEditorFile(documentID: UUID?, event: String) -> URL? {
        guard let index = tabs.editorTabIndex(documentID: documentID, event: event), tabs.openTabs[index].isFileBacked else { return nil }
        return tabs.openTabs[index].url
    }

    func researchWatchOpenFiles() { tabs.startWatchingOpenFiles() }

    func saveBeforeResearch(_ file: URL, action: String) -> Bool { tabs.saveBeforeReading(file, action: action) }

    func researchDocumentChanged(_ file: URL, content: String, applyToEdited: (String) -> String?) -> Bool {
        refreshFileTree()
        return tabs.fileRewritten(file, content: content, applyToEdited: applyToEdited)
    }

    func exportResearchPDF(_ markdown: String, fileName: String, near mapFile: URL) {
        PDFExporter.exportPDF(markdown: markdown, title: (fileName as NSString).deletingPathExtension, fileName: fileName,
                              baseURL: mapFile.deletingLastPathComponent(),
                              roots: DocumentFiles.roots(project: project.root, documents: tabs.openTabs.filter(\.isFileBacked).map(\.url)))
    }
}

/// What Recursive Insight reads of the window and does to its tabs (`InsightCoordinator`).
extension WorkspaceManager: InsightHost {
    var insightSessions: [InsightSession] {
        tabs.openTabs.compactMap { tab in
            if case .insight(let session) = tab.kind { return session }
            return nil
        }
    }

    var activeInsightSession: InsightSession? {
        guard let tab = activeTab, case .insight(let session) = tab.kind else { return nil }
        return session
    }

    func showInsightTab(_ session: InsightSession, placeholder: URL) {
        tabs.appendTab(OpenTab(url: placeholder, content: "", originalContent: "", kind: .insight(session)), activate: true)
    }

    func removeInsightTab(sessionID: UUID) {
        // The index is resolved now: tabs may have closed while the session was ending.
        guard let index = tabs.openTabs.firstIndex(where: {
            if case .insight(let session) = $0.kind { return session.id == sessionID }
            return false
        }) else { return }
        tabs.removeTab(at: index)
    }
}

extension WorkspaceManager: ProjectOperationsPresenter {
    func showOperationConsole(selecting id: String) {
        requests.operationSelectedRunID = id
        requests.operationConsoleVisible = true
    }

    func showOperationEditor(_ request: ProjectOperationEditRequest) {
        requests.operationEditRequest = request
    }

    var operationsHostWindow: NSWindow? { hostWindow }
}

/// What `CodeAndXRayCoordinator` needs of this window; the coordinator holds no other reference to it (`AR-14` step 11).
extension WorkspaceManager: CodeXRayHost {
    var operationsPresenter: (any ProjectOperationsPresenter)? { self }
    var activeXRayScope: String? {
        if case .architecture(let scope)? = tabs.activeTab?.kind { return scope }
        return nil
    }
    var activeTabURL: URL? { tabs.activeTab?.url }
    var gitBranch: String { gitClient.branch }
    var defaultAuthor: String { flow.features.defaultOwner }

    func openTabContent(for url: URL) -> String? { tabs.content(ofOpen: url) }

    func showFileChangeViewer() { openTool(.changeReview) }

    func scrollToText(_ text: String) {
        NotificationCenter.default.post(.scrollToText, for: self, object: text)
    }

    func startRecursiveInsight(at target: URL?, title: String?) { insight.start(at: target, title: title) }

    func fixInPullRequest(_ number: Int?, prompt: String, work: ParallelWork) async -> String? {
        await flow.fixInPullRequest(number, prompt: prompt, work: work)
    }

    func sendToAssistant(_ prompt: String, submit: Bool, work: ParallelWork) -> TerminalSession? {
        terminals.sendToAssistant(prompt, submit: submit, work: work)
    }

    /// Bring the X-Ray tab of `scope` to the front, opening it when it is not there yet.
    func showXRayTab(scope: String, root: URL) {
        chrome.showCenter = true
        layout.workspaceArea = .projectMap
        tabs.showArchitectureTab(scope: scope, root: root)
    }

    func openQAScenario(_ id: String) { toolTabs.openQAScenario(id) }
}


extension WorkspaceManager: AgentControlWindow {
    var controlTerminalSessions: [TerminalSession] { terminals.sessions }
    var controlTerminalRoot: URL? { terminals.root }
    var controlShownTerminalID: UUID? { terminals.shownID }
    func controlActivity(for session: TerminalSession) -> AgentActivity? {
        terminals.activity.entries.first { $0.id == session.id }?.activity
    }
    func openControlTerminal(_ profile: TerminalProfile, resuming: Bool) -> TerminalSession? {
        terminals.openAITerminal(profile, resuming: resuming)
    }
    func controlIntakeFinished(_ kind: IntakeKind, outcome: FeatureAssistant.IntakeOutcome) { flow.intakeFinished(kind, outcome: outcome) }
    func controlStartImplementation(_ url: URL, done: DefinitionOfDone, in terminal: TerminalSession) {
        flow.startImplementation(url, done: done, in: terminal)
    }
    func controlFixBug(_ url: URL, in terminal: TerminalSession) { flow.fixBugWithAI(url, in: terminal) }
}
