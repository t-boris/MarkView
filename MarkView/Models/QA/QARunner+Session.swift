import Foundation

// End-to-End QA: which player session a step of a branch uses, opening it the first time.

extension QARunner {
    func session(for actor: QAActor?, app: QAApp, in lane: Lane) async throws -> QAActorDriver {
        guard let address = plan.target?.locations[app.id]?.address(for: scenario.appKind) else { throw QARunnerError.noAddress(app.name) }
        let policy = plan.target?.locations[app.id]?.application?.effectiveStartupPolicy ?? .launch
        let attaches = scenario.appKind == .nativeMacOS && policy == .attach
        let owner = sessionOwner(actor, app: app, attaches: attaches, branch: lane.branch)
        let key = playerKey(owner, app: app, attaches: attaches)
        if let existing = lane.drivers[key] { return existing }
        let request = QADriverRequest(actor: owner, app: app, address: address, login: owner?.login, startupPolicy: policy)
        let sessionKey = attaches
            ? "attach|\(scenario.id)|\(plan.target?.id ?? "")|\(address)|\(key)" : "\(lane.branch.id)|\(key)"
        let created = try await sessions.session(key: sessionKey, request: request, factory: factory)
        lane.drivers[key] = created
        if scenario.appKind == .web {
            recordInitialNavigation(branch: lane.branch, actor: owner?.id, app: app, address: request.address)
        }
        if let identity = await created.sessionIdentity() {
            note(lane.branch, nil, actor?.id, .preparation, identity)
        }
        return created
    }

    /// Baseline preparation belongs to the first player using this application in the branch.
    /// It must not acquire a second lease before that player's first step.
    private func sessionOwner(_ actor: QAActor?, app: QAApp, attaches: Bool, branch: QABranch) -> QAActor? {
        guard actor == nil, attaches,
              let node = branch.nodes.compactMap({ scenario.node($0) }).first(where: { scenario.appID(of: $0) == app.id }),
              let id = scenario.actorID(of: node) else { return actor }
        return scenario.actors.first { $0.id == id }
    }

    private func playerKey(_ owner: QAActor?, app: QAApp, attaches: Bool) -> String {
        let player = owner?.id ?? "setup"
        return scenario.appKind == .api || attaches ? "\(player):\(app.id)" : player
    }
}
