import Foundation

// End-to-End QA (feature end-to-end-qa, REQ-002, REQ-003, DEC-002, DEC-011): the steps of deriving an execution plan from a scenario
// (`QAPlanner.make`). Each step builds on the ones before it. Foundation only.

/// A plan while it is being derived.
struct QAPlanDraft {
    let scenario: QAScenario
    let savedLogins: Set<QALoginReference>
    private(set) var target: QATarget?
    private(set) var branches: [QABranch] = []
    private(set) var preparation: [QAPreparationStep] = []
    private(set) var problems: [QAPlanProblem] = []
    private(set) var confirmations: [QAConfirmation] = []

    init(scenario: QAScenario, savedLogins: Set<QALoginReference>) {
        self.scenario = scenario
        self.savedLogins = savedLogins
    }

    private mutating func problem(_ kind: QAPlanProblem.Kind, _ subject: String, _ message: String, blocks: Bool = true) {
        problems.append(QAPlanProblem(kind: kind, subject: subject, message: message, blocks: blocks))
    }

    // MARK: What is checked

    mutating func chooseTarget(_ targetID: String?) {
        if scenario.targets.isEmpty {
            problem(.noTarget, scenario.id, "The scenario has no environment yet: add local, development or production.")
        } else if let targetID, let found = scenario.target(targetID) {
            target = found
        } else if let targetID {
            problem(.unknownTarget, targetID, "The chosen environment is not in the scenario.")
        } else {
            problem(.noTarget, scenario.id, "Choose the environment to check.")
        }
    }

    /// The scenario itself, without the problems of environments that were not chosen.
    mutating func checkScenario() {
        for item in scenario.problems() {
            switch item.kind {
            case .noTarget: continue
            case .incompleteTarget:
                if item.subject == target?.id { problem(.targetIncomplete, item.subject, item.message) }
            default:
                problem(.scenarioUnsound, item.subject, item.message)
            }
        }
    }

    mutating func chooseBranches() {
        branches = scenario.selectedBranches().found
        if branches.isEmpty { problem(.noBranch, scenario.id, "Choose at least one branch to check.") }
    }

    // MARK: The players the branches use

    mutating func preparePlayers() {
        var involved: [String] = []
        for branch in branches { for actor in scenario.actors(in: branch) where !involved.contains(actor) { involved.append(actor) } }
        checkSharedApplications(involved)
        for id in involved {
            guard let actor = scenario.actors.first(where: { $0.id == id }) else { continue }
            prepare(actor)
        }
    }

    private func appID(of actor: QAActor) -> String? {
        actor.app ?? (scenario.apps.count == 1 ? scenario.apps[0].id : nil)
    }

    private mutating func checkSharedApplications(_ involved: [String]) {
        guard scenario.appKind == .nativeMacOS, let target else { return }
        var attachedPlayers: [String: Int] = [:]
        for id in involved {
            guard let actor = scenario.actors.first(where: { $0.id == id }),
                  let app = appID(of: actor),
                  let application = target.locations[app]?.application,
                  application.effectiveStartupPolicy == .attach else { continue }
            attachedPlayers[application.bundleIdentifier, default: 0] += 1
        }
        for (identifier, count) in attachedPlayers where count > 1 {
            problem(.scenarioUnsound, identifier, "Multiple players cannot share an attached application: \(identifier).")
        }
    }

    private mutating func prepare(_ actor: QAActor) {
        let app = appID(of: actor)
        let attaching = scenario.appKind == .nativeMacOS && app.flatMap { target?.locations[$0]?.application?.effectiveStartupPolicy } == .attach
        if attaching {
            problem(.actorWithoutAccess, actor.id, "\(actor.name) uses the current application session. No automatic sign-in or account creation will run.", blocks: false)
        } else if let login = actor.login {
            prepareSignIn(of: actor, with: login, app: app)
        } else if actor.createTestAccount {
            preparation.append(QAPreparationStep(id: "account:\(actor.id)", kind: .createAccount, title: "Create a test account for \(actor.name)",
                                                 detail: "An account that exists only for this test, created through the application's own sign-up.",
                                                 actor: actor.id, app: app, changesData: .yes))
        } else {
            problem(.actorWithoutAccess, actor.id, "\(actor.name) has no saved login and no test account: they act without signing in.", blocks: false)
        }
    }

    private mutating func prepareSignIn(of actor: QAActor, with login: QALoginReference, app: String?) {
        if !savedLogins.contains(login) {
            problem(.loginNotSaved, actor.id, "\(actor.name): the login \(login.username) for \(login.host) is not saved in the browser's passwords.")
        }
        checkLoginHost(of: actor, login: login, app: app)
        // API authentication is an explicit saved request; choosing credentials must not send an implicit login request.
        if scenario.appKind != .api {
            preparation.append(QAPreparationStep(id: "login:\(actor.id)", kind: .login, title: "\(actor.name) signs in as \(login.username)",
                                                 detail: login.host, actor: actor.id, app: app, changesData: .no))
        }
    }

    private mutating func checkLoginHost(of actor: QAActor, login: QALoginReference, app: String?) {
        guard scenario.appKind != .nativeMacOS, let target, let app, let host = QAPlanner.hostOf(target.locations[app]?.url),
              QAPlanner.normalized(login.host) != host else { return }
        problem(.loginHostMismatch, actor.id, "\(actor.name): the saved login is for \(login.host), but \(target.name) runs on \(host).")
    }

    // MARK: The baseline and the condition of each branch

    private var changesData: Bool {
        branches.contains { branch in branch.nodes.contains { id in scenario.node(id).map { $0.kind != .check && $0.changesData != .no } ?? false } }
    }

    mutating func prepareBaseline() {
        if let baseline = scenario.baseline {
            for branch in branches {
                preparation.append(QAPreparationStep(id: "baseline:\(branch.id)", kind: .baseline,
                                                     title: baseline.isManual ? "You bring the application to its baseline" : "Bring the application to its baseline",
                                                     detail: baseline.establish, branch: branch.id, changesData: .yes, manual: baseline.isManual))
            }
        } else if branches.count > 1 && changesData {
            // What the checks find depends on how the run orders them (QARunner.branchLimit), so the warning says which it is.
            let consequence = QARunner.branchLimit(scenario: scenario, branches: branches) > 1
                ? "the branches run side by side and share the application's data, so one check can change what another finds."
                : "a check starts from what the one before left."
            problem(.noBaseline, scenario.id, "The checks change data and the scenario does not say how to restore the baseline between them: \(consequence)", blocks: false)
        }
    }

    mutating func prepareConditions() {
        for branch in branches {
            for (node, condition) in scenario.conditions(of: branch) {
                let automated = condition.kind == .networkFault || condition.kind == .delay
                preparation.append(QAPreparationStep(id: "condition:\(branch.id):\(node)", kind: .condition, title: scenario.node(node)?.title ?? node,
                                                     detail: condition.establish, branch: branch.id, node: node, changesData: condition.changesData, automated: automated,
                                                     manual: condition.isManual))
            }
        }
    }

    // MARK: What needs a yes of its own

    mutating func collectConfirmations() {
        // What a person has to do first is confirmed on every target: the run cannot do it and must not pretend it did.
        for step in preparation where step.manual {
            confirmations.append(QAConfirmation(id: step.id, title: "\(step.title): \(step.detail)", reason: "MarkView cannot do this through the application's pages. Do it yourself, then say it is done.",
                                                manual: true))
        }
        guard target?.kind == .production else { return }
        for step in preparation where step.changesData != .no && !step.manual {
            confirmations.append(QAConfirmation(id: step.id, title: step.title, reason: Self.productionReason(step.changesData)))
        }
        confirmActions()
    }

    private mutating func confirmActions() {
        var seen = Set<String>()
        for branch in branches {
            for id in branch.nodes where seen.insert(id).inserted {
                guard let node = scenario.node(id), QAPlanner.needsConfirmation(node) else { continue }
                confirmations.append(QAConfirmation(id: "node:\(id)", title: node.title, reason: Self.productionReason(node.changesData)))
            }
        }
    }

    private static func productionReason(_ change: QADataChange) -> String {
        change == .yes ? "It changes data on production." : "It may change data on production."
    }
}
