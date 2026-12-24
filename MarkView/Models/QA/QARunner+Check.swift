import Foundation

// End-to-End QA: one check, which is one branch: the baseline and the sign-ins, the conditions of the branch, then its steps.

extension QARunner {
    /// What one check has gathered so far.
    private final class CheckProgress {
        let lane: Lane
        let startedAt: Date
        var machine: QACheckMachine
        var steps: [QAStepEffort] = []
        var total = QAEffort()
        /// The players whose pages have a network fault armed.
        var armed: [String] = []
        var branch: QABranch { lane.branch }

        init(_ lane: Lane, startedAt: Date, conditionRequired: Bool) {
            self.lane = lane
            self.startedAt = startedAt
            machine = QACheckMachine(conditionRequired: conditionRequired)
        }
    }

    /// Text the person wrote that brings the application into a state, how that is confirmed, and who does it.
    private struct Setup {
        var app: QAApp
        var establish: String
        var verify: String
        var title: String
        var actor: QAActor? = nil
    }

    func check(_ lane: Lane) async -> QACheckResult {
        let branch = lane.branch
        let progress = CheckProgress(lane, startedAt: now(), conditionRequired: !scenario.conditions(of: branch).isEmpty)
        emit(.branchStarted(branch: branch.id, label: scenario.label(of: branch)))
        await carryOut(progress)
        return result(of: progress)
    }

    /// Goes through the check until the machine has its verdict or a part of it cannot go on.
    private func carryOut(_ progress: CheckProgress) async {
        guard await establishBaseline(progress) else { return }
        progress.machine.apply(.baselineEstablished)
        guard await bringAboutConditions(progress) else { return }
        if progress.machine.phase == .condition { progress.machine.apply(.conditionVerified) }
        await runSteps(progress)
        if progress.machine.verdict == nil { await conclude(progress) }
    }

    private func result(of progress: CheckProgress) -> QACheckResult {
        let branch = progress.branch
        var verdict = progress.machine.verdict ?? QACheckVerdict(outcome: .interrupted, reason: "The check ended without a verdict.", interruption: .other)
        let skipped = branch.nodes.filter { !progress.machine.nodesMet.contains($0) && $0 != verdict.node }
        if verdict.outcome == .passed, !skipped.isEmpty || config.startPoint != nil {
            verdict = QACheckVerdict(outcome: .uncovered, reason: "The selected steps passed in current application state; preparation or \(skipped.count) bypassed steps were not tested.")
        }
        var finished = QACheckResult(branch: branch.id, verdict: verdict, nodesMet: progress.machine.nodesMet, startedAt: progress.startedAt, finishedAt: now(),
                                     effort: progress.total, steps: progress.steps)
        finished.skippedNodes = skipped.isEmpty ? nil : skipped
        note(branch, nil, nil, .result, "\(verdict.outcome.label): \(verdict.reason)")
        return finished
    }

    private func interrupt(_ progress: CheckProgress) {
        progress.machine.apply(.interrupted(.stoppedByUser, "Stopped by the person."))
    }

    /// A refusal that came because the person pressed Stop is an interruption, not a missing approval.
    private func refuse(_ progress: CheckProgress, _ event: QACheckEvent) {
        if isStopped { interrupt(progress) } else { progress.machine.apply(event) }
    }

    // MARK: Baseline, accounts and sign-ins

    /// False when the check cannot start its steps.
    private func establishBaseline(_ progress: CheckProgress) async -> Bool {
        guard gate.canPrepare else {
            progress.machine.apply(.baselineFailed(.approvalMissing, "The plan was not approved."))
            return false
        }
        if let start = config.startPoint, !progress.branch.nodes.contains(start.node) {
            progress.machine.apply(.baselineFailed(.other, "The selected starting step is not in this branch."))
            return false
        }
        guard config.startPoint == nil else { return true }
        if let baseline = scenario.baseline, await !restore(baseline, progress) { return false }
        for actorID in scenario.actors(in: progress.branch) {
            guard await signIn(actorID, progress) else { return false }
        }
        return true
    }

    private func restore(_ baseline: QACondition, _ progress: CheckProgress) async -> Bool {
        let branch = progress.branch
        if let refusal = await permit("baseline:\(branch.id)") {
            refuse(progress, .baselineFailed(.approvalMissing, refusal))
            return false
        }
        if baseline.isManual {
            // The person said it is done (`permit` above); the assistant only has the application's pages and cannot restore a snapshot.
            note(branch, nil, nil, .preparation, "Baseline restored by the person: \(baseline.establish)")
            return true
        }
        let app = firstApp(of: branch)
        note(branch, nil, nil, .preparation, "Restoring the baseline: \(baseline.establish)")
        let outcome = await runSetup(progress.lane, Setup(app: app, establish: baseline.establish, verify: baseline.verify, title: "Restore the baseline"))
        if case .interrupted = outcome { interrupt(progress); return false }
        guard let failure = failure(of: outcome) else { return true }
        // The assistant has only the application's pages: when the baseline needs more, the person has to do it (or drop the baseline).
        let hint = failure.reason == .launchFailed ? "" : " If only a person can bring this about, switch on \"I restore it myself\" under Baseline in Setup; if it is not needed, switch the baseline off."
        progress.machine.apply(.baselineFailed(failure.reason == .launchFailed ? .launchFailed : .baselineNotEstablished, failure.message + hint))
        return false
    }

    /// Creates the account or signs in, for a player whose preparation the plan has a step for.
    private func signIn(_ actorID: String, _ progress: CheckProgress) async -> Bool {
        let branch = progress.branch
        guard let actor = scenario.actors.first(where: { $0.id == actorID }),
              let step = plan.preparation.first(where: { $0.actor == actorID && ($0.kind == .createAccount || $0.kind == .login) })
        else { return true }
        if let refusal = await permit(step.id) {
            refuse(progress, .baselineFailed(.approvalMissing, refusal))
            return false
        }
        let app = scenario.app(actor.app ?? firstApp(of: branch).id) ?? firstApp(of: branch)
        let driver: QAActorDriver
        do { driver = try await session(for: actor, app: app, in: progress.lane) } catch {
            progress.machine.apply(.baselineFailed(.launchFailed, "The application could not be opened: \(describe(error))"))
            return false
        }
        note(branch, nil, actor.id, .preparation, step.title)
        let task = accountTask(step, actor: actor, app: app)
        let outcome = await perform(StepContext(task: task, lane: progress.lane, driver: driver, actor: actor.id))
        if case .interrupted = outcome { interrupt(progress); return false }
        guard let failure = failure(of: outcome) else { return true }
        progress.machine.apply(.baselineFailed(step.kind == .login ? .loginFailed : .other, failure.message))
        return false
    }

    private func accountTask(_ step: QAPreparationStep, actor: QAActor, app: QAApp) -> QAStepTask {
        let signsIn = step.kind == .login
        return QAStepTask(id: step.id, kind: .act,
                          title: signsIn ? "Sign in as \(actor.name)" : "Create a new test account for \(actor.name) and sign in",
                          detail: signsIn ? "Use the placeholders {{username}} and {{password}}; the real values are supplied for you." : "Use a made-up name and address of the form qa-<random>@example.com and a made-up password.",
                          actorName: actor.name, appName: app.name)
    }

    // MARK: The condition of the branch

    private func bringAboutConditions(_ progress: CheckProgress) async -> Bool {
        if let point = config.startPoint {
            note(progress.branch, point.node, nil, .preparation, "Starting at \(scenario.node(point.node)?.title ?? point.node) using current application state. Earlier steps and preparation are skipped.")
            return true
        }
        for (nodeID, condition) in scenario.conditions(of: progress.branch) {
            guard await bringAbout(condition, at: nodeID, progress) else { return false }
        }
        return true
    }

    private func bringAbout(_ condition: QACondition, at nodeID: String, _ progress: CheckProgress) async -> Bool {
        let branch = progress.branch
        if let refusal = await permit("condition:\(branch.id):\(nodeID)") {
            refuse(progress, .conditionNotAchieved(refusal))
            return false
        }
        if let fault = condition.fault, condition.kind == .networkFault || condition.kind == .delay {
            return await arm(fault, of: condition, at: nodeID, progress)
        }
        if condition.isManual {
            note(branch, nodeID, nil, .preparation, "Set up by the person: \(condition.establish)")
            return true
        }
        let node = scenario.node(nodeID)
        let actor = node?.actor.flatMap { id in scenario.actors.first { $0.id == id } }
        let app = node.flatMap { scenario.app(scenario.appID(of: $0) ?? "") } ?? firstApp(of: branch)
        note(branch, nodeID, actor?.id, .preparation, condition.establish)
        let setup = Setup(app: app, establish: condition.establish, verify: condition.verify, title: "Bring about the condition", actor: actor)
        let outcome = await runSetup(progress.lane, setup)
        if case .interrupted = outcome { interrupt(progress); return false }
        guard let failure = failure(of: outcome) else { return true }
        progress.machine.apply(.conditionNotAchieved(failure.message))
        return false
    }

    private func arm(_ fault: QAFault, of condition: QACondition, at nodeID: String, _ progress: CheckProgress) async -> Bool {
        guard let node = scenario.node(nodeID), let actorID = scenario.actorID(of: node), let actor = scenario.actors.first(where: { $0.id == actorID }),
              let app = scenario.app(scenario.appID(of: node) ?? "") else {
            progress.machine.apply(.conditionNotAchieved("The step of the condition has no player or application."))
            return false
        }
        do {
            let target = try await session(for: actor, app: app, in: progress.lane)
            try await target.arm(fault)
        } catch {
            progress.machine.apply(.conditionNotAchieved("The fault could not be armed: \(describe(error))"))
            return false
        }
        progress.armed.append(actorID)
        note(progress.branch, nodeID, actorID, .preparation, condition.establish)
        return true
    }

    /// Carries out what the person wrote to prepare the application (restore a baseline, bring about a condition), then checks it.
    private func runSetup(_ lane: Lane, _ setup: Setup) async -> Outcome {
        let driver: QAActorDriver
        do { driver = try await session(for: setup.actor, app: setup.app, in: lane) } catch { return .blocked(.launchFailed, "The application could not be opened: \(describe(error))") }
        let actorName = setup.actor?.name ?? "the test"
        let doing = QAStepTask(id: "setup", kind: .act, title: setup.title, detail: setup.establish, actorName: actorName, appName: setup.app.name, allowsHTTP: true)
        let evidence = scenario.appKind == .nativeMacOS ? QAPreparationEvidence() : nil
        var context = StepContext(task: doing, lane: lane, driver: driver, actor: setup.actor?.id)
        context.capturePreparation = evidence
        let first = await perform(context)
        guard case .done = first else { return first }
        let checking = QAStepTask(id: "setup", kind: .verify, title: "Confirm: \(setup.title.lowercased())", detail: setup.verify, actorName: actorName, appName: setup.app.name, allowsHTTP: true)
        var confirmation = StepContext(task: checking, lane: lane, driver: driver, actor: setup.actor?.id)
        confirmation.preparationEvidence = evidence?.observations ?? []
        return await perform(confirmation)
    }

    // MARK: The steps

    private func runSteps(_ progress: CheckProgress) async {
        let branch = progress.branch
        var index = config.startPoint.flatMap { branch.nodes.firstIndex(of: $0.node) } ?? 0
        while index < branch.nodes.count {
            switch await checkpoint(progress.lane, node: branch.nodes[index]) {
            case .interrupted:
                interrupt(progress)
                return
            case .jump(let target):
                index = jump(to: target, from: index, progress)
            default: break
            }
            let nodeID = branch.nodes[index]
            index += 1
            guard let node = scenario.node(nodeID) else { continue }
            if Task.isCancelled { interrupt(progress); return }
            guard let outcome = await runStep(node, progress) else { return }
            if case .jump(let target) = outcome { index = jump(to: target, from: index, progress) }
            record(outcome, of: node.id, progress)
            if progress.machine.verdict != nil { return }
        }
    }

    /// Tells the machine how a step ended. A jump or a resumed pause says nothing about the step.
    private func record(_ outcome: Outcome, of node: String, _ progress: CheckProgress) {
        switch outcome {
        case .refresh, .jump: break
        case .done: progress.machine.apply(.nodeMet(node))
        case .notMet(let message): progress.machine.apply(.checkNotMet(node, message))
        case .blocked(let reason, let message): progress.machine.apply(.cannotProceed(node, reason, message))
        case .interrupted: interrupt(progress)
        }
    }

    /// The place in the branch the person moved the run to; what the steps before had established is forgotten.
    private func jump(to target: String, from index: Int, _ progress: CheckProgress) -> Int {
        progress.lane.context = []
        note(progress.branch, target, nil, .observation, "Continuing at \(scenario.node(target)?.title ?? target) using current application state.")
        return progress.branch.nodes.firstIndex(of: target) ?? index
    }

    /// Carries out one step and counts what it cost; nil when it could not be started, and the machine has been told why.
    private func runStep(_ node: QANode, _ progress: CheckProgress) async -> Outcome? {
        let branch = progress.branch
        let lane = progress.lane
        let actorID = scenario.actorID(of: node)
        let actor = actorID.flatMap { id in scenario.actors.first { $0.id == id } }
        if let refusal = await permit("node:\(node.id)") {
            refuse(progress, .cannotProceed(node.id, .approvalMissing, refusal))
            return nil
        }
        guard let app = scenario.app(scenario.appID(of: node) ?? "") else {
            progress.machine.apply(.cannotProceed(node.id, .other, "The step has no application."))
            return nil
        }
        let driver: QAActorDriver
        do { driver = try await session(for: actor, app: app, in: lane) } catch {
            progress.machine.apply(.cannotProceed(node.id, .launchFailed, "The application could not be opened: \(describe(error))"))
            return nil
        }
        emit(.nodeStarted(branch: branch.id, node: node.id, actor: actor?.id, title: node.title))
        let task = QAStepTask(id: node.id, kind: node.kind == .check || node.kind == .failure ? .verify : .act, title: node.title, detail: node.detail,
                              actorName: actor?.name ?? "the user", appName: app.name)
        var context = StepContext(task: task, lane: lane, driver: driver, node: node.id, actor: actor?.id)
        context.branchBefore = progress.total
        let began = now()
        let pauseBefore = lane.paused
        let outcome = scenario.appKind == .api ? await executeRequest(of: node, context) : await perform(context)
        context.tally.effort.milliseconds = max(0, Int((now().timeIntervalSince(began) - (lane.paused - pauseBefore)) * 1000))
        progress.total = progress.total + context.tally.effort
        progress.steps.append(QAStepEffort(node: node.id, actor: actor?.id, effort: context.tally.effort))
        emit(.nodeFinished(branch: branch.id, node: node.id, effort: context.tally.effort))
        return outcome
    }

    /// An API step executes its saved request; the assistant decides nothing.
    private func executeRequest(of node: QANode, _ context: StepContext) async -> Outcome {
        guard let api = node.api, let executor = context.driver as? QAAPIExecuting else {
            if node.kind == .alternative || node.kind == .failure { return .done }
            return .blocked(.other, "The API step has no executable request.")
        }
        do {
            try Task.checkCancellation()
            let boundary = await checkpoint(context.lane, node: node.id)
            if boundary.leavesStep { return boundary }
            note(context.lane.branch, node.id, context.actor, .action, node.title)
            let response = try await executor.execute(api)
            note(context.lane.branch, node.id, context.actor, .observation, response.evidence)
            return response.passed ? .done : .notMet(response.evidence)
        } catch is CancellationError {
            return .interrupted
        } catch {
            return .blocked(.other, describe(error))
        }
    }

    /// Every step was carried out: the branch passes, unless a fault it was to run under was never met.
    private func conclude(_ progress: CheckProgress) async {
        var unmet: String?
        for actorID in progress.armed {
            if let target = progress.lane.drivers[actorID], await target.faultHits() == 0 { unmet = "The network fault was never met, so the branch did not run under its condition." }
        }
        if let unmet { progress.machine.apply(.conditionNotAchieved(unmet)) } else { progress.machine.apply(.allNodesDone) }
    }
}
