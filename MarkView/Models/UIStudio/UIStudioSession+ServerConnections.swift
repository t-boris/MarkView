import Foundation
#if canImport(MarkViewCore)
import MarkViewCore
#endif

/// The server's simulated connections, secrets and clock (REQ-007, DEC-006), and the switches the person has over them.
extension StudioSession {
    /// Finds the server's service addresses and secrets, opens the gateway for the simulated ones and returns the variables
    /// to start the server with (REQ-007), with the scenario's clock, time zone and language (DEC-006).
    func prepareServerConnections(_ target: WebAppTarget) async -> [String: String] {
        let found = await discoverConnections(target)
        closeGateway()
        let simulated = found.connections.filter { $0.mode == .simulated }.map(\.variable)
        if !simulated.isEmpty { await openGateway(for: simulated) }
        var overrides = StudioConnections.launchOverrides(found, ports: gatewayPorts, keptReal: Set(spec.keptSecrets ?? []))
        overrides.merge(scenarioLocaleVariables()) { _, scenarioValue in scenarioValue }
        overrides.merge(await prepareTestDatabase(target, found: found.databases, overrides: overrides)) { _, test in test }
        await followScenarioClock(target, overrides: &overrides)
        return overrides
    }

    private func discoverConnections(_ target: WebAppTarget) async -> StudioConnectionDiscovery {
        let root = root, folder = target.folder, saved = spec.serverConnections ?? []
        let expectedOrigin = target.ports.first.map { "http://localhost:\($0)" }
        let found = await Task.detached {
            StudioConnections.discover(root: root, appFolder: folder, appOrigin: expectedOrigin, saved: saved)
        }.value
        serverConnections = found.connections
        serverSecrets = found.secrets
        serverNotes = found.notRedirected.map { "\($0.variable): \($0.reason)" } + found.disclosures
        secretHashes = found.secretHashes
        return found
    }

    /// Ends the previous server's gateway and its connections.
    private func closeGateway() {
        gateway?.close()
        gateway = nil
        gatewayPorts = [:]
        gatewayStreams?.cancel()
        requestPath.channels.closeAll(source: "server")
    }

    private func openGateway(for simulated: [String]) async {
        let gateway = StudioGateway { [weak self] request, reply in
            Task { @MainActor in
                guard let self else {
                    return reply(StudioGatewayResponse(status: 503, headers: [:], body: nil))
                }
                self.requestPath.handleServerRequest(request, reply: reply)
            }
        }
        var continuation: AsyncStream<StudioGatewayStreamEvent>.Continuation?
        let events = AsyncStream<StudioGatewayStreamEvent> { continuation = $0 }
        if let continuation { gateway.setStreamHandler { event in continuation.yield(event) } }
        gatewayStreams = Task { [weak self] in
            for await event in events { self?.requestPath.handleServerStream(event, on: gateway) }
        }
        do {
            gatewayPorts = try await gateway.open(simulated)
            self.gateway = gateway
        } catch {
            gateway.close()
            serverNotes.insert("The server's connections could not be simulated: \(error.localizedDescription) They stay real.", at: 0)
        }
    }

    /// The scenario's time zone and language, as the variables a server reads them from.
    private func scenarioLocaleVariables() -> [String: String] {
        var variables: [String: String] = [:]
        if let zone = scenario.timeZone, zone.range(of: #"^[A-Za-z0-9_+\-/]+$"#, options: .regularExpression) != nil { variables["TZ"] = zone }
        if scenario.locale.range(of: #"^[A-Za-z]{2,3}([-_][A-Za-z0-9]{2,8})*$"#, options: .regularExpression) != nil {
            variables["LANG"] = scenario.locale.replacingOccurrences(of: "-", with: "_") + ".UTF-8"
        }
        return variables
    }

    /// Gives the server the scenario's clock file, or notes why it keeps the real clock.
    private func followScenarioClock(_ target: WebAppTarget, overrides: inout [String: String]) async {
        let folderURL = target.folder, command = target.command
        serverFollowsClock = false
        if let reason = await Task.detached(operation: { StudioServerClock.realClockReason(command: command, folder: folderURL) }).value {
            serverNotes.append(reason)
        } else if let file = await writeClockFile() {
            overrides["MARKVIEW_STUDIO_CLOCK"] = file.path
            serverFollowsClock = true
        }
    }

    /// The scenario's clock for the server's Node processes (DEC-006): the test time at the session's anchor, the time zone
    /// and the locale. The preload rereads it when it changes, so every restore moves the server's clock with the page's.
    @discardableResult
    func writeClockFile() async -> URL? {
        if clockFile == nil {
            clockFile = FileManager.default.temporaryDirectory.appendingPathComponent("markview-studio-\(token)", isDirectory: true)
                .appendingPathComponent("clock.json")
        }
        guard let file = clockFile else { return nil }
        let clock: [String: Any] = ["testTime": scenario.testTime.timeIntervalSince1970 * 1000, "anchor": clockAnchor.timeIntervalSince1970 * 1000,
                                    "timeZone": scenario.timeZone ?? NSNull(), "locale": scenario.locale]
        let data: Data
        do {
            data = try JSONSerialization.data(withJSONObject: clock)
        } catch {
            AppLog.store.error("UIStudio: the server's clock could not be encoded: \(error.localizedDescription)")
            return nil
        }
        let written = await Task.detached { () -> Bool in
            do {
                try FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true,
                                                        attributes: [.posixPermissions: 0o700])
                try AtomicFile.write(data, to: file)
                return true
            } catch {
                // Without the file the server keeps the real clock; the caller is told by the nil result.
                AppLog.store.error("UIStudio: the server's clock file could not be written: \(error.localizedDescription)")
                return false
            }
        }.value
        return written ? file : nil
    }

    /// Starts the development server again with the current connections (REQ-007), after a connection was switched between
    /// simulated and real or a secret was kept real. Only a server MarkView started can be restarted.
    func restartServer() {
        guard let target else { return }
        guard ownsServer else {
            notice = "This development server was started outside MarkView, so it keeps its own environment and clock. Stop it, then "
                + "open UI Studio again: MarkView starts the server itself, with simulated connections and the scenario's clock."
            return
        }
        runWork("Restarting the development server") { session in
            await session.unloadPage()
            await session.stopOwnedServer()
            session.set(.starting, "Starting `\(target.command)` in \(target.label)")
            guard let url = await session.startServer(target), let origin = StudioBridge.Origin(url: url) else {
                if session.state != .failed { session.set(.failed, "The development server did not answer.") }
                return
            }
            session.appURL = url
            session.appOrigin = origin
            session.simulator.appOrigin = origin.text
            await session.configureAuthMock(target)
            await session.installConnectionPolicy()
            _ = await session.restore()
            session.scheduleDatabaseSeed()
        }
    }

    /// Switches one of the server's service addresses between the simulation and the real service (REQ-007).
    func setConnectionMode(_ variable: String, _ mode: StudioServerConnection.Mode) {
        guard let index = serverConnections.firstIndex(where: { $0.variable == variable }), serverConnections[index].mode != mode else { return }
        serverConnections[index].mode = mode
        var next = simulator.spec
        var saved = next.serverConnections ?? []
        saved.removeAll { $0.variable == variable }
        saved.append(serverConnections[index])
        next.serverConnections = saved.sorted { $0.variable < $1.variable }
        replaceEnvironment(next)
        restartServer()
    }

    /// Turns the automatic repair of page errors on or off for the project (REQ-020).
    func setAutoRepair(_ on: Bool) {
        guard on != spec.repairsAutomatically else { return }
        var next = simulator.spec
        next.autoRepair = on ? nil : false
        replaceEnvironment(next)
        if on { repair.scheduleAutoRepair() } else { repair.autoRepairTask?.cancel() }
    }

    /// Turns the preparation of the main screens ahead on or off for the project (REQ-021).
    func setPrepareScreens(_ on: Bool) {
        guard on != spec.preparesScreens else { return }
        var next = simulator.spec
        next.prepareScreens = on ? nil : false
        replaceEnvironment(next)
        if on { scheduleScreenWork() } else { cancelScreenWork() }
    }

    /// Keeps a secret's real value for the server instead of its test value, or gives it the test value again (REQ-007).
    func setSecretKeptReal(_ name: String, _ kept: Bool) {
        var next = simulator.spec
        var names = Set(next.keptSecrets ?? [])
        guard kept != names.contains(name) else { return }
        if kept { names.insert(name) } else { names.remove(name) }
        next.keptSecrets = names.isEmpty ? nil : names.sorted()
        replaceEnvironment(next)
        restartServer()
    }
}
