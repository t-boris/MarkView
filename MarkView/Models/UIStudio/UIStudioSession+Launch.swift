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
            set(.failed, "\(WebAppPreview.configurationFile) cannot be used: \(problem.reason). Write it as \(example), then try again.")
        } else {
            set(.noApplication, "UI Studio opens a web application: a project with a development server, or a folder of HTML pages. "
                + "This project has neither. If it starts in a way MarkView cannot see, declare it in \(WebAppPreview.configurationFile), e.g. \(example).")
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
        // Only a server of this project is reused: another project's on the same port is not this one (BUG-156). It is
        // found by the ports the project's processes listen on, whichever port that is (BUG-185).
        var url = target.reuseRunningServer ? await WebAppPreview.runningServer(expecting: target.ports, root: root) : nil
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

    /// Starts the server and returns its address. A start that does not come up has its output read for what it asks
    /// for (BUG-184): that is done and the server is started again. Nil with the reason shown when nothing more can be done.
    func startServer(_ requested: WebAppTarget) async -> URL? {
        var target = requested
        var attempts: [StudioStartAdvice.Attempt] = []
        serverComingUp = true
        defer { serverComingUp = false }
        while true {
            switch await startOnce(target) {
            case .address(let url): return url
            case .shown: return nil
            case .failed(let failure):
                guard let next = await followOutput(of: failure, target: target, attempts: &attempts) else { return nil }
                target = next
            }
        }
    }

    /// How one start of the server ended.
    enum StartEnd {
        case address(URL)
        /// It cannot go on and the reason is shown, or the session closed.
        case shown
        /// It did not come up; its output may say why.
        case failed(StudioStartAdvice.Failure)
    }

    private func startOnce(_ requested: WebAppTarget) async -> StartEnd {
        // Another project's server holds the expected port: this one starts on a free port, in PORT and in place of the declared one (BUG-156).
        let beside = await WebAppPreview.portBesideOtherServer(for: requested, root: root)
        let target = beside.map { requested.expecting($0.port) } ?? requested
        if let beside { sessionLog.add(.notice, "Port \(requested.ports[0]) is used by \(beside.other): the project's server is started on port \(beside.port)"
                                        + (target.command == requested.command ? " (PORT=\(beside.port))" : ": `\(target.command)`")) }
        guard await hasFreePort(target) else { return .shown }
        if let ended = await installMissingDependencies(of: requested, startingAs: target, onPort: beside?.port) { return ended }
        guard let server = await spawnServer(target, onPort: beside?.port) else { return .shown }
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

    /// Installs the application's missing packages before its server starts; nil when the server may start.
    private func installMissingDependencies(of requested: WebAppTarget, startingAs target: WebAppTarget, onPort port: Int?) async -> StartEnd? {
        let root = self.root, retry = failedInstallFolder == target.folder
        let install = await Task.detached { WebAppPreview.missingDependencies(for: requested, root: root, retry: retry) }.value
        guard !closed, !Task.isCancelled else { return .shown }
        guard let install else { return nil }
        failedInstallFolder = target.folder
        set(.starting, "Installing the application's dependencies (`\(install.command)`)")
        switch await runToItsEnd(install.command, in: install.folder, environment: await StudioLaunchEnvironment.make().environment) {
        case .dropped: return .shown
        case .notStarted(let reason):
            set(.failed, "Could not install dependencies: \(reason)")
            return .shown
        case .timedOut:
            set(.failed, "Installing dependencies timed out. See the output below, then try again.")
            return .shown
        case .ended(let code, let output):
            guard code == 0 else { return .failed(StudioStartAdvice.Failure(command: install.command, ending: .install(code), output: output)) }
        }
        failedInstallFolder = nil
        set(.starting, "Starting `\(requested.command)` in \(target.label)" + (port.map { " on port \($0)" } ?? ""))
        return nil
    }

    /// How a command that must end by itself ended.
    enum CommandEnd {
        case ended(Int32, output: String)
        case timedOut
        case notStarted(String)
        /// The session closed or another server took its place meanwhile.
        case dropped
    }

    /// Runs `command` in `folder` until it ends, at most ten minutes, as the session's process: its output is shown and
    /// logged like the server's, and closing the session ends it.
    func runToItsEnd(_ command: String, in folder: URL, environment: [String: String]) async -> CommandEnd {
        guard !closed, !Task.isCancelled else { return .dropped }
        let process = StudioDevServer(command: command, folder: folder, onOutput: { [weak self] text in
            Task { @MainActor in self?.refreshServerLog(); self?.logServerOutput(text) }
        })
        do { try process.start(environment: environment) } catch { return .notStarted(error.localizedDescription) }
        server = process
        ownsServer = true
        StudioDevServer.track(process)
        let finished = await process.waitForExit(timeout: 600)
        guard !closed, !Task.isCancelled, server === process else { return .dropped }
        let output = await Task.detached { [redactor] in redactor.redact(text: String(process.output.suffix(12_000))) }.value
        guard !closed, !Task.isCancelled, server === process else { return .dropped }
        serverLog = output
        if !finished {
            await stopOwnedServer()
            return .timedOut
        }
        StudioDevServer.untrack(process)
        server = nil
        return .ended(process.exitStatus ?? -1, output: output)
    }

    /// Starts the development server with the simulated connections and keeps it as the session's server.
    private func spawnServer(_ target: WebAppTarget, onPort port: Int?) async -> StudioDevServer? {
        var overrides = await prepareServerConnections(target)
        if let port { overrides["PORT"] = String(port) }
        let launch = await StudioLaunchEnvironment.make(overrides: overrides, nodePreload: Self.nodePreloadURL?.path)
        removedEnvironment = launch.removed
        launchEnvironment = launch.environment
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

    /// How long a server that printed something may print nothing more, with no address, before its output is read.
    static var quietSeconds: TimeInterval = 30
    /// How long a started server is waited for.
    static let addressSeconds: TimeInterval = 180

    /// Waits for the started server to listen and returns its address, or how it ended without one.
    private func awaitAddress(of server: StudioDevServer, target: WebAppTarget) async -> StartEnd {
        let deadline = Date().addingTimeInterval(Self.addressSeconds)
        var printed = 0, lastPrinted = Date(), askedWhileQuiet = false
        var watch = WebAppPreview.PortWatch()
        while Date() < deadline, !closed {
            let output = server.output
            if let code = server.exitStatus {
                return .failed(StudioStartAdvice.Failure(command: target.command, ending: .stopped(code), output: output))
            }
            // The server is up once it listens (BUG-076). Rendering the page to find out would make its data calls before
            // their rules are prepared, again on every probe; the first load waits for the first compile instead.
            if let address = await listeningAddress(of: server, target: target, watch: &watch) { return address }
            if output.utf8.count != printed {
                printed = output.utf8.count
                lastPrinted = Date()
            } else if printed > 0, !askedWhileQuiet, watch.ports.pages.isEmpty, Date().timeIntervalSince(lastPrinted) >= Self.quietSeconds {
                // It said something, stopped talking and listens nowhere: it may be waiting for what its output names.
                askedWhileQuiet = true
                var quiet = StudioStartAdvice.Failure(command: target.command, ending: .quiet, output: output)
                quiet.reading = await readStartOutput(quiet, target: target, attempts: [])
                guard !closed, !Task.isCancelled, self.server === server else { return .shown }
                if let address = await listeningAddress(of: server, target: target, watch: &watch) { return address }
                switch quiet.reading {
                case .run, .person: return .failed(quiet)
                case .wait, nil: set(.starting, "Starting `\(target.command)` in \(target.label)")
                }
            }
            try? await Task.sleep(nanoseconds: 500_000_000)
        }
        guard !closed else { return .shown }
        return .failed(StudioStartAdvice.Failure(command: target.command, ending: .noAddress, output: server.output, listening: watch.ports.pages))
    }

    /// The address of the server once it listens: the one it printed, else the port its own processes listen on (BUG-185).
    /// A start script may hide the output of the server it runs, and the port need not be one the project's files name:
    /// what says where the server is are the sockets of the processes the session started.
    private func listeningAddress(of server: StudioDevServer, target: WebAppTarget, watch: inout WebAppPreview.PortWatch) async -> StartEnd? {
        if let printed = WebAppPreview.firstLocalURL(in: server.output), await WebAppPreview.isListening(printed.port ?? 80) {
            return await ownAddress(printed).map { .address($0) } ?? .shown
        }
        let port = await WebAppPreview.pagePort(root: root, group: server.processID, expected: target.ports, watch: &watch)
        guard !closed, !Task.isCancelled, self.server === server else { return .shown }
        guard let port, let url = URL(string: "http://localhost:\(port)/") else { return nil }
        if !target.ports.contains(port) { sessionLog.add(.notice, "The server listens on port \(port): its address is read from its processes") }
        firstLoadAfterStart = true
        return .address(url)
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
    func refreshServerLog() {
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
        guard !closed, ownsServer, !serverComingUp else { return }
        set(.failed, "The development server stopped (exit \(code)).")
    }

    /// The development server's output, one entry per line (REQ-011); a line that reads like an error is a problem.
    func logServerOutput(_ text: String) {
        for line in serverLines.feed(text) {
            sessionLog.add(.server, problem: StudioLogFormat.looksLikeError(line), line)
        }
    }
}
