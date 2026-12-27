import Foundation

// MARK: - Application map (REQ-014)

/// The session's side of the application's map: the mapper registers through the same commit as every preparation, saves
/// the map in the environment, and reports each step in the session log.
extension StudioSession {
    func wireMapping() {
        mapping.queue = preparation
        mapping.load(spec.map)
        mapping.hooks = StudioEnvironmentMapper.Hooks(
            spec: { [weak self] in self?.simulator.spec ?? StudioEnvironmentSpec() },
            state: { [weak self] in self?.simulator.state ?? [:] },
            save: { [weak self] map in self?.saveMap(map) },
            commit: { [weak self] proposal in self?.commit(proposal) ?? ["The session is closed."] },
            replaceSeed: { [weak self] seed in self?.replaceSeed(seed) },
            userRoles: { [weak self] roles, ordinary in self?.applyUserRoles(roles, ordinary: ordinary) },
            log: { [weak self] problem, text in self?.sessionLog.add(.preparation, problem: problem, text) },
            finished: { [weak self] summary, refilled, requested in
                self?.mappingFinished(summary, refilled: refilled, requested: requested)
            })
    }

    /// What the map is made for: the application folder, its origin and the server's simulated connections.
    private var mapContext: StudioMapContext {
        let relative = appFolder.standardizedFileURL.path.dropFirst(root.path.count).trimmingCharacters(in: CharacterSet(charactersIn: "/"))
        return StudioMapContext(appFolder: relative, appOrigin: appOrigin?.text, connections: serverConnections.filter { $0.mode == .simulated },
                                electron: target?.isElectron ?? false)
    }

    /// Maps the application in the background when its environment has no completed map for this folder, or resumes the map
    /// a closed session left, or extends an older map with what the current inventory lists (REQ-016). The page loads
    /// meanwhile; its requests are prepared as before until their group is ready.
    func beginMapping() {
        let context = mapContext
        guard !closed, StudioEnvironmentMapper.needsMapping(spec.map, appFolder: context.appFolder, electron: context.electron) else { return }
        startMapping(context)
    }

    /// The banner's Cancel: the groups being prepared end, and the map waits for Resume.
    func cancelMapping() {
        mapping.cancel()
    }

    /// Resume in the Environment panel: a cancelled, failed or interrupted map goes on, and groups that failed are tried again.
    func resumeMapping() {
        guard !closed, !mapping.isRunning else { return }
        startMapping(mapContext, retryFailed: true)
    }

    /// Map again: the rules and data the assistant prepared are removed (the project's and the person's stay), and the
    /// application is mapped from the start.
    func mapAgain() {
        guard !closed, !mapping.isRunning, busy == nil else { return }
        let before = simulator.spec
        let next = StudioMapPlanner.withoutPrepared(before)
        replaceEnvironment(next)
        rebuildDependencies()
        aheadTried = []
        sessionLog.add(.preparation, "Mapping the application again: \(before.rules.count - next.rules.count) prepared rule(s) and "
                       + "\(before.entities.count - next.entities.count) entit(ies) were removed")
        mapping.load(nil)
        startMapping(mapContext, fresh: true)
        reset()
    }

    /// Refill data: new seed records for every entity, coherent with each other; the rules stay.
    func refillData() {
        guard !closed, !mapping.isRunning, busy == nil else { return }
        mapping.assistant = makeMapAssistant()
        mapping.refillAll(mapContext)
    }

    private func startMapping(_ context: StudioMapContext, fresh: Bool = false, retryFailed: Bool = false) {
        mapping.assistant = makeMapAssistant()
        mapping.start(context, fresh: fresh, retryFailed: retryFailed)
    }

    private func makeMapAssistant() -> StudioCLIMapAssistant {
        let services = windowServices
        return StudioCLIMapAssistant(project: root) { [weak services] input, output, cost in
            Task { @MainActor in services?.studioRecordUsage(input, output, cost) }
        }
    }

    private func saveMap(_ map: StudioEnvironmentMap?) {
        guard !closed else { return }
        var next = simulator.spec
        next.map = map
        replaceEnvironment(next)
    }

    /// New seed records for these entities. The current records change at the next Reset; a scenario with its own records
    /// keeps them.
    private func replaceSeed(_ seed: [String: [StudioJSON]]) {
        guard !closed else { return }
        var next = simulator.spec
        for (name, records) in seed { next.seed[name] = records }
        next.updated = Date()
        replaceEnvironment(next)
    }

    /// The application checks its own user roles: when the built-in test user's role is not one of them, it gets the
    /// ordinary role, saved in the environment, so a server that accepts only those roles does not refuse it (vivaa's
    /// backend for frontend accepts customer, master, fairy, support and admin, not member).
    private func applyUserRoles(_ roles: [String], ordinary: String) {
        guard !closed else { return }
        let current = spec.testUserRole ?? StudioRole.tester.roleName ?? ""
        guard let next = StudioMapPlanner.testUserRole(current: current, roles: roles, ordinary: ordinary) else { return }
        var updated = simulator.spec
        updated.testUserRole = next
        replaceEnvironment(updated)
        sessionLog.add(.preparation, "The test user's role \(current) is not one the application checks (\(roles.joined(separator: ", "))): "
                       + "the built-in scenarios' test user now has the role \(next)")
        // A built-in scenario with that user signs in with the new role from the next answer on; its records stay.
        guard scenario.id.hasPrefix("builtin-"), scenario.role.name == StudioRole.tester.name, scenario.role.roleName == current else { return }
        let role = scenario.role.withRole(next)
        scenario.role = role
        simulator.replaceRole(role)
        if appURL != nil, [.ready, .degraded].contains(state) {
            notice = "The test user now has the role \(next), one the application checks; Reset signs in with it."
        }
    }

    private func mappingFinished(_ summary: String, refilled: Bool, requested: Bool) {
        guard !closed else { return }
        repair.scheduleAutoRepair()
        scheduleDatabaseSeed()
        scheduleEnvironmentReview()
        scheduleScreenWork()
        if requested, refilled, busy == nil {
            sessionLog.add(.preparation, "The scenario is reset to show the refilled data")
            return reset()
        }
        if refilled {
            notice = summary + " The simulated data was refilled; Reset shows it."
        } else if requested {
            notice = summary
        }
    }
}
