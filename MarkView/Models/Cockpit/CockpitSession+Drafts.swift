import Foundation
import MarkViewCore

// MARK: - Managed implementation runs: feature drafts (agent-aware-implementation-runs)

extension CockpitSession {
    // MARK: Feature drafts

    /// Build chose Cockpit for a feature (REQ-001): its draft opens on the plan screen, the draft of the feature that was there is
    /// saved first, and a plan is prepared from the specification and the checklist unless the draft already has one for this
    /// exact checklist. Other features' drafts and runs are not touched.
    func prepareFeature(_ feature: CockpitFeatureContext, goal featureGoal: String) {
        persistDraft()
        recoveryRun = nil
        startBlocker = nil
        evidenceNote = []
        let existing = drafts.first { $0.slug == feature.slug }
        if var existing, existing.feature.done == feature.done, existing.plan != nil {
            existing.feature.conflicts = feature.conflicts
            existing.feature.mandatory = feature.mandatory
            show(existing)
            return
        }
        let fresh = CockpitDraft(feature: feature, goal: existing?.goal ?? featureGoal, controls: existing?.controls ?? startingControls, plan: nil,
                                 preparation: .preparing, blocker: nil, approved: nil, runID: existing?.runID, updated: Date())
        show(fresh)
        persistDraft()
        generate()
    }

    /// Opens a feature's draft on the plan screen, keeping the one that was there.
    func openDraft(_ slug: String) {
        guard draft?.slug != slug, let target = drafts.first(where: { $0.slug == slug }) else { screen = .plan; return }
        persistDraft()
        show(target)
    }

    /// "New plan": the plan screen for a goal of the person's own; the draft that was there is kept.
    func leaveDraft() {
        guard draft != nil else { screen = .plan; return }
        persistDraft()
        cancel()
        draft = nil
        plan = nil
        feasibilityReport = nil
        goal = ""
        controls = startingControls
        startBlocker = nil
        evidenceNote = []
        screen = .plan
    }

    private func show(_ target: CockpitDraft) {
        cancel()
        busy = false
        draft = target
        goal = target.goal
        controls = target.controls
        plan = target.plan
        proposal = target.proposal
        feasibilityReport = nil
        planNeedsRecheck = false
        error = nil
        startBlocker = nil
        evidenceNote = []
        screen = .plan
        if let index = drafts.firstIndex(where: { $0.slug == target.slug }) { drafts[index] = target } else { drafts.append(target) }
    }

    func updateDraft(_ change: (inout CockpitDraft) -> Void) {
        guard var current = draft else { return }
        change(&current)
        draft = current
        persistDraft()
    }

    /// Writes the draft on screen with what the plan screen holds now. An approval holds only for the plan it was given for.
    func persistDraft() {
        guard var current = draft else { return }
        current.goal = goal
        current.controls = controls
        current.plan = plan
        current.proposal = proposalOnScreen
        if let approved = current.approved, approved.plan != (try? preparedPlan(startingAt: approved.step)) { current.approved = nil }
        current.updated = Date()
        draft = current
        if let index = drafts.firstIndex(where: { $0.slug == current.slug }) { drafts[index] = current } else { drafts.append(current) }
        let root = root
        let saved = current
        tasks.store(Task { [weak self] in
            do { try await Task.detached { try CockpitDraftStore.save(saved, root: root) }.value }
            catch { self?.error = "The Cockpit draft could not be saved: \(error.localizedDescription)" }
        }, for: "draft-save:" + current.slug)
    }

    /// The person read the conflicts between the checklist and the project's rules and runs with the checklist as it is (REQ-004).
    func acknowledgeConflicts(_ acknowledged: Bool) {
        editPlan { $0.feature?.conflictsAcknowledged = acknowledged }
        updateDraft { $0.feature.conflictsAcknowledged = acknowledged }
    }

    /// The feature goes to the assistant terminal instead, with the checklist the person reviewed (REQ-001).
    func handOffDraftDirectly() {
        guard let draft else { return }
        workspace?.handOffDirectly(draft.feature)
    }

    // MARK: Approve, then Start

    /// The person approved the exact plan on screen; it does not start (REQ-001).
    func approveDraft(reviewed: CockpitPlan, productionConfirmed: Bool,
                      delegatedSubstitutions: Bool = false, blockersConfirmed: Bool = false) {
        guard draft != nil, !busy, (try? preparedPlan(startingAt: 0)) == reviewed else { return }
        let matching = matchingFeasibility(for: reviewed, startingAt: 0, productionConfirmed: productionConfirmed)
        if let matching, matching.isBlocked(startingAt: 0, blockersConfirmed: blockersConfirmed) {
            let first = matching.mandatoryBlockers.first
            let detail = first.map { "\($0.missingPrerequisite): \($0.reason)" } ?? "Resolve the mandatory pre-launch blockers before approving."
            error = "Cannot approve while a mandatory blocker is unresolved: \(detail)"
            return
        }
        guard let approval = CockpitApproval(plan: reviewed, productionConfirmed: productionConfirmed,
                                             delegation: CockpitSubstitutionDelegation(allowed: delegatedSubstitutions),
                                             review: CockpitLaunchReview(blockersConfirmed: blockersConfirmed, feasibility: matching)) else {
            error = reviewed.approvalBlockers(productionConfirmed: productionConfirmed).first?.message
                ?? "The draft plan could not be approved."
            return
        }
        error = nil
        remember(reviewed.controls)
        noteApproved(reviewed)
        updateDraft {
            $0.approved = CockpitDraft.Approval(
                approval: approval,
                step: 0,
                productionConfirmed: productionConfirmed,
                plan: reviewed,
                delegatedSubstitutions: delegatedSubstitutions ? true : nil,
                blockersConfirmed: blockersConfirmed ? true : nil,
                disclosedBlockers: approval.disclosedBlockers.isEmpty ? nil : approval.disclosedBlockers
            )
        }
    }

    var draftApprovalHolds: Bool {
        guard let approved = draft?.approved else { return false }
        return approved.plan == (try? preparedPlan(startingAt: approved.step)) && approved.approval.permits(approved.plan)
    }

    /// The explicit Start of an approved draft: the agents are checked again in this launch profile, the project must have no
    /// unfinished run, and the run starts at the first step current evidence does not support (REQ-002, DEC-027).
    func startDraft() {
        guard let current = draft, let approved = current.approved, draftApprovalHolds, !startingExecution, execution?.isActive != true else { return }
        startingExecution = true
        startBlocker = nil
        error = nil
        tasks.store(Task { [weak self] in
            await self?.start(current, approved: approved)
        }, for: "start-draft")
    }

    private func start(_ current: CockpitDraft, approved: CockpitDraft.Approval) async {
        let choices = await loadAgents()
        agents = choices
        if let problem = Self.capabilityProblem(plan: approved.plan, agents: choices) {
            refuseStart(problem); return
        }
        let delivery = await CockpitDeliveryProbe.probe(root: root, branch: current.feature.branch, worktreePath: current.feature.worktreePath, targetEnvironment: approved.plan.controls.deployment)
        let (index, skipped) = CockpitManagedRun.firstUnsupported(plan: approved.plan, results: [], managed: CockpitManagedState(), delivery: delivery)
        guard approved.plan.steps.indices.contains(index) else {
            refuseStart("Current evidence supports every step of this plan, so there is nothing to run."); return
        }
        guard let plan = approved.plan.selectingStart(index), plan == approved.plan || index == approved.step else {
            refuseStart("Evidence moves the start to step \(index + 1), which changes what was approved. Review and approve the plan again."); return
        }
        evidenceNote = skipped
        startingExecution = false
        let slug = current.slug
        let planning = current.proposal.flatMap { $0.planID == approved.plan.id ? $0.calls : nil } ?? []
        launch(CockpitLaunchOrder(plan: approved.plan, approval: approved.approval, index: index, recovering: nil,
                                  productionConfirmed: approved.productionConfirmed, plannerCalls: planning)) { [weak self] runID in
            self?.draftStarted(slug, runID: runID, delivery: delivery)
        }
    }

    private func refuseStart(_ reason: String) {
        startBlocker = reason
        startingExecution = false
    }

    /// The run of a draft started: what was observed of the delivery goes into it, and the draft remembers the run.
    private func draftStarted(_ slug: String, runID: UUID, delivery: CockpitDeliveryEvidence) {
        tasks.store(Task { [weak self] in
            await self?.recordObservedDelivery(delivery, on: self?.execution)
        }, for: "observed-delivery:" + runID.uuidString)
        if draft?.slug == slug {
            updateDraft { $0.runID = runID; $0.approved = nil }
        } else if let index = drafts.firstIndex(where: { $0.slug == slug }) {
            drafts[index].runID = runID; drafts[index].approved = nil
            do { try CockpitDraftStore.save(drafts[index], root: root) }
            catch {
                // The run is going either way; only the draft's note of it is missing on disk until its next save.
                AppLog.store.error("The Cockpit draft of a started run could not be saved: \(error.localizedDescription)")
            }
        }
    }

    /// What keeps a managed plan from running in this launch profile: an agent that is not installed here or has no MarkView tools, or
    /// one that cannot run unattended (REQ-002). nil when every step can run.
    static func capabilityProblem(plan: CockpitPlan, agents: [CockpitAgentChoice]) -> String? {
        let available = Dictionary(uniqueKeysWithValues: agents.map { ($0.name, $0) })
        var missing: [String: [Int]] = [:]
        for (index, step) in plan.steps.enumerated() where available[step.agent] == nil { missing[step.agent, default: []].append(index + 1) }
        if !missing.isEmpty {
            let names = missing.keys.sorted().map { "\($0) (step\(missing[$0]!.count == 1 ? "" : "s") \(missing[$0]!.map(String.init).joined(separator: ", ")))" }
            let others = agents.map(\.name).filter { missing[$0] == nil }
            return "Not available in this launch profile (not installed, or MarkView tools are off): \(names.joined(separator: "; ")). "
                + (others.isEmpty ? "No other agent with MarkView tools is available." : "Choose another agent for those steps: \(others.joined(separator: ", ")).")
        }
        if let unattended = Set(plan.steps.map(\.agent)).sorted().first(where: { available[$0]?.permissions.isEmpty == true }) {
            return "\(unattended) has no launch arguments for unattended work, so its steps would stop at permission prompts nobody answers."
        }
        return nil
    }

    /// The pre-launch warning (REQ-004): the permissions each agent of the plan runs with, which its delegates keep too.
    static func permissionWarning(plan: CockpitPlan) -> String {
        let agents = Set(plan.steps.map(\.agent)).sorted()
        let lines = agents.map { name -> String in
            let tool = CLITool.allCases.first { $0.displayName == name }
            let arguments = tool?.fullAccessArgs.joined(separator: " ") ?? ""
            return arguments.isEmpty ? "\(name): its own permission prompts." : "\(name): started with \(arguments)."
        }
        let asks = plan.steps.filter { $0.asksFirst == true }.map(\.title)
        return "Agents and their delegates keep the permissions of their launch profiles — " + lines.joined(separator: " ")
            + (asks.isEmpty ? "" : " Cockpit waits for you before: \(asks.joined(separator: ", ")); an agent whose permissions allow it can still do such an action directly through its terminal, and Cockpit then records it as done outside Cockpit without its approval.")
    }
}
