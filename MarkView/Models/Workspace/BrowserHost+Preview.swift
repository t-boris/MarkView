import Foundation
#if canImport(MarkViewCore)
#endif

/// Preview Web App: finding the project's web app, starting its dev server and showing it in a browser tab.
extension BrowserHost {
    // MARK: - Preview Web App

    /// Preview Web App: the project's web app in a browser tab. A development server that
    /// already answers is shown at once; otherwise the app's dev script runs in a terminal
    /// tab and the tab shows the server as soon as it prints its address or a port answers.
    func previewWebApp() {
        if let index = tabs.openTabs.firstIndex(where: { tab in
            if case .browser(let session) = tab.kind { return session.isAppPreview }
            return false
        }), case .browser(let session) = tabs.openTabs[index].kind {
            // One preview tab per window: bring it back and look again.
            tabs.activeTabIndex = index
            layout.workspaceArea = .files
            chrome.showCenter = true
            findWebApp(for: session)
            return
        }
        let session = open(nil)
        findWebApp(for: session)
    }

    private func findWebApp(for session: BrowserSession) {
        session.isAppPreview = true
        session.preview = .searching
        guard let root = project.root else {
            session.preview = .noApp(problem: nil)
            return
        }
        tasks.store(Task { [weak self] in
            let targets = await Self.webAppTargets(in: root)
            guard let self, !Task.isCancelled else { return }
            if let only = WebAppPreview.single(of: targets) {
                self.browserSession(session, startWebApp: only)
            } else if !targets.isEmpty {
                session.preview = .choose(targets)
            } else if let url = await WebAppPreview.runningServer(expecting: [], root: root) {
                session.showPreview(url)
            } else {
                session.preview = .noApp(problem: await Self.webAppConfigurationProblem(in: root))
            }
        }, for: "findWebApp:" + session.id.uuidString)
    }

    /// The web apps in a project, found on the disk off the main actor.
    private nonisolated static func webAppTargets(in root: URL) async -> [WebAppTarget] {
        WebAppPreview.targets(root: root)
    }

    /// Why the project's own `.markview/preview.json` was not used, read off the main actor (BUG-155).
    private nonisolated static func webAppConfigurationProblem(in root: URL) async -> WebAppPreview.ConfigurationProblem? {
        WebAppPreview.configurationProblem(root: root)
    }

    /// Show `target` in `session`: at once when its server answers, else after starting it.
    func browserSession(_ session: BrowserSession, startWebApp target: WebAppTarget) {
        session.preview = .starting(target, started: false)
        if target.isElectron { session.standInForElectron() }
        tasks.store(Task { [weak self] in
            await self?.start(target, in: session)
        }, for: "startWebApp:" + session.id.uuidString)
    }

    private func start(_ target: WebAppTarget, in session: BrowserSession) async {
        if !target.reuseRunningServer, let occupied = await WebAppPreview.firstListening(target.ports) {
            session.preview = .portInUse(target, occupied.port ?? 0)
            return
        }
        // Only a server of this project is shown: another project's on the same port is not this one (BUG-156).
        let root = project.root ?? target.folder
        if target.reuseRunningServer, let url = await WebAppPreview.runningServer(expecting: target.ports, root: root) {
            session.showPreview(url)
            return
        }
        // Another project's server on the expected port: this one is started on a free port, given in PORT and in place of
        // the port the project declares.
        let beside = await WebAppPreview.portBesideOtherServer(for: target, root: root)
        let moved = beside.map { target.expecting($0.port) }
        let command = moved.map { "PORT=\($0.ports[0]) " + $0.command } ?? target.command
        guard let terminal = devServerTerminal(for: target, command: command) else { return }
        session.previewTerminalID = terminal.id
        session.preview = .starting(target, started: true)
        await awaitDevServer(of: target, root: root, ports: moved?.ports ?? target.ports, on: (terminal, session))
    }

    /// The terminal the app's dev script runs in: the one a preview started before when the app's server may be reused, else a new
    /// one. Nil when the window is gone.
    private func devServerTerminal(for target: WebAppTarget, command: String) -> TerminalSession? {
        let key = target.folder.standardizedFileURL.path
        if target.reuseRunningServer, let existing = terminals.previewTerminal(forApp: key) { return existing }
        guard let window else { return nil }
        let terminal = window.openTerminal(in: target.folder, startupCommand: command, title: "Dev server", activate: false)
        if target.reuseRunningServer { terminals.rememberPreviewTerminal(terminal, forApp: key) }
        // A terminal tab starts its shell when its page is shown; this one starts now and
        // keeps the output until the tab is opened.
        terminal.start()
        return terminal
    }

    /// Waits up to three minutes for the address the terminal prints, or for a port the terminal's processes listen on (BUG-185).
    private func awaitDevServer(of target: WebAppTarget, root: URL, ports expected: [Int],
                                on shown: (terminal: TerminalSession, session: BrowserSession)) async {
        let session = shown.session
        let watch = DevServerWatch()
        let observation = shown.terminal.outputEvents.sink { [weak watch] data in watch?.read(data) }
        defer { observation.cancel() }
        let deadline = Date().addingTimeInterval(180)
        var ports = WebAppPreview.PortWatch()
        while Date() < deadline {
            guard !session.isClosed, !Task.isCancelled, case .starting = session.preview else { return }
            if let url = watch.url, await WebAppPreview.firstAnswering([url.port ?? 80], timeout: 1) != nil {
                await showAnnounced(url, of: target, root: root, in: session)
                return
            }
            if let port = await WebAppPreview.pagePort(root: root, group: shown.terminal.shellPID, expected: expected, watch: &ports),
               let url = URL(string: "http://localhost:\(port)/") {
                guard !session.isClosed, !Task.isCancelled, case .starting = session.preview else { return }
                session.showPreview(url)
                return
            }
            try? await Task.sleep(nanoseconds: 700_000_000)
        }
        if case .starting = session.preview { session.preview = .timedOut(target) }
    }

    /// Shows the address the dev server printed. A server that took a port another project also listens on is never shown: either
    /// could answer.
    private func showAnnounced(_ url: URL, of target: WebAppTarget, root: URL, in session: BrowserSession) async {
        if await WebAppPreview.otherServer(on: url.port ?? 80, root: root) != nil {
            session.preview = .portInUse(target, url.port ?? 80)
        } else {
            session.showPreview(url)
        }
    }

    func browserSessionShowTerminal(_ session: BrowserSession) {
        guard let id = session.previewTerminalID,
              let index = tabs.openTabs.firstIndex(where: { tab in
                  if case .terminal(let terminal) = tab.kind { return terminal == id }
                  return false
              }) else { return }
        tabs.activeTabIndex = index
    }
}
