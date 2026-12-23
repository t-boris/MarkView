import Foundation

extension StudioEnvironmentMapper {
    /// Prepares `ids`, `limits.concurrent` at a time. A group whose preparation someone else ended (Stop of the current work)
    /// is prepared again, at most twice.
    func runGroups(_ ids: [String], _ context: StudioMapContext) async {
        var pending = ids
        var again: [String: Int] = [:]
        let concurrent = max(1, limits.concurrent)
        await withTaskGroup(of: String?.self) { tasks in
            var active = 0
            while true {
                while active < concurrent, !stopped, !pending.isEmpty {
                    startPreparing(pending.removeFirst(), context, in: &tasks)
                    active += 1
                }
                guard let result = await tasks.next() else { break }
                active -= 1
                if let id = result, !stopped, again[id, default: 0] < 2 {
                    again[id, default: 0] += 1
                    pending.append(id)
                }
            }
        }
    }

    private func startPreparing(_ id: String, _ context: StudioMapContext, in tasks: inout TaskGroup<String?>) {
        tasks.addTask { [weak self] in await self?.prepareGroup(id, context) }
    }

    /// Prepares one group through the queue. Returns its id when it should be prepared again.
    private func prepareGroup(_ id: String, _ context: StudioMapContext) async -> String? {
        guard !stopped, let queue, let hooks, let assistant, let group = map?.groups.first(where: { $0.id == id }) else { return nil }
        // Every endpoint got its rule meanwhile (a request of the page was prepared): nothing to ask.
        if StudioMapPlanner.isCovered(group, service: map?.service(group.service), rules: hooks.spec().rules) {
            markCovered(id)
            return nil
        }
        updateGroup(id) { group in
            group.status = .preparing
            group.attempts += 1
            group.message = ""
        }
        log("Mapping group \(id): \(group.endpoints.count) endpoint\(group.endpoints.count == 1 ? "" : "s") of \(group.service)")
        let begun = Date()
        let contract = "Map \(id)"
        runningContracts.insert(contract)
        registered[id] = nil
        var preparation = StudioPreparationContext(contract: contract, method: "GET", url: group.service, headers: [:], body: nil,
                                                   attempt: 1, problems: [])
        preparation.mapGroup = id
        let preparer = StudioMapGroupPreparer(assistant: assistant, timeout: queue.limits.cliTimeout(for: preparation)) { [weak self] problems in
            await self?.groupPrompt(id, context: context, problems: problems) ?? ""
        }
        let outcome = await queue.prepareMapGroup(preparation, preparer: preparer, commit: { [weak self] proposal in
            self?.commitGroup(proposal, id: id) ?? ["The session is closed."]
        })
        runningContracts.remove(contract)
        defer { groupEnded(id) }
        return record(outcome, of: id, took: Self.seconds(since: begun), deadline: Int(queue.limits.deadline(for: preparation)))
    }

    private func markCovered(_ id: String) {
        updateGroup(id) { group in
            group.status = .done
            group.message = "Every endpoint already had a rule."
        }
        log("Map group \(id): every endpoint already had a rule — \(done) of \(total) groups")
    }

    private func finishGroup(_ id: String, _ status: StudioMapGroup.Status, _ message: String) {
        updateGroup(id) { group in
            group.status = status
            group.message = message
            if status == .done { group.rules = self.registered[id] ?? [] }
        }
    }

    /// Writes down how a group's preparation ended. Returns its id when it should be prepared again.
    private func record(_ outcome: StudioPreparationOutcome, of id: String, took: String, deadline: Int) -> String? {
        switch outcome {
        case .registered:
            finishGroup(id, .done, "")
            log("Map group \(id): \(registered[id]?.count ?? 0) rules after \(took) — \(done) of \(total) groups")
        case .unsupported(let reason):
            finishGroup(id, .unsupported, reason)
            log("Map group \(id): not simulated (\(reason)) — \(done) of \(total) groups", problem: true)
        case .failed(let reason):
            finishGroup(id, .failed, reason)
            log("Map group \(id): failed after \(took): \(reason) — \(done) of \(total) groups", problem: true)
        case .timedOut:
            finishGroup(id, .failed, "The agent did not finish within \(deadline) s.")
            log("Map group \(id): the agent did not finish within \(deadline) s — \(done) of \(total) groups", problem: true)
        case .cancelled, .stale, .limitReached:
            updateGroup(id) { group in
                group.status = .pending
                group.attempts = max(0, group.attempts - 1)
            }
            if stopped { return nil }
            log("Map group \(id) was interrupted; it is prepared again")
            return id
        }
        return nil
    }

    private func groupPrompt(_ id: String, context: StudioMapContext, problems: [String]) -> String {
        guard let map, let group = map.groups.first(where: { $0.id == id }) else { return "" }
        return StudioMapPrompts.groupPrompt(group, service: map.service(group.service), context: context,
                                            spec: hooks?.spec() ?? StudioEnvironmentSpec(), problems: problems)
    }

    /// The commit of a group: what is already registered is left out, the rest goes through the session's commit.
    private func commitGroup(_ proposal: StudioProposal, id: String) -> [String] {
        guard let hooks, !closing else { return ["The session is closed."] }
        let (clean, dropped) = StudioMapPlanner.deduplicated(proposal, spec: hooks.spec(), state: hooks.state())
        if !dropped.isEmpty { log("Map group \(id): left out what was already registered: " + dropped.prefix(6).joined(separator: "; ")) }
        if clean.rules.isEmpty, !proposal.rules.isEmpty {
            registered[id] = []
            return []
        }
        let problems = hooks.commit(clean)
        if problems.isEmpty { registered[id] = clean.rules.map(\.id) }
        return problems
    }
}
