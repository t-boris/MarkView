import Foundation

/// Changing the environment: preparations, registered rules, reviews and the addresses let through.
extension StudioSession {
    /// Starts preparing the requests the page at `route` makes through the server's simulated connections (BUG-074), unless
    /// the route was prepared before (saved in the environment) or tried in this session. Returns the preparation to wait
    /// for before the page loads; nil when there is nothing to prepare.
    @discardableResult
    func beginAhead(_ route: String) -> Task<Void, Never>? {
        if let task = aheadTasks[route] { return task }
        let simulated = serverConnections.filter { $0.mode == .simulated && gatewayPorts[$0.variable] != nil }
        guard !closed, !simulated.isEmpty, !(spec.preparedRoutes ?? []).contains(route), !aheadTried.contains(route),
              !(spec.map?.coversEveryGroup ?? false) else { return nil }
        aheadTried.insert(route)
        let lines = simulated.map { connection in
            "\(connection.variable) → \(connection.origin)\(connection.basePath)" + (connection.foundIn.isEmpty ? "" : " (read at \(connection.foundIn))")
        }
        let context = StudioPreparationContext(contract: "Page \(route): server requests", method: "GET", url: route, headers: [:], body: nil,
                                               attempt: 1, problems: [], ahead: StudioRouteAhead(route: route, connections: lines))
        let services = Set(simulated.map(\.origin))
        let preparer = requestPath.makePreparer()
        let task = Task { @MainActor [weak self] in
            guard let self else { return }
            let outcome = await self.preparation.prepareAhead(context, services: services, preparer: preparer,
                                                              commit: { [weak self] proposal in self?.commit(proposal) ?? ["The session is closed."] })
            self.aheadTasks[route] = nil
            switch outcome {
            case .registered: self.markPrepared(route)
            case .cancelled: self.aheadTried.remove(route)
            default: break
            }
            self.updateReadiness()
        }
        aheadTasks[route] = task
        return task
    }

    /// Remembers that the page at `route` is prepared, so later sessions do not ask the agent again.
    private func markPrepared(_ route: String) {
        var next = simulator.spec
        var routes = next.preparedRoutes ?? []
        guard !routes.contains(route) else { return }
        routes.append(route)
        next.preparedRoutes = routes
        replaceEnvironment(next)
    }

    /// Registers a proposal atomically and keeps it for later sessions (rules are reusable: SIM-05).
    func commit(_ proposal: StudioProposal) -> [String] {
        let problems = simulator.register(proposal)
        guard problems.isEmpty else { return problems }
        var next = simulator.spec
        next.updated = Date()
        for rule in proposal.rules {
            let evidence = rule.evidence + proposal.assumptions.map { StudioEvidence(kind: .assumption, detail: $0) }
            let dependency = StudioDependency(id: "\(rule.method) \(rule.path)", mode: .simulated,
                                              note: "\(rule.operation.rawValue)\(rule.entity.map { " \($0)" } ?? "")", evidence: evidence)
            next.dependencies.removeAll { $0.id == dependency.id }
            next.dependencies.append(dependency)
        }
        let assumptions = proposal.assumptions.map { StudioEvidence(kind: .assumption, detail: $0) }
        let realTime = (proposal.channels ?? []).map {
            StudioDependency(id: (StudioIPC.isIPC(path: $0.path) ? "ON " : "WS ") + $0.path, mode: .simulated, note: "\($0.wire.rawValue) channel",
                             evidence: $0.evidence + assumptions)
        } + (proposal.graphQL ?? []).map {
            StudioDependency(id: "GRAPHQL \($0.path) \($0.kind.rawValue) \($0.field)", mode: .simulated,
                             note: "\($0.action.rawValue)\($0.entity.map { " \($0)" } ?? "")", evidence: $0.evidence + assumptions)
        }
        for dependency in realTime {
            next.dependencies.removeAll { $0.id == dependency.id }
            next.dependencies.append(dependency)
        }
        replaceEnvironment(next)
        rebuildDependencies()
        // A preload bridge callback that waited for its channel gets it now (REQ-016).
        requestPath.channels.openListeners()
        return []
    }

    /// Takes `environment` as the session's environment: the simulator serves it, the panels show it, and it is saved for later sessions.
    func replaceEnvironment(_ environment: StudioEnvironmentSpec) {
        simulator.replaceSpec(environment)
        spec = simulator.spec
        persistEnvironment()
    }

    private func persistEnvironment() {
        let spec = simulator.spec, root = root
        io.async { try? StudioStore.saveEnvironment(spec, root: root) }
    }

    /// Takes a reviewed environment in one step (DEC-015): the simulator, the saved file, the dependencies and the channels that wait. The
    /// review has already been applied to a copy; nothing is adopted when it was refused.
    func adoptReview(_ outcome: StudioReview.Outcome) -> [String] {
        var trial = simulator
        let problems = StudioReview.apply(outcome, to: &trial)
        guard problems.isEmpty else { return problems }
        simulator = trial
        spec = simulator.spec
        persistEnvironment()
        rebuildDependencies()
        requestPath.channels.openListeners()
        return []
    }

    /// Lets an address through on purpose (ENV: explicitly allowed requests); the page reloads under the new policy.
    func allow(_ pattern: String) {
        let text = pattern.trimmingCharacters(in: .whitespaces)
        guard !text.isEmpty, !spec.allowedRequests.contains(text) else { return }
        var next = simulator.spec
        next.allowedRequests.append(text)
        replaceEnvironment(next)
        rebuildDependencies()
        runWork("Applying the connection policy") { session in
            await session.installConnectionPolicy()
            _ = await session.restore()
        }
    }

    func disallow(_ pattern: String) {
        var next = simulator.spec
        next.allowedRequests.removeAll { $0 == pattern }
        replaceEnvironment(next)
        rebuildDependencies()
        runWork("Applying the connection policy") { session in
            await session.installConnectionPolicy()
            _ = await session.restore()
        }
    }

    func retryPreparation(_ contract: String) {
        preparation.retry(contract)
        observed[contract] = nil
        rebuildDependencies()
        reset()
    }
}
