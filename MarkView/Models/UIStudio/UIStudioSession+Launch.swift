import Foundation

/// Finding the application and starting its development server.
extension StudioSession {
    /// Finds the project's web apps and starts the only one (or the one chosen).
    func start(_ chosen: WebAppTarget? = nil) {
        guard !closed else { return }
        handoff.refresh()
        startTask?.cancel()
        startTask = Task { [weak self] in
            guard let self else { return }
            self.set(.analyzing, "Looking for the project's web application")
            let root = self.root
            let found = await Task.detached { WebAppPreview.targets(root: root) }.value
            self.targets = found
            guard let target = chosen ?? WebAppPreview.single(of: found) else {
                await self.reportNoSingleTarget(found)
                return
            }
            await self.launch(target)
        }
    }

    /// Nothing was chosen and there is not exactly one application: ask for a choice, or say why none was found.
    private func reportNoSingleTarget(_ found: [WebAppTarget]) async {
        guard found.isEmpty else { return set(.analyzing, "Choose the application to open.") }
        let root = root
        let problem = await Task.detached { WebAppPreview.configurationProblem(root: root) }.value
        let example = WebAppPreview.configurationExample
        if let problem {
            set(.failed, ".markview/preview.json cannot be used: \(problem.reason). Write it as \(example), then try again.")
        } else {
            set(.noApplication, "UI Studio opens a web application: a project with a development server, or a folder of HTML pages. "
                + "This project has neither. If it starts in a way MarkView cannot see, declare it in .markview/preview.json, e.g. \(example).")
        }
    }

    private func launch(_ target: WebAppTarget) async {
        // A server this session started for another target never outlives the switch.
        await stopOwnedServer()
        self.target = target
        repair.repairLedger.reset()
        repair.signInVerdict = nil
        environmentReviewTried = false
        databaseSeedTried = false
        databaseSeedTask?.cancel()
        databaseSeedTask = nil
        reviewTask?.cancel()
        reviewTask = nil
        screenTask?.cancel()
        screenTask = nil
        screenWork = nil
        preparingScreens = []
        screenBook = StudioStore.loadScreenBook(root, appFolder: relativeAppFolder) ?? StudioScreenBook(appFolder: relativeAppFolder)
        sessionLog.add(.notice, "Opening \(target.label): `\(target.command)`")
        disclosures = StudioTargetLimits.disclosures(for: target)
        if target.isElectron {
            let folder = target.folder
            electronGlobals = await Task.detached { StudioTargetLimits.electronGlobals(in: folder) }.value
        }
        set(.starting, "Looking for a running development server")
        // Listening is enough: a GET of a server-rendered page waits for its data calls (BUG-076).
        // Only a server of this project is reused: another project's on the same port is not this one (BUG-156).
        var url = target.reuseRunningServer ? await WebAppPreview.firstListening(WebAppPreview.projectPorts(target.ports, root: root)) : nil
        if url == nil {
            set(.starting, "Starting `\(target.command)` in \(target.label)")
            url = await startServer(target)
        } else {
            ownsServer = false
        }
        guard !closed else { return }
        guard let url, let origin = StudioBridge.Origin(url: url) else {
            if state != .failed { set(.failed, "The development server did not answer.") }
            return
        }
        appURL = url
        appOrigin = origin
        simulator.appOrigin = origin.text
        await configureAuthMock(target)
        await installConnectionPolicy()
        beginMapping()
        set(.starting, "Loading the application")
        await restore()
        scheduleDatabaseSeed()
        scheduleEnvironmentReview()
        scheduleScreenWork()
    }

    func startServer(_ requested: WebAppTarget) async -> URL? {
        // Another project's server holds the expected port: this one starts on a free port, in PORT and in place of the declared one (BUG-156).
        let beside = await WebAppPreview.portBesideOtherServer(for: requested, root: root)
        let target = beside.map { requested.expecting($0.port) } ?? requested
        if let beside { sessionLog.add(.notice, "Port \(requested.ports[0]) is used by \(beside.other): the project's server is started on port \(beside.port)"
                                        + (target.command == requested.command ? " (PORT=\(beside.port))" : ": `\(target.command)`")) }
        guard await hasFreePort(target) else { return nil }
        guard await installMissingDependencies(of: requested, startingAs: target, onPort: beside?.port) else { return nil }
        guard let server = await spawnServer(target, onPort: beside?.port) else { return nil }
        // The agent reads the project while the server starts; the page waits for it before it loads (BUG-074).
        beginAhead(scenario.route)
        return await awaitAddress(of: server, target: target)
    }

    /// False, with the failure shown, when a server that must not be reused already holds a configured port.
    private func hasFreePort(_ target: WebAppTarget) async -> Bool {
        let occupied = target.reuseRunningServer ? nil : await WebAppPreview.firstListening(target.ports)
        guard !closed, !Task.isCancelled else { return false }
        if let occupied {
            set(.failed, "The configured port \(occupied.port ?? 0) is already in use. Stop that server or choose a free port.")
            return false
        }
        return true
    }

    /// Installs the application's missing packages before its server starts; false when the server must not start.
    private func installMissingDependencies(of requested: WebAppTarget, startingAs target: WebAppTarget, onPort port: Int?) async -> Bool {
        let root = self.root, retry = failedInstallFolder == target.folder
        let install = await Task.detached { WebAppPreview.missingDependencies(for: requested, root: root, retry: retry) }.value
        guard !closed, !Task.isCancelled else { return false }
        guard let install else { return true }
        failedInstallFolder = target.folder
        set(.starting, "Installing the application's dependencies (`\(install.command)`)")
        guard await runInstaller(command: install.command, folder: install.folder) else { return false }
        failedInstallFolder = nil
        set(.starting, "Starting `\(requested.command)` in \(target.label)" + (port.map { " on port \($0)" } ?? ""))
        return true
    }

    private func runInstaller(command: String, folder: URL) async -> Bool {
        let environment = await StudioLaunchEnvironment.make()
        guard !closed, !Task.isCancelled else { return false }
        let installer = StudioDevServer(command: command, folder: folder, onOutput: { [weak self] text in
            Task { @MainActor in self?.refreshServerLog(); self?.logServerOutput(text) }
        })
        do { try installer.start(environment: environment.environment) }
        catch { set(.failed, "Could not install dependencies: \(error.localizedDescription)"); return false }
        server = installer
        ownsServer = true
        StudioDevServer.track(installer)
        let finished = await installer.waitForExit(timeout: 600)
        guard !closed, !Task.isCancelled, server === installer else { return false }
        let output = await Task.detached { [redactor] in redactor.redact(text: String(installer.output.suffix(12_000))) }.value
        guard !closed, !Task.isCancelled, server === installer else { return false }
        serverLog = output
        if !finished {
            await stopOwnedServer()
            set(.failed, "Installing dependencies timed out. See the output below, then try again.")
            return false
        }
        let code = installer.exitStatus ?? -1
        StudioDevServer.untrack(installer)
        server = nil
        guard code == 0 else {
            set(.failed, "Could not install the application's dependencies (exit \(code)). See the output below, then try again.")
            return false
        }
        return true
    }

    /// Starts the development server with the simulated connections and keeps it as the session's server.
    private func spawnServer(_ target: WebAppTarget, onPort port: Int?) async -> StudioDevServer? {
        var overrides = await prepareServerConnections(target)
        if let port { overrides["PORT"] = String(port) }
        let launch = await StudioLaunchEnvironment.make(overrides: overrides, nodePreload: Self.nodePreloadURL?.path)
        removedEnvironment = launch.removed
        serverLines = StudioLogLines()
        let server = StudioDevServer(command: target.command, folder: target.folder, onOutput: { [weak self] text in
            Task { @MainActor in
                self?.refreshServerLog()
                self?.logServerOutput(text)
            }
        }, onExit: { [weak self] server, code in
            // Only the session's current server reports its end: one it stopped or replaced on purpose does not.
            Task { @MainActor [weak self, weak server] in
                guard let self, let server, self.server === server else { return }
                self.serverEnded(code)
            }
        })
        do {
            try server.start(environment: launch.environment)
        } catch {
            set(.failed, error.localizedDescription)
            return nil
        }
        self.server = server
        ownsServer = true
        StudioDevServer.track(server)
        return server
    }

    /// Waits for the started server to listen and returns its address; nil, with the failure shown, when it does not.
    private func awaitAddress(of server: StudioDevServer, target: WebAppTarget) async -> URL? {
        let deadline = Date().addingTimeInterval(180)
        var round = 0
        while Date() < deadline, !closed {
            if let code = server.exitStatus {
                set(.failed, "The development server stopped (exit \(code)). See its output below.")
                return nil
            }
            // The server is up once it listens (BUG-076). Rendering the page to find out would make its data calls before
            // their rules are prepared, again on every probe; the first load waits for the first compile instead.
            if let printed = WebAppPreview.firstLocalURL(in: server.output), await WebAppPreview.isListening(printed.port ?? 80) {
                return await ownAddress(printed)
            }
            if round % 4 == 3, let listening = await WebAppPreview.firstListening(WebAppPreview.projectPorts(target.ports, root: root)) {
                firstLoadAfterStart = true
                return listening
            }
            round += 1
            try? await Task.sleep(nanoseconds: 500_000_000)
        }
        if !closed { set(.failed, "The development server did not print an address within 3 minutes.") }
        return nil
    }

    /// The address the server printed, unless another project also listens on its port.
    private func ownAddress(_ printed: URL) async -> URL? {
        // A server that took a port another project also listens on (another address family) is never shown.
        if let other = await WebAppPreview.otherServer(on: printed.port ?? 80, root: root) {
            await stopOwnedServer()
            set(.failed, "The development server listens on port \(printed.port ?? 80), which \(other) also listens on, so "
                + "the page could reach either. Make the project's server use another port, or stop the other server, then try again.")
            return nil
        }
        firstLoadAfterStart = true
        return URL(string: "\(printed.scheme ?? "http")://\(printed.host ?? "localhost"):\(printed.port ?? 80)/")
    }

    /// Stops the server this session started, without reporting it as a failure.
    func stopOwnedServer() async {
        guard ownsServer, let server else { return }
        self.server = nil
        await server.stop()
        StudioDevServer.untrack(server)
    }

    /// The visible tail of the server's output (BUG-082). Redacting it runs every credential pattern over 12,000
    /// characters, so it is done at most once per `serverLogInterval`, however fast the server prints, and off the main
    /// actor; output that arrives meanwhile is picked up by that refresh.
    private func refreshServerLog() {
        guard !serverLogRefreshPending else { return }
        serverLogRefreshPending = true
        startPartTask { session in
            try? await Task.sleep(nanoseconds: Self.serverLogInterval)
            session.serverLogRefreshPending = false
            guard let server = session.server else { return }
            let tail = String(server.output.suffix(12_000)), redactor = session.redactor
            let text = await Task.detached(priority: .utility) { redactor.redact(text: tail) }.value
            // A server stopped or replaced meanwhile keeps its log out of the current one.
            guard !session.closed, session.server === server else { return }
            session.serverLog = text
        }
    }

    static let serverLogInterval: UInt64 = 250_000_000

    private func serverEnded(_ code: Int32) {
        refreshServerLog()
        serverLines.flush().forEach { sessionLog.add(.server, problem: StudioLogFormat.looksLikeError($0), $0) }
        guard !closed, ownsServer else { return }
        set(.failed, "The development server stopped (exit \(code)).")
    }

    /// The development server's output, one entry per line (REQ-011); a line that reads like an error is a problem.
    private func logServerOutput(_ text: String) {
        for line in serverLines.feed(text) {
            sessionLog.add(.server, problem: StudioLogFormat.looksLikeError(line), line)
        }
    }
}
