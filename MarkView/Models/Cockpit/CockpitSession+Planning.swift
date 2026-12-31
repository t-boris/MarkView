import Foundation

// MARK: - Planning and editing the plan

extension CockpitSession {
    /// The agents that can run a step in this project, each with the models it offers and what "default" means for it here.
    /// The model lists are read off the main thread: Codex's catalog is a large file.
    func loadAgents() async -> [CockpitAgentChoice] {
        let root = self.root
        var found: [CockpitAgentChoice] = []
        for tool in CLITool.allCases where tool.isMCPServiceEnabled(AgentMCPServer.markviewName) {
            guard await CLIToolLocator.resolveThorough(tool) != nil else { continue }
            let models = await Task.detached { AIAssistantPreferences.modelOptions(for: tool) }.value
            let defaultModel = AIAssistantPreferences.model(for: tool, project: root) ?? AIAssistantPreferences.configuredModel(for: tool)
            found.append(CockpitAgentChoice(tool: tool, models: models, defaultModel: defaultModel))
        }
        return found
    }

    func refreshAgents() {
        tasks.store(Task { [weak self] in
            guard let self else { return }
            let found = await self.loadAgents()
            if found != self.agents { self.agents = found }
        }, for: "agents")
    }

    // MARK: Editing the plan

    /// The person changes the plan. It keeps its identity; the scenarios it lists follow its steps (`CockpitPlan.normalizeScenarios`).
    func editPlan(_ change: (inout CockpitPlan) -> Void) {
        guard var edited = plan else { return }
        change(&edited)
        edited.normalizeScenarios()
        edited.normalizeGroups()
        if edited != plan { plan = edited; persistDraft() }
    }

    /// The goal or the controls on screen changed after a plan was written. The plan is kept, since the person may have edited it by hand,
    /// and takes the new values (the approval covers exactly what is on screen); the screen says its steps were not re-checked.
    func goalOrControlsChanged() {
        guard var current = plan, current.goal != goal || current.controls != controls else { return }
        if current.goal != goal || current.controls.affectsSteps(comparedTo: controls) { planNeedsRecheck = true }
        current.goal = goal
        current.controls = controls
        // With "Parallel steps" off no step runs beside another: the groups go, and a managed run reviews once (REQ-007).
        if !controls.parallelSteps, current.feature != nil { CockpitManagedRun.keepOneReview(&current.steps) }
        current.normalizeGroups()
        plan = current
        persistDraft()
    }

    /// The person reviewed or hand-edited the steps after changing the goal or controls and chooses to keep them without AI re-planning.
    func acknowledgePlanRecheck() {
        planNeedsRecheck = false
    }

    /// Opens on the plan screen a new plan of the steps `run` parked for the owner (`CockpitAutopilot.waitingPlan`), to run them once
    /// the owner has done what they need (cockpit-runs-to-the-end-the-supervisor-decides, REQ-006).
    func openWaitingAsPlan(_ run: CockpitRun) {
        guard let waiting = CockpitAutopilot.waitingPlan(for: run) else { return }
        error = nil
        recoveryRun = nil
        preferredStartStep = 0
        draft = nil
        goal = waiting.goal
        controls = waiting.controls
        plan = waiting
        feasibilityReport = nil
        planNeedsRecheck = false
        screen = .plan
    }

    /// Opens the Plan screen for a run (live or saved) so the person can edit steps or revise the plan directly.
    /// Keeps in-memory direct edits when reopening Plan for the active run already loaded in the editor.
    /// For a saved (non-live) unfinished run, retains `recoveryRun` so approving continues it instead of colliding with it.
    func openPlanForRun(_ run: CockpitRun) {
        error = nil
        let isLiveActive = execution?.runID == run.id && execution?.isActive == true
        recoveryRun = (!isLiveActive && (run.status == .paused || run.status == .stopped)) ? run : nil
        preferredStartStep = run.currentIndex ?? 0
        if execution?.runID == run.id, let existing = plan, runningPlan?.id == run.plan.id, draft == nil {
            _ = existing
            screen = .plan
            return
        }
        draft = nil
        goal = run.plan.goal
        controls = run.plan.controls
        plan = run.plan
        feasibilityReport = nil
        planNeedsRecheck = false
        screen = .plan
        guard !run.plan.scenarios.isEmpty else { return }
        let root = root
        let selected = run.plan
        tasks.store(Task { [weak self] in
            let listing = await Task.detached { QAStore.loadScenarios(root) }.value
            let saved = await Task.detached { BrowserPasswordStore.shared.all() }.value
            guard !Task.isCancelled, let self else { return }
            self.qaScenarios = listing.scenarios
            self.qaLogins = Set(saved.map { QALoginReference(host: $0.host, username: $0.username) })
            self.qaTargets = (selected.qaReviews ?? []).reduce(into: [:]) { $0[$1.scenarioID] = $1.targetID }
        }, for: "open-plan-qa")
    }

    func generate(refining: Bool = false) {
        guard !busy, !goal.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return }
        var request = planningRequest(refining: refining)
        planningStarted(for: request)
        task = Task { [weak self] in
            do {
                // The choices are read once per launch; a plan asked for in the first moment waits for them.
                await self?.modelChoices.settled()
                request.earlierChoices = self?.modelChoices.choices ?? CockpitModelChoices()
                let choices = await self?.loadAgents() ?? []
                try Task.checkCancellation()
                guard !choices.isEmpty else { throw PlanningFailure.noAgents }
                self?.agents = choices
                let listing = await Self.scenarioListing(request.root)
                try Task.checkCancellation()
                self?.qaScenarios = listing.scenarios
                let made = try await request.propose(choices: choices, scenarios: listing.scenarios)
                self?.qaLogins = await Self.savedLogins(needed: !made.plan.scenarios.isEmpty)
                try Task.checkCancellation()
                self?.adoptProposal(made.plan, call: made.call, for: request, offer: CockpitPlanRequest.offer(of: choices))
            } catch is CancellationError {
                self?.planningStopped(for: request, blocker: "Planning was cancelled.")
            } catch {
                self?.error = error.localizedDescription
                self?.planningStopped(for: request, blocker: error.localizedDescription)
            }
        }
    }

    private nonisolated static func scenarioListing(_ root: URL) async -> QAScenarioListing {
        await Task.detached { QAStore.loadScenarios(root) }.value
    }

    /// The logins a QA review can name; none are read for a plan without scenarios.
    private nonisolated static func savedLogins(needed: Bool) async -> Set<QALoginReference> {
        guard needed else { return [] }
        let saved = await Task.detached { BrowserPasswordStore.shared.all() }.value
        return Set(saved.map { QALoginReference(host: $0.host, username: $0.username) })
    }

    /// What the plan screen asks the planner for now.
    private func planningRequest(refining: Bool) -> CockpitPlanRequest {
        CockpitPlanRequest(root: root, goal: goal, controls: controls, feature: draft?.feature,
                           previous: refining ? plan : nil, refinement: refinement,
                           plannerTool: CLITool.allCases.first { $0.displayName == plannerAgent }, plannerModel: plannerModel)
    }

    /// The screen is busy, and a feature's draft says a plan is being prepared.
    private func planningStarted(for request: CockpitPlanRequest) {
        if request.feature != nil { updateDraft { $0.preparation = .preparing; $0.blocker = nil } }
        busy = true; error = nil
    }

    /// Puts the proposed plan on screen, with the person's rules of agent and model applied to it (`CockpitModelChoices.apply`),
    /// unless the goal or the controls changed while it was written. The proposal remembers the planner's calls that made the
    /// plan: `call`, and those of the plan it refines.
    private func adoptProposal(_ proposed: CockpitPlan, call: String?, for request: CockpitPlanRequest, offer: CockpitOffer) {
        guard goal == request.goal, controls == request.controls else {
            error = "The goal or controls changed during planning. Propose the plan again."
            busy = false
            return
        }
        var shown = proposed
        let earlier = request.previous.map { plannerCalls(of: $0) } ?? []
        var made = modelChoices.choices.apply(to: &shown, offer: offer, origins: origins(of: proposed, refining: request.previous))
        made.calls = earlier + [call].compactMap { $0 }
        proposal = made
        plan = shown; planNeedsRecheck = false; refinement = ""; busy = false
        if request.feature != nil { updateDraft { $0.preparation = .ready; $0.blocker = nil } }
        persistDraft()
        refreshFeasibility(startingAt: 0)
    }

    /// Planning ended without a plan: a feature's draft that has none yet says why.
    private func planningStopped(for request: CockpitPlanRequest, blocker: String) {
        busy = false
        if request.feature != nil, plan == nil { updateDraft { $0.preparation = .blocked; $0.blocker = blocker } }
    }

    func cancel() { task?.cancel() }

    enum PlanningFailure: LocalizedError {
        case noAgents
        var errorDescription: String? { "No supported agent CLI with MarkView tools enabled was found." }
    }
}
