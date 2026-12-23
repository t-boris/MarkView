import Foundation
#if canImport(MarkViewCore)
import MarkViewCore
#endif

extension DeploymentStore {
    /// Looks at every environment; a look still running at one is replaced by the new one.
    func refreshAll() {
        for env in environments { startRefresh(env.id) }
    }

    /// Looks at one environment; a look still running at it is replaced by this one.
    func startRefresh(_ id: String) {
        tasks.store(Task { await refresh(id) }, for: "refresh:" + id)
    }

    /// Reads the things a cloud place runs; a read still running for it is replaced by this one.
    func startServices(_ id: String) {
        tasks.store(Task { await loadServices(id) }, for: "services:" + id)
    }

    func refresh(_ id: String) async {
        // A look that was replaced, or whose window closed, before it began does not even mark the environment as being looked at.
        guard !Task.isCancelled, let env = environment(id) else { return }
        var state = states[id] ?? State()
        if let problem = env.problems.first { state.phase = .failed; state.problem = .other(problem); states[id] = state; return }
        state.phase = .loading
        states[id] = state
        let exec = executor(for: env)
        let (run, held) = SystemProbe.runnable(env.checks)
        let start = State(phase: .loaded, held: held, cloud: state.cloud, history: state.history)

        let looked: State?
        if env.kind == .cloud {
            looked = await lookAtCloud(env, checks: run, on: exec, from: start)
        } else {
            looked = await lookAtMachine(env, checks: run, on: exec, from: start)
        }
        // The window closed or the folder changed while the machine was being asked: the answer is of no one now.
        guard let looked, !Task.isCancelled else { return }
        await verify(looked, of: env, on: exec)
    }

    /// The checks from this Mac, the provider's read-only commands and the list of what runs there. nil when the look was cancelled.
    private func lookAtCloud(_ env: DeploymentEnvironment, checks: [DeploymentCheck], on exec: DeploymentExecutor, from start: State) async -> State? {
        var result = start
        result.snapshot = nil
        if !checks.isEmpty {
            let probe = await exec.run("sh -s", stdin: SystemProbe.script(checks: checks, includeSystem: false), timeout: 40)
            var snap = SystemProbe.parse(probe.stdout); snap.os = "cloud"
            result.snapshot = snap
        }
        for command in env.cloudCommands where CommandPolicy.classify(command.command).isReadOnly {
            let output = await exec.run(command.command, stdin: nil, timeout: 60)
            // A look that was replaced, or whose window closed, notes nothing and keeps nothing.
            guard !Task.isCancelled else { return nil }
            result.cloud[command.id] = CloudOutput(command: command.command, result: output, at: Date())
            note(CommandLogEntry(time: Date(), environment: env.id, command: command.command, origin: "Refresh", outcome: "ran", status: output.status))
        }
        await loadServices(env.id)
        return result
    }

    /// One run of the system script, on this Mac or over SSH.
    private func lookAtMachine(_ env: DeploymentEnvironment, checks: [DeploymentCheck], on exec: DeploymentExecutor, from start: State) async -> State {
        var result = start
        let probe = await exec.run("sh -s", stdin: SystemProbe.script(checks: checks), timeout: 45)
        if env.kind == .ssh, let problem = ConnectionProblem.from(probe) {
            result.phase = .failed
            result.problem = problem
        } else if probe.stdout.isEmpty {
            result.phase = .failed
            result.problem = .other(probe.stderr.isEmpty ? "The machine did not answer." : probe.stderr)
        } else {
            var snap = SystemProbe.parse(probe.stdout)
            snap.collectedAt = Date()
            result.snapshot = snap
            result.history.append(Sample(time: Date(), load: snap.loadPerCPU, memory: snap.memUsedFraction, disk: snap.disks.map(\.percent).max() ?? 0))
            if result.history.count > 120 { result.history.removeFirst(result.history.count - 120) }
        }
        return result
    }

    /// Adds what is running and what GitHub expects to run to a finished look, then keeps the look.
    private func verify(_ looked: State, of env: DeploymentEnvironment, on exec: DeploymentExecutor) async {
        var result = looked
        // Collect check results strictly from THIS observation (never carry over earlier observations).
        let currentCheckResults = result.snapshot?.checks.map(ObservedCheckResult.init) ?? []

        let probeOutcome = await runningVersion(of: env, problem: result.problem, on: exec)
        guard !Task.isCancelled else { return }

        let resolution = await expectedDeployment(of: env)
        guard !Task.isCancelled, let latestEnv = environment(env.id) else { return }

        let observation = EnvironmentVerificationObservation.make(
            environment: latestEnv,
            resolution: resolution,
            probeOutcome: probeOutcome,
            currentCheckResults: currentCheckResults,
            observedAt: Date()
        )
        result.verification = observation
        result.updated = observation.observedAt
        states[env.id] = result
        persistVerifications()
    }

    private func runningVersion(of env: DeploymentEnvironment, problem: ConnectionProblem?, on exec: DeploymentExecutor) async -> VersionProbeOutcome {
        if env.kind == .ssh, let problem, env.versionProbe?.isConfigured == true {
            return .unavailable(reason: problem.message)
        }
        return await VersionProbeRunner.run(probe: env.versionProbe, executor: exec)
    }

    private func expectedDeployment(of env: DeploymentEnvironment) async -> GitHubDeploymentResolution {
        guard let root else { return .unavailable(reason: "No project folder open.") }
        return await githubDeployments.fetchLatest(in: root, environment: env.effectiveGitHubEnvironment)
    }

    // MARK: Cloud services

    /// The things a cloud place runs: the provider's own list commands (read-only, JSON), then a reachability look at the
    /// public sites. The list keeps what it had while it loads.
    func loadServices(_ id: String) async {
        guard !Task.isCancelled, let env = environment(id), env.kind == .cloud, env.problems.isEmpty else { return }
        let scope = CloudServices.scope(of: env.cloudCommands)
        let queries = CloudServices.queries(provider: env.provider, scope: scope)
        guard !queries.isEmpty else { return }
        var current = servicesStates[id] ?? ServicesState()
        current.loading = true
        servicesStates[id] = current
        let exec = executor(for: env)
        var items: [CloudService] = [], problems: [String] = []
        for query in queries where CommandPolicy.classify(query.command).isReadOnly {
            let output = await exec.run(query.command, stdin: nil, timeout: 60)
            note(CommandLogEntry(time: Date(), environment: id, command: query.command, origin: "Services", outcome: "ran", status: output.status))
            if output.succeeded {
                let parsed = CloudServices.parse(query, provider: env.provider, scope: scope, output: output.stdout)
                if parsed.isEmpty, CloudServices.json(output.stdout) == nil, !output.stdout.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                    problems.append("\(query.group): the answer of `\(query.command)` could not be read.")
                }
                items += parsed
            } else {
                problems.append("\(query.group): " + Self.failureText(of: output, command: query.command))
            }
        }
        await Self.lookAtPublicSites(&items)
        guard !Task.isCancelled else { return }
        servicesStates[id] = ServicesState(items: items, problems: problems, loading: false, updated: Date())
    }

    /// The advice for a failed command, else the first line it printed.
    private static func failureText(of output: CommandResult, command: String) -> String {
        let text = output.stderr + output.stdout
        let firstLine = text.split(separator: "\n").first(where: { !$0.trimmingCharacters(in: .whitespaces).isEmpty }).map { String($0.prefix(200)) } ?? "no answer"
        return ProviderHints.advice(command: command, stderr: text, status: output.status) ?? firstLine
    }

    /// Asks every public site of the list, at the same time, and puts the answer on its item.
    private static func lookAtPublicSites(_ items: inout [CloudService]) async {
        let addresses = items.indices.filter { items[$0].probe }.map { (index: $0, address: items[$0].openURL ?? "") }
        let answers = await withTaskGroup(of: (Int, Int?, Double).self) { group -> [(Int, Int?, Double)] in
            for site in addresses {
                group.addTask { let r = await Self.probe(site.address); return (site.index, r.code, r.seconds) }
            }
            var all: [(Int, Int?, Double)] = []
            for await answer in group { all.append(answer) }
            return all
        }
        for (index, code, seconds) in answers {
            let result = CloudServices.probeResult(code: code, seconds: seconds)
            items[index].level = result.level
            items[index].state = result.state
        }
    }

    /// One look at a public address of the person's own: the status code and how long it took.
    nonisolated private static func probe(_ address: String) async -> (code: Int?, seconds: Double) {
        guard let url = URL(string: address), url.scheme == "https" else { return (nil, 0) }
        var request = URLRequest(url: url, timeoutInterval: 8)
        request.httpMethod = "GET"
        let started = Date()
        let session = URLSession(configuration: .ephemeral)
        defer { session.finishTasksAndInvalidate() }
        guard let (_, response) = try? await session.data(for: request), let http = response as? HTTPURLResponse else { return (nil, Date().timeIntervalSince(started)) }
        return (http.statusCode, Date().timeIntervalSince(started))
    }
}
