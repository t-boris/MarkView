import Foundation
import MarkViewCore

// MARK: - Managed implementation runs: gates, answers and continuation (agent-aware-implementation-runs)

extension CockpitSession {
    // MARK: Gates of a managed step

    func effectiveDeploymentTarget(for plan: CockpitPlan) -> String? {
        guard execution?.liveCuts.deploymentCut != true, !CockpitStepPolicy.isDeploymentDisabled(plan.controls.deployment) else { return nil }
        return plan.controls.deployment
    }

    /// What a managed step meets before its agent runs (REQ-002, REQ-004): a delivery action already done outside Cockpit is recorded
    /// and skipped, one whose state cannot be read stays pending, merge and release wait for unresolved review findings, and an Ask me
    /// action waits for the person. nil when the agent may run.
    func managedGate(step: CockpitStep, feature: CockpitFeatureContext, plan: CockpitPlan) async -> CockpitHostReply? {
        let kind = step.kind ?? .work
        if let waiting = await earlierProcessesGate(step) { return waiting }
        // A review that passed in this run is not made again when a continued run comes back to its step: its findings stand.
        if kind == .review, let record = execution?.record, CockpitManagedRun.reviewStands(step, plan: plan.steps, results: record.allResults) {
            let count = record.managed?.findings.count ?? 0
            return Self.gateReply(true, "Reviewed earlier in this run, and no implementation step has run since: the review is not repeated. "
                                  + "The run's \(count) finding(s) stand and are fixed and verified by the next steps.")
        }
        // Read before the delivery is recorded below, which may move the run's worktree.
        var observed = ObservedSource(worktreePath: execution?.record?.managed?.worktreePath ?? feature.worktreePath)
        if kind.isExternalDelivery {
            let delivery = await CockpitDeliveryProbe.probe(root: root, feature: feature, managed: execution?.record?.managed, targetEnvironment: effectiveDeploymentTarget(for: plan))
            observed.head = delivery.head
            observed.sameSource = delivery.sameSourceAsHead
            execution?.recordPreStepDelivery(delivery, forStep: step.id.uuidString)
            await recordObservedDelivery(delivery, on: execution)
            if let settled = await externalDeliveryGate(step: step, feature: feature, plan: plan, delivery: delivery) { return settled }
        }
        let managed = execution?.record?.managed ?? CockpitManagedState()
        if kind.isPublishing,
           let blocked = await findingsGate(step: step, feature: feature, managed: managed, observed: observed) { return blocked }
        return askFirstGate(step: step, feature: feature, managed: managed)
    }

    private static func gateReply(_ passed: Bool, _ detail: String) -> CockpitHostReply {
        CockpitHostReply(result: CockpitHostResult(passed: passed, detail: detail, build: ""), error: "")
    }

    /// A retry waits until every process of an earlier attempt that could still write to the checkout has stopped (REQ-003).
    private func earlierProcessesGate(_ step: CockpitStep) async -> CockpitHostReply? {
        let recorded = execution?.record?.managed?.delegates ?? []
        guard !recorded.isEmpty else { return nil }
        let alive = await Task.detached { CockpitDelegateWatch.alive(recorded) }.value
        if !alive.isEmpty {
            return Self.gateReply(false, "Processes of an earlier attempt are still running and may write to the checkout, so \(step.title) waits:\n"
                                  + alive.map { "- \($0.command) (process \($0.pid))" }.joined(separator: "\n"))
        }
        await execution?.updateManaged({ $0.delegates = [] }, event: "The processes of the earlier attempt have stopped.")
        return nil
    }

    /// The answer for a delivery action that current evidence shows as done, or whose state cannot be read.
    private func externalDeliveryGate(step: CockpitStep, feature: CockpitFeatureContext, plan: CockpitPlan,
                                      delivery: CockpitDeliveryEvidence) async -> CockpitHostReply? {
        let managed = execution?.record?.managed ?? CockpitManagedState()
        let evidence = CockpitSupportEvidence(results: [], managed: managed, delivery: delivery)
        switch CockpitManagedRun.support(for: step, in: plan.steps, feature: feature, evidence: evidence) {
        case .supported(let evidence):
            await execution?.updateManaged({ state in
                state.external.append(CockpitExternalCompletion(stepID: step.id, evidence: evidence, at: Date()))
                if let head = delivery.head { state.revisions[step.id.uuidString] = head }
            }, event: "\(step.title): already done outside Cockpit, without its approval. \(evidence)")
            markImplementationStarted(feature: feature, agent: step.agent)
            return Self.gateReply(true, "Completed outside Cockpit without its approval. \(evidence) The scheduled action was skipped.")
        case .uncertain(let reason):
            return Self.gateReply(false, "\(step.title) is pending: \(reason) Retry when its state can be established.")
        case .unsupported:
            return nil
        }
    }

    /// The revision a delivery step looks at, and the revisions that hold the same source.
    private struct ObservedSource {
        var worktreePath: String?
        var head: String?
        var sameSource: Set<String> = []
    }

    /// Merge and release wait while review findings are unresolved at the revision they would publish.
    private func findingsGate(step: CockpitStep, feature: CockpitFeatureContext, managed: CockpitManagedState,
                              observed: ObservedSource) async -> CockpitHostReply? {
        var revision = observed.head
        var sameSource = observed.sameSource
        if revision == nil {
            let worktreePath = observed.worktreePath
            revision = await CockpitDeliveryProbe.head(root: root, branch: feature.branch, worktreePath: worktreePath)
            let checkout = await CockpitDeliveryProbe.resolveCheckout(root: root, branch: feature.branch, approvedWorktreePath: worktreePath)
            sameSource = await CockpitDeliveryProbe.sameSource(as: revision, candidates: managed.evidenceRevisions, feature: feature, checkout: checkout)
        }
        let blocking = managed.blockingFindings(at: revision, sameSource: sameSource)
        guard !blocking.isEmpty else { return nil }
        let ids = blocking.prefix(40).map(\.id).joined(separator: ", ") + (blocking.count > 40 ? ", and \(blocking.count - 40) more" : "")
        let returns = CockpitManagedRun.returnsToVerification(blocking, step: step, revision: revision, sameSource: sameSource, managed: managed)
        await execution?.updateManaged({ state in
            if returns { state.returnedToVerification = (state.returnedToVerification ?? []) + [step.id.uuidString] }
        }, event: returns
            ? "\(step.title) waits for checks at the current revision: the source changed after \(ids) were verified. Cockpit goes back to the re-verification by itself."
            : "\(step.title) is blocked by review findings: \(ids).")
        if returns { returnToVerification() }
        return CockpitHostReply(result: CockpitManagedRun.blockedByFindings(blocking, step: step, revision: revision, sameSource: sameSource,
                                                                           returnsByItself: returns), error: "")
    }

    private func askFirstGate(step: CockpitStep, feature: CockpitFeatureContext, managed: CockpitManagedState) -> CockpitHostReply? {
        guard step.asksFirst == true else { return nil }
        switch managed.decision(for: step.id)?.approved {
        case nil:
            return Self.gateReply(false, "Waiting for your approval: \(step.title).")
        case false?:
            if step.doneItem.map(feature.mandatory.contains) == true {
                return Self.gateReply(false, "You declined \(step.title), which the project requires for delivery: delivery is blocked by it.")
            }
            return Self.gateReply(true, "Declined by you; not performed.")
        case true?:
            return nil
        }
    }

    /// What a managed step's agent is told on top of the step prompt.
    static func managedBrief(_ step: CockpitStep, branch: String, repairing: Bool = false,
                                         readOnlyRecovery: Bool = false,
                                         environmentVerification: CockpitEnvironmentVerificationEvidence? = nil) -> String {
        var lines = ["This step belongs to a managed implementation run. If the prior results show an interrupted attempt of this step, its changes are still in this checkout: continue from them and do not discard, reset or stash them."]
        // DEC-036: the steps that write or deliver the change may change source and commit; the verifiers may not. DEC-037: the repair
        // attempt of a verification may, because the verification then checks again. DEC-038: read-only evidence recovery after final
        // verification may not change files or commit.
        if readOnlyRecovery {
            lines.append("This is a read-only evidence-gathering recovery attempt after final verification: do not change source files, commit, create scenarios, file bugs, or deploy. Gather fresh evidence and report it in detail so final verification can recheck.")
        } else if repairing {
            lines.append("This is a repair attempt for a step that failed: you may change source files and commit on \(branch), never on the default branch, and push so the checks run on the new head. The Fix bugs control does not restrict this repair. After your report Cockpit checks again; that check may not change anything.")
        } else {
            lines.append((step.kind ?? .work).isVerification
                ? "This step checks the change: do not change source files and do not commit. MarkView compares the project before and after this step and fails it if you do; report what needs changing instead."
                : "This step writes or delivers the change: you may change source files and commit on \(branch), never on the default branch. The Fix bugs control does not restrict this step's own changes; it only governs moving a bug into fixing.")
        }
        switch step.kind ?? .work {
        case .review: lines.append("Report each confirmed violation in findings (title, detail, basis \"criterion\" or \"rule\", reference).")
        case .fix, .reverify: lines.append("First call markview_cockpit_findings with your ticket: it lists every finding of this run with its id (R1, R2, …), its state, what it violates and where it was found. The prior results hold only the reviews' summaries. Report findingChecks for the findings you \(step.kind == .fix ? "fixed" : "checked"), by those ids, all in one report.")
        case .branch, .pullRequest, .checks, .merge, .release: lines.append("If this action turns out to be done already, verify it and report it with evidence instead of repeating it.")
        default: break
        }
        if let ev = environmentVerification, step.kind == .release || step.kind == .final {
            lines.append("Supplementary environment verification evidence attached to the release criterion: \(ev.summary)")
        }
        return lines.joined(separator: " ")
    }

    /// The feature counts as being implemented from the first step of its approved run that starts (REQ-001); once per run.
    func markImplementationStarted(feature: CockpitFeatureContext, agent: String) {
        guard let execution, execution.record?.managed?.implementationStarted != true, let workspace else { return }
        workspace.features.markImplementing(feature.slug, handoff: "Cockpit · " + agent)
        if let tool = CLITool.allCases.first(where: { $0.displayName == agent }) {
            workspace.features.recordImplementationStarted(feature.slug, tool: tool, directory: root, runningSince: nil)
        }
        // task: one save on the execution, which owns its own end
        Task { await execution.updateManaged({ $0.implementationStarted = true }) }
    }

    // MARK: The person's answers while a managed run waits

    /// The person approves or declines the Ask me action the run waits on; the step then runs again and meets the answer.
    func decide(stepID: UUID, approved: Bool) {
        guard let execution, execution.isActive else { return }
        tasks.store(Task { [weak self] in
            let title = execution.record?.plan.steps.first { $0.id == stepID }?.title ?? "the action"
            await execution.updateManaged({ $0.decide(stepID, approved: approved) }, event: approved ? "You approved \(title)." : "You declined \(title).")
            do { try await execution.control("retry") } catch { self?.error = error.localizedDescription }
        }, for: "decide")
    }

    /// Formats observed worktree/branch/HEAD and environment verification for the `.managed` event log (REQ-004 AC #1, DEC-002).
    static func observedDeliverySummary(_ delivery: CockpitDeliveryEvidence) -> String? {
        var parts: [String] = []
        if let path = delivery.checkoutPath, !path.isEmpty { parts.append("worktree \(path)") }
        if let branch = delivery.currentBranch, !branch.isEmpty { parts.append("branch \(branch)") }
        if let head = delivery.head, !head.isEmpty { parts.append("HEAD \(String(head.prefix(9)))") }
        let base = parts.isEmpty ? nil : "Observed " + parts.joined(separator: ", ") + "."
        guard let env = delivery.environmentVerification else { return base }
        return base.map { "\($0) \(env.summary)" } ?? env.summary
    }

    func recordObservedDelivery(_ delivery: CockpitDeliveryEvidence, on execution: CockpitExecution?) async {
        guard let execution else { return }
        let changed = CockpitManagedRun.observedDeliveryChanged(from: execution.record?.managed, to: delivery)
        let event = changed ? Self.observedDeliverySummary(delivery) : nil
        await execution.updateManaged({ CockpitManagedRun.applyObservedDelivery(delivery, to: &$0) }, event: event)
    }

    /// The person accepts the risk of one finding for the revision in the checkout, with a rationale (DEC-029, DEC-032).
    func acceptRisk(findingID: String, rationale: String) {
        guard let execution, execution.isActive else { return }
        let root = root
        let branch = execution.record?.plan.feature?.branch
        let worktreePath = execution.record?.managed?.worktreePath ?? execution.record?.plan.feature?.worktreePath
        tasks.store(Task { [weak self] in
            let revision = await CockpitDeliveryProbe.head(root: root, branch: branch, worktreePath: worktreePath)
            var state = execution.record?.managed ?? CockpitManagedState()
            do { try state.acceptRisk(findingID, rationale: rationale, revision: revision) }
            catch let failure as CockpitManagedState.AcceptanceFailure {
                switch failure {
                case .notPermitted: self?.error = "A finding against a mandatory project rule can only be lifted by a verified fix."
                case .noRationale: self?.error = "Say why you accept this risk."
                case .noRevision: self?.error = "The checkout's revision is unknown, so the acceptance cannot be tied to it."
                case .unknown: self?.error = "That finding is no longer part of the run."
                }
                return
            } catch { return }
            await execution.updateManaged({ $0 = state }, event: "You accepted the risk of \(findingID) for revision \(String((revision ?? "").prefix(9))).")
        }, for: "accept-risk")
    }

    /// Continues a managed run from the first step current evidence does not support (DEC-027): after a failed or interrupted step, a
    /// limit, a decline or a blocked merge. A live workflow is stopped first, the processes of an interrupted step must have ended, and
    /// external actions are read back before they are tried again (REQ-003).
    func continueManaged(_ run: CockpitRun) {
        guard let feature = run.plan.feature, !continuingManaged, !startingExecution else { return }
        continuingManaged = true
        error = nil
        startBlocker = nil
        tasks.store(Task { [weak self] in
            defer { self?.continuingManaged = false }
            let alive = await Task.detached { CockpitDelegateWatch.alive(run.managed?.delegates ?? []) }.value
            guard let self else { return }
            guard alive.isEmpty else {
                self.startBlocker = "Processes of the interrupted step are still running: "
                    + alive.map { "\($0.command) (process \($0.pid))" }.joined(separator: ", ") + ". Stop them before continuing."
                return
            }
            guard await self.stopWorkflow(of: run) else { self.startBlocker = "The run did not stop, so it cannot continue yet."; return }
            await self.relaunchFromEvidence(run, feature: feature)
        }, for: "continue-managed")
    }

    /// Stops the live workflow of `run`, when this window has one; falls back to local shutdown if the worker does not exit cleanly.
    private func stopWorkflow(of run: CockpitRun) async -> Bool {
        guard let execution, execution.runID == run.id, execution.isActive else { return true }
        await stopActiveExecutionIfMatching(run.id)
        return !execution.isActive
    }

    private func relaunchFromEvidence(_ run: CockpitRun, feature: CockpitFeatureContext) async {
        let root = root
        var latest = (try? await Task.detached { try CockpitRunStore.load(run.id, root: root) }.value) ?? run
        guard let approval = latest.approval, approval.permits(latest.plan) else { startBlocker = "The run's approval no longer holds."; return }
        let delivery = await CockpitDeliveryProbe.probe(root: root, feature: feature, managed: latest.managed, targetEnvironment: latest.plan.controls.deployment)
        latest.updateManaged({ CockpitManagedRun.applyObservedDelivery(delivery, to: &$0) }, event: Self.observedDeliverySummary(delivery))
        let continuation = CockpitContinuationPlan.make(run: latest, delivery: delivery)
        let index = continuation.continuationIndex
        guard latest.plan.steps.indices.contains(index) else {
            startBlocker = "Current evidence supports every step of this run, so there is nothing left to run."
            return
        }
        if let problem = Self.agentToolsProblem(for: latest.plan, startingAt: index) {
            startBlocker = problem
            return
        }
        evidenceNote = continuation.preservedSteps + continuation.invalidatedSteps
        launch(CockpitLaunchOrder(plan: latest.plan, approval: approval, index: index, recovering: latest,
                                  productionConfirmed: approval.productionConfirmed,
                                  recoveryMode: .managed(explanation: continuation.explanation)))
    }

    /// Checks that the next step's agent is recognized and has MarkView MCP tools enabled before launching a continuation.
    static func agentToolsProblem(for plan: CockpitPlan, startingAt index: Int) -> String? {
        guard plan.steps.indices.contains(index) else { return nil }
        for offset in plan.members(from: index) {
            let step = plan.steps[offset]
            guard let tool = CLITool.allCases.first(where: { $0.displayName == step.agent }) else {
                return "Step \(offset + 1) (\"\(step.title)\") is assigned to an unrecognized agent \"\(step.agent)\"."
            }
            guard tool.isMCPServiceEnabled(AgentMCPServer.markviewName) else {
                return "MarkView project tools are disabled for \(step.agent) (needed for step \(offset + 1)). Enable MarkView in MCP Services settings before continuing."
            }
        }
        return nil
    }

    /// A delivery step was held back only by checks made before a source change (DEC-040): once the run has paused on that
    /// step, it continues as the person's Continue would, from the first step current evidence does not support, which is
    /// the tests and the re-verification at the new revision.
    private func returnToVerification() {
        guard let execution else { return }
        let runID = execution.runID
        tasks.store(Task { [weak self] in
            // The step's result reaches the run a moment after the gate answered; the run is then paused on it.
            for _ in 0..<300 where execution.record?.status != .paused && execution.isActive { try? await Task.sleep(nanoseconds: 200_000_000) }
            guard let self, !Task.isCancelled, self.execution === execution, let run = execution.record, run.id == runID, run.status == .paused else { return }
            self.continueManaged(run)
        }, for: "return-to-verification")
    }
}
